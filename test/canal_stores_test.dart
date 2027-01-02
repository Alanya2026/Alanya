// Versions des stores (01/01/2027) : le canal part au serveur, les pages du
// site s'ouvrent sous /app/, et rien ne montre un prix, un bouton d'achat ou un
// lien vers un paiement.
import 'dart:convert';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/config/app_niveau.dart';
import 'package:talky_flutter/core/config/canal_app.dart';
import 'package:talky_flutter/core/config/legal_urls.dart';
import 'package:talky_flutter/core/services/billing/entitlement_service.dart';
import 'package:talky_flutter/core/services/billing/entitlements.dart';
import 'package:talky_flutter/core/services/safebox/safebox_backup_background.dart';
import 'package:talky_flutter/core/services/safebox/safebox_phone_cleanup.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/core/utils/welcome_cta_payload.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/billing/subscription_screen.dart';
import 'package:talky_flutter/talky_api_client.dart';
import 'package:talky_flutter/widgets/billing/paywall_sheet.dart';
import 'package:talky_flutter/widgets/billing/plus_card.dart';
import 'package:talky_flutter/widgets/chat/welcome_cta_buttons.dart';

const _json = {'content-type': 'application/json; charset=utf-8'};

/// L'offre du régime essai, avec un prix et une adresse de paiement : une
/// version des stores ne doit montrer ni l'un ni l'autre.
Map<String, dynamic> _offre(Map<String, dynamic> droits) => {
      'model': 2,
      'phase': 'paid',
      'purchasable': true,
      'payUrl': 'https://alanyabox.com/offres',
      'plans': [
        {
          'code': 'impulsion',
          'name': {'fr': 'Impulsion', 'en': 'Impulsion', 'zh': 'Impulsion'},
          'durationMonths': 12,
          'price': 3800,
          'currency': 'XAF',
          'featured': true,
          'features': <String>[],
        },
      ],
      'features': <dynamic>[],
      'entitlements': droits,
    };

final _essaiFini = {
  'model': 2,
  'phase': 'paid',
  'trial': {'endsAt': '2026-01-01T00:00:00.000Z', 'active': false},
  'exempt': false,
  'features': {'outgoing': false},
};

final _essaiEnCours = {
  'model': 2,
  'phase': 'paid',
  'trial': {'endsAt': '2099-01-01T00:00:00.000Z', 'active': true},
  'exempt': false,
  'features': {'outgoing': true, 'translation': false},
};

Map<String, dynamic> _abonne({required String fin}) => {
      'model': 2,
      'phase': 'paid',
      'trial': {'endsAt': '2026-01-01T00:00:00.000Z', 'active': false},
      'exempt': false,
      'features': {'outgoing': true},
      'period': {
        'plan': 'impulsion',
        'startsAt': '2026-06-01T00:00:00.000Z',
        'endsAt': fin,
        'source': 0,
        'autoRenew': false,
      },
    };

/// Un client dont on garde les requêtes.
({TalkyApiClient api, List<http.BaseRequest> requetes}) _client(
    Map<String, dynamic> droits) {
  final requetes = <http.BaseRequest>[];
  final api = TalkyApiClient(
    client: MockClient((request) async {
      requetes.add(request);
      if (request.url.path.endsWith('/billing/offer')) {
        return http.Response(jsonEncode(_offre(droits)), 200, headers: _json);
      }
      if (request.url.path.endsWith('/billing/me')) {
        return http.Response(jsonEncode(droits), 200, headers: _json);
      }
      if (request.url.path.endsWith('/billing/history')) {
        return http.Response(
          jsonEncode({
            'periods': <dynamic>[],
            'payments': [
              {
                'id': 1,
                'amount': 3800,
                'currency': 'XAF',
                'status': 'succeeded',
                'createdAt': '2026-06-01T00:00:00.000Z',
              },
            ],
          }),
          200,
          headers: _json,
        );
      }
      return http.Response('{}', 404, headers: _json);
    }),
  );
  return (api: api, requetes: requetes);
}

Widget _app(Widget home, {TalkyApiClient? api, EntitlementService? droits}) {
  Widget app = MaterialApp(
    theme: AppTheme.light,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('fr'),
    home: home,
  );
  if (droits != null) {
    app = ChangeNotifierProvider<EntitlementService>.value(
        value: droits, child: app);
  }
  if (api != null) app = Provider<TalkyApiClient>.value(value: api, child: app);
  return app;
}

/// Rien qui ressemble à un prix ou à un achat.
/// [adresse] : le panneau écrit l'adresse du site, en texte simple.
void _sansAchat({bool adresse = false}) {
  expect(find.textContaining('FCFA'), findsNothing);
  expect(find.textContaining('3 800'), findsNothing);
  expect(find.textContaining('3800'), findsNothing);
  for (final t in [
    'Payer en ligne',
    'J\'ai un code',
    'Voir l\'offre',
    'S\'abonner',
    'Renouveler',
    'Me réabonner',
    'Découvrir l\'offre',
  ]) {
    expect(find.text(t), findsNothing, reason: t);
  }
  expect(find.textContaining('abonnez-vous'), findsNothing);
  expect(find.textContaining('Abonnez-vous'), findsNothing);
  expect(find.textContaining('alanyabox.com'), adresse ? findsOneWidget : findsNothing);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MiseAJourRequise.reinitialiser();
  });
  tearDown(() {
    CanalApp.essai = null;
    debugDefaultTargetPlatformOverride = null;
  });

  group('CanalApp', () {
    test('par défaut : l\'APK, tout permis', () {
      expect(CanalApp.canal, Canal.apk);
      expect(CanalApp.store, isFalse);
      expect(CanalApp.valeur, 'apk');
      expect(CanalApp.lienMiseAJour, isNull);
      expect(CanalApp.sauvegardeAutoPermise, isTrue);
    });

    test('Google Play : store, fiche Play, pas de sauvegarde automatique', () {
      CanalApp.essai = Canal.play;
      expect(CanalApp.store, isTrue);
      expect(CanalApp.valeur, 'play');
      expect(CanalApp.lienMiseAJour,
          'https://play.google.com/store/apps/details?id=com.alanyabox.com');
      expect(CanalApp.sauvegardeAutoPermise, isFalse);
    });

    test('App Store : store, la sauvegarde reste', () {
      CanalApp.essai = Canal.appstore;
      expect(CanalApp.store, isTrue);
      expect(CanalApp.valeur, 'appstore');
      expect(CanalApp.lienMiseAJour, startsWith('https://apps.apple.com/'));
      expect(CanalApp.sauvegardeAutoPermise, isTrue);
    });

    test('un iPhone est toujours la version de l\'App Store', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(CanalApp.canal, Canal.appstore);
      expect(CanalApp.store, isTrue);
    });
  });

  group('pages du site', () {
    test('APK : les pages publiques', () {
      expect(LegalUrls.termsOfService, 'https://alanyabox.com/conditions');
      expect(LegalUrls.helpCenter, 'https://alanyabox.com/aide');
      expect(LegalUrls.desktopVault, 'https://alanyabox.com/coffre');
    });

    test('store : les pages /app/, sans offres ni paiement', () {
      CanalApp.essai = Canal.play;
      expect(LegalUrls.termsOfService, 'https://alanyabox.com/app/conditions');
      expect(LegalUrls.privacyPolicy,
          'https://alanyabox.com/app/confidentialite');
      expect(LegalUrls.openSourceLicenses,
          'https://alanyabox.com/app/licences');
      expect(LegalUrls.helpCenter, 'https://alanyabox.com/app/aide');
      expect(LegalUrls.desktopVault, 'https://alanyabox.com/app/coffre');
    });

    test('lien reçu : tel quel dans l\'APK', () {
      for (final u in [
        'https://alanyabox.com/',
        'https://alanyabox.com/offres',
        'https://exemple.com/page',
      ]) {
        expect(LegalUrls.lienOuvrable(Uri.parse(u)), Uri.parse(u));
      }
    });

    test('lien reçu dans un store : page /app/, l\'aide à défaut, rien ailleurs',
        () {
      CanalApp.essai = Canal.appstore;
      String? ouvert(String u) => LegalUrls.lienOuvrable(Uri.parse(u))?.toString();
      expect(ouvert('https://alanyabox.com/'), 'https://alanyabox.com/app/aide');
      expect(ouvert('https://alanyabox.com/offres'),
          'https://alanyabox.com/app/aide');
      expect(ouvert('https://alanyabox.com/paiement?offre=impulsion'),
          'https://alanyabox.com/app/aide');
      expect(ouvert('https://alanyabox.com/conditions'),
          'https://alanyabox.com/app/conditions');
      expect(ouvert('https://alanyabox.com/confidentialite.html'),
          'https://alanyabox.com/app/confidentialite');
      expect(ouvert('https://alanyabox.com/app/coffre'),
          'https://alanyabox.com/app/coffre');
      expect(ouvert('https://alanyabox.com/aide#compte'),
          'https://alanyabox.com/app/aide#compte');
      for (final u in [
        'https://exemple.com/',
        'http://alanyabox.com/aide',
        'https://www.alanyabox.com/aide',
        'https://alanyabox.com:8443/aide',
        'https://moi@alanyabox.com/aide',
      ]) {
        expect(ouvert(u), isNull, reason: u);
      }
    });
  });

  group('mise à jour requise', () {
    test('store : jamais l\'APK du site, la fiche du store', () {
      CanalApp.essai = Canal.play;
      MiseAJourRequise.signaler('https://alanyabox.com/android');
      expect(MiseAJourRequise.lien.value, CanalApp.lienMiseAJour);
      MiseAJourRequise.reinitialiser();
      MiseAJourRequise.signaler(null);
      expect(MiseAJourRequise.lien.value, CanalApp.lienMiseAJour);
      MiseAJourRequise.reinitialiser();
      const fiche =
          'https://play.google.com/store/apps/details?id=com.alanyabox.com';
      MiseAJourRequise.signaler(fiche);
      expect(MiseAJourRequise.lien.value, fiche);
    });

    test('APK : le lien du serveur, la page de téléchargement à défaut', () {
      MiseAJourRequise.signaler('https://alanyabox.com/android');
      expect(MiseAJourRequise.lien.value, 'https://alanyabox.com/android');
      MiseAJourRequise.reinitialiser();
      MiseAJourRequise.signaler(null);
      expect(MiseAJourRequise.lien.value, kLienApkParDefaut);
    });
  });

  group('en-tête de canal', () {
    Future<String?> canalEnvoye() async {
      final c = _client(_essaiFini);
      await EntitlementService(api: c.api).loadOffer();
      final offre =
          c.requetes.firstWhere((r) => r.url.path.endsWith('/billing/offer'));
      return offre.headers[kEnTeteCanalApp];
    }

    test('l\'APK se dit APK', () async {
      expect(await canalEnvoye(), 'apk');
    });

    test('la version Play se dit Play', () async {
      CanalApp.essai = Canal.play;
      expect(await canalEnvoye(), 'play');
    });
  });

  group('panneau d\'une fonctionnalité fermée, version des stores', () {
    Future<void> pump(WidgetTester tester, Map<String, dynamic> droits,
        {PlusFeature? feature, bool outgoing = false}) async {
      CanalApp.essai = Canal.play;
      final c = _client(droits);
      final service = EntitlementService(api: c.api);
      await service.apply(droits);
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          child: PaywallSheet(feature: feature, outgoing: outgoing),
        ),
      )));
      await tester.pump();
      // Pas d'offre chargée : aucun prix à montrer.
      expect(c.requetes.where((r) => r.url.path.endsWith('/billing/offer')),
          isEmpty);
    }

    testWidgets('essai fini : les faits, un seul bouton pour fermer',
        (tester) async {
      await pump(tester, _essaiFini, outgoing: true);
      expect(find.text('Vous ne pouvez plus envoyer ni appeler'), findsOneWidget);
      expect(
          find.text('Vous recevez toujours vos messages et vos appels. '
              'L\'envoi de messages et les appels demandent un abonnement actif.'),
          findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'OK'), findsOneWidget);
      expect(find.byType(OutlinedButton), findsNothing);
      _sansAchat(adresse: true);
    });

    testWidgets('fonctionnalité fermée : son nom, pas d\'offre', (tester) async {
      await pump(tester, _essaiEnCours, feature: PlusFeature.translation);
      expect(find.text('Traduire vos messages'), findsOneWidget);
      expect(
          find.text(
              'Cette fonctionnalité n\'est pas incluse dans votre offre actuelle.'),
          findsOneWidget);
      _sansAchat(adresse: true);
    });
  });

  group('carte du profil, version des stores', () {
    Future<void> pump(WidgetTester tester, Map<String, dynamic> droits) async {
      CanalApp.essai = Canal.play;
      final c = _client(droits);
      final service = EntitlementService(api: c.api);
      await service.apply(droits);
      await tester.pumpWidget(_app(
        const Scaffold(body: SingleChildScrollView(child: PlusCard())),
        droits: service,
      ));
      await tester.pump();
    }

    testWidgets('essai en cours : la date, pas de « S\'abonner »',
        (tester) async {
      await pump(tester, _essaiEnCours);
      expect(find.textContaining('Gratuit jusqu\'au'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      _sansAchat();
    });

    testWidgets('essai fini : ce qui reste possible, sans bouton',
        (tester) async {
      await pump(tester, _essaiFini);
      expect(find.text('Vous ne pouvez plus envoyer ni appeler'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      _sansAchat();
    });

    testWidgets('abonnement qui finit bientôt : les jours, pas « Renouveler »',
        (tester) async {
      final fin = DateTime.now().toUtc().add(const Duration(days: 3));
      await pump(tester, _abonne(fin: fin.toIso8601String()));
      expect(find.textContaining('jours.'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      _sansAchat();
    });
  });

  group('« Mon abonnement », version des stores', () {
    testWidgets('l\'état seulement : ni bouton, ni paiements, ni prix',
        (tester) async {
      CanalApp.essai = Canal.play;
      final fin = DateTime.now().toUtc().add(const Duration(days: 3));
      final droits = _abonne(fin: fin.toIso8601String());
      final c = _client(droits);
      final service = EntitlementService(api: c.api);
      await service.apply(droits);
      await tester.pumpWidget(_app(
        const SubscriptionScreen(),
        api: c.api,
        droits: service,
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('Prend fin le'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(SwitchListTile), findsNothing);
      expect(find.text('PAIEMENTS'), findsNothing);
      expect(find.text('Paiements'), findsNothing);
      _sansAchat();
    });
  });

  group('boutons du message de bienvenue', () {
    const payload = WelcomeCtaPayload(buttons: [
      WelcomeCtaButton(
          label: 'Visitez AlanyaBox', action: 'url', target: 'https://alanyabox.com/'),
      WelcomeCtaButton(
          label: 'Ailleurs', action: 'url', target: 'https://exemple.com/'),
      WelcomeCtaButton(label: 'Mon profil', action: 'route', target: 'profile'),
    ]);

    Future<void> pump(WidgetTester tester) => tester.pumpWidget(_app(Scaffold(
          body: WelcomeCtaButtons(payload: payload, onRoute: (_) {}),
        )));

    testWidgets('APK : tous les boutons', (tester) async {
      await pump(tester);
      expect(find.byType(TextButton), findsNWidgets(3));
    });

    testWidgets('store : pas de lien vers un autre site', (tester) async {
      CanalApp.essai = Canal.play;
      await pump(tester);
      expect(find.text('Visitez AlanyaBox'), findsOneWidget);
      expect(find.text('Mon profil'), findsOneWidget);
      expect(find.text('Ailleurs'), findsNothing);
    });
  });

  group('coffre, version Play', () {
    test('la sauvegarde automatique reste éteinte', () async {
      await const SafeboxBackupSettings(enabled: true).save();
      expect((await loadSafeboxBackupSettings()).enabled, isTrue);
      CanalApp.essai = Canal.play;
      expect((await loadSafeboxBackupSettings()).enabled, isFalse);
    });

    test('rien ne quitte le téléphone', () async {
      await SafeboxPhoneCleanup.always.save();
      expect(await SafeboxPhoneCleanup.load(), SafeboxPhoneCleanup.always);
      CanalApp.essai = Canal.play;
      expect(await SafeboxPhoneCleanup.load(), SafeboxPhoneCleanup.keep);
    });
  });
}
