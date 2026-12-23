// Le moteur audio de l'ordinateur pour le lecteur de musique du coffre
// (lot 4) : media_kit, comme la visionneuse. Le lecteur lui-même (file,
// aléatoire, répéter) est dans le paquet commun (SafeboxMusicPlayer).

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:media_kit/media_kit.dart';

class MediaKitBackend implements SafeboxAudioBackend {
  final Player _p = Player();

  @override
  Future<Duration?> open(String source) async {
    await _p.open(Media(source), play: false);
    // media_kit annonce la durée un peu après l'ouverture.
    try {
      return await _p.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 5));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> play() => _p.play();
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> seek(Duration position) => _p.seek(position);
  @override
  Future<void> stop() => _p.stop();
  @override
  Stream<Duration> get positions => _p.stream.position;
  @override
  Stream<void> get completed => _p.stream.completed.where((c) => c).map((_) {});
  @override
  Future<void> dispose() => _p.dispose();
}
