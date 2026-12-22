// Groupes chiffrés de bout en bout, à travers E2eeService : activation par un
// administrateur, boîtes, envoi, lecture, modification, exclusion et nouvelle
// clé. Faux serveur sans HTTP : il éprouve le protocole, pas le contrat.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/e2ee/e2ee_charge.dart';
import 'package:talky_flutter/core/e2ee/e2ee_coffre.dart';
import 'package:talky_flutter/core/e2ee/e2ee_database.dart';
import 'package:talky_flutter/core/e2ee/e2ee_notification.dart';
import 'package:talky_flutter/core/e2ee/e2ee_service.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';

import 'fakes/faux_serveur_e2ee.dart';

const conv = 7;

class FauxGroupe {
  FauxGroupe(this.serveur);
  final FauxServeur serveur;
  final Map<int, int> roles = {}; // alanyaID → rôle
  int cleVersion = 0;
  bool actif = false;
  int? createur; // le membre qui a activé
  String? pasPret; // motif de refus d'activation, null = activable
  int etats = 0; // demandes d'état reçues
  final Map<int, Map<String, dynamic>> boites = {}; // appareilId → boîte

  E2eeGroupePort port(int alanyaID, int appareilId) => _PortGroupe(this, alanyaID, appareilId);

  List<Map<String, dynamic>> appareils() => [
        for (final e in serveur.inscrits.entries)
          if (roles.containsKey(e.value.alanyaID) && e.value.bundle != null)
            {
              'appareilId': e.key,
              'alanyaID': e.value.alanyaID,
              'identityKey': e.value.bundle!['identityKey'],
              'capacite': e.value.bundle!['capacite'],
              'versionBoite': boites[e.key]?['versionMax'] ?? 0,
            },
      ];

  void exclure(int alanyaID) {
    roles.remove(alanyaID);
    boites.removeWhere((app, _) => serveur.inscrits[app]?.alanyaID == alanyaID);
  }
}

class _PortGroupe implements E2eeGroupePort {
  _PortGroupe(this.g, this.alanyaID, this.appareilId);
  final FauxGroupe g;
  final int alanyaID;
  final int appareilId;

  @override
  Future<Map<String, dynamic>> etat(int c) async {
    g.etats++;
    return {
      'conversationID': c,
      'cleVersion': g.cleVersion,
      'monRole': g.roles[alanyaID] ?? 0,
      'peutDistribuer': g.actif && ((g.roles[alanyaID] ?? 0) >= 1 || g.createur == alanyaID),
      'appareils': g.appareils(),
      'e2eeSince': g.actif ? '2026-12-14T10:00:00.000Z' : null,
      'activable': g.actif ? null : g.pasPret,
    };
  }

  @override
  Future<Map<String, dynamic>> activer(int c) async {
    final cree = !g.actif;
    g.actif = true;
    if (cree) {
      g.cleVersion = 1;
      g.createur = alanyaID;
    }
    g.serveur.e2eeSince = DateTime.utc(2026, 12, 14, 10);
    return {...await etat(c), 'cree': cree};
  }

  @override
  Future<Map<String, dynamic>> nouvelleVersion(int c, {required int attendue, required String motif}) async {
    expect(attendue, g.cleVersion);
    g.cleVersion += 1;
    return {'version': g.cleVersion};
  }

  @override
  Future<Map<String, dynamic>> deposer(int c, List<Map<String, Object>> boites) async {
    for (final b in boites) {
      final cible = b['appareilId'] as int;
      final membre = g.serveur.inscrits[cible]!.alanyaID;
      expect(g.roles.containsKey(membre), isTrue, reason: 'boîte pour un non-membre');
      g.boites[cible] = {
        'conversationID': c,
        'deposant': alanyaID,
        'deposantAppareil': appareilId,
        'deposantIdentite': g.serveur.inscrits[appareilId]!.bundle!['identityKey'],
        'versionMax': b['versionMax'],
        'corps': b['corps'],
      };
    }
    return {'deposees': boites.length};
  }

  @override
  Future<Map<String, dynamic>> boites({int? conversationID}) async {
    final b = g.boites[appareilId];
    if (b == null || !g.roles.containsKey(alanyaID)) return {'boites': []};
    return {
      'boites': [
        {...b, 'cleVersion': g.cleVersion},
      ],
    };
  }
}

E2eeService telephone(FauxServeur s, FauxGroupe g, int alanyaID, int appareilId) => E2eeService(
      db: E2eeDatabase(NativeDatabase.memory()),
      cleDuCoffre: CleDuCoffreMemoire(),
      api: s.port(alanyaID, appareilId),
      groupes: g.port(alanyaID, appareilId),
    );

Map<String, dynamic> livrer(EnvoiChiffre e, {required int emetteur, required int appareil, required String clientId, int? msgID}) => {
      'senderID': emetteur,
      'conversationID': conv,
      'clientId': clientId,
      if (msgID != null) 'msgID': msgID,
      'enc_version': 1,
      'body': {...e.body, 'senderAppareilId': appareil},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    LocaleController(); // previewForMedia lit l'instance
  });

  late FauxServeur s;
  late FauxGroupe g;
  late E2eeService admin, bob, carol;

  setUp(() async {
    s = FauxServeur();
    g = FauxGroupe(s)..roles.addAll({1: 2, 2: 0, 3: 0});
    admin = telephone(s, g, 1, 11);
    bob = telephone(s, g, 2, 21);
    carol = telephone(s, g, 3, 31);
    for (final (t, id) in [(admin, 1), (bob, 2), (carol, 3)]) {
      expect(await t.synchroniser(id), SynchroE2ee.publie);
    }
  });

  test('activation, boîtes, envoi et lecture par tous', () async {
    await admin.activerGroupe(conv);
    expect(g.cleVersion, 1);
    expect(g.boites.keys.toSet(), {21, 31}, reason: 'une boîte par appareil des autres membres');
    expect(await admin.estChiffree(conv), isTrue);

    // Bob et Carol relèvent leur boîte, puis lisent l'administrateur.
    expect(await bob.releverBoites(), 1);
    final envoi = await admin.chiffrer(conversationID: conv, moi: 1, charge: const ChargeE2ee(id: 'c1', conv: conv, texte: 'Bonjour le groupe'));
    expect(envoi!.envelopes, isEmpty);
    expect(envoi.body['cleVersion'], '1');
    final pourBob = await bob.dechiffrer(livrer(envoi, emetteur: 1, appareil: 11, clientId: 'c1'));
    expect(pourBob.texte, 'Bonjour le groupe');
    // Carol n'a pas relevé : la lecture va chercher la boîte d'elle-même.
    final pourCarol = await carol.dechiffrer(livrer(envoi, emetteur: 1, appareil: 11, clientId: 'c1'));
    expect(pourCarol.texte, 'Bonjour le groupe');

    // Bob répond ; l'administrateur et Carol le lisent (identité de Bob
    // apprise par l'état du groupe).
    final reponse = await bob.chiffrer(conversationID: conv, moi: 2, charge: const ChargeE2ee(id: 'c2', conv: conv, texte: 'Salut'));
    expect((await admin.dechiffrer(livrer(reponse!, emetteur: 2, appareil: 21, clientId: 'c2'))).texte, 'Salut');
    expect((await carol.dechiffrer(livrer(reponse, emetteur: 2, appareil: 21, clientId: 'c2'))).texte, 'Salut');
  });

  test('un membre ne peut pas se faire passer pour un autre', () async {
    await admin.activerGroupe(conv);
    final envoi = await bob.chiffrer(conversationID: conv, moi: 2, charge: const ChargeE2ee(id: 'c3', conv: conv, texte: 'faux'));
    // Le serveur (ou Bob) prétend que c'est Carol qui écrit.
    expect(
      () => admin.dechiffrer(livrer(envoi!, emetteur: 3, appareil: 31, clientId: 'c3')),
      throwsA(isA<E2eeIndechiffrable>()),
    );
  });

  test('modification : rescellée au format de groupe, relue par les membres', () async {
    await admin.activerGroupe(conv);
    s.reponseRescellement = (p) => {'ok': true, 'editedAt': '2026-12-14T10:05:00.000Z'};
    final r = await admin.resceller(conversationID: conv, msgID: 900, moi: 1, texte: 'corrigé', edition: true);
    expect(r.ok, isTrue);
    final p = s.rescellements.single;
    expect((p['body'] as Map)['cleVersion'], '1');
    final lu = await bob.dechiffrer({
      'senderID': 1,
      'conversationID': conv,
      'clientId': 'srv_900',
      'msgID': 900,
      'body': {...(p['body'] as Map), 'senderAppareilId': 11},
    });
    expect(lu.texte, 'corrigé');
  });

  test('exclusion : nouvelle version, l’exclu ne lit plus rien', () async {
    await admin.activerGroupe(conv);
    await carol.releverBoites();
    g.exclure(3);
    await admin.tournerCleGroupe(conv, motif: 'EXCLUSION');
    expect(g.cleVersion, 2);
    expect(g.boites.keys.toSet(), {21});

    final envoi = await admin.chiffrer(conversationID: conv, moi: 1, charge: const ChargeE2ee(id: 'c4', conv: conv, texte: 'sans Carol'));
    expect(envoi!.body['cleVersion'], '2');
    expect((await bob.dechiffrer(livrer(envoi, emetteur: 1, appareil: 11, clientId: 'c4'))).texte, 'sans Carol');
    expect(
      () => carol.dechiffrer(livrer(envoi, emetteur: 1, appareil: 11, clientId: 'c4')),
      throwsA(isA<E2eeIndechiffrable>()),
    );
  });

  test('nouveau membre : reçoit tout le trousseau, lit l’historique', () async {
    await admin.activerGroupe(conv);
    final ancien = await admin.chiffrer(conversationID: conv, moi: 1, charge: const ChargeE2ee(id: 'c5', conv: conv, texte: 'avant'));
    final dan = telephone(s, g, 4, 41);
    await dan.synchroniser(4);
    g.roles[4] = 0;
    expect(await admin.distribuerTrousseau(conv), 1, reason: 'seul Dan est en retard');
    expect((await dan.dechiffrer(livrer(ancien!, emetteur: 1, appareil: 11, clientId: 'c5'))).texte, 'avant');
  });

  test('chiffrement automatique : un simple membre active, distribue, tous lisent', () async {
    expect(await bob.chiffrerGroupeSiPossible(conv), isTrue);
    expect(g.createur, 2);
    expect(g.boites.keys.toSet(), {11, 31}, reason: 'celui qui active sert la clé à tous les autres');
    expect(await admin.releverBoites(), 1);
    final envoi = await bob.chiffrer(conversationID: conv, moi: 2, charge: const ChargeE2ee(id: 'a1', conv: conv, texte: 'tout seul'));
    expect(envoi!.body['cleVersion'], '1');
    expect((await admin.dechiffrer(livrer(envoi, emetteur: 2, appareil: 21, clientId: 'a1'))).texte, 'tout seul');
    expect((await carol.dechiffrer(livrer(envoi, emetteur: 2, appareil: 21, clientId: 'a1'))).texte, 'tout seul');

    // Déjà chiffré : rien de plus à demander au serveur.
    final avant = g.etats;
    expect(await bob.chiffrerGroupeSiPossible(conv), isTrue);
    expect(g.etats, avant);
  });

  test('groupe pas prêt : reste en clair, redemandé au plus toutes les 10 minutes', () async {
    var maintenant = DateTime(2026, 12, 22, 12);
    final dave = E2eeService(
      db: E2eeDatabase(NativeDatabase.memory()),
      cleDuCoffre: CleDuCoffreMemoire(),
      api: s.port(1, 12),
      groupes: g.port(1, 12),
      horloge: () => maintenant,
    );
    expect(await dave.synchroniser(1), SynchroE2ee.publie);
    g.pasPret = 'CAPACITE_INSUFFISANTE';
    expect(await dave.chiffrerGroupeSiPossible(conv), isFalse);
    expect(g.actif, isFalse);

    // Tout le monde est prêt, mais l'essai est trop récent : pas de requête.
    g.pasPret = null;
    final avant = g.etats;
    maintenant = maintenant.add(const Duration(minutes: 5));
    expect(await dave.chiffrerGroupeSiPossible(conv), isFalse);
    expect(g.etats, avant);

    maintenant = maintenant.add(const Duration(minutes: 6));
    expect(await dave.chiffrerGroupeSiPossible(conv), isTrue);
    expect(g.actif, isTrue);
  });

  test('un simple membre ne distribue qu’à ses propres appareils', () async {
    await admin.activerGroupe(conv);
    await bob.releverBoites();
    g.boites.clear();
    expect(await bob.distribuerTrousseau(conv), 0);
    expect(g.boites, isEmpty);
    expect(jsonEncode(g.cleVersion), '1');
  });

  group('Notifications (isolate des notifications)', () {
    late Directory dossier;
    late CleDuCoffreMemoire cleBob;
    late E2eeDatabase dbApp, dbFond;
    late E2eeService bobApp;

    E2eeDatabase ouvrir() => E2eeDatabase(NativeDatabase(
          File('${dossier.path}/alanya_e2ee.sqlite'),
          setup: (db) => db.execute('PRAGMA busy_timeout = 5000'),
        ));

    setUp(() async {
      dossier = Directory.systemTemp.createTempSync('e2ee_notif_groupe_');
      cleBob = CleDuCoffreMemoire();
      dbApp = ouvrir();
      bobApp = E2eeService(db: dbApp, cleDuCoffre: cleBob, api: s.port(2, 22), groupes: g.port(2, 22));
      expect(await bobApp.synchroniser(2), SynchroE2ee.publie);
      dbFond = ouvrir();
    });

    tearDown(() async {
      await dbFond.close();
      await dbApp.close();
      dossier.deleteSync(recursive: true);
    });

    Future<String?> pousser(E2eeService fond, Map<String, dynamic> ligne) {
      final msgID = ligne['msgID'] as int;
      return NotificationChiffree(
        service: fond,
        api: s.port(2, 22),
        relectures: 0,
        ligneHistorique: (c, m) async => c == conv && m == msgID ? ligne : null,
        remplacer: (c, m, t) async => true,
      ).traiter({'msgID': '$msgID', 'conversationId': '$conv', 'clientId': ligne['clientId'], 'enc': '1'});
    }

    test('ligne lue par l’historique, ouverte sans le réseau du groupe', () async {
      await admin.activerGroupe(conv);
      // L'app a lu un premier message : la clé et l'identité de l'auteur
      // (apprise par l'état du groupe) sont en base.
      final premier = await admin.chiffrer(conversationID: conv, moi: 1, charge: const ChargeE2ee(id: 'n1', conv: conv, texte: 'un'));
      expect((await bobApp.dechiffrer(livrer(premier!, emetteur: 1, appareil: 11, clientId: 'n1', msgID: 501))).texte, 'un');

      final fond = E2eeService.arrierePlan(db: dbFond, cleDuCoffre: cleBob, api: s.port(2, 22));
      final second = await admin.chiffrer(conversationID: conv, moi: 1, charge: const ChargeE2ee(id: 'n2', conv: conv, texte: 'deux'));
      final ligne = {...livrer(second!, emetteur: 1, appareil: 11, clientId: 'n2', msgID: 502), 'type': 0};
      expect(await pousser(fond, ligne), 'deux');
      // L'app relit ensuite le même message sans peine.
      expect((await bobApp.dechiffrer(ligne)).texte, 'deux');
    });

    test('clé tournée pendant que l’app dort : la boîte est relevée depuis la notification', () async {
      await admin.activerGroupe(conv);
      expect(await bobApp.releverBoites(), 1);
      await admin.tournerCleGroupe(conv);
      expect(g.cleVersion, 2);

      final fond = E2eeService.arrierePlan(
        db: dbFond,
        cleDuCoffre: cleBob,
        api: s.port(2, 22),
        groupes: g.port(2, 22),
      );
      final envoi = await admin.chiffrer(conversationID: conv, moi: 1, charge: const ChargeE2ee(id: 'n3', conv: conv, texte: 'v2'));
      expect(envoi!.body['cleVersion'], '2');
      final ligne = {...livrer(envoi, emetteur: 1, appareil: 11, clientId: 'n3', msgID: 503), 'type': 0};
      expect(await pousser(fond, ligne), 'v2');
    });

    test('une ligne à deux déjà livrée n’est pas rouverte par l’historique', () async {
      final fond = E2eeService.arrierePlan(db: dbFond, cleDuCoffre: cleBob, api: s.port(2, 22));
      final ligne = {'msgID': 504, 'conversationID': conv, 'senderID': 1, 'clientId': 'n4', 'body': {'ct': 'x', 'nonce': 'y', 'senderAppareilId': 11}, 'envelope': {'wrappedKey': 'z', 'envType': 1}};
      expect(await pousser(fond, ligne), isNull);
    });
  });
}
