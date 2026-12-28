//  Le moteur audio du téléphone pour le lecteur de musique du coffre (lot 4) :
//  just_audio. Le lecteur lui-même (file, aléatoire, répéter) est dans le
//  paquet commun (SafeboxMusicPlayer), partagé avec l'ordinateur.

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:just_audio/just_audio.dart';

/// Le moteur réel : just_audio.
class JustAudioBackend implements SafeboxAudioBackend {
  final AudioPlayer _p = AudioPlayer();

  @override
  Future<Duration?> open(String source) => _p.setFilePath(source);
  @override
  Future<void> play() async {
    // Sans attendre la fin du morceau : `play` de just_audio ne rend la main
    // qu'à l'arrêt.
    unawaited(_p.play());
  }

  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> seek(Duration position) => _p.seek(position);
  @override
  Future<void> stop() => _p.stop();
  @override
  Stream<Duration> get positions => _p.positionStream;
  @override
  Stream<Duration> get durations => _p.durationStream.where((d) => d != null).map((d) => d!);
  @override
  Future<void> setVolume(double volume) => _p.setVolume(volume);
  @override
  Stream<void> get completed =>
      _p.processingStateStream.where((s) => s == ProcessingState.completed).map((_) {});
  // just_audio se met en pause seul (écouteurs débranchés, autre application).
  @override
  Stream<bool> get playingChanges => _p.playingStream;
  @override
  Future<void> dispose() => _p.dispose();
}
