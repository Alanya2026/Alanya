import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/db/app_database.dart' show LocalMessage;
import 'package:talky_flutter/core/e2ee/e2ee_affichage.dart';
import 'package:talky_flutter/core/e2ee/e2ee_charge.dart';
import 'package:talky_flutter/core/e2ee/e2ee_fichier.dart';
import 'package:talky_flutter/core/e2ee/e2ee_service.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';

import 'fakes/chat_test_harness.dart';
import 'fakes/faux_serveur_e2ee.dart';

/// Le chiffrement branché au vrai fil : dépôt, base locale, socket simulée.
///
/// Ce que ces tests gardent, d'abord : un texte déchiffré n'existe que sur
/// l'appareil, et rien ne doit l'effacer (docs/e2ee, chapitre 17) ; rien ne
/// part en clair dans un fil chiffré (chapitres 3 et 26).
void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  const conv = ChatTestHarness.convId;
  late ChatTestHarness h;
  late FauxServeur serveur;
  late Telephone moi, bob;

  Future<void> attendre(bool Function() condition, {String raison = ''}) async {
    for (var i = 0; i < 400; i++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('délai dépassé : $raison');
  }

  Future<String?> contenuDe(int msgID) async {
    final m = (await h.messages()).where((m) => m.msgID == msgID).toList();
    return m.isEmpty ? null : m.first.content;
  }

  setUp(() async {
    h = ChatTestHarness();
    await h.setUp(autoAckSend: false);
    serveur = FauxServeur();
    moi = Telephone(serveur, ChatTestHarness.myId, 11);
    bob = Telephone(serveur, ChatTestHarness.otherId, 21);
    await moi.service.synchroniser(ChatTestHarness.myId);
    await bob.service.synchroniser(ChatTestHarness.otherId);
    E2eeService.instancePourTest = moi.service;
  });

  tearDown(() async {
    E2eeService.instancePourTest = null;
    await h.tearDown();
  });

  Map<String, dynamic> recuDeBob(EnvoiChiffre envoi, {required int msgID, required String clientId}) => {
        ...serveur.livrer(envoi: envoi, emetteur: ChatTestHarness.otherId, appareilEmetteur: 21, appareil: 11, clientId: clientId, conv: conv)!,
        'msgID': msgID,
        'type': 0,
        'status': 1,
        'sendAt': DateTime.now().toUtc().toIso8601String(),
      };

  test('message chiffré reçu : déchiffré, rangé, PUIS acquitté', () async {
    serveur.e2eeSince = DateTime(2026, 10, 18);
    final envoi = (await bob.service.chiffrer(
      conversationID: conv,
      moi: ChatTestHarness.otherId,
      charge: const ChargeE2ee(id: 'b1', conv: conv, texte: 'bonjour'),
    ))!;
    h.api.emit('message:received', recuDeBob(envoi, msgID: 501, clientId: 'b1'));

    var lu = await contenuDe(501);
    for (var i = 0; i < 100 && lu != 'bonjour'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      lu = await contenuDe(501);
    }
    expect(lu, 'bonjour');
    final acks = h.api.eventsNamed('e2ee:ack');
    expect(acks, isNotEmpty);
    expect((acks.last.data as Map)['msgIDs'], [501]);
    expect(await moi.service.estChiffree(conv), isTrue, reason: 'un message chiffré prouve que le fil l\'est');

    // La même ligne servie à nouveau (historique) : le texte reste, aucune
    // erreur, rien de redéchiffré.
    h.api.emit('message:received', recuDeBob(envoi, msgID: 501, clientId: 'b1'));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await contenuDe(501), 'bonjour');
  });

  test('reçu avant l\'authentification de la socket : accusé gardé, envoyé à auth:verified', () async {
    // Cas du réveil de l'app : le message est rattrapé par l'HTTP avant que
    // la socket soit authentifiée. L'accusé était jeté et ne repartait
    // jamais — l'enveloppe restait « non remise » côté serveur.
    serveur.e2eeSince = DateTime(2026, 10, 18);
    final envoi = (await bob.service.chiffrer(
      conversationID: conv,
      moi: ChatTestHarness.otherId,
      charge: const ChargeE2ee(id: 'b9', conv: conv, texte: 'au réveil'),
    ))!;
    h.api.socketReady = false;
    h.api.emit('message:received', recuDeBob(envoi, msgID: 509, clientId: 'b9'));
    for (var i = 0; i < 100 && await contenuDe(509) != 'au réveil'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await contenuDe(509), 'au réveil');
    expect(h.api.eventsNamed('e2ee:ack'), isEmpty, reason: 'socket non prête : rien ne part dans le vide');

    h.api.socketReady = true;
    h.api.emit('auth:verified', {'userID': ChatTestHarness.myId});
    await attendre(() => h.api.eventsNamed('e2ee:ack').isNotEmpty, raison: 'accusé à la connexion');
    expect((h.api.eventsNamed('e2ee:ack').single.data as Map)['msgIDs'], [509]);
  });

  test('message illisible : libellé « en attente », jamais d\'accusé', () async {
    h.api.emit('message:received', {
      'msgID': 502,
      'conversationID': conv,
      'senderID': ChatTestHarness.otherId,
      'clientId': 'b2',
      'enc_version': 1,
      'content': null,
      'type': 0,
      'status': 1,
      'sendAt': DateTime.now().toUtc().toIso8601String(),
      'body': {'ct': 'AAAA', 'nonce': 'AAAAAAAAAAAAAAAA', 'senderAppareilId': 21},
      'envelope': {'envType': 3, 'wrappedKey': 'AAAA'},
    });
    String? c;
    for (var i = 0; i < 100 && c == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      c = await contenuDe(502);
    }
    expect(c, isNotNull);
    expect(c!.startsWith(kE2eePrefixeAttente), isTrue);
    expect(e2eeEstTexteReel(c), isFalse);
    expect(h.api.eventsNamed('e2ee:ack'), isEmpty);
  });

  test('envoi dans un fil chiffré : rien en clair, et mon texte survit à l\'accusé', () async {
    serveur.e2eeSince = DateTime(2026, 10, 18);
    await h.repo.sendText(conversationID: conv, content: 'secret');
    await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
    final payload = Map<String, dynamic>.from(h.api.eventsNamed('message:send').last.data as Map);

    expect(payload.containsKey('content'), isFalse, reason: 'le texte ne part jamais en clair');
    expect(payload['body'], isA<Map>());
    final envoi = EnvoiChiffre(
      body: Map<String, String>.from(payload['body'] as Map),
      envelopes: [for (final e in payload['envelopes'] as List) Map<String, Object>.from(e as Map)],
    );
    expect(envoi.envelopes.map((e) => e['appareilId']), [21]);

    // Bob le lit.
    final clientId = payload['clientId'] as String;
    final pourBob = serveur.livrer(envoi: envoi, emetteur: ChatTestHarness.myId, appareilEmetteur: 11, appareil: 21, clientId: clientId, conv: conv)!;
    expect((await bob.service.dechiffrer(pourBob)).texte, 'secret');

    // L'accusé du serveur ne porte pas le texte (il ne l'a pas) : la ligne
    // locale garde le sien — seule copie au monde (chapitre 17).
    h.api.emit('message:sent', {
      'msgID': 900,
      'clientId': clientId,
      'conversationID': conv,
      'senderID': ChatTestHarness.myId,
      'content': null,
      'enc_version': 1,
      'type': 0,
      'status': 1,
      'sendAt': DateTime.now().toUtc().toIso8601String(),
    });
    String? c;
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      c = await contenuDe(900);
      if (c != null) break;
    }
    expect(c, 'secret');
  });

  test('fil en clair : le message part en clair, comme avant', () async {
    serveur.e2eeSince = null;
    await h.repo.sendText(conversationID: conv, content: 'clair');
    await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
    final payload = h.api.eventsNamed('message:send').last.data as Map;
    expect(payload['content'], 'clair');
    expect(payload.containsKey('body'), isFalse);
  });

  test('compte non inscrit : aucun appel réseau supplémentaire', () async {
    final pasInscrit = Telephone(serveur, ChatTestHarness.myId, 13); // jamais synchronisé
    E2eeService.instancePourTest = pasInscrit.service;
    await h.repo.sendText(conversationID: conv, content: 'clair');
    await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
    expect(serveur.appelsAppareils, 0);
    expect((h.api.eventsNamed('message:send').last.data as Map)['content'], 'clair');
  });

  test('refus CONVERSATION_CHIFFREE : retenu en file, fil noté chiffré', () async {
    serveur.e2eeSince = null;
    await h.repo.sendText(conversationID: conv, content: 'trop tôt');
    await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
    final clientId = (h.api.eventsNamed('message:send').last.data as Map)['clientId'];
    h.api.emit('message:send_failed', {'clientId': clientId, 'code': 'CONVERSATION_CHIFFREE'});
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final ligne = (await h.messages()).firstWhere((m) => m.clientId == clientId);
    expect(ligne.syncPending, isTrue, reason: 'pas « échoué » : il repartira chiffré');
    expect(await moi.service.estChiffree(conv), isTrue);
  });

  test('refus E2EE_APPAREILS_CHANGES : rechiffré pour la liste jointe, réémis aussitôt', () async {
    serveur.e2eeSince = DateTime(2026, 10, 18);
    await h.repo.sendText(conversationID: conv, content: 'pour tous');
    await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
    final premier = h.api.eventsNamed('message:send').last.data as Map;
    expect((premier['envelopes'] as List).map((e) => (e as Map)['appareilId']), [21]);

    // Bob a ajouté un téléphone depuis la liste d'ici : le serveur refuse et
    // joint la liste à jour.
    final bob2 = Telephone(serveur, ChatTestHarness.otherId, 22);
    await bob2.service.synchroniser(ChatTestHarness.otherId);
    final aJour = await serveur.port(ChatTestHarness.myId, 11).appareils(conv);
    final appels = serveur.appelsAppareils;
    h.api.emit('message:send_failed', {
      'clientId': premier['clientId'],
      'code': 'E2EE_APPAREILS_CHANGES',
      'conversationID': conv,
      'manquants': [22],
      'enTrop': <int>[],
      'appareils': aJour,
    });

    await attendre(() => h.api.eventsNamed('message:send').length >= 2, raison: 'réémission');
    final second = h.api.eventsNamed('message:send').last.data as Map;
    expect(second['clientId'], premier['clientId'], reason: 'le même message, pas un doublon');
    expect(second.containsKey('content'), isFalse, reason: 'jamais en clair');
    expect(
      (second['envelopes'] as List).map((e) => (e as Map)['appareilId']).toSet(),
      {21, 22},
    );
    expect(serveur.appelsAppareils, appels, reason: 'la liste jointe suffit');

    final envoi = EnvoiChiffre(
      body: Map<String, String>.from(second['body'] as Map),
      envelopes: [for (final e in second['envelopes'] as List) Map<String, Object>.from(e as Map)],
    );
    final pourBob2 = serveur.livrer(
      envoi: envoi, emetteur: ChatTestHarness.myId, appareilEmetteur: 11, appareil: 22,
      clientId: second['clientId'] as String, conv: conv,
    )!;
    expect((await bob2.service.dechiffrer(pourBob2)).texte, 'pour tous');
  });

  test('refus E2EE_APPAREILS_CHANGES répétés : le message finit en échec', () async {
    serveur.e2eeSince = DateTime(2026, 10, 18);
    await h.repo.sendText(conversationID: conv, content: 'boucle');
    await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
    final clientId = (h.api.eventsNamed('message:send').last.data as Map)['clientId'];
    final aJour = await serveur.port(ChatTestHarness.myId, 11).appareils(conv);
    for (var i = 1; i <= 4; i++) {
      h.api.emit('message:send_failed', {
        'clientId': clientId,
        'code': 'E2EE_APPAREILS_CHANGES',
        'appareils': aJour,
      });
      if (i <= 3) {
        await attendre(() => h.api.eventsNamed('message:send').length >= i + 1, raison: 'relance $i');
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final ligne = (await h.messages()).firstWhere((m) => m.clientId == clientId);
    expect(ligne.syncPending, isFalse, reason: 'la liste ne converge pas : échec visible');
    expect(h.api.eventsNamed('message:send').length, 4, reason: 'trois relances, pas une de plus');
  });

  test('messages chiffrés rangés sans texte par une version sans chiffrement : « en attente »', () async {
    final depuis = DateTime.utc(2026, 11, 14, 15, 24);
    Map<String, dynamic> ligne(int msgID, DateTime quand, {String? content, int type = 0}) => {
          'msgID': msgID,
          'clientId': 'x$msgID',
          'conversationID': conv,
          'senderID': ChatTestHarness.otherId,
          'content': content,
          'type': type,
          'status': 1,
          'sendAt': quand.toIso8601String(),
        };
    // Ce qu'un build sans chiffrement a rangé : contenu nul, sans enc_version.
    h.api.emit('message:received', ligne(601, depuis.subtract(const Duration(minutes: 5)), content: 'avant'));
    h.api.emit('message:received', ligne(602, depuis.add(const Duration(minutes: 1))));
    h.api.emit('message:received', ligne(603, depuis.add(const Duration(minutes: 2)), content: 'vrai texte'));
    for (var i = 0; i < 100 && (await h.messages()).where((m) => m.msgID >= 601).length < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(await h.repo.reparerTextesChiffresVides({conv: depuis}), 1);
    expect(estEnAttenteE2ee(await contenuDe(602)), isTrue, reason: 'plus de bulle vide');
    expect(await contenuDe(601), 'avant');
    expect(await contenuDe(603), 'vrai texte', reason: 'un texte connu n\'est jamais remplacé');
    expect(await h.repo.reparerTextesChiffresVides({conv: depuis}), 0, reason: 'idempotent');
  });

  group('Rescellement dans le fil', () {
    Future<void> ranger(int msgID, String clientId, String texte, {int? sender}) async {
      final envoi = (await bob.service.chiffrer(
        conversationID: conv,
        moi: ChatTestHarness.otherId,
        charge: ChargeE2ee(id: clientId, conv: conv, texte: texte),
      ))!;
      h.api.emit('message:received', recuDeBob(envoi, msgID: msgID, clientId: clientId));
      for (var i = 0; i < 100 && await contenuDe(msgID) != texte; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    test('modification reçue : le texte est remplacé, marqué modifié', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await ranger(701, 'b701', 'avant');
      final r = await bob.service.resceller(
        conversationID: conv, msgID: 701, moi: ChatTestHarness.otherId,
        texte: 'après', edition: true,
      );
      expect(r.ok, isTrue);
      final p = serveur.rescellements.last;
      final envoi = EnvoiChiffre(
        body: Map<String, String>.from(p['body'] as Map),
        envelopes: [for (final e in p['envelopes'] as List) Map<String, Object>.from(e as Map)],
      );
      h.api.emit('e2ee:rescelle', {
        ...recuDeBob(envoi, msgID: 701, clientId: 'b701'),
        'edition': true,
        'isEdited': 1,
        'editedAt': DateTime.utc(2026, 11, 24, 12).toIso8601String(),
      });
      for (var i = 0; i < 100 && await contenuDe(701) != 'après'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await contenuDe(701), 'après');
      final ligne = (await h.messages()).firstWhere((m) => m.msgID == 701);
      expect(ligne.isEdited, isTrue);
    });

    test('réponse restée « en attente » puis renvoyée : sa citation apparaît', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await ranger(711, 'b711', 'on se voit demain ?');
      h.api.emit('message:received', {
        'msgID': 712, 'clientId': 'b712', 'conversationID': conv,
        'senderID': ChatTestHarness.otherId, 'enc_version': 1, 'content': null,
        'type': 0, 'status': 1, 'replyToID': 711,
        'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      await attendre(() => serveur.renvois.isNotEmpty, raison: 'demande de renvoi');
      final r = await bob.service.resceller(
        conversationID: conv, msgID: 712, moi: ChatTestHarness.otherId,
        texte: 'oui, à 10 h', reponseA: '711', edition: false,
      );
      expect(r.ok, isTrue);
      final p = serveur.rescellements.last;
      final envoi = EnvoiChiffre(
        body: Map<String, String>.from(p['body'] as Map),
        envelopes: [for (final e in p['envelopes'] as List) Map<String, Object>.from(e as Map)],
      );
      h.api.emit('e2ee:rescelle', {...recuDeBob(envoi, msgID: 712, clientId: 'b712'), 'replyToID': 711, 'edition': false});
      for (var i = 0; i < 100 && await contenuDe(712) != 'oui, à 10 h'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final ligne = (await h.messages()).firstWhere((m) => m.msgID == 712);
      expect(ligne.content, 'oui, à 10 h');
      expect(ligne.replyToContent, 'on se voit demain ?');
    });

    test('message sans enveloppe pour cet appareil : renvoi demandé', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      h.api.emit('message:received', {
        'msgID': 702,
        'clientId': 'b702',
        'conversationID': conv,
        'senderID': ChatTestHarness.otherId,
        'enc_version': 1,
        'content': null,
        'type': 0,
        'status': 1,
        'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      await attendre(() => serveur.renvois.isNotEmpty, raison: 'demande de renvoi');
      expect(serveur.renvois.single, [702]);
      expect(estEnAttenteE2ee(await contenuDe(702)), isTrue);
    });

    test('demande perdue (auteur absent) : redemandée quand l\'auteur écrit de nouveau', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      h.api.emit('message:received', {
        'msgID': 751, 'clientId': 'b751', 'conversationID': conv,
        'senderID': ChatTestHarness.otherId, 'enc_version': 1, 'content': null,
        'type': 0, 'status': 1, 'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      await attendre(() => serveur.renvois.isNotEmpty, raison: 'première demande');
      expect(serveur.renvois.single, [751]);
      // L'auteur était hors ligne : la demande n'est arrivée nulle part. Il
      // revient et écrit ; le délai entre deux demandes est écoulé.
      h.repo.oublierDelaisRenvoiPourTest();
      await ranger(752, 'b752', 'me revoilà');
      await attendre(() => serveur.renvois.length >= 2, raison: 'deuxième demande');
      expect(serveur.renvois.last, [751]);
    });

    test('demande faite avant que la socket soit prête : repart à la connexion', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      // Le test attend plus que les 600 ms de la synchro de liste : le faux
      // serveur doit connaître la discussion, sinon elle serait effacée.
      h.api.conversations = [
        {
          'conversID': conv,
          'isGroup': 0,
          'unreadCount': 0,
          'participants': [
            {'userID': ChatTestHarness.myId, 'username': 'me'},
            {'userID': ChatTestHarness.otherId, 'username': 'other'},
          ],
        },
      ];
      h.api.socketReady = false;
      h.api.emit('message:received', {
        'msgID': 761, 'clientId': 'b761', 'conversationID': conv,
        'senderID': ChatTestHarness.otherId, 'enc_version': 1, 'content': null,
        'type': 0, 'status': 1, 'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      for (var i = 0; i < 100 && !estEnAttenteE2ee(await contenuDe(761)); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(serveur.renvois, isEmpty, reason: 'socket non prête : rien ne part dans le vide');
      // La socket s'authentifie : la demande repart aussitôt, sans attendre
      // le délai de deux minutes.
      h.api.socketReady = true;
      h.api.emit('auth:verified', {'userID': ChatTestHarness.myId});
      await attendre(() => serveur.renvois.isNotEmpty, raison: 'demande à la connexion');
      expect(serveur.renvois.single, [761]);
    });

    test('demande de renvoi pour MON message : rescellé pour l\'appareil demandeur', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await h.repo.sendText(conversationID: conv, content: 'à renvoyer');
      await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
      final clientId = (h.api.eventsNamed('message:send').last.data as Map)['clientId'] as String;
      h.api.emit('message:sent', {
        'msgID': 703, 'clientId': clientId, 'conversationID': conv, 'senderID': ChatTestHarness.myId,
        'content': null, 'enc_version': 1, 'type': 0, 'status': 1,
        'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      for (var i = 0; i < 100 && await contenuDe(703) == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      h.api.emit('e2ee:renvoi', {
        'appareilId': 21,
        'demandes': [
          {'msgID': 703, 'conversationID': conv, 'clientId': clientId},
        ],
      });
      await attendre(() => serveur.rescellements.isNotEmpty, raison: 'rescellement');
      final p = serveur.rescellements.single;
      expect(p['msgID'], 703);
      expect(p['edition'], isFalse);
      final envoi = EnvoiChiffre(
        body: Map<String, String>.from(p['body'] as Map),
        envelopes: [for (final e in p['envelopes'] as List) Map<String, Object>.from(e as Map)],
      );
      final pourBob = {
        ...serveur.livrer(envoi: envoi, emetteur: ChatTestHarness.myId, appareilEmetteur: 11, appareil: 21, clientId: clientId, conv: conv)!,
        'msgID': 703,
      };
      expect((await bob.service.dechiffrer(pourBob)).texte, 'à renvoyer');
    });

    test('modifier mon message chiffré : rescellé, jamais par la route en clair', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await moi.service.noterConversationChiffree(conv, DateTime(2026, 10, 18));
      await h.repo.sendText(conversationID: conv, content: 'faute');
      await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
      final clientId = (h.api.eventsNamed('message:send').last.data as Map)['clientId'] as String;
      h.api.emit('message:sent', {
        'msgID': 704, 'clientId': clientId, 'conversationID': conv, 'senderID': ChatTestHarness.myId,
        'content': null, 'enc_version': 1, 'type': 0, 'status': 1,
        'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      for (var i = 0; i < 100 && (await h.messages()).where((m) => m.msgID == 704).isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await h.repo.editMessage(704, 'corrigé');
      expect(await contenuDe(704), 'corrigé');
      expect(h.api.httpLog.where((l) => l.startsWith('editMessage')), isEmpty);
      final p = serveur.rescellements.single;
      expect(p['edition'], isTrue);
      expect(p.containsKey('content'), isFalse);
    });

    test('modification refusée : le texte d\'avant revient', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      serveur.reponseRescellement = (_) => {'ok': false, 'code': 'EDIT_WINDOW_EXPIRED'};
      await moi.service.noterConversationChiffree(conv, DateTime(2026, 10, 18));
      await h.repo.sendText(conversationID: conv, content: 'original');
      await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
      final clientId = (h.api.eventsNamed('message:send').last.data as Map)['clientId'] as String;
      h.api.emit('message:sent', {
        'msgID': 705, 'clientId': clientId, 'conversationID': conv, 'senderID': ChatTestHarness.myId,
        'content': null, 'enc_version': 1, 'type': 0, 'status': 1,
        'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      for (var i = 0; i < 100 && (await h.messages()).where((m) => m.msgID == 705).isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await h.repo.editMessage(705, 'refusé');
      expect(await contenuDe(705), 'original');
    });
  });

  test('modification manquée hors ligne : rattrapée par les enveloppes en attente', () async {
    serveur.e2eeSince = DateTime(2026, 10, 18);
    final envoi = (await bob.service.chiffrer(
      conversationID: conv,
      moi: ChatTestHarness.otherId,
      charge: const ChargeE2ee(id: 'b801', conv: conv, texte: 'avant'),
    ))!;
    h.api.emit('message:received', recuDeBob(envoi, msgID: 801, clientId: 'b801'));
    for (var i = 0; i < 100 && await contenuDe(801) != 'avant'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    // Bob modifie pendant que ce téléphone est hors ligne : l'événement
    // e2ee:rescelle n'arrive jamais. Seule reste l'enveloppe non remise.
    await bob.service.resceller(
      conversationID: conv, msgID: 801, moi: ChatTestHarness.otherId, texte: 'après', edition: true,
    );
    final p = serveur.rescellements.last;
    final rescelle = EnvoiChiffre(
      body: Map<String, String>.from(p['body'] as Map),
      envelopes: [for (final e in p['envelopes'] as List) Map<String, Object>.from(e as Map)],
    );
    serveur.enAttente = (apres) => apres > 0
        ? const {'messages': [], 'hasMore': false}
        : {
            'messages': [
              {
                ...recuDeBob(rescelle, msgID: 801, clientId: 'b801'),
                'isEdited': 1,
                'editedAt': DateTime.utc(2026, 11, 26, 12).toIso8601String(),
              },
            ],
            'hasMore': false,
            'cursor': 801,
          };

    await h.repo.rattraperEnveloppesEnAttente();
    expect(await contenuDe(801), 'après');
    expect(
      h.api.eventsNamed('e2ee:ack').any((e) => ((e.data as Map)['msgIDs'] as List).contains(801)),
      isTrue,
      reason: 'rangé, donc acquitté : le serveur ne le resservira plus',
    );

    // Resservi par erreur (accusé perdu) : le texte connu reste, rien ne casse.
    await h.repo.rattraperEnveloppesEnAttente();
    expect(await contenuDe(801), 'après');
  });
  test('ma réponse dans un fil chiffré garde sa citation après l\'accusé', () async {
    serveur.e2eeSince = DateTime(2026, 10, 18);
    await h.repo.sendText(
      conversationID: conv,
      content: 'yo',
      replyToID: 640,
      replyToContent: 'JSK je',
    );
    await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
    final payload = Map<String, dynamic>.from(h.api.eventsNamed('message:send').last.data as Map);
    expect(payload.containsKey('replyToContent'), isFalse, reason: 'la citation ne part jamais en clair');

    // L'accusé du serveur : numéro du cité, mais pas son texte (il ne le lit pas).
    h.api.emit('message:sent', {
      'msgID': 641,
      'clientId': payload['clientId'],
      'conversationID': conv,
      'senderID': ChatTestHarness.myId,
      'content': null,
      'enc_version': 1,
      'replyToID': 640,
      'replyToContent': null,
      'type': 0,
      'status': 1,
      'sendAt': DateTime.now().toUtc().toIso8601String(),
    });
    for (var i = 0; i < 100 && await contenuDe(641) == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final ligne = (await h.messages()).firstWhere((m) => m.msgID == 641);
    expect(ligne.content, 'yo');
    expect(ligne.replyToID, 640);
    expect(ligne.replyToContent, 'JSK je');
  });

  test('modification rattrapée hors ligne : les réponses citent le nouveau texte', () async {
    serveur.e2eeSince = DateTime(2026, 10, 18);
    final envoi = (await bob.service.chiffrer(
      conversationID: conv,
      moi: ChatTestHarness.otherId,
      charge: const ChargeE2ee(id: 'b851', conv: conv, texte: 'JSK je'),
    ))!;
    h.api.emit('message:received', recuDeBob(envoi, msgID: 851, clientId: 'b851'));
    for (var i = 0; i < 100 && await contenuDe(851) != 'JSK je'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    // Bob y répond avant que la modification n'arrive ici.
    final reponse = (await bob.service.chiffrer(
      conversationID: conv,
      moi: ChatTestHarness.otherId,
      charge: const ChargeE2ee(id: 'b852', conv: conv, texte: 'yo', reponseA: '851'),
    ))!;
    h.api.emit('message:received', {...recuDeBob(reponse, msgID: 852, clientId: 'b852'), 'replyToID': 851});
    for (var i = 0; i < 100 && await contenuDe(852) != 'yo'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect((await h.messages()).firstWhere((m) => m.msgID == 852).replyToContent, 'JSK je');

    await bob.service.resceller(
      conversationID: conv, msgID: 851, moi: ChatTestHarness.otherId,
      texte: 'JSK je modifierai le groupe', edition: true,
    );
    final p = serveur.rescellements.last;
    final rescelle = EnvoiChiffre(
      body: Map<String, String>.from(p['body'] as Map),
      envelopes: [for (final e in p['envelopes'] as List) Map<String, Object>.from(e as Map)],
    );
    serveur.enAttente = (apres) => apres > 0
        ? const {'messages': [], 'hasMore': false}
        : {
            'messages': [
              {
                ...recuDeBob(rescelle, msgID: 851, clientId: 'b851'),
                'isEdited': 1,
                'editedAt': DateTime.utc(2026, 11, 30, 4).toIso8601String(),
              },
            ],
            'hasMore': false,
            'cursor': 851,
          };
    await h.repo.rattraperEnveloppesEnAttente();
    expect(await contenuDe(851), 'JSK je modifierai le groupe');
    expect(
      (await h.messages()).firstWhere((m) => m.msgID == 852).replyToContent,
      'JSK je modifierai le groupe',
    );
  });
  group('Fichiers chiffrés', () {
    late Directory tmp;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('e2ee_media_');
      LocaleController();
    });
    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('document envoyé dans un fil chiffré : fichier chiffré, nom et clé dans la charge seulement', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await moi.service.noterConversationChiffree(conv, DateTime(2026, 10, 18));
      // `talky_outbox` dans le chemin : déjà mis en attente, pas de path_provider.
      final outbox = Directory('${tmp.path}/talky_outbox')..createSync();
      const clair = 'contenu confidentiel du document';
      final doc = File('${outbox.path}/outbox_secret.txt')..writeAsStringSync(clair);

      await h.repo.sendMediaFile(conversationID: conv, type: 4, file: doc, mediaName: 'secret.txt');
      await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
      final payload = Map<String, dynamic>.from(h.api.eventsNamed('message:send').last.data as Map);

      expect(payload['mediaUrl'], 'https://cdn.test/m.jpg');
      expect(payload.containsKey('mediaName'), isFalse, reason: 'le nom ne part pas en clair');
      expect(payload.containsKey('mediaThumb'), isFalse);
      expect(payload['body'], isA<Map>());

      final envoye = h.api.uploadedBytes.single;
      expect(envoye.sublist(0, 4), kMagicFichierChiffre, reason: 'le stockage ne reçoit que du chiffré');
      expect(utf8.decode(envoye, allowMalformed: true).contains(clair), isFalse);

      // Bob ouvre la charge : nom et clé y sont, et la clé ouvre le fichier.
      final envoi = EnvoiChiffre(
        body: Map<String, String>.from(payload['body'] as Map),
        envelopes: [for (final e in payload['envelopes'] as List) Map<String, Object>.from(e as Map)],
      );
      final pourBob = serveur.livrer(
        envoi: envoi, emetteur: ChatTestHarness.myId, appareilEmetteur: 11, appareil: 21,
        clientId: payload['clientId'] as String, conv: conv,
      )!;
      final charge = await bob.service.dechiffrer(pourBob);
      expect(charge.media?.nom, 'secret.txt');
      File('${tmp.path}/recu.aem').writeAsBytesSync(envoye);
      await dechiffrerFichier('${tmp.path}/recu.aem', '${tmp.path}/recu.txt', base64Decode(charge.media!.cle));
      expect(File('${tmp.path}/recu.txt').readAsStringSync(), clair);

      // Ma propre copie : la clé est rangée sous l'adresse publiée.
      expect(moi.service.estMediaChiffre('https://cdn.test/m.jpg'), isTrue);
    });

    test('appareil d\'une version sans fichiers chiffrés : le fichier part en clair, le message chiffré', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await moi.service.noterConversationChiffree(conv, DateTime(2026, 10, 18));
      // Le téléphone de Bob a publié ses clés avec une version qui ne lit que
      // le texte.
      serveur.inscrits[21]!.bundle!['capacite'] = 1;
      final outbox = Directory('${tmp.path}/talky_outbox')..createSync();
      const clair = 'facture de novembre';
      final doc = File('${outbox.path}/outbox_facture.txt')..writeAsStringSync(clair);

      await h.repo.sendMediaFile(conversationID: conv, type: 4, file: doc, mediaName: 'facture.txt');
      await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
      final payload = Map<String, dynamic>.from(h.api.eventsNamed('message:send').last.data as Map);

      expect(utf8.decode(h.api.uploadedBytes.single), clair, reason: 'Bob ne saurait pas l\'ouvrir chiffré');
      expect(payload['body'], isA<Map>(), reason: 'le message, lui, reste chiffré');
      expect(moi.service.estMediaChiffre('https://cdn.test/m.jpg'), isFalse);
    });

    test('fil en clair : le fichier part tel quel, comme avant', () async {
      final outbox = Directory('${tmp.path}/talky_outbox')..createSync();
      final doc = File('${outbox.path}/outbox_a.txt')..writeAsStringSync('en clair');
      await h.repo.sendMediaFile(conversationID: conv, type: 4, file: doc, mediaName: 'a.txt');
      await attendre(() => h.api.uploadedBytes.isNotEmpty, raison: 'envoi');
      expect(utf8.decode(h.api.uploadedBytes.single), 'en clair');
    });

    test('photo reçue sans légende : nom et vignette de la charge, clé rangée, jamais « en attente »', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      const url = 'https://cdn.test/photo_901.jpg';
      final cle = nouvelleCleFichier();
      final envoi = (await bob.service.chiffrer(
        conversationID: conv,
        moi: ChatTestHarness.otherId,
        charge: ChargeE2ee(
          id: 'b901', conv: conv,
          media: MediaE2ee(cle: base64Encode(cle), nom: 'vacances.jpg', vignette: 'VklHTkVUVEU='),
        ),
      ))!;
      h.api.emit('message:received', {...recuDeBob(envoi, msgID: 901, clientId: 'b901'), 'type': 1, 'mediaUrl': url});
      LocalMessage? ligne;
      for (var i = 0; i < 100 && ligne?.mediaName == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        ligne = (await h.messages()).where((m) => m.msgID == 901).firstOrNull;
      }
      expect(ligne?.mediaName, 'vacances.jpg');
      expect(ligne?.mediaThumb, 'VklHTkVUVEU=');
      expect(ligne?.content, isNull);
      expect(moi.service.estMediaChiffre(url), isTrue);
      expect(await moi.service.cleMedia(url), cle);

      // Resservi plus tard, enveloppe purgée, sans nom ni vignette (le
      // serveur ne les a pas) : la ligne reste telle quelle.
      h.api.emit('message:received', {
        'msgID': 901, 'conversationID': conv, 'senderID': ChatTestHarness.otherId,
        'clientId': 'b901', 'enc_version': 1, 'content': null, 'type': 1,
        'mediaUrl': url, 'status': 1, 'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      ligne = (await h.messages()).firstWhere((m) => m.msgID == 901);
      expect(ligne.content, isNull, reason: 'pas de « en attente » en légende d\'une photo lue');
      expect(ligne.mediaName, 'vacances.jpg');
    });

    Future<void> recevoirDeBob(ChargeE2ee charge, int msgID, {int type = 0, String? mediaUrl, int? replyToID}) async {
      final envoi = (await bob.service.chiffrer(conversationID: conv, moi: ChatTestHarness.otherId, charge: charge))!;
      h.api.emit('message:received', {
        ...recuDeBob(envoi, msgID: msgID, clientId: charge.id),
        'type': type,
        if (mediaUrl != null) 'mediaUrl': mediaUrl,
        if (replyToID != null) 'replyToID': replyToID,
      });
    }

    Future<LocalMessage?> ligneDe(int msgID, bool Function(LocalMessage) prete) async {
      LocalMessage? ligne;
      for (var i = 0; i < 100; i++) {
        ligne = (await h.messages()).where((m) => m.msgID == msgID).firstOrNull;
        if (ligne != null && prete(ligne)) return ligne;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return ligne;
    }

    test('réponse reçue à un vocal sans légende : la citation dit « Audio », pas rien', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await recevoirDeBob(
        // Un vocal n'a pas de nom : un nom en « .m4a » serait une musique.
        ChargeE2ee(id: 'b911', conv: conv, media: MediaE2ee(cle: base64Encode(nouvelleCleFichier()))),
        911,
        type: 3,
        mediaUrl: 'https://cdn.test/voice_911.m4a',
      );
      await ligneDe(911, (m) => m.mediaUrl != null);
      await recevoirDeBob(const ChargeE2ee(id: 'b912', conv: conv, texte: 'tu as entendu ?', reponseA: '911'), 912, replyToID: 911);
      final reponse = await ligneDe(912, (m) => m.content == 'tu as entendu ?');
      expect(reponse?.replyToID, 911);
      expect(reponse?.replyToContent, LocaleController.instance.l10n.audio);
    });

    test('réponse reçue à une position : la citation est le libellé, jamais le JSON', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await recevoirDeBob(
        const ChargeE2ee(id: 'b921', conv: conv, texte: '{"lat":3.87,"lng":11.52,"name":"Poste centrale"}', genre: 5),
        921,
        type: 5,
      );
      await ligneDe(921, (m) => m.content?.startsWith('{') ?? false);
      await recevoirDeBob(const ChargeE2ee(id: 'b922', conv: conv, texte: 'j\'arrive', reponseA: '921'), 922, replyToID: 921);
      final reponse = await ligneDe(922, (m) => m.content == 'j\'arrive');
      expect(reponse?.replyToContent, '📍 Poste centrale');
    });

    test('réponse à un statut reçue : la citation voyage dans la charge', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      const statut = '{"statusId":77,"type":"text","text":"Bonne fête"}';
      await recevoirDeBob(const ChargeE2ee(id: 'b941', conv: conv, texte: 'merci !', citation: statut), 941);
      final reponse = await ligneDe(941, (m) => m.content == 'merci !');
      expect(reponse?.replyToContent, statut);
    });

    test('réponse à un statut envoyée : la citation part chiffrée, jamais en clair', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      await h.repo.sendText(conversationID: conv, content: 'joli', replyToContent: '{"statusId":78,"type":"text"}');
      await attendre(() => h.api.eventsNamed('message:send').isNotEmpty, raison: 'émission');
      final payload = Map<String, dynamic>.from(h.api.eventsNamed('message:send').last.data as Map);
      expect(payload.containsKey('replyToContent'), isFalse);
      final charge = await bob.service.dechiffrer({
        ...serveur.livrer(
          envoi: EnvoiChiffre(
            body: Map<String, String>.from(payload['body'] as Map),
            envelopes: [for (final e in payload['envelopes'] as List) Map<String, Object>.from(e as Map)],
          ),
          emetteur: ChatTestHarness.myId, appareilEmetteur: 11, appareil: 21,
          clientId: payload['clientId'] as String, conv: conv,
        )!,
      });
      expect(charge.texte, 'joli');
      expect(charge.citation, '{"statusId":78,"type":"text"}');
    });

    test('réponse reçue à un message cité encore illisible ici : pas de citation « en attente »', () async {
      serveur.e2eeSince = DateTime(2026, 10, 18);
      h.api.emit('message:received', {
        'msgID': 931, 'conversationID': conv, 'senderID': ChatTestHarness.otherId,
        'clientId': 'b931', 'enc_version': 1, 'content': null, 'type': 0,
        'status': 1, 'sendAt': DateTime.now().toUtc().toIso8601String(),
      });
      await ligneDe(931, (m) => estEnAttenteE2ee(m.content));
      await recevoirDeBob(const ChargeE2ee(id: 'b932', conv: conv, texte: 'et ça ?', reponseA: '931'), 932, replyToID: 931);
      final reponse = await ligneDe(932, (m) => m.content == 'et ça ?');
      expect(reponse?.replyToContent, isNull);
    });
  });
}
