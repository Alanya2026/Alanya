import 'dart:async';
import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desktop_api.dart';
import 'music_backend.dart';
import 'exporter.dart';
import 'importer.dart';
import 'pc_backup.dart';
import 'stream_server.dart';
import 'photo_preview.dart';

/// L'état du coffre pour les écrans : espace, dossiers racines, albums
/// récents, aperçus, fichiers ouverts et enregistrés, envois.
class Vault extends ChangeNotifier {
  Vault(this.api,
      {Future<Directory> Function()? baseDir,
      SafeboxJobStore? jobStore,
      SafeboxBackupStore? backupStore,
      SafeboxAudioBackend Function()? audioBackend})
      : _baseDir = baseDir ?? safeboxLocalDir,
        _moteurAudio = audioBackend ?? MediaKitBackend.new,
        _magasin = _MagasinFerme(jobStore ?? PrefsSafeboxJobStore()),
        previews = SafeboxPreviewCache(transport: ApiSafeboxDownloadTransport(api), baseDir: baseDir),
        downloads = SafeboxDownloadManager(transport: ApiSafeboxDownloadTransport(api), baseDir: baseDir) {
    exporter = Exporter(api: api, downloads: downloads, fetch: fetchFile);
    uploads = SafeboxUploadManager(transport: ApiSafeboxTransport(api), store: _magasin);
    importer = Importer(
      api: api,
      enqueue: uploads.enqueue,
      workDir: () async => Directory('${(await _baseDir()).path}${Platform.pathSeparator}work'),
      photoPreview: makePhotoPreview,
    );
    pcBackup = PcBackup(
      api: _ApiSauvegarde(api),
      enqueue: _envoyerSauvegarde,
      freeSpace: _espaceLibre,
      limits: () => _overview?.limits,
      jobAlive: (id) async => uploads.jobs.any((j) => j.id == id && _enRoute(j)),
      discardJob: uploads.cancel,
      refreshOverview: refresh,
      store: backupStore,
      calls: api,
      albumsRoot: () => _overview?.rootIds[SafeboxRoot.albums],
    );
    unawaited(_relireVolume());
    _repriseMusique;
    _fin = uploads.completed.listen(_arrive);
    _finSauvegarde = uploads.completedJobs.listen((e) {
      final cle = e.job.backupKey;
      if (cle != null) unawaited(pcBackup.markSaved(cle));
    });
    unawaited(pcBackup.start());
    // Les fichiers ouverts dans la visionneuse : ramenés sous la limite au
    // démarrage, puis un peu après chaque téléchargement.
    downloads.addListener(_trierBientot);
    unawaited(trimKept());
    // Les envois gardés d'une session précédente repartent ; ceux qui
    // attendaient le réseau sont relancés de temps en temps.
    unawaited(uploads.resumeAll());
    _relance = Timer.periodic(const Duration(minutes: 1), (_) {
      if (uploads.jobs.any((j) => j.state == SafeboxUploadState.waitingNetwork)) unawaited(uploads.resumeAll());
    });
  }

  final DesktopApi api;
  final Future<Directory> Function() _baseDir;
  final SafeboxPreviewCache previews;

  /// Les fichiers ouverts dans la visionneuse : copies en clair gardées dans
  /// le dossier de l'application, jusqu'à « Vider » ou la déconnexion.
  final SafeboxDownloadManager downloads;
  late final Exporter exporter;

  /// Vidéos et audios lus en continu dans la visionneuse.
  late final VaultStreamServer streams = VaultStreamServer(api);

  /// Les envois vers le coffre (paquet commun, comme le téléphone).
  late final SafeboxUploadManager uploads;
  late final Importer importer;

  /// La sauvegarde des dossiers du PC (D6).
  late final PcBackup pcBackup;
  late final StreamSubscription<({SafeboxUploadJob job, SafeboxFile file})> _finSauvegarde;

  static bool _enRoute(SafeboxUploadJob j) =>
      j.state != SafeboxUploadState.failed && j.state != SafeboxUploadState.completed;

  /// Place libre du coffre, envois en cours déduits ; null si inconnue.
  Future<int?> _espaceLibre() async {
    final q = _overview?.quota;
    if (q == null) return null;
    final enRoute = uploads.jobs.where(_enRoute).fold<int>(0, (s, j) => s + (j.storedSize - j.sentBytes).clamp(0, 1 << 62));
    return (q.quotaBytes - q.usedBytes - enRoute).clamp(0, 1 << 62);
  }

  /// Un fichier de la sauvegarde du PC part dans la racine de son type.
  Future<String?> _envoyerSauvegarde(SafeboxBackupUpload u) async {
    // L'ordinateur ne compresse pas : ce que le moteur voudrait en HD (vidéo
    // plus lourde que la limite) attend.
    if (u.quality != SafeboxQuality.original) return null;
    final o = _overview;
    final dossier = o?.rootIds[u.item.family.root];
    if (o == null || dossier == null) return null;
    try {
      return await importer.enqueueFile(
        path: u.file.path,
        name: u.item.name,
        family: u.item.family,
        folderId: dossier,
        limits: o.limits,
        source: u.item.folder,
        fp: u.fp,
        backupKey: u.item.key,
      );
    } catch (e) {
      debugPrint('[Sauvegarde PC] ${u.item.name} non confié : $e');
      return null;
    }
  }
  final _MagasinFerme _magasin;
  late final StreamSubscription<SafeboxFile> _fin;
  late final Timer _relance;
  Timer? _rafraichir;

  final StreamController<int> _changes = StreamController<int>.broadcast();

  /// Un dossier a reçu des fichiers (envoi terminé, ajout sans copie) : son
  /// écran se recharge.
  Stream<int> get folderChanges => _changes.stream;

  void folderChanged(int folderId) {
    if (!_changes.isClosed) _changes.add(folderId);
    _rafraichirBientot();
  }

  void _arrive(SafeboxFile f) => folderChanged(f.folderId);

  /// L'espace utilisé change : un seul rafraîchissement pour une rafale.
  void _rafraichirBientot() {
    _rafraichir?.cancel();
    _rafraichir = Timer(const Duration(seconds: 2), refresh);
  }

  SafeboxOverview? _overview;
  List<SafeboxRecentAlbum> _albums = const [];
  Object? _error;
  bool _loading = false;

  SafeboxOverview? get overview => _overview;

  // ── Mon abonnement (22/12/2026) ──
  SafeboxPlans? _plans;
  DateTime? _plansLus;

  /// Mon offre et les offres en vente, dernière lecture.
  SafeboxPlans? get plans => _plans;

  /// Relit « Mon abonnement ».
  Future<SafeboxPlans> refreshPlans() async {
    final p = await api.fetchSafeboxPlans();
    _plans = p;
    _plansLus = DateTime.now();
    notifyListeners();
    return p;
  }

  /// Avec la vue du coffre, au plus une fois par heure : le rappel des 7
  /// derniers jours sur l'accueil. Un ancien serveur : rien.
  Future<void> _offreSiAncienne() async {
    final lu = _plansLus;
    if (lu != null && DateTime.now().difference(lu) < const Duration(hours: 1)) return;
    try {
      await refreshPlans();
    } catch (_) {
      _plansLus = DateTime.now();
    }
  }

  /// Le code PIN du coffre a été retiré ailleurs (21/12/2026) : à dire, puis
  /// remettre à faux.
  bool pinRemovedNotice = false;
  List<SafeboxRecentAlbum> get recentAlbums => _albums;
  Object? get error => _error;
  bool get loading => _loading;

  int? rootId(SafeboxRoot r) => _overview?.rootIds[r];

  Future<void>? _lecture;

  /// Relit l'espace et les racines ; pendant une lecture, rend celle-ci.
  Future<void> refresh() => _lecture ??= _relire().whenComplete(() => _lecture = null);

  Future<void> _relire() async {
    _loading = true;
    notifyListeners();
    try {
      final o = await api.fetchSafebox();
      _overview = o;
      _error = null;
      // Un code PIN connu de cet ordinateur a disparu sans y avoir été retiré.
      if (await SafeboxPinWatch.removedSinceLastSeen(o.pinEnabled)) pinRemovedNotice = true;
      try {
        _albums = await api.fetchSafeboxRecentAlbums(limit: 4);
      } catch (_) {
        _albums = const [];
      }
      unawaited(_offreSiAncienne());
    } catch (e) {
      _error = e;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<SafeboxFolderPage> folder(int id, {int? cursor}) => api.fetchSafeboxFolder(id, cursor: cursor);

  /// Tous les fichiers d'un dossier et de ses sous-dossiers (« Tout lire »).
  Future<List<SafeboxFile>> filesUnder(int id) async {
    final tous = <SafeboxFile>[];
    final sous = <int>[];
    int? suite;
    do {
      final p = await folder(id, cursor: suite);
      tous.addAll(p.files);
      if (suite == null) sous.addAll(p.folders.map((d) => d.id));
      suite = p.nextCursor;
    } while (suite != null);
    for (final s in sous) {
      tous.addAll(await filesUnder(s));
    }
    return tous;
  }

  // ── Reçus (28/12/2026) ──

  /// Le dossier Reçus existe (serveur à jour, migration 133).
  bool get hasReceived => rootId(SafeboxRoot.recus) != null;

  /// Ce que l'on a gardé et qui n'est que de la musique : ces dossiers se
  /// jouent, leurs sous-dossiers aussi.
  final Set<int> musicFolders = {};

  /// Les types de fichiers d'un dossier, sous-dossiers compris.
  Future<Set<SafeboxFamily>> familiesIn(SafeboxFolder d) async {
    final connus = d.summary?.families.keys;
    if (connus != null) return connus.toSet();
    final seul = d.root.family;
    return seul != null ? {seul} : {for (final f in await filesUnder(d.id)) f.family};
  }

  /// Les éléments d'envois reçus vus dans cette session : un fichier reçu,
  /// pas encore gardé, a un identifiant négatif.
  final Map<int, SafeboxShareItem> _recus = {};

  /// Tous les éléments d'un envoi, dans l'ordre de l'expéditeur.
  Future<List<SafeboxShareItem>> shareItems(int shareId) async {
    final tous = <SafeboxShareItem>[];
    int? suite;
    do {
      final p = await api.fetchSafeboxShareItems(shareId, cursor: suite);
      tous.addAll(p.items);
      suite = p.nextCursor;
    } while (suite != null);
    for (final e in tous) {
      _recus[e.localId] = e;
    }
    return tous;
  }

  /// Le fichier en clair, de mon coffre ou d'un envoi reçu.
  Future<File> fetchFile(SafeboxFile f) {
    final e = _recus[f.id];
    return e == null ? downloads.fetch(f) : downloads.fetchShareItem(e);
  }

  /// Son adresse pour le lire en continu.
  Future<Uri> openStream(SafeboxFile f) {
    final e = _recus[f.id];
    return streams.open(f, plan: e == null ? null : () => api.fetchSafeboxShareDownload(e.shareId, itemId: e.id));
  }

  /// Au-delà, un audio (un long enregistrement) se lit en continu, sans
  /// attendre tout le fichier. En deçà, il est gardé sur l'ordinateur : pas de
  /// coupure sur une ligne lente, et le réécouter ne compte pas dans la limite
  /// du mois (28/12/2026).
  static const int kMusicKeptMaxBytes = 32 << 20;

  Future<String> _adresseMusique(SafeboxFile f) async {
    final garde = await downloads.cached(f);
    if (garde != null) return garde.path;
    if (f.plainBytes > kMusicKeptMaxBytes) return (await openStream(f)).toString();
    return (await fetchFile(f)).path;
  }

  static const _cleVolume = 'coffre_music_volume';

  Future<void> setMusicVolume(double v) async {
    await music.setVolume(v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_cleVolume, music.volume);
  }

  Future<void> _relireVolume() async {
    try {
      final v = (await SharedPreferences.getInstance()).getDouble(_cleVolume);
      // Muet au dernier arrêt : on ne repart pas sans son.
      if (v != null && v > 0 && !_magasin.closed) await music.setVolume(v);
    } catch (e) {
      debugPrint('[Coffre] volume non relu : $e');
    }
  }

  /// Le lecteur de musique (lot 4).
  final SafeboxAudioBackend Function() _moteurAudio;

  late final SafeboxMusicPlayer music = SafeboxMusicPlayer(
    source: _adresseMusique,
    release: (a) {
      if (a.startsWith('http://127.0.0.1')) streams.release(Uri.parse(a));
    },
    prepare: (f) async {
      if (f.plainBytes <= kMusicKeptMaxBytes) await fetchFile(f);
    },
    backend: _moteurAudio,
  );

  /// La file et la position d'avant, retrouvées au prochain démarrage.
  late final SafeboxMusicMemory _repriseMusique = SafeboxMusicMemory(
    player: music,
    receivedItem: (id) => _recus[id],
    rememberItem: (e) => _recus.putIfAbsent(e.localId, () => e),
    baseDir: _baseDir,
  );

  /// Coffre ouvert (code donné s'il y en a un) : la musique d'avant, en pause.
  Future<void> restoreMusic() => _repriseMusique.restore();

  /// Le commentaire d'un fichier change (le serveur rend le nouveau).
  Future<SafeboxNote?> setNoteText(int fileId, String? text) => api.setSafeboxNoteText(fileId, text);

  /// L'audio d'un commentaire, déchiffré dans le dossier de l'application.
  Future<File> noteAudioFile(int fileId, SafeboxNoteAudio audio) async {
    final f = File('${(await _baseDir()).path}/notes/$fileId-${audio.plainBytes}.m4a');
    if (await f.exists() && await f.length() == audio.plainBytes) return f;
    final clair = await api.fetchSafeboxNoteAudio(audio);
    await f.parent.create(recursive: true);
    await f.writeAsBytes(clair, flush: true);
    return f;
  }

  Iterable<Directory> _gardes(Directory base) =>
      [Directory('${base.path}/files'), Directory('${base.path}/shares'), Directory('${base.path}/notes')];

  /// Au-delà, les fichiers gardés pour la visionneuse les moins récents sont
  /// effacés (ils se retéléchargent au besoin) : un disque presque plein ne
  /// doit pas se remplir de copies oubliées (14/11/2026).
  static const int kKeptMaxBytes = 1 << 30;

  Timer? _triTimer;
  Future<void>? _tri;

  void _trierBientot() {
    _triTimer ??= Timer(const Duration(seconds: 20), () {
      _triTimer = null;
      unawaited(trimKept());
    });
  }

  /// Ramène les fichiers gardés sous [maxBytes] (aux trois quarts, pour ne
  /// pas recommencer à chaque ouverture), les plus anciens d'abord. Un
  /// téléchargement en cours (fichier .part) n'est jamais touché.
  Future<void> trimKept({int maxBytes = kKeptMaxBytes}) => _tri ??= _trierGardes(maxBytes).whenComplete(() => _tri = null);

  Future<void> _trierGardes(int maxBytes) async {
    try {
      final base = (await _baseDir()).path;
      final dossiers = [
        for (final nom in const ['files', 'shares'])
          if (Directory('$base${Platform.pathSeparator}$nom') case final d when await d.exists())
            await for (final e in d.list()) (e, recu: nom == 'shares'),
      ];
      final gardes = <({int id, int octets, DateTime quand})>[];
      var total = 0;
      for (final (e, :recu) in dossiers) {
        final numero = int.tryParse(e.uri.pathSegments.where((x) => x.isNotEmpty).last);
        if (e is! Directory || numero == null) continue;
        // Un fichier reçu a un identifiant négatif.
        final id = recu ? -numero : numero;
        var octets = 0;
        var quand = DateTime.fromMillisecondsSinceEpoch(0);
        var enCours = false;
        await for (final f in e.list(recursive: true)) {
          if (f is! File) continue;
          if (f.path.endsWith('.part')) enCours = true;
          final st = await f.stat();
          octets += st.size;
          if (st.modified.isAfter(quand)) quand = st.modified;
        }
        total += octets;
        if (!enCours) gardes.add((id: id, octets: octets, quand: quand));
      }
      if (total <= maxBytes) return;
      gardes.sort((a, b) => a.quand.compareTo(b.quand));
      final cible = maxBytes * 3 ~/ 4;
      for (final g in gardes) {
        if (total <= cible) break;
        try {
          await downloads.evict(g.id);
          total -= g.octets;
        } catch (_) {
          // Ouvert ailleurs (Windows) : il restera jusqu'au prochain tri.
        }
      }
    } catch (e) {
      debugPrint('[Coffre] tri des fichiers gardés impossible : $e');
    }
  }

  /// La place prise par les fichiers gardés pour la visionneuse.
  Future<int> keptBytes() async {
    final base = await _baseDir();
    var total = 0;
    for (final d in _gardes(base)) {
      if (!await d.exists()) continue;
      await for (final e in d.list(recursive: true)) {
        if (e is File) total += await e.length();
      }
    }
    return total;
  }

  /// « Vider » : les copies en clair partent ; elles se retéléchargent au besoin.
  Future<void> clearKept() async {
    // Un morceau ouvert ne s'efface pas sous Windows.
    if (music.active) await music.stop();
    final base = await _baseDir();
    for (final d in _gardes(base)) {
      if (await d.exists()) await d.delete(recursive: true);
    }
  }

  /// Annule ces envois (la croix d'un envoi, « Tout annuler »). Ceux de la
  /// sauvegarde ne repartent plus d'eux-mêmes (07/12/2026) : notés avant
  /// l'annulation, sinon un passage entre les deux les relancerait.
  Future<void> cancelUploads(Iterable<String> jobIds) async {
    final ids = jobIds.toSet();
    final cles = [
      for (final j in uploads.jobs)
        if (ids.contains(j.id) && j.backupKey != null) j.backupKey!,
    ];
    if (cles.isNotEmpty) {
      try {
        await pcBackup.markCancelled(cles);
      } catch (e) {
        debugPrint('[Sauvegarde PC] annulation non notée : $e');
      }
    }
    await uploads.cancelMany(ids);
    if (cles.isNotEmpty) await pcBackup.refreshCancelled();
  }

  /// « Tout annuler » : tous les envois pas encore arrivés dans le coffre.
  Future<void> cancelAllUploads() =>
      cancelUploads([for (final j in uploads.jobs) if (j.state != SafeboxUploadState.completed) j.id]);

  /// Déconnexion : les envois s'arrêtent et la liste gardée sur l'ordinateur
  /// ne se réécrit plus (elle va être effacée).
  Future<void> close() async {
    if (_magasin.closed) return;
    _relance.cancel();
    pcBackup.close();
    await uploads.pauseAll();
    _magasin.closed = true;
    // Le dossier du coffre va être effacé : plus rien ne s'y écrit.
    await music.stop();
    await _repriseMusique.close();
  }

  @override
  void dispose() {
    unawaited(_repriseMusique.close());
    music.dispose();
    _magasin.closed = true;
    _relance.cancel();
    _rafraichir?.cancel();
    _triTimer?.cancel();
    downloads.removeListener(_trierBientot);
    unawaited(_fin.cancel());
    unawaited(_finSauvegarde.cancel());
    pcBackup.dispose();
    unawaited(_changes.close());
    unawaited(uploads.pauseAll());
    importer.dispose();
    exporter.dispose();
    unawaited(streams.close());
    downloads.dispose();
    super.dispose();
  }
}

/// Le magasin des envois, muet une fois le coffre fermé.
class _MagasinFerme implements SafeboxJobStore {
  _MagasinFerme(this._s);
  final SafeboxJobStore _s;
  bool closed = false;

  @override
  Future<List<SafeboxUploadJob>> loadJobs() async => closed ? const [] : _s.loadJobs();
  @override
  Future<void> saveJobs(List<SafeboxUploadJob> jobs) async {
    if (!closed) await _s.saveJobs(jobs);
  }

  @override
  Future<Uint8List?> loadKey(String jobId) async => closed ? null : _s.loadKey(jobId);
  @override
  Future<void> saveKey(String jobId, Uint8List key) async {
    if (!closed) await _s.saveKey(jobId, key);
  }

  @override
  Future<void> deleteKey(String jobId) async {
    if (!closed) await _s.deleteKey(jobId);
  }
}

/// Le serveur vu par la sauvegarde du PC (comme sur le téléphone).
class _ApiSauvegarde implements SafeboxBackupApi {
  _ApiSauvegarde(this._api);
  final DesktopApi _api;

  @override
  Future<Map<String, SafeboxBackupStatus>> check(List<String> fps, {bool link = true}) async {
    final r = await _api.checkSafeboxBackupQuality(fps, link: link);
    return {
      for (final e in r.entries)
        e.key: SafeboxBackupStatus(
          switch (e.value.state) {
            'saved' => SafeboxBackupCheck.saved,
            'elsewhere' => SafeboxBackupCheck.elsewhere,
            'uploading' => SafeboxBackupCheck.uploading,
            'skip' => SafeboxBackupCheck.skip,
            _ => SafeboxBackupCheck.unknown,
          },
          original: e.value.original,
        ),
    };
  }

  @override
  Future<void> skip(List<String> fps) => _api.skipSafeboxBackup(fps);
}
