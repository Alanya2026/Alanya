// Le moteur audio de l'ordinateur pour le lecteur de musique du coffre
// (lot 4) : media_kit, comme la visionneuse. Le lecteur lui-même (file,
// aléatoire, répéter) est dans le paquet commun (SafeboxMusicPlayer).

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:media_kit/media_kit.dart';

/// Le lecteur abandonnait après 5 secondes sans données (réglage de
/// media_kit), sans un mot : sur une ligne lente, le premier bloc de 8 Mio du
/// serveur local met plus longtemps (28/12/2026).
const Duration kStreamPatience = Duration(seconds: 90);

Future<void> beStreamPatient(Player p) async {
  final natif = p.platform;
  if (natif is NativePlayer) await natif.setProperty('network-timeout', '${kStreamPatience.inSeconds}');
}

/// Le moteur a refusé ce fichier (format inconnu, fichier abîmé).
class UnplayableException implements Exception {
  UnplayableException(this.message);
  final String message;
  @override
  String toString() => 'UnplayableException: $message';
}

class MediaKitBackend implements SafeboxAudioBackend {
  /// [options] : réglages de libmpv en plus (les tests coupent la sortie audio).
  MediaKitBackend({this.options = const {}});

  final Map<String, String> options;
  final Player _p = Player();
  Future<void>? _regle;

  Future<void> _regler() async {
    await beStreamPatient(_p);
    final natif = _p.platform;
    if (natif is NativePlayer) {
      for (final o in options.entries) {
        await natif.setProperty(o.key, o.value);
      }
    }
  }

  /// Vrai si le moteur a tiré du son du fichier ouvert. Les anciens libmpv
  /// (0.34, Ubuntu 22.04) ne signalent pas un fichier abîmé : sans cette
  /// question, le morceau resterait figé au lieu d'être passé (28/12/2026).
  Future<bool> _sonDecode() async {
    final natif = _p.platform;
    if (natif is! NativePlayer) return true;
    try {
      return (await natif.getProperty('audio-params/samplerate')).isNotEmpty;
    } catch (_) {
      return false; // lecteur fermé entre-temps
    }
  }

  @override
  Future<Duration?> open(String source) async {
    await (_regle ??= _regler());
    final enContinu = source.startsWith('http');
    final issue = Completer<Duration?>();
    // À l'écoute avant d'ouvrir : media_kit annonce la durée, ou l'échec, à
    // son rythme, et ne lève jamais d'erreur.
    final duree = _p.stream.duration.listen((d) {
      if (d > Duration.zero && !issue.isCompleted) issue.complete(d);
    });
    final erreurs = _p.stream.error.listen((e) async {
      // Certaines erreurs n'empêchent pas de lire (une pochette abîmée) : la
      // durée arrive alors aussitôt.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!issue.isCompleted) issue.completeError(UnplayableException(e));
    });
    // Sans durée ni erreur : un fichier local se lit quand même si du son en
    // sort ; en continu, rien n'est arrivé.
    final limite = Timer(enContinu ? kStreamPatience + const Duration(seconds: 5) : const Duration(seconds: 5), () async {
      if (issue.isCompleted) return;
      if (enContinu) {
        issue.completeError(TimeoutException('rien reçu', kStreamPatience));
        return;
      }
      final duSon = await _sonDecode();
      if (issue.isCompleted) return;
      duSon ? issue.complete(null) : issue.completeError(UnplayableException('aucun son dans ce fichier'));
    });
    try {
      await Future.wait([_p.open(Media(source), play: false), issue.future], eagerError: true);
      return await issue.future;
    } finally {
      limite.cancel();
      await duree.cancel();
      await erreurs.cancel();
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
  Stream<Duration> get durations => _p.stream.duration;
  @override
  Future<void> setVolume(double volume) => _p.setVolume(volume * 100);
  @override
  Stream<void> get completed => _p.stream.completed.where((c) => c).map((_) {});
  // media_kit ne s'arrête jamais de lui-même.
  @override
  Stream<bool> get playingChanges => const Stream.empty();
  @override
  Future<void> dispose() => _p.dispose();
}
