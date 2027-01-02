//  La sauvegarde automatique en tâche de fond (lot 10) : WorkManager d'Android
//  réveille l'application toutes les heures environ (réseau non facturé si
//  « Seulement en Wi-Fi », batterie pas faible, et téléphone branché si tout
//  est à compresser « seulement pendant la charge ») pour un passage, comme
//  celui que l'application fait à son ouverture et au retour du Wi-Fi.
//
//  L'application ouverte et la tâche de fond n'envoient jamais en même temps :
//  chacune marque sa présence toutes les minutes ([SafeboxRunLock]). La tâche
//  de fond s'efface si l'application tourne ; l'application ouverte attend la
//  fin d'un passage de fond avant de reprendre les envois.
//
//  WorkManager laisse une dizaine de minutes à chaque passage : un gros envoi
//  reprend au suivant, par blocs (section 04). Depuis le 07/12/2026, quand
//  Android le permet, les envois en route sont confiés à une « suite » en
//  service de premier plan, qui va jusqu'au bout ; et un relais reprend les
//  envois quelques minutes après la fermeture de l'application.
//
//  Depuis le 07/12/2026, la tâche de fond compresse aussi les vidéos et lit les
//  dossiers de documents : ces canaux natifs sont branchés sur chaque moteur
//  Flutter (packages/talky_engine_hook, TalkyApplication), plus seulement sur
//  l'écran principal.

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../../talky_api_client.dart';
import '../../config/canal_app.dart';
import '../../theme/locale_controller.dart';
import '../local_notification_helper.dart' show kNotificationIcon;
import 'safebox_controller.dart';
import 'safebox_foreground.dart';

const String kSafeboxBackupTask = 'alanya.coffre.sauvegarde';

/// Relais (07/12/2026) : l'application passe en arrière-plan pendant des
/// envois ; si elle est fermée, cette tâche reprend les envois dans les
/// minutes qui suivent, au lieu d'attendre le passage horaire.
const String kSafeboxRelayTask = 'alanya.coffre.relais';

/// Délai du relais : plus que la fraîcheur de la présence de l'application
/// ([SafeboxRunLock.fresh]), pour qu'une application fermée ne passe plus
/// pour ouverte.
const Duration kSafeboxRelayDelay = Duration(minutes: 3);

/// La suite (07/12/2026) : un passage de fond (horaire ou relais) qui laisse
/// des envois en route la confie, quand Android le permet
/// ([safeboxBackgroundCanRunLong]), à cette tâche en service de premier plan,
/// qui va jusqu'au bout. Seule elle montre la notification du service : pas
/// d'apparition toutes les heures quand il n'y a rien à envoyer.
const String kSafeboxLongTask = 'alanya.coffre.suite';

/// Qui lance le passage de fond.
enum SafeboxBackgroundMode { periodic, relay, long }

/// La tâche de fond peut-elle tourner jusqu'au bout des envois (07/12/2026) ?
/// Elle passe alors en service de premier plan (notification), sans la
/// limite d'une dizaine de minutes. Depuis Android 12, Android ne le permet
/// à une application fermée que si l'inscrit l'a retirée de l'optimisation
/// de la batterie ; avant Android 12, toujours. Sinon, WorkManager la laisse
/// en tâche ordinaire (environ 10 minutes) : rien ne casse.
Future<bool> safeboxBackgroundCanRunLong() async {
  if (kIsWeb || !Platform.isAndroid) return false;
  try {
    final sdk = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    if (sdk < 31) return true;
    return await Permission.ignoreBatteryOptimizations.isGranted;
  } catch (e) {
    debugPrint('[Sauvegarde] durée de la tâche de fond inconnue : $e');
    return false;
  }
}

/// Le service de premier plan de la tâche de fond : même canal et même
/// numéro que [SafeboxBackgroundNotice], qui y met ensuite l'avancement.
ForegroundServiceConfig _premierPlanDeFond() {
  final l10n = resolveL10n();
  return ForegroundServiceConfig(
    notificationTitle: l10n.safeboxBackupTitle,
    notificationText: l10n.safeboxBackgroundNotifText,
    notificationChannelId: SafeboxBackgroundNotice.channelId,
    notificationChannelName: l10n.safeboxNotifChannel,
    notificationId: SafeboxBackgroundNotice.notificationId,
    foregroundServiceType: ForegroundServiceType.dataSync,
  );
}

Constraints _contraintes(SafeboxBackupSettings s, {bool charge = false}) => Constraints(
      networkType: s.wifiOnly ? NetworkType.unmetered : NetworkType.connected,
      requiresBatteryNotLow: true,
      requiresCharging: charge,
    );

/// Qui envoie en ce moment : l'application ouverte ou la tâche de fond.
class SafeboxRunLock {
  static const app = 'safebox_lock_app_v1';
  static const background = 'safebox_lock_background_v1';

  /// Une présence plus vieille ne compte plus (l'autre partie s'est arrêtée).
  static const fresh = Duration(minutes: 2);

  static Future<void> beat(String who) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(who, DateTime.now().millisecondsSinceEpoch);
  }

  static Future<void> release(String who) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(who);
  }

  static Future<bool> held(String who, {DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final t = prefs.getInt(who);
    if (t == null) return false;
    return (now ?? DateTime.now()).millisecondsSinceEpoch - t < fresh.inMilliseconds;
  }
}

/// La notification de la tâche de fond (11/11/2026) : le service de premier
/// plan de l'application n'existe qu'avec elle ouverte, et l'inscrit ne
/// voyait rien pendant que la sauvegarde tournait. Même canal que ce service
/// (`alanya_safebox`, discret). Retirée à la fin du passage ; si Android
/// coupe le passage, elle s'efface seule au bout de 12 minutes.
class SafeboxBackgroundNotice extends SafeboxForeground {
  /// [longRun] : la tâche tourne en service de premier plan, dont c'est la
  /// notification ; elle ne s'efface pas d'elle-même au bout de 12 minutes.
  SafeboxBackgroundNotice({FlutterLocalNotificationsPlugin? plugin, this.longRun = false})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const int notificationId = 7311;
  static const String channelId = 'alanya_safebox';
  static const int _id = notificationId;
  final bool longRun;
  final FlutterLocalNotificationsPlugin _plugin;
  bool _pret = false;
  bool _affichee = false;
  String? _dernier;

  @override
  Future<void> show({
    required String channelName,
    required String title,
    required String text,
    required int percent,
  }) async {
    final cle = '$title|$text|$percent';
    if (_affichee && cle == _dernier) return;
    _dernier = cle;
    try {
      if (!_pret) {
        await _plugin.initialize(const InitializationSettings(android: AndroidInitializationSettings(kNotificationIcon)));
        _pret = true;
      }
      await _plugin.show(
        _id,
        title,
        text,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            channelName,
            importance: Importance.low,
            priority: Priority.low,
            icon: kNotificationIcon,
            ongoing: true,
            autoCancel: false,
            onlyAlertOnce: true,
            silent: true,
            playSound: false,
            enableVibration: false,
            showProgress: true,
            maxProgress: 100,
            progress: percent.clamp(0, 100),
            indeterminate: percent < 0,
            timeoutAfter: longRun ? null : const Duration(minutes: 12).inMilliseconds,
          ),
        ),
      );
      _affichee = true;
    } catch (e) {
      debugPrint('[Sauvegarde] notification de fond impossible : $e');
    }
  }

  Future<void>? _retrait;

  /// Rend le retrait en cours s'il y en a un : la fin du passage l'attend.
  @override
  Future<void> stop() {
    if (!_affichee) return _retrait ?? Future<void>.value();
    _affichee = false;
    _dernier = null;
    return _retrait = _plugin.cancel(_id).catchError((Object _) {});
  }
}

/// À appeler une fois au démarrage de l'application (Android).
Future<void> initSafeboxBackgroundBackup() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await Workmanager().initialize(safeboxBackupDispatcher);
  } catch (e) {
    debugPrint('[Sauvegarde] WorkManager indisponible : $e');
  }
}

/// Les réglages de la sauvegarde automatique, éteinte dans une version qui ne
/// la propose pas ([CanalApp.sauvegardeAutoPermise] : la version Play).
Future<SafeboxBackupSettings> loadSafeboxBackupSettings() async {
  final s = await SafeboxBackupSettings.load();
  if (CanalApp.sauvegardeAutoPermise || !s.enabled) return s;
  await (await SharedPreferences.getInstance()).setBool(_cleAvisArret, true);
  return s.copyWith(enabled: false);
}

const _cleAvisArret = 'safebox_backup_stopped_notice_v1';

/// L'inscrit avait activé la sauvegarde automatique, et cette version ne l'a
/// plus : à lui dire, sinon il croirait ses nouvelles photos à l'abri.
Future<bool> safeboxBackupStoppedNotice() async {
  if (CanalApp.sauvegardeAutoPermise) return false;
  await loadSafeboxBackupSettings();
  return (await SharedPreferences.getInstance()).getBool(_cleAvisArret) ?? false;
}

/// L'avis est lu : il ne revient plus.
Future<void> safeboxBackupStoppedRead() async {
  final s = await SafeboxBackupSettings.load();
  if (s.enabled) await s.copyWith(enabled: false).save();
  await (await SharedPreferences.getInstance()).remove(_cleAvisArret);
}

/// Programme (ou retire) le passage de fond selon les réglages.
Future<void> scheduleSafeboxBackgroundBackup(SafeboxBackupSettings s) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    if (!s.enabled || !CanalApp.sauvegardeAutoPermise) {
      await Workmanager().cancelByUniqueName(kSafeboxBackupTask);
      return;
    }
    await Workmanager().registerPeriodicTask(
      kSafeboxBackupTask,
      kSafeboxBackupTask,
      frequency: const Duration(hours: 1),
      // Tout est à compresser et « seulement pendant la charge » : réveillée
      // seulement téléphone branché (07/12/2026), plus pour rien sur batterie.
      constraints: _contraintes(s, charge: s.waitsForCharging),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  } catch (e) {
    debugPrint('[Sauvegarde] programmation impossible : $e');
  }
}

/// Le relais : programmé quand l'application passe en arrière-plan pendant
/// des envois ([kSafeboxRelayDelay] plus tard), retiré quand elle revient.
Future<void> scheduleSafeboxRelay(SafeboxBackupSettings s) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await Workmanager().registerOneOffTask(
      kSafeboxRelayTask,
      kSafeboxRelayTask,
      initialDelay: kSafeboxRelayDelay,
      constraints: _toutReseau,
      existingWorkPolicy: ExistingWorkPolicy.keep,
    );
  } catch (e) {
    debugPrint('[Sauvegarde] relais impossible : $e');
  }
}

/// Tout réseau : les envois « seulement en Wi-Fi » attendent le Wi-Fi
/// d'eux-mêmes, les autres (ajouts à la main) partent.
final Constraints _toutReseau = Constraints(networkType: NetworkType.connected, requiresBatteryNotLow: true);

/// Confie les envois en route à la suite, en service de premier plan.
Future<void> _programmerSuite() async {
  try {
    await Workmanager().registerOneOffTask(
      kSafeboxLongTask,
      kSafeboxLongTask,
      constraints: _toutReseau,
      // Déjà programmée ou en cours : elle s'en charge.
      existingWorkPolicy: ExistingWorkPolicy.keep,
      foregroundServiceConfig: _premierPlanDeFond(),
    );
  } catch (e) {
    debugPrint('[Sauvegarde] suite impossible : $e');
  }
}

Future<void> cancelSafeboxRelay() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await Workmanager().cancelByUniqueName(kSafeboxRelayTask);
  } catch (e) {
    debugPrint('[Sauvegarde] retrait du relais : $e');
  }
}

/// Des envois attendent-ils (en file, en cours, en attente du réseau) ?
Future<bool> safeboxUploadsPending(SafeboxJobStore store) async {
  final jobs = await store.loadJobs();
  return jobs.any((j) =>
      j.state == SafeboxUploadState.queued ||
      j.state == SafeboxUploadState.running ||
      j.state == SafeboxUploadState.waitingNetwork ||
      j.state == SafeboxUploadState.waitingWifi);
}

@pragma('vm:entry-point')
void safeboxBackupDispatcher() {
  Workmanager().executeTask((task, _) async {
    final mode = switch (task) {
      kSafeboxBackupTask => SafeboxBackgroundMode.periodic,
      kSafeboxRelayTask => SafeboxBackgroundMode.relay,
      kSafeboxLongTask => SafeboxBackgroundMode.long,
      _ => null,
    };
    if (mode == null) return true;
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    try {
      await runSafeboxBackgroundPass(mode: mode);
    } catch (e) {
      debugPrint('[Sauvegarde] passage de fond interrompu : $e');
    }
    return true;
  });
}

/// Un passage de fond : la session de l'application, un passage de
/// sauvegarde, puis les envois jusqu'à la fin du temps accordé.
///
/// - [SafeboxBackgroundMode.periodic] (toutes les heures) et
///   [SafeboxBackgroundMode.relay] (après la fermeture de l'application) :
///   environ 9 minutes. Des envois encore en route et Android qui le permet :
///   ils sont confiés aussitôt à la suite (07/12/2026).
/// - [SafeboxBackgroundMode.long] (la suite) : en service de premier plan,
///   jusqu'au bout des envois, 5 heures au plus (Android 15 en accorde 6 par
///   jour).
///
/// Le relais, l'application encore ouverte (en arrière-plan) avec des envois
/// en route, se reprogramme, pour prendre la suite si elle est fermée ensuite.
Future<void> runSafeboxBackgroundPass({Duration? budget, SafeboxBackgroundMode mode = SafeboxBackgroundMode.periodic}) async {
  final reglages = await loadSafeboxBackupSettings();
  // Le relais et la suite finissent aussi les ajouts à la main.
  if (!reglages.enabled && mode == SafeboxBackgroundMode.periodic) return;
  if (await SafeboxRunLock.held(SafeboxRunLock.app)) {
    if (mode == SafeboxBackgroundMode.relay && await safeboxUploadsPending(PrefsSafeboxJobStore())) {
      await scheduleSafeboxRelay(reglages);
    }
    return;
  }
  // Un autre passage de fond tourne déjà : jamais deux envois du même fichier.
  if (await SafeboxRunLock.held(SafeboxRunLock.background)) return;
  final peutLong = await safeboxBackgroundCanRunLong();
  final long = mode == SafeboxBackgroundMode.long && peutLong;
  budget ??= long ? const Duration(hours: 5) : const Duration(minutes: 9);
  var suite = false;
  final api = TalkyApiClient();
  // Renouveler la session ici ne gêne pas l'application : le serveur ne
  // retire pas l'ancien jeton de renouvellement.
  if (!await api.refreshSessionFromStorage()) return;
  final fin = DateTime.now().add(budget);
  await SafeboxRunLock.beat(SafeboxRunLock.background);
  final battement = Timer.periodic(const Duration(minutes: 1), (_) {
    unawaited(SafeboxRunLock.beat(SafeboxRunLock.background));
  });
  final avis = SafeboxBackgroundNotice(longRun: long);
  final c = SafeboxController(api: api, foreground: avis);
  // L'application s'ouvre (15/12/2026) : ce passage lui rend la main. Plus
  // de nouveau fichier préparé, envois arrêtés et enregistrés « en file »
  // (elle les reprend), puis la présence est levée. Vérifié toutes les 5 s,
  // y compris pendant la préparation (compression), qui pouvait durer des
  // minutes, voire des heures pour une première sauvegarde.
  var appOuverte = false;
  Future<void>? rendu;
  Future<void> rendreLaMain() => rendu ??= c.uploads.halt();
  final guet = Timer.periodic(const Duration(seconds: 5), (_) async {
    if (appOuverte || !await SafeboxRunLock.held(SafeboxRunLock.app)) return;
    appOuverte = true;
    unawaited(rendreLaMain());
  });
  try {
    await c.loadBackupSettings();
    await c.refreshOverview();
    // Les envois gardés chargés avant le passage, qui les consulte.
    await c.uploads.reload();
    unawaited(c.uploads.resumeAll());
    // WorkManager ne lance ce passage que sur un réseau permis par les réglages.
    unawaited(c.uploads.resumeWaitingWifi());
    // Plus de nouvelle compression dans les 3 dernières minutes : une vidéo
    // coupée par Android en pleine conversion serait à refaire. Le relais ne
    // fait que reprendre les envois (la sauvegarde désactivée entre-temps
    // n'empêche pas de finir ce que l'inscrit a lancé).
    if (reglages.enabled) {
      await c.runBackup(stopAt: fin.subtract(const Duration(minutes: 3)), shouldStop: () => appOuverte);
    }
    // Android le permet : la suite va jusqu'au bout, en service de premier
    // plan, plutôt que quelques minutes ici.
    suite = !appOuverte && !long && peutLong && c.uploads.jobs.any((j) =>
        j.state == SafeboxUploadState.queued || j.state == SafeboxUploadState.running);
    while (!suite && !appOuverte && DateTime.now().isBefore(fin)) {
      final actifs = c.uploads.jobs.where((j) =>
          j.state == SafeboxUploadState.queued || j.state == SafeboxUploadState.running);
      if (actifs.isEmpty) break;
      // L'application vient de s'ouvrir : elle prend la suite.
      if (await SafeboxRunLock.held(SafeboxRunLock.app)) {
        appOuverte = true;
        break;
      }
      await Future<void>.delayed(const Duration(seconds: 5));
    }
    // Un envoi coupé ici reprend au passage suivant, ou à l'ouverture de
    // l'application, par blocs.
  } finally {
    guet.cancel();
    // Les envois arrêtés et enregistrés AVANT de lever la présence, quelle
    // que soit la fin du passage : l'application (ou la suite) relit la
    // liste juste après, avec chaque réservation déjà faite.
    try {
      await rendreLaMain().timeout(const Duration(seconds: 45));
    } catch (e) {
      debugPrint('[Sauvegarde] envois de fond non arrêtés à temps : $e');
    }
    battement.cancel();
    await SafeboxRunLock.release(SafeboxRunLock.background);
    c.dispose();
    // Retirée avant que le processus s'arrête (dispose ne l'attend pas).
    await avis.stop();
  }
  // Après la levée de la présence : la suite ne doit pas croire qu'un autre
  // passage tourne encore.
  if (suite) await _programmerSuite();
}
