// Les écrans redessinés du coffre sur ordinateur (21/12/2026) : ils
// s'affichent sans erreur, en grande et en petite fenêtre, avec les textes
// de la maquette.

import 'dart:convert';
import 'dart:io';

import 'package:alanya_coffre/browse/home_view.dart';
import 'package:alanya_coffre/browse/music_bar.dart';
import 'package:alanya_coffre/browse/subscription_view.dart';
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

/// Un moteur audio sans son.
class _Muet implements SafeboxAudioBackend {
  @override
  Future<Duration?> open(String source) async => const Duration(minutes: 4);
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop() async {}
  @override
  Stream<Duration> get positions => const Stream.empty();
  @override
  Stream<Duration> get durations => const Stream.empty();
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Stream<void> get completed => const Stream.empty();
  @override
  Stream<bool> get playingChanges => const Stream.empty();
  @override
  Future<void> dispose() async {}
}

Map<String, dynamic> _vue({bool pin = false, bool lectureSeule = false}) => {
      'readOnly': lectureSeule,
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

/// « Mon abonnement » : [finDans] jours avant la fin d'un abonnement à Plus,
/// ou l'offre gratuite.
Map<String, dynamic> _offres({int? finDans}) => {
      'current': finDans == null
          ? {'plan': null, 'free': true, 'team': false, 'quotaBytes': 1024 * _mo, 'maxFileBytes': 300 * _mo,
              'monthlyBytes': 3072 * _mo, 'endsAt': null, 'autoRenew': false}
          : {'plan': 'plus', 'name': {'fr': 'Essentiel'}, 'free': false, 'team': false, 'quotaBytes': 51200 * _mo,
              'maxFileBytes': 2048 * _mo, 'monthlyBytes': 153600 * _mo,
              'endsAt': DateTime.now().add(Duration(days: finDans)).toUtc().toIso8601String(), 'autoRenew': false},
      'free': {'quotaBytes': 1024 * _mo, 'maxFileBytes': 300 * _mo},
      'plans': [
        for (final (code, nom, go, fichier, prix, reco) in [
          ('impulsion', 'Impulsion', 25, 1, 3800, false),
          ('plus', 'Essentiel', 50, 2, 6500, false),
          ('confort', 'Confort', 100, 4, 12000, true),
        ])
          {'code': code, 'name': {'fr': nom}, 'safeboxBytes': go * 1024 * _mo, 'maxFileBytes': fichier * 1024 * _mo,
            'price': prix, 'currency': 'XAF', 'durationMonths': 12, 'recommended': reco},
      ],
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

  Future<void> monter(WidgetTester tester, Widget ecran,
      {Size taille = const Size(1440, 1000), bool pin = false, Map<String, dynamic>? offres, bool Function()? lectureSeule}) async {
    final api = DesktopApi(
      store: SessionStore(),
      client: MockClient((req) async {
        final chemin = req.url.path;
        if (chemin == '/api/safebox') return http.Response(jsonEncode(_vue(pin: pin, lectureSeule: lectureSeule?.call() ?? false)), 200);
        if (chemin == '/api/safebox/albums/recent') return http.Response(jsonEncode({'albums': []}), 200);
        if (chemin == '/api/safebox/usage') return http.Response(jsonEncode(_usage), 200);
        if (chemin == '/api/safebox/plans') return http.Response(jsonEncode(offres ?? _offres()), 200);
        return http.Response(jsonEncode({'error': 'absent'}), 404);
      }),
    )..setTokens(access: 'a', refresh: 'r');
    vault = Vault(api, baseDir: () async => tmp, jobStore: _Envois(), audioBackend: _Muet.new);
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
          body: ShellNav(openTransfers: () {}, openUsage: () {}, openSubscription: () {}, transfersCount: 0, child: ecran),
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

  for (final taille in const [Size(1440, 1000), Size(900, 800)]) {
    testWidgets('lecture seule (${taille.width.round()} px) : le bandeau de l\'accueil, sans prix', (tester) async {
      await monter(tester, accueil(), taille: taille, lectureSeule: () => true);
      expect(tester.takeException(), isNull);
      expect(find.text(fr.readOnlyTitle), findsOneWidget);
      expect(find.textContaining('alanyabox.com'), findsOneWidget);
      expect(find.textContaining('FCFA'), findsNothing);
      await demonter(tester);
    });
  }

  testWidgets('lecture seule : ajouter explique pourquoi ; un abonnement pris entre-temps rouvre', (tester) async {
    var ferme = true;
    final reponses = <bool>[];
    await monter(
      tester,
      Builder(builder: (context) => TextButton(onPressed: () async => reponses.add(await canAddToVault(context)), child: const Text('essai'))),
      lectureSeule: () => ferme,
    );
    await tester.tap(find.text('essai'));
    await tester.pumpAndSettle();
    expect(find.text(fr.readOnlyTitle), findsOneWidget);
    await tester.tap(find.text(fr.close));
    await tester.pumpAndSettle();
    expect(reponses, [false]);
    ferme = false;
    await tester.tap(find.text('essai'));
    await tester.pumpAndSettle();
    expect(find.text(fr.readOnlyTitle), findsNothing);
    expect(reponses, [false, true]);
    await demonter(tester);
  });

  for (final taille in const [Size(1440, 1000), Size(900, 800)]) {
    testWidgets('Mon abonnement (${taille.width.round()} px) : offre gratuite et toutes les offres', (tester) async {
      await monter(tester, const SubscriptionView(), taille: taille);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(fr.subscriptionFreeName), findsNWidgets(2));
      for (final nom in ['Impulsion', 'Essentiel', 'Confort']) {
        expect(find.text(nom), findsOneWidget);
      }
      expect(find.text(fr.subscriptionRecommended), findsOneWidget);
      expect(find.textContaining(fr.subscriptionPayment), findsOneWidget);
      expect(find.text('200 Go'), findsOneWidget, reason: 'stockage C8x d\'Impulsion (25 Go)');
      expect(find.textContaining('FCFA'), findsNothing);
      await demonter(tester);
    });
  }

  testWidgets('Mon abonnement : rappel orange les 7 derniers jours, aussi sur l\'accueil', (tester) async {
    await monter(tester, accueil(), offres: _offres(finDans: 5));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byType(EndsSoonNotice), findsOneWidget);
    expect(find.textContaining('Se termine dans'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await demonter(tester);
  });

  testWidgets('Musique : la file d\'attente et « Arrêter la musique plus tard »', (tester) async {
    await monter(tester, const Column(children: [Expanded(child: SizedBox.shrink()), MusicBar()]));
    final morceaux = [
      for (var i = 1; i <= 4; i += 1)
        SafeboxFile.fromJson({
          'id': i, 'folderId': 5, 'name': 'm$i.mp3', 'ext': 'mp3', 'family': 'audios', 'plainBytes': 1000,
          'storedBytes': 1016, 'quality': 'original', 'cipherFormat': 'E2C1', 'alsoIn': [],
          'meta': {'title': 'Titre $i', 'artist': 'Chœur Elikia'},
        }),
    ];
    for (final f in morceaux) {
      File('${tmp.path}/files/${f.id}/${f.name}')
        ..createSync(recursive: true)
        ..writeAsBytesSync(Uint8List(1000));
    }
    await tester.runAsync(() => vault.music.playQueue(morceaux, title: 'Gospel'));
    await tester.pump();
    List<int> suite() => [for (final f in vault.music.upNext) f.id];
    await tester.tap(find.byTooltip(fr.queueTitle));
    await tester.pumpAndSettle();
    expect(find.text(fr.queueCount(3)), findsOneWidget);
    final g = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_handle_rounded).first));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 6; i += 1) {
      await g.moveBy(Offset(0, i == 0 ? 20 : 7));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(suite(), [3, 2, 4]);
    await tester.tap(find.byTooltip(fr.queueRemove).first);
    await tester.pumpAndSettle();
    expect(suite(), [2, 4]);
    await tester.tap(find.byTooltip(fr.close));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(fr.sleepTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.sleepMinutes(30)));
    await tester.pumpAndSettle();
    expect(vault.music.sleepAt, isNotNull);
    expect(find.byTooltip(fr.sleepTitle), findsNothing);
    tester.view.physicalSize = const Size(720, 700);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.runAsync(vault.music.stop);
    await demonter(tester);
  });

  testWidgets('Musique : celle d\'avant revient en pause, après le code PIN', (tester) async {
    final ecran = const Column(children: [Expanded(child: SizedBox.shrink()), MusicBar()]);
    Directory('${tmp.path}/music').createSync();
    File('${tmp.path}/music/queue.json').writeAsStringSync(jsonEncode({
      'version': 7, 'title': 'Gospel', 'shuffle': false, 'order': [0],
      'tracks': [{'id': 9, 'folderId': 5, 'name': 'Lumiere.mp3', 'ext': 'mp3', 'plainBytes': 1000}],
    }));
    File('${tmp.path}/music/position.json')
        .writeAsStringSync(jsonEncode({'version': 7, 'rank': 0, 'repeat': false, 'positionMs': 42000}));
    Future<void> attendre() async {
      // Chaque étape de lecture d'un fichier demande un tour.
      for (var i = 0; i < 30; i += 1) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump();
      }
    }

    safeboxUnlock.clear();
    await monter(tester, ecran, pin: true);
    await attendre();
    expect(vault.music.active, isFalse, reason: 'coffre verrouillé : aucun titre');
    await demonter(tester);
    await monter(tester, ecran);
    await attendre();
    expect(find.text('Lumiere'), findsOneWidget);
    expect((vault.music.playing, vault.music.position), (false, const Duration(seconds: 42)));
    expect(tester.takeException(), isNull);
    await demonter(tester);
    await attendre();
  });

  testWidgets('Musique : la barre de lecture en bas, avec ses commandes', (tester) async {
    await monter(tester, const Column(children: [Expanded(child: SizedBox.shrink()), MusicBar()]));
    expect(find.byType(Slider), findsNothing, reason: 'rien ne joue');
    final morceau = SafeboxFile.fromJson({
      'id': 9, 'folderId': 5, 'name': 'Lumiere.mp3', 'ext': 'mp3', 'family': 'audios', 'plainBytes': 1000,
      'storedBytes': 1016, 'quality': 'original', 'cipherFormat': 'E2C1', 'createdAt': '2026-12-22T10:00:00Z',
      'alsoIn': [], 'meta': {'title': 'Lumière du matin', 'artist': 'Chœur Elikia'},
    });
    // Sa copie est déjà sur l'ordinateur : rien à télécharger.
    File('${tmp.path}/files/9/Lumiere.mp3')
      ..createSync(recursive: true)
      ..writeAsBytesSync(Uint8List(1000));
    await tester.runAsync(() => vault.music.playQueue([morceau], title: 'Gospel'));
    expect(vault.music.error, isNull);
    await tester.pump();
    expect(find.text('Lumière du matin'), findsOneWidget);
    expect(find.byTooltip(fr.musicShuffle), findsOneWidget);
    expect(find.byTooltip(fr.musicRepeat), findsOneWidget);
    expect(find.byTooltip(fr.musicStop), findsOneWidget);
    // La barre d'espace : pause, puis lecture.
    expect(vault.music.playing, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(vault.music.playing, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(vault.music.playing, isTrue);
    // Couper le son, puis le remettre au même niveau.
    await tester.runAsync(() => vault.setMusicVolume(0.4));
    await tester.pump();
    await tester.tap(find.byTooltip(fr.musicMute));
    await tester.pump();
    expect(vault.music.volume, 0);
    await tester.tap(find.byTooltip(fr.musicUnmute));
    await tester.pump();
    expect(vault.music.volume, 0.4);
    // Petite fenêtre : la barre tient, sans le réglage du volume.
    expect(find.byType(Slider), findsNWidgets(2));
    tester.view.physicalSize = const Size(720, 700);
    await tester.pump();
    expect(find.byType(Slider), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip(fr.musicStop));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.text('Lumière du matin'), findsNothing);
    await demonter(tester);
  });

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
    expect(find.text(fr.subscriptionTitle), findsOneWidget);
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
