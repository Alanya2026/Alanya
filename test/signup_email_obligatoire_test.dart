// E-mail obligatoire à l'inscription, réglé depuis le back-office : l'écran lit
// la règle à l'ouverture, l'applique à la saisie, et bascule si le serveur
// refuse un compte sans e-mail (`EMAIL_REQUIRED`).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:talky_flutter/core/errors/app_error.dart';
import 'package:talky_flutter/core/errors/error_presenter.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/providers/auth_provider.dart';
import 'package:talky_flutter/screens/authentification/signup_screen.dart';
import 'package:talky_flutter/talky_api_client.dart';

class _FakeAuth extends ChangeNotifier implements AuthProvider {
  _FakeAuth({this.exige, this.refus});

  /// Réponse de `register-config` : true, false, ou null (serveur muet).
  final bool? exige;

  /// Code d'erreur que `register` doit produire, s'il en faut un.
  final String? refus;

  final List<String?> emailsEnvoyes = [];
  String? _error;
  String? _code;

  @override
  Future<bool?> fetchRegisterEmailRequired() async => exige;

  @override
  Future<void> register({
    required String password,
    required String nom,
    required String pseudo,
    String? email,
  }) async {
    emailsEnvoyes.add(email);
    if (refus != null) {
      _code = refus;
      // L'application passe par la langue choisie ; ici, le français.
      _error = presenterErreur(
        lookupAppLocalizations(const Locale('fr')),
        TalkyException('refus', 400, code: refus),
        domaine: ErrorDomain.auth,
        journaliser: false,
        avecDiagnostic: false,
      );
      notifyListeners();
    }
  }

  @override
  bool get isLoggedIn => false;
  @override
  bool get isLoading => false;
  @override
  String? get error => _error;
  @override
  String? get lastErrorCode => _code;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(_FakeAuth auth) => ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('fr'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const SignupScreen(),
      ),
    );

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// Remplit tout sauf l'e-mail, puis envoie.
Future<void> _remplirEtEnvoyer(WidgetTester t, {String email = ''}) async {
  final champs = find.byType(TextFormField);
  await t.enterText(champs.at(0), 'Awa Ndiaye');
  await t.enterText(champs.at(1), 'awa_nd');
  await t.enterText(champs.at(2), email);
  await t.enterText(champs.at(3), 'motdepasse1');
  await t.enterText(champs.at(4), 'motdepasse1');
  await t.ensureVisible(find.byType(ElevatedButton));
  await t.tap(find.byType(ElevatedButton));
  await _settle(t);
}

void main() {
  late AppLocalizations fr;
  setUpAll(() => fr = lookupAppLocalizations(const Locale('fr')));

  group('écran d\'inscription', () {
    testWidgets('e-mail facultatif : un compte sans e-mail part', (t) async {
      final auth = _FakeAuth(exige: false);
      await t.pumpWidget(_app(auth));
      await _settle(t);

      expect(find.text(fr.signupEmailOptionalSubtitle), findsOneWidget);
      expect(find.text(fr.signupEmailRequiredSubtitle), findsNothing);

      await _remplirEtEnvoyer(t);
      expect(auth.emailsEnvoyes, [null]);
    });

    testWidgets('e-mail exigé : annoncé d\'avance, champ vide refusé sur place',
        (t) async {
      final auth = _FakeAuth(exige: true);
      await t.pumpWidget(_app(auth));
      await _settle(t);

      expect(find.text(fr.signupEmailRequiredSubtitle), findsOneWidget);
      expect(find.text(fr.signupEmailOptionalSubtitle), findsNothing);

      await _remplirEtEnvoyer(t);
      expect(auth.emailsEnvoyes, isEmpty, reason: 'le formulaire bloque avant le serveur');
      expect(find.text(fr.validatorRequired), findsOneWidget);

      await _remplirEtEnvoyer(t, email: 'awa@example.com');
      expect(auth.emailsEnvoyes, ['awa@example.com']);
    });

    testWidgets('serveur muet puis refus EMAIL_REQUIRED : le champ bascule',
        (t) async {
      final auth = _FakeAuth(exige: null, refus: 'EMAIL_REQUIRED');
      await t.pumpWidget(_app(auth));
      await _settle(t);
      expect(find.text(fr.signupEmailOptionalSubtitle), findsOneWidget,
          reason: 'sans réponse, l\'e-mail reste facultatif');

      await _remplirEtEnvoyer(t);
      expect(auth.emailsEnvoyes, [null]);
      expect(find.text(fr.signupEmailRequiredSubtitle), findsNothing,
          reason: 'le champ vide est en erreur : son texte d\'aide cède la place');
      expect(find.text(fr.validatorRequired), findsOneWidget);
      expect(find.text(fr.errCodeEmailRequired), findsWidgets);
    });
  });

  group('fetchRegisterEmailRequired', () {
    Future<bool?> lire(http.Response Function(http.Request) serveur) =>
        TalkyApiClient(client: MockClient((r) async => serveur(r)))
            .fetchRegisterEmailRequired();

    test('lit la règle publique, sans jeton', () async {
      late http.Request recue;
      final r = await lire((req) {
        recue = req;
        return http.Response(jsonEncode({'emailRequired': true}), 200);
      });
      expect(r, isTrue);
      expect(recue.method, 'GET');
      expect(recue.url.path, endsWith('/auth/register-config'));
      expect(recue.headers.containsKey('Authorization'), isFalse);

      expect(await lire((_) => http.Response(jsonEncode({'emailRequired': false}), 200)), isFalse);
    });

    test('serveur ancien, réponse illisible ou panne : null', () async {
      expect(await lire((_) => http.Response('Not found', 404)), isNull);
      expect(await lire((_) => http.Response('<html>', 200)), isNull);
      expect(await lire((_) => http.Response(jsonEncode({'emailRequired': 'oui'}), 200)), isNull);
      expect(await lire((_) => throw const SocketExceptionFake()), isNull);
    });
  });

  test('EMAIL_REQUIRED est nommé dans les trois langues', () {
    for (final lang in ['fr', 'en', 'zh']) {
      final l10n = lookupAppLocalizations(Locale(lang));
      final texte = presenterErreur(
        l10n,
        TalkyException('Adresse e-mail requise', 400, code: 'EMAIL_REQUIRED'),
        domaine: ErrorDomain.auth,
        journaliser: false,
        avecDiagnostic: false,
      );
      expect(texte, l10n.errCodeEmailRequired, reason: lang);
    }
  });
}

class SocketExceptionFake implements Exception {
  const SocketExceptionFake();
}
