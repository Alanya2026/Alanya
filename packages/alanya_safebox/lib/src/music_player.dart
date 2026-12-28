//  Le lecteur de musique du coffre (lot 4, maquettes du 22/12/2026) : une file
//  de morceaux tirée d'un dossier Musique (ou d'une liste de lecture), lue à
//  la suite ; aléatoire, répéter la liste, précédent, suivant.
//
//  Commun au téléphone et à l'ordinateur : le moteur audio est fourni par
//  chacun (just_audio, media_kit), comme l'adresse d'un morceau : sa copie en
//  clair sur l'appareil (la réécouter ne compte pas dans la limite du mois),
//  préparée pendant le morceau d'avant ; sur l'ordinateur, une adresse de
//  lecture en continu pour les très gros fichiers.
//
//  Un morceau illisible est passé (28/12/2026) ; sans réseau, ou à la limite
//  de téléchargement, la lecture s'arrête et « Lecture » réessaie.
//
//  File d'attente (« Lire ensuite », « Ajouter à la file », ordre, retrait),
//  arrêt programmé, et reprise après un redémarrage (music_memory.dart) :
//  28/12/2026.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'http.dart';
import 'models.dart';

/// Ce que le lecteur demande au moteur audio : de quoi le tester sans son.
abstract class SafeboxAudioBackend {
  /// Ouvre un morceau (chemin d'un fichier ou adresse) ; rend sa durée, ou
  /// null si elle n'est pas encore connue. Lève une erreur s'il est illisible.
  Future<Duration?> open(String source);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
  Stream<Duration> get positions;

  /// La durée, quand elle n'est connue ou précisée qu'après l'ouverture.
  Stream<Duration> get durations;

  /// De 0 à 1.
  Future<void> setVolume(double volume);

  /// Un morceau arrivé à sa fin.
  Stream<void> get completed;

  /// Le moteur s'est arrêté ou a repris de lui-même (écouteurs débranchés, une
  /// autre application qui prend le son).
  Stream<bool> get playingChanges;
  Future<void> dispose();
}

/// Pourquoi un morceau n'a pas pu être lu.
enum SafeboxPlayFailure {
  /// Pas de connexion, ou serveur momentanément en panne : à réessayer.
  network,

  /// La limite de téléchargement est atteinte.
  limit,

  /// Ce morceau seulement (abîmé, format inconnu, supprimé) : on le passe.
  track,

  /// Autre chose (disque plein, session finie) : le suivant échouerait aussi.
  other;

  static SafeboxPlayFailure of(Object e) {
    if (e is SafeboxHttpException) {
      if (e.code == 'SAFEBOX_BLOCK_SIZE') return track;
      if (safeboxTransient(e)) return network;
      return switch (e.statusCode) { 429 => limit, 404 || 410 => track, _ => other };
    }
    if (e is TimeoutException || e is SocketException || e is HttpException) return network;
    if (e is FileSystemException) return other;
    return track;
  }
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
    this.prepare,
    Random? random,
  })  : _creerMoteur = backend,
        _hasard = random ?? Random();

  /// L'adresse d'un morceau : sa copie en clair (téléphone), ou une adresse
  /// de lecture en continu (ordinateur).
  final Future<String> Function(SafeboxFile file) source;

  /// Libère l'adresse d'un morceau qui ne joue plus (lecture en continu).
  final void Function(String address)? release;

  /// Prépare le morceau suivant pendant que l'autre joue ; sans elle, par
  /// [source].
  final Future<void> Function(SafeboxFile file)? prepare;
  String? _adresse;
  final SafeboxAudioBackend Function() _creerMoteur;
  final Random _hasard;

  SafeboxAudioBackend? _moteur;
  StreamSubscription<Duration>? _ecoutePosition;
  StreamSubscription<Duration>? _ecouteDuree;
  StreamSubscription<void>? _ecouteFin;
  StreamSubscription<bool>? _ecouteLecture;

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
  double _volume = 1;

  /// Une pause demandée pendant que le morceau se prépare (un appel qui arrive).
  bool _pauseVoulue = false;

  /// Le dernier morceau passé parce qu'illisible, et combien de suite.
  SafeboxFile? _saute;
  int _sautes = 0;
  Duration _position = Duration.zero;
  Duration? _duree;

  /// Le morceau en cours n'est pas encore dans le moteur (file relue au
  /// démarrage, arrêt à la fin d'un morceau) : « Lecture » l'ouvre à [_position].
  bool _aOuvrir = false;

  DateTime? _arretA;
  bool _arretFinDuMorceau = false;
  Timer? _minuterie;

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
  SafeboxPlayFailure? get failure => _erreur == null ? null : SafeboxPlayFailure.of(_erreur!);

  /// Le morceau illisible que l'on vient de passer : dit pendant les
  /// premières secondes du suivant.
  SafeboxFile? get skipped => _position < const Duration(seconds: 6) ? _saute : null;
  double get volume => _volume;
  Duration get position => _position;
  Duration? get duration => _duree;

  /// Le nom de la liste jouée (« Gospel », « Musique »).
  String? get queueTitle => _titreListe;

  SafeboxFile? get current => active ? _morceaux[_ordre[_rang]] : null;

  /// La file telle quelle, pour la retrouver au prochain démarrage.
  List<SafeboxFile> get tracks => _morceaux;
  List<int> get order => _ordre;
  int get rank => _rang;

  /// L'heure à laquelle la musique s'arrêtera, ou null.
  DateTime? get sleepAt => _arretA;

  /// La musique s'arrêtera à la fin du morceau en cours.
  bool get sleepAtTrackEnd => _arretFinDuMorceau;

  /// Les morceaux qui suivent, dans l'ordre de lecture.
  List<SafeboxFile> get upNext => [for (var i = _rang + 1; i < _ordre.length; i += 1) _morceaux[_ordre[i]]];

  // ── Commandes ────────────────────────────────────────────────────────

  /// Joue [files] (les audios seulement), à partir de [start], ou dans le
  /// désordre si [shuffle].
  Future<void> playQueue(List<SafeboxFile> files, {SafeboxFile? start, bool shuffle = false, String? title}) async {
    final audios = _audiosDe(files);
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

  Future<void> togglePlay() => _joue ? pause() : resume();

  /// Pause (un appel qui commence, la notification).
  Future<void> pause() async {
    if (_charge) _pauseVoulue = true;
    if (!_joue) return;
    await _moteur?.pause();
    _joue = false;
    notifyListeners();
  }

  /// Reprise (la notification, l'écran verrouillé).
  Future<void> resume() async {
    if (_charge) _pauseVoulue = false;
    if (_joue || !active || _charge) return;
    // L'heure de l'arrêt est passée pendant une pause : elle ne compte plus.
    if (_arretA?.isBefore(DateTime.now()) ?? false) cancelSleep();
    // Après un échec, « Lecture » réessaie le morceau.
    if (_aOuvrir || _erreur != null) return _jouerRang(depuis: _position);
    await _moteur?.play();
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
      if (_arretFinDuMorceau) cancelSleep();
      await _moteur?.pause();
      if (!_aOuvrir) await _moteur?.seek(Duration.zero);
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
    if (!_aOuvrir) await _moteur?.seek(p);
    _position = p;
    notifyListeners();
  }

  /// Le volume, de 0 à 1.
  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    notifyListeners();
    await _moteur?.setVolume(_volume);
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

  // ── File d'attente ───────────────────────────────────────────────────

  /// « Lire ensuite » : juste après le morceau en cours. Un morceau déjà à
  /// suivre change de place. Rien en cours : la lecture commence.
  Future<void> playNext(List<SafeboxFile> files, {String? title}) async {
    final audios = _audiosDe(files);
    if (audios.isEmpty) return;
    if (!active) return playQueue(audios, title: title);
    final ids = {for (final f in audios) f.id};
    for (var r = _ordre.length - 1; r > _rang; r -= 1) {
      if (ids.contains(_morceaux[_ordre[r]].id)) _retirer(r);
    }
    _inserer(audios, ensuite: true);
  }

  /// « Ajouter à la file » : après tous les autres.
  Future<void> addToQueue(List<SafeboxFile> files, {String? title}) async {
    final audios = _audiosDe(files);
    if (audios.isEmpty) return;
    if (!active) return playQueue(audios, title: title);
    _inserer(audios, ensuite: false);
  }

  /// Joue tout de suite le morceau [i] de [upNext].
  Future<void> playUpNext(int i) async {
    if (!_estASuivre(i)) return;
    _rang += 1 + i;
    await _jouerRang();
  }

  /// Retire le morceau [i] de [upNext].
  void removeUpNext(int i) {
    if (!_estASuivre(i)) return;
    _retirer(_rang + 1 + i);
    _fileChangee();
  }

  /// Met le morceau [from] de [upNext] à la place [to].
  void moveUpNext(int from, int to) {
    if (!_estASuivre(from) || !_estASuivre(to) || from == to) return;
    final ordre = List.of(_ordre);
    ordre.insert(_rang + 1 + to, ordre.removeAt(_rang + 1 + from));
    if (_aleatoire) {
      _ordre = ordre;
    } else {
      // Dans l'ordre, la liste elle-même change : un aller-retour par
      // « Aléatoire » ne défait pas ce que l'inscrit a rangé.
      _morceaux = [for (final o in ordre) _morceaux[o]];
    }
    _fileChangee();
  }

  bool _estASuivre(int i) => i >= 0 && _rang + 1 + i < _ordre.length;

  static List<SafeboxFile> _audiosDe(List<SafeboxFile> files) =>
      [for (final f in files) if (f.family == SafeboxFamily.audios && !f.lost) f];

  void _inserer(List<SafeboxFile> audios, {required bool ensuite}) {
    final place = ensuite ? _ordre[_rang] + 1 : _morceaux.length;
    final n = audios.length;
    _morceaux = [..._morceaux.take(place), ...audios, ..._morceaux.skip(place)];
    final decale = [for (final o in _ordre) o >= place ? o + n : o];
    final rang = ensuite ? _rang + 1 : decale.length;
    _ordre = [...decale.take(rang), for (var i = 0; i < n; i += 1) place + i, ...decale.skip(rang)];
    _fileChangee();
  }

  void _retirer(int rang) {
    final position = _ordre[rang];
    _morceaux = [..._morceaux.take(position), ..._morceaux.skip(position + 1)];
    _ordre = [
      for (final (r, o) in _ordre.indexed)
        if (r != rang) o > position ? o - 1 : o,
    ];
  }

  void _fileChangee() {
    notifyListeners();
    unawaited(_preparerSuivant());
  }

  // ── Arrêt programmé ──────────────────────────────────────────────────

  /// La musique se met en pause dans [d].
  void sleepIn(Duration d) {
    _minuterie?.cancel();
    _arretFinDuMorceau = false;
    _arretA = DateTime.now().add(d);
    _minuterie = Timer(d, () {
      cancelSleep();
      unawaited(pause());
    });
    notifyListeners();
  }

  /// La musique s'arrête à la fin du morceau en cours.
  void sleepAfterTrack() {
    _minuterie?.cancel();
    _arretA = null;
    _arretFinDuMorceau = true;
    notifyListeners();
  }

  void cancelSleep() {
    _minuterie?.cancel();
    _minuterie = null;
    if (_arretA == null && !_arretFinDuMorceau) return;
    _arretA = null;
    _arretFinDuMorceau = false;
    notifyListeners();
  }

  /// Fin d'un morceau où l'inscrit voulait s'arrêter : le suivant attend.
  Future<void> _arreterAvantLeSuivant() async {
    final dernier = _rang + 1 >= _ordre.length;
    if (dernier && !_repeter) return next();
    _rang = dernier ? 0 : _rang + 1;
    _poserEnAttente(Duration.zero);
    cancelSleep();
    await _moteur?.pause();
  }

  // ── Reprise ──────────────────────────────────────────────────────────

  /// Remet la file d'avant, en pause : rien ne se télécharge ni ne joue avant
  /// « Lecture ». Sans effet si une file est déjà en cours.
  void restore({
    required List<SafeboxFile> tracks,
    required List<int> order,
    required int rank,
    Duration position = Duration.zero,
    bool shuffle = false,
    bool repeat = false,
    String? title,
  }) {
    if (active || tracks.isEmpty || rank < 0 || rank >= order.length) return;
    // Un ordre abîmé ne doit pas faire tomber le lecteur.
    if (order.length != tracks.length || order.toSet().length != order.length) return;
    if (order.any((o) => o < 0 || o >= tracks.length)) return;
    _morceaux = tracks;
    _ordre = order;
    _rang = rank;
    _aleatoire = shuffle;
    _repeter = repeat;
    _titreListe = title;
    _poserEnAttente(position);
  }

  void _poserEnAttente(Duration position) {
    _aOuvrir = true;
    _joue = false;
    _erreur = null;
    _saute = null;
    _position = position;
    final ms = current!.meta?.durationMs;
    _duree = ms == null ? null : Duration(milliseconds: ms);
    notifyListeners();
  }

  /// Arrête la lecture et vide la file (le mini-lecteur disparaît).
  Future<void> stop() async {
    _ticket += 1;
    cancelSleep();
    await _moteur?.stop();
    final a = _adresse;
    _adresse = null;
    if (a != null) release?.call(a);
    _morceaux = const [];
    _ordre = const [];
    _rang = 0;
    _aOuvrir = false;
    _joue = false;
    _charge = false;
    _erreur = null;
    _saute = null;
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
    if (_volume != 1) unawaited(m.setVolume(_volume));
    // Pendant qu'un morceau se prépare, ce que dit le moteur concerne encore
    // celui d'avant.
    _ecoutePosition = m.positions.listen((p) {
      if (_charge || _aOuvrir) return;
      _position = p;
      notifyListeners();
    });
    _ecouteDuree = m.durations.listen((d) {
      if (_charge || _aOuvrir || d <= Duration.zero || d == _duree) return;
      _duree = d;
      notifyListeners();
    });
    _ecouteFin = m.completed.listen((_) {
      if (_charge || _aOuvrir) return;
      unawaited(_arretFinDuMorceau ? _arreterAvantLeSuivant() : next());
    });
    _ecouteLecture = m.playingChanges.listen((joue) {
      if (_charge || _aOuvrir || _erreur != null || !active || joue == _joue) return;
      _joue = joue;
      notifyListeners();
    });
    return _moteur = m;
  }

  /// Joue le morceau du rang, à partir de [depuis] ; [apresEchec] : celui
  /// d'avant était illisible.
  Future<void> _jouerRang({bool apresEchec = false, Duration depuis = Duration.zero}) async {
    final ticket = ++_ticket;
    final f = current!;
    final m = _demarrerMoteur();
    if (!apresEchec) {
      _saute = null;
      _sautes = 0;
    }
    _charge = true;
    _aOuvrir = false;
    _erreur = null;
    _pauseVoulue = false;
    _position = depuis;
    _duree = f.meta?.durationMs == null ? null : Duration(milliseconds: f.meta!.durationMs!);
    notifyListeners();
    try {
      // L'ancien morceau se tait pendant que le nouveau se prépare.
      await m.pause();
      final adresse = await source(f);
      if (ticket != _ticket) {
        release?.call(adresse);
        return;
      }
      final ancienne = _adresse;
      _adresse = adresse;
      final Duration? d;
      try {
        d = await m.open(adresse);
      } finally {
        if (ancienne != null && ancienne != adresse) release?.call(ancienne);
      }
      if (ticket != _ticket) return;
      _duree = d ?? _duree;
      if (depuis > Duration.zero) {
        await m.seek(depuis);
        if (ticket != _ticket) return;
      }
      if (!_pauseVoulue) await m.play();
      if (ticket != _ticket) return;
      _joue = !_pauseVoulue;
      _sautes = 0;
    } catch (e) {
      if (ticket != _ticket) return;
      debugPrint('[Coffre] lecture de ${f.name} impossible : $e');
      final suivant = _rang + 1 < _ordre.length ? _rang + 1 : (_repeter ? 0 : null);
      // Jamais plus d'un tour de liste : tout peut être illisible.
      if (SafeboxPlayFailure.of(e) == SafeboxPlayFailure.track && suivant != null && _sautes + 1 < _ordre.length) {
        _saute = f;
        _sautes += 1;
        _rang = suivant;
        return _jouerRang(apresEchec: true);
      }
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
    final suivant = _rang + 1 < _ordre.length ? _morceaux[_ordre[_rang + 1]] : null;
    // Une file qui attend « Lecture » ne télécharge rien.
    if (suivant == null || _aOuvrir) return;
    try {
      await (prepare ?? source)(suivant);
    } catch (_) {
      // Il sera retenté à son tour.
    }
  }

  @override
  void dispose() {
    _ecoutePosition?.cancel();
    _ecouteDuree?.cancel();
    _ecouteFin?.cancel();
    _ecouteLecture?.cancel();
    _minuterie?.cancel();
    unawaited(_moteur?.dispose());
    super.dispose();
  }
}
