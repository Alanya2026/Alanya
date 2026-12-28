// Les touches multimédias (28/12/2026) : MPRIS sur un vrai bus de session
// (dbus-run-session), et le canal de Windows.

import 'dart:async';
import 'dart:io';

import 'package:alanya_coffre/core/media_controls.dart';
import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Moteur implements SafeboxAudioBackend {
  @override
  Future<Duration?> open(String source) async => const Duration(minutes: 3);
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

/// Aucun système : les touches du clavier prennent le relais.
class _Refus implements SystemMedia {
  @override
  Future<bool> start(SafeboxMusicPlayer player, void Function(String button) onButton) async => false;
  @override
  void update() {}
  @override
  Future<void> close() async {}
}

SafeboxFile _m(int id) => SafeboxFile.fromJson({
      'id': id, 'folderId': 5, 'name': 'm$id.mp3', 'ext': 'mp3', 'family': 'audios', 'plainBytes': 1000,
      'storedBytes': 1016, 'quality': 'original', 'cipherFormat': 'E2C1', 'alsoIn': [],
      'meta': {'title': 'Été $id', 'artist': 'Elikia'},
    });

SafeboxMusicPlayer _lecteur() => SafeboxMusicPlayer(source: (f) async => '/${f.id}', backend: _Moteur.new);

Future<void> _peu() => Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('alanya/media');

  group('Linux (MPRIS)', () {
    late Process bus;
    late DBusAddress adresse;
    setUp(() async {
      // Un bus à part : celui de la session de l'utilisateur n'est pas touché.
      bus = await Process.start('dbus-daemon', ['--session', '--nofork', '--print-address=1']);
      final ligne = await bus.stdout.transform(const SystemEncoding().decoder).first;
      adresse = DBusAddress(ligne.trim());
    });
    tearDown(() async {
      bus.kill();
      await bus.exitCode;
    });

    test('le morceau s\'affiche, les touches commandent le lecteur', () async {
      final p = _lecteur();
      var montre = 0;
      final m = MediaControls(p, system: MprisMedia(client: DBusClient(adresse), onRaise: () => montre += 1));
      await _peu();
      final bureau = DBusClient(adresse);
      final distant = DBusRemoteObject(bureau,
          name: MprisMedia.busName, path: DBusObjectPath('/org/mpris/MediaPlayer2'));
      const iface = 'org.mpris.MediaPlayer2.Player';
      Future<Object?> lire(String n) async => (await distant.getProperty(iface, n)).toNative();
      final sauts = <int>[];
      final ecoute = DBusRemoteObjectSignalStream(object: distant, interface: iface, name: 'Seeked')
          .listen((s) => sauts.add(s.values.single.asInt64()));
      final changes = <String>{};
      final ecoute2 = distant.propertiesChanged.listen((s) => changes.addAll(s.changedProperties.keys));
      await _peu();

      expect(await lire('PlaybackStatus'), 'Stopped');
      expect(await lire('CanPlay'), false);
      await p.playQueue([_m(1), _m(2)], title: 'Gospel');
      await _peu();
      expect(await lire('PlaybackStatus'), 'Playing');
      expect(changes, containsAll(['PlaybackStatus', 'Metadata', 'CanPlay']));
      final meta = await lire('Metadata') as Map;
      expect(meta['xesam:title'], 'Été 1');
      expect(meta['xesam:artist'], ['Elikia']);
      expect(meta['mpris:length'], const Duration(minutes: 3).inMicroseconds);

      Future<void> touche(String n, [List<DBusValue> v = const []]) async {
        await distant.callMethod(iface, n, v, replySignature: DBusSignature(''));
        await _peu();
      }

      await touche('PlayPause');
      expect(p.playing, isFalse);
      await touche('Play');
      expect(p.playing, isTrue);
      await touche('Next');
      expect(p.current!.id, 2);
      expect(await lire('CanGoNext'), false);
      await touche('Seek', const [DBusInt64(30000000)]);
      expect(p.position, const Duration(seconds: 30));
      expect(sauts, [30000000]);
      await touche('SetPosition', [DBusObjectPath('/com/alanya/coffre/morceau/0'), const DBusInt64(5000000)]);
      expect(p.position, const Duration(seconds: 30), reason: 'un autre morceau');
      await touche('Stop');
      expect((p.playing, p.active), (false, true));
      await distant.setProperty(iface, 'Shuffle', const DBusBoolean(true));
      expect(p.shuffle, isTrue);
      await distant.callMethod('org.mpris.MediaPlayer2', 'Raise', const [], replySignature: DBusSignature(''));
      expect(montre, 1);
      expect((await distant.introspect()).interfaces.map((i) => i.name), contains(iface));

      await ecoute.cancel();
      await ecoute2.cancel();
      m.dispose();
      await _peu();
      expect(await bureau.nameHasOwner(MprisMedia.busName), isFalse);
      await bureau.close();
    });
  }, skip: Platform.isLinux ? false : 'Linux seulement');

  test('Windows : l\'état part une fois par changement, les touches reviennent', () async {
    final envois = <Map<Object?, Object?>>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(canal, (a) async {
      if (a.method == 'start') return true;
      envois.add(a.arguments as Map);
      return null;
    });
    final p = _lecteur();
    final m = MediaControls(p, system: WindowsMedia());
    await _peu();
    expect(envois, [{'active': false}]);
    await p.playQueue([_m(1), _m(2)]);
    await _peu();
    expect(envois.last, {'active': true, 'title': 'Été 1', 'artist': 'Elikia', 'playing': true, 'next': true});
    final n = envois.length;
    await p.seek(const Duration(seconds: 9));
    await _peu();
    expect(envois.length, n, reason: 'la position seule ne repart pas');
    await binding.defaultBinaryMessenger.handlePlatformMessage(
        'alanya/media', const StandardMethodCodec().encodeMethodCall(const MethodCall('button', 'next')), (_) {});
    await _peu();
    expect(p.current!.id, 2);
    m.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(canal, null);
  });

  testWidgets('sans système : les touches du clavier en secours', (tester) async {
    final p = _lecteur();
    final m = MediaControls(p, system: _Refus());
    await tester.pump();
    await p.playQueue([_m(1), _m(2)]);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause, platform: 'android');
    await tester.pump();
    expect(p.playing, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext, platform: 'android');
    await tester.pump();
    expect(p.current!.id, 2);
    m.dispose();
  });
}
