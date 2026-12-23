// Aperçu « 🔒 Message chiffré » resté dans la liste : réparé au démarrage
// depuis les messages locaux, qui sont déchiffrés.
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/db/app_database.dart';
import 'package:talky_flutter/core/e2ee/e2ee_affichage.dart';

import 'fakes/chat_test_harness.dart';

void main() {
  late ChatTestHarness h;

  setUp(() async {
    h = ChatTestHarness();
    await h.setUp();
  });
  tearDown(() async => h.tearDown());

  final t = DateTime.utc(2026, 12, 5, 22, 9);

  Future<void> recu(int msgID, String texte, DateTime at) =>
      h.db.into(h.db.localMessages).insert(LocalMessagesCompanion.insert(
            clientId: 'srv_$msgID',
            msgID: Value(msgID),
            conversationID: ChatTestHarness.convId,
            senderID: ChatTestHarness.otherId,
            sendAt: at,
            content: Value(texte),
          ));

  Future<void> apercuGenerique(DateTime at) =>
      (h.db.update(h.db.localConversations)..where((c) => c.conversID.equals(ChatTestHarness.convId)))
          .write(LocalConversationsCompanion(
        lastMessage: const Value(kE2eeApercuServeur),
        lastMessageAt: Value(at),
        lastMessageType: const Value(0),
      ));

  Future<String?> apercuApresDemarrage() async {
    // Un second bind rejoue les tâches du démarrage (les écoutes, elles,
    // ne sont pas reposées).
    await h.repo.bind(ChatTestHarness.myId);
    for (var i = 0; i < 100; i++) {
      final c = await h.conv();
      if (c?.lastMessage != kE2eeApercuServeur) return c?.lastMessage;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return (await h.conv())?.lastMessage;
  }

  test('aperçu générique du même message : remplacé par le texte déchiffré', () async {
    await recu(1, 'Le vocal ?', t.subtract(const Duration(minutes: 3)));
    await recu(2, 'Bien reçu le vocal', t);
    await apercuGenerique(t);

    expect(await apercuApresDemarrage(), 'Bien reçu le vocal');
    await h.pumpEventQueue();
  });

  test('horloge du serveur en avance d\'une seconde : réparé aussi', () async {
    await recu(3, 'Bien reçu le vocal', t);
    await apercuGenerique(t.add(const Duration(seconds: 1)));

    expect(await apercuApresDemarrage(), 'Bien reçu le vocal');
    await h.pumpEventQueue();
  });

  test('aperçu ordinaire : pas touché', () async {
    await recu(4, 'ancien', t.subtract(const Duration(minutes: 3)));
    await (h.db.update(h.db.localConversations)..where((c) => c.conversID.equals(ChatTestHarness.convId)))
        .write(LocalConversationsCompanion(lastMessage: const Value('aperçu serveur'), lastMessageAt: Value(t)));

    await h.repo.bind(ChatTestHarness.myId);
    await h.pumpEventQueue();
    expect((await h.conv())?.lastMessage, 'aperçu serveur');
  });
}
