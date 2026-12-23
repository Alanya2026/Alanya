// Faux serveur des groupes chiffrés (rôles, version de clé, boîtes), sans
// HTTP : partagé par les tests du service et du dépôt.
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/e2ee/e2ee_service.dart';

import 'faux_serveur_e2ee.dart';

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
