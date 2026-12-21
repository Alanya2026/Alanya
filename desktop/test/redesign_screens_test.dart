// Les écrans redessinés du coffre sur ordinateur (21/12/2026) : ils
// s'affichent sans erreur, en grande et en petite fenêtre, avec les textes
// de la maquette.

import 'dart:convert';
import 'dart:io';

import 'package:alanya_coffre/browse/home_view.dart';
import 'package:alanya_coffre/browse/usage_view.dart';
import 'package:alanya_coffre/core/desktop_api.dart';
import 'package:alanya_coffre/core/session.dart';
import 'package:alanya_coffre/core/session_store.dart';
import 'package:alanya_coffre/core/settings.dart';
import 'package:alanya_coffre/core/vault.dart';
import 'package:alanya_coffre/l10n/app_localizations.dart';
import 'package:alanya_coffre/settings/settings_view.dart';
import 'package:alanya_coffre/shell/lock_gate.dart';
import 'package:alanya_coffre/shell/transfers_view.dart';
import 'package:alanya_coffre/ui/common.dart';
import 'package:alanya_coffre/ui/style.dart';
import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Envois implements SafeboxJobStore {
  @override
  Future<List<SafeboxUploadJob>> loadJobs() async => const [];
  @override
  Future<void> saveJobs(List<SafeboxUploadJob> jobs) async {}
  @override
  Future<Uint8List?> loadKey(String jobId) async => null;
  @override
  Future<void> saveKey(String jobId, Uint8List key) async {}
  @override
  Future<void> deleteKey(String jobId) async {}
}

const _mo = 1024 * 1024;

Map<String, dynamic> _vue({bool pin = false}) => {
      'quota': {
        'quotaBytes': 1024 * _mo,
        'usedBytes': 400 * _mo,
        'pendingBytes': 0,
        'trashBytes': 0,
        'originalBytes': 1600 * _mo,
        'savings': {'storedBytes': 300 * _mo, 'originalBytes': 1500 * _mo},
        'byRoot': {
          'photos': {'bytes': 180 * _mo, 'files': 214},
          'videos': {'bytes': 150 * _mo, 'files': 12},
        },
      },
      'roots': [
        for (final (i, r) in ['photos', 'videos', 'audios', 'documents', 'albums', 'partager'].indexed) {'id': i + 1, 'root': r},
      ],
      'limits': const {},
      'egress': {
        'day': {'usedBytes': 0, 'limitBytes': 3072 * _mo, 'resetsAt': '2026-12-21T23:00:00Z'},
        'month': {'usedBytes': 2150 * _mo, 'limitBytes': 3072 * _mo, 'resetsAt': '2026-12-31T23:00:00Z'},
      },
      'pin': {'enabled': pin},
    };

final _usage = {
  'period': '2026-12',
  'current': true,
  'factor': 3,
  'limitBytes': 3072 * _mo,
  'usedBytes': 2150 * _mo,
  'resetsAt': '2026-12-31T23:00:00Z',
  'ownBytes': 1450 * _mo,
  'receivedBytes': 600 * _mo,
  'keptBytes': 100 * _mo,
  'uploadBytes': 900 * _mo,
  'readByOthersBytes': 3200 * _mo,
  'days': const [],
};

void main() {
  late Vault vault;
  late Directory tmp;
  final fr = lookupAppLocalizations(const Locale('fr'));

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('coffre_refonte');
    SharedPreferences.setMockInitialValues({'coffre_download_dir': tmp.path});
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> monter(WidgetTester tester, Widget ecran, {Size taille = const Size(1440, 1000), bool pin = false}) async {
    final api = DesktopApi(
      store: SessionStore(),
      client: MockClient((req) async {
        final chemin = req.url.path;
        if (chemin == '/api/safebox') return http.Response(jsonEncode(_vue(pin: pin)), 200);
        if (chemin == '/api/safebox/albums/recent') return http.Response(jsonEncode({'albums': []}), 200);
        if (chemin == '/api/safebox/usage') return http.Response(jsonEncode(_usage), 200);
        return http.Response(jsonEncode({'error': 'absent'}), 404);
      }),
    )..setTokens(access: 'a', refresh: 'r');
    vault = Vault(api, baseDir: () async => tmp, jobStore: _Envois());
    await vault.refresh();
    tester.view.physicalSize = taille;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
      session: Session(api: api, store: SessionStore()),
      locale: LocaleSetting(),
      vault: vault,
      child: MaterialApp(
        theme: buildTheme(),
        locale: const Locale('fr'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: ShellNav(openTransfers: () {}, openUsage: () {}, transfersCount: 0, child: ecran),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> demonter(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    vault.dispose();
  }

  Widget accueil() => HomeView(onOpenRoot: (_) {}, onOpenFolder: (_, _) {}, onFreeUp: () {}, onPcBackup: () {});

  for (final taille in const [Size(1440, 1000), Size(900, 800)]) {
    testWidgets('accueil (${taille.width.round()} px) : espace, compression, téléchargements, dossiers', (tester) async {
      await monter(tester, accueil(), taille: taille);
      expect(tester.takeException(), isNull);
      expect(find.text(fr.spaceTitle), findsOneWidget);
      expect(find.text(fr.compressionTimes(4)), findsOneWidget);
      expect(find.text(fr.downloadsMonthTitle), findsOneWidget);
      expect(find.text('70 %'), findsOneWidget);
      expect(find.text(fr.transfersTitle), findsOneWidget, reason: 'le bouton Transferts de l\'en-tête');
      await tester.tap(find.text(fr.compressionTimes(4)));
      await tester.pumpAndSettle();
      expect(find.text(fr.compressionTitle), findsOneWidget);
      expect(find.text(fr.compressionIfOriginal), findsOneWidget);
      expect(tester.takeException(), isNull);
      await demonter(tester);
    });
  }

  testWidgets('Ma consommation : les quatre blocs', (tester) async {
    await monter(tester, const UsageView());
    expect(tester.takeException(), isNull);
    expect(find.text(fr.usageThisMonth), findsOneWidget);
    expect(find.text(fr.usageNotCounted), findsOneWidget);
    expect(find.text(fr.usageHowTitle), findsOneWidget);
    expect(find.text(fr.usageRuleReset), findsOneWidget);
    await demonter(tester);
  });

  testWidgets('Réglages : profil, offre, code PIN, fichiers', (tester) async {
    await monter(tester, const SettingsView(), pin: true);
    expect(tester.takeException(), isNull);
    expect(find.text(fr.settingsMyPlan), findsOneWidget);
    expect(find.text(fr.settingsPinHint), findsOneWidget);
    expect(find.text(fr.settingsPinOn), findsOneWidget);
    expect(find.text(fr.settingsDownloadFolder), findsOneWidget);
    await demonter(tester);
  });

  testWidgets('Transferts : rien en cours', (tester) async {
    await monter(tester, const TransfersView());
    expect(tester.takeException(), isNull);
    expect(find.text(fr.transfersNoUploads), findsOneWidget);
    await tester.tap(find.textContaining(fr.transfersDownloads));
    await tester.pumpAndSettle();
    expect(find.text(fr.transfersNoDownloads), findsOneWidget);
    await demonter(tester);
  });

  testWidgets('coffre verrouillé : six points et le pavé de chiffres', (tester) async {
    await monter(tester, const LockGate(child: Text('contenu')), pin: true);
    expect(tester.takeException(), isNull);
    expect(find.text('contenu'), findsNothing);
    expect(find.text(fr.pinLockedTitle), findsOneWidget);
    for (final c in ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0']) {
      expect(find.text(c), findsOneWidget, reason: c);
    }
    await tester.tap(find.text('4'));
    await tester.pump();
    expect(find.bySemanticsLabel(fr.pinDigitsEntered(1)), findsOneWidget);
    await demonter(tester);
  });
}
