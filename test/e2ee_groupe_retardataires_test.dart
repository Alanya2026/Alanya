// Groupes chiffrés malgré les retardataires, côté dépôt : un appareil resté
// sur une application trop ancienne a reçu, à la place des messages du
// groupe, le texte de remplacement du serveur. Une fois à jour et la clé du
// groupe reçue, il redemande ces messages et les déchiffre ; et un appareil
// qui détient la clé la dépose à celui qui l'attend (`e2ee:boite-attendue`).
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/e2ee/e2ee_affichage.dart';
import 'package:talky_flutter/core/e2ee/e2ee_charge.dart';
import 'package:talky_flutter/core/e2ee/e2ee_coffre.dart';
import 'package:talky_flutter/core/e2ee/e2ee_database.dart';
import 'package:talky_flutter/core/e2ee/e2ee_fichier.dart';
import 'package:talky_flutter/core/e2ee/e2ee_service.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';

import 'fakes/chat_test_harness.dart';
import 'fakes/fake_chat_api.dart';
import 'fakes/faux_groupe_e2ee.dart';
import 'fakes/faux_serveur_e2ee.dart';

/// Historique servi comme le vrai serveur : bornes `before` / `after` sur le
/// numéro, du plus récent au plus ancien, `limit` lignes au plus.
class HistoriqueBorne extends FakeChatApi {
  final List<({int? before, int? after})> pages = [];

  @override
  Future<List<dynamic>> getMessages(int conversID, {int limit = 50, int? before, int? after}) async {
    pages.add((before: before, after: after));
    final tout = (messagesByConv[conversID] ?? const [])
        .cast<Map<String, dynamic>>()
        .where((m) {
          final id = m['msgID'] as int;
          return (before == null || id < before) && (after == null || id > after);
        })
        .toList()
      ..sort((a, b) => (b['msgID'] as int).compareTo(a['msgID'] as int));
    return tout.take(limit).toList().reversed.toList();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    LocaleController();
  });

  const conv = ChatTestHarness.convId;
  const moiId = ChatTestHarness.myId; // le retardataire, appareil 11
  const adminId = ChatTestHarness.otherId; // l'administrateur, appareil 21
  late ChatTestHarness h;
  late HistoriqueBorne api;
  late FauxServeur s;
  late FauxGroupe g;
  late E2eeService moi, admin;

  E2eeService telephone(int alanyaID, int appareilId) => E2eeService(
        db: E2eeDatabase(NativeDatabase.memory()),
        cleDuCoffre: CleDuCoffreMemoire(),
        api: s.port(alanyaID, appareilId),
        groupes: g.port(alanyaID, appareilId),
      );

  Future<void> attendre(Future<bool> Function() condition, {String raison = ''}) async {
    for (var i = 0; i < 300; i++) {
      if (await condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('délai dépassé : $raison');
  }

  Future<String?> contenuDe(int msgID) async {
    final m = (await h.messages()).where((m) => m.msgID == msgID).toList();
    return m.isEmpty ? null : m.first.content;
  }

  /// La ligne chiffrée telle que le serveur la sert à un appareil à jour.
  Future<Map<String, dynamic>> chiffreParAdmin(int msgID, String texte) async {
    final e = (await admin.chiffrer(
      conversationID: conv,
      moi: adminId,
      charge: ChargeE2ee(id: 'a$msgID', conv: conv, texte: texte),
    ))!;
    return {
      'msgID': msgID,
      'conversationID': conv,
      'senderID': adminId,
      'clientId': 'a$msgID',
      'type': 0,
      'status': 1,
      'sendAt': DateTime.utc(2026, 12, 23, 10, 0, msgID % 60).toIso8601String(),
      'enc_version': 1,
      'body': {...e.body, 'senderAppareilId': 21},
    };
  }

  /// La même ligne servie à une application trop ancienne
  /// (`utils/groupeRetardataires.remplacement` côté serveur).
  Map<String, dynamic> remplacement(Map<String, dynamic> m) => {
        'msgID': m['msgID'],
        'conversationID': conv,
        'senderID': m['senderID'],
        'clientId': m['clientId'],
        'type': 0,
        'status': 1,
        'sendAt': m['sendAt'],
        'content': kE2eeTexteRemplacement,
        'enc_version': 0,
        'e2eeRemplace': 1,
      };

  setUp(() async {
    api = HistoriqueBorne();
    h = ChatTestHarness();
    await h.setUp(api: api);
    s = FauxServeur();
    g = FauxGroupe(s)..roles.addAll({adminId: 2, moiId: 0});
    admin = telephone(adminId, 21);
    expect(await admin.synchroniser(adminId), SynchroE2ee.publie);
    await admin.activerGroupe(conv);
  });

  tearDown(() async {
    E2eeService.instancePourTest = null;
    await h.tearDown();
  });

  test('le texte de remplacement n\'est pas un vrai texte', () {
    expect(e2eeEstTexteReel(kE2eeTexteRemplacement), isFalse);
    expect(e2eeEstTexteReel('Bonjour'), isTrue);
  });

  test('messages reçus avant la mise à jour : relus une fois la clé reçue, pas avant', () async {
    // Mon appareil, encore ancien, reçoit le texte de remplacement.
    final serveur = [
      for (final (id, t) in [(601, 'premier'), (602, 'deuxième'), (603, 'troisième')]) await chiffreParAdmin(id, t),
    ];
    for (final m in serveur) {
      h.api.emit('message:received', remplacement(m));
    }
    await attendre(() async => await contenuDe(603) == kE2eeTexteRemplacement, raison: 'remplacements rangés');
    api.messagesByConv[conv] = serveur;

    // Mise à jour : l'appareil publie ses clés, mais n'a pas encore sa boîte.
    moi = telephone(moiId, 11);
    E2eeService.instancePourTest = moi;
    expect(await moi.synchroniser(moiId), SynchroE2ee.publie);
    expect(await h.repo.rechargerMessagesRemplaces(), 0, reason: 'sans la clé, rien à relire');
    expect(api.pages, isEmpty);
    expect(await contenuDe(601), kE2eeTexteRemplacement);

    // L'administrateur lui dépose la clé ; l'appareil la relève.
    expect(await admin.distribuerTrousseau(conv), 1);
    expect(await moi.releverBoites(), 1);
    expect(await h.repo.rechargerMessagesRemplaces(), 3);
    expect(await contenuDe(601), 'premier');
    expect(await contenuDe(602), 'deuxième');
    expect(await contenuDe(603), 'troisième');
    expect(api.pages.first, (before: 604, after: 600), reason: 'bornée aux messages remplacés');

    // Plus rien de remplacé : aucune nouvelle demande.
    api.pages.clear();
    expect(await h.repo.rechargerMessagesRemplaces(), 0);
    expect(api.pages, isEmpty);
  });

  test('relecture par pages, du plus récent au plus ancien', () async {
    final serveur = [for (var id = 700; id < 760; id++) await chiffreParAdmin(id, 'm$id')];
    for (final m in serveur) {
      h.api.emit('message:received', remplacement(m));
    }
    await attendre(() async => await contenuDe(759) == kE2eeTexteRemplacement, raison: 'remplacements rangés');
    api.messagesByConv[conv] = serveur;

    moi = telephone(moiId, 11);
    E2eeService.instancePourTest = moi;
    await moi.synchroniser(moiId);
    await admin.distribuerTrousseau(conv);
    await moi.releverBoites();

    expect(await h.repo.rechargerMessagesRemplaces(conversationID: conv), 60);
    expect(api.pages, [(before: 760, after: 699), (before: 710, after: 699)]);
    expect(await contenuDe(700), 'm700');
    expect(await contenuDe(759), 'm759');
  });

  test('e2ee:boite-attendue : l\'administrateur dépose la clé à l\'appareil qui l\'attend', () async {
    moi = telephone(moiId, 11);
    expect(await moi.synchroniser(moiId), SynchroE2ee.publie);
    expect(g.boites.containsKey(11), isFalse);

    // L'événement arrive chez l'administrateur.
    E2eeService.instancePourTest = admin;
    h.api.emit('e2ee:boite-attendue', {'conversationID': conv, 'appareilId': 11});
    await attendre(() async => g.boites.containsKey(11), raison: 'boîte déposée');
    expect(await moi.releverBoites(), 1);
    expect(await moi.aUneCleDeGroupe(conv), isTrue);
  });

  test('fichier dans un groupe chiffré : chiffré même si un membre est en retard', () async {
    // L'administrateur a une version qui ne lit que le texte ; le serveur lui
    // sert un texte de remplacement et refuserait tout fichier en clair.
    s.inscrits[21]!.bundle!['capacite'] = 1;
    moi = telephone(moiId, 11);
    E2eeService.instancePourTest = moi;
    await moi.synchroniser(moiId);
    s.inscrits[21]!.bundle!['capacite'] = 1;
    await admin.distribuerTrousseau(conv);
    expect(await moi.releverBoites(), 1);

    final tmp = Directory.systemTemp.createTempSync('e2ee_groupe_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final outbox = Directory('${tmp.path}/talky_outbox')..createSync();
    const clair = 'compte rendu du bureau';
    final doc = File('${outbox.path}/outbox_cr.txt')..writeAsStringSync(clair);

    await h.repo.sendMediaFile(conversationID: conv, type: 4, file: doc, mediaName: 'cr.txt');
    for (var i = 0; i < 300 && h.api.eventsNamed('message:send').isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final payload = Map<String, dynamic>.from(h.api.eventsNamed('message:send').last.data as Map);
    final envoye = h.api.uploadedBytes.single;
    expect(envoye.sublist(0, 4), kMagicFichierChiffre);
    expect(utf8.decode(envoye, allowMalformed: true).contains(clair), isFalse);
    expect((payload['body'] as Map)['cleVersion'], isNotNull);
    expect(moi.estMediaChiffre('https://cdn.test/m.jpg'), isTrue);
  });
}
