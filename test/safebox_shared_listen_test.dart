import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/db/app_database.dart';
import 'package:talky_flutter/core/db/chat_dao.dart';
import 'package:talky_flutter/core/services/safebox/safebox_controller.dart';
import 'package:talky_flutter/core/services/safebox/safebox_offline_shares.dart';
import 'package:talky_flutter/core/services/safebox/safebox_received_files.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';
import 'package:talky_flutter/core/utils/byte_format.dart';
import 'package:talky_flutter/core/utils/safebox_share_payload.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_grid.dart';
import 'package:talky_flutter/screens/safebox/safebox_music_widgets.dart';
import 'package:talky_flutter/screens/safebox/safebox_share_card.dart';
import 'package:talky_flutter/screens/safebox/safebox_shared_listen.dart';
import 'package:talky_flutter/screens/safebox/safebox_shared_screens.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// Lot 2 (28/12/2026) : écouter un envoi reçu comme une liste de lecture, le
/// copier pour l'écouter sans connexion, et revenir au message.

class _Moteur implements SafeboxAudioBackend {
  final ouverts = <String>[];

  @override
  Future<Duration?> open(String path) async {
    ouverts.add(path);
    return const Duration(minutes: 4);
  }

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
  Future<void> setVolume(double v) async {}
  @override
  Stream<void> get completed => const Stream.empty();
  @override
  Stream<bool> get playingChanges => const Stream.empty();
  @override
  Future<void> dispose() async {}
}

Map<String, dynamic> _element(int id, String name, String family, {bool available = true}) => {
      'id': id, 'position': id - 91, 'name': name, 'ext': name.split('.').last, 'family': family,
      'plainBytes': 1000, 'storedBytes': 1016, 'available': available, 'quality': 'original',
      if (family == 'audios') 'meta': {'title': 'Titre $id', 'artist': 'Elikia', 'durationMs': 98000},
    };

Map<String, dynamic> _envoi({bool noSave = false, bool available = true}) => {
      'id': 9, 'conversationId': 50, 'senderId': 3, 'kind': 'batch', 'name': 'Ma musique', 'family': 'audios',
      'plainBytes': 4000, 'count': 4, 'families': {'photos': 1, 'audios': 3},
      'available': available, 'isSender': false, 'availableCount': 4, 'savedCount': 0, 'noSave': noSave,
      'sender': {'id': 3, 'name': 'Paul'}, 'createdAt': '2026-12-28T13:20:00Z', 'cover': [],
    };

List<Map<String, dynamic>> _liste() => [
      _element(91, 'a.mp3', 'audios'),
      _element(92, 'b.mp3', 'audios'),
      _element(93, 'Pochette.jpg', 'photos'),
      _element(94, 'c.mp3', 'audios'),
    ];

void main() {
  setUpAll(LocaleController.new);
  final fr = lookupAppLocalizations(const Locale('fr'));
  int local(int id) => safeboxSharedLocalId(9, id);

  group('la copie pour écouter sans connexion', () {
    late Directory dossier;
    late Set<int> surPlace;
    late List<int> demandes;
    late Map<int, Object> echecs;
    Completer<void>? attente;
    late SafeboxOfflineShares copies;
    final info = SafeboxShareInfo.fromJson(_envoi(noSave: true));
    final audios = [
      for (final e in _liste())
        if (e['family'] == 'audios') SafeboxShareItem.fromJson(9, e),
    ];

    setUp(() async {
      dossier = await Directory.systemTemp.createTemp('coffre_copies');
      surPlace = {};
      demandes = [];
      echecs = {};
      attente = null;
      copies = SafeboxOfflineShares(
        present: (m) async => surPlace.contains(m.localId),
        fetch: (m) async {
          demandes.add(m.id);
          await attente?.future;
          final e = echecs[m.id];
          if (e != null) throw e;
          surPlace.add(m.localId);
        },
        evict: (id) async => surPlace.remove(id),
        baseDir: () async => dossier,
      );
    });
    tearDown(() => dossier.delete(recursive: true));

    test('rien d\'activé : ce qui manque est compté, rien ne se télécharge', () async {
      surPlace.add(local(91));
      expect(copies.stateOf(9), isNull);
      await copies.scan(info, audios);
      final e = copies.stateOf(9)!;
      expect((e.on, e.done, e.total, e.missingBytes), (false, 1, 3, 2000));
      expect(demandes, isEmpty);
      expect(await copies.read(9), isNull);
    });

    test('activé, même pour un envoi sans enregistrement : copié, puis relu sans réseau après un redémarrage', () async {
      await copies.keep(info, audios);
      expect(copies.stateOf(9)!.complete, isTrue);
      final autre = SafeboxOfflineShares(
        present: copies.present, fetch: copies.fetch, evict: copies.evict, baseDir: () async => dossier);
      final relu = (await autre.read(9))!;
      expect(relu.info.name, 'Ma musique');
      expect(relu.info.savingBlocked, isTrue);
      expect(relu.info.sender!.name, 'Paul');
      expect(relu.items.map((m) => m.localId), audios.map((m) => m.localId));
      expect(safeboxTrackTitle(relu.items.first.asFile()), 'Titre 91');
      await autre.scan(info, audios);
      expect(autre.stateOf(9)!.on, isTrue);
    });

    test('limite atteinte : la copie s\'arrête en le disant, puis reprend où elle en était', () async {
      echecs[92] = SafeboxHttpException('limite', 429);
      await copies.keep(info, audios);
      var e = copies.stateOf(9)!;
      expect((e.on, e.running, e.done, e.failure), (true, false, 1, SafeboxPlayFailure.limit));
      expect(demandes, [91, 92], reason: 'inutile d\'insister sur le suivant');
      echecs.clear();
      await copies.keep(info, audios);
      e = copies.stateOf(9)!;
      expect(e.complete, isTrue);
      expect(e.failure, isNull);
      expect(demandes, [91, 92, 92, 94]);
    });

    test('un seul morceau retiré n\'empêche pas les autres', () async {
      echecs[92] = SafeboxHttpException('retiré', 410);
      await copies.keep(info, audios);
      expect(copies.stateOf(9)!.done, 2);
    });

    test('désactivé en pleine copie : tout s\'efface, le morceau en route aussi', () async {
      surPlace.add(local(91));
      attente = Completer<void>();
      final copie = copies.keep(info, audios);
      while (demandes.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await copies.drop(9);
      expect(copies.stateOf(9)!.on, isFalse);
      attente!.complete();
      await copie;
      expect(surPlace, isEmpty);
      expect(demandes, [92]);
      expect(await copies.read(9), isNull);
    });

    test('déconnexion : toutes les copies d\'envois reçus s\'effacent, pas le reste', () async {
      await copies.keep(info, audios);
      final recu = File('${dossier.path}/shares/12/a.mp3')..createSync(recursive: true);
      final aMoi = File('${dossier.path}/files/5/b.mp3')..createSync(recursive: true);
      await copies.forget();
      expect(recu.existsSync(), isFalse);
      expect(aMoi.existsSync(), isTrue);
      expect(await copies.read(9), isNull);
      expect(copies.stateOf(9), isNull);
    });

    test('déconnexion en pleine copie : le morceau en route s\'efface en arrivant', () async {
      attente = Completer<void>();
      final copie = copies.keep(info, audios);
      while (demandes.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await copies.forget();
      attente!.complete();
      await copie;
      expect(surPlace, isEmpty);
      expect(demandes, [91]);
    });

    test('le même compte retrouve ses copies ; un autre les efface', () async {
      await copies.claim(1);
      await copies.keep(info, audios);
      await copies.claim(1);
      expect(await copies.read(9), isNotNull);
      await copies.claim(2);
      expect(await copies.read(9), isNull);
    });

    test('le morceau en cours de lecture s\'efface après son tour', () async {
      await copies.keep(info, audios);
      copies.nowPlaying(local(92));
      await copies.drop(9);
      expect(surPlace, {local(92)});
      copies.nowPlaying(null);
      await Future<void>.delayed(Duration.zero);
      expect(surPlace, isEmpty);
    });

    test('un morceau supprimé par l\'expéditeur s\'efface d\'ici aussi', () async {
      await copies.keep(info, audios);
      await copies.scan(info, audios.take(2).toList());
      expect(surPlace, {local(91), local(92)});
      expect((await copies.read(9))!.items.length, 2);
      await copies.scan(info, const []);
      expect(surPlace, isEmpty);
      expect(await copies.read(9), isNull);
    });
  });

  test('en quittant la visionneuse, les morceaux en lecture ne s\'effacent pas', () async {
    final dossier = await Directory.systemTemp.createTemp('coffre_recus');
    addTearDown(() => dossier.delete(recursive: true));
    for (final n in ['11', '12']) {
      await File('${dossier.path}/$n/x.mp3').create(recursive: true);
    }
    final recus = SafeboxReceivedFiles(cacheDir: () async => dossier);
    await recus.releaseReadableCopies(except: {12});
    expect(await Directory('${dossier.path}/11').exists(), isFalse);
    expect(await File('${dossier.path}/12/x.mp3').exists(), isTrue);
    await recus.releaseReadableCopies();
    expect(await dossier.exists(), isFalse);
    await dossier.create();
  });

  test('le message d\'un envoi : le bon numéro, pas supprimé', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    Future<void> message(int id, int share, {bool supprime = false, int conv = 50}) =>
        db.into(db.localMessages).insert(LocalMessagesCompanion.insert(
              clientId: 'c$id', conversationID: conv, senderID: 3, sendAt: DateTime(2026, 12, 28),
              msgID: Value(id), type: const Value(kSafeboxShareMessageType), isDeleted: Value(supprime),
              content: Value(jsonEncode({'v': 1, 'share': share, 'name': 'Ma musique', 'size': 4000}))));
    await message(1, 91);
    await message(2, 9);
    await message(3, 8, supprime: true);
    await message(4, 7, conv: 51);
    final dao = ChatDao(db);
    expect((await dao.safeboxShareMessage(50, 9))?.msgID, 2, reason: '91 commence aussi par 9');
    expect(await dao.safeboxShareMessage(50, 8), isNull);
    expect(await dao.safeboxShareMessage(50, 7), isNull);
  });

  group('à l\'écran', () {
    late Directory dossier;
    late _Moteur moteur;
    late bool enLigne;
    late Map<String, dynamic> envoi;

    http.Client serveur() => MockClient((req) async {
          if (!enLigne) throw const SocketException('pas de réseau');
          final chemin = req.url.path;
          final Object? corps = chemin.endsWith('/shares/9')
              ? envoi
              : chemin.endsWith('/shares/9/items')
                  ? {'items': _liste(), 'nextCursor': null}
                  : null;
          if (corps == null) return http.Response('{"error":"absent","code":"NOT_FOUND"}', 404);
          return http.Response(jsonEncode(corps), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        });

    Future<void> laisserFaire(WidgetTester tester) async {
      for (var i = 0; i < 12; i += 1) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// Les copies passent par le disque : attendre le résultat, 5 s au plus.
    Future<void> attendre(WidgetTester tester, bool Function() pret) async {
      for (var i = 0; i < 40 && !pret(); i += 1) {
        await laisserFaire(tester);
      }
      expect(pret(), isTrue);
    }

    Future<SafeboxController> monter(WidgetTester tester, Widget ecran) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      dossier = (await tester.runAsync(() => Directory.systemTemp.createTemp('coffre_ecoute')))!;
      addTearDown(() => dossier.deleteSync(recursive: true));
      const chemins = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(chemins, (_) async => dossier.path);
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(chemins, null));
      // Les morceaux sont déjà arrivés sur le téléphone.
      await tester.runAsync(() async {
        for (final e in _liste()) {
          final f = File('${dossier.path}/safebox/shares/${-local(e['id'] as int)}/${e['name']}');
          await f.create(recursive: true);
          await f.writeAsBytes(Uint8List(1000));
        }
      });
      moteur = _Moteur();
      final c = SafeboxController(
        api: TalkyApiClient(client: serveur()),
        musicPlayer: (source) => SafeboxMusicPlayer(source: source, backend: () => moteur),
      );
      await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
        value: c,
        child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('fr'),
          home: ecran,
        ),
      ));
      await laisserFaire(tester);
      return c;
    }

    setUp(() {
      enLigne = true;
      envoi = _envoi();
    });

    const lot = SafeboxSharedAlbumScreen(shareId: 9, title: 'Ma musique');
    String fichier(int id, String nom) => '${dossier.path}/safebox/shares/${-local(id)}/$nom';

    testWidgets('un envoi avec de la musique s\'écoute comme une liste', (tester) async {
      final c = await monter(tester, lot);
      expect(find.byType(SafeboxSharedTrackTile), findsNWidgets(3));
      expect(find.byType(SafeboxGridTile), findsOneWidget, reason: 'la photo reste dans la grille');
      expect(find.text('Titre 91'), findsOneWidget);
      expect(find.text('Elikia · 1:38'), findsNWidgets(3));
      expect(find.text(fr.safeboxShareSave), findsOneWidget);
      await tester.tap(find.text('Titre 92'));
      await laisserFaire(tester);
      expect(moteur.ouverts, [fichier(92, 'b.mp3')], reason: 'l\'élément reçu, pas un fichier de mon coffre');
      expect(c.music.upNext.map((f) => f.id), [local(94)], reason: 'le suivant s\'enchaîne, sans la photo');
      expect(c.music.queueTitle, 'Ma musique');
      expect(find.byType(SafeboxMiniPlayer), findsOneWidget);
      expect(find.text(fr.safeboxShareSave), findsOneWidget, reason: 'les boutons restent sous le mini-lecteur');
      await tester.tap(find.text(fr.safeboxMusicPlayAll));
      await laisserFaire(tester);
      expect(c.music.current!.id, local(91));
      expect(tester.takeException(), isNull);
    });

    testWidgets('sans enregistrement : on écoute et on copie, sans « Garder »', (tester) async {
      envoi = _envoi(noSave: true);
      final c = await monter(tester, lot);
      expect(find.text(fr.safeboxShareSave), findsNothing);
      expect(find.text(fr.safeboxMusicPlayAll), findsOneWidget);
      expect(find.text(fr.safeboxOfflineNothing), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await laisserFaire(tester);
      expect(c.offline.stateOf(9)!.on, isTrue);
      await attendre(tester, () => !c.offline.stateOf(9)!.running);
      expect(find.text(fr.safeboxOfflineDone(formatBytes(3000, fr))), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await attendre(tester, () => find.text(fr.safeboxOfflineErased).evaluate().isNotEmpty);
      expect(File(fichier(91, 'a.mp3')).existsSync(), isFalse);
      expect(find.text(fr.safeboxOfflineErased), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('⋮ d\'un morceau : « Lire ensuite » et « Ajouter à la file »', (tester) async {
      final c = await monter(tester, lot);
      await tester.tap(find.text('Titre 91'));
      await laisserFaire(tester);
      Future<void> menu(int id, String action) async {
        await tester.tap(find.descendant(
            of: find.ancestor(of: find.text('Titre $id'), matching: find.byType(SafeboxSharedTrackTile)),
            matching: find.byTooltip(fr.safeboxMusicMore)));
        await laisserFaire(tester);
        expect(find.text(fr.safeboxTrackDetails), findsOneWidget);
        await tester.tap(find.text(action));
        await laisserFaire(tester);
      }

      await menu(94, fr.safeboxQueueNext);
      expect(c.music.upNext.map((f) => f.id), [local(94), local(92)]);
      expect(find.text(fr.safeboxQueueNextDone(1)), findsOneWidget);
      await menu(94, fr.safeboxQueueAdd);
      expect(c.music.upNext.map((f) => f.id), [local(94), local(92), local(94)]);
      expect(tester.takeException(), isNull);
    });

    for (final protege in [false, true]) {
      testWidgets('le lecteur : « Garder ce morceau »${protege ? ' absent si l\'expéditeur l\'empêche' : ''}', (tester) async {
        envoi = _envoi(noSave: protege);
        await monter(tester, lot);
        await tester.tap(find.text('Titre 91'));
        await laisserFaire(tester);
        await tester.tap(find.byType(SafeboxMiniPlayer));
        await laisserFaire(tester);
        await tester.tap(find.byTooltip(fr.safeboxMusicMore).last);
        await laisserFaire(tester);
        expect(find.text(fr.safeboxSleepTitle), findsOneWidget);
        expect(find.text(fr.safeboxMusicKeepTrack), protege ? findsNothing : findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('sans réseau : les morceaux copiés s\'écoutent ; sans copie, « Réessayer »', (tester) async {
      enLigne = false;
      final c = await monter(tester, lot);
      expect(find.byType(SafeboxSharedTrackTile), findsNothing);
      expect(find.text(fr.safeboxRetry), findsOneWidget);
      await tester.runAsync(() => c.offline.keep(
            SafeboxShareInfo.fromJson(envoi),
            [for (final e in _liste()) if (e['family'] == 'audios') SafeboxShareItem.fromJson(9, e)],
          ));
      await tester.tap(find.text(fr.safeboxRetry));
      await laisserFaire(tester);
      expect(find.text(fr.safeboxOfflineMode), findsOneWidget);
      expect(find.text(fr.safeboxShareSave), findsNothing);
      await tester.tap(find.text('Titre 94'));
      await laisserFaire(tester);
      expect(moteur.ouverts, [fichier(94, 'c.mp3')]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('envoi retiré par l\'expéditeur : les copies s\'effacent', (tester) async {
      final c = await monter(tester, lot);
      await tester.tap(find.byType(Switch));
      await laisserFaire(tester);
      await attendre(tester, () => !c.offline.stateOf(9)!.running);
      envoi = _envoi(available: false);
      await tester.runAsync(() => c.shareInfo(9, refresh: true));
      await attendre(tester, () => !File(fichier(94, 'c.mp3')).existsSync());
      expect(File(fichier(91, 'a.mp3')).existsSync(), isFalse);
    });

    testWidgets('la carte : « Écouter » lance la lecture, « Voir dans la discussion » y revient', (tester) async {
      await monter(
        tester,
        const Scaffold(
          body: Center(
            child: SafeboxShareCard(
              payload: SafeboxSharePayload(
                share: 9, name: 'Ma musique', size: 4000, family: SafeboxFamily.audios,
                kind: SafeboxShareKind.batch, count: 4, families: {SafeboxFamily.photos: 1, SafeboxFamily.audios: 3},
              ),
              isMe: false,
              textColor: Colors.black,
              mutedColor: Colors.grey,
            ),
          ),
        ),
      );
      expect(find.text(fr.safeboxShareSeeAlbum), findsOneWidget);
      await tester.tap(find.text(fr.safeboxShareListen));
      await laisserFaire(tester);
      expect(moteur.ouverts, [fichier(91, 'a.mp3')]);
      await tester.tap(find.text(fr.safeboxSeeInChat));
      await laisserFaire(tester);
      expect(find.byType(SafeboxSharedAlbumScreen), findsNothing);
      expect(find.byType(SafeboxShareCard), findsOneWidget);
      expect(moteur.ouverts.length, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ouvert depuis « Reçus » sans le message sur le téléphone : pas de lien mort', (tester) async {
      await monter(tester, lot);
      expect(find.text(fr.safeboxSeeInChat), findsNothing);
    });
  });
}
