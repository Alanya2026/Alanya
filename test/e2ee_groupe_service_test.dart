// Groupes chiffrés de bout en bout, à travers E2eeService : activation par un
// administrateur, boîtes, envoi, lecture, modification, exclusion et nouvelle
// clé. Faux serveur sans HTTP : il éprouve le protocole, pas le contrat.
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/e2ee/e2ee_charge.dart';
import 'package:talky_flutter/core/e2ee/e2ee_coffre.dart';
import 'package:talky_flutter/core/e2ee/e2ee_database.dart';
import 'package:talky_flutter/core/e2ee/e2ee_service.dart';

import 'fakes/faux_serveur_e2ee.dart';

const conv = 7;

class FauxGroupe {
  FauxGroupe(this.serveur);
  final FauxServeur serveur;
  final Map<int, int> roles = {}; // alanyaID → rôle
  int cleVersion = 0;
  bool actif = false;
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
  Future<Map<String, dynamic>> etat(int c) async => {
        'conversationID': c,
        'cleVersion': g.cleVersion,
        'monRole': g.roles[alanyaID] ?? 0,
        'appareils': g.appareils(),
        'e2eeSince': g.actif ? '2026-12-14T10:00:00.000Z' : null,
      };

  @override
  Future<Map<String, dynamic>> activer(int c) async {
    final cree = !g.actif;
    g.actif = true;
    if (cree) g.cleVersion = 1;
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

  test('un simple membre ne distribue qu’à ses propres appareils', () async {
    await admin.activerGroupe(conv);
    await bob.releverBoites();
    g.boites.clear();
    expect(await bob.distribuerTrousseau(conv), 0);
    expect(g.boites, isEmpty);
    expect(jsonEncode(g.cleVersion), '1');
  });
}
