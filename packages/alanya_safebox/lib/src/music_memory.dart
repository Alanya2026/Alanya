//  La reprise de la musique (28/12/2026) : la file, le morceau et la position,
//  gardés sur l'appareil pour les retrouver, en pause, au prochain démarrage.
//
//  Deux fichiers dans le dossier privé du coffre : `music/queue.json` (écrit
//  quand la file change) et `music/position.json` (morceau en cours et
//  position, toutes les 10 secondes au plus). Ni clé ni adresse : un morceau
//  se redemande au serveur. Fermer le lecteur, ou se déconnecter, efface tout.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'download_manager.dart';
import 'models.dart';
import 'music_player.dart';

class SafeboxMusicMemory {
  SafeboxMusicMemory({
    required this.player,
    required this.receivedItem,
    required this.rememberItem,
    this.owner,
    Future<Directory> Function()? baseDir,
    this.every = const Duration(seconds: 10),
  }) : _baseDir = baseDir ?? safeboxLocalDir {
    player.addListener(_suivre);
  }

  final SafeboxMusicPlayer player;

  /// L'élément d'un envoi reçu derrière un fichier d'identifiant négatif.
  final SafeboxShareItem? Function(int localId) receivedItem;

  /// Un morceau reçu relu d'ici : l'application doit savoir où le trouver.
  final void Function(SafeboxShareItem item) rememberItem;

  /// Le compte à qui est la file : celle d'un autre compte ne revient pas.
  /// Null : l'appareil efface tout en changeant de compte (PC).
  final int? Function()? owner;
  final Future<Directory> Function() _baseDir;

  /// Entre deux écritures de la position, pendant la lecture.
  final Duration every;

  /// Une file plus longue ne se garde pas : l'écrire à chaque changement
  /// coûterait trop.
  static const int kMaxTracks = 2000;

  List<SafeboxFile>? _morceaux;
  List<int>? _ordre;
  bool _aleatoire = false;

  /// Relie les deux fichiers : une position d'une autre file ne sert pas.
  int _version = 0;
  (int, bool, bool)? _etat;
  Duration _position = Duration.zero;
  bool _actif = false;
  bool _relu = false;
  bool _ferme = false;

  /// Les écritures, l'une après l'autre.
  Future<void> _travail = Future.value();

  Future<File> _fichier(String nom) async => File('${(await _baseDir()).path}/music/$nom.json');

  Future<void> _ensuite(Future<void> Function() f) => _travail = _travail.then((_) async {
        try {
          await f();
        } catch (e) {
          debugPrint('[Coffre] reprise de la musique : $e');
        }
      });

  void _suivre() {
    if (_ferme) return;
    if (!player.active) {
      if (_actif) unawaited(clear());
      return;
    }
    _actif = true;
    if (player.tracks.length > kMaxTracks) {
      if (_morceaux != null) unawaited(clear());
      return;
    }
    if (!identical(_morceaux, player.tracks) || !identical(_ordre, player.order) || _aleatoire != player.shuffle) {
      _morceaux = player.tracks;
      _ordre = player.order;
      _aleatoire = player.shuffle;
      _version = DateTime.now().microsecondsSinceEpoch;
      _etat = null;
      final file = {
        'version': _version,
        'owner': ?owner?.call(),
        'title': player.queueTitle,
        'shuffle': player.shuffle,
        'order': player.order,
        'tracks': [for (final f in player.tracks) _enJson(f)],
      };
      unawaited(_ensuite(() => _ecrire('queue', file)));
    }
    final etat = (player.rank, player.playing, player.repeat);
    if (etat == _etat && (player.position - _position).abs() < every) return;
    _etat = etat;
    _position = player.position;
    final position = {
      'version': _version,
      'rank': player.rank,
      'repeat': player.repeat,
      'positionMs': player.position.inMilliseconds,
    };
    unawaited(_ensuite(() => _ecrire('position', position)));
  }

  Future<void> _ecrire(String nom, Map<String, Object?> contenu) async {
    if (_ferme) return;
    final f = await _fichier(nom);
    await f.parent.create(recursive: true);
    final neuf = File('${f.path}.tmp');
    await neuf.writeAsString(jsonEncode(contenu), flush: true);
    await neuf.rename(f.path);
  }

  Map<String, Object?> _enJson(SafeboxFile f) {
    final recu = f.id < 0 ? receivedItem(f.id) : null;
    return {
      'id': f.id,
      if (recu != null) ...{'share': recu.shareId, 'item': recu.id},
      'folderId': f.folderId,
      'name': f.name,
      'ext': f.ext,
      'plainBytes': f.plainBytes,
      'meta': ?f.meta?.toJson(),
    };
  }

  SafeboxFile? _relire(dynamic v) {
    if (v is! Map) return null;
    final j = {...Map<String, dynamic>.from(v), 'family': SafeboxFamily.audios.name, 'storedBytes': 0, 'cipherFormat': ''};
    final f = SafeboxFile.fromJson(j);
    if (f.id >= 0) return f;
    if (j['share'] is! int || j['item'] is! int) return null;
    final e = SafeboxShareItem.fromJson(j['share'] as int, {...j, 'id': j['item'], 'available': true});
    rememberItem(e);
    return e.asFile();
  }

  /// Remet la file d'avant dans le lecteur, en pause. Une seule fois.
  Future<void> restore() async {
    if (_relu || _ferme) return;
    _relu = true;
    await _ensuite(() async {
      final file = await _fichier('queue');
      final position = await _fichier('position');
      if (!await file.exists() || !await position.exists()) return;
      final q = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final p = jsonDecode(await position.readAsString()) as Map<String, dynamic>;
      if (q['owner'] != owner?.call()) {
        // Session finie pendant que l'application était fermée : rien n'avait
        // pu oublier la musique du compte d'avant.
        await file.delete();
        await position.delete();
        return;
      }
      if (q['version'] != p['version'] || _ferme || player.active) return;
      final morceaux = [for (final t in q['tracks'] as List) ?_relire(t)];
      player.restore(
        tracks: morceaux,
        order: List<int>.from(q['order'] as List),
        rank: p['rank'] as int,
        position: Duration(milliseconds: p['positionMs'] as int),
        shuffle: q['shuffle'] == true,
        repeat: p['repeat'] == true,
        title: q['title'] as String?,
      );
    });
  }

  /// Oublie la file : le lecteur est fermé, ou le compte change.
  Future<void> clear() {
    _actif = false;
    _morceaux = null;
    _ordre = null;
    _etat = null;
    return _ensuite(() async {
      for (final nom in const ['queue', 'position']) {
        final f = await _fichier(nom);
        if (await f.exists()) await f.delete();
      }
    });
  }

  /// Plus rien ne s'écrit ; rend la main quand l'écriture en cours est finie.
  Future<void> close() {
    _ferme = true;
    player.removeListener(_suivre);
    return _travail;
  }
}
