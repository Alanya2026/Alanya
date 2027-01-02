import 'dart:convert';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/services/safebox/safebox_controller.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_subscription_screen.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// « Mon abonnement » (lot 3, 22/12/2026) : mon offre, toutes les offres sans
/// bouton, et le rappel des 7 derniers jours.
void main() {
  setUpAll(LocaleController.new);
  final fr = lookupAppLocalizations(const Locale('fr'));
  const go = 1 << 30;

  Map<String, dynamic> offre(String code, String nom, int espace, int fichier, int prix, {bool recommande = false}) => {
        'code': code, 'name': {'fr': nom, 'en': nom}, 'safeboxBytes': espace * go, 'maxFileBytes': fichier * go,
        'price': prix, 'currency': 'XAF', 'durationMonths': 12, 'recommended': recommande,
      };
  final offres = [
    // La grille officielle (02/01/2027).
    offre('impulsion', 'Impulsion', 25, 1, 3800),
    offre('plus', 'Essentiel', 50, 2, 6500),
    offre('confort', 'Confort', 100, 4, 12000, recommande: true),
    offre('elite', 'Elite', 200, 5, 20000),
  ];
  Map<String, dynamic> reponse(Map<String, dynamic> actuelle) => {
        'current': actuelle,
        'free': {'quotaBytes': go, 'maxFileBytes': 300 << 20},
        'plans': offres,
      };
  final gratuit = reponse({
    'plan': null, 'name': null, 'free': true, 'team': false, 'quotaBytes': go, 'maxFileBytes': 300 << 20,
    'monthlyBytes': 3 * go, 'endsAt': null, 'autoRenew': false,
  });
  Map<String, dynamic> abonne(DateTime fin, {bool renouvele = false}) => reponse({
        'plan': 'plus', 'name': {'fr': 'Essentiel'}, 'free': false, 'team': false, 'quotaBytes': 50 * go,
        'maxFileBytes': 2 * go, 'monthlyBytes': 150 * go, 'endsAt': fin.toUtc().toIso8601String(), 'autoRenew': renouvele,
      });

  Future<SafeboxController> monter(WidgetTester tester, Map<String, dynamic> plans) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final c = SafeboxController(api: TalkyApiClient(client: MockClient((req) async {
      if (req.url.path.endsWith('/safebox/plans')) {
        return http.Response(jsonEncode(plans), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }
      return http.Response('{"error":"absent","code":"NOT_FOUND"}', 404);
    })));
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const SafeboxSubscriptionScreen(),
      ),
    ));
    // La réponse du faux serveur arrive en temps réel : on la laisse venir,
    // puis l'écran se redessine (la roue de chargement tourne sans fin).
    for (var i = 0; i < 6; i += 1) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    return c;
  }

  test('les 7 derniers jours, sans renouvellement automatique', () {
    final now = DateTime(2027, 3, 10, 15);
    SafeboxCurrentPlan fin(DateTime d, {bool auto = false}) => SafeboxPlans.fromJson(abonne(d, renouvele: auto)).current;
    expect(fin(DateTime(2027, 3, 14, 9)).daysLeft(now), 4);
    expect(fin(DateTime(2027, 3, 14, 9)).endsSoon(now), isTrue);
    expect(fin(DateTime(2027, 3, 17, 9)).endsSoon(now), isTrue, reason: '7 jours');
    expect(fin(DateTime(2027, 3, 18, 9)).endsSoon(now), isFalse, reason: '8 jours');
    expect(fin(DateTime(2027, 3, 10, 23)).daysLeft(now), 0);
    expect(fin(DateTime(2027, 3, 14, 9), auto: true).endsSoon(now), isFalse, reason: 'il se renouvelle');
    expect(SafeboxPlans.fromJson(gratuit).current.endsSoon(now), isFalse);
  });

  test('le modèle lit l\'offre, les offres et les noms traduits', () {
    final p = SafeboxPlans.fromJson(abonne(DateTime(2027, 3, 14)));
    expect(p.current.plan, 'plus');
    expect(p.current.free, isFalse);
    expect(p.freeQuotaBytes, go);
    expect(p.offers.map((o) => o.code), ['impulsion', 'plus', 'confort', 'elite']);
    expect(p.offers[2].recommended, isTrue);
    expect(safeboxLocalizedName({'fr': 'Élite', 'en': 'Elite'}, 'en'), 'Elite');
    expect(safeboxLocalizedName({'fr': 'Élite'}, 'zh'), 'Élite', reason: 'repli en français');
    expect(safeboxLocalizedName(null, 'fr'), isNull);
  });

  testWidgets('offre gratuite : Découverte, ce qu\'elle donne, et toutes les offres sans bouton', (tester) async {
    await monter(tester, gratuit);
    expect(find.text(fr.safeboxSubscriptionTitle), findsOneWidget);
    expect(find.text(fr.safeboxSubscriptionFreeName), findsNWidgets(2), reason: 'en haut, et dans la liste');
    expect(find.text(fr.safeboxSubscriptionYourPlanBadge), findsNWidgets(2), reason: 'l\'intitulé du haut et la pastille de la liste');
    expect(find.textContaining('300'), findsWidgets);
    for (final nom in ['Impulsion', 'Essentiel', 'Confort', 'Elite']) {
      expect(find.text(nom), findsOneWidget);
    }
    expect(find.text(fr.safeboxSubscriptionRecommended), findsOneWidget);
    expect(find.textContaining(fr.safeboxSubscriptionPayment), findsOneWidget);
    // À la place des prix, le stockage C8x de la grille ; aucun prix nulle
    // part, et l'adresse du site en texte simple (règles de Google Play).
    for (final volume in ['8 Go', '200 Go', '400 Go', '800 Go', '1,56 To']) {
      expect(find.text(volume), findsOneWidget, reason: volume);
    }
    expect(find.text(fr.safeboxSubscriptionC8x), findsNWidgets(5));
    expect(find.text(fr.safeboxSubscriptionFreeMonths), findsOneWidget);
    expect(find.textContaining('alanyabox.com'), findsOneWidget);
    expect(find.textContaining('FCFA'), findsNothing);
    expect(find.textContaining(RegExp(r'3.?800|6.?500|12.?000|20.?000')), findsNothing);
    // Aucune offre n'est un bouton.
    expect(find.byType(InkWell).evaluate().where((e) => (e.widget as InkWell).onTap != null), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('abonné à Plus : son offre marquée, sa date de fin', (tester) async {
    await monter(tester, abonne(DateTime.now().add(const Duration(days: 60))));
    expect(find.text(fr.safeboxSubscriptionYourPlanBadge), findsNWidgets(2), reason: 'l\'intitulé du haut et la pastille de la liste');
    expect(find.textContaining('Valable jusqu'), findsOneWidget);
    expect(find.textContaining('FCFA'), findsNothing);
    expect(find.textContaining('Se termine'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les 7 derniers jours : le rappel orange', (tester) async {
    await monter(tester, abonne(DateTime.now().add(const Duration(days: 5))));
    expect(find.byType(SafeboxEndsSoonNotice), findsOneWidget);
    expect(find.textContaining('Se termine dans'), findsOneWidget);
    expect(find.text(fr.safeboxSubscriptionAfterEnd('1 Go')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
