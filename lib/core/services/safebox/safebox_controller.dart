//  Le coffre-fort côté application : ce que les écrans voient et font.
//
//  Vit au niveau de l'application (MultiProvider de main.dart) : un envoi
//  continue quand l'inscrit quitte l'écran du coffre.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../l10n/app_localizations.dart';
import '../../theme/locale_controller.dart';
import '../local_notification_helper.dart';
import '../image_thumbnail_service.dart';
import '../video_codec_policy.dart';
import '../../utils/safebox_share_payload.dart';
import '../../../talky_api_client.dart';
import '../connectivity_service.dart';
import '../secure_storage_guard.dart';
import 'safebox_phone_cleanup.dart';
import 'safebox_backup_background.dart';
import 'safebox_device_media.dart';
import 'safebox_export.dart';
import 'safebox_foreground.dart';
import 'safebox_media_prep.dart';
import 'safebox_received_files.dart';
import 'safebox_music_notification.dart';
import 'safebox_music_player.dart';
import 'safebox_offline_shares.dart';
import '../../config/textes_canal.dart';

export 'safebox_music_player.dart';

/// Le stockage sécurisé des clés d'envoi en cours, avec les options du
/// téléphone (voir secure_storage_guard.dart).
const FlutterSecureStorage kSafeboxSecureStorage = FlutterSecureStorage(
  aOptions: kSecureStorageAndroidOptions,
  iOptions: kSecureStorageIosOptions,
);

/// Un fichier en préparation (compression, aperçu) avant de partir : montré
/// dans son dossier, pour que l'inscrit ne le relance pas (14/11/2026 : un
/// film de 1 h 30 se compresse en plusieurs dizaines de minutes, et rien ne
/// s'affichait).
class SafeboxPreparation {
  SafeboxPreparation({required this.name, required this.folderId});
  final String name;
  final int folderId;

  /// Avancement de la compression (0 à 1) ; null tant qu'on ne le sait pas.
  double? progress;
}

/// Un fichier choisi par l'inscrit, pas encore préparé.
class SafeboxPick {
  const SafeboxPick({
    required this.path,
    required this.name,
    required this.size,
    this.temporary = false,
    this.phoneMediaId,
  });
  final String path;
  final String name;
  final int size;

  /// Le numéro de l'original dans la galerie d'Android, s'il y est (photo ou
  /// vidéo) : de quoi l'envoyer à la corbeille une fois dans le coffre.
  final String? phoneMediaId;

  /// Une copie faite par l'application pour l'envoi (pas l'original du
  /// téléphone) : effacée une fois envoyée, ou si l'envoi est abandonné.
  final bool temporary;
}

/// Efface les copies faites pour des fichiers finalement pas envoyés.
void forgetSafeboxPickCopies(Iterable<SafeboxPick> picks) {
  for (final p in picks) {
    if (!p.temporary) continue;
    try {
      final f = File(p.path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}

/// Pourquoi un fichier choisi n'est pas parti.
enum SafeboxRejectReason { wrongFamily, tooLarge, empty, unreadable }

class SafeboxRejection {
  const SafeboxRejection(this.pick, this.reason, {this.expectedFamily});
  final SafeboxPick pick;
  final SafeboxRejectReason reason;

  /// Le type du fichier refusé, pour nommer le dossier où il va.
  final SafeboxFamily? expectedFamily;
}

/// Ce que pèserait un lot de fichiers dans chacun des trois formats, pour la
/// feuille « Qualité d'envoi ».
class SafeboxQualityEstimate {
  const SafeboxQualityEstimate({
    required this.totals,
    required this.tooLarge,
    required this.counts,
    required this.compressible,
    required this.hevc,
  });

  /// Poids total du lot dans chaque format.
  final Map<SafeboxQuality, int> totals;

  /// Le premier fichier qui dépasserait la limite d'un fichier dans ce format.
  final Map<SafeboxQuality, ({String name, int bytes})> tooLarge;

  /// Nombre de fichiers par type, pour le sous-titre (« 3 vidéos et 2 photos »).
  final Map<SafeboxFamily, int> counts;

  /// Au moins un fichier du lot se compresse : sinon, pas de question.
  final bool compressible;

  /// Les vidéos partiraient en H.265.
  final bool hevc;

  bool fits(SafeboxQuality q) => !tooLarge.containsKey(q);

  /// Gain par rapport à l'original, en pour cent (0 à 100).
  int gainPercent(SafeboxQuality q) {
    final o = totals[SafeboxQuality.original] ?? 0;
    final t = totals[q] ?? o;
    return o <= 0 ? 0 : ((o - t) * 100 / o).round().clamp(0, 100);
  }

  /// Moins de 20 % de gain : rien qui vaille une perte de qualité, ni une
  /// compression longue (un film de 1 h 30 se compresse presque en temps
  /// réel). 5 % avant le 14/11/2026 : un film de Telegram déjà très léger
  /// proposait « Compressé · −19 % » pour 100 Mo gagnés sur 541.
  bool nothingToGain(SafeboxQuality q) => q != SafeboxQuality.original && gainPercent(q) < 20;
}

class SafeboxController extends ChangeNotifier {
  SafeboxController({
    required TalkyApiClient api,
    SafeboxForeground? foreground,
    Future<void> Function(int level)? quotaAlert,
    @visibleForTesting SafeboxUploadManager? uploadManager,
    @visibleForTesting SafeboxDeviceSource? deviceSource,
    @visibleForTesting SafeboxBackupStore? backupStore,
    @visibleForTesting Future<bool> Function()? charging,
    @visibleForTesting Future<bool> Function()? silentRemoval,
    @visibleForTesting SafeboxMusicPlayer Function(Future<String> Function(SafeboxFile) source)? musicPlayer,
  })  : _api = api,
        _retraitSilencieux = silentRemoval ?? SafeboxSilentRemoval.granted,
        device = deviceSource ?? PhoneSafeboxDeviceSource(),
        _enCharge = charging ?? _batterieEnCharge,
        _premierPlan = foreground ?? SafeboxForeground(),
        _alertes = SafeboxQuotaAlerter(quotaAlert ?? _notifierEspace),
        uploads = uploadManager ??
            SafeboxUploadManager(
              transport: ApiSafeboxTransport(api),
              store: PrefsSafeboxJobStore(secure: kSafeboxSecureStorage),
              unmetered: () => ConnectivityService().currentIsUnmetered,
            ),
        downloads = SafeboxDownloadManager(transport: ApiSafeboxDownloadTransport(api)),
        previews = SafeboxPreviewCache(transport: ApiSafeboxDownloadTransport(api)) {
    music = (musicPlayer ?? (source) => SafeboxMusicPlayer(source: source, backend: JustAudioBackend.new))(
        (f) async => (await _fichierLocal(f)).path);
    music.addListener(_suivreLeMorceau);
    _repriseMusique = musicPlayer != null
        ? null
        : SafeboxMusicMemory(
            player: music,
            receivedItem: receivedItem,
            rememberItem: (e) => _elementsRecus.putIfAbsent(e.localId, () => e),
            owner: () => _compte,
          );
    // Écran éteint : notification et écran verrouillé (Android seulement ;
    // pas dans les tests, où le lecteur est fourni).
    _notificationMusique = musicPlayer != null
        ? null
        : SafeboxMusicNotification(
            player: music,
            texts: () {
              final l10n = resolveL10n();
              return (
                channel: l10n.safeboxMusicChannel,
                labels: [l10n.safeboxMusicPrevious, l10n.safeboxMusicPause, l10n.safeboxMusicPlay, l10n.safeboxMusicNext],
              );
            },
          );
    exports = SafeboxExporter(
      fetch: _fichierLocal,
      cached: downloads.cached,
      evict: downloads.evict,
      progressOf: downloads.progressOf,
    );
    // Les aperçus du téléphone ramenés sous leur plafond, une fois par démarrage.
    unawaited(previews.prune());
    uploads.addListener(notifyListeners);
    uploads.addListener(_suivrePremierPlan);
    // Le progrès d'un téléchargement groupé suit celui du fichier en cours.
    downloads.addListener(exports.refresh);
    downloads.addListener(notifyListeners);
    exports.addListener(notifyListeners);
    _abonnement = uploads.completed.listen((_) => unawaited(refreshOverview()));
    backup = SafeboxBackupEngine(
      device: device,
      api: _ApiSauvegarde(api),
      enqueue: _envoyerSauvegarde,
      freeSpace: _espaceLibre,
      maxFileBytes: () => _overview?.limits.maxFileBytes ?? (1 << 30),
      charging: _enCharge,
      jobAlive: _envoiEnRoute,
      discardJob: _abandonnerEnvoi,
      // Un film d'un dossier de documents est une vidéo (07/12/2026).
      classify: familyOf,
      store: backupStore,
    );
    _abonnementPartages = uploads.completedJobs.listen((e) {
      final cle = e.job.backupKey;
      if (cle != null) unawaited(backup.markSaved(cle));
      final original = e.job.phoneMediaId;
      if (original != null) {
        unawaited(SafeboxPhoneTrash.add(original).then((_) {
          _corbeilleTelephoneAVider = true;
          notifyListeners();
        }));
      }
      final conv = e.job.shareConversationId;
      if (conv == null) return;
      final groupe = e.job.shareGroup;
      final noSave = e.job.shareNoSave;
      unawaited(groupe == null
          ? _partagerApresEnvoi(e.file, conv, noSave: noSave)
          : _ajouterAuGroupe(groupe, e.file, conv, noSave: noSave));
    });
    uploads.addListener(_surveillerGroupes);
    backup.progress.addListener(notifyListeners);
    backup.progress.addListener(_suivrePremierPlan);
  }

  late final StreamSubscription<({SafeboxUploadJob job, SafeboxFile file})> _abonnementPartages;

  // ── Après un ajout : retirer l'original du téléphone (07/11/2026) ────────

  /// Une photo ou une vidéo de la galerie : elle peut quitter le téléphone.
  bool phoneTrashable(SafeboxPick pick) {
    if (pick.phoneMediaId == null) return false;
    final f = familyOf(pick.name);
    return f == SafeboxFamily.photos || f == SafeboxFamily.videos;
  }

  bool _corbeilleTelephoneAVider = false;
  bool _corbeilleEnCours = false;

  /// Un original vient d'arriver dans le coffre, et plus rien de ce qui doit
  /// quitter le téléphone n'est en route : l'accueil peut vider la liste.
  bool get phoneTrashReady =>
      _corbeilleTelephoneAVider &&
      !_corbeilleEnCours &&
      !uploads.jobs.any((j) =>
          j.phoneMediaId != null && j.state != SafeboxUploadState.completed && j.state != SafeboxUploadState.failed);

  /// Envoie à la corbeille du téléphone les originaux arrivés dans le coffre,
  /// en un lot (une seule confirmation d'Android). Rend le nombre retiré, ou
  /// null s'il n'y avait rien à faire. Refusés dans la confirmation : oubliés.
  Future<int?> emptyPhoneTrash() async {
    if (_corbeilleEnCours) return null;
    _corbeilleEnCours = true;
    _corbeilleTelephoneAVider = false;
    try {
      final ids = await SafeboxPhoneTrash.pending();
      if (ids.isEmpty) return null;
      final retires = await device.trashMedia(ids);
      await SafeboxPhoneTrash.forget(ids);
      return retires.length;
    } finally {
      _corbeilleEnCours = false;
    }
  }

  final SafeboxForeground _premierPlan;

  /// Service de premier plan tant qu'un envoi tourne ou attend son tour ; la
  /// notification montre l'avancement de l'ensemble.
  void _suivrePremierPlan() {
    final actifs = uploads.jobs
        .where((j) => j.state == SafeboxUploadState.running || j.state == SafeboxUploadState.queued)
        .toList();
    final p = backup.progress.value;
    // La sauvegarde prépare des fichiers neufs (lecture, empreinte,
    // compression) : déjà de quoi le dire, avant le premier envoi (11/11/2026).
    // Pas pendant la simple recherche, rapide et refaite toutes les 30 min.
    final prepare = p != null && p.analysing;
    if (actifs.isEmpty && !prepare) {
      unawaited(_premierPlan.stop());
      return;
    }
    final l10n = resolveL10n();
    // Seule la sauvegarde travaille : son avancement sur tous les fichiers
    // retenus, qui ne recule pas quand un nouveau lot arrive (11/11/2026).
    final fraction = backupFraction;
    if (p != null && fraction != null && actifs.every((j) => j.backupKey != null)) {
      final pct = (fraction * 100).floor().clamp(0, 100);
      unawaited(_premierPlan.show(
        channelName: l10n.safeboxNotifChannel,
        title: l10n.safeboxBackupTitle,
        text: actifs.isEmpty
            ? l10n.safeboxBackupAnalysing(p.checked, p.toCheck)
            : l10n.safeboxBackupNotifText(p.done, p.total, pct),
        percent: pct,
      ));
      return;
    }
    if (actifs.isEmpty) {
      unawaited(_premierPlan.stop());
      return;
    }
    final total = actifs.fold<int>(0, (s, j) => s + j.storedSize);
    final envoye = actifs.fold<int>(0, (s, j) => s + j.sentBytes);
    final pct = total <= 0 ? 0 : (envoye * 100 ~/ total).clamp(0, 100);
    unawaited(_premierPlan.show(
      channelName: l10n.safeboxNotifChannel,
      title: l10n.safeboxTransfersCount(actifs.length),
      text: l10n.safeboxUploadRunning(pct),
      percent: pct,
    ));
  }

  final TalkyApiClient _api;
  final SafeboxUploadManager uploads;
  final SafeboxDownloadManager downloads;

  /// Téléchargements groupés vers la galerie ou un ZIP (lot 8).
  late final SafeboxExporter exports;
  final SafeboxPreviewCache previews;

  /// Le lecteur de musique (lot 4) : une seule file pour tout le coffre.
  late final SafeboxMusicPlayer music;

  /// La file et la position d'avant, retrouvées au prochain démarrage (pas
  /// dans les tests, où le lecteur est fourni).
  SafeboxMusicMemory? _repriseMusique;

  /// À l'ouverture du coffre (déverrouillé) : la musique d'avant, en pause.
  Future<void> restoreMusic() async => _repriseMusique?.restore();

  int? _compte;

  /// Le compte connecté (null : aucun). Sa musique et l'état de son coffre
  /// ne passent pas au suivant.
  set account(int? id) {
    if (_compte != null && id != _compte) {
      _overview = null;
      unawaited(forgetMusic());
    }
    _compte = id;
    if (id != null) unawaited(offline.claim(id));
  }

  /// Le compte se déconnecte : sa musique s'arrête et s'oublie.
  Future<void> forgetMusic() async {
    await music.stop();
    await _repriseMusique?.clear();
  }

  /// Déconnexion voulue : ce que l'on a copié ici des envois reçus s'efface
  /// aussi (jamais Téléchargements).
  Future<void> forgetReceivedCopies() async {
    await forgetMusic();
    await offline.forget();
  }

  /// L'élément reçu derrière un morceau pas encore gardé.
  SafeboxShareItem? receivedItem(int localId) => _elementsRecus[localId];
  SafeboxMusicNotification? _notificationMusique;

  /// Fichiers reçus, enregistrés dans Téléchargements/Alanya.
  final SafeboxReceivedFiles received = SafeboxReceivedFiles();
  late final StreamSubscription<SafeboxFile> _abonnement;

  SafeboxOverview? _overview;
  Object? _overviewError;
  bool _demarre = false;

  SafeboxOverview? get overview => _overview;

  /// Coffre en lecture seule (lot 4 du serveur, 31/12/2026) : rien ne s'y
  /// ajoute plus tant qu'aucun abonnement ne court. Les écrans le disent avant
  /// d'essayer (safeboxPeutAjouter), la sauvegarde automatique s'arrête.
  bool get readOnly => _overview?.readOnly ?? false;

  /// « Ma consommation » (21/12/2026) : le mois [period] (« AAAA-MM »), ou le
  /// mois en cours.
  Future<SafeboxUsage> fetchUsage({String? period}) => _api.fetchSafeboxUsage(period: period);

  // ── Mon abonnement (22/12/2026) ──────────────────────────────────────

  SafeboxPlans? _plans;
  DateTime? _plansLus;

  /// Mon offre et les offres en vente, dernière lecture.
  SafeboxPlans? get plans => _plans;

  /// Relit « Mon abonnement ».
  Future<SafeboxPlans> refreshPlans() async {
    final p = await _api.fetchSafeboxPlans();
    _plans = p;
    _plansLus = DateTime.now();
    notifyListeners();
    return p;
  }

  /// Avec la vue du coffre : au plus une fois par heure (le rappel « se
  /// termine dans 5 jours » de l'accueil). Un ancien serveur : rien.
  Future<void> _rafraichirOffreSiAncienne() async {
    final lu = _plansLus;
    if (lu != null && DateTime.now().difference(lu) < const Duration(hours: 1)) return;
    try {
      await refreshPlans();
    } catch (e) {
      _plansLus = DateTime.now();
      debugPrint('[Coffre] Mon abonnement indisponible : $e');
    }
  }

  // ── Code PIN (21/12/2026) ─────────────────────────────────────────────
  // Le jeton de déverrouillage vit dans `safeboxUnlock` (paquet commun).

  /// Un code PIN protège ce coffre (lu dans la vue d'ensemble).
  bool get pinEnabled => _overview?.pinEnabled ?? false;

  /// Le coffre est-il ouvert sur cet appareil ?
  bool get unlocked => !pinEnabled || safeboxUnlock.valid;

  Future<SafeboxPinStatus> pinStatus() => _api.fetchSafeboxPin();

  Future<void> enablePin(String pin) async {
    await _api.enableSafeboxPin(pin);
    await refreshOverview();
  }

  Future<void> unlockPin(String pin) => _api.unlockSafeboxPin(pin);

  /// Prolonge le déverrouillage tant qu'un écran du coffre est ouvert.
  Future<void> renewPin() async {
    if (!pinEnabled || !safeboxUnlock.valid) return;
    try {
      await _api.renewSafeboxPin();
    } catch (_) {
      // Réseau coupé : le jeton tient encore quelques minutes.
    }
  }

  Future<void> changePin(String oldPin, String newPin) => _api.changeSafeboxPin(oldPin, newPin);

  Future<void> disablePin(String pin) async {
    await _api.disableSafeboxPin(pin);
    await refreshOverview();
  }

  /// Envoie un code par e-mail ; rend l'adresse masquée.
  Future<String?> forgotPin() => _api.forgotSafeboxPin();

  Future<void> resetPin(String code, String newPin) => _api.resetSafeboxPin(code, newPin);

  /// « Je n'ai plus accès à mon e-mail » : demande d'aide à l'administrateur.
  Future<SafeboxPinHelp> requestPinHelp({String? message}) => _api.requestSafeboxPinHelp(message: message);

  /// « Ce n'est pas moi » : annuler la demande d'aide.
  Future<void> cancelPinHelp() => _api.cancelSafeboxPinHelp();

  bool _pinRetire = false;

  /// Vrai une fois si le code PIN a été retiré ailleurs qu'ici (à dire à l'inscrit).
  bool takePinRemovedNotice() {
    final r = _pinRetire;
    _pinRetire = false;
    return r;
  }
  Object? get overviewError => _overviewError;
  TalkyApiClient get api => _api;

  /// À l'ouverture du coffre : reprend les envois laissés en plan.
  void ensureStarted() {
    if (_demarre) return;
    _demarre = true;
    // L'application ouverte envoie ; la tâche de fond s'efface (lot 10).
    _battement = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(SafeboxRunLock.beat(SafeboxRunLock.app));
    });
    unawaited(() async {
      await SafeboxRunLock.beat(SafeboxRunLock.app);
      // Un passage de fond en cours rend la main : il arrête ses envois et
      // sa préparation (le fichier en cours de compression finit), puis se
      // retire. On attend qu'il l'ait fait (15/12/2026) : avant, au bout de
      // 60 s on reprenait quand même, et les deux envoyaient les mêmes
      // fichiers, chacun arrivant deux fois au coffre. 15 minutes au plus,
      // le temps d'une longue compression ; un passage tué par Android ne
      // compte plus au bout de 2 minutes.
      for (var i = 0; i < 300 && await SafeboxRunLock.held(SafeboxRunLock.background); i += 1) {
        await Future<void>.delayed(const Duration(seconds: 3));
      }
      await uploads.reload();
      unawaited(uploads.resumeAll());
      // Déjà en Wi-Fi à l'ouverture : Android ne signale que les changements.
      if (await _surWifi()) unawaited(uploads.resumeWaitingWifi());
      unawaited(_lireGroupes().then((_) => _verifierGroupes()));
      // Sauvegarde automatique : un passage au démarrage, au retour du Wi-Fi,
      // et toutes les 30 minutes tant que l'application est ouverte.
      await loadBackupSettings();
      unawaited(scheduleSafeboxBackgroundBackup(_reglages));
      unawaited(runBackup());
    }());
    _reseau = Connectivity().onConnectivityChanged.listen((r) {
      if (r.any((x) => x == ConnectivityResult.wifi || x == ConnectivityResult.ethernet)) {
        unawaited(uploads.resumeWaitingWifi());
        unawaited(runBackup());
      }
    }, onError: (Object e) => debugPrint('[Sauvegarde] réseau illisible : $e'));
    _minuterie = Timer.periodic(const Duration(minutes: 30), (_) => unawaited(runBackup()));
    // Branché pendant que l'application est ouverte : ce qui attendait la
    // charge pour être compressé part tout de suite (07/12/2026), sans
    // attendre le passage suivant.
    if (!kIsWeb && Platform.isAndroid) {
      _batterie = Battery().onBatteryStateChanged.listen((e) {
        final branche = e == BatteryState.charging || e == BatteryState.full;
        if (branche && _branche == false && _reglages.chargingOnly && (_dernierPassage?.waitingCharge ?? 0) > 0) {
          unawaited(runBackup());
        }
        _branche = branche;
      }, onError: (Object e) => debugPrint('[Sauvegarde] état de la batterie illisible : $e'));
      // L'application passe en arrière-plan pendant des envois : un relais
      // les reprend si elle est fermée ensuite ; retiré à son retour
      // (07/12/2026, retours d'un testeur).
      _cycle = AppLifecycleListener(
        onHide: () {
          if (_envoisEnRoute) unawaited(scheduleSafeboxRelay(_reglages));
        },
        onShow: () => unawaited(cancelSafeboxRelay()),
      );
    }
  }

  StreamSubscription<BatteryState>? _batterie;
  bool? _branche;
  AppLifecycleListener? _cycle;

  /// Des envois en route (pas ceux en pause, que l'inscrit a arrêtés).
  bool get _envoisEnRoute => uploads.jobs.any((j) =>
      j.state == SafeboxUploadState.queued ||
      j.state == SafeboxUploadState.running ||
      j.state == SafeboxUploadState.waitingNetwork ||
      j.state == SafeboxUploadState.waitingWifi);

  static Future<bool> _surWifi() async {
    try {
      return await ConnectivityService().currentIsUnmetered;
    } catch (_) {
      return false;
    }
  }

  StreamSubscription<List<ConnectivityResult>>? _reseau;
  Timer? _minuterie;
  Timer? _battement;

  /// Le réseau revient : les envois qui l'attendaient repartent.
  void onNetworkBack() {
    if (!_demarre) return;
    unawaited(uploads.resumeAll());
    unawaited(() async {
      if (await _surWifi()) await uploads.resumeWaitingWifi();
    }());
    unawaited(runBackup());
  }

  Future<SafeboxOverview?> refreshOverview() async {
    try {
      _overview = await _api.fetchSafebox();
      _overviewError = null;
      // Un code PIN connu de cet appareil a disparu sans y avoir été retiré.
      if (await SafeboxPinWatch.removedSinceLastSeen(_overview!.pinEnabled)) _pinRetire = true;
    } catch (e) {
      _overviewError = e;
    }
    notifyListeners();
    final vue = _overview;
    if (vue != null) {
      unawaited(_alertes.check(vue.quota));
      unawaited(_rafraichirOffreSiAncienne());
    }
    return _overview;
  }

  // ── Alertes d'espace ─────────────────────────────────────────────────────

  final SafeboxQuotaAlerter _alertes;

  static Future<void> _notifierEspace(int niveau) async {
    final l10n = resolveL10n();
    final titre = switch (niveau) {
      100 => l10n.safeboxAlert100Title,
      95 => l10n.safeboxAlert95Title,
      _ => l10n.safeboxAlert80Title,
    };
    try {
      // Le même type remplace la notification précédente : une seule à la fois.
      // Un appui ouvre « Libérer de l'espace » (home_screen.dart).
      await LocalNotificationHelper.showGenericNotification(
        const {'type': 'safebox_quota'},
        title: titre,
        body: l10n.safeboxAlertBodyCanal,
      );
    } catch (e) {
      debugPrint('[Coffre] alerte d\'espace non affichée : $e');
    }
  }

  static String rootLabel(SafeboxRoot r, AppLocalizations l10n) => switch (r) {
        SafeboxRoot.photos => l10n.safeboxRootPhotos,
        SafeboxRoot.videos => l10n.safeboxRootVideos,
        SafeboxRoot.audios => l10n.safeboxRootAudios,
        SafeboxRoot.documents => l10n.safeboxRootDocuments,
        SafeboxRoot.musique => l10n.safeboxRootMusic,
        SafeboxRoot.albums => l10n.safeboxRootAlbums,
        SafeboxRoot.partager => l10n.safeboxRootShare,
        SafeboxRoot.recus => l10n.safeboxRootReceived,
      };

  static String folderLabel(SafeboxFolder f, AppLocalizations l10n) =>
      f.isRoot ? rootLabel(f.root, l10n) : (f.name ?? '');

  /// Nom d'un autre endroit du même contenu : son dossier, ou sa racine traduite.
  static String placeLabel(SafeboxPlace p, AppLocalizations l10n) => p.folderName ?? rootLabel(p.root, l10n);

  /// Le type d'un fichier d'après son nom, comme le serveur (« documents »
  /// tant que les réglages du coffre ne sont pas chargés).
  SafeboxFamily familyOf(String name) => _overview?.limits.familyOf(name) ?? SafeboxFamily.documents;

  // ── Format d'envoi (décision du 24/10/2026) ──────────────────────────────

  /// Le choix « Retenir mon choix ». La clé change avec les trois formats :
  /// l'ancien « compressé » (720p) ne veut plus dire la même chose.
  static const _cleChoix = 'safebox_quality_choice_v2';

  /// Le format retenu, ou null : poser la question.
  Future<SafeboxQuality?> rememberedQuality() async {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getString(_cleChoix);
    return v == null ? null : SafeboxQuality.fromName(v);
  }

  Future<void> rememberQuality(SafeboxQuality q) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cleChoix, q.name);
  }

  /// Les vidéos peuvent-elles partir en H.265 ? Il faut que ce téléphone
  /// l'encode, et que les destinataires le lisent : ceux de la discussion
  /// quand on l'envoie, aucun d'inconnu sinon. Déposée dans Partager sans
  /// destinataire connu, une vidéo part en H.264, que tout le monde lit.
  Future<bool> _hevcPermis(SafeboxFolder folder, int? conversationId) async {
    if (!(await VideoCodecSupport.detect()).hevcEncoder) return false;
    if (conversationId != null) return hevcAllowedFor(conversationId);
    return folder.root != SafeboxRoot.partager;
  }

  /// Une vidéo en H.265 de mon coffre, envoyée dans des discussions dont un
  /// membre ne lit pas ce format : l'écran prévient avant l'envoi (elle n'est
  /// pas reconvertie). Faux dans le doute, pour ne pas alarmer à tort.
  Future<bool> hevcUnreadableIn(SafeboxFile file, List<int> conversationIds) async {
    if (file.family != SafeboxFamily.videos || !(file.meta?.isHevc ?? false)) return false;
    final politique = VideoCodecPolicy.maybeInstance;
    if (politique == null) return false;
    for (final conv in conversationIds) {
      if (await politique.membersReadHevc(conv) == false) return true;
    }
    return false;
  }

  // ── Dépôt ────────────────────────────────────────────────────────────────

  Future<SafeboxMediaPrep> _prep() async =>
      SafeboxMediaPrep(workDir: Directory('${(await safeboxLocalDir()).path}/outbox'));

  /// Trie les fichiers choisis : ceux qui peuvent partir dans [folder], et les
  /// autres avec la raison (mauvais dossier, trop gros, vide). Albums et
  /// Partager acceptent tous les types.
  ({List<SafeboxPick> ok, List<SafeboxRejection> rejected}) triage(List<SafeboxPick> picks, SafeboxFolder folder) {
    final limites = _overview?.limits;
    final ok = <SafeboxPick>[];
    final refuses = <SafeboxRejection>[];
    for (final pick in picks) {
      if (pick.size <= 0) {
        refuses.add(SafeboxRejection(pick, SafeboxRejectReason.empty));
        continue;
      }
      final famille = limites?.familyOf(pick.name) ?? folder.root.family ?? SafeboxFamily.documents;
      if (!folder.root.accepts(famille)) {
        refuses.add(SafeboxRejection(pick, SafeboxRejectReason.wrongFamily, expectedFamily: famille));
        continue;
      }
      // Trop lourd tel quel : refusé seulement s'il ne se compresse pas. Sinon
      // la feuille des formats dit lesquels passent sous la limite.
      if (limites != null && pick.size > limites.maxFileBytes && !SafeboxMediaPrep.canCompress(famille, pick.name)) {
        refuses.add(SafeboxRejection(pick, SafeboxRejectReason.tooLarge));
        continue;
      }
      ok.add(pick);
    }
    return (ok: ok, rejected: refuses);
  }

  /// Ce que pèserait le lot dans chacun des trois formats, chaque fichier
  /// selon son type (un lot pour Albums ou Partager les mélange), avec le
  /// codec qu'auraient ses vidéos à cette destination.
  Future<SafeboxQualityEstimate> estimateQualities(
    List<SafeboxPick> picks, {
    required SafeboxFolder folder,
    int? conversationId,
  }) async {
    final hevc = await _hevcPermis(folder, conversationId);
    final limite = _overview?.limits.maxFileBytes ?? 0;
    final prep = await _prep();
    final totaux = {for (final q in SafeboxQuality.values) q: 0};
    final tropLourds = <SafeboxQuality, ({String name, int bytes})>{};
    final nombres = <SafeboxFamily, int>{};
    var compressible = false;
    for (final pick in picks) {
      final famille = familyOf(pick.name);
      nombres[famille] = (nombres[famille] ?? 0) + 1;
      final peut = SafeboxMediaPrep.canCompress(famille, pick.name);
      compressible = compressible || peut;
      final faits = peut ? await prep.facts(pick.path, famille, pick.size) : SafeboxMediaFacts(sizeBytes: pick.size);
      for (final q in SafeboxQuality.values) {
        final octets = SafeboxMediaPrep.estimateFrom(faits, famille, pick.name, q, hevc: hevc);
        totaux[q] = totaux[q]! + octets;
        if (limite > 0 && octets > limite) tropLourds.putIfAbsent(q, () => (name: pick.name, bytes: octets));
      }
    }
    return SafeboxQualityEstimate(
      totals: totaux,
      tooLarge: tropLourds,
      counts: nombres,
      compressible: compressible,
      hevc: hevc,
    );
  }

  /// Fichiers en préparation, par fichier d'origine ([preparationKey]).
  final Map<String, SafeboxPreparation> _preparations = {};

  List<SafeboxPreparation> get preparations => List.unmodifiable(_preparations.values);

  /// Même fichier choisi deux fois : même nom et même taille (une copie faite
  /// au choix change de chemin à chaque fois).
  static String preparationKey(SafeboxPick p) => '${p.name}|${p.size}';

  /// Ceux de [picks] déjà en route vers le coffre : en préparation, ou partis
  /// tels quels et pas encore arrivés. Les rajouter les compresserait et les
  /// enverrait une seconde fois.
  List<SafeboxPick> alreadyInProgress(List<SafeboxPick> picks) => [
        for (final p in picks)
          if (_preparations.containsKey(preparationKey(p)) ||
              uploads.jobs.any((j) =>
                  j.name == p.name &&
                  j.sourceSize == p.size &&
                  j.state != SafeboxUploadState.completed &&
                  j.state != SafeboxUploadState.failed))
            p,
      ];

  /// Prépare chaque fichier (compression dans le format [quality], aperçu
  /// chiffré) et le confie au gestionnaire d'envoi. Les fichiers partent un
  /// par un.
  ///
  /// Envoyés ensemble dans une discussion ([shareConversationId]), plusieurs
  /// fichiers y partent en un seul message, titré [shareTitle], quand le
  /// dernier est arrivé (lot 9).
  ///
  /// Rend les noms des fichiers dont la compression a échoué : ils partent
  /// en Original, et l'écran le dit.
  ///
  /// [deleteFromPhone] : les photos et vidéos de la galerie iront à la
  /// corbeille du téléphone une fois dans le coffre ([emptyPhoneTrash]).
  ///
  /// [shareNoSave] : le partage fait à la fin de l'envoi sera sans
  /// enregistrement (gardé avec l'envoi : un redémarrage n'y change rien).
  Future<List<String>> addFiles(
    List<SafeboxPick> picks,
    SafeboxFolder folder, {
    required SafeboxQuality quality,
    int? shareConversationId,
    String? shareTitle,
    bool shareNoSave = false,
    bool deleteFromPhone = false,
  }) async {
    final prep = await _prep();
    await prep.workDir.create(recursive: true);
    final maxApercu = (_overview?.limits.maxPreviewBytes ?? 256 * 1024) - kSafeboxTagBytes;
    final hevc = quality == SafeboxQuality.original ? false : await _hevcPermis(folder, shareConversationId);
    String? groupe;
    if (shareConversationId != null && picks.length > 1) {
      groupe = 'g${DateTime.now().microsecondsSinceEpoch}';
      (await _lireGroupes())[groupe] =
          _GroupeEnvoi(conversationId: shareConversationId, title: shareTitle ?? '', noSave: shareNoSave);
      _groupesEnPreparation.add(groupe);
      await _ecrireGroupes();
    }
    try {
      return await _preparer(picks, folder, prep, quality: quality, hevc: hevc, maxApercu: maxApercu,
          shareConversationId: shareConversationId, shareGroup: groupe, shareNoSave: shareNoSave,
          deleteFromPhone: deleteFromPhone);
    } finally {
      if (groupe != null) {
        _groupesEnPreparation.remove(groupe);
        unawaited(_verifierGroupes());
      }
    }
  }

  Future<List<String>> _preparer(
    List<SafeboxPick> picks,
    SafeboxFolder folder,
    SafeboxMediaPrep prep, {
    required SafeboxQuality quality,
    required bool hevc,
    required int maxApercu,
    int? shareConversationId,
    String? shareGroup,
    bool shareNoSave = false,
    bool deleteFromPhone = false,
  }) async {
    final echecs = <String>[];
    for (final pick in picks) {
      // L'empreinte de l'original : la sauvegarde automatique ne renverra pas
      // une photo déjà ajoutée à la main (lot 10).
      String? empreinte;
      try {
        empreinte = await safeboxSourceFingerprint(pick.path);
      } catch (e) {
        debugPrint('[Coffre] empreinte de ${pick.name} impossible : $e');
      }
      await _preparerUn(
        pick,
        folder,
        prep,
        quality: quality,
        hevc: hevc,
        maxApercu: maxApercu,
        shareConversationId: shareConversationId,
        shareGroup: shareGroup,
        shareNoSave: shareNoSave,
        sourceFp: empreinte,
        onCompressionFailed: () => echecs.add(pick.name),
        phoneMediaId: deleteFromPhone && phoneTrashable(pick) ? pick.phoneMediaId : null,
      );
    }
    return echecs;
  }

  /// Prépare un fichier (compression, aperçu chiffré, détails) et le confie
  /// au gestionnaire d'envoi ; rend l'identifiant de l'envoi, ou null.
  Future<String?> _preparerUn(
    SafeboxPick pick,
    SafeboxFolder folder,
    SafeboxMediaPrep prep, {
    required SafeboxQuality quality,
    required bool hevc,
    required int maxApercu,
    int? shareConversationId,
    String? shareGroup,
    bool shareNoSave = false,
    String? sourceFp,
    bool wifiOnly = false,
    String? backupKey,
    String? source,
    void Function()? onCompressionFailed,
    String? phoneMediaId,
  }) async {
    try {
      var chemin = pick.path;
      var nom = pick.name;
      var possede = false;
      final famille = familyOf(pick.name);
      final cle0 = preparationKey(pick);
      final enPrep = _preparations[cle0] = SafeboxPreparation(name: pick.name, folderId: folder.id);
      notifyListeners();
      final SafeboxCompressed? c;
      try {
        c = await prep.compress(pick.path, pick.name, famille, quality,
            hevc: hevc,
            onFailure: (_) => onCompressionFailed?.call(),
            onProgress: (v) {
              enPrep.progress = v;
              notifyListeners();
            });
      } finally {
        _preparations.remove(cle0);
        notifyListeners();
      }
      if (c != null) {
        chemin = c.path;
        nom = c.name;
        possede = true;
        // La compression a sa propre copie : celle du choix ne sert plus.
        forgetSafeboxPickCopies([pick]);
      }
      final st = await File(chemin).stat();
      if (st.size <= 0) {
        forgetSafeboxPickCopies([pick]);
        return null;
      }
      final cle = safeboxNewFileKey();
      String? cheminApercu;
      var tailleApercu = 0;
      final apercu = await prep.preview(chemin, famille, nom);
      if (apercu != null && apercu.isNotEmpty && apercu.length <= maxApercu) {
        final chiffre = safeboxEncryptPreviewSync(cle, Uint8List.fromList(apercu));
        cheminApercu = '${prep.workDir.path}/apercu_${DateTime.now().microsecondsSinceEpoch}.sbx';
        await File(cheminApercu).writeAsBytes(chiffre, flush: true);
        tailleApercu = chiffre.length;
      }
      final details = await prep.meta(chemin, famille, nom);
      final id = '${DateTime.now().microsecondsSinceEpoch}_${pick.name.hashCode}';
      await uploads.enqueue(
        SafeboxUploadJob(
          id: id,
          folderId: folder.id,
          name: nom,
          mime: null,
          sourcePath: chemin,
          sourceSize: st.size,
          sourceModifiedMs: st.modified.millisecondsSinceEpoch,
          // Une copie (compression, ou faite au choix) part après l'envoi ;
          // jamais l'original du téléphone.
          ownsSource: possede || pick.temporary,
          plainSize: st.size,
          originalSize: possede ? pick.size : null,
          compressed: possede,
          // Un fichier déjà plus léger que le format part tel quel : il
          // reste un original (utile pour « Libérer la mémoire du téléphone »).
          quality: (possede ? quality : SafeboxQuality.original).name,
          previewPath: cheminApercu,
          previewSize: tailleApercu,
          shareConversationId: shareConversationId,
          shareGroup: shareGroup,
          shareNoSave: shareNoSave,
          meta: {...?details?.toJson(), 'source': ?source},
          sourceFp: sourceFp,
          wifiOnly: wifiOnly,
          backupKey: backupKey,
          phoneMediaId: phoneMediaId,
        ),
        cle,
      );
      return id;
    } catch (e) {
      debugPrint('[Coffre] préparation de ${pick.name} impossible : $e');
      // Rien n'est parti : la copie faite au choix ne sert plus.
      if (!uploads.jobs.any((j) => j.sourcePath == pick.path)) forgetSafeboxPickCopies([pick]);
      return null;
    }
  }

  // ── Sauvegarde automatique (lot 10) ──────────────────────────────────────

  /// La galerie, les dossiers de documents et la mémoire du téléphone.
  final SafeboxDeviceSource device;
  late final SafeboxBackupEngine backup;
  final Future<bool> Function() _enCharge;

  static Future<bool> _batterieEnCharge() async {
    try {
      final etat = await Battery().batteryState;
      return etat == BatteryState.charging || etat == BatteryState.full;
    } catch (_) {
      return false;
    }
  }

  SafeboxBackupSettings _reglages = const SafeboxBackupSettings();
  SafeboxBackupSettings get backupSettings => _reglages;
  SafeboxBackupReport? _dernierPassage;

  /// Ce qu'a fait le dernier passage (espace plein, attente de la charge…).
  SafeboxBackupReport? get lastBackup => _dernierPassage;
  int _restants = 0;

  /// Fichiers du téléphone retenus que la sauvegarde n'a pas encore pris.
  int get backupRemaining => _restants;
  SafeboxMediaAccess? _acces;
  SafeboxMediaAccess? get mediaAccess => _acces;

  Future<void> loadBackupSettings() async {
    _reglages = await loadSafeboxBackupSettings();
    _reglagesCharges = true;
    _retrait = await SafeboxPhoneCleanup.load();
    // 14/12/2026 : un seul réglage de retrait pour les ajouts à la main et la
    // sauvegarde. Une seule fois, à la mise à jour : sauvegarde active et
    // les deux anciens réglages en désaccord (l'un retirait, l'autre
    // gardait) → « Me demander à chaque fois » (choix de l'utilisateur :
    // aucun retrait sans question, aucun des deux choix perdu en silence).
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_cleRetraitUnifie) != true) {
      final mainRetire = _retrait != SafeboxPhoneCleanup.keep;
      if (_reglages.enabled && _reglages.removeFromPhone != mainRetire) {
        _retrait = SafeboxPhoneCleanup.ask;
        await _retrait.save();
      }
      await prefs.setBool(_cleRetraitUnifie, true);
    }
    await _alignerRetrait();
    notifyListeners();
  }

  static const _cleRetraitUnifie = 'safebox_phone_cleanup_unified_v1';

  /// L'accès « Gestion des médias » est-il accordé (pas de fenêtre d'Android) ?
  final Future<bool> Function() _retraitSilencieux;
  bool _reglagesCharges = false;
  SafeboxPhoneCleanup _retrait = SafeboxPhoneCleanup.keep;

  /// Le réglage de retrait du téléphone, commun aux ajouts à la main et à la
  /// sauvegarde automatique (14/12/2026).
  SafeboxPhoneCleanup get phoneCleanup => _retrait;

  /// Change le retrait du téléphone partout : ajouts à la main (réglages du
  /// coffre) et sauvegarde automatique (« Retirer du téléphone après la
  /// sauvegarde » suit : coché sauf « Garder »).
  Future<void> setPhoneCleanup(SafeboxPhoneCleanup c) async {
    if (!_reglagesCharges) await loadBackupSettings();
    _retrait = c;
    await c.save();
    await _alignerRetrait();
    notifyListeners();
  }

  /// La sauvegarde suit le réglage commun.
  Future<void> _alignerRetrait() async {
    final retirer = _retrait != SafeboxPhoneCleanup.keep;
    if (_reglages.removeFromPhone == retirer) return;
    _reglages = _reglages.copyWith(removeFromPhone: retirer);
    await _reglages.save();
  }

  /// Enregistre les réglages (écrans d'activation, réglages) et lance un passage.
  Future<void> saveBackupSettings(SafeboxBackupSettings s) async {
    _reglages = s.copyWith(removeFromPhone: _retrait != SafeboxPhoneCleanup.keep);
    _reglagesCharges = true;
    s = _reglages;
    await s.save();
    notifyListeners();
    if (!s.enabled) _retirables = const [];
    unawaited(scheduleSafeboxBackgroundBackup(s));
    unawaited(runBackup());
  }

  /// Un passage de sauvegarde, si elle est activée. [stopAt], [shouldStop] :
  /// voir [SafeboxBackupEngine.run] (tâche de fond).
  Future<SafeboxBackupReport?> runBackup({DateTime? stopAt, bool Function()? shouldStop}) async {
    if (!_reglages.enabled) return null;
    try {
      _acces = await device.access();
      if (_overview == null) await refreshOverview();
      // Les envois gardés d'abord (tâche de fond, démarrage) : sans eux, un
      // envoi en attente passerait pour perdu et repartirait en double.
      await uploads.reload();
      // Lecture seule : un envoi déjà réservé reprend (le serveur le laisse
      // finir), mais aucun nouveau ne part, il serait refusé. La sauvegarde
      // reprend d'elle-même quand un abonnement rouvre le coffre.
      if (readOnly) await refreshOverview();
      if (readOnly) return null;
      final r = await backup.run(_reglages, stopAt: stopAt, shouldStop: shouldStop);
      if (r.stop == SafeboxBackupStop.busy) {
        // « Les renvoyer » pendant un passage : un autre juste après.
        if (_repasser) _repasserApres = true;
        return r;
      }
      _repasser = false;
      _dernierPassage = r;
      _restants = (await backup.pending(_reglages)).length;
      _annulesSauvegarde = await backup.cancelledCount();
      notifyListeners();
      if (_repasserApres) {
        _repasserApres = false;
        unawaited(runBackup());
      }
      // Ce qui vient d'arriver dans le coffre peut quitter le téléphone.
      unawaited(refreshPhoneRemovable());
      return r;
    } catch (e) {
      debugPrint('[Sauvegarde] passage impossible : $e');
      return null;
    }
  }

  /// Un envoi de la sauvegarde encore en route : ni terminé, ni en échec,
  /// ni disparu (11/11/2026).
  Future<bool> _envoiEnRoute(String jobId) async => uploads.jobs.any((j) =>
      j.id == jobId && j.state != SafeboxUploadState.completed && j.state != SafeboxUploadState.failed);

  /// La sauvegarde relance ce fichier : l'envoi en échec quitte la liste des
  /// transferts et rend sa réservation.
  Future<void> _abandonnerEnvoi(String jobId) async {
    final j = uploads.jobs.where((x) => x.id == jobId).firstOrNull;
    if (j != null && j.state == SafeboxUploadState.failed) await uploads.cancel(jobId);
  }

  /// Envois de la sauvegarde annulés par l'inscrit : ils ne repartent plus
  /// d'eux-mêmes (07/12/2026) ; « Les renvoyer » dans les transferts.
  int _annulesSauvegarde = 0;
  int get backupCancelled => _annulesSauvegarde;
  bool _repasser = false;
  bool _repasserApres = false;

  /// Annule ces envois (la croix d'un envoi, « Tout annuler »). Ceux de la
  /// sauvegarde automatique ne repartent plus d'eux-mêmes : notés avant
  /// l'annulation, sinon un passage entre les deux les relancerait.
  Future<void> cancelUploads(Iterable<String> jobIds) async {
    final ids = jobIds.toSet();
    final cles = [
      for (final j in uploads.jobs)
        if (ids.contains(j.id) && j.backupKey != null) j.backupKey!,
    ];
    if (cles.isNotEmpty) {
      try {
        await backup.markCancelled(cles);
      } catch (e) {
        debugPrint('[Sauvegarde] annulation non notée : $e');
      }
    }
    await uploads.cancelMany(ids);
    if (cles.isNotEmpty) {
      _annulesSauvegarde = await backup.cancelledCount();
      notifyListeners();
    }
  }

  /// « Tout annuler » : tous les envois pas encore arrivés dans le coffre.
  Future<void> cancelAllUploads() =>
      cancelUploads([for (final j in uploads.jobs) if (j.state != SafeboxUploadState.completed) j.id]);

  /// « Les renvoyer » : les fichiers de la sauvegarde annulés repartent,
  /// comme neufs, dans un passage lancé tout de suite (ou juste après celui
  /// en cours).
  Future<void> resendCancelledBackup() async {
    await backup.resendCancelled();
    _annulesSauvegarde = 0;
    notifyListeners();
    _repasser = true;
    unawaited(runBackup());
  }

  /// Où en est la sauvegarde ; null avant le premier passage (11/11/2026).
  SafeboxBackupProgress? get backupProgress => backup.progress.value;

  /// La barre de la sauvegarde, de 0 à 1 : les fichiers finis, plus la part
  /// déjà envoyée de ceux en route. Null tant que le compte n'est pas connu.
  double? get backupFraction {
    final p = backup.progress.value;
    if (p == null || p.listing || p.total <= 0) return null;
    final enVol = uploads.jobs
        .where((j) => j.backupKey != null && _envoiActif(j))
        .fold<double>(0, (s, j) => s + j.progress);
    return ((p.done + enVol) / p.total).clamp(0.0, 1.0);
  }

  /// Temps restant, seulement quand tout ce qui reste est déjà en route et
  /// que la vitesse est mesurée ; null sinon (une estimation fausse égare
  /// plus qu'elle n'aide).
  Duration? get backupEta {
    final p = backup.progress.value;
    if (p == null || p.listing || p.analysing || p.remaining == 0) return null;
    final enRoute = uploads.jobs.where((j) =>
        j.backupKey != null && (j.state == SafeboxUploadState.running || j.state == SafeboxUploadState.queued)).toList();
    if (enRoute.length < p.remaining) return null;
    final vitesse = enRoute.fold<double>(0, (s, j) => s + (j.state == SafeboxUploadState.running ? j.bytesPerSecond ?? 0 : 0));
    if (vitesse <= 0) return null;
    final reste = enRoute.fold<int>(0, (s, j) => s + (j.storedSize - j.sentBytes));
    return Duration(seconds: (reste / vitesse).ceil());
  }

  // ── Retirer du téléphone ce qui est sauvegardé (11/11/2026) ─────────────

  List<SafeboxDeviceItem> _retirables = const [];
  Set<String> _retirablesAlleges = const {};
  bool _retraitEnCours = false;

  /// Photos et vidéos sauvegardées (Original, HD ou Compressé depuis le
  /// 07/12/2026) qui peuvent quitter le téléphone : avec « Retirer du
  /// téléphone après la sauvegarde », celles plus vieilles que le délai
  /// choisi ; sans lui, toutes, seulement quand la mémoire du téléphone est
  /// presque pleine. Vérifiées auprès du serveur.
  List<SafeboxDeviceItem> get phoneRemovable => _retirables;

  /// Combien de [phoneRemovable] n'ont dans le coffre qu'une version plus
  /// légère que l'original (HD, Compressé, ou qualité inconnue) : dit à
  /// l'inscrit avant qu'elles quittent le téléphone.
  int get phoneRemovableLighter => _retirables.where((it) => _retirablesAlleges.contains(it.key)).length;

  /// Presque pleine : moins de 2 Gio ou moins de 15 % libres.
  static bool phoneAlmostFull(({int free, int total}) m) => m.free < 2 * (1 << 30) || m.free < m.total * 0.15;

  Future<void> refreshPhoneRemovable() async {
    final s = _reglages;
    var liste = const <SafeboxDeviceItem>[];
    var alleges = const <String>{};
    try {
      if (s.enabled && s.removeFromPhone) {
        liste = await backup.confirmInVault(await backup.freeable(s, olderThanDays: s.removeAfterDays));
      } else if (s.enabled) {
        final m = await device.storage();
        if (m != null && phoneAlmostFull(m)) liste = await backup.confirmInVault(await backup.freeable(s));
      }
      alleges = await backup.lighterKeys(liste);
    } catch (e) {
      // Serveur injoignable : rien n'est proposé (jamais sans vérification).
      debugPrint('[Sauvegarde] fichiers à retirer du téléphone : $e');
      liste = const [];
    }
    _retirables = liste;
    _retirablesAlleges = alleges;
    notifyListeners();
  }

  /// Envoie ces fichiers à la corbeille du téléphone (une confirmation
  /// d'Android) ; rend les clés retirées.
  Future<Set<String>> removeFromPhone(List<SafeboxDeviceItem> items) async {
    if (_retraitEnCours || items.isEmpty) return const {};
    _retraitEnCours = true;
    try {
      // Revérifiés à l'instant : rien ne quitte le téléphone sans être dans le coffre.
      final surs = await backup.confirmInVault(items);
      final retires = await backup.free(surs);
      _retirables = [for (final it in _retirables) if (!retires.contains(it.key)) it];
      notifyListeners();
      return retires;
    } finally {
      _retraitEnCours = false;
    }
  }

  static const _clePropose = 'safebox_backup_cleanup_proposed_v1';

  /// À l'ouverture du coffre, avec « Retirer du téléphone après la
  /// sauvegarde » : Android demande une fois pour les fichiers jamais encore
  /// proposés. Refusés, ils ne sont plus redemandés d'office : la carte de
  /// l'accueil les garde (décision du 11/11/2026). Rend le nombre retiré, ou
  /// null s'il n'y avait rien à proposer.
  ///
  /// [confirm] : la question de l'application, avant la fenêtre d'Android.
  /// Posée quand certains n'ont dans le coffre qu'une version plus légère
  /// (HD, Compressé ; décision du 07/12/2026), et avec « Me demander à chaque
  /// fois » (réglage commun du 14/12/2026) seulement si Android ne demande
  /// pas lui-même : accès « Gestion des médias » accordé. Sans lui, la
  /// fenêtre d'Android suit aussitôt, deux questions de suite seraient de
  /// trop. Reçoit le nombre
  /// proposé et le nombre allégé ; faux, rien ne part (la carte les garde,
  /// comme un refus dans la fenêtre d'Android).
  Future<int?> proposeRemovalFromPhone({Future<bool> Function(int count, int lighter)? confirm}) async {
    final s = _reglages;
    if (!s.enabled || !s.removeFromPhone || _retraitEnCours) return null;
    await refreshPhoneRemovable();
    final prefs = await SharedPreferences.getInstance();
    final deja = (prefs.getStringList(_clePropose) ?? const <String>[]).toSet();
    final nouveaux = [for (final it in _retirables) if (!deja.contains(it.key)) it];
    if (nouveaux.isEmpty) return null;
    // Gardés : ceux encore sur le téléphone et retenus (la liste ne grossit pas sans fin).
    final retenus = {for (final it in _retirables) it.key};
    await prefs.setStringList(_clePropose, [...deja.where(retenus.contains), ...nouveaux.map((it) => it.key)]);
    final alleges = nouveaux.where((it) => _retirablesAlleges.contains(it.key)).length;
    final demander = alleges > 0 || (_retrait == SafeboxPhoneCleanup.ask && await _retraitSilencieux());
    if (demander && confirm != null && !await confirm(nouveaux.length, alleges)) return 0;
    return (await removeFromPhone(nouveaux)).length;
  }

  /// Envois de la sauvegarde qui attendent le Wi-Fi.
  int get backupWaitingWifi => uploads.jobs.where((j) => j.backupKey != null && j.state == SafeboxUploadState.waitingWifi).length;

  /// Envois de la sauvegarde en route.
  int get backupUploading => uploads.jobs.where((j) => j.backupKey != null && _envoiActif(j)).length;

  /// Espace libre du coffre, envois pas encore réservés déduits.
  Future<int?> _espaceLibre() async {
    final q = _overview?.quota;
    if (q == null) return null;
    final enAttente = uploads.jobs
        .where((j) => j.fileId == null && _envoiActif(j))
        .fold<int>(0, (s, j) => s + j.storedSize);
    return q.quotaBytes - q.usedBytes - enAttente;
  }

  /// Un fichier choisi par la sauvegarde part vers le dossier de son type.
  Future<String?> _envoyerSauvegarde(SafeboxBackupUpload u) async {
    // Déjà confié, sans que sa fiche ait été écrite (passage de fond coupé
    // par Android, 07/12/2026) : le même envoi, pas un second.
    for (final j in uploads.jobs.where((j) => j.backupKey == u.item.key && j.sourceFp == u.fp).toList()) {
      if (_envoiActif(j)) return j.id;
      if (j.state == SafeboxUploadState.failed) await uploads.cancel(j.id);
    }
    final famille = familyOf(u.item.name);
    final racine = _overview?.rootIds[famille.root];
    if (racine == null) return null;
    final dossier = SafeboxFolder(id: racine, parentId: null, root: famille.root, name: null, depth: 0);
    final prep = await _prep();
    await prep.workDir.create(recursive: true);
    final maxApercu = (_overview?.limits.maxPreviewBytes ?? 256 * 1024) - kSafeboxTagBytes;
    final hevc = u.quality == SafeboxQuality.original ? false : await _hevcPermis(dossier, null);
    return _preparerUn(
      // Un document part d'une copie temporaire (safebox_device_media.dart) :
      // effacée après l'envoi. Une photo de la galerie part de l'original.
      SafeboxPick(path: u.file.path, name: u.item.name, size: u.item.size, temporary: !u.item.fromGallery),
      dossier,
      prep,
      quality: u.quality,
      hevc: hevc,
      maxApercu: maxApercu,
      sourceFp: u.fp,
      wifiOnly: _reglages.wifiOnly,
      backupKey: u.item.key,
      source: u.item.folder,
    );
  }

  /// « Envoyer avec les données mobiles ».
  Future<void> allowMobileData() => uploads.allowMobileData();

  // ── Un même contenu à plusieurs endroits (décision du 24/10/2026) ───────

  /// Ajoute des fichiers du coffre à un album, sans copie : l'espace ne
  /// change pas.
  Future<List<SafeboxFile>> addToAlbum(List<SafeboxFile> files, int albumId) =>
      _api.addSafeboxFilesToFolder(albumId, [for (final f in files) f.id]);

  /// À la corbeille : cet exemplaire, ou tous ceux du même contenu
  /// ([everywhere]), seul moyen de libérer sa place.
  Future<void> trashFile(SafeboxFile f, {bool everywhere = false}) async {
    await _api.trashSafeboxFile(f.id, everywhere: everywhere);
    await downloads.evict(f.id);
    if (everywhere) {
      for (final p in f.alsoIn) {
        await downloads.evict(p.fileId);
      }
    }
    unawaited(refreshOverview());
  }

  // ── Partage dans une discussion (lots 3 et 9) ───────────────────────────

  /// Publie un message dans une discussion. Posé par l'écran d'accueil, qui a
  /// accès aux discussions ; un partage prêt avant lui attend dans
  /// [_partagesEnAttente].
  Future<void> Function(int conversationId, SafeboxSharePayload payload)? _envoyeur;
  final List<(int, SafeboxSharePayload)> _partagesEnAttente = [];

  set shareSender(Future<void> Function(int conversationId, SafeboxSharePayload payload)? f) {
    _envoyeur = f;
    if (f == null) return;
    final attente = List.of(_partagesEnAttente);
    _partagesEnAttente.clear();
    for (final (conv, payload) in attente) {
      unawaited(f(conv, payload));
    }
  }

  Future<void> _publier(int conversationId, SafeboxSharePayload payload) async {
    final envoyer = _envoyeur;
    if (envoyer != null) {
      await envoyer(conversationId, payload);
    } else {
      _partagesEnAttente.add((conversationId, payload));
    }
  }

  /// Mini-image floue tirée de l'aperçu d'un fichier de mon coffre (base64).
  Future<String?> _flou(SafeboxFile file, {required int maxWidth, required int max}) async {
    try {
      final apercu = await previews.load(file);
      if (apercu == null) return null;
      final b64 = await ImageThumbnailService.base64ForBytes(apercu, maxWidth: maxWidth);
      return b64 != null && b64.length <= max ? b64 : null;
    } catch (e) {
      debugPrint('[Coffre] mini-image du partage : $e');
      return null;
    }
  }

  /// Crée le partage — un fichier, plusieurs en un lot ([ids], titrés
  /// [title]), ou ces fichiers d'un [album], avec ses sous-dossiers — et rend le contenu du message : la mini-image
  /// floue d'un fichier, la mosaïque des quatre premiers éléments d'un lot,
  /// tirées des aperçus de [known] (mes fichiers déjà en mémoire).
  Future<SafeboxSharePayload> _creerPartage(
    int conversationId, {
    List<int> ids = const [],
    SafeboxFolder? album,
    String? title,
    bool noSave = false,
    int? again,
    Map<int, SafeboxFile> known = const {},
  }) async {
    final cree = album != null
        ? await _api.createSafeboxShare(
            conversationId: conversationId,
            folderId: album.id,
            fileIds: ids,
            subfolders: true,
            title: title == null || title.isEmpty ? null : title,
            noSave: noSave,
          )
        : ids.length == 1
            ? await _api.createSafeboxShare(conversationId: conversationId, fileId: ids.first, noSave: noSave)
            : await _api.createSafeboxShare(
                conversationId: conversationId,
                fileIds: ids,
                title: title == null || title.isEmpty ? null : title,
                noSave: noSave,
                again: again,
              );
    if (cree.kind == SafeboxShareKind.batch) {
      final mosaique = <String>[];
      for (final id in cree.cover.take(4)) {
        final f = known[id];
        mosaique.add(f == null ? '' : await _flou(f, maxWidth: 16, max: SafeboxSharePayload.mosaicBlurMax) ?? '');
      }
      return SafeboxSharePayload(
        share: cree.shareId,
        name: cree.name,
        size: cree.plainBytes,
        mime: cree.mime,
        family: cree.family,
        kind: SafeboxShareKind.batch,
        count: cree.count,
        families: cree.families,
        folders: cree.folderCount,
        mosaic: mosaique,
      );
    }
    final f = cree.cover.isEmpty ? null : known[cree.cover.first];
    return SafeboxSharePayload(
      share: cree.shareId,
      name: cree.name,
      size: cree.plainBytes,
      mime: cree.mime,
      family: cree.family,
      blur: f == null ? null : await _flou(f, maxWidth: 24, max: 6000),
      meta: cree.meta ?? f?.meta,
    );
  }

  /// Partage un fichier de mon coffre dans une discussion et rend le contenu
  /// du message, mini-image floue comprise (tirée de l'aperçu). [noSave] :
  /// « Empêcher l'enregistrement ».
  Future<SafeboxSharePayload> shareFile(SafeboxFile file, int conversationId, {bool noSave = false}) =>
      _creerPartage(conversationId, ids: [file.id], noSave: noSave, known: {file.id: file});

  /// Envoie des fichiers de mon coffre dans plusieurs discussions : un seul,
  /// une sélection en un seul message (titrée [title]), ou les fichiers d'un
  /// dossier [album] et de ses sous-dossiers, qui arrivent tels quels.
  /// Rend le nombre de discussions où ils sont partis.
  Future<int> sendToConversations(
    List<SafeboxFile> files,
    List<int> conversationIds, {
    String? title,
    SafeboxFolder? album,
    bool noSave = false,
  }) =>
      _envoyerPartout(
        conversationIds,
        (conv) => _creerPartage(conv,
            ids: [for (final f in files) f.id],
            album: album,
            title: title,
            noSave: noSave,
            known: {for (final f in files) f.id: f}),
      );

  /// « Envoyer ailleurs », depuis le suivi : les mêmes fichiers, sous le même
  /// titre, avec le même choix d'enregistrement (jamais modifié).
  Future<int> sendShareElsewhere(SafeboxShareInfo info, List<int> conversationIds) => _envoyerPartout(
      conversationIds, (conv) => _creerPartage(conv,
          ids: info.fileIds, title: info.name, noSave: info.noSave, again: info.folderCount > 0 ? info.id : null));

  Future<int> _envoyerPartout(List<int> conversationIds, Future<SafeboxSharePayload> Function(int conv) creer) async {
    var reussis = 0;
    Object? premiereErreur;
    for (final conv in conversationIds) {
      try {
        await _publier(conv, await creer(conv));
        reussis += 1;
      } catch (e) {
        premiereErreur ??= e;
        debugPrint('[Coffre] envoi dans la discussion $conv impossible : $e');
      }
    }
    if (reussis == 0 && premiereErreur != null) throw premiereErreur;
    return reussis;
  }

  /// Fichier déposé depuis une discussion : une fois dans le coffre, il part.
  Future<void> _partagerApresEnvoi(SafeboxFile file, int conversationId, {bool noSave = false}) async {
    try {
      await _publier(conversationId, await shareFile(file, conversationId, noSave: noSave));
    } catch (e) {
      debugPrint('[Coffre] partage après envoi impossible : $e');
    }
  }

  // ── Plusieurs fichiers du téléphone, un seul message (lot 9) ─────────────
  //
  // Envoyés ensemble depuis une discussion, ils partent en un lot quand plus
  // aucun d'eux n'est en cours d'envoi : ceux qui sont arrivés dans le coffre
  // (un envoi en échec ne retient pas les autres ; relancé plus tard, il part
  // seul). Gardé dans les préférences : un redémarrage n'y change rien.

  static const _cleGroupes = 'safebox_share_groups_v1';
  Map<String, _GroupeEnvoi>? _groupes;
  final Set<String> _groupesEnPreparation = {};

  /// Mes fichiers arrivés, pour la mosaïque floue du message.
  final Map<int, SafeboxFile> _fichiersDesGroupes = {};

  /// Fichiers déjà partis dans leur lot : leur annonce tardive ne les renvoie pas seuls.
  final Set<int> _partisEnLot = {};
  bool _verificationEnCours = false;
  bool _aRevoir = false;

  Future<Map<String, _GroupeEnvoi>> _lireGroupes() async {
    final deja = _groupes;
    if (deja != null) return deja;
    final lus = <String, _GroupeEnvoi>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final d = jsonDecode(prefs.getString(_cleGroupes) ?? '{}');
      if (d is Map) {
        for (final e in d.entries) {
          final g = _GroupeEnvoi.fromJson(e.value);
          if (g != null) lus['${e.key}'] = g;
        }
      }
    } catch (e) {
      debugPrint('[Coffre] groupes d\'envoi illisibles : $e');
    }
    return _groupes ??= lus;
  }

  Future<void> _ecrireGroupes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cleGroupes, jsonEncode({
      for (final e in (_groupes ?? const <String, _GroupeEnvoi>{}).entries) e.key: e.value.toJson(),
    }));
  }

  Future<void> _ajouterAuGroupe(String groupe, SafeboxFile file, int conversationId, {bool noSave = false}) async {
    final g = (await _lireGroupes())[groupe];
    if (g == null) {
      // Déjà parti avec son lot ; sinon (envoi relancé après coup), il part seul.
      if (!_partisEnLot.contains(file.id)) await _partagerApresEnvoi(file, conversationId, noSave: noSave);
      return;
    }
    _fichiersDesGroupes[file.id] = file;
    if (!g.fileIds.contains(file.id)) g.fileIds.add(file.id);
    await _ecrireGroupes();
    await _verifierGroupes();
  }

  void _surveillerGroupes() {
    if (_groupes?.isNotEmpty ?? false) unawaited(_verifierGroupes());
  }

  static bool _envoiActif(SafeboxUploadJob j) => switch (j.state) {
        SafeboxUploadState.queued ||
        SafeboxUploadState.running ||
        SafeboxUploadState.waitingNetwork ||
        SafeboxUploadState.waitingWifi ||
        SafeboxUploadState.paused =>
          true,
        SafeboxUploadState.failed || SafeboxUploadState.completed => false,
      };

  bool _groupePret(String cle) => !uploads.jobs.any((j) => j.shareGroup == cle && _envoiActif(j));

  Future<void> _verifierGroupes() async {
    if (_verificationEnCours) {
      _aRevoir = true;
      return;
    }
    _verificationEnCours = true;
    try {
      do {
        _aRevoir = false;
        final groupes = await _lireGroupes();
        final prets = [
          for (final e in groupes.entries)
            if (!_groupesEnPreparation.contains(e.key) && _groupePret(e.key)) e,
        ];
        for (final e in prets) {
          groupes.remove(e.key);
          // Un envoi passe à « terminé » un peu avant que son fichier soit
          // annoncé : ses fichiers sont aussi pris dans les envois terminés.
          final g = e.value;
          for (final j in uploads.jobs) {
            final id = j.fileId;
            if (j.shareGroup == e.key && j.state == SafeboxUploadState.completed && id != null && !g.fileIds.contains(id)) {
              g.fileIds.add(id);
            }
          }
          // Avant toute attente : une annonce qui arrive pendant l'envoi
          // ne doit pas repartir seule.
          _partisEnLot.addAll(g.fileIds);
          await _ecrireGroupes();
          await _envoyerGroupe(g);
        }
      } while (_aRevoir);
    } finally {
      _verificationEnCours = false;
    }
  }

  Future<void> _envoyerGroupe(_GroupeEnvoi g) async {
    if (g.fileIds.isEmpty) return;
    try {
      await _publier(
        g.conversationId,
        await _creerPartage(g.conversationId,
            ids: g.fileIds, title: g.title, noSave: g.noSave, known: _fichiersDesGroupes),
      );
    } catch (e) {
      debugPrint('[Coffre] envoi groupé dans la discussion ${g.conversationId} impossible : $e');
    } finally {
      g.fileIds.forEach(_fichiersDesGroupes.remove);
    }
  }

  // ── Ce que l'on reçoit (lots 3 et 9) ─────────────────────────────────────

  final Map<int, SafeboxShareInfo> _cartes = {};
  final Map<int, Future<SafeboxShareInfo?>> _cartesEnCours = {};

  /// État connu d'une carte, sans réseau.
  SafeboxShareInfo? shareInfoCached(int shareId) => _cartes[shareId];

  /// État d'une carte (disponible, aperçu, clé…). Null si le partage n'est pas
  /// visible (plus membre de la discussion, partage inconnu).
  Future<SafeboxShareInfo?> shareInfo(int shareId, {bool refresh = false}) {
    if (!refresh && _cartes.containsKey(shareId)) return Future.value(_cartes[shareId]);
    return _cartesEnCours.putIfAbsent(shareId, () async {
      try {
        final info = await _api.fetchSafeboxShare(shareId);
        _cartes[shareId] = info;
        if (!info.available) unawaited(offline.drop(shareId));
        notifyListeners();
        return info;
      } on TalkyException catch (e) {
        if (e.statusCode == 404) {
          unawaited(offline.drop(shareId));
          return null;
        }
        rethrow;
      } finally {
        _cartesEnCours.remove(shareId);
      }
    });
  }

  /// Les éléments reçus par un partage, enregistrés pour le téléchargement groupé.
  final Map<int, SafeboxShareItem> _elementsRecus = {};

  /// Tous les éléments d'un partage (500 au plus, par pages de 100).
  Future<List<SafeboxShareItem>> shareItems(int shareId) async {
    final out = <SafeboxShareItem>[];
    int? curseur;
    do {
      final page = await _api.fetchSafeboxShareItems(shareId, cursor: curseur);
      out.addAll(page.items);
      curseur = page.nextCursor;
    } while (curseur != null);
    for (final i in out) {
      _elementsRecus[i.localId] = i;
    }
    return out;
  }

  /// Un fichier à lire ou à copier sur le téléphone : le mien, ou un élément
  /// reçu. Pour le lecteur de musique et le téléchargement groupé.
  Future<File> _fichierLocal(SafeboxFile f) {
    final element = f.id < 0 ? _elementsRecus[f.id] : null;
    return element != null ? openReceivedItem(element) : downloads.fetch(f);
  }

  /// « Écouter sans connexion » : les morceaux d'un envoi copiés ici.
  late final SafeboxOfflineShares offline = SafeboxOfflineShares(
    present: hasReceivedItem,
    fetch: downloads.fetchShareItem,
    evict: downloads.evict,
  );

  void _suivreLeMorceau() => offline.nowPlaying(music.current?.id);

  /// Un envoi copié ici, relu sans réseau ; ses morceaux peuvent se jouer.
  Future<SafeboxOfflineShare?> offlineShare(int shareId) async {
    final garde = await offline.read(shareId);
    for (final i in garde?.items ?? const <SafeboxShareItem>[]) {
      _elementsRecus[i.localId] = i;
    }
    return garde;
  }

  /// Un élément reçu à lire dans l'application : la copie privée, sinon celle
  /// de Téléchargements, et seulement en dernier MEGA. Chaque retéléchargement
  /// coûte de la sortie de données et entame le budget du fichier (13/12/2026).
  Future<File> openReceivedItem(SafeboxShareItem item) async {
    final prive = await downloads.cached(item.asFile());
    if (prive != null) return prive;
    final local = await received.readable(-item.localId, name: item.name, size: item.asFile().plainBytes);
    return local ?? await downloads.fetchShareItem(item);
  }

  /// En quittant la visionneuse : les copies faites depuis Téléchargements,
  /// sauf les morceaux en cours de lecture (28/12/2026).
  Future<void> releaseReceivedCopies() => received.releaseReadableCopies(
        except: {
          for (final f in [?music.current, ...music.upNext.take(1)])
            if (f.id < 0) -f.id,
        },
      );

  /// Télécharge un fichier reçu (compte un téléchargement), puis relit la carte.
  Future<File> downloadShare(SafeboxShareInfo info) => _telechargerElement(info.asItem());

  Future<File> _telechargerElement(SafeboxShareItem item) async {
    final f = await downloads.fetchShareItem(item);
    unawaited(shareInfo(item.shareId, refresh: true));
    return f;
  }

  /// Ce que l'on m'a envoyé ; [pending] : pas encore entièrement gardé.
  Future<SafeboxReceivedPage> receivedShares({int? cursor, bool pending = false}) =>
      _api.fetchReceivedSafeboxShares(cursor: cursor, pending: pending);

  /// Le serveur a-t-il le dossier Reçus (migration 133) ?
  bool get hasReceivedRoot => _overview?.rootIds[SafeboxRoot.recus] != null;

  /// Tous les fichiers d'un dossier, pages et sous-dossiers compris, dans
  /// l'ordre où ils s'affichent.
  Future<List<SafeboxFile>> filesIn(int folderId) => _api.fetchSafeboxFilesUnder(folderId);

  /// Les types de fichiers d'un dossier, sous-dossiers compris.
  Future<Set<SafeboxFamily>> familiesIn(SafeboxFolder d) async {
    final contenu = d.summary;
    if (contenu != null) return contenu.families.keys.toSet();
    final seule = d.root.family;
    if (seule != null) return {seule};
    return {for (final f in await filesIn(d.id)) f.family};
  }

  /// Le suivi d'un partage, pour son expéditeur.
  Future<SafeboxShareRecipients> shareRecipients(int shareId) => _api.fetchSafeboxShareRecipients(shareId);

  /// « Retirer le partage » ; la carte le dit ensuite.
  Future<void> revokeShare(int shareId) async {
    await _api.revokeSafeboxShare(shareId);
    await shareInfo(shareId, refresh: true);
  }

  // ── Commentaire d'une photo (privé) ──────────────────────────────────────

  /// Bloc de stockage de l'audio : un seul, l'audio fait au plus 6 Mio.
  static const int _blocAudio = 8 << 20;

  Future<SafeboxNote?> saveNoteText(SafeboxFile file, String? text) => _api.setSafeboxNoteText(file.id, text);

  /// Chiffre l'audio sur le téléphone (clé neuve, format SBX1), l'envoie
  /// directement chez MEGA, puis le fait vérifier par le serveur.
  Future<SafeboxNote?> saveNoteAudio(SafeboxFile file, File audio, int durationMs) async {
    final clair = await audio.readAsBytes();
    final cle = safeboxNewFileKey();
    final plan = safeboxPlanBlock(1, plainSize: clair.length, blockSize: _blocAudio);
    final chiffre = await safeboxEncryptBlock(cle, clair, plan);
    final url = await _api.reserveSafeboxNoteAudio(
      file.id,
      size: chiffre.length,
      plainSize: clair.length,
      durationMs: durationMs,
    );
    await _api.putSafeboxBlock(url, chiffre);
    final note = await _api.completeSafeboxNoteAudio(file.id, cle);
    unawaited(refreshOverview());
    return note;
  }

  Future<SafeboxNote?> deleteNoteAudio(SafeboxFile file) async {
    final note = await _api.deleteSafeboxNoteAudio(file.id);
    unawaited(refreshOverview());
    return note;
  }

  /// L'audio déchiffré dans un fichier temporaire, pour l'écouter. Le
  /// lecteur le supprime en se fermant.
  Future<File> noteAudioFile(int fileId, SafeboxNoteAudio audio) async {
    final recu = BytesBuilder(copy: false);
    await _api.getSafeboxBlock(audio.url, onBytes: recu.add);
    final plan = safeboxPlanBlock(1, plainSize: audio.plainBytes, blockSize: _blocAudio);
    final clair = await safeboxDecryptBlock(audio.key, recu.takeBytes(), plan);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/coffre_commentaire_${fileId}_${DateTime.now().millisecondsSinceEpoch}.m4a');
    await f.writeAsBytes(clair, flush: true);
    return f;
  }

  /// Le fichier reçu sur le téléphone : déjà dans Téléchargements, sinon
  /// téléchargé puis copié dans Téléchargements/Alanya (la copie privée est
  /// alors supprimée). `published` dit si la copie vient d'être faite ; si
  /// elle échoue, le fichier reste dans l'application (`saveFailed`).
  Future<({String location, bool published, bool saveFailed})> fetchReceived(SafeboxShareInfo info) =>
      fetchReceivedItem(info.asItem());

  /// Pareil pour un élément reçu : un fichier seul (élément 0) ou un élément d'un lot.
  /// [keepPrivateCopy] : la visionneuse lit encore la copie privée ; c'est elle
  /// qui l'effacera en quittant ce fichier.
  Future<({String location, bool published, bool saveFailed})> fetchReceivedItem(
    SafeboxShareItem item, {
    bool keepPrivateCopy = false,
  }) async {
    final cle = -item.localId;
    final deja = await received.location(cle);
    if (deja != null) return (location: deja, published: false, saveFailed: false);
    final f = await _telechargerElement(item);
    final loc = await received.publish(f, shareId: cle, name: item.name, mime: item.mime, family: item.family);
    if (loc == null) return (location: f.path, published: false, saveFailed: true);
    if (!keepPrivateCopy) await downloads.evict(item.localId);
    return (location: loc, published: true, saveFailed: false);
  }

  /// Le fichier reçu est-il déjà sur le téléphone (Téléchargements, ou
  /// dossier de l'application si la copie avait échoué) ?
  Future<bool> hasReceived(SafeboxShareInfo info) => hasReceivedItem(info.asItem());

  Future<bool> hasReceivedItem(SafeboxShareItem item) async =>
      await received.location(-item.localId) != null || await downloads.cached(item.asFile()) != null;

  /// Garde dans mon coffre un fichier reçu, ou un élément d'un lot ([itemId]).
  Future<SafeboxFile> saveShare(int shareId, {int itemId = 0}) async {
    final f = await _api.saveSafeboxShare(shareId, itemId: itemId);
    await shareInfo(shareId, refresh: true);
    unawaited(refreshOverview());
    return f;
  }

  /// Garde un lot, ou seulement [itemIds], avec ses sous-dossiers : un dossier
  /// dans Reçus, ou celui où il est déjà en partie.
  Future<SafeboxFolder> saveShareBatch(int shareId, {List<int>? itemIds}) async {
    final album = await _api.saveSafeboxShareBatch(shareId, itemIds: itemIds);
    await shareInfo(shareId, refresh: true);
    unawaited(refreshOverview());
    return album;
  }

  @override
  void dispose() {
    _reseau?.cancel();
    _batterie?.cancel();
    _cycle?.dispose();
    _minuterie?.cancel();
    _battement?.cancel();
    uploads.removeListener(_surveillerGroupes);
    backup.progress.removeListener(notifyListeners);
    backup.progress.removeListener(_suivrePremierPlan);
    _abonnementPartages.cancel();
    _abonnement.cancel();
    uploads.removeListener(notifyListeners);
    uploads.removeListener(_suivrePremierPlan);
    unawaited(_premierPlan.stop());
    downloads.removeListener(exports.refresh);
    downloads.removeListener(notifyListeners);
    exports.removeListener(notifyListeners);
    exports.dispose();
    _notificationMusique?.dispose();
    unawaited(_repriseMusique?.close());
    music.removeListener(_suivreLeMorceau);
    music.dispose();
    offline.dispose();
    uploads.dispose();
    downloads.dispose();
    super.dispose();
  }
}

/// Le serveur vu par la sauvegarde automatique.
class _ApiSauvegarde implements SafeboxBackupApi {
  _ApiSauvegarde(this._api);
  final TalkyApiClient _api;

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

/// Plusieurs fichiers du téléphone en route vers une même discussion : la
/// discussion, le titre du lot, et ceux déjà arrivés dans le coffre.
class _GroupeEnvoi {
  _GroupeEnvoi({required this.conversationId, required this.title, this.noSave = false, List<int>? fileIds})
      : fileIds = fileIds ?? [];

  static _GroupeEnvoi? fromJson(dynamic j) {
    if (j is! Map || j['conv'] is! int) return null;
    return _GroupeEnvoi(
      conversationId: j['conv'] as int,
      title: j['title'] is String ? j['title'] as String : '',
      noSave: j['noSave'] == true,
      fileIds: [for (final v in (j['files'] is List ? j['files'] as List : const [])) if (v is int) v],
    );
  }

  final int conversationId;
  final String title;

  /// Le lot partira sans enregistrement.
  final bool noSave;
  final List<int> fileIds;

  Map<String, dynamic> toJson() =>
      {'conv': conversationId, 'title': title, if (noSave) 'noSave': true, 'files': fileIds};
}

/// Alertes d'espace du coffre : une fois par palier (80, 95, 100 %) franchi en
/// montant. Redescendre (fichiers supprimés, Alanya Plus) réarme le palier.
class SafeboxQuotaAlerter {
  SafeboxQuotaAlerter(this.notify);

  final Future<void> Function(int level) notify;
  static const _cle = 'safebox_quota_alert_level_v1';

  /// Palier atteint : 0, 80, 95 ou 100.
  static int levelOf(SafeboxQuota q) {
    if (q.quotaBytes <= 0) return 100;
    final r = q.usedBytes / q.quotaBytes;
    if (r >= 1) return 100;
    if (r >= 0.95) return 95;
    if (r >= 0.8) return 80;
    return 0;
  }

  Future<void> check(SafeboxQuota q) async {
    final prefs = await SharedPreferences.getInstance();
    final niveau = levelOf(q);
    final dernier = prefs.getInt(_cle) ?? 0;
    if (niveau == dernier) return;
    await prefs.setInt(_cle, niveau);
    if (niveau > dernier) await notify(niveau);
  }
}
