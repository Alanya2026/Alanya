import 'dart:async';
import 'dart:math';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:talky_flutter/core/services/safebox/safebox_controller.dart';
import 'package:talky_flutter/core/services/safebox/safebox_music_notification.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_music_widgets.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// Un moteur audio sans son : il note ce qu'on lui demande.
class _Moteur implements SafeboxAudioBackend {
  final ouverts = <String>[];
  final illisibles = <String>{};
  double volume = 1;
  bool joue = false;
  Duration pos = Duration.zero;
  final _positions = StreamController<Duration>.broadcast();
  final _fins = StreamController<void>.broadcast();

  void finir() => _fins.add(null);

  @override
  Future<Duration?> open(String path) async {
    ouverts.add(path);
    if (illisibles.contains(path)) throw const FormatException('format inconnu');
    return const Duration(minutes: 4);
  }

  @override
  Future<void> play() async => joue = true;
  @override
  Future<void> pause() async => joue = false;
  @override
  Future<void> seek(Duration position) async => pos = position;
  @override
  Future<void> stop() async => joue = false;
  @override
  Stream<Duration> get positions => _positions.stream;
  final durees = StreamController<Duration>.broadcast();
  @override
  Stream<Duration> get durations => durees.stream;
  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Stream<void> get completed => _fins.stream;
  final lectures = StreamController<bool>.broadcast();
  @override
  Stream<bool> get playingChanges => lectures.stream;
  @override
  Future<void> dispose() async {}
}

SafeboxFile _morceau(int id, String nom, {String family = 'audios', String? titre, String? artiste}) => SafeboxFile.fromJson({
      'id': id, 'folderId': 5, 'name': nom, 'ext': nom.split('.').last, 'family': family,
      'plainBytes': 1000, 'storedBytes': 1016, 'quality': 'original', 'cipherFormat': 'E2C1',
      'createdAt': '2026-12-22T10:00:00Z', 'alsoIn': [],
      if (titre != null || artiste != null) 'meta': {'title': ?titre, 'artist': ?artiste},
    });


void main() {
  setUpAll(LocaleController.new);
  final fr = lookupAppLocalizations(const Locale('fr'));

  late _Moteur moteur;
  late List<int> telecharges;
  SafeboxMusicPlayer lecteur({int graine = 1}) {
    moteur = _Moteur();
    telecharges = [];
    return SafeboxMusicPlayer(
      source: (f) async {
        telecharges.add(f.id);
        return '/coffre/${f.id}';
      },
      backend: () => moteur,
      random: Random(graine),
    );
  }

  final album = [
    _morceau(1, 'Lumiere.mp3', titre: 'Lumière du matin', artiste: 'Chœur Elikia'),
    _morceau(2, 'Mon pays.m4a'),
    _morceau(3, 'photo.jpg', family: 'photos'),
    _morceau(4, 'Kribi.mp3'),
  ];

  test('titre et artiste : les détails, sinon le nom sans extension', () {
    expect(safeboxTrackTitle(album[0]), 'Lumière du matin');
    expect(safeboxTrackArtist(album[0]), 'Chœur Elikia');
    expect(safeboxTrackTitle(album[1]), 'Mon pays');
    expect(safeboxTrackArtist(album[1]), isNull);
  });

  test('la file : les audios seulement, à partir du morceau touché ; le suivant se prépare', () async {
    final p = lecteur();
    await p.playQueue(album, start: album[1], title: 'Gospel');
    expect(p.current!.id, 2);
    expect(p.playing, isTrue);
    expect(p.queueTitle, 'Gospel');
    expect(moteur.ouverts, ['/coffre/2']);
    expect(p.upNext.map((f) => f.id), [4], reason: 'la photo est écartée, la lecture part du morceau touché');
    await Future<void>.delayed(Duration.zero);
    expect(telecharges, [2, 4], reason: 'le suivant est mis en clair à l\'avance');
  });

  test('fin d\'un morceau : le suivant ; fin de la liste : arrêt, sauf « Répéter »', () async {
    final p = lecteur();
    await p.playQueue(album);
    expect(p.current!.id, 1);
    moteur.finir();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(p.current!.id, 2);
    await p.next();
    expect(p.current!.id, 4);
    await p.next();
    expect(p.current!.id, 4, reason: 'on reste sur le dernier');
    expect(p.playing, isFalse);
    p.toggleRepeat();
    await p.next();
    expect(p.current!.id, 1, reason: 'Répéter : la liste recommence');
  });

  test('toucher un morceau puis « Précédent » : celui d\'avant dans le dossier', () async {
    final p = lecteur();
    await p.playQueue(album, start: album[3]);
    expect(p.current!.id, 4);
    await p.previous();
    expect(p.current!.id, 2, reason: 'la photo est écartée, le morceau d\'avant reste dans la file');
    // Aléatoire puis retour à l'ordre : la place du morceau en cours est gardée.
    p.toggleShuffle();
    p.toggleShuffle();
    expect(p.current!.id, 2);
    expect(p.upNext.map((f) => f.id), [4]);
  });

  test('précédent : au début du morceau après 3 secondes, sinon le morceau d\'avant', () async {
    final p = lecteur();
    await p.playQueue(album);
    await p.next();
    expect(p.current!.id, 2);
    await p.seek(const Duration(seconds: 10));
    await p.previous();
    expect(p.current!.id, 2);
    expect(moteur.pos, Duration.zero);
    await p.previous();
    expect(p.current!.id, 1);
  });

  test('aléatoire : tous les morceaux une fois, celui en cours d\'abord', () async {
    final p = lecteur(graine: 7);
    await p.playQueue(album, shuffle: true);
    final ordre = [p.current!.id, ...p.upNext.map((f) => f.id)];
    expect(ordre.toSet(), {1, 2, 4});
    expect(ordre.length, 3);
    final actuel = p.current!.id;
    p.toggleShuffle();
    expect(p.shuffle, isFalse);
    expect(p.current!.id, actuel, reason: 'le morceau en cours ne change pas');
  });

  test('un morceau illisible est passé, et dit ; tout illisible : un seul tour', () async {
    final p = lecteur();
    moteur.illisibles.add('/coffre/1');
    await p.playQueue(album);
    expect(p.current!.id, 2);
    expect(p.playing, isTrue);
    expect(p.error, isNull);
    expect(p.skipped!.id, 1);
    moteur._positions.add(const Duration(seconds: 7));
    await Future<void>.delayed(Duration.zero);
    expect(p.skipped, isNull, reason: 'dit pendant les premières secondes seulement');

    moteur.illisibles.addAll(['/coffre/2', '/coffre/4']);
    moteur.ouverts.clear();
    p.toggleRepeat();
    await p.playQueue(album);
    expect(moteur.ouverts.length, 3);
    expect(p.playing, isFalse);
    expect(p.failure, SafeboxPlayFailure.track);
  });

  test('sans réseau ou à la limite : la liste ne défile pas, « Lecture » réessaie', () async {
    Object? panne = SafeboxHttpException('coupure', 0);
    final m = _Moteur();
    final p = SafeboxMusicPlayer(
      source: (f) async => panne != null ? throw panne : '/coffre/${f.id}',
      backend: () => m,
    );
    await p.playQueue(album);
    expect(p.current!.id, 1);
    expect(p.playing, isFalse);
    expect(p.failure, SafeboxPlayFailure.network);
    panne = SafeboxHttpException('limite', 429, code: 'SAFEBOX_PERSONAL_EGRESS_LIMIT');
    await p.togglePlay();
    expect(p.failure, SafeboxPlayFailure.limit);
    panne = null;
    await p.togglePlay();
    expect(p.playing, isTrue);
    expect(p.error, isNull);
    expect(p.current!.id, 1);
  });

  test('pendant la préparation : l\'ancien se tait, une pause est retenue ; durée tardive', () async {
    final m = _Moteur();
    final attente = Completer<String>();
    final p = SafeboxMusicPlayer(
      source: (f) => f.id == 2 ? attente.future : Future.value('/coffre/${f.id}'),
      prepare: (_) async {},
      backend: () => m,
    );
    await p.playQueue(album);
    m.durees.add(const Duration(minutes: 5));
    await Future<void>.delayed(Duration.zero);
    expect(p.duration, const Duration(minutes: 5));
    final suite = p.next();
    await Future<void>.delayed(Duration.zero);
    expect(m.joue, isFalse);
    expect(p.loading, isTrue);
    m.finir(); // une fin tardive de l'ancien ne saute pas le nouveau
    await Future<void>.delayed(Duration.zero);
    expect(p.current!.id, 2);
    await p.pause();
    attente.complete('/coffre/2');
    await suite;
    expect(p.loading, isFalse);
    expect(p.playing, isFalse);
    expect(m.joue, isFalse);
    await p.resume();
    expect(p.playing, isTrue);
  });

  test('arrêter vide la file', () async {
    final p = lecteur();
    await p.playQueue(album);
    await p.stop();
    expect(p.active, isFalse);
    expect(p.current, isNull);
    await p.playQueue([album[2]]);
    expect(p.active, isFalse, reason: 'sans audio, rien ne joue');
  });

  test('écran éteint : la notification suit le morceau, ses boutons pilotent le lecteur', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const canal = MethodChannel('test/safebox_music');
    final appels = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(canal, (c) async {
      appels.add(c);
      return true;
    });
    final p = lecteur();
    final n = SafeboxMusicNotification(
      player: p,
      texts: () => (channel: 'Musique', labels: ['Précédent', 'Pause', 'Lecture', 'Suivant']),
      channel: canal,
      android: true,
    );
    addTearDown(n.dispose);
    await p.playQueue(album, title: 'Gospel');
    final maj = appels.where((c) => c.method == 'update').last.arguments as Map;
    expect(maj['title'], 'Lumière du matin');
    expect(maj['artist'], 'Chœur Elikia');
    expect(maj['playing'], isTrue);
    expect(maj['labels'], ['Précédent', 'Pause', 'Lecture', 'Suivant']);
    final nombre = appels.length;
    p.notifyListeners(); // une seconde de position de plus : rien à redire
    expect(appels.length, nombre);

    // Un bouton de la notification : le message arrive d'Android.
    Future<void> bouton(String commande) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(canal.name, canal.codec.encodeMethodCall(MethodCall('command', commande)), (_) {});
    await bouton('pause');
    expect(p.playing, isFalse);
    expect((appels.last.arguments as Map)['playing'], isFalse);
    await bouton('play');
    expect(p.playing, isTrue);
    await bouton('next');
    expect(p.current!.id, 2);
    await bouton('stop');
    expect(p.active, isFalse);
    expect(appels.last.method, 'stop');
  });

  test('la musique d\'avant revient en pause : pas de notification avant « Lecture »', () async {
    const canal = MethodChannel('test/musique_reprise');
    final appels = <MethodCall>[];
    TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger
        .setMockMethodCallHandler(canal, (c) async {
      appels.add(c);
      return true;
    });
    final p = lecteur();
    final n = SafeboxMusicNotification(
      player: p,
      texts: () => (channel: 'Musique', labels: const ['a', 'b', 'c', 'd']),
      channel: canal,
      android: true,
    );
    addTearDown(n.dispose);
    p.restore(tracks: [album[0], album[1]], order: [0, 1], rank: 1, position: const Duration(seconds: 42));
    await Future<void>.delayed(Duration.zero);
    expect(p.current!.id, 2);
    expect(appels.where((c) => c.method == 'update'), isEmpty);
    await p.resume();
    expect(appels.where((c) => c.method == 'update'), isNotEmpty);
  });

  test('ailleurs qu\'Android : rien n\'est envoyé', () async {
    final p = lecteur();
    final n = SafeboxMusicNotification(
      player: p,
      texts: () => (channel: 'x', labels: const ['a', 'b', 'c', 'd']),
      channel: const MethodChannel('test/aucun'),
      android: false,
    );
    await p.playQueue(album);
    n.dispose();
  });

  testWidgets('mini-lecteur et lecteur plein écran', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final c = SafeboxController(api: TalkyApiClient(), musicPlayer: (_) => lecteur());
    addTearDown(c.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const Scaffold(body: SizedBox.shrink(), bottomNavigationBar: SafeboxBottomBar()),
      ),
    ));
    expect(find.byType(SafeboxMiniPlayer), findsNothing, reason: 'rien ne joue');
    await tester.runAsync(() => c.music.playQueue(album, start: album[0], title: 'Gospel'));
    await tester.pump();
    expect(find.byType(SafeboxMiniPlayer), findsOneWidget);
    expect(find.text('Lumière du matin'), findsOneWidget);
    await tester.tap(find.text('Lumière du matin'));
    await tester.pumpAndSettle();
    expect(find.byType(SafeboxMusicPlayerScreen), findsOneWidget);
    expect(find.text('Gospel'), findsOneWidget);
    expect(find.text('${fr.safeboxMusicUpNext} · ${fr.safeboxSongsCount(2)}'), findsOneWidget);
    expect(find.byTooltip(fr.safeboxMusicShuffle), findsOneWidget);
    expect(find.byTooltip(fr.safeboxMusicRepeat), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => c.music.stop());
  });

  testWidgets('le lecteur : « À suivre » se range, la musique s\'arrête plus tard', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final c = SafeboxController(api: TalkyApiClient(), musicPlayer: (_) => lecteur());
    addTearDown(c.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const Scaffold(body: SizedBox.shrink(), bottomNavigationBar: SafeboxBottomBar()),
      ),
    ));
    await tester.runAsync(() => c.music.playQueue([
          for (var i = 1; i <= 7; i += 1) _morceau(i, 'Titre $i.mp3', artiste: 'Chœur Elikia'),
        ], title: 'Gospel'));
    await tester.pump();
    await tester.tap(find.byType(SafeboxMiniPlayer));
    await tester.pumpAndSettle();
    List<int> suite() => [for (final f in c.music.upNext) f.id];

    // Plus que les cinq premiers : toute la file se fait défiler.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Titre 7'), findsOneWidget);
    final poignee = find.descendant(
        of: find.ancestor(of: find.text('Titre 4'), matching: find.byType(ListTile)),
        matching: find.byIcon(Icons.drag_handle_rounded));
    final g = await tester.startGesture(tester.getCenter(poignee));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 8; i += 1) {
      await g.moveBy(Offset(0, i == 0 ? 20 : 8));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(suite(), [2, 3, 5, 4, 6, 7]);
    await tester.tap(find.descendant(
        of: find.ancestor(of: find.text('Titre 5'), matching: find.byType(ListTile)),
        matching: find.byTooltip(fr.safeboxQueueRemove)));
    await tester.pumpAndSettle();
    expect(suite(), [2, 3, 4, 6, 7]);
    await tester.runAsync(() async => tester.tap(find.text('Titre 4')));
    await tester.pumpAndSettle();
    expect(c.music.current!.id, 4);

    await tester.tap(find.byTooltip(fr.safeboxMusicMore));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxMusicKeepTrack), findsNothing, reason: 'déjà dans mon coffre');
    await tester.tap(find.text(fr.safeboxSleepMinutes(30)));
    await tester.pumpAndSettle();
    expect(c.music.sleepAt, isNotNull);
    await tester.tapAt(const Offset(20, 60));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
    await tester.pumpAndSettle();
    expect(find.textContaining('La musique s\'arrêtera à'), findsOneWidget);
    await tester.tap(find.byTooltip(fr.safeboxMusicMore));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxSleepOff));
    await tester.pumpAndSettle();
    expect(c.music.sleepAt, isNull);
    await tester.tap(find.text(fr.safeboxMusicStop));
    await tester.pumpAndSettle();
    expect(c.music.active, isFalse);
    expect(find.byType(SafeboxMusicPlayerScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
