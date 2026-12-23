//  Le lecteur de musique du coffre (lot 4, maquettes du 22/12/2026) : une file
//  de morceaux tirée d'un dossier Musique (ou d'une liste de lecture), lue à
//  la suite ; aléatoire, répéter la liste, précédent, suivant.
//
//  Commun au téléphone et à l'ordinateur : le moteur audio est fourni par
//  chacun (just_audio, media_kit), comme l'adresse d'un morceau : sur le
//  téléphone, sa copie en clair (gardée jusqu'à « Libérer » : la réécouter ne
//  compte pas dans la limite du mois), préparée pendant le morceau d'avant ;
//  sur l'ordinateur, une adresse de lecture en continu.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'models.dart';

/// Ce que le lecteur demande au moteur audio : de quoi le tester sans son.
abstract class SafeboxAudioBackend {
  /// Ouvre un morceau (chemin d'un fichier ou adresse) ; rend sa durée.
  Future<Duration?> open(String source);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
  Stream<Duration> get positions;

  /// Un morceau arrivé à sa fin.
  Stream<void> get completed;
  Future<void> dispose();
}

/// Le titre d'un morceau : celui de ses détails, sinon son nom sans extension.
String safeboxTrackTitle(SafeboxFile f) {
  final t = f.meta?.title?.trim();
  if (t != null && t.isNotEmpty) return t;
  final i = f.name.lastIndexOf('.');
  return i > 0 ? f.name.substring(0, i) : f.name;
}

/// L'artiste d'un morceau, ou null.
String? safeboxTrackArtist(SafeboxFile f) {
  final a = f.meta?.artist?.trim();
  return a == null || a.isEmpty ? null : a;
}

class SafeboxMusicPlayer extends ChangeNotifier {
  SafeboxMusicPlayer({
    required this.source,
    required SafeboxAudioBackend Function() backend,
    this.release,
    this.prefetch = true,
    Random? random,
  })  : _creerMoteur = backend,
        _hasard = random ?? Random();

  /// L'adresse d'un morceau : sa copie en clair (téléphone), ou une adresse
  /// de lecture en continu (ordinateur).
  final Future<String> Function(SafeboxFile file) source;

  /// Libère l'adresse d'un morceau qui ne joue plus (lecture en continu).
  final void Function(String address)? release;

  /// Prépare le morceau suivant pendant que l'autre joue (téléphone).
  final bool prefetch;
  String? _adresse;
  final SafeboxAudioBackend Function() _creerMoteur;
  final Random _hasard;

  SafeboxAudioBackend? _moteur;
  StreamSubscription<Duration>? _ecoutePosition;
  StreamSubscription<void>? _ecouteFin;

  List<SafeboxFile> _morceaux = const [];

  /// L'ordre de lecture : des positions dans [_morceaux] (mélangé en aléatoire).
  List<int> _ordre = const [];
  int _rang = 0;
  String? _titreListe;

  bool _joue = false;
  bool _charge = false;
  bool _aleatoire = false;
  bool _repeter = false;
  Object? _erreur;
  Duration _position = Duration.zero;
  Duration? _duree;

  /// Chaque ouverture de morceau ; une plus récente annule l'ancienne.
  int _ticket = 0;

  // ── État ─────────────────────────────────────────────────────────────

  /// Une file est en cours (lecture ou pause) : le mini-lecteur s'affiche.
  bool get active => _morceaux.isNotEmpty;
  bool get playing => _joue;

  /// Le morceau se met en clair (téléchargement) avant de jouer.
  bool get loading => _charge;
  bool get shuffle => _aleatoire;
  bool get repeat => _repeter;
  Object? get error => _erreur;
  Duration get position => _position;
  Duration? get duration => _duree;

  /// Le nom de la liste jouée (« Gospel », « Musique »).
  String? get queueTitle => _titreListe;

  SafeboxFile? get current => active ? _morceaux[_ordre[_rang]] : null;

  /// Les morceaux qui suivent, dans l'ordre de lecture.
  List<SafeboxFile> get upNext => [for (var i = _rang + 1; i < _ordre.length; i += 1) _morceaux[_ordre[i]]];

  // ── Commandes ────────────────────────────────────────────────────────

  /// Joue [files] (les audios seulement), à partir de [start], ou dans le
  /// désordre si [shuffle].
  Future<void> playQueue(List<SafeboxFile> files, {SafeboxFile? start, bool shuffle = false, String? title}) async {
    final audios = [for (final f in files) if (f.family == SafeboxFamily.audios && !f.lost) f];
    if (audios.isEmpty) return;
    _morceaux = audios;
    _titreListe = title;
    _aleatoire = shuffle;
    final depart = start == null ? -1 : audios.indexWhere((f) => f.id == start.id);
    _ordre = _faireOrdre(depart);
    // Dans l'ordre, la file garde les morceaux d'avant : « Précédent » y revient.
    _rang = shuffle || depart < 0 ? 0 : depart;
    await _jouerRang();
  }

  Future<void> togglePlay() async {
    final m = _moteur;
    if (!active || m == null) return;
    if (_joue) {
      await m.pause();
      _joue = false;
    } else {
      await m.play();
      _joue = true;
    }
    notifyListeners();
  }

  /// Pause (un appel qui commence, la notification).
  Future<void> pause() async {
    if (!_joue) return;
    await _moteur?.pause();
    _joue = false;
    notifyListeners();
  }

  /// Reprise (la notification, l'écran verrouillé).
  Future<void> resume() async {
    if (_joue || !active || _charge || _moteur == null) return;
    await _moteur!.play();
    _joue = true;
    notifyListeners();
  }

  Future<void> next() async {
    if (!active) return;
    if (_rang + 1 < _ordre.length) {
      _rang += 1;
    } else if (_repeter) {
      _rang = 0;
    } else {
      // Fin de la liste : on s'arrête sur le dernier, au début.
      await _moteur?.pause();
      await _moteur?.seek(Duration.zero);
      _joue = false;
      _position = Duration.zero;
      notifyListeners();
      return;
    }
    await _jouerRang();
  }

  /// Au-delà de 3 secondes, revient au début du morceau ; sinon le précédent.
  Future<void> previous() async {
    if (!active) return;
    if (_position > const Duration(seconds: 3) || _rang == 0) {
      await seek(Duration.zero);
      return;
    }
    _rang -= 1;
    await _jouerRang();
  }

  Future<void> seek(Duration p) async {
    await _moteur?.seek(p);
    _position = p;
    notifyListeners();
  }

  /// Aléatoire : le morceau en cours reste, les suivants se mélangent.
  void toggleShuffle() {
    if (!active) {
      _aleatoire = !_aleatoire;
      notifyListeners();
      return;
    }
    final actuel = _ordre[_rang];
    _aleatoire = !_aleatoire;
    _ordre = _faireOrdre(actuel);
    // Retour à l'ordre du dossier : on reprend à la place du morceau en cours.
    _rang = _aleatoire ? 0 : actuel;
    notifyListeners();
    unawaited(_preparerSuivant());
  }

  void toggleRepeat() {
    _repeter = !_repeter;
    notifyListeners();
  }

  /// Arrête la lecture et vide la file (le mini-lecteur disparaît).
  Future<void> stop() async {
    _ticket += 1;
    await _moteur?.stop();
    final a = _adresse;
    _adresse = null;
    if (a != null) release?.call(a);
    _morceaux = const [];
    _ordre = const [];
    _rang = 0;
    _joue = false;
    _charge = false;
    _position = Duration.zero;
    _duree = null;
    notifyListeners();
  }

  // ── Intérieur ────────────────────────────────────────────────────────

  /// L'ordre de lecture : celui du dossier, ou, en aléatoire, [premier]
  /// d'abord (au hasard si -1) puis les autres mélangés.
  List<int> _faireOrdre(int premier) {
    final n = _morceaux.length;
    if (!_aleatoire) return [for (var i = 0; i < n; i += 1) i];
    final reste = [for (var i = 0; i < n; i += 1) if (i != premier) i]..shuffle(_hasard);
    return premier < 0 ? reste : [premier, ...reste];
  }

  SafeboxAudioBackend _demarrerMoteur() {
    final deja = _moteur;
    if (deja != null) return deja;
    final m = _creerMoteur();
    _ecoutePosition = m.positions.listen((p) {
      _position = p;
      notifyListeners();
    });
    _ecouteFin = m.completed.listen((_) => unawaited(next()));
    return _moteur = m;
  }

  Future<void> _jouerRang() async {
    final ticket = ++_ticket;
    final f = current!;
    final m = _demarrerMoteur();
    _charge = true;
    _erreur = null;
    _position = Duration.zero;
    _duree = f.meta?.durationMs == null ? null : Duration(milliseconds: f.meta!.durationMs!);
    notifyListeners();
    try {
      final adresse = await source(f);
      if (ticket != _ticket) {
        release?.call(adresse);
        return;
      }
      final ancienne = _adresse;
      _adresse = adresse;
      final d = await m.open(adresse);
      if (ancienne != null && ancienne != adresse) release?.call(ancienne);
      if (ticket != _ticket) return;
      _duree = d ?? _duree;
      await m.play();
      _joue = true;
    } catch (e) {
      if (ticket != _ticket) return;
      debugPrint('[Coffre] lecture de ${f.name} impossible : $e');
      _erreur = e;
      _joue = false;
    } finally {
      if (ticket == _ticket) {
        _charge = false;
        notifyListeners();
      }
    }
    if (ticket == _ticket && _erreur == null) unawaited(_preparerSuivant());
  }

  /// Met le morceau suivant en clair à l'avance : pas d'attente entre deux.
  Future<void> _preparerSuivant() async {
    if (!prefetch) return;
    final suivant = _rang + 1 < _ordre.length ? _morceaux[_ordre[_rang + 1]] : null;
    if (suivant == null) return;
    try {
      await source(suivant);
    } catch (_) {
      // Il sera retenté à son tour.
    }
  }

  @override
  void dispose() {
    _ecoutePosition?.cancel();
    _ecouteFin?.cancel();
    unawaited(_moteur?.dispose());
    super.dispose();
  }
}
