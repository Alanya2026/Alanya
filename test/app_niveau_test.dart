import 'dart:convert';
import 'dart:io';

import 'package:talky_flutter/api/socket_auth_recovery.dart';
import 'package:talky_flutter/core/config/app_niveau.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/mise_a_jour_requise_screen.dart';
import 'package:talky_flutter/talky_api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(MiseAJourRequise.reinitialiser);

  group('MiseAJourRequise', () {
    test('retient un lien https donné par le serveur', () {
      MiseAJourRequise.signaler('https://www.alanya237.com/telecharger');
      expect(MiseAJourRequise.lien.value, 'https://www.alanya237.com/telecharger');
    });

    test('lien absent ou non https : lien de la release par défaut', () {
      MiseAJourRequise.signaler(null);
      expect(MiseAJourRequise.lien.value, kLienApkParDefaut);
      MiseAJourRequise.reinitialiser();
      MiseAJourRequise.signaler('http://exemple.com/a.apk');
      expect(MiseAJourRequise.lien.value, kLienApkParDefaut);
      MiseAJourRequise.reinitialiser();
      MiseAJourRequise.signaler('javascript:alert(1)');
      expect(MiseAJourRequise.lien.value, kLienApkParDefaut);
    });

    test('ne réagit qu’au code de mise à jour ou au statut 426', () {
      expect(MiseAJourRequise.signalerSiRefus(statut: 401, code: 'TOKEN_EXPIRED'), isFalse);
      expect(MiseAJourRequise.lien.value, isNull);
      expect(MiseAJourRequise.signalerSiRefus(code: kCodeMiseAJourRequise), isTrue);
      expect(MiseAJourRequise.lien.value, kLienApkParDefaut);
    });
  });

  test('socket : le refus de version est définitif', () {
    expect(
      socketAuthRecovery(code: kCodeMiseAJourRequise, hasRefreshToken: true, attempts: 0),
      SocketAuthRecovery.giveUp,
    );
  });

  test('le niveau natif Android est celui de Flutter', () {
    final kt = File(
      'android/app/src/main/kotlin/com/alanya237/alanya/NativeAuth.kt',
    ).readAsStringSync();
    expect(kt, contains('const val NIVEAU_APP = $kNiveauApp\n'));
    expect(kt, contains('const val EN_TETE_NIVEAU = "$kEnTeteNiveauApp"'));
  });

  group('client HTTP', () {
    test('renouvellement refusé (426) : signal levé, session gardée, niveau envoyé', () async {
      final vues = <http.Request>[];
      final api = TalkyApiClient(
        client: MockClient((req) async {
          vues.add(req);
          if (req.url.path.endsWith('/auth/me')) {
            return http.Response('{"error":"expiré","code":"TOKEN_EXPIRED"}', 401);
          }
          return http.Response(
            jsonEncode({
              'error': 'Mettez à jour Alanya pour continuer',
              'code': kCodeMiseAJourRequise,
              'niveauMin': 2,
              'url': 'https://www.alanya237.com/apk',
            }),
            426,
          );
        }),
      )
        ..setToken('acces')
        ..setRefreshToken('rafraichissement');

      await expectLater(
        api.getMe(),
        throwsA(
          isA<TalkyException>()
              .having((e) => e.statusCode, 'statut', 426)
              .having((e) => e.code, 'code', kCodeMiseAJourRequise),
        ),
      );
      expect(MiseAJourRequise.lien.value, 'https://www.alanya237.com/apk');
      // Pas d'effacement : le jeton de renouvellement est toujours là.
      expect(api.currentRefreshToken, 'rafraichissement');

      expect(vues, hasLength(2));
      for (final r in vues) {
        expect(r.headers[kEnTeteNiveauApp], '$kNiveauApp');
      }
      final corps = jsonDecode(vues.last.body) as Map;
      expect(corps['niveauApp'], kNiveauApp);
    });
  });

  group('écran', () {
    Widget app() => MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('fr'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (_, child) => MiseAJourRequiseGarde(child: child!),
          home: const Scaffold(body: Text('accueil')),
        );

    testWidgets('caché tant que rien n’est refusé, puis recouvre tout', (tester) async {
      await tester.pumpWidget(app());
      expect(find.text('accueil'), findsOneWidget);
      expect(find.text('Mettez à jour AlanyaBox'), findsNothing);

      MiseAJourRequise.signaler(null);
      await tester.pump();
      expect(find.text('Mettez à jour AlanyaBox'), findsOneWidget);
      expect(find.text('Télécharger la mise à jour'), findsOneWidget);
      // L'application reste montée dessous, mais rien n'y est accessible.
      expect(find.text('accueil'), findsOneWidget);
      expect(find.text('accueil').hitTestable(), findsNothing);
    });
  });
}
