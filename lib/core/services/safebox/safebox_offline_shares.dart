//  « Écouter sans connexion » (28/12/2026) : les morceaux d'un envoi reçu,
//  copiés sur le téléphone pour s'écouter hors ligne, sans les garder dans son
//  coffre. Aussi pour un envoi sans enregistrement : cette option ne protège
//  que les photos et les vidéos.
//
//  L'envoi et ses morceaux sont décrits dans `offline/<partage>.json` : sans
//  réseau, l'écran du dossier se relit de là. Les morceaux eux-mêmes sont les
//  copies habituelles d'un fichier reçu (`shares/…`) ; un morceau déjà dans
//  Téléchargements n'est pas copié une deuxième fois. Désactiver, ou un envoi
//  retiré par l'expéditeur, efface ces copies, jamais Téléchargements. Se
//  déconnecter, ou entrer avec un autre compte, les efface toutes.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/foundation.dart';

/// Où en est la copie d'un envoi.
@immutable
class SafeboxOfflineState {
  const SafeboxOfflineState({
    required this.on,
    required this.done,
    required this.total,
    required this.missingBytes,
    required this.totalBytes,
    this.running = false,
    this.failure,
  });

  /// L'inscrit a activé « Écouter sans connexion ».
  final bool on;

  /// Morceaux déjà sur le téléphone, sur [total].
  final int done;
  final int total;
  final int missingBytes;
  final int totalBytes;
  final bool running;

  /// Pourquoi la copie s'est arrêtée avant la fin.
  final SafeboxPlayFailure? failure;

  bool get complete => done >= total;
  double get progress => totalBytes <= 0 ? 0 : (1 - missingBytes / totalBytes).clamp(0.0, 1.0);
}

/// Un envoi relu sans réseau : ses morceaux déjà copiés.
typedef SafeboxOfflineShare = ({SafeboxShareInfo info, List<SafeboxShareItem> items});

class _Suivi {
  bool lu = false;
  bool actif = false;
  bool enCours = false;
  List<SafeboxShareItem> morceaux = const [];
  final Set<int> presents = {};
  SafeboxPlayFailure? echec;

  /// Chaque copie lancée ou arrêtée ; une plus récente annule l'ancienne.
  int ticket = 0;

  /// Le morceau en train d'arriver : il s'efface une fois arrivé.
  int? enRoute;
}

class SafeboxOfflineShares extends ChangeNotifier {
  SafeboxOfflineShares({
    required this.present,
    required this.fetch,
    required this.evict,
    Future<Directory> Function()? baseDir,
  }) : _baseDir = baseDir ?? safeboxLocalDir;

  /// Ce morceau est-il déjà sur le téléphone ?
  final Future<bool> Function(SafeboxShareItem item) present;
  final Future<void> Function(SafeboxShareItem item) fetch;

  /// Efface la copie d'un morceau ([SafeboxShareItem.localId]).
  final Future<void> Function(int localId) evict;
  final Future<Directory> Function() _baseDir;

  final Map<int, _Suivi> _suivis = {};

  /// Le morceau en cours de lecture n'est pas effacé sous le lecteur : il
  /// attend ici la fin de son tour.
  int? _enLecture;
  final Set<int> _aEffacer = {};
  bool _ferme = false;

  /// Null tant que [scan] n'a pas fini.
  SafeboxOfflineState? stateOf(int shareId) {
    final s = _suivis[shareId];
    if (s == null || !s.lu) return null;
    final manquants = s.morceaux.where((m) => !s.presents.contains(m.localId));
    return SafeboxOfflineState(
      on: s.actif,
      done: s.presents.length,
      total: s.morceaux.length,
      missingBytes: manquants.fold(0, (n, m) => n + m.plainBytes),
      totalBytes: s.morceaux.fold(0, (n, m) => n + m.plainBytes),
      running: s.enCours,
      failure: s.echec,
    );
  }

  /// Relit ce qui est sur le téléphone, avec les [tracks] que le serveur vient
  /// de donner : un morceau supprimé par l'expéditeur s'efface d'ici aussi.
  Future<void> scan(SafeboxShareInfo info, List<SafeboxShareItem> tracks) async {
    final id = info.id;
    final s = _suivis.putIfAbsent(id, _Suivi.new);
    if (s.enCours) return;
    final ticket = s.ticket;
    final ancien = await _lire(id);
    final presents = <int>{};
    for (final m in tracks) {
      if (await present(m)) presents.add(m.localId);
    }
    // Activé ou désactivé entre-temps : cette relecture est périmée.
    if (_ferme || s.ticket != ticket) return;
    if (ancien != null) {
      final encore = {for (final m in tracks) m.localId};
      for (final m in ancien.items) {
        if (!encore.contains(m.localId)) await _effacer(m.localId);
      }
      if (tracks.isEmpty) {
        await (await _fichier(id)).delete();
      } else {
        await _ecrire(info, tracks);
      }
    }
    s
      ..lu = true
      ..actif = ancien != null && tracks.isNotEmpty
      ..morceaux = List.of(tracks);
    s.presents
      ..clear()
      ..addAll(presents);
    _prevenir();
  }

  /// Active la copie, ou reprend une copie interrompue.
  Future<void> keep(SafeboxShareInfo info, List<SafeboxShareItem> tracks) async {
    final s = _suivis.putIfAbsent(info.id, _Suivi.new);
    if (s.enCours) return;
    final ticket = ++s.ticket;
    s
      ..lu = true
      ..actif = true
      ..enCours = true
      ..echec = null
      ..morceaux = List.of(tracks);
    s.presents.retainAll([for (final m in tracks) m.localId]);
    _aEffacer.removeAll([for (final m in tracks) m.localId]);
    _prevenir();
    SafeboxPlayFailure? echec;
    try {
      await _ecrire(info, tracks);
      for (final m in tracks) {
        if (s.ticket != ticket) return;
        try {
          s.enRoute = m.localId;
          if (!await present(m)) await fetch(m);
          if (s.ticket == ticket) s.presents.add(m.localId);
        } catch (e) {
          final cause = SafeboxPlayFailure.of(e);
          echec = cause;
          debugPrint('[Coffre] copie de ${m.name} impossible : $e');
          // Un seul morceau abîmé ou retiré n'empêche pas les autres.
          if (cause != SafeboxPlayFailure.track) break;
        } finally {
          s.enRoute = null;
          if (s.ticket != ticket && !s.actif) await _effacer(m.localId);
        }
        _prevenir();
      }
    } catch (e) {
      echec = SafeboxPlayFailure.other;
      debugPrint('[Coffre] écoute sans connexion impossible : $e');
    } finally {
      if (s.ticket == ticket) {
        s
          ..enCours = false
          ..echec = echec;
        _prevenir();
      }
    }
  }

  /// Désactive et efface les copies (l'inscrit l'a demandé, ou l'envoi n'est
  /// plus disponible). Sans effet s'il n'était pas activé.
  Future<void> drop(int shareId) async {
    final garde = await _lire(shareId);
    final s = _suivis[shareId];
    if (garde == null && !(s?.actif ?? false)) return;
    final ids = {
      for (final m in garde?.items ?? const <SafeboxShareItem>[]) m.localId,
      for (final m in s?.morceaux ?? const <SafeboxShareItem>[]) m.localId,
    };
    if (s != null) {
      s
        ..ticket += 1
        ..actif = false
        ..enCours = false
        ..echec = null;
    }
    try {
      final f = await _fichier(shareId);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    for (final id in ids) {
      if (id != s?.enRoute) await _effacer(id);
    }
    if (s != null) {
      final restent = <int>{};
      for (final m in s.morceaux) {
        if (await present(m)) restent.add(m.localId);
      }
      s.presents
        ..clear()
        ..addAll(restent);
    }
    _prevenir();
  }

  /// Efface toutes les copies d'envois reçus : le compte s'en va.
  Future<void> forget() => _ensuite(_oublier);

  /// Le compte [id] vient de se connecter. Les copies d'un autre, dont la
  /// session a fini sans déconnexion, s'effacent ; les siennes restent.
  Future<void> claim(int id) => _ensuite(() async {
        final f = File('${(await _baseDir()).path}/shares_owner');
        final avant = await f.exists() ? int.tryParse(await f.readAsString()) : null;
        if (avant == id) return;
        if (avant != null) await _oublier();
        await f.parent.create(recursive: true);
        await f.writeAsString('$id', flush: true);
      });

  /// Un changement de compte après l'autre.
  Future<void> _comptes = Future.value();

  Future<void> _ensuite(Future<void> Function() f) => _comptes = _comptes.then((_) async {
        try {
          await f();
        } catch (e) {
          debugPrint('[Coffre] copies d\'envois reçus non effacées : $e');
        }
      });

  Future<void> _oublier() async {
    for (final s in _suivis.values) {
      // Une copie en route s'arrête, et efface le morceau qui arrive.
      s
        ..ticket += 1
        ..actif = false
        ..enCours = false;
    }
    _suivis.clear();
    _aEffacer.clear();
    final base = (await _baseDir()).path;
    for (final nom in const ['offline', 'shares']) {
      final d = Directory('$base/$nom');
      if (await d.exists()) await d.delete(recursive: true);
    }
    _prevenir();
  }

  /// L'envoi tel qu'on peut l'écouter sans réseau, ou null.
  Future<SafeboxOfflineShare?> read(int shareId) async {
    final garde = await _lire(shareId);
    if (garde == null) return null;
    final ici = [
      for (final m in garde.items)
        if (await present(m)) m,
    ];
    return ici.isEmpty ? null : (info: garde.info, items: ici);
  }

  /// Le lecteur est passé à [localId] (null : arrêté) : ce qui attendait la
  /// fin de son tour s'efface.
  void nowPlaying(int? localId) {
    if (localId == _enLecture) return;
    _enLecture = localId;
    for (final id in _aEffacer.where((x) => x != localId).toList()) {
      _aEffacer.remove(id);
      unawaited(_effacer(id));
    }
  }

  Future<void> _effacer(int localId) async {
    if (localId == _enLecture) {
      _aEffacer.add(localId);
      return;
    }
    try {
      await evict(localId);
    } catch (e) {
      debugPrint('[Coffre] copie $localId non effacée : $e');
    }
  }

  // ── Sur le téléphone ─────────────────────────────────────────────────────

  Future<File> _fichier(int shareId) async => File('${(await _baseDir()).path}/offline/$shareId.json');

  Future<SafeboxOfflineShare?> _lire(int shareId) async {
    try {
      final f = await _fichier(shareId);
      if (!await f.exists()) return null;
      final d = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return (
        info: SafeboxShareInfo.fromJson(d['info'] as Map<String, dynamic>),
        items: [
          for (final m in d['items'] as List) SafeboxShareItem.fromJson(shareId, m as Map<String, dynamic>),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _ecrire(SafeboxShareInfo info, List<SafeboxShareItem> tracks) async {
    final f = await _fichier(info.id);
    await f.parent.create(recursive: true);
    final neuf = File('${f.path}.tmp');
    await neuf.writeAsString(
      jsonEncode({
        'info': _infoEnJson(info),
        'items': [for (final m in tracks) _morceauEnJson(m)],
      }),
      flush: true,
    );
    await neuf.rename(f.path);
  }

  /// Écrits comme le serveur les donne, sans clé ni adresse : les morceaux
  /// sont déjà en clair sur le téléphone.
  static Map<String, dynamic> _infoEnJson(SafeboxShareInfo i) => {
        'id': i.id,
        'conversationId': i.conversationId,
        'senderId': i.senderId,
        'kind': i.kind.name,
        'name': i.name,
        'family': i.family.name,
        'plainBytes': i.plainBytes,
        'count': i.count,
        'families': {for (final e in i.families.entries) e.key.name: e.value},
        'available': i.available,
        'isSender': i.isSender,
        'noSave': i.noSave,
        'folderCount': i.folderCount,
        'createdAt': i.createdAt?.toUtc().toIso8601String(),
        if (i.sender != null) 'sender': {'id': i.sender!.id, 'name': i.sender!.name},
      };

  static Map<String, dynamic> _morceauEnJson(SafeboxShareItem m) => {
        'id': m.id,
        'position': m.position,
        'name': m.name,
        'ext': m.ext,
        'mime': m.mime,
        'family': m.family.name,
        'plainBytes': m.plainBytes,
        'available': m.available,
        'meta': m.meta?.toJson(),
        'path': m.path,
      };

  void _prevenir() {
    if (!_ferme) notifyListeners();
  }

  @override
  void dispose() {
    _ferme = true;
    super.dispose();
  }
}
