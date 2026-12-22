import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:talky_flutter/core/config/app_niveau.dart';
import 'package:talky_flutter/core/e2ee/e2ee_charge.dart';
import 'package:talky_flutter/core/e2ee/e2ee_coffre.dart';
import 'package:talky_flutter/core/e2ee/e2ee_database.dart';
import 'package:talky_flutter/core/e2ee/e2ee_notification.dart';
import 'package:talky_flutter/core/e2ee/e2ee_service.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';
import 'package:talky_flutter/core/utils/sticker_payload.dart';

import 'fakes/faux_serveur_e2ee.dart';

/// Le texte des messages chiffrés dans leur notification (Android) : un seul
/// déchiffreur à la fois, chaque enveloppe ouverte une seule fois, et
/// l'isolate des notifications qui ne touche jamais à l'état Signal au-delà
/// d'un déchiffrement.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    LocaleController(); // previewForMedia lit l'instance
  });

  late Directory dossier;
  late FauxServeur serveur;
  late Telephone alice;
  late CleDuCoffreMemoire cleBob;
  late E2eeDatabase dbApp, dbFond;
  late E2eeService app, fond;

  E2eeDatabase ouvrir() => E2eeDatabase(NativeDatabase(
        File('${dossier.path}/alanya_e2ee.sqlite'),
        setup: (db) => db.execute('PRAGMA busy_timeout = 5000'),
      ));

  setUp(() async {
    dossier = Directory.systemTemp.createTempSync('e2ee_notif_');
    serveur = FauxServeur()..e2eeSince = DateTime(2026, 12, 1);
    alice = Telephone(serveur, 1, 11);
    cleBob = CleDuCoffreMemoire();
    dbApp = ouvrir();
    app = E2eeService(db: dbApp, cleDuCoffre: cleBob, api: serveur.port(2, 21));
    expect(await alice.service.synchroniser(1), SynchroE2ee.publie);
    expect(await app.synchroniser(2), SynchroE2ee.publie);
    // Deuxième connexion sur le même fichier : l'isolate des notifications.
    dbFond = ouvrir();
    fond = E2eeService.arrierePlan(db: dbFond, cleDuCoffre: cleBob, api: serveur.port(2, 21));
  });

  tearDown(() async {
    await dbFond.close();
    await dbApp.close();
    dossier.deleteSync(recursive: true);
  });

  /// Alice écrit [texte] ; la ligne telle que le serveur la sert à Bob.
  Future<Map<String, dynamic>> ecrire(int msgID, String texte, {int type = 0, String? id}) async {
    final clientId = 'c$msgID';
    final envoi = (await alice.service.chiffrer(
      conversationID: 7,
      moi: 1,
      charge: ChargeE2ee(id: id ?? clientId, conv: 7, texte: texte),
    ))!;
    return {
      ...serveur.livrer(envoi: envoi, emetteur: 1, appareilEmetteur: 11, appareil: 21, clientId: clientId)!,
      'msgID': msgID,
      'type': type,
    };
  }

  Future<int> compter(E2eeDatabase db, String table) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM $table').getSingle()).read<int>('n');

  group('Déchiffré une fois', () {
    test('relu ensuite depuis e2ee_lus, sans libsignal', () async {
      final ligne = await ecrire(101, 'bonjour Bob');
      expect((await fond.dechiffrer(ligne)).texte, 'bonjour Bob');

      // Plus aucune session : seule la relecture peut encore répondre.
      await dbApp.customStatement('DELETE FROM e2ee_sessions');
      expect((await app.dechiffrer(ligne)).texte, 'bonjour Bob');
      expect((await fond.dechiffrer(ligne)).texte, 'bonjour Bob');
    });

    test('une enveloppe modifiée est redéchiffrée', () async {
      final ligne = await ecrire(102, 'avant');
      expect((await app.dechiffrer(ligne)).texte, 'avant');

      final modif = await ecrire(102, 'après', id: ChargeE2ee.idRescellement(102));
      expect(modif['envelope'], isNot(ligne['envelope']));
      expect((await fond.dechiffrer(modif)).texte, 'après');
      // L'ancienne enveloppe relit toujours l'ancien texte.
      expect((await app.dechiffrer(ligne)).texte, 'avant');
      final deja = await fond.chargeDejaLue(msgID: 102, conversationID: 7);
      expect(deja, isNotNull);
    });

    test('la ligne rangée ne contient pas le texte en clair', () async {
      await app.dechiffrer(await ecrire(103, 'secret bien gardé'));
      final rows = await dbApp.customSelect('SELECT charge FROM e2ee_lus').get();
      expect(rows, hasLength(1));
      final brut = utf8.decode(rows.single.read<List<int>>('charge'), allowMalformed: true);
      expect(brut, isNot(contains('secret')));
    });

    test('déconnexion : e2ee_lus vidée avec le reste', () async {
      await app.dechiffrer(await ecrire(104, 'à oublier'));
      expect(await compter(dbApp, 'e2ee_lus'), 1);
      await app.oublier();
      expect(await compter(dbApp, 'e2ee_lus'), 0);
    });
  });

  group('Isolate des notifications', () {
    test('coffre sans clé : abandon, identité et sessions intactes', () async {
      final ligne = await ecrire(201, 'toujours lisible');
      final identites = await compter(dbApp, 'e2ee_identite');
      final prekeys = await compter(dbApp, 'e2ee_prekeys');
      expect(identites, 1);

      final sansCle = E2eeService.arrierePlan(
        db: dbFond,
        cleDuCoffre: CleDuCoffreMemoire(), // Keystore illisible
        api: serveur.port(2, 21),
      );
      await expectLater(sansCle.dechiffrer(ligne), throwsA(isA<CoffreSansCle>()));
      expect(await compter(dbApp, 'e2ee_identite'), identites);
      expect(await compter(dbApp, 'e2ee_prekeys'), prekeys);
      expect(await compter(dbApp, 'e2ee_lus'), 0);

      // L'app, elle, lit le message.
      expect((await app.dechiffrer(ligne)).texte, 'toujours lisible');
    });

    test('ni synchronisation, ni chiffrement, ni oubli', () async {
      expect(await fond.synchroniser(2), SynchroE2ee.echec);
      await expectLater(
        fond.chiffrer(conversationID: 7, moi: 2, charge: const ChargeE2ee(id: 'x', conv: 7, texte: 'x')),
        throwsStateError,
      );
      await expectLater(fond.oublier(), throwsStateError);
      expect(await compter(dbApp, 'e2ee_identite'), 1);
    });

    test('deux services sur le même fichier, rafale en parallèle : tout se lit, le cliquet tient', () async {
      final lignes = [for (var i = 0; i < 6; i++) await ecrire(300 + i, 'rafale $i')];
      // L'app et l'isolate des notifications ouvrent les mêmes messages en
      // même temps, dans des ordres différents.
      final resultats = await Future.wait([
        for (final l in lignes) app.dechiffrer(l),
        for (final l in lignes.reversed) fond.dechiffrer(l),
      ]);
      for (var i = 0; i < 6; i++) {
        expect(resultats[i].texte, 'rafale $i');
        expect(resultats[11 - i].texte, 'rafale $i');
      }
      expect(await compter(dbApp, 'e2ee_lus'), 6);

      // La suite de la conversation reste lisible dans les deux sens.
      final suite = await ecrire(310, 'après la rafale');
      expect((await app.dechiffrer(suite)).texte, 'après la rafale');
      final reponse = (await app.chiffrer(
        conversationID: 7,
        moi: 2,
        charge: const ChargeE2ee(id: 'r1', conv: 7, texte: 'bien reçu'),
      ))!;
      final pourAlice = serveur.livrer(envoi: reponse, emetteur: 2, appareilEmetteur: 21, appareil: 11, clientId: 'r1')!;
      expect((await alice.service.dechiffrer(pourAlice)).texte, 'bien reçu');
      final encore = await ecrire(311, 'encore');
      expect((await fond.dechiffrer(encore)).texte, 'encore');
    });

    test('poussée : la ligne en attente est ouverte et son texte posé', () async {
      final ligne = await ecrire(401, 'texte de la notif');
      serveur.enAttente = (apres) => {
            'messages': [if (apres < 401) ligne],
            'hasMore': false,
          };
      final poses = <(int, int, String)>[];
      final texte = await NotificationChiffree(
        service: fond,
        api: serveur.port(2, 21),
        remplacer: (c, m, t) async {
          poses.add((c, m, t));
          return true;
        },
      ).traiter({'msgID': '401', 'conversationId': '7', 'clientId': 'c401', 'enc': '1'});
      expect(texte, 'texte de la notif');
      expect(poses, [(7, 401, 'texte de la notif')]);
      // L'app reçoit ensuite le même message : relu, pas rouvert.
      expect((await app.dechiffrer(ligne)).texte, 'texte de la notif');
    });

    test('poussée : déjà ouvert par l\'app, le texte vient de e2ee_lus', () async {
      final ligne = await ecrire(402, 'ouvert par l\'app');
      await app.dechiffrer(ligne);
      var demandes = 0;
      serveur.enAttente = (_) {
        demandes++;
        return const {'messages': [], 'hasMore': false};
      };
      String? pose;
      await NotificationChiffree(
        service: fond,
        api: serveur.port(2, 21),
        remplacer: (c, m, t) async {
          pose = t;
          return true;
        },
      ).traiter({'msgID': '402', 'conversationId': '7', 'enc': '1'});
      expect(pose, 'ouvert par l\'app');
      expect(demandes, 0, reason: 'rien à demander au serveur');
    });

    test('poussée : panne réseau, libellé neutre', () async {
      await ecrire(403, 'jamais affiché');
      var poses = 0;
      final notif = NotificationChiffree(
        service: fond,
        api: E2eeApiArrierePlan(
          apiBase: 'https://exemple.test/api',
          jeton: 'j',
          client: MockClient((_) async => throw http.ClientException('hors ligne')),
        ),
        remplacer: (c, m, t) async {
          poses++;
          return true;
        },
        intervalleRelecture: Duration.zero,
      );
      await expectLater(
        notif.traiter({'msgID': '403', 'conversationId': '7', 'enc': '1'}),
        throwsA(isA<http.ClientException>()),
      );
      expect(poses, 0);
    });

    test('poussée : vue unique, libellé neutre', () async {
      final ligne = {...await ecrire(404, 'légende'), 'type': 1, 'isViewOnce': 1};
      serveur.enAttente = (_) => {'messages': [ligne], 'hasMore': false};
      var poses = 0;
      final texte = await NotificationChiffree(
        service: fond,
        api: serveur.port(2, 21),
        remplacer: (c, m, t) async {
          poses++;
          return true;
        },
      ).traiter({'msgID': '404', 'conversationId': '7', 'enc': '1'});
      expect(texte, isNull);
      expect(poses, 0);
      // Rangé quand même : l'app le relira, avec sa marque de vue unique.
      final deja = await fond.chargeDejaLue(msgID: 404, conversationID: 7);
      expect(deja!.lu.vueUnique, isTrue);
    });
  });

  group('Aperçu', () {
    late final l10n = resolveL10n();
    ChargeE2ee c(String? texte, {MediaE2ee? media}) => ChargeE2ee(id: 'x', conv: 7, texte: texte, media: media);

    test('texte, tronqué à 100 caractères', () {
      expect(apercuNotificationE2ee(c('salut'), type: 0, vueUnique: false), 'salut');
      final long = 'é' * 150;
      final apercu = apercuNotificationE2ee(c(long), type: 0, vueUnique: false)!;
      expect(apercu.runes.length, 101);
      expect(apercu.endsWith('…'), isTrue);
      expect(apercuNotificationE2ee(c('   '), type: 0, vueUnique: false), isNull);
    });

    test('média : libellé, et légende quand il y en a une', () {
      expect(apercuNotificationE2ee(c(null), type: 1, vueUnique: false), l10n.photo);
      expect(apercuNotificationE2ee(c('à la plage'), type: 1, vueUnique: false), '${l10n.photo} · à la plage');
      expect(apercuNotificationE2ee(c(null), type: 3, vueUnique: false), l10n.audio);
      expect(
        apercuNotificationE2ee(c(null, media: const MediaE2ee(cle: 'k', nom: 'devis.pdf')), type: 4, vueUnique: false),
        l10n.fileWithName('devis.pdf'),
      );
    });

    test('vue unique : libellé neutre', () {
      expect(apercuNotificationE2ee(c('caché'), type: 1, vueUnique: true), isNull);
      expect(apercuNotificationE2ee(c('caché'), type: 0, vueUnique: true), isNull);
    });

    test('position, contact et sticker : jamais le JSON', () {
      final position = apercuNotificationE2ee(
        c(jsonEncode({'lat': 4.05, 'lng': 9.7, 'name': 'Marché central'})),
        type: 5,
        vueUnique: false,
      )!;
      expect(position, contains('Marché central'));
      expect(position, isNot(contains('lat')));
      final sticker = '{"v":1,"pack":"p","id":"s","emoji":"😂"}';
      expect(
        apercuNotificationE2ee(c(sticker), type: kStickerMessageType, vueUnique: false),
        stickerPreviewLabel(sticker),
      );
      final contact = apercuNotificationE2ee(c(jsonEncode({'alanyaID': 5, 'nom': 'Awa'})), type: 7, vueUnique: false)!;
      expect(contact, contains('Awa'));
      expect(contact, isNot(contains('alanyaID')));
    });
  });

  group('Jetons de l\'isolate des notifications', () {
    test('401 : un seul rafraîchissement, jeton neuf gardé en mémoire', () async {
      final appels = <String>[];
      final client = MockClient((req) async {
        appels.add('${req.method} ${req.url.path} ${req.headers['Authorization'] ?? ''}');
        if (req.url.path.endsWith('/auth/refresh')) {
          expect(jsonDecode(req.body), {'refreshToken': 'r', 'niveauApp': kNiveauApp});
          expect(req.headers[kEnTeteNiveauApp], '$kNiveauApp');
          return http.Response(jsonEncode({'accessToken': 'neuf'}), 200);
        }
        if (req.headers['Authorization'] == 'Bearer neuf') {
          return http.Response(jsonEncode({'messages': [], 'hasMore': false, 'cursor': 9}), 200);
        }
        return http.Response('{"code":"TOKEN_EXPIRED"}', 401);
      });
      final api = E2eeApiArrierePlan(apiBase: 'https://exemple.test/api/', jeton: 'vieux', jetonRafraichissement: 'r', client: client);
      final page = await api.enAttente(apres: 8);
      expect(page['cursor'], 9);
      expect(appels, [
        'GET /api/e2ee/en-attente Bearer vieux',
        'POST /api/auth/refresh ',
        'GET /api/e2ee/en-attente Bearer neuf',
      ]);
    });

    test('401 et rafraîchissement refusé : échec, sans boucle', () async {
      var refresh = 0;
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/auth/refresh')) {
          refresh++;
          return http.Response('{}', 401);
        }
        return http.Response('{}', 401);
      });
      final api = E2eeApiArrierePlan(apiBase: 'https://exemple.test/api', jeton: 'vieux', jetonRafraichissement: 'r', client: client);
      await expectLater(api.enAttente(apres: 1), throwsA(isA<http.ClientException>()));
      await expectLater(api.enAttente(apres: 1), throwsA(isA<http.ClientException>()));
      expect(refresh, 1);
    });

    test('rien d\'autre que en-attente', () async {
      final api = E2eeApiArrierePlan(apiBase: 'https://exemple.test/api', jeton: 'j');
      await expectLater(api.etat(), throwsUnsupportedError);
      await expectLater(api.publier(const {}), throwsUnsupportedError);
      expect(() => api.demanderRenvoi(const [1]), throwsUnsupportedError);
    });
  });
}
