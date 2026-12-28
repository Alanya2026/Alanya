//  La musique du coffre écran éteint (lot 4, 23/12/2026) : relie le lecteur
//  (SafeboxMusicPlayer) au service Android SafeboxMusicService.kt, qui garde
//  l'application en vie pendant la lecture et met précédent, lecture et
//  suivant dans la notification et sur l'écran verrouillé. Rien d'autre :
//  ni le démarrage de l'application, ni les appels ne sont touchés.

import 'dart:async';
import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SafeboxMusicNotification {
  SafeboxMusicNotification({
    required this.player,
    required this.texts,
    MethodChannel? channel,
    bool? android,
  })  : _canal = channel ?? const MethodChannel('com.alanya/safebox_music'),
        _android = android ?? (!kIsWeb && Platform.isAndroid) {
    if (!_android) return;
    _canal.setMethodCallHandler(_commande);
    player.addListener(_suivre);
  }

  final SafeboxMusicPlayer player;

  /// Nom du canal de notification, puis « Précédent », « Pause », « Lecture »,
  /// « Suivant », dans la langue de l'inscrit.
  final ({String channel, List<String> labels}) Function() texts;
  final MethodChannel _canal;
  final bool _android;
  String? _dernier;

  /// La notification suit le morceau et l'état lecture/pause, pas chaque
  /// seconde de position.
  void _suivre() {
    final f = player.current;
    if (f == null) {
      if (_dernier != null) {
        _dernier = null;
        unawaited(_appeler('stop', null));
      }
      return;
    }
    // Une file retrouvée au démarrage attend « Lecture » : pas de notification.
    if (_dernier == null && !player.playing && !player.loading) return;
    final cle = '${f.id}|${player.playing}|${player.loading}|${player.duration?.inSeconds}';
    if (cle == _dernier) return;
    _dernier = cle;
    final t = texts();
    unawaited(_appeler('update', {
      'channelName': t.channel,
      'title': safeboxTrackTitle(f),
      'artist': safeboxTrackArtist(f) ?? player.queueTitle ?? '',
      // En préparation, la musique va reprendre : la notification reste.
      'playing': player.playing || player.loading,
      'positionMs': player.position.inMilliseconds,
      'durationMs': player.duration?.inMilliseconds ?? 0,
      'labels': t.labels,
    }));
  }

  Future<void> _appeler(String methode, Map<String, Object?>? args) async {
    try {
      await _canal.invokeMethod(methode, args);
    } catch (e) {
      // Jamais bloquant : sans le service, la musique continue tant que
      // l'application reste au premier plan.
      debugPrint('[Coffre] service de la musique : $e');
    }
  }

  Future<Object?> _commande(MethodCall call) async {
    if (call.method != 'command') return null;
    final c = '${call.arguments}';
    switch (c) {
      case 'toggle':
        await player.togglePlay();
      case 'play':
        await player.resume();
      case 'pause':
        await player.pause();
      case 'next':
        await player.next();
      case 'previous':
        await player.previous();
      case 'stop':
        await player.stop();
      default:
        if (c.startsWith('seek:')) {
          final ms = int.tryParse(c.substring(5));
          if (ms != null) await player.seek(Duration(milliseconds: ms));
        }
    }
    return null;
  }

  void dispose() {
    if (!_android) return;
    player.removeListener(_suivre);
    _canal.setMethodCallHandler(null);
  }
}
