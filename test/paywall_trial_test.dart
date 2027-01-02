import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/config/canal_app.dart';
import 'package:talky_flutter/core/services/billing/entitlement_service.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/talky_api_client.dart';
import 'package:talky_flutter/widgets/billing/paywall_sheet.dart';

/// Le panneau d'abonnement : ce qui est fermé, et où s'abonner, sans prix ni
/// lien. L'APK du site permet aussi de saisir un code.
void main() {
  Map<String, dynamic> offer({String? payUrl}) => {
        'model': 2,
        'phase': 'paid',
        'purchasable': true,
        if (payUrl != null) 'payUrl': payUrl,
        'plans': [
          {
            'code': 'plus_annuel',
            'name': {'fr': 'Annuel', 'en': 'Yearly', 'zh': '年度'},
            'durationMonths': 12,
            'price': 1000,
            'currency': 'XAF',
            'featured': true,
            'features': <String>[],
          },
        ],
        'features': <dynamic>[],
        'entitlements': {
          'model': 2,
          'phase': 'paid',
          'trial': {'endsAt': '2026-01-01T00:00:00.000Z', 'active': false},
          'exempt': false,
          'features': {'outgoing': false},
        },
      };

  Future<void> pump(
    WidgetTester tester, {
    String? payUrl,
    bool outgoing = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final api = TalkyApiClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/billing/offer')) {
          return http.Response(jsonEncode(offer(payUrl: payUrl)), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response('{}', 404);
      }),
    );
    final service = EntitlementService(api: api);
    await service.loadOffer();
    await service.apply(offer()['entitlements'] as Map<String, dynamic>);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('fr'),
      home: Scaffold(body: SingleChildScrollView(child: PaywallSheet(outgoing: outgoing))),
    ));
    await tester.pump();
  }

  /// Ni prix, ni bouton ou lien de paiement (décision du 02/01/2027).
  void sansPaiement(WidgetTester tester) {
    expect(find.text('Payer en ligne'), findsNothing);
    expect(find.textContaining(RegExp(r'1.?000')), findsNothing);
    expect(find.textContaining('/ an'), findsNothing);
    expect(find.textContaining('FCFA'), findsNothing);
    // L'adresse du site : du texte, que rien ne rend cliquable.
    final adresse = find.textContaining('alanyabox.com');
    expect(adresse, findsOneWidget);
    expect(tester.widget<Text>(adresse).textSpan, isNull);
    expect(find.ancestor(of: adresse, matching: find.byType(InkWell)), findsNothing);
  }

  testWidgets('essai fini : on reçoit toujours, il faut s\'abonner pour envoyer',
      (tester) async {
    await pump(tester, payUrl: 'https://alanyabox.com/offres');
    expect(find.text('Vous ne pouvez plus envoyer ni appeler'), findsOneWidget);
    expect(find.textContaining('Vous recevez toujours vos messages et vos appels'),
        findsOneWidget);
    sansPaiement(tester);
    expect(find.text('J\'ai un code'), findsNothing, reason: 'l\'APK du site, comme Google Play');
  });

  testWidgets('version Play : la même phrase, sans saisie de code', (tester) async {
    CanalApp.essai = Canal.play;
    addTearDown(() => CanalApp.essai = null);
    await pump(tester, payUrl: 'https://alanyabox.com/offres');
    sansPaiement(tester);
    expect(find.text('J\'ai un code'), findsNothing);
  });
}
