import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/db/app_database.dart';
import 'package:talky_flutter/core/e2ee/e2ee_affichage.dart';
import 'package:talky_flutter/core/services/chat/conversation_merge.dart';
import 'package:talky_flutter/core/utils/system_event_payload.dart';
import 'package:talky_flutter/talky_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ConversationMerge (preview monotonic, unread deferred to reducer)', () {
    LocalConversation localConv({
      required int unread,
      int? senderId,
      DateTime? at,
      String preview = 'local',
    }) {
      return LocalConversation(
        conversID: 1,
        isGroup: false,
        groupName: null,
        groupPhoto: null,
        lastMessage: preview,
        lastMessageAt: at ?? DateTime.utc(2026, 1, 1, 12),
        lastMessageSenderID: senderId,
        lastMessageType: 0,
        lastMessageStatus: 1,
        unreadCount: unread,
        isPinned: false,
        isArchived: false,
        participantsJson: '[]',
        onlyAdminsCanSend: false,
        onlyAdminsCanEditInfo: false,
        hideHistoryForNewMembers: false,
        onlyAdminsCanAddMembers: false,
        myRole: 0,
        muteForever: false,
        mentionsOnly: false,
        hasUnreadMention: false,
      );
    }

    Conversation serverConv({
      required int unread,
      int? senderId,
      String? at,
      String preview = 'server',
    }) {
      return Conversation(
        conversID: 1,
        isGroup: false,
        lastMessage: preview,
        lastMessageAt: at ?? '2026-01-01T12:00:00.000Z',
        lastMessageSenderID: senderId,
        lastMessageType: 0,
        lastMessageStatus: 1,
        unreadCount: unread,
        isPinned: false,
        isArchived: false,
        participants: const [],
      );
    }

    LocalConversationsCompanion fromServer(Conversation s) {
      return LocalConversationsCompanion(
        conversID: Value(s.conversID),
        isGroup: Value(s.isGroup),
        lastMessage: Value(s.lastMessage),
        lastMessageAt: Value(
          s.lastMessageAt != null ? DateTime.tryParse(s.lastMessageAt!) : null,
        ),
        lastMessageSenderID: Value(s.lastMessageSenderID),
        lastMessageType: Value(s.lastMessageType),
        lastMessageStatus: Value(s.lastMessageStatus),
        unreadCount: Value(s.unreadCount),
        isPinned: Value(s.isPinned),
        isArchived: Value(s.isArchived),
        participantsJson: const Value('[]'),
      );
    }

    test('fil chiffré : l\'aperçu déchiffré ici survit à l\'aperçu générique du serveur', () {
      final local = localConv(unread: 0, senderId: 9, preview: 'Bien recu le vocal', at: DateTime.utc(2026, 12, 5, 22, 9, 12, 345));
      // Le serveur date l'aperçu de son horloge, un instant après le message.
      final server = serverConv(unread: 0, senderId: 9, preview: kE2eeApercuServeur, at: '2026-12-05T22:09:13.000Z');
      final merged = ConversationMerge.mergeConversation(
        server: server,
        fromServer: fromServer(server),
        local: local,
        myId: 7,
        hasLocalPendingNewer: false,
      );
      expect(merged.lastMessage.value, 'Bien recu le vocal');
      expect(merged.lastMessageAt.value, DateTime.utc(2026, 12, 5, 22, 9, 12, 345));
    });

    test('fil chiffré : un message plus récent, pas encore ici, garde l\'aperçu générique', () {
      final local = localConv(unread: 0, senderId: 9, preview: 'Bien recu le vocal', at: DateTime.utc(2026, 12, 5, 22, 9, 12));
      final server = serverConv(unread: 1, senderId: 9, preview: kE2eeApercuServeur, at: '2026-12-05T22:15:00.000Z');
      final merged = ConversationMerge.mergeConversation(
        server: server,
        fromServer: fromServer(server),
        local: local,
        myId: 7,
        hasLocalPendingNewer: false,
      );
      expect(merged.lastMessage.value, kE2eeApercuServeur);
    });

    test('aperçu « supprimé » : un message arrivé depuis prend la place', () {
      final local = localConv(
          unread: 0, senderId: 9, preview: ConversationMerge.deletedPreview, at: DateTime.utc(2026, 12, 6, 0, 40, 10));
      final server = serverConv(unread: 1, senderId: 9, preview: kE2eeApercuServeur, at: '2026-12-06T00:43:30.000Z');
      final merged = ConversationMerge.mergeConversation(
        server: server,
        fromServer: fromServer(server),
        local: local,
        myId: 7,
        hasLocalPendingNewer: false,
      );
      expect(merged.lastMessage.value, kE2eeApercuServeur);
      expect(merged.lastMessageAt.value, DateTime.utc(2026, 12, 6, 0, 43, 30));
    });

    test('aperçu « supprimé » : le serveur qui renvoie encore le texte effacé ne le ramène pas', () {
      final local = localConv(
          unread: 0, senderId: 9, preview: ConversationMerge.deletedPreview, at: DateTime.utc(2026, 12, 6, 0, 40, 10));
      final server = serverConv(unread: 0, senderId: 9, preview: 'A supprimer pour tous', at: '2026-12-06T00:40:11.000Z');
      final merged = ConversationMerge.mergeConversation(
        server: server,
        fromServer: fromServer(server),
        local: local,
        myId: 7,
        hasLocalPendingNewer: false,
      );
      expect(ConversationMerge.isDeletedPreview(merged.lastMessage.value), isTrue);
    });

    test('preserves local unread when local already has preview (no flash)', () {
      const myId = 7;
      final local = localConv(unread: 0, senderId: 9);
      final server = serverConv(unread: 3, senderId: 9);
      final merged = ConversationMerge.mergeConversation(
        server: server,
        fromServer: fromServer(server),
        local: local,
        myId: myId,
        hasLocalPendingNewer: false,
      );
      expect(merged.unreadCount.value, 0);
    });

    test('preserves local unread even if last message is mine (reducer owns 0)', () {
      const myId = 7;
      final local = localConv(unread: 4, senderId: myId);
      final server = serverConv(unread: 4, senderId: myId);
      final merged = ConversationMerge.mergeConversation(
        server: server,
        fromServer: fromServer(server),
        local: local,
        myId: myId,
        hasLocalPendingNewer: false,
      );
      expect(merged.unreadCount.value, 4);
    });

    test('preserves local unread when server claims newer (until msg sync)', () {
      const myId = 7;
      final local = localConv(
        unread: 0,
        senderId: 9,
        at: DateTime.utc(2026, 1, 1, 12),
      );
      final server = serverConv(
        unread: 2,
        senderId: 9,
        at: '2026-01-01T13:00:00.000Z',
      );
      final merged = ConversationMerge.mergeConversation(
        server: server,
        fromServer: fromServer(server),
        local: local,
        myId: myId,
        hasLocalPendingNewer: false,
      );
      expect(merged.unreadCount.value, 0);
    });

    test('preserves local unread + preview when pending newer', () {
      const myId = 7;
      final local = localConv(unread: 0, senderId: myId, preview: 'pending');
      final server = serverConv(unread: 5, senderId: 9, preview: 'old');
      final merged = ConversationMerge.mergeConversation(
        server: server,
        fromServer: fromServer(server),
        local: local,
        myId: myId,
        hasLocalPendingNewer: true,
      );
      expect(merged.lastMessage.value, 'pending');
      expect(merged.unreadCount.value, 0);
    });

    test('previewOrUnreadDiffers détecte unread / aperçu / nouvelle conv', () {
      DateTime? parse(dynamic v) =>
          v == null ? null : DateTime.tryParse(v.toString());

      expect(
        ConversationMerge.previewOrUnreadDiffers(
          local: null,
          server: serverConv(unread: 1),
          parseDate: parse,
        ),
        isTrue,
      );
      expect(
        ConversationMerge.previewOrUnreadDiffers(
          local: localConv(unread: 0),
          server: serverConv(unread: 2),
          parseDate: parse,
        ),
        isTrue,
      );
      expect(
        ConversationMerge.previewOrUnreadDiffers(
          local: localConv(unread: 1, preview: 'same', senderId: 9),
          server: serverConv(unread: 1, preview: 'same', senderId: 9),
          parseDate: parse,
        ),
        isFalse,
      );
    });

    test('serverPreviewAhead true seulement si serveur strictement plus récent', () {
      final local = localConv(
        unread: 0,
        at: DateTime.utc(2026, 1, 1, 12),
      );
      expect(
        ConversationMerge.serverPreviewAhead(
          local: local,
          serverAt: DateTime.utc(2026, 1, 1, 13),
          hasLocalPendingNewer: false,
        ),
        isTrue,
      );
      expect(
        ConversationMerge.serverPreviewAhead(
          local: local,
          serverAt: DateTime.utc(2026, 1, 1, 11),
          hasLocalPendingNewer: false,
        ),
        isFalse,
      );
      expect(
        ConversationMerge.serverPreviewAhead(
          local: local,
          serverAt: DateTime.utc(2026, 1, 1, 13),
          hasLocalPendingNewer: true,
        ),
        isFalse,
      );
    });
  });

  group('ConversationMerge.previewForMedia (type 6)', () {
    test('member_added JSON → aperçu localisé, pas le JSON brut', () {
      const json =
          '{"e":"member_added","by":12,"byName":"Chris","ids":[45],"names":["Marc"]}';
      final preview = ConversationMerge.previewForMedia(
        kSystemMessageType,
        json,
        null,
      );
      expect(preview, isNot(contains('"e"')));
      expect(preview, isNot(startsWith('{')));
      expect(preview, contains('Chris'));
    });
  });
}
