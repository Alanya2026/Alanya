import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:talky_flutter/core/db/app_database.dart';
import 'package:talky_flutter/core/services/safebox/safebox_controller.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/providers/auth_provider.dart';
import 'package:talky_flutter/providers/chat_provider.dart';
import 'package:talky_flutter/screens/safebox/safebox_chat_picker.dart';
import 'package:talky_flutter/talky_api_client.dart';

class _Chat extends ChangeNotifier implements ChatProvider {
  @override
  Stream<List<LocalConversation>> watchConversations() => Stream.value(const []);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Auth extends ChangeNotifier implements AuthProvider {
  @override
  dynamic noSuchMethod(Invocation i) => i.memberName == #currentUser ? null : super.noSuchMethod(i);
}

/// Envoyer des dossiers entiers : découpage au-delà de 500 fichiers, et
/// reprise après une coupure sans rien envoyer deux fois.
void main() {
  test('découpage : « Kribi · 1/3 », une carte vide disparaît, les fichiers à part sans titre', () {
    final parts = safeboxShareParts<int>([
      ('Kribi', List.generate(1200, (i) => i)),
      ('Vide', const []),
      ('Noël', [1, 2]),
      (null, [7]),
    ]);
    expect(parts.map((p) => p.$1), ['Kribi · 1/3', 'Kribi · 2/3', 'Kribi · 3/3', 'Noël', null]);
    expect(parts.map((p) => p.$2.length), [500, 500, 200, 2, 1]);
    expect(parts[1].$2.first, 500, reason: 'dans l\'ordre, sans trou ni doublon');
    expect(safeboxShareParts<int>([('Juste', List.generate(500, (i) => i))]).single.$1, 'Juste');
  });

  test('coupure au milieu : tout est tenté, l\'erreur remonte, le nouvel essai n\'envoie que le reste', () async {
    final envoyes = <String>[];
    final done = <String>{};
    var coupure = true;
    Future<void> envoyer(int part, int conv) async {
      if (coupure && part == 1 && conv == 20) throw Exception('réseau');
      envoyes.add('$part:$conv');
    }

    await expectLater(
      safeboxSendParts(parts: 2, conversationIds: [10, 20], done: done, send: envoyer),
      throwsException,
    );
    expect(envoyes, ['0:10', '0:20', '1:10'], reason: 'les autres sont partis malgré la coupure');

    coupure = false;
    envoyes.clear();
    expect(await safeboxSendParts(parts: 2, conversationIds: [10, 20], done: done, send: envoyer), isTrue);
    expect(envoyes, ['1:20'], reason: 'seul ce qui manquait');
  });

  for (final parts in [0, 2]) {
    testWidgets('la limite de 500 fichiers est annoncée avant l\'envoi, si elle joue ($parts envois)', (tester) async {
      final fr = lookupAppLocalizations(const Locale('fr'));
      final f = SafeboxFile.fromJson(const {'id': 1, 'folderId': 2, 'name': 'a.mp3', 'ext': 'mp3', 'family': 'audios', 'plainBytes': 9});
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatProvider>.value(value: _Chat()),
          ChangeNotifierProvider<AuthProvider>.value(value: _Auth()),
          ChangeNotifierProvider(create: (_) => SafeboxController(api: TalkyApiClient())),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('fr'),
          home: SafeboxChatPickerScreen(
            file: f,
            folder: (name: 'Kribi', files: [f], asIs: false),
            parts: parts,
            send: (_, _, _) async => null,
          ),
        ),
      ));
      await tester.pump();
      expect(find.text(fr.safeboxSendLimit(500, 2)), parts > 1 ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
