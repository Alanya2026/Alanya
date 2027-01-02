// Coffre en lecture seule (lot 4 du serveur, 31/12/2026) : l'essai Découverte
// est fini et aucun abonnement ne court. L'accueil le dit (bandeau), et rien
// n'essaie plus d'ajouter : le panneau explique pourquoi, sans prix ni achat
// dans la version des stores. Un commentaire existant s'ouvre encore, pour
// l'effacer.
import 'dart:convert';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/config/canal_app.dart';
import 'package:talky_flutter/core/services/billing/entitlement_service.dart';
import 'package:talky_flutter/core/services/billing/entitlements.dart';
import 'package:talky_flutter/core/services/safebox/safebox_controller.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_home_screen.dart';
import 'package:talky_flutter/screens/safebox/safebox_keep_sheet.dart';
import 'package:talky_flutter/screens/safebox/safebox_note_widgets.dart';
import 'package:talky_flutter/talky_api_client.dart';
import 'package:talky_flutter/widgets/billing/paywall_sheet.dart';

void main() {
  setUpAll(LocaleController.new);
  const go = 1 << 30;
  final fr = lookupAppLocalizations(const Locale('fr'));

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => CanalApp.essai = null);

  http.Response json(Object body, [int code = 200]) =>
      http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json; charset=utf-8'});

  Map<String, dynamic> vue({bool? lectureSeule}) => {
        if (lectureSeule != null) 'readOnly': lectureSeule,
        'quota': {
          'quotaBytes': go,
          'usedBytes': go ~/ 2,
          'pendingBytes': 0,
          'trashBytes': 0,
          'plus': false,
          'baseQuotaBytes': go,
          'byRoot': {
            'photos': {'bytes': go ~/ 2, 'files': 40},
          },
        },
        'roots': [
          for (final (i, r) in ['photos', 'videos', 'audios', 'documents', 'albums', 'partager'].indexed)
            {'id': 11 + i, 'root': r},
        ],
        'limits': {'maxFileBytes': go, 'blockBytes': 8 << 20, 'maxPreviewBytes': 262144, 'extensions': {}},
      };

  /// Un faux serveur, dont on garde les requêtes.
  ({MockClient client, List<http.Request> requetes}) serveur({required bool lectureSeule}) {
    final requetes = <http.Request>[];
    final client = MockClient((req) async {
      requetes.add(req);
      final chemin = req.url.path;
      if (chemin.endsWith('/safebox')) return json(vue(lectureSeule: lectureSeule));
      if (chemin.endsWith('/safebox/albums/recent')) return json({'albums': []});
      final m = RegExp(r'/safebox/folders/(\d+)$').firstMatch(chemin);
      if (m != null) {
        return json({
          'folder': {'id': int.parse(m.group(1)!), 'parentId': null, 'root': 'photos', 'name': null, 'depth': 0},
          'breadcrumbs': [],
          'folders': [],
          'files': [],
          'nextCursor': null,
        });
      }
      return json({'error': 'inconnu', 'code': 'NOT_FOUND'}, 404);
    });
    return (client: client, requetes: requetes);
  }

  Widget app(SafeboxController c, Widget home) => ChangeNotifierProvider<SafeboxController>.value(
        value: c,
        child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('fr'),
          home: home,
        ),
      );

  void ecranDeTelephone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
  }

  /// Démonte l'écran puis ferme le contrôleur : ses minuteries s'arrêtent avec lui.
  Future<void> demonter(WidgetTester tester, SafeboxController c) async {
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  }

  /// Referme le panneau : un seul s'ouvre à la fois, et le suivant attend
  /// que celui-ci soit fermé.
  Future<void> fermerPanneau(WidgetTester tester) async {
    Navigator.of(tester.element(find.text(fr.paywallSafeboxWriteTitle))).pop();
    await tester.pumpAndSettle();
    expect(find.text(fr.paywallSafeboxWriteTitle), findsNothing);
  }

  Future<SafeboxController> accueil(WidgetTester tester, {required bool lectureSeule}) async {
    ecranDeTelephone(tester);
    final c = SafeboxController(api: TalkyApiClient(client: serveur(lectureSeule: lectureSeule).client));
    await tester.pumpWidget(app(c, const SafeboxHomeScreen()));
    await tester.pumpAndSettle();
    return c;
  }

  test('la vue d\'ensemble lit readOnly, absent : ouvert', () {
    expect(SafeboxOverview.fromJson(vue(lectureSeule: true)).readOnly, isTrue);
    expect(SafeboxOverview.fromJson(vue(lectureSeule: false)).readOnly, isFalse);
    expect(SafeboxOverview.fromJson(vue()).readOnly, isFalse, reason: 'ancien serveur');
  });

  testWidgets('coffre ouvert : ni bandeau, « + » propose où ranger', (tester) async {
    final c = await accueil(tester, lectureSeule: false);
    expect(c.readOnly, isFalse);
    expect(find.text(fr.safeboxReadOnlyBanner), findsNothing);
    await tester.tap(find.byTooltip(fr.safeboxAddFiles));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxAddTo), findsOneWidget);
    expect(find.text(fr.paywallSafeboxWriteTitle), findsNothing);
    await demonter(tester, c);
  });

  testWidgets('APK : le bandeau mène au panneau, « + » l\'ouvre au lieu d\'ajouter', (tester) async {
    final c = await accueil(tester, lectureSeule: true);
    expect(c.readOnly, isTrue);
    expect(find.text(fr.safeboxReadOnlyBanner), findsOneWidget);
    expect(find.text(fr.paywallSeeOffer), findsOneWidget);
    await tester.tap(find.byTooltip(fr.safeboxAddFiles));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxAddTo), findsNothing, reason: 'pas de choix du dossier pour rien');
    expect(find.text(fr.paywallSafeboxWriteTitle), findsOneWidget);
    expect(find.text(fr.paywallSafeboxWriteBody), findsOneWidget);
    await fermerPanneau(tester);
    await demonter(tester, c);
  });

  testWidgets('version Play : même bandeau, panneau sans prix ni achat', (tester) async {
    CanalApp.essai = Canal.play;
    final c = await accueil(tester, lectureSeule: true);
    expect(find.text(fr.safeboxReadOnlyBanner), findsOneWidget);
    expect(find.text(fr.paywallSeeOffer), findsOneWidget);
    await tester.tap(find.byTooltip(fr.safeboxAddFiles));
    await tester.pumpAndSettle();
    expect(find.text(fr.paywallSafeboxWriteTitle), findsOneWidget);
    expect(find.text(fr.storeSafeboxWriteBody), findsOneWidget);
    expect(find.widgetWithText(FilledButton, fr.commonOk), findsOneWidget);
    for (final t in [fr.paywallHaveCode, fr.paywallSafeboxWriteBody]) {
      expect(find.text(t), findsNothing, reason: t);
    }
    // Le site en texte simple, comme dans l'APK : ni prix, ni lien.
    expect(find.text(fr.safeboxSubscriptionPayment), findsOneWidget);
    expect(find.textContaining('FCFA'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, fr.commonOk));
    await tester.pumpAndSettle();
    expect(find.text(fr.paywallSafeboxWriteTitle), findsNothing);
    await demonter(tester, c);
  });

  testWidgets('« Garder » ne part pas au serveur', (tester) async {
    ecranDeTelephone(tester);
    final s = serveur(lectureSeule: true);
    final c = SafeboxController(api: TalkyApiClient(client: s.client));
    bool? garde;
    await tester.pumpWidget(app(
      c,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => garde = await safeboxKeepShareFile(context, 42),
              child: const Text('garder'),
            ),
          ),
        ),
      ),
    ));
    await tester.runAsync(c.refreshOverview);
    expect(c.readOnly, isTrue);
    s.requetes.clear();
    await tester.tap(find.text('garder'));
    await tester.pumpAndSettle();
    expect(garde, isFalse);
    expect(s.requetes.where((r) => r.method != 'GET'), isEmpty, reason: 'le serveur aurait refusé');
    expect(find.text(fr.paywallSafeboxWriteTitle), findsOneWidget);
    await fermerPanneau(tester);
    await demonter(tester, c);
  });

  testWidgets('commentaire : un nouveau ne s\'ouvre pas, un existant oui (pour l\'effacer)', (tester) async {
    ecranDeTelephone(tester);
    final c = SafeboxController(api: TalkyApiClient(client: serveur(lectureSeule: true).client));
    SafeboxFile photo({SafeboxNote? note}) => SafeboxFile(
          id: 7, folderId: 11, name: 'Plage.jpg', ext: 'jpg', mime: 'image/jpeg', family: SafeboxFamily.photos,
          plainBytes: 1000, storedBytes: 1016, originalBytes: null, compressed: false, cipherFormat: 'SBX1', key: null,
          previewUrl: null, note: note,
        );
    await tester.pumpWidget(app(
      c,
      Builder(
        builder: (context) => Scaffold(
          body: Column(
            children: [
              TextButton(onPressed: () => showSafeboxNoteEditor(context, photo()), child: const Text('nouveau')),
              TextButton(
                onPressed: () => showSafeboxNoteEditor(context, photo(note: const SafeboxNote(text: 'Kribi'))),
                child: const Text('existant'),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.runAsync(c.refreshOverview);

    await tester.tap(find.text('nouveau'));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxNoteAdd), findsNothing);
    expect(find.text(fr.paywallSafeboxWriteTitle), findsOneWidget);
    await fermerPanneau(tester);

    await tester.tap(find.text('existant'));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxNoteEdit), findsOneWidget);
    expect(find.text(fr.paywallSafeboxWriteTitle), findsNothing);
    await demonter(tester, c);
  });

  testWidgets('compte restreint, version des stores : le texte du coffre, pas celui de l\'envoi', (tester) async {
    CanalApp.essai = Canal.play;
    final droits = EntitlementService(
      api: TalkyApiClient(client: MockClient((_) async => json({'error': 'inconnu'}, 404))),
    );
    await droits.apply({
      'model': 2,
      'phase': 'paid',
      'trial': {'endsAt': '2026-01-01T00:00:00.000Z', 'active': false},
      'exempt': false,
      'features': {'outgoing': false},
    });
    expect(droits.canSend, isFalse);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('fr'),
      home: const Scaffold(body: SingleChildScrollView(child: PaywallSheet(feature: PlusFeature.safeboxWrite))),
    ));
    await tester.pump();
    expect(find.text(fr.paywallSafeboxWriteTitle), findsOneWidget);
    expect(find.text(fr.storeSafeboxWriteBody), findsOneWidget);
    expect(find.text(fr.plusCardRestrictedTitle), findsNothing);
    expect(find.text(fr.storeOutgoingBody), findsNothing);
  });

  test('le refus du serveur nomme la fonctionnalité', () {
    expect(PlusFeature.fromCode('safebox_write'), PlusFeature.safeboxWrite);
  });
}
