// Chiffrement des GROUPES dans E2eeService : le trousseau.
// (part of e2ee_service.dart — accès aux membres privés du service.)
//
// Cryptographie : `e2ee_groupe.dart`. Serveur : `services/e2eeGroupe.js`.
//
//   · `chiffrer` d'un groupe chiffré passe par `_chiffrerGroupe` : un seul
//     corps, signé, à la version courante, sans enveloppe ;
//   · `dechiffrer` d'un corps qui porte `cleVersion` passe par
//     `_dechiffrerGroupe` ;
//   · les clés arrivent par les BOÎTES (`releverBoites`), déposées par un
//     administrateur ou par le membre qui a activé ; elles sont gardées ici,
//     scellées par le coffre ;
//   · l'activation est AUTOMATIQUE, comme à deux (`chiffrerGroupeSiPossible`,
//     à l'ouverture du groupe) : pas de bouton.
part of 'e2ee_service.dart';

/// Ce que le serveur offre pour les groupes. À part de [E2eeApiPort] : les
/// faux serveurs des tests à deux n'ont pas à le connaître.
abstract class E2eeGroupePort {
  Future<Map<String, dynamic>> etat(int conversationID);
  Future<Map<String, dynamic>> activer(int conversationID);
  Future<Map<String, dynamic>> nouvelleVersion(int conversationID, {required int attendue, required String motif});
  Future<Map<String, dynamic>> deposer(int conversationID, List<Map<String, Object>> boites);
  Future<Map<String, dynamic>> boites({int? conversationID});
}

class E2eeGroupeClient implements E2eeGroupePort {
  E2eeGroupeClient(this._api);
  final TalkyApiClient _api;
  @override
  Future<Map<String, dynamic>> etat(int conversationID) => _api.fetchE2eeGroupe(conversationID);
  @override
  Future<Map<String, dynamic>> activer(int conversationID) => _api.activerE2eeGroupe(conversationID);
  @override
  Future<Map<String, dynamic>> nouvelleVersion(int conversationID, {required int attendue, required String motif}) =>
      _api.nouvelleVersionE2eeGroupe(conversationID, attendue: attendue, motif: motif);
  @override
  Future<Map<String, dynamic>> deposer(int conversationID, List<Map<String, Object>> boites) =>
      _api.deposerBoitesE2ee(conversationID, boites);
  @override
  Future<Map<String, dynamic>> boites({int? conversationID}) =>
      _api.fetchBoitesE2ee(conversationID: conversationID);
}

/// Le groupe ne peut pas être chiffré (motif du serveur : `APPAREIL_SANS_CLES`,
/// `CAPACITE_INSUFFISANTE`, `HORS_COHORTE`…).
class GroupeNonActivable implements Exception {
  const GroupeNonActivable(this.motif);
  final String motif;
  @override
  String toString() => 'GroupeNonActivable($motif)';
}

/// Délai entre deux essais d'activation automatique d'un même groupe.
const Duration _kDelaiEssaiActivation = Duration(minutes: 10);

/// Dépôts par requête (le serveur en accepte 1000).
const int _kBoitesParDepot = 200;

/// Une précision jointe par le serveur à un refus (`{ code, details: {…} }`).
Object? _precision(TalkyException e, String cle) {
  final d = e.details?['details'];
  return d is Map ? d[cle] : null;
}

extension E2eeGroupes on E2eeService {
  E2eeGroupePort get _gp {
    final p = _groupes;
    if (p == null) throw StateError('chiffrement des groupes non branché');
    return p;
  }

  // ── Base locale ─────────────────────────────────────────────────────────

  /// Ce groupe est-il chiffré par trousseau, d'après ce que cet appareil sait ?
  Future<bool> estGroupeChiffre(int conversationID) async {
    if (_versionsGroupes.containsKey(conversationID)) return true;
    final rows = await _db.customSelect(
      'SELECT version FROM e2ee_groupes WHERE conv = ?',
      variables: [Variable.withInt(conversationID)],
    ).get();
    if (rows.isEmpty) return false;
    _versionsGroupes[conversationID] = rows.first.read<int>('version');
    return true;
  }

  /// Cet appareil détient-il au moins une clé de ce groupe ?
  Future<bool> aUneCleDeGroupe(int conversationID) async =>
      (await _trousseauLocal(conversationID)).isNotEmpty;

  /// Version courante connue ici (0 : aucune).
  Future<int> versionGroupe(int conversationID) async {
    await estGroupeChiffre(conversationID);
    return _versionsGroupes[conversationID] ?? 0;
  }

  /// Retient qu'un groupe est chiffré, et sa version courante (jamais à la
  /// baisse : le serveur numérote, une version ne disparaît pas).
  Future<void> noterVersionGroupe(int conversationID, int version) async {
    final connue = await versionGroupe(conversationID);
    if (version <= connue && _versionsGroupes.containsKey(conversationID)) return;
    final v = version > connue ? version : connue;
    _versionsGroupes[conversationID] = v;
    await _db.customStatement(
      'INSERT INTO e2ee_groupes (conv, version) VALUES (?, ?) '
      'ON CONFLICT(conv) DO UPDATE SET version = MAX(version, excluded.version)',
      [conversationID, v],
    );
  }

  Future<List<VersionCle>> _trousseauLocal(int conversationID) async {
    final rows = await _db.customSelect(
      'SELECT n, valeur, le FROM e2ee_cles_groupe WHERE conv = ? ORDER BY n',
      variables: [Variable.withInt(conversationID)],
    ).get();
    final sortie = <VersionCle>[];
    for (final r in rows) {
      final n = r.read<int>('n');
      try {
        final cle = await _coffre.ouvrirEnregistrement(r.read<Uint8List>('valeur'), 'groupes/$conversationID/$n');
        sortie.add(VersionCle(n: n, cle: cle, creeLe: r.read<int>('le')));
      } on CoffreIllisible catch (e) {
        debugPrint('[E2EE] clé de groupe $conversationID/$n illisible : $e');
      }
    }
    return sortie;
  }

  Future<Uint8List?> _cleGroupe(int conversationID, int version) async {
    final rows = await _db.customSelect(
      'SELECT valeur FROM e2ee_cles_groupe WHERE conv = ? AND n = ?',
      variables: [Variable.withInt(conversationID), Variable.withInt(version)],
    ).get();
    if (rows.isEmpty) return null;
    try {
      return await _coffre.ouvrirEnregistrement(rows.first.read<Uint8List>('valeur'), 'groupes/$conversationID/$version');
    } on CoffreIllisible {
      return null;
    }
  }

  /// Range les versions reçues. Une version connue avec une autre clé lève
  /// [GroupeInvalide] et rien n'est écrit.
  Future<void> _rangerTrousseau(int conversationID, List<VersionCle> recu) async {
    final connu = await _trousseauLocal(conversationID);
    final fusion = fusionnerTrousseau(connu, recu);
    final connus = {for (final v in connu) v.n};
    for (final v in fusion) {
      if (connus.contains(v.n)) continue;
      final scelle = await _coffre.sceller(v.cle, 'groupes/$conversationID/${v.n}');
      await _db.customStatement(
        'INSERT OR IGNORE INTO e2ee_cles_groupe (conv, n, valeur, le) VALUES (?, ?, ?, ?)',
        [conversationID, v.n, scelle, v.creeLe],
      );
    }
    if (fusion.isNotEmpty) await noterVersionGroupe(conversationID, fusion.last.n);
  }

  Future<({int alanyaID, int appareilId})?> _moi() async {
    final p = await _db.lireMeta(E2eeService._metaProprietaire);
    final parts = p?.split(':');
    if (parts == null || parts.length != 2) return null;
    final a = int.tryParse(parts[0]);
    final d = int.tryParse(parts[1]);
    return a == null || d == null ? null : (alanyaID: a, appareilId: d);
  }

  /// L'identité publique d'un appareil membre. D'abord celle que cet appareil
  /// connaît déjà (session à deux, base des identités distantes) ; sinon celle
  /// de l'état du groupe donné par le serveur ; sans réseau du groupe
  /// (isolate des notifications, serveur injoignable), la dernière que cet
  /// état a donnée, gardée en base.
  Future<Uint8List?> _identiteMembre(int conversationID, int alanyaID, int appareilId) async {
    final moi = await _moi();
    if (moi != null && moi.alanyaID == alanyaID && moi.appareilId == appareilId) {
      return (await _store.getIdentityKeyPair()).getPublicKey().serialize();
    }
    final connue = await _store.getIdentity(SignalProtocolAddress('$alanyaID', appareilId));
    if (connue != null) return connue.serialize();
    Uint8List? dans(Map<String, dynamic>? etat) {
      for (final a in (etat?['appareils'] as List? ?? const [])) {
        if (a is! Map) continue;
        if ((a['alanyaID'] as num?)?.toInt() == alanyaID && (a['appareilId'] as num?)?.toInt() == appareilId) {
          final k = a['identityKey'] as String?;
          if (k != null) return base64Decode(k);
        }
      }
      return null;
    }

    final enMemoire = dans(_etatsGroupes[conversationID]);
    if (enMemoire != null) return enMemoire;
    if (_groupes != null) {
      try {
        final frais = dans(await _noterEtat(conversationID, await _gp.etat(conversationID)));
        if (frais != null) return frais;
      } catch (e) {
        debugPrint('[E2EE] état du groupe $conversationID injoignable : $e');
      }
    }
    final rows = await _db.customSelect(
      'SELECT identity_key FROM e2ee_identites_groupe WHERE nom = ? AND appareil = ?',
      variables: [Variable.withString('$alanyaID'), Variable.withInt(appareilId)],
    ).get();
    return rows.isEmpty ? null : rows.first.read<Uint8List>('identity_key');
  }

  /// Garde l'état du groupe en mémoire, et en base les identités de ses
  /// appareils (pour l'isolate des notifications). Rend [etat].
  Future<Map<String, dynamic>> _noterEtat(int conversationID, Map<String, dynamic> etat) async {
    _etatsGroupes[conversationID] = etat;
    for (final a in (etat['appareils'] as List? ?? const [])) {
      if (a is! Map) continue;
      final alanyaID = (a['alanyaID'] as num?)?.toInt();
      final appareilId = (a['appareilId'] as num?)?.toInt();
      final k = a['identityKey'] as String?;
      if (alanyaID == null || appareilId == null || k == null) continue;
      try {
        await _db.customStatement(
          'INSERT OR REPLACE INTO e2ee_identites_groupe (nom, appareil, identity_key) VALUES (?, ?, ?)',
          ['$alanyaID', appareilId, base64Decode(k)],
        );
      } on FormatException {
        // Clé mal formée : ignorée.
      }
    }
    return etat;
  }

  // ── Chiffrer, déchiffrer ────────────────────────────────────────────────

  Future<EnvoiChiffre> _chiffrerGroupe(int conversationID, int moi, ChargeE2ee charge, int versionAnnoncee) async {
    if (versionAnnoncee > 0) await noterVersionGroupe(conversationID, versionAnnoncee);
    if (await _cleGroupe(conversationID, await versionGroupe(conversationID)) == null) {
      await _releverBoites(conversationID);
    }
    final v = await versionGroupe(conversationID);
    final cle = await _cleGroupe(conversationID, v);
    if (cle == null) {
      // Le message reste en file : il partira quand la boîte sera arrivée.
      throw const E2eeIndechiffrable('clé du groupe pas encore reçue');
    }
    final me = await _moi();
    if (me == null) throw const E2eeIndechiffrable('appareil non inscrit');
    final corps = await chiffrerMessageGroupe(
      charge.encoder(),
      cle,
      ContexteGroupe(conv: conversationID, version: v, expediteur: moi, appareil: me.appareilId),
      await _store.getIdentityKeyPair(),
    );
    return EnvoiChiffre(
      body: {'ct': corps.corps, 'nonce': corps.nonce, 'cleVersion': '$v'},
      envelopes: const [],
    );
  }

  /// Ouvre un message de groupe. Sous le verrou (appelé par `_dechiffrer`).
  Future<String> _ouvrirGroupe(Map<String, dynamic> message, Map body) async {
    final emetteur = (message['senderID'] as num?)?.toInt();
    final appareil = (body['senderAppareilId'] as num?)?.toInt();
    final conv = (message['conversationID'] as num?)?.toInt();
    final version = int.tryParse('${body['cleVersion']}');
    if (emetteur == null || appareil == null || conv == null || version == null) {
      throw const E2eeIndechiffrable('ligne de groupe incomplète');
    }
    await noterVersionGroupe(conv, version);
    var cle = await _cleGroupe(conv, version);
    if (cle == null) {
      try {
        await _releverBoites(conv);
      } catch (e) {
        debugPrint('[E2EE] boîtes de $conv injoignables : $e');
      }
      cle = await _cleGroupe(conv, version);
    }
    if (cle == null) throw const E2eeIndechiffrable('clé du groupe pas encore reçue');
    final Uint8List? identite;
    try {
      identite = await _identiteMembre(conv, emetteur, appareil);
    } catch (e) {
      throw E2eeIndechiffrable('identité de l\'expéditeur injoignable : $e');
    }
    if (identite == null) throw const E2eeIndechiffrable('appareil expéditeur inconnu');
    try {
      return await dechiffrerMessageGroupe(
        '${body['ct']}',
        cle,
        ContexteGroupe(conv: conv, version: version, expediteur: emetteur, appareil: appareil),
        identite,
      );
    } on GroupeInvalide catch (e) {
      throw E2eeIndechiffrable(e.raison);
    }
  }

  // ── Les boîtes ──────────────────────────────────────────────────────────

  /// Relève les boîtes de cet appareil (un groupe, ou tous) et range les clés
  /// reçues. Rend le nombre de groupes mis à jour. Jamais d'erreur levée pour
  /// une boîte refusée : elle est ignorée (et journalisée).
  Future<int> releverBoites({int? conversationID}) => executer(() => _releverBoites(conversationID));

  Future<int> _releverBoites(int? conversationID) async {
    if (_groupes == null || !_inscritEnMemoire) return 0;
    final me = await _moi();
    if (me == null) return 0;
    final reponse = await _gp.boites(conversationID: conversationID);
    final identite = await _store.getIdentityKeyPair();
    var faits = 0;
    for (final b in (reponse['boites'] as List? ?? const [])) {
      if (b is! Map) continue;
      final conv = (b['conversationID'] as num?)?.toInt();
      final deposant = (b['deposant'] as num?)?.toInt();
      final depApp = (b['deposantAppareil'] as num?)?.toInt();
      if (conv == null || deposant == null || depApp == null) continue;
      try {
        // L'identité du déposant telle que CET appareil la connaît, sinon
        // celle que le serveur joint à la boîte.
        final connue = await _store.getIdentity(SignalProtocolAddress('$deposant', depApp));
        final annoncee = b['deposantIdentite'] as String?;
        final Uint8List? cleDeposant = (deposant == me.alanyaID && depApp == me.appareilId)
            ? identite.getPublicKey().serialize()
            : connue?.serialize() ?? (annoncee == null ? null : base64Decode(annoncee));
        if (cleDeposant == null) continue;
        final clair = await ouvrirBoite(
          '${b['corps']}',
          identite,
          ContexteBoite(
            conv: conv,
            destinataire: me.alanyaID,
            destinataireAppareil: me.appareilId,
            deposant: deposant,
            deposantAppareil: depApp,
          ),
          cleDeposant,
        );
        await _rangerTrousseau(conv, lireTrousseau(clair, conv));
        final courante = (b['cleVersion'] as num?)?.toInt() ?? 0;
        if (courante > 0) await noterVersionGroupe(conv, courante);
        if (conversationsChiffrees.value[conv] == null) {
          conversationsChiffrees.value = {...conversationsChiffrees.value, conv: _horloge()};
          await _db.customStatement(
            'INSERT OR IGNORE INTO e2ee_conversations (conv, depuis) VALUES (?, ?)',
            [conv, _horloge().millisecondsSinceEpoch],
          );
        }
        faits += 1;
      } on GroupeInvalide catch (e) {
        debugPrint('[E2EE] boîte du groupe $conv refusée : ${e.raison}');
      }
    }
    if (faits > 0) groupesMisAJour.value = groupesMisAJour.value + 1;
    return faits;
  }

  /// Scelle le trousseau entier pour les appareils membres en retard (boîte
  /// absente ou plus ancienne que la version courante) — ou pour tous, avec
  /// [tous]. Un administrateur sert tout le monde ; un simple membre, ses
  /// propres autres appareils. Rend le nombre de boîtes déposées.
  Future<int> distribuerTrousseau(int conversationID, {bool tous = false}) =>
      executer(() => _distribuer(conversationID, tous: tous));

  Future<int> _distribuer(int conversationID, {bool tous = false}) async {
    final me = await _moi();
    if (me == null) return 0;
    final etat = await _noterEtat(conversationID, await _gp.etat(conversationID));
    final courante = (etat['cleVersion'] as num?)?.toInt() ?? 0;
    if (courante < 1) return 0;
    await noterVersionGroupe(conversationID, courante);
    final versions = await _trousseauLocal(conversationID);
    if (versions.isEmpty || versions.last.n < courante) return 0; // je n'ai pas la courante
    // Qui sert la clé aux AUTRES membres : le serveur le dit (`peutDistribuer` :
    // administrateur, ou membre qui a activé). Repli sur le rôle pour un
    // serveur d'avant l'activation automatique.
    final admin = etat['peutDistribuer'] == true || ((etat['monRole'] as num?)?.toInt() ?? 0) >= 1;
    final identite = await _store.getIdentityKeyPair();
    final clair = ecrireTrousseau(conversationID, versions);
    final boites = <Map<String, Object>>[];
    for (final a in (etat['appareils'] as List? ?? const [])) {
      if (a is! Map) continue;
      final alanyaID = (a['alanyaID'] as num?)?.toInt();
      final appareilId = (a['appareilId'] as num?)?.toInt();
      final cle = a['identityKey'] as String?;
      final capacite = (a['capacite'] as num?)?.toInt() ?? 0;
      final versionBoite = (a['versionBoite'] as num?)?.toInt() ?? 0;
      if (alanyaID == null || appareilId == null || cle == null) continue;
      if (capacite < kE2eeCapaciteGroupes) continue;
      if (alanyaID == me.alanyaID && appareilId == me.appareilId) continue;
      if (!admin && alanyaID != me.alanyaID) continue;
      if (!tous && versionBoite >= courante) continue;
      // L'identité que cet appareil connaît déjà prime sur l'annonce : si
      // elles diffèrent, on ne scelle rien (alerte « clé changée » ailleurs).
      final connue = await _store.getIdentity(SignalProtocolAddress('$alanyaID', appareilId));
      if (connue != null && base64Encode(connue.serialize()) != cle) {
        debugPrint('[E2EE] identité de $alanyaID.$appareilId changée : pas de boîte');
        continue;
      }
      boites.add({
        'appareilId': appareilId,
        'versionMax': versions.last.n,
        'corps': await scellerBoite(
          clair,
          base64Decode(cle),
          ContexteBoite(
            conv: conversationID,
            destinataire: alanyaID,
            destinataireAppareil: appareilId,
            deposant: me.alanyaID,
            deposantAppareil: me.appareilId,
          ),
          identite,
        ),
      });
    }
    for (var i = 0; i < boites.length; i += _kBoitesParDepot) {
      final fin = i + _kBoitesParDepot < boites.length ? i + _kBoitesParDepot : boites.length;
      await _gp.deposer(conversationID, boites.sublist(i, fin));
    }
    return boites.length;
  }

  // ── Administrer ─────────────────────────────────────────────────────────

  /// État du groupe vu du serveur (version, rôle, activable ?).
  Future<Map<String, dynamic>> etatGroupe(int conversationID) async {
    return _noterEtat(conversationID, await _gp.etat(conversationID));
  }

  /// Chiffrement automatique : si le groupe n'est pas encore chiffré, l'active
  /// — il suffit que cet appareil soit prêt ; le serveur sert aux appareils
  /// des membres en retard un texte de remplacement. Appelé à
  /// l'ouverture du groupe. Rien pour un appareil que le chiffrement n'a pas
  /// inscrit ; au plus un essai toutes les 10 minutes par groupe ; jamais
  /// d'erreur (un groupe pas prêt reste simplement en clair).
  ///
  /// Rend `true` si le groupe est chiffré à la sortie.
  Future<bool> chiffrerGroupeSiPossible(int conversationID) async {
    if (_groupes == null || !_inscritEnMemoire || _arrierePlan) return false;
    if (await estGroupeChiffre(conversationID)) return true;
    final maintenant = _horloge();
    final dernier = _essaisActivationGroupe[conversationID];
    if (dernier != null && maintenant.difference(dernier) < _kDelaiEssaiActivation) return false;
    _essaisActivationGroupe[conversationID] = maintenant;
    try {
      final etat = await etatGroupe(conversationID);
      if (etat['e2eeSince'] != null) {
        // Déjà chiffré par un autre membre : relever la clé suffit.
        await entretenirGroupe(conversationID);
        return true;
      }
      if (etat['activable'] != null) return false;
      await activerGroupe(conversationID);
      debugPrint('[E2EE] groupe $conversationID chiffré automatiquement');
      return true;
    } on GroupeNonActivable catch (e) {
      debugPrint('[E2EE] groupe $conversationID pas encore chiffrable : ${e.motif}');
      return false;
    } catch (e) {
      debugPrint('[E2EE] chiffrement automatique du groupe $conversationID : $e');
      return false;
    }
  }

  /// Chiffre le groupe : le serveur crée la version 1, cet appareil tire K1
  /// s'il est celui qui a activé, et la distribue.
  /// Lève [GroupeNonActivable].
  Future<void> activerGroupe(int conversationID) async {
    final Map<String, dynamic> r;
    try {
      r = await _gp.activer(conversationID);
    } on TalkyException catch (e) {
      if (e.code == 'E2EE_NON_ACTIVABLE') {
        throw GroupeNonActivable('${_precision(e, 'motif') ?? e.code}');
      }
      rethrow;
    }
    await _noterEtat(conversationID, r);
    await executer(() async {
      if (r['cree'] == true && await _cleGroupe(conversationID, 1) == null) {
        await _rangerTrousseau(conversationID, [
          VersionCle(n: 1, cle: genererCleGroupe(), creeLe: _horloge().millisecondsSinceEpoch),
        ]);
      } else {
        await _releverBoites(conversationID);
      }
      final depuis = E2eeService._date(r['e2eeSince']) ?? _horloge();
      conversationsChiffrees.value = {...conversationsChiffrees.value, conversationID: depuis};
      await _db.customStatement(
        'INSERT INTO e2ee_conversations (conv, depuis) VALUES (?, ?) '
        'ON CONFLICT(conv) DO UPDATE SET depuis = excluded.depuis',
        [conversationID, depuis.millisecondsSinceEpoch],
      );
      await _distribuer(conversationID, tous: true);
    });
  }

  /// Nouvelle clé (administrateur) : après une exclusion, ou à la demande.
  /// L'exclu n'a plus d'appareil dans l'état du groupe : il ne reçoit pas la
  /// nouvelle clé et ne lit rien de ce qui suit.
  Future<void> tournerCleGroupe(int conversationID, {String motif = 'MANUEL'}) => executer(() async {
        for (var essai = 0; essai < 3; essai++) {
          final attendue = await versionGroupe(conversationID);
          try {
            final r = await _gp.nouvelleVersion(conversationID, attendue: attendue, motif: motif);
            final v = (r['version'] as num).toInt();
            await _rangerTrousseau(conversationID, [
              VersionCle(n: v, cle: genererCleGroupe(), creeLe: _horloge().millisecondsSinceEpoch),
            ]);
            await _distribuer(conversationID, tous: true);
            return;
          } on TalkyException catch (e) {
            final courante = (_precision(e, 'courante') as num?)?.toInt();
            if (e.code != 'E2EE_CLE_VERSION' || courante == null) rethrow;
            // Un autre administrateur a tourné entre-temps : on se met à jour.
            await noterVersionGroupe(conversationID, courante);
            await _releverBoites(conversationID);
          }
        }
      });

  /// Entretien à l'ouverture d'un groupe chiffré : relever ses boîtes, et
  /// servir les appareils membres en retard (nouveau membre, nouvel appareil).
  Future<void> entretenirGroupe(int conversationID) async {
    if (_groupes == null || !await estGroupeChiffre(conversationID)) return;
    try {
      await releverBoites(conversationID: conversationID);
      await distribuerTrousseau(conversationID);
    } catch (e) {
      debugPrint('[E2EE] entretien du groupe $conversationID : $e');
    }
  }

  /// Ce membre a quitté ou a été exclu (événement du serveur) : ses clés
  /// sont oubliées ici. Les messages déjà lus restent.
  Future<void> oublierGroupe(int conversationID) => executer(() async {
        _versionsGroupes.remove(conversationID);
        _etatsGroupes.remove(conversationID);
        await _db.customStatement('DELETE FROM e2ee_cles_groupe WHERE conv = ?', [conversationID]);
      });
}
