//  La sauvegarde automatique du coffre (lot 10, conception section 03,
//  décisions du 24/10/2026) : comme Google Photos, le coffre copie lui-même
//  les photos, vidéos, audios et documents du téléphone, une fois que
//  l'inscrit l'a autorisé. Dans un seul sens : rien n'est supprimé du
//  téléphone, et ce que l'inscrit supprime du coffre n'y revient pas.
//
//  Ce fichier ne touche ni au téléphone ni au réseau : il décide. La galerie
//  et les dossiers de documents passent par [SafeboxDeviceSource]
//  (safebox_device_media.dart), le serveur par [SafeboxBackupApi], l'envoi
//  par [SafeboxBackupEngine.enqueue] (le gestionnaire d'envois du coffre).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'quality.dart';

// ── Réglages ─────────────────────────────────────────────────────────────────

/// Un dossier de documents choisi par l'inscrit dans le sélecteur d'Android
/// (choix « b » du 24/10/2026) : l'adresse `content://` de l'arborescence.
class SafeboxDocumentFolder {
  const SafeboxDocumentFolder({required this.uri, required this.name});

  static SafeboxDocumentFolder? fromJson(dynamic j) {
    if (j is! Map || j['uri'] is! String) return null;
    return SafeboxDocumentFolder(uri: j['uri'] as String, name: '${j['name'] ?? ''}');
  }

  final String uri;
  final String name;

  Map<String, dynamic> toJson() => {'uri': uri, 'name': name};

  @override
  bool operator ==(Object other) => other is SafeboxDocumentFolder && other.uri == uri;

  @override
  int get hashCode => uri.hashCode;
}

class SafeboxBackupSettings {
  const SafeboxBackupSettings({
    this.enabled = false,
    this.families = const {SafeboxFamily.photos, SafeboxFamily.videos, SafeboxFamily.documents},
    this.galleryFolders = const {},
    this.documentFolders = const [],
    this.since,
    this.quality = const {},
    this.wifiOnly = true,
    this.chargingOnly = true,
    this.removeFromPhone = false,
    this.removeAfterDays = 30,
  });

  static const _cle = 'safebox_backup_settings_v1';

  /// Activée par l'inscrit (écrans d'activation).
  final bool enabled;

  /// Les types sauvegardés.
  final Set<SafeboxFamily> families;

  /// Les dossiers de la galerie (photos et vidéos) retenus, par identifiant.
  final Set<String> galleryFolders;

  /// Les dossiers de documents choisis.
  final List<SafeboxDocumentFolder> documentFolders;

  /// « À partir d'aujourd'hui » : les fichiers plus anciens restent sur le
  /// téléphone. Null : tout l'historique.
  final DateTime? since;

  /// Un format par type (les documents partent toujours tels quels). Absent :
  /// Original.
  final Map<SafeboxFamily, SafeboxQuality> quality;

  /// « Seulement en Wi-Fi » : cochée par défaut.
  final bool wifiOnly;

  /// « Compresser seulement pendant la charge » : cochée par défaut.
  final bool chargingOnly;

  /// « Retirer du téléphone après la sauvegarde » (11/11/2026), décochée par
  /// défaut : les photos et vidéos sauvegardées vont à la corbeille du
  /// téléphone, après une confirmation d'Android par lot. Depuis le
  /// 07/12/2026, aussi celles gardées en HD ou Compressé (l'inscrit en est
  /// prévenu) ; avant, en Original seulement.
  final bool removeFromPhone;

  /// Seulement celles plus vieilles que ce nombre de jours (30, 7) ; 0 : dès
  /// la sauvegarde. Les récentes, qu'on regarde et qu'on montre souvent sans
  /// réseau, restent sur le téléphone.
  final int removeAfterDays;

  SafeboxQuality qualityOf(SafeboxFamily f) =>
      f == SafeboxFamily.documents ? SafeboxQuality.original : quality[f] ?? SafeboxQuality.original;

  /// Rien ne peut partir hors de la charge : « Compresser seulement pendant
  /// la charge » et tous les types retenus en HD ou Compressé. La tâche de
  /// fond ne se réveille alors que téléphone branché (07/12/2026) ; avant,
  /// elle tournait toutes les heures pour tout remettre à plus tard.
  bool get waitsForCharging =>
      chargingOnly && families.isNotEmpty && families.every((f) => qualityOf(f) != SafeboxQuality.original);

  SafeboxBackupSettings copyWith({
    bool? enabled,
    Set<SafeboxFamily>? families,
    Set<String>? galleryFolders,
    List<SafeboxDocumentFolder>? documentFolders,
    DateTime? since,
    bool clearSince = false,
    Map<SafeboxFamily, SafeboxQuality>? quality,
    bool? wifiOnly,
    bool? chargingOnly,
    bool? removeFromPhone,
    int? removeAfterDays,
  }) =>
      SafeboxBackupSettings(
        enabled: enabled ?? this.enabled,
        families: families ?? this.families,
        galleryFolders: galleryFolders ?? this.galleryFolders,
        documentFolders: documentFolders ?? this.documentFolders,
        since: clearSince ? null : since ?? this.since,
        quality: quality ?? this.quality,
        wifiOnly: wifiOnly ?? this.wifiOnly,
        chargingOnly: chargingOnly ?? this.chargingOnly,
        removeFromPhone: removeFromPhone ?? this.removeFromPhone,
        removeAfterDays: removeAfterDays ?? this.removeAfterDays,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'families': [for (final f in families) f.name],
        'galleryFolders': galleryFolders.toList(),
        'documentFolders': [for (final d in documentFolders) d.toJson()],
        if (since != null) 'since': since!.toUtc().toIso8601String(),
        'quality': {for (final e in quality.entries) e.key.name: e.value.name},
        'wifiOnly': wifiOnly,
        'chargingOnly': chargingOnly,
        'removeFromPhone': removeFromPhone,
        'removeAfterDays': removeAfterDays,
      };

  factory SafeboxBackupSettings.fromJson(Map<String, dynamic> j) {
    final q = j['quality'] is Map ? j['quality'] as Map : const {};
    return SafeboxBackupSettings(
      enabled: j['enabled'] == true,
      families: {
        for (final v in (j['families'] is List ? j['families'] as List : const []))
          if (v is String && SafeboxFamily.values.any((f) => f.name == v)) SafeboxFamily.fromName(v),
      },
      galleryFolders: {for (final v in (j['galleryFolders'] is List ? j['galleryFolders'] as List : const [])) '$v'},
      documentFolders: [
        for (final v in (j['documentFolders'] is List ? j['documentFolders'] as List : const []))
          ?SafeboxDocumentFolder.fromJson(v),
      ],
      since: j['since'] is String ? DateTime.tryParse(j['since'] as String) : null,
      quality: {
        for (final f in SafeboxFamily.values)
          if (q[f.name] is String) f: SafeboxQuality.fromName(q[f.name] as String),
      },
      wifiOnly: j['wifiOnly'] != false,
      chargingOnly: j['chargingOnly'] != false,
      removeFromPhone: j['removeFromPhone'] == true,
      removeAfterDays: (j['removeAfterDays'] as num?)?.toInt() ?? 30,
    );
  }

  static Future<SafeboxBackupSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final brut = prefs.getString(_cle);
      if (brut == null) return const SafeboxBackupSettings();
      return SafeboxBackupSettings.fromJson(Map<String, dynamic>.from(jsonDecode(brut) as Map));
    } catch (_) {
      return const SafeboxBackupSettings();
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cle, jsonEncode(toJson()));
  }
}

// ── Le téléphone ─────────────────────────────────────────────────────────────

/// L'accès de l'application à la galerie.
enum SafeboxMediaAccess {
  /// Toute la galerie.
  full,

  /// Android 14 et plus : seulement les photos choisies par l'inscrit. Le
  /// coffre ne sauvegarde que celles-là et propose d'élargir l'accès.
  limited,
  denied,
}

/// Un dossier de la galerie (« Appareil photo », « WhatsApp Images »…).
class SafeboxDeviceFolder {
  const SafeboxDeviceFolder({required this.id, required this.name, required this.count});

  final String id;
  final String name;

  /// Photos et vidéos du dossier.
  final int count;

  /// Coché d'office à l'activation : l'appareil photo et WhatsApp. Les
  /// captures d'écran et les images téléchargées restent au choix.
  bool get checkedByDefault {
    final n = name.toLowerCase();
    return n == 'camera' || n.contains('dcim') || n.contains('appareil photo') || n.contains('whatsapp');
  }
}

/// Un fichier du téléphone que la sauvegarde peut prendre.
class SafeboxDeviceItem {
  const SafeboxDeviceItem({
    required this.key,
    required this.name,
    required this.family,
    required this.size,
    required this.modified,
    this.folder,
    this.width,
    this.height,
    this.durationMs,
  });

  /// Identifiant stable sur ce téléphone : `g:` suivi de l'identifiant de la
  /// galerie, `d:` suivi de l'adresse d'un document.
  final String key;
  final String name;
  final SafeboxFamily family;

  /// En octets ; -1 tant qu'il n'est pas mesuré (une photo de la galerie ne
  /// se mesure qu'en ouvrant son fichier : seulement pour les estimations).
  final int size;
  final DateTime modified;

  /// Son dossier d'origine (« Camera », « WhatsApp Images ») : il suit le
  /// fichier dans le coffre, pour filtrer Photos et Vidéos.
  final String? folder;
  final int? width;
  final int? height;
  final double? durationMs;

  bool get fromGallery => key.startsWith('g:');

  SafeboxDeviceItem withSize(int bytes) => SafeboxDeviceItem(
        key: key,
        name: name,
        family: family,
        size: bytes,
        modified: modified,
        folder: folder,
        width: width,
        height: height,
        durationMs: durationMs,
      );

  /// Le même fichier, rangé dans un autre type (un film trouvé dans un
  /// dossier de documents est une vidéo).
  SafeboxDeviceItem withFamily(SafeboxFamily f) => SafeboxDeviceItem(
        key: key,
        name: name,
        family: f,
        size: size,
        modified: modified,
        folder: folder,
        width: width,
        height: height,
        durationMs: durationMs,
      );

  SafeboxMediaFacts get facts =>
      SafeboxMediaFacts(sizeBytes: size, width: width, height: height, durationMs: durationMs);
}

/// La galerie, les dossiers de documents et la mémoire du téléphone.
abstract class SafeboxDeviceSource {
  Future<SafeboxMediaAccess> access();
  Future<SafeboxMediaAccess> requestAccess();

  /// Les dossiers de photos et vidéos de la galerie.
  Future<List<SafeboxDeviceFolder>> galleryFolders();

  /// Photos, vidéos (dans [folderIds]) et audios (tous) du téléphone, modifiés
  /// depuis [since] ; mesurés seulement avec [withSizes] (plus lent).
  Future<List<SafeboxDeviceItem>> galleryItems({
    required Set<String> folderIds,
    required Set<SafeboxFamily> families,
    DateTime? since,
    bool withSizes = false,
  });

  /// Le sélecteur de dossiers d'Android ; null si l'inscrit renonce.
  Future<SafeboxDocumentFolder?> pickDocumentFolder();
  Future<List<SafeboxDeviceItem>> documentItems(SafeboxDocumentFolder folder, {DateTime? since});

  /// Le fichier, lisible : l'original de la galerie (localisation comprise),
  /// ou une copie temporaire d'un document (à supprimer après usage).
  Future<File?> open(SafeboxDeviceItem item);

  /// Retire ces fichiers du téléphone (Android demande lui-même la
  /// confirmation, une fois pour le lot). Rend les clés retirées.
  Future<Set<String>> delete(List<SafeboxDeviceItem> items);

  /// Envoie ces photos et vidéos (numéros de la galerie d'Android) à la
  /// corbeille du téléphone (Android 11 et plus ; avant, supprimées), après
  /// une seule confirmation. Rend les numéros retirés.
  Future<Set<String>> trashMedia(List<String> mediaIds);

  /// Mémoire du téléphone : libre et totale, en octets.
  Future<({int free, int total})?> storage();
}

// ── Empreinte de l'original ──────────────────────────────────────────────────

/// Morceaux lus au début et à la fin d'un fichier pour son empreinte.
const int kSafeboxFingerprintChunk = 256 * 1024;

/// Empreinte de l'original d'un fichier (64 caractères hexadécimaux) : sa
/// taille, ses 256 premiers Kio et ses 256 derniers, sous SHA-256. Assez pour
/// reconnaître un fichier sans lire une vidéo de 1 Go en entier. Le serveur la
/// lie au compte avant de la garder.
Future<String> safeboxSourceFingerprint(String path) => Isolate.run(() => safeboxSourceFingerprintSync(path));

String safeboxSourceFingerprintSync(String path) {
  final f = File(path).openSync();
  try {
    final taille = f.lengthSync();
    final entete = ByteData(12)
      ..setUint32(0, 0x53424631) // « SBF1 »
      ..setUint64(4, taille);
    final debut = f.readSync(kSafeboxFingerprintChunk);
    final morceaux = <List<int>>[entete.buffer.asUint8List(), debut];
    if (taille > kSafeboxFingerprintChunk) {
      final depart = taille - kSafeboxFingerprintChunk > kSafeboxFingerprintChunk ? taille - kSafeboxFingerprintChunk : kSafeboxFingerprintChunk;
      f.setPositionSync(depart);
      morceaux.add(f.readSync(kSafeboxFingerprintChunk));
    }
    return sha256.convert(morceaux.expand((m) => m).toList()).toString();
  } finally {
    f.closeSync();
  }
}

// ── Estimations (écran « Qualité » de l'activation) ──────────────────────────

/// Le nombre et le poids d'une sélection, par type et par format.
class SafeboxBackupEstimate {
  const SafeboxBackupEstimate({required this.counts, required this.bytes});

  final Map<SafeboxFamily, int> counts;

  /// Poids probable par type et par format (les documents : Original seul).
  final Map<SafeboxFamily, Map<SafeboxQuality, int>> bytes;

  int countOf(SafeboxFamily f) => counts[f] ?? 0;
  int bytesOf(SafeboxFamily f, SafeboxQuality q) => bytes[f]?[q] ?? 0;

  /// Le total avec un format par type.
  int total(SafeboxQuality Function(SafeboxFamily f) qualityOf) =>
      SafeboxFamily.values.fold(0, (s, f) => s + bytesOf(f, f == SafeboxFamily.documents ? SafeboxQuality.original : qualityOf(f)));

  static SafeboxBackupEstimate of(Iterable<SafeboxDeviceItem> items) {
    final counts = <SafeboxFamily, int>{};
    final bytes = <SafeboxFamily, Map<SafeboxQuality, int>>{};
    for (final it in items) {
      counts[it.family] = (counts[it.family] ?? 0) + 1;
      final parFormat = bytes.putIfAbsent(it.family, () => {});
      for (final q in SafeboxQuality.values) {
        final n = switch (it.family) {
          SafeboxFamily.photos => safeboxEstimatePhotoBytes(it.facts, q),
          SafeboxFamily.videos => safeboxEstimateVideoBytes(it.facts, q, hevc: true),
          SafeboxFamily.audios => safeboxEstimateAudioBytes(it.facts, q),
          SafeboxFamily.documents => it.size,
        };
        parFormat[q] = (parFormat[q] ?? 0) + n;
      }
    }
    return SafeboxBackupEstimate(counts: counts, bytes: bytes);
  }
}

/// Présélection du 24/10/2026 : Original si tout tient dans l'espace libre,
/// sinon HD.
SafeboxQuality safeboxBackupPreselect(SafeboxBackupEstimate e, int freeBytes) =>
    e.total((_) => SafeboxQuality.original) <= freeBytes ? SafeboxQuality.original : SafeboxQuality.hd;

/// Une vidéo de plus de 1 Go en Original passe en HD (limite d'un fichier).
SafeboxQuality safeboxBackupQualityFor(SafeboxDeviceItem item, SafeboxQuality wanted, int maxFileBytes) {
  if (wanted == SafeboxQuality.original && item.family == SafeboxFamily.videos && item.size > maxFileBytes) {
    return SafeboxQuality.hd;
  }
  return wanted;
}

// ── Ce que la sauvegarde a déjà fait ─────────────────────────────────────────

/// Ce que la sauvegarde sait d'un fichier du téléphone.
enum SafeboxBackupState {
  /// Dans le coffre.
  saved,

  /// Supprimé du coffre par l'inscrit : ne plus sauvegarder.
  skip,

  /// Confié au gestionnaire d'envois.
  queued,

  /// Envoi annulé par l'inscrit (07/12/2026) : ne repart pas de lui-même ;
  /// « Les renvoyer » ([SafeboxBackupEngine.resendCancelled]) le relance.
  /// Modifié sur l'appareil, il repart comme un fichier neuf.
  cancelled,
}

class SafeboxBackupRecord {
  const SafeboxBackupRecord({
    required this.state,
    required this.size,
    required this.modifiedMs,
    this.fp,
    this.quality,
    this.jobId,
    this.attempts = 0,
  });

  static SafeboxBackupRecord? fromJson(dynamic j) {
    if (j is! Map) return null;
    final etat = SafeboxBackupState.values.where((s) => s.name == j['s']).firstOrNull;
    if (etat == null) return null;
    return SafeboxBackupRecord(
      state: etat,
      size: (j['n'] as num?)?.toInt() ?? 0,
      modifiedMs: (j['m'] as num?)?.toInt() ?? 0,
      fp: j['fp'] as String?,
      quality: j['q'] is String ? SafeboxQuality.fromName(j['q'] as String) : null,
      jobId: j['j'] as String?,
      attempts: (j['a'] as num?)?.toInt() ?? 0,
    );
  }

  final SafeboxBackupState state;

  /// Taille et date du fichier quand il a été vu : changés, il est revu.
  final int size;
  final int modifiedMs;
  final String? fp;

  /// Le format dans lequel il est parti (« Libérer la mémoire du téléphone »
  /// ne propose que l'Original).
  final SafeboxQuality? quality;
  final String? jobId;

  /// Envois lancés pour cette version du fichier (11/11/2026) : un envoi
  /// perdu ou en échec est relancé, jusqu'à [SafeboxBackupEngine.maxAttempts].
  final int attempts;

  /// Le même fichier qu'à son dernier passage : même date et, s'il est
  /// mesuré, même taille.
  bool matches(SafeboxDeviceItem it) =>
      (it.size < 0 || it.size == size) && it.modified.millisecondsSinceEpoch == modifiedMs;

  SafeboxBackupRecord copyWith({SafeboxBackupState? state, SafeboxQuality? quality}) => SafeboxBackupRecord(
        state: state ?? this.state,
        size: size,
        modifiedMs: modifiedMs,
        fp: fp,
        quality: quality ?? this.quality,
        jobId: jobId,
        attempts: attempts,
      );

  Map<String, dynamic> toJson() => {
        's': state.name,
        'n': size,
        'm': modifiedMs,
        'fp': ?fp,
        'q': ?quality?.name,
        'j': ?jobId,
        if (attempts > 0) 'a': attempts,
      };
}

/// Où la sauvegarde garde ce qu'elle a fait (le téléphone le garde aussi
/// pour ne pas tout redemander au serveur à chaque passage).
abstract class SafeboxBackupStore {
  Future<Map<String, SafeboxBackupRecord>> load();
  Future<void> save(Map<String, SafeboxBackupRecord> records);
}

class PrefsSafeboxBackupStore implements SafeboxBackupStore {
  static const _cle = 'safebox_backup_records_v1';

  @override
  Future<Map<String, SafeboxBackupRecord>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Une autre partie de l'application (la tâche de fond) a pu écrire.
      await prefs.reload();
      final d = jsonDecode(prefs.getString(_cle) ?? '{}');
      if (d is! Map) return {};
      return {
        for (final e in d.entries)
          if (SafeboxBackupRecord.fromJson(e.value) case final r?) '${e.key}': r,
      };
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> save(Map<String, SafeboxBackupRecord> records) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cle, jsonEncode({for (final e in records.entries) e.key: e.value.toJson()}));
  }
}

// ── Le serveur ───────────────────────────────────────────────────────────────

/// Ce que le coffre a d'un original (`POST /api/safebox/backup/check`).
enum SafeboxBackupCheck { saved, elsewhere, uploading, skip, unknown }

/// La réponse pour une empreinte : son état et, s'il est dans le coffre, si
/// une copie y est en Original (null : serveur d'avant le 11/11/2026).
class SafeboxBackupStatus {
  const SafeboxBackupStatus(this.state, {this.original});
  final SafeboxBackupCheck state;
  final bool? original;
}

abstract class SafeboxBackupApi {
  /// Empreintes → état ; `link` ajoute sans copie au dossier de son type ce
  /// qui n'est qu'ailleurs (un album).
  Future<Map<String, SafeboxBackupStatus>> check(List<String> fps, {bool link = true});
  Future<void> skip(List<String> fps);
}

// ── Le moteur ────────────────────────────────────────────────────────────────

/// Un fichier à envoyer, avec son format et son empreinte.
class SafeboxBackupUpload {
  const SafeboxBackupUpload({required this.item, required this.file, required this.quality, required this.fp});
  final SafeboxDeviceItem item;
  final File file;
  final SafeboxQuality quality;
  final String fp;
}

/// Où en est la sauvegarde (11/11/2026) : de quoi dessiner une barre qui
/// n'avance que dans un sens, sur tous les fichiers retenus.
class SafeboxBackupProgress {
  const SafeboxBackupProgress({
    this.total = 0,
    this.done = 0,
    this.listing = false,
    this.checked = 0,
    this.toCheck = 0,
    this.unreadable = 0,
  });

  /// Fichiers du téléphone retenus par les réglages.
  final int total;

  /// Ceux qui n'ont plus rien à faire : dans le coffre, ou supprimés du
  /// coffre par l'inscrit.
  final int done;

  /// Le passage cherche les fichiers du téléphone (galerie, dossiers).
  final bool listing;

  /// Pendant un passage : fichiers examinés (lus, empreinte, compression)
  /// sur ceux à examiner.
  final int checked;
  final int toCheck;

  /// Retenus mais illisibles au dernier essai (fichier dans le cloud,
  /// supprimé entre-temps, droit retiré) : hors du compte, sinon la barre
  /// n'atteignait jamais la fin (11/11/2026). Réessayés à chaque passage.
  final int unreadable;

  int get remaining => total > done ? total - done : 0;
  bool get analysing => toCheck > 0 && checked < toCheck;
  bool get complete => !listing && remaining == 0;

  SafeboxBackupProgress copyWith({int? total, int? done, bool? listing, int? checked, int? toCheck, int? unreadable}) =>
      SafeboxBackupProgress(
        total: total ?? this.total,
        done: done ?? this.done,
        listing: listing ?? this.listing,
        checked: checked ?? this.checked,
        toCheck: toCheck ?? this.toCheck,
        unreadable: unreadable ?? this.unreadable,
      );
}

/// Pourquoi un passage s'est arrêté avant la fin.
enum SafeboxBackupStop { none, disabled, noAccess, spaceFull, busy }

/// Ce qu'a fait un passage.
class SafeboxBackupReport {
  const SafeboxBackupReport({
    this.seen = 0,
    this.alreadySaved = 0,
    this.skipped = 0,
    this.queued = 0,
    this.waitingCharge = 0,
    this.noRoom = 0,
    this.stop = SafeboxBackupStop.none,
  });

  /// Fichiers du téléphone retenus par les réglages.
  final int seen;

  /// Déjà dans le coffre (dont ceux ajoutés sans copie depuis un album).
  final int alreadySaved;
  final int skipped;
  final int queued;

  /// À compresser, en attente de la charge.
  final int waitingCharge;

  /// Trop gros pour la place qui restait : revus quand de la place se libère.
  final int noRoom;
  final SafeboxBackupStop stop;
}

/// Décide, à chaque passage, ce qui part : ce qui est neuf sur le téléphone,
/// ni déjà dans le coffre, ni supprimé du coffre par l'inscrit, tant que
/// l'espace le permet.
class SafeboxBackupEngine {
  SafeboxBackupEngine({
    required this.device,
    required this.api,
    required this.enqueue,
    required this.freeSpace,
    required this.maxFileBytes,
    required this.charging,
    this.jobAlive,
    this.discardJob,
    this.classify,
    SafeboxBackupStore? store,
    this.batchSize = 100,
  }) : _store = store ?? PrefsSafeboxBackupStore();

  /// Un fichier dont l'envoi s'est perdu ou a échoué repart au plus ce
  /// nombre de fois ; au-delà, il attend qu'il change sur le téléphone.
  static const int maxAttempts = 3;

  final SafeboxDeviceSource device;
  final SafeboxBackupApi api;

  /// Confie un fichier au gestionnaire d'envois ; rend l'identifiant de
  /// l'envoi, ou null s'il n'a pas pu partir.
  final Future<String?> Function(SafeboxBackupUpload upload) enqueue;

  /// Espace libre du coffre, envois en cours déduits ; null s'il est inconnu.
  final Future<int?> Function() freeSpace;
  final int Function() maxFileBytes;

  /// Le téléphone est-il en charge ?
  final Future<bool> Function() charging;
  /// L'envoi [jobId] est-il encore en route (en attente, en cours, en pause,
  /// en attente du Wi-Fi) ? Null : on le suppose (tests, anciens appels).
  final Future<bool> Function(String jobId)? jobAlive;

  /// Retire un envoi en échec avant de relancer son fichier (sa réservation
  /// côté serveur avec) : pas de doublon si l'inscrit le relançait aussi.
  final Future<void> Function(String jobId)? discardJob;

  /// Le type d'un fichier d'après son nom, comme le serveur le range (ses
  /// listes d'extensions). Sert aux fichiers des dossiers de documents : un
  /// film .mkv y est une vidéo, compressée comme les autres (07/12/2026).
  /// Null : tout y reste « documents » (tests, anciens appels).
  final SafeboxFamily Function(String name)? classify;
  final SafeboxBackupStore _store;
  final int batchSize;

  bool _enCours = false;
  bool get running => _enCours;

  /// Où en est la sauvegarde ; null avant le premier passage.
  final ValueNotifier<SafeboxBackupProgress?> progress = ValueNotifier(null);

  /// Les fichiers retenus au dernier passage, et ceux qui n'ont plus rien à faire.
  Set<String> _retenus = {};
  Set<String> _finis = {};

  /// Retenus mais illisibles : gardés d'un passage à l'autre (la barre ne
  /// recule pas au début du suivant), oubliés dès qu'ils se lisent.
  final Set<String> _illisibles = {};

  void _publier({bool? listing, int? checked, int? toCheck}) {
    progress.value = (progress.value ?? const SafeboxBackupProgress()).copyWith(
      total: _retenus.length - _illisibles.length,
      done: _finis.difference(_illisibles).length,
      unreadable: _illisibles.length,
      listing: listing,
      checked: checked,
      toCheck: toCheck,
    );
  }

  /// Les écritures des fiches, une à la fois (11/11/2026) : un passage qui
  /// enregistrait sa copie de la liste effaçait les « arrivé dans le coffre »
  /// notés entre-temps, et ces fichiers restaient « en cours » pour toujours.
  Future<void> _file = Future<void>.value();

  Future<T> _exclusif<T>(Future<T> Function() action) {
    final r = _file.then((_) => action());
    _file = r.then((_) {}, onError: (_) {});
    return r;
  }

  /// Arrivés ou abandonnés pendant un passage, avant que leur fiche soit
  /// enregistrée : appliqués à l'enregistrement du lot.
  final Set<String> _arrives = {};
  final Set<String> _abandonnes = {};
  final Set<String> _annulesPendant = {};

  Future<Map<String, SafeboxBackupRecord>> records() => _store.load();

  /// À reprendre : neuf, changé, ou parti dans un envoi qui n'est plus en
  /// route (perdu, en échec) sans avoir épuisé ses essais.
  Future<bool> _aReprendre(SafeboxBackupRecord? r, SafeboxDeviceItem it) async {
    if (r == null || !r.matches(it)) return true;
    if (r.state != SafeboxBackupState.queued || jobAlive == null) return false;
    final id = r.jobId;
    if (id != null && await jobAlive!(id)) return false;
    return r.attempts < maxAttempts;
  }

  /// Les fichiers du téléphone retenus par ces réglages ; mesurés avec
  /// [withSizes] (estimations, « Libérer la mémoire »).
  ///
  /// Un dossier de documents peut contenir des photos, des vidéos, de la
  /// musique : chacune est rangée dans son type ([classify]) et suit le
  /// réglage de ce type (format, interrupteur). « Documents » ne retient plus
  /// que les vrais documents (07/12/2026 ; avant, tout le dossier partait
  /// tel quel, films compris).
  Future<List<SafeboxDeviceItem>> selection(SafeboxBackupSettings s, {bool withSizes = false}) async {
    final out = <SafeboxDeviceItem>[];
    final galerie = s.families.difference({SafeboxFamily.documents});
    if (galerie.isNotEmpty) {
      out.addAll(await device.galleryItems(
        folderIds: s.galleryFolders,
        families: galerie,
        since: s.since,
        withSizes: withSizes,
      ));
    }
    final ranger = classify;
    // Sans [classify], tout y est document : lus seulement si « Documents » est retenu.
    if (ranger != null ? s.families.isNotEmpty : s.families.contains(SafeboxFamily.documents)) {
      for (final d in s.documentFolders) {
        // Un dossier illisible (droit retiré, canal absent) ne doit pas
        // arrêter la sauvegarde des photos et vidéos (11/11/2026). Depuis le
        // 07/12/2026, la tâche de fond les lit aussi (AlanyaEngineHookPlugin).
        try {
          for (final it in await device.documentItems(d, since: s.since)) {
            final f = ranger?.call(it.name) ?? it.family;
            if (s.families.contains(f)) out.add(f == it.family ? it : it.withFamily(f));
          }
        } catch (e) {
          debugPrint('[Sauvegarde] dossier ${d.name} illisible : $e');
        }
      }
    }
    return out;
  }

  /// Ce qui reste à sauvegarder, pour l'accueil : les fichiers retenus que la
  /// sauvegarde n'a pas encore vus partir, ou dont l'envoi s'est perdu.
  Future<List<SafeboxDeviceItem>> pending(SafeboxBackupSettings s) async {
    final faits = await _store.load();
    return [
      for (final it in await selection(s))
        if (await _aReprendre(faits[it.key], it)) it,
    ];
  }

  /// Un passage complet. [stopAt] : passé cette heure, aucun nouveau fichier
  /// n'est lu ni compressé (la tâche de fond d'Android a une dizaine de
  /// minutes ; coupée en pleine compression, elle perdait le travail du lot).
  /// Le reste attend le passage suivant. [shouldStop] : vrai, aucun nouveau
  /// fichier non plus (la tâche de fond rend la main à l'application qui
  /// s'ouvre, 15/12/2026) ; le fichier en cours de compression finit.
  Future<SafeboxBackupReport> run(SafeboxBackupSettings s, {DateTime? stopAt, bool Function()? shouldStop}) async {
    if (!s.enabled) {
      progress.value = null;
      return const SafeboxBackupReport(stop: SafeboxBackupStop.disabled);
    }
    if (_enCours) return const SafeboxBackupReport(stop: SafeboxBackupStop.busy);
    _enCours = true;
    var vus = 0;
    try {
      progress.value = (progress.value ?? const SafeboxBackupProgress()).copyWith(listing: true, checked: 0, toCheck: 0);
      if (await device.access() == SafeboxMediaAccess.denied && s.documentFolders.isEmpty) {
        return const SafeboxBackupReport(stop: SafeboxBackupStop.noAccess);
      }
      final faits = await _store.load();
      final items = await selection(s);
      // Du plus récent au plus ancien, toutes sources confondues : quand la
      // place manque, ce sont les plus anciens qui attendent.
      final neufs = [for (final it in items) if (await _aReprendre(faits[it.key], it)) it]
        ..sort((a, b) => b.modified.compareTo(a.modified));
      // Les annulés sont hors du compte, comme les illisibles : la barre
      // atteint la fin sans eux.
      _retenus = {
        for (final it in items)
          if (faits[it.key] case final r when r == null || r.state != SafeboxBackupState.cancelled || !r.matches(it)) it.key,
      };
      _illisibles.retainAll(_retenus);
      _finis = {
        for (final it in items)
          if (faits[it.key] case final r?
              when r.matches(it) && r.state != SafeboxBackupState.queued && r.state != SafeboxBackupState.cancelled)
            it.key,
      };
      _publier(listing: false, checked: 0, toCheck: neufs.length);
      var dejaLa = 0, sautes = 0, partis = 0, attenteCharge = 0, sansPlace = 0;
      var libre = await freeSpace();
      final enCharge = await charging();
      // Un même contenu à deux endroits (un film dans la galerie et dans un
      // dossier de documents) : une seule fois par passage. L'autre attend
      // le passage suivant, où le serveur le dit déjà dans le coffre.
      final empreintes = <String>{};
      bool tard() => (shouldStop?.call() ?? false) || (stopAt != null && DateTime.now().isAfter(stopAt));
      for (var i = 0; i < neufs.length; i += batchSize) {
        if (tard()) break;
        final lot = neufs.sublist(i, i + batchSize > neufs.length ? neufs.length : i + batchSize);
        // Les empreintes du lot, puis une seule question au serveur. La place
        // de chacun est retenue à l'ouverture et rendue s'il ne part pas.
        final ouverts = <({SafeboxDeviceItem item, File file, String fp, SafeboxQuality q, int poids})>[];
        for (final it in lot) {
          if (tard()) break;
          vus += 1;
          File? f;
          try {
            // À compresser, hors de la charge : laissé tel quel, sans le lire
            // ni calculer son empreinte (07/12/2026 ; avant, chaque passage
            // sur batterie relisait tout pour le remettre à plus tard).
            if (s.chargingOnly && !enCharge && s.qualityOf(it.family) != SafeboxQuality.original) {
              attenteCharge += 1;
              _publier(checked: vus);
              continue;
            }
            final ancien = faits[it.key];
            if (ancien != null && ancien.state == SafeboxBackupState.queued && ancien.jobId != null) {
              await discardJob?.call(ancien.jobId!);
            }
            f = await device.open(it);
            if (f == null) {
              _illisibles.add(it.key);
              _publier(checked: vus);
              continue;
            }
            _illisibles.remove(it.key);
            _publier(checked: vus);
            final mesure = it.size >= 0 ? it : it.withSize(await f.length());
            final q = safeboxBackupQualityFor(mesure, s.qualityOf(mesure.family), maxFileBytes());
            final poids = switch (mesure.family) {
              SafeboxFamily.photos => safeboxEstimatePhotoBytes(mesure.facts, q),
              SafeboxFamily.videos => safeboxEstimateVideoBytes(mesure.facts, q, hevc: true),
              SafeboxFamily.audios => safeboxEstimateAudioBytes(mesure.facts, q),
              SafeboxFamily.documents => mesure.size,
            };
            // Trop gros pour la place qui reste : les suivants, plus petits,
            // peuvent encore tenir. Pas lu (pas d'empreinte) : il sera revu
            // quand de la place se libère.
            if (libre != null && poids > libre) {
              sansPlace += 1;
              _jeter(f, mesure);
              continue;
            }
            final empreinte = await safeboxSourceFingerprint(f.path);
            if (!empreintes.add(empreinte)) {
              _jeter(f, mesure);
              continue;
            }
            ouverts.add((item: mesure, file: f, fp: empreinte, q: q, poids: poids));
            if (libre != null) libre -= poids;
          } catch (e) {
            debugPrint('[Sauvegarde] ${it.name} illisible : $e');
            if (f != null) _jeter(f, it);
            _illisibles.add(it.key);
            _publier(checked: vus);
          }
        }
        if (ouverts.isEmpty) continue;
        final etats = await api.check([for (final o in ouverts) o.fp]);
        // Les fiches de ce lot seulement : enregistrées par-dessus la liste
        // relue, jamais par-dessus ce qui a été noté entre-temps.
        final notes = <String, SafeboxBackupRecord>{};
        for (final o in ouverts) {
          final it = o.item;
          final avant = faits[it.key];
          SafeboxBackupRecord note(SafeboxBackupState etat, {SafeboxQuality? q, String? job}) => SafeboxBackupRecord(
                state: etat,
                size: it.size,
                modifiedMs: it.modified.millisecondsSinceEpoch,
                fp: o.fp,
                quality: q,
                jobId: job,
                // Un envoi de plus pour la même version du fichier.
                attempts: job == null
                    ? 0
                    : (avant != null && avant.state == SafeboxBackupState.queued && avant.matches(it) ? avant.attempts : 0) + 1,
              );
          var parti = false;
          final reponse = etats[o.fp];
          switch (reponse?.state ?? SafeboxBackupCheck.unknown) {
            case SafeboxBackupCheck.saved || SafeboxBackupCheck.elsewhere:
              // La qualité de la copie du coffre : dite par le serveur, sinon
              // celle de l'envoi précédent du même fichier, sinon inconnue.
              notes[it.key] = note(SafeboxBackupState.saved,
                  q: switch (reponse?.original) {
                    true => SafeboxQuality.original,
                    false => SafeboxQuality.hd,
                    null => avant != null && avant.matches(it) ? avant.quality : null,
                  });
              dejaLa += 1;
              _jeter(o.file, it);
            case SafeboxBackupCheck.skip:
              notes[it.key] = note(SafeboxBackupState.skip);
              sautes += 1;
              _jeter(o.file, it);
            case SafeboxBackupCheck.uploading:
              // Un autre appareil l'envoie : revu au prochain passage.
              _jeter(o.file, it);
            case SafeboxBackupCheck.unknown:
              // L'heure est passée : pas de compression qui serait coupée.
              if (tard()) {
                _jeter(o.file, it);
                break;
              }
              // Une vidéo voulue en Original mais trop grosse passe en HD :
              // connu seulement une fois mesurée.
              if (o.q != SafeboxQuality.original && s.chargingOnly && !enCharge) {
                attenteCharge += 1;
                _jeter(o.file, it);
                break;
              }
              final job = await enqueue(SafeboxBackupUpload(item: it, file: o.file, quality: o.q, fp: o.fp));
              if (job == null) break;
              notes[it.key] = note(SafeboxBackupState.queued, q: o.q, job: job);
              partis += 1;
              parti = true;
          }
          if (!parti && libre != null) libre += o.poids;
        }
        faits.addAll(notes);
        for (final e in notes.entries) {
          if (e.value.state != SafeboxBackupState.queued || _arrives.contains(e.key)) _finis.add(e.key);
        }
        await _exclusif(() async {
          final frais = await _store.load();
          for (final e in notes.entries) {
            if (_abandonnes.remove(e.key)) {
              frais.remove(e.key);
            } else if (_annulesPendant.remove(e.key) && e.value.state == SafeboxBackupState.queued) {
              // Annulé avant que sa fiche soit enregistrée.
              frais[e.key] = e.value.copyWith(state: SafeboxBackupState.cancelled);
            } else {
              frais[e.key] = _arrives.remove(e.key) ? e.value.copyWith(state: SafeboxBackupState.saved) : e.value;
            }
          }
          await _store.save(frais);
        });
      }
      return SafeboxBackupReport(
        seen: items.length,
        alreadySaved: dejaLa,
        skipped: sautes,
        queued: partis,
        waitingCharge: attenteCharge,
        noRoom: sansPlace,
        // « Espace plein » seulement pour ce qui ne tient vraiment pas : tout
        // ce qui tenait est parti.
        stop: sansPlace > 0 ? SafeboxBackupStop.spaceFull : SafeboxBackupStop.none,
      );
    } finally {
      _enCours = false;
      if (progress.value != null) _publier(listing: false, checked: 0, toCheck: 0);
      _arrives.clear();
      _abandonnes.clear();
      _annulesPendant.clear();
    }
  }

  /// Une copie temporaire d'un document n'est plus utile.
  void _jeter(File f, SafeboxDeviceItem it) {
    if (it.fromGallery) return;
    f.delete().ignore();
  }

  /// Un envoi de la sauvegarde est arrivé dans le coffre.
  Future<void> markSaved(String key) {
    if (_retenus.contains(key) && _finis.add(key)) _publier();
    return _marquerArrive(key);
  }

  Future<void> _marquerArrive(String key) => _exclusif(() async {
        // Pendant un passage, sa fiche n'est peut-être pas encore enregistrée.
        if (_enCours) _arrives.add(key);
        final faits = await _store.load();
        final r = faits[key];
        if (r == null) return;
        faits[key] = r.copyWith(state: SafeboxBackupState.saved);
        await _store.save(faits);
      });

  /// Un envoi a échoué ou a été annulé : le fichier sera repris au passage suivant.
  Future<void> forget(String key) => _exclusif(() async {
        if (_enCours) _abandonnes.add(key);
        final faits = await _store.load();
        if (faits.remove(key) != null) await _store.save(faits);
      });

  /// L'inscrit a annulé ces envois de la sauvegarde ([keys] : leurs
  /// [SafeboxUploadJob.backupKey]) : ils ne repartent plus d'eux-mêmes
  /// (07/12/2026 ; avant, ils revenaient au passage suivant, trois fois).
  /// À appeler avant d'annuler les envois : un passage entre les deux les
  /// croirait perdus et les relancerait.
  Future<void> markCancelled(Iterable<String> keys) => _exclusif(() async {
        final cles = keys.toSet();
        if (cles.isEmpty) return;
        if (_enCours) _annulesPendant.addAll(cles);
        final faits = await _store.load();
        var change = false;
        for (final k in cles) {
          final r = faits[k];
          if (r == null || r.state != SafeboxBackupState.queued) continue;
          faits[k] = r.copyWith(state: SafeboxBackupState.cancelled);
          change = true;
        }
        if (change) await _store.save(faits);
        _retenus.removeAll(cles);
        _finis.removeAll(cles);
        if (progress.value != null) _publier();
      });

  /// Combien d'envois de la sauvegarde l'inscrit a annulés.
  Future<int> cancelledCount() async =>
      (await _store.load()).values.where((r) => r.state == SafeboxBackupState.cancelled).length;

  /// « Les renvoyer » : les fichiers annulés repartent au prochain passage,
  /// comme neufs (essais remis à zéro). Rend leur nombre.
  Future<int> resendCancelled() => _exclusif(() async {
        final faits = await _store.load();
        final avant = faits.length;
        faits.removeWhere((_, r) => r.state == SafeboxBackupState.cancelled);
        final n = avant - faits.length;
        if (n > 0) await _store.save(faits);
        return n;
      });

  /// Les photos et vidéos de la galerie qui peuvent quitter le téléphone :
  /// arrivées dans le coffre, plus vieilles que [olderThanDays] jours.
  /// Mesurées d'après leur fiche.
  ///
  /// En Original, HD ou Compressé (décision du 07/12/2026, qui remplace
  /// « Original seulement » du 11/11) : l'inscrit est prévenu que la version
  /// du coffre est moins nette ([lighterKeys]).
  ///
  /// Liste locale : [confirmInVault] la vérifie auprès du serveur juste
  /// avant de retirer quoi que ce soit.
  Future<List<SafeboxDeviceItem>> freeable(SafeboxBackupSettings s, {int olderThanDays = 0, DateTime? now}) async {
    final faits = await _store.load();
    final limite = (now ?? DateTime.now()).subtract(Duration(days: olderThanDays));
    final out = <SafeboxDeviceItem>[];
    for (final it in await selection(s)) {
      if (!it.fromGallery || (it.family != SafeboxFamily.photos && it.family != SafeboxFamily.videos)) continue;
      if (olderThanDays > 0 && it.modified.isAfter(limite)) continue;
      final r = faits[it.key];
      if (r == null || r.state != SafeboxBackupState.saved || !r.matches(it)) continue;
      out.add(it.size >= 0 ? it : it.withSize(r.size));
    }
    return out;
  }

  /// Ceux de [items] dont la copie du coffre n'est pas l'original (HD,
  /// Compressé), ou dont la qualité reste inconnue : l'inscrit en est
  /// prévenu avant qu'ils quittent le téléphone.
  Future<Set<String>> lighterKeys(List<SafeboxDeviceItem> items) async {
    if (items.isEmpty) return const {};
    final faits = await _store.load();
    return {
      for (final it in items)
        if (faits[it.key]?.quality != SafeboxQuality.original) it.key,
    };
  }

  /// Juste avant de retirer : seulement ceux que le coffre a encore (pas mis
  /// à la corbeille du coffre entre-temps), quelle que soit leur qualité. Ce
  /// que le serveur apprend est noté dans les fiches. Serveur injoignable :
  /// rien.
  Future<List<SafeboxDeviceItem>> confirmInVault(List<SafeboxDeviceItem> items) async {
    if (items.isEmpty) return const [];
    final faits = await _store.load();
    final parFp = <String, SafeboxDeviceItem>{
      for (final it in items)
        if (faits[it.key]?.fp case final fp?) fp: it,
    };
    final fps = parFp.keys.toList();
    final etats = <String, SafeboxBackupStatus>{};
    for (var i = 0; i < fps.length; i += 500) {
      etats.addAll(await api.check(fps.sublist(i, i + 500 > fps.length ? fps.length : i + 500), link: false));
    }
    final ok = <SafeboxDeviceItem>[];
    final changes = <String, SafeboxBackupRecord>{};
    for (final e in parFp.entries) {
      final r = faits[e.value.key]!;
      final etat = etats[e.key];
      switch (etat?.state) {
        case SafeboxBackupCheck.saved || SafeboxBackupCheck.elsewhere:
          final q = switch (etat!.original) {
            true => SafeboxQuality.original,
            false => SafeboxQuality.hd,
            null => r.quality,
          };
          if (q != r.quality) changes[e.value.key] = r.copyWith(quality: q);
          ok.add(e.value);
        case SafeboxBackupCheck.skip:
          // Supprimé du coffre par l'inscrit : l'original du téléphone reste.
          changes[e.value.key] = r.copyWith(state: SafeboxBackupState.skip);
        default:
          break;
      }
    }
    if (changes.isNotEmpty) {
      await _exclusif(() async {
        final frais = await _store.load();
        for (final c in changes.entries) {
          final r = frais[c.key];
          if (r != null && r.fp == c.value.fp) frais[c.key] = c.value;
        }
        await _store.save(frais);
      });
    }
    return ok;
  }

  /// Envoie ces fichiers à la corbeille du téléphone (une confirmation
  /// d'Android pour le lot, récupérables 30 jours) ; ils restent dans le
  /// coffre. Rend les clés retirées.
  Future<Set<String>> free(List<SafeboxDeviceItem> items) async {
    final ids = [for (final it in items) if (it.fromGallery) it.key.substring(2)];
    final retires = await device.trashMedia(ids);
    return {for (final id in retires) 'g:$id'};
  }
}
