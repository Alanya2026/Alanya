import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Base de l'état Signal de cet appareil : identité, pré-clés, sessions.
///
/// ── Pourquoi une base à part, et pas des tables de plus dans `talky_chat` ──
///
/// `talky_chat.sqlite` est l'unité de la sauvegarde (`backup_snapshot.dart`).
/// Y ranger l'état Signal, ce serait le sauvegarder — et donc le restaurer.
/// Or une session restaurée depuis une sauvegarde d'hier est une session
/// revenue en arrière : ses compteurs ont déjà servi, ses clés de message ont
/// déjà été consommées, et les correspondants ont avancé sans elle. Chaque
/// message suivant serait illisible, sans que rien ne l'explique.
///
/// Cette base vit donc dans son propre dossier (`<support>/e2ee/`), exclu de
/// la sauvegarde de l'application, de la sauvegarde automatique Android et de
/// la sauvegarde iCloud. La perdre n'est pas grave : l'appareil publie une
/// identité neuve, et ses correspondants rouvrent une session. C'est le
/// comportement d'une réinstallation, et il est correct.
///
/// ── Pourquoi du SQL écrit à la main ──
///
/// Six tables de clé → enregistrement, lues et écrites par une poignée de
/// méthodes du store. Elles n'appellent ni requêtes réactives ni jointures : la
/// génération de code de drift n'apporterait rien ici, et ce fichier reste
/// lisible sans `build_runner`.
///
/// Les enregistrements privés (`record`, `key_pair`) sont scellés par
/// `CoffreE2ee` avant d'arriver ici : cette classe ne voit que des octets
/// opaques.
class E2eeDatabase extends GeneratedDatabase {
  E2eeDatabase(super.executor);

  /// Ouvre la base de cet appareil, en arrière-plan.
  factory E2eeDatabase.appareil() => E2eeDatabase(
        LazyDatabase(() async => NativeDatabase.createInBackground(
              await e2eeDatabaseFile(),
              // Dès l'ouverture, avant les migrations : voir `beforeOpen`.
              setup: (db) => db.execute('PRAGMA busy_timeout = 5000'),
            )),
      );

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          for (final sql in _schema) {
            await customStatement(sql);
          }
        },
        onUpgrade: (m, from, to) async {
          // Toutes les créations sont en `IF NOT EXISTS` : rejouer le schéma
          // entier ajoute ce qui manque sans toucher à l'existant.
          for (final sql in _schema) {
            await customStatement(sql);
          }
        },
        beforeOpen: (details) async {
          // Écritures fréquentes et petites (une session par message) :
          // le journal WAL évite de réécrire la page entière à chacune.
          await customStatement('PRAGMA journal_mode = WAL');
          // Deux connexions sur ce fichier sur Android : l'app et l'isolate
          // des notifications (e2ee_notification.dart). Le verrou de
          // processus les fait passer l'une après l'autre ; ce délai couvre
          // ce qu'il ne couvre pas (lectures hors verrou, fin d'une
          // transaction de l'autre connexion), au lieu d'un SQLITE_BUSY.
          await customStatement('PRAGMA busy_timeout = 5000');
        },
      );

  static const List<String> _schema = [
    // Petites valeurs : propriétaire du coffre, compteurs d'identifiants.
    'CREATE TABLE IF NOT EXISTS e2ee_meta ('
        ' cle TEXT NOT NULL PRIMARY KEY,'
        ' valeur TEXT NOT NULL)',
    // L'identité de CET appareil : une seule ligne.
    'CREATE TABLE IF NOT EXISTS e2ee_identite ('
        ' id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),'
        ' registration_id INTEGER NOT NULL,'
        ' key_pair BLOB NOT NULL,'
        ' cree_le INTEGER NOT NULL)',
    'CREATE TABLE IF NOT EXISTS e2ee_prekeys ('
        ' id INTEGER NOT NULL PRIMARY KEY,'
        ' record BLOB NOT NULL)',
    'CREATE TABLE IF NOT EXISTS e2ee_signed_prekeys ('
        ' id INTEGER NOT NULL PRIMARY KEY,'
        ' record BLOB NOT NULL,'
        ' cree_le INTEGER NOT NULL)',
    // Une session par appareil correspondant (compte, appareil).
    'CREATE TABLE IF NOT EXISTS e2ee_sessions ('
        ' nom TEXT NOT NULL,'
        ' appareil INTEGER NOT NULL,'
        ' record BLOB NOT NULL,'
        ' PRIMARY KEY (nom, appareil))',
    // Identités des correspondants, telles qu'utilisées pour ouvrir les
    // sessions. C'est d'ELLES que se calcule le code de sécurité, jamais de ce
    // que le serveur annonce (docs/e2ee, chapitre 6).
    'CREATE TABLE IF NOT EXISTS e2ee_identites_distantes ('
        ' nom TEXT NOT NULL,'
        ' appareil INTEGER NOT NULL,'
        ' identity_key BLOB NOT NULL,'
        ' vu_le INTEGER NOT NULL,'
        ' PRIMARY KEY (nom, appareil))',
    // Conversations passées en chiffré (v2). À sens unique : on n'y efface
    // jamais une ligne sur la parole du serveur (docs/e2ee, chapitre 21).
    // Clés des réactions (v4), par message : `m:<msgID>`, ou `c:<clientId>`
    // le temps que l'accusé d'envoi donne le numéro. Scellées par le coffre.
    'CREATE TABLE IF NOT EXISTS e2ee_cles_reactions ('
        ' cle TEXT NOT NULL PRIMARY KEY,'
        ' valeur BLOB NOT NULL)',
    'CREATE TABLE IF NOT EXISTS e2ee_conversations ('
        ' conv INTEGER NOT NULL PRIMARY KEY,'
        ' depuis INTEGER NOT NULL)',
    // Changements constatés dans les identités des correspondants (v3) :
    // clé remplacée (`changee`) ou appareil apparu chez un compte déjà connu
    // (`nouvel_appareil`). Gardés jusqu'à ce que l'utilisateur les ait vus.
    'CREATE TABLE IF NOT EXISTS e2ee_alertes_cles ('
        ' nom TEXT NOT NULL,'
        ' appareil INTEGER NOT NULL,'
        ' genre TEXT NOT NULL,'
        ' le INTEGER NOT NULL,'
        ' vue INTEGER NOT NULL DEFAULT 0,'
        ' PRIMARY KEY (nom, appareil, le))',
    // Conversations dont le code de sécurité a été comparé (v3). `empreinte`
    // résume les clés vérifiées : si l'une change, elle ne correspond plus et
    // la marque tombe d'elle-même.
    'CREATE TABLE IF NOT EXISTS e2ee_verifications ('
        ' conv INTEGER NOT NULL PRIMARY KEY,'
        ' empreinte TEXT NOT NULL,'
        ' le INTEGER NOT NULL)',
    // Clés des fichiers chiffrés (v5), par adresse du fichier. Scellées par
    // le coffre.
    'CREATE TABLE IF NOT EXISTS e2ee_cles_medias ('
        ' url TEXT NOT NULL PRIMARY KEY,'
        ' valeur BLOB NOT NULL)',
    // Messages déjà déchiffrés ici (v6), pour ne JAMAIS ouvrir deux fois une
    // même enveloppe : une clé de message Signal ne sert qu'une fois. Le
    // premier qui ouvre (app ou isolate des notifications) range la charge ;
    // l'autre la relit. `empreinte` : SHA-256 de l'enveloppe — une
    // modification arrive avec une enveloppe neuve et se rouvre. `charge` :
    // scellée par le coffre (adresse `lu/<msgID>`), jamais en clair.
    'CREATE TABLE IF NOT EXISTS e2ee_lus ('
        ' msg_id INTEGER NOT NULL,'
        ' empreinte TEXT NOT NULL,'
        ' charge BLOB NOT NULL,'
        ' le INTEGER NOT NULL,'
        ' PRIMARY KEY (msg_id, empreinte))',
    // Groupes chiffrés par trousseau (v7) :
    // version courante connue, et clés de chaque version, scellées par le
    // coffre (adresse `groupes/<conv>/<n>`).
    'CREATE TABLE IF NOT EXISTS e2ee_groupes ('
        ' conv INTEGER NOT NULL PRIMARY KEY,'
        ' version INTEGER NOT NULL)',
    'CREATE TABLE IF NOT EXISTS e2ee_cles_groupe ('
        ' conv INTEGER NOT NULL,'
        ' n INTEGER NOT NULL,'
        ' valeur BLOB NOT NULL,'
        ' le INTEGER NOT NULL,'
        ' PRIMARY KEY (conv, n))',
    // Identités des appareils membres des groupes chiffrés (v8), telles que
    // l'état du groupe les a données : elles vérifient la signature d'un
    // message de groupe quand aucune session à deux n'existe avec l'auteur,
    // y compris dans l'isolate des notifications, qui n'a pas le réseau du
    // groupe. Jamais utilisées pour le code de sécurité.
    'CREATE TABLE IF NOT EXISTS e2ee_identites_groupe ('
        ' nom TEXT NOT NULL,'
        ' appareil INTEGER NOT NULL,'
        ' identity_key BLOB NOT NULL,'
        ' PRIMARY KEY (nom, appareil))',
  ];

  // ── Accès élémentaires ─────────────────────────────────────────────────

  Future<String?> lireMeta(String cle) async {
    final rows = await customSelect(
      'SELECT valeur FROM e2ee_meta WHERE cle = ?',
      variables: [Variable.withString(cle)],
    ).get();
    return rows.isEmpty ? null : rows.first.read<String>('valeur');
  }

  Future<void> ecrireMeta(String cle, String valeur) => customStatement(
        'INSERT INTO e2ee_meta (cle, valeur) VALUES (?, ?) '
        'ON CONFLICT(cle) DO UPDATE SET valeur = excluded.valeur',
        [cle, valeur],
      );

  /// Un BLOB par clé primaire entière, ou `null`.
  Future<Uint8List?> lireBlob(String table, String colonne, int id) async {
    final rows = await customSelect(
      'SELECT $colonne AS b FROM $table WHERE id = ?',
      variables: [Variable.withInt(id)],
    ).get();
    return rows.isEmpty ? null : rows.first.read<Uint8List>('b');
  }

  /// Vide toutes les tables : identité, pré-clés, sessions, méta.
  ///
  /// DELETE et non suppression du fichier : la base est peut-être ouverte par
  /// un autre accès en cours, et un fichier supprimé sous une connexion
  /// ouverte survit sur Linux comme sur Android jusqu'à sa fermeture.
  Future<void> toutEffacer() => transaction(() async {
        for (final table in const [
          'e2ee_lus',
          'e2ee_cles_reactions',
          'e2ee_cles_medias',
          'e2ee_cles_groupe',
          'e2ee_groupes',
          'e2ee_identites_groupe',
          'e2ee_conversations',
          'e2ee_alertes_cles',
          'e2ee_verifications',
          'e2ee_sessions',
          'e2ee_identites_distantes',
          'e2ee_prekeys',
          'e2ee_signed_prekeys',
          'e2ee_identite',
          'e2ee_meta',
        ]) {
          await customStatement('DELETE FROM $table');
        }
      });
}

/// Dossier de l'état Signal, exclu de toute sauvegarde.
///
/// Android : par `res/xml/backup_rules.xml` et `data_extraction_rules.xml`
/// (domaine « file », chemin `e2ee/`). iOS : par le drapeau
/// `isExcludedFromBackup`, posé à chaque ouverture — il ne coûte rien, et un
/// dossier recréé (après un effacement des données) doit le recevoir aussi.
Future<Directory> e2eeDirectory() async {
  final support = await getApplicationSupportDirectory();
  final dir = Directory(p.join(support.path, 'e2ee'));
  if (!await dir.exists()) await dir.create(recursive: true);
  if (!kIsWeb && Platform.isIOS) {
    try {
      await const MethodChannel('com.alanya237.alanya/backup_exclusion')
          .invokeMethod<bool>('exclude', {'path': dir.path});
    } catch (e) {
      debugPrint('[E2EE] exclusion de la sauvegarde iCloud impossible : $e');
    }
  }
  return dir;
}

Future<File> e2eeDatabaseFile() async =>
    File(p.join((await e2eeDirectory()).path, 'alanya_e2ee.sqlite'));
