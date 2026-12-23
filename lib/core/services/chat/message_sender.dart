import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../db/app_database.dart';
import '../../db/chat_dao.dart';
import '../../theme/locale_controller.dart';
import '../../utils/contact_payload.dart';
import '../../utils/location_payload.dart';
import '../../utils/safebox_share_payload.dart';
import '../../utils/media_album.dart';
import '../../utils/sticker_payload.dart';
import '../../utils/file_metadata.dart';
import '../../utils/media_staging.dart';
import '../../utils/upload_errors.dart';
import '../../utils/document_file_style.dart';
import '../image_thumbnail_service.dart';
import '../image_upload_compressor.dart';
import '../music_metadata_service.dart';
import '../pdf_thumbnail_service.dart';
import '../video_thumbnail_service.dart';
import '../video_codec_policy.dart';
import '../video_upload_compressor.dart';
import '../../utils/audio_message_kind.dart';
import '../billing/entitlement_service.dart';
import '../../e2ee/e2ee_charge.dart';
import '../../e2ee/e2ee_fichier.dart';
import '../media_cache_service.dart';
import '../../e2ee/e2ee_service.dart';
import '../../../talky_api_client.dart' show TalkyException;
import '../../../talky_models.dart';
import 'chat_api.dart';
import '../documents_sensibles/descripteur_sensible.dart';
import 'conversation_merge.dart';
import 'message_path_tracer.dart';
import 'message_ack_watchdog.dart';

/// Envoi de messages (texte, média, album) + emit/upload.
class MessageSender {
  MessageSender({
    required ChatApi api,
    required ChatDao dao,
    required AppDatabase db,
    required int Function() myId,
    required Future<void> Function(int conversationID) recompute,
    required this.uploadProgress,
    ValueNotifier<Map<String, double>>? compressionProgress,
    Future<bool> Function(int conversationID)? hevcAllowed,
    required Set<String> inFlightUploads,
    MessageAckWatchdog? ackWatchdog,
    VideoUploadCompressor? videoCompressor,
    ImageUploadCompressor? imageCompressor,
  })  : _api = api,
        _dao = dao,
        _db = db,
        _myId = myId,
        _recompute = recompute,
        _inFlightUploads = inFlightUploads,
        _ackWatchdog = ackWatchdog,
        _videoCompressor = videoCompressor ?? VideoUploadCompressor.instance,
        _imageCompressor = imageCompressor ?? ImageUploadCompressor.instance,
        compressionProgress =
            compressionProgress ?? ValueNotifier<Map<String, double>>({}),
        _hevcAllowed = hevcAllowed ?? hevcAllowedFor;

  final ChatApi _api;
  final ChatDao _dao;
  final AppDatabase _db;
  final int Function() _myId;
  final Future<void> Function(int conversationID) _recompute;
  final ValueNotifier<Map<String, double>> uploadProgress;

  /// Avancement de la compression d'une vidéo, par `clientId` (0 à 1). La
  /// bulle affiche « Compression… x % » tant qu'il est présent.
  final ValueNotifier<Map<String, double>> compressionProgress;

  /// La discussion lit-elle le HEVC, et ce téléphone sait-il l'encoder ?
  final Future<bool> Function(int conversationID) _hevcAllowed;
  final Set<String> _inFlightUploads;

  /// Fin du dernier upload réussi, par `clientId` : le message vient seulement
  /// de partir, l'horloge des messages coincés repart de là.
  final Map<String, DateTime> _uploadedAt = {};

  /// `true` tant que le média de [clientId] est en cours de compression ou
  /// d'envoi, ou qu'il vient d'être envoyé (moins de [grace]). Une vidéo de
  /// quelques minutes passe largement plus de 2 min entre la compression et
  /// la fin de l'upload : l'horloge des messages coincés, qui compte depuis
  /// `sendAt`, ne doit pas la déclarer en échec pendant ce temps.
  bool isUploadBusyOrRecent(
    String clientId, {
    Duration grace = const Duration(minutes: 2),
  }) {
    if (_inFlightUploads.contains(clientId)) return true;
    final at = _uploadedAt[clientId];
    if (at == null) return false;
    if (DateTime.now().difference(at) < grace) return true;
    _uploadedAt.remove(clientId);
    return false;
  }
  final MessageAckWatchdog? _ackWatchdog;
  final VideoUploadCompressor _videoCompressor;
  final ImageUploadCompressor _imageCompressor;

  /// Le compte peut-il envoyer ? Essai fini et aucun abonnement : non — rien
  /// n'est mis en file, le panneau de l'abonnement s'ouvre. Les écrans ferment
  /// déjà la saisie ; ceci rattrape les autres chemins (transfert, partage,
  /// réponse à un statut, note vocale) sans leur demander de le prévoir.
  ///
  /// Sans droits connus (serveur ancien, démarrage), tout est permis : le
  /// téléphone ne ferme jamais l'envoi faute de réponse.
  bool _outgoingAllowed() {
    if (EntitlementService.allowsOutgoing) return true;
    EntitlementService.maybeInstance?.reportOutgoingBlocked();
    return false;
  }

  Future<void> sendText({
    required int conversationID,
    required String content,
    int? replyToID,
    String? replyToContent,
    int isStatusReply = 0,
    bool isForwarded = false,
    List<int>? mentions,
    bool mentionsAll = false,
    // Rejeu d'une réponse rapide depuis la notification : la couche native a
    // déjà déposé ce clientId, le réutiliser fait jouer l'idempotence serveur
    // (index unique senderID+clientID) — jamais deux messages pour une réponse.
    String? clientId,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendText ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;
    clientId ??= _newClientId();
    final localNow = DateTime.now();
    final now = localNow.toUtc();
    MessagePathTracer.start(clientId);

    await _dao.upsertMessage(LocalMessagesCompanion.insert(
      clientId: clientId,
      conversationID: conversationID,
      senderID: _myId(),
      sendAt: now,
      clickSentAt: Value(now),
      content: Value(content),
      type: const Value(0),
      status: const Value(0),
      replyToID: Value(replyToID),
      replyToContent: Value(replyToContent),
      isStatusReply: Value(isStatusReply),
      isForwarded: Value(isForwarded),
      syncPending: const Value(true),
      // Persistées dès l'insertion locale : `flushOutbox` reconstruit l'emit
      // depuis cette ligne, et une mention envoyée hors ligne perdrait sinon
      // sa notification au rejeu.
      mentionsJson: Value(encodeMentions(mentions)),
    ));
    MessagePathTracer.mark(clientId, 'local_insert');

    emitSend(
      clientId: clientId,
      conversationID: conversationID,
      content: content,
      type: 0,
      replyToID: replyToID,
      replyToContent: replyToContent,
      isStatusReply: isStatusReply,
      isForwarded: isForwarded,
      clickSentAt: now,
      mentions: mentions,
      mentionsAll: mentionsAll,
    );
    unawaited(_recompute(conversationID));
  }

  /// Envoi d'une position géographique (`type = 5`, JSON dans content, pas d'upload).
  Future<void> sendLocation({
    required int conversationID,
    required LocationPayload location,
    int? replyToID,
    String? replyToContent,
    bool isForwarded = false,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendLocation ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;
    final clientId = _newClientId();
    final now = DateTime.now().toUtc();
    final content = location.encode();

    MessagePathTracer.start(clientId);
    await _dao.upsertMessage(LocalMessagesCompanion.insert(
      clientId: clientId,
      conversationID: conversationID,
      senderID: _myId(),
      sendAt: now,
      clickSentAt: Value(now),
      content: Value(content),
      type: const Value(5),
      status: const Value(0),
      replyToID: Value(replyToID),
      replyToContent: Value(replyToContent),
      isForwarded: Value(isForwarded),
      syncPending: const Value(true),
    ));
    MessagePathTracer.mark(clientId, 'local_insert');

    emitSend(
      clientId: clientId,
      conversationID: conversationID,
      content: content,
      type: 5,
      replyToID: replyToID,
      replyToContent: replyToContent,
      isForwarded: isForwarded,
      clickSentAt: now,
    );
    unawaited(_recompute(conversationID));
  }

  /// Envoi d'un sticker (`type = 10`, JSON dans content, **pas d'upload**).
  ///
  /// Hors ligne : identique à un texte (outbox, `syncPending`). `mediaUrl` est
  /// celle du catalogue (affichage immédiat) ; le serveur l'ignore, relit `sid`
  /// et réécrit `content` / `mediaUrl` canoniques.
  Future<void> sendSticker({
    required int conversationID,
    required StickerPayload sticker,
    String? mediaUrl,
    int? replyToID,
    String? replyToContent,
    bool isForwarded = false,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendSticker ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;
    final clientId = _newClientId();
    final now = DateTime.now().toUtc();
    final content = sticker.encode();
    final mediaName = 'Sticker ${sticker.emoji}'.trim();

    MessagePathTracer.start(clientId);
    await _dao.upsertMessage(LocalMessagesCompanion.insert(
      clientId: clientId,
      conversationID: conversationID,
      senderID: _myId(),
      sendAt: now,
      clickSentAt: Value(now),
      content: Value(content),
      type: const Value(kStickerMessageType),
      status: const Value(0),
      mediaUrl: Value(mediaUrl),
      mediaName: Value(mediaName),
      replyToID: Value(replyToID),
      replyToContent: Value(replyToContent),
      isForwarded: Value(isForwarded),
      syncPending: const Value(true),
    ));
    MessagePathTracer.mark(clientId, 'local_insert');

    emitSend(
      clientId: clientId,
      conversationID: conversationID,
      content: content,
      type: kStickerMessageType,
      mediaUrl: mediaUrl,
      mediaName: mediaName,
      replyToID: replyToID,
      replyToContent: replyToContent,
      isForwarded: isForwarded,
      clickSentAt: now,
    );
    unawaited(_recompute(conversationID));
  }

  /// Envoi d'un contact partagé (`type = 7`, JSON dans content, pas d'upload).
  Future<void> sendContact({
    required int conversationID,
    required ContactPayload contact,
    int? replyToID,
    String? replyToContent,
    bool isForwarded = false,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendContact ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;
    final clientId = _newClientId();
    final now = DateTime.now().toUtc();
    final content = contact.encode();

    MessagePathTracer.start(clientId);
    await _dao.upsertMessage(LocalMessagesCompanion.insert(
      clientId: clientId,
      conversationID: conversationID,
      senderID: _myId(),
      sendAt: now,
      clickSentAt: Value(now),
      content: Value(content),
      type: const Value(7),
      status: const Value(0),
      replyToID: Value(replyToID),
      replyToContent: Value(replyToContent),
      isForwarded: Value(isForwarded),
      syncPending: const Value(true),
    ));
    MessagePathTracer.mark(clientId, 'local_insert');

    emitSend(
      clientId: clientId,
      conversationID: conversationID,
      content: content,
      type: 7,
      replyToID: replyToID,
      replyToContent: replyToContent,
      isForwarded: isForwarded,
      clickSentAt: now,
    );
    unawaited(_recompute(conversationID));
  }

  /// Envoi d'un fichier du coffre-fort (`type = 11`) : seul le numéro du
  /// partage part, le fichier reste chez MEGA. Le serveur vérifie que le
  /// partage est à moi et à cette discussion, puis réécrit le contenu.
  Future<void> sendSafeboxShare({
    required int conversationID,
    required SafeboxSharePayload payload,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendSafeboxShare ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;
    final clientId = _newClientId();
    final now = DateTime.now().toUtc();
    final content = payload.encode();

    MessagePathTracer.start(clientId);
    await _dao.upsertMessage(LocalMessagesCompanion.insert(
      clientId: clientId,
      conversationID: conversationID,
      senderID: _myId(),
      sendAt: now,
      clickSentAt: Value(now),
      content: Value(content),
      type: const Value(kSafeboxShareMessageType),
      status: const Value(0),
      syncPending: const Value(true),
    ));
    MessagePathTracer.mark(clientId, 'local_insert');

    emitSend(
      clientId: clientId,
      conversationID: conversationID,
      content: content,
      type: kSafeboxShareMessageType,
      clickSentAt: now,
    );
    unawaited(_recompute(conversationID));
  }

  /// Aperçu canonique pour les messages média : on respecte le `content` saisi
  /// s'il existe, sinon on retombe sur l'emoji + libellé de type. Évite que
  /// l'aperçu de conv affiche un nom de fichier brut (`IMG_2026.jpg`).
  ///
  /// Pour une vue unique, la légende reste réservée à la visionneuse.
  static String previewForMedia(
    int type,
    String? content,
    String? mediaName, {
    bool isViewOnce = false,
  }) =>
      ConversationMerge.previewForMedia(
        type,
        content,
        mediaName,
        isViewOnce: isViewOnce,
      );


  Future<void> sendMedia({
    required int conversationID,
    required int type, // 1=image 2=vidéo 3=audio 4=fichier
    required String mediaUrl,
    String? mediaName,
    int? mediaDuration,
    int? mediaSize,
    int? mediaPageCount,
    String? mediaThumb,
    String? localMediaPath,
    String? content,
    bool isForwarded = false,
    bool isViewOnce = false,
    DescripteurSensible? sensible,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendMedia ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;

    // Fichier chiffré transféré vers un fil en clair : son destinataire n'en
    // aurait pas la clé. On renvoie la copie déchiffrée de cet appareil,
    // comme un nouveau fichier. Vers un fil chiffré, l'adresse et la clé
    // suffisent : la clé part dans la charge.
    final e2ee = E2eeService.maybeInstance;
    if (e2ee != null && e2ee.estMediaChiffre(mediaUrl) && !await e2ee.estChiffree(conversationID)) {
      var local = localMediaPath;
      if (local == null || !File(local).existsSync()) {
        local = await MediaCacheService().ensureCached(mediaUrl);
      }
      if (local == null) {
        debugPrint('[MessageSender] transfert d\'un fichier chiffré impossible : copie locale absente');
        return;
      }
      return sendMediaFile(
        conversationID: conversationID,
        type: type,
        file: File(local),
        mediaName: mediaName,
        mediaDuration: mediaDuration,
        content: content,
        isForwarded: isForwarded,
        isViewOnce: isViewOnce,
        sensible: sensible,
      );
    }

    final clientId = _newClientId();
    final localNow = DateTime.now();
    final now = localNow.toUtc();

    // Image / vidéo : réutilise la vignette fournie (transfert) sinon la génère
    // depuis le fichier local si disponible (aperçu destinataire hors DL).
    // Document sensible : aucune vignette — elle ferait sortir un aperçu du
    // contenu (serveur, notifications) hors de la visionneuse protégée.
    if (sensible != null) {
      mediaThumb = null;
    } else {
      mediaThumb ??= await _mediaThumbFor(type, localMediaPath);
    }
    MessagePathTracer.start(clientId);

    await _dao.upsertMessage(LocalMessagesCompanion.insert(
      clientId: clientId,
      conversationID: conversationID,
      senderID: _myId(),
      sendAt: now,
      clickSentAt: Value(now),
      content: Value(content),
      type: Value(type),
      status: const Value(0),
      mediaUrl: Value(mediaUrl),
      mediaName: Value(mediaName),
      mediaDuration: Value(mediaDuration),
      mediaSize: Value(mediaSize),
      mediaPageCount: Value(mediaPageCount),
      mediaThumb: Value(mediaThumb),
      localMediaPath: Value(localMediaPath),
      isForwarded: Value(isForwarded),
      isViewOnce: Value(isViewOnce),
      isSensitive: Value(sensible != null),
      mediaProtection: Value(sensible?.encoder()),
      syncPending: const Value(true),
    ));
    MessagePathTracer.mark(clientId, 'local_insert');

    emitSend(
      clientId: clientId,
      conversationID: conversationID,
      content: content,
      type: type,
      mediaUrl: mediaUrl,
      mediaName: mediaName,
      mediaDuration: mediaDuration,
      mediaSize: mediaSize,
      mediaPageCount: mediaPageCount,
      mediaThumb: mediaThumb,
      isForwarded: isForwarded,
      isViewOnce: isViewOnce,
      sensible: sensible,
      clickSentAt: now,
    );
    unawaited(_recompute(conversationID));
  }

  Future<void> sendMediaFile({
    required int conversationID,
    required int type, // 1=image 2=vidéo 3=audio 4=fichier
    required File file,
    String? mediaName,
    int? mediaDuration,
    String? content,
    int? replyToID,
    String? replyToContent,
    int isStatusReply = 0,
    bool isForwarded = false,
    bool isViewOnce = false,
    DescripteurSensible? sensible,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendMediaFile ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;
    final clientId = _newClientId();
    final now = DateTime.now().toUtc();
    File uploadFile;
    try {
      uploadFile = file.path.contains('talky_outbox')
          ? file
          : await stageMediaFile(file);
    } catch (e) {
      debugPrint('[MessageSender] sendMediaFile staging échoué: $e');
      return;
    }
    final name = mediaName ?? uploadFile.path.split('/').last;

    // Poids relevé pour tous les médias : il sert au sous-titre des bulles
    // document et musique, et à l'écran « Mes médias » qui affiche et trie les
    // images et vidéos par taille. Le coût est un lengthSync(), le comptage de
    // pages restant réservé aux PDF par fileMetadataForSend.
    final meta = await fileMetadataForSend(uploadFile, mediaName: name);
    final int? fileMediaSize = meta.size > 0 ? meta.size : null;
    final int? fileMediaPageCount = meta.pageCount;

    // Image / vidéo / pochette : mini-vignette base64 pour l'aperçu
    // destinataire (hors téléchargement).
    // Pas de vignette pour un document sensible (voir sendMedia).
    final mediaThumb = sensible != null
        ? null
        : await _mediaThumbFor(type, uploadFile.path, mediaName: name);
    MessagePathTracer.start(clientId);

    await _dao.upsertMessage(LocalMessagesCompanion.insert(
      clientId: clientId,
      conversationID: conversationID,
      senderID: _myId(),
      sendAt: now,
      clickSentAt: Value(now),
      content: Value(content),
      type: Value(type),
      status: const Value(0),
      mediaName: Value(name),
      mediaDuration: Value(mediaDuration),
      mediaSize: Value(fileMediaSize),
      mediaPageCount: Value(fileMediaPageCount),
      mediaThumb: Value(mediaThumb),
      localMediaPath: Value(uploadFile.path),
      pendingUploadPath: Value(uploadFile.path),
      replyToID: Value(replyToID),
      replyToContent: Value(replyToContent),
      isStatusReply: Value(isStatusReply),
      isForwarded: Value(isForwarded),
      isViewOnce: Value(isViewOnce),
      isSensitive: Value(sensible != null),
      mediaProtection: Value(sensible?.encoder()),
      syncPending: const Value(true),
    ));
    MessagePathTracer.mark(clientId, 'local_insert');
    unawaited(_recompute(conversationID));

    try {
      await uploadAndEmit(
        clientId: clientId,
        conversationID: conversationID,
        file: uploadFile,
        type: type,
        content: content,
        mediaName: name,
        mediaDuration: mediaDuration,
        replyToID: replyToID,
        replyToContent: replyToContent,
        isStatusReply: isStatusReply,
        isForwarded: isForwarded,
        isViewOnce: isViewOnce,
        clickSentAt: now,
      );
    } catch (e) {
      await handleUploadFailure(clientId, e, 'upload média échoué');
    }
  }

  /// Envoie plusieurs documents / morceaux : **un message par fichier**, sans
  /// regroupement (le marqueur d'album ne décrit que des photos et vidéos).
  ///
  /// Les lignes locales sont toutes insérées d'abord pour que les bulles
  /// apparaissent d'un coup, puis les uploads partent en parallèle limité.
  ///
  /// [content] : légende, portée par le PREMIER message. Chaque élément peut
  /// être un document sensible ([AlbumSendItem.sensible]).
  Future<void> sendMediaFiles({
    required int conversationID,
    required List<AlbumSendItem> items,
    String? content,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendMediaFiles ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;
    if (items.isEmpty) return;
    final caption = content?.trim();
    final legende = caption != null && caption.isNotEmpty ? caption : null;
    if (items.length == 1) {
      final item = items.first;
      await sendMediaFile(
        conversationID: conversationID,
        type: item.type,
        file: item.file,
        mediaName: item.mediaName,
        mediaDuration: item.duration,
        content: legende,
        sensible: item.sensible,
      );
      return;
    }

    final base = DateTime.now().toUtc();
    final pending = <_PendingMediaUpload>[];

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      File uploadFile;
      try {
        uploadFile = item.file.path.contains('talky_outbox')
            ? item.file
            : await stageMediaFile(item.file);
      } catch (e) {
        debugPrint('[MessageSender] sendMediaFiles staging échoué: $e');
        continue;
      }

      final clientId = _newClientId();
      // Horodatage strictement croissant : préserve l'ordre de sélection.
      final now = base.add(Duration(milliseconds: i));
      final name = item.mediaName ?? uploadFile.path.split('/').last;
      // Poids relevé pour tous les médias — voir sendMediaFile.
      final meta = await fileMetadataForSend(uploadFile, mediaName: name);
      final int? fileMediaSize = meta.size > 0 ? meta.size : null;
      final int? fileMediaPageCount = meta.pageCount;

      // Pas de vignette pour un document sensible (voir sendMedia).
      final mediaThumb = item.sensible != null
          ? null
          : await _mediaThumbFor(item.type, uploadFile.path, mediaName: name);
      final texte = i == 0 ? legende : null;
      MessagePathTracer.start(clientId);

      await _dao.upsertMessage(LocalMessagesCompanion.insert(
        clientId: clientId,
        conversationID: conversationID,
        senderID: _myId(),
        sendAt: now,
        clickSentAt: Value(now),
        content: Value(texte),
        type: Value(item.type),
        status: const Value(0),
        mediaName: Value(name),
        mediaDuration: Value(item.duration),
        mediaSize: Value(fileMediaSize),
        mediaPageCount: Value(fileMediaPageCount),
        mediaThumb: Value(mediaThumb),
        localMediaPath: Value(uploadFile.path),
        pendingUploadPath: Value(uploadFile.path),
        isSensitive: Value(item.sensible != null),
        mediaProtection: Value(item.sensible?.encoder()),
        syncPending: const Value(true),
      ));
      MessagePathTracer.mark(clientId, 'local_insert');

      pending.add(_PendingMediaUpload(
        clientId: clientId,
        file: uploadFile,
        type: item.type,
        content: texte,
        mediaName: name,
        mediaDuration: item.duration,
        clickSentAt: now,
      ));
    }

    unawaited(_recompute(conversationID));

    await _runConcurrent(pending, 3, (p) async {
      try {
        await uploadAndEmit(
          clientId: p.clientId,
          conversationID: conversationID,
          file: p.file,
          type: p.type,
          content: p.content,
          mediaName: p.mediaName,
          mediaDuration: p.mediaDuration,
          clickSentAt: p.clickSentAt,
        );
      } catch (e) {
        await handleUploadFailure(p.clientId, e, 'upload fichier échoué');
      }
    });
  }

  /// Envoie plusieurs photos/vidéos regroupées en album (marqueur dans `content`).
  ///
  /// [content] est la légende optionnelle (stockée sur le premier item).
  Future<void> sendMediaAlbum({
    required int conversationID,
    required List<AlbumSendItem> items,
    String? content,
    bool isForwarded = false,
  }) async {
    if (_myId() == 0) {
      debugPrint('[MessageSender] sendMediaAlbum ignoré : utilisateur non lié (myId=0)');
      return;
    }
    if (!_outgoingAllowed()) return;
    if (items.isEmpty) return;
    final caption = content?.trim();
    final effectiveCaption =
        caption != null && caption.isNotEmpty ? caption : null;
    if (items.length == 1) {
      final item = items.first;
      await sendMediaFile(
        conversationID: conversationID,
        type: item.type,
        file: item.file,
        mediaName: item.mediaName,
        mediaDuration: item.duration,
        content: effectiveCaption,
        isForwarded: isForwarded,
      );
      return;
    }

    final albumId = newAlbumId();
    final total = items.length;
    final localNow = DateTime.now();
    final now = localNow.toUtc();
    final types = items.map((e) => e.type).toList();
    final counts = countAlbumMediaTypesFromTypes(types);

    final pending = <_PendingMediaUpload>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final clientId = _newClientId();
      final name = item.mediaName ?? item.file.path.split('/').last;
      final marker = encodeAlbumMarker(
        albumId: albumId,
        index: i,
        total: total,
        photoCount: counts.photos,
        videoCount: counts.videos,
        caption: effectiveCaption,
      );

      final mediaThumb = await _mediaThumbFor(item.type, item.file.path);
      MessagePathTracer.start(clientId);

      await _dao.upsertMessage(LocalMessagesCompanion.insert(
        clientId: clientId,
        conversationID: conversationID,
        senderID: _myId(),
        sendAt: now,
        clickSentAt: Value(now),
        content: Value(marker),
        type: Value(item.type),
        status: const Value(0),
        mediaName: Value(name),
        mediaDuration: Value(item.duration),
        mediaThumb: Value(mediaThumb),
        localMediaPath: Value(item.file.path),
        pendingUploadPath: Value(item.file.path),
        isForwarded: Value(isForwarded),
        syncPending: const Value(true),
      ));
      MessagePathTracer.mark(clientId, 'local_insert');

      pending.add(_PendingMediaUpload(
        clientId: clientId,
        file: item.file,
        type: item.type,
        content: marker,
        mediaName: name,
        mediaDuration: item.duration,
        isForwarded: isForwarded,
        clickSentAt: now,
      ));
    }

    unawaited(_recompute(conversationID));

    await _runConcurrent(pending, 3, (p) async {
      try {
        await uploadAndEmit(
          clientId: p.clientId,
          conversationID: conversationID,
          file: p.file,
          type: p.type,
          content: p.content,
          mediaName: p.mediaName,
          mediaDuration: p.mediaDuration,
          isForwarded: p.isForwarded,
          clickSentAt: p.clickSentAt,
        );
      } catch (e) {
        await handleUploadFailure(p.clientId, e, 'upload album item échoué');
      }
    });
  }

  void _setCompressionProgress(String clientId, double? progress) {
    final next = Map<String, double>.from(compressionProgress.value);
    if (progress == null) {
      next.remove(clientId);
    } else {
      next[clientId] = progress.clamp(0.0, 1.0);
    }
    compressionProgress.value = next;
  }

  void _setUploadProgress(String clientId, double? progress) {
    final next = Map<String, double>.from(uploadProgress.value);
    if (progress == null) {
      next.remove(clientId);
    } else {
      next[clientId] = progress.clamp(0.0, 1.0);
    }
    uploadProgress.value = next;
  }


  Future<File?> resolvePendingUploadFile(LocalMessage m) async {
    final pending = m.pendingUploadPath;
    if (pending != null && pending.isNotEmpty) {
      final f = File(pending);
      if (f.existsSync()) return f;
    }
    final local = m.localMediaPath;
    if (local != null && local.isNotEmpty) {
      final f = File(local);
      if (f.existsSync()) {
        try {
          return await stageMediaFile(f);
        } catch (e) {
          debugPrint('[MessageSender] re-stage échoué: $e');
        }
      }
    }
    return null;
  }

  Future<void> uploadAndEmit({
    required String clientId,
    required int conversationID,
    required File file,
    required int type,
    String? content,
    String? mediaName,
    int? mediaDuration,
    bool isForwarded = false,
    bool isViewOnce = false,
    int? replyToID,
    String? replyToContent,
    int isStatusReply = 0,
    DateTime? clickSentAt,
  }) async {
    if (!_inFlightUploads.add(clientId)) {
      debugPrint('[MessageSender] upload déjà en cours pour $clientId');
      return;
    }
    try {
      // Une photo ou une vidéo est compressée avant de partir. Ici plutôt qu'à
      // l'insertion : c'est le passage obligé de tous les envois (fichier seul,
      // album, partage, reprise après redémarrage), et il est déjà sous la
      // garde `_inFlightUploads` — deux reprises simultanées ne compressent pas
      // deux fois. Le fichier produit porte un suffixe qui empêche de le
      // recompresser à la reprise suivante.
      final toUpload =
          await _prepareMedia(clientId, file, type, conversationID);
      // Conversation chiffrée : le fichier part chiffré, sa clé voyagera dans
      // la charge du message. Seulement quand le fil l'est DÉJÀ — un fichier
      // chiffré ne doit jamais accompagner un message parti en clair, son
      // destinataire n'aurait pas la clé.
      final fichier = await _chiffrerFichierSiBesoin(clientId, toUpload, conversationID);
      var attempt429 = 0;
      while (true) {
        try {
          final res = await _api.uploadMedia(
            fichier?.chiffre ?? toUpload,
            onProgress: (p) => _setUploadProgress(clientId, p),
          );
          _setUploadProgress(clientId, null);
          _uploadedAt[clientId] = DateTime.now();
          final url = res['url'] as String?;
          if (url == null) {
            throw Exception(LocaleController.instance.l10n.invalidUploadResponse);
          }
          if (fichier != null) {
            await E2eeService.maybeInstance!.noterCleMedia(url, fichier.cle);
            await _supprimerSansBruit(fichier.chiffre);
          }

          await (_db.update(_db.localMessages)..where((m) => m.clientId.equals(clientId)))
              .write(LocalMessagesCompanion(
            mediaUrl: Value(url),
            pendingUploadPath: const Value(null),
          ));

          // Vignette base64 déjà générée et stockée à l'insertion (image/vidéo) :
          // on la relit pour la transmettre au destinataire.
          final row = await (_db.select(_db.localMessages)
                ..where((m) => m.clientId.equals(clientId)))
              .getSingleOrNull();

          emitSend(
            clientId: clientId,
            conversationID: conversationID,
            content: content,
            type: type,
            mediaUrl: url,
            mediaName: mediaName,
            mediaDuration: mediaDuration,
            mediaSize: row?.mediaSize,
            mediaPageCount: row?.mediaPageCount,
            mediaThumb: row?.mediaThumb,
            replyToID: replyToID,
            replyToContent: replyToContent,
            isStatusReply: isStatusReply,
            isForwarded: isForwarded,
            isViewOnce: isViewOnce,
            // Relu depuis la ligne, comme la vignette : un envoi repris après
            // redémarrage (outbox) garde ainsi son caractère sensible.
            sensible: _sensibleDe(row),
            // Sans ce champ, les médias (photo/vidéo) envoyés via upload de
            // fichier n'avaient jamais de clickSentAt : la ligne « Appui sur
            // envoyer » restait vide côté destinataire. On retombe sur
            // `row?.clickSentAt` (valeur locale déjà persistée à l'insertion)
            // si l'appelant ne l'a pas fournie explicitement.
            clickSentAt: clickSentAt ?? row?.clickSentAt,
          );
          return;
        } catch (e) {
          _setUploadProgress(clientId, null);
          if (e is TalkyException && e.statusCode == 429 && attempt429 < 2) {
            attempt429++;
            await Future.delayed(Duration(seconds: attempt429 == 1 ? 2 : 5));
            continue;
          }
          if (fichier != null) await _supprimerSansBruit(fichier.chiffre);
          rethrow;
        }
      }
    } finally {
      _inFlightUploads.remove(clientId);
    }
  }

  /// Le fichier chiffré à envoyer à la place de [source], avec sa clé, ou
  /// `null` s'il part tel quel (fil non chiffré, chiffrement absent).
  Future<({File chiffre, Uint8List cle})?> _chiffrerFichierSiBesoin(
    String clientId,
    File source,
    int conversationID,
  ) async {
    final e2ee = E2eeService.maybeInstance;
    if (e2ee == null || !await e2ee.estChiffree(conversationID)) return null;
    // Un appareil d'une version qui ne lit pas les fichiers chiffrés
    // afficherait un fichier illisible : le fichier part alors comme avant,
    // le message (légende, nom, vignette) restant chiffré. Jamais dans un
    // groupe chiffré : ses appareils à jour lisent tous les fichiers chiffrés,
    // les autres (en retard) ne reçoivent qu'un texte de remplacement — et le
    // serveur y refuse tout fichier en clair.
    if (!await e2ee.estGroupeChiffre(conversationID) &&
        !await e2ee.appareilsLisentLesFichiers(conversationID)) {
      debugPrint('[MessageSender] $clientId : un appareil ne lit pas encore les fichiers chiffrés');
      return null;
    }
    final cle = nouvelleCleFichier();
    // Même extension que l'original : le type déclaré au stockage s'en
    // déduit, et il doit rester dans la liste des types acceptés.
    final nom = source.path.split('/').last;
    final point = nom.lastIndexOf('.');
    final ext = point > 0 ? nom.substring(point) : '';
    final chiffre = File('${Directory.systemTemp.path}/e2ee_${clientId}_${DateTime.now().microsecondsSinceEpoch}$ext');
    await chiffrerFichier(source.path, chiffre.path, cle);
    return (chiffre: chiffre, cle: cle);
  }

  static Future<void> _supprimerSansBruit(File f) async {
    try {
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }

  /// Compresse la photo (1) ou la vidéo (2) d'un message en attente et bascule
  /// la ligne locale sur le fichier compressé : la reprise renverra ce
  /// fichier-là, la bulle de l'expéditeur le lira, et le poids transmis au
  /// destinataire sera le bon. Les autres types partent tels quels.
  ///
  /// Une vidéo part en HEVC quand la discussion le permet (voir
  /// `VideoCodecPolicy`), en H.264 sinon.
  Future<File> _prepareMedia(
    String clientId,
    File file,
    int type,
    int conversationID,
  ) async {
    final File prepared;
    switch (type) {
      case 1:
        prepared = await _imageCompressor.prepare(file);
      case 2:
        try {
          prepared = await _videoCompressor.prepare(
            file,
            allowHevc: await _hevcAllowed(conversationID),
            onProgress: (p) => _setCompressionProgress(clientId, p),
          );
        } finally {
          _setCompressionProgress(clientId, null);
        }
      default:
        return file;
    }
    if (prepared.path == file.path) return file;

    await (_db.update(_db.localMessages)..where((m) => m.clientId.equals(clientId)))
        .write(LocalMessagesCompanion(
      localMediaPath: Value(prepared.path),
      pendingUploadPath: Value(prepared.path),
      mediaSize: Value(prepared.lengthSync()),
    ));
    // La copie de l'outbox nous appartient : on la libère. Un fichier hors
    // outbox (cache du sélecteur) ne nous appartient pas, on n'y touche pas.
    if (file.path.contains('talky_outbox')) {
      try {
        await file.delete();
      } catch (_) {/* déjà supprimé — ignoré */}
    }
    return prepared;
  }

  void emitPendingMessage(LocalMessage m) {
    emitSend(
      clientId: m.clientId,
      conversationID: m.conversationID,
      content: m.content,
      type: m.type,
      mediaUrl: m.mediaUrl,
      mediaName: m.mediaName,
      mediaDuration: m.mediaDuration,
      mediaSize: m.mediaSize,
      mediaPageCount: m.mediaPageCount,
      mediaThumb: m.mediaThumb,
      replyToID: m.replyToID,
      replyToContent: m.replyToContent,
      isStatusReply: m.isStatusReply,
      isForwarded: m.isForwarded,
      isViewOnce: m.isViewOnce,
      sensible: _sensibleDe(m),
      clickSentAt: m.clickSentAt,
      // Relues depuis la ligne : c'est ICI qu'une mention envoyée hors ligne
      // se perdrait si elle n'était que dérivée du texte au moment de la
      // frappe.
      mentions: decodeMentions(m.mentionsJson),
    );
  }

  Future<void> handleUploadFailure(
    String clientId,
    Object e,
    String logLabel,
  ) async {
    debugPrint('[MessageSender] $logLabel: $e');
    if (isTransientUploadError(e)) {
      debugPrint('[MessageSender] upload différé — pending intact pour rejeu');
    } else {
      await _dao.markFailed(clientId);
    }
  }

  Future<void> _runConcurrent<T>(
    List<T> items,
    int concurrency,
    Future<void> Function(T item) fn,
  ) async {
    if (items.isEmpty) return;
    var index = 0;
    Future<void> worker() async {
      while (true) {
        final i = index;
        if (i >= items.length) return;
        index++;
        await fn(items[i]);
      }
    }
    final workers = concurrency.clamp(1, items.length);
    await Future.wait(List.generate(workers, (_) => worker()));
  }

  /// Vignette base64 : image (1), vidéo (2), PDF fichier (4), pochette d'un
  /// morceau (3 + nom de fichier musical).
  ///
  /// [mediaName] et non [path] décide du sort d'un audio : un vocal est stagé
  /// en `voice_<timestamp>.m4a` et son extension le ferait passer pour de la
  /// musique.
  Future<String?> _mediaThumbFor(
    int type,
    String? path, {
    String? mediaName,
  }) async {
    if (path == null || path.isEmpty) return null;
    if (type == 1) return ImageThumbnailService.base64ForFile(path);
    if (type == 2) return VideoThumbnailService.base64ForFile(path);
    if (type == 3 && audioKindFromName(mediaName) == AudioMessageKind.music) {
      return MusicMetadataService.coverBase64(path);
    }
    if (type == 4 && DocumentFileStyle.fromFileName(path).isPdf) {
      return PdfThumbnailService.base64ForFile(path);
    }
    return null;
  }

  void emitSend({
    required String clientId,
    required int conversationID,
    String? content,
    required int type,
    String? mediaUrl,
    String? mediaName,
    int? mediaDuration,
    int? mediaSize,
    int? mediaPageCount,
    String? mediaThumb,
    int? replyToID,
    String? replyToContent,
    int isStatusReply = 0,
    bool isForwarded = false,
    bool isViewOnce = false,
    DescripteurSensible? sensible,
    DateTime? clickSentAt,
    List<int>? mentions,
    bool mentionsAll = false,
  }) {
    // Garde stricte : tant que le socket n'est pas authentifié, le serveur
    // ignore l'emit silencieusement. On laisse la ligne `syncPending=true` ;
    // `flushOutbox` (texte ET média déjà uploadé) la rejouera quand
    // `auth:verified` aura déclenché _onSocketReady.
    if (!_api.isSocketReady) {
      debugPrint('[MessageSender] _emitSend différé (socket non prêt) clientId=$clientId');
      // Le watchdog est armé malgré l'emit avorté. Sans lui, une ligne déposée
      // pendant que le socket est encore en cours d'authentification n'avait
      // plus rien pour la relancer avant le flush périodique : l'horloge
      // pouvait tenir 75 secondes alors que le message était joignable en HTTP
      // dès la seconde suivante.
      _ackWatchdog?.arm(clientId, conversationID);
      return;
    }
    MessagePathTracer.mark(clientId, 'socket_emit');
    final payload = <String, dynamic>{
      'clientId': clientId,
      'conversationID': conversationID,
      if (content != null) 'content': content,
      'type': type,
      if (mediaUrl != null) 'mediaUrl': mediaUrl,
      if (mediaName != null) 'mediaName': mediaName,
      if (mediaDuration != null) 'mediaDuration': mediaDuration,
      if (mediaSize != null) 'mediaSize': mediaSize,
      if (mediaPageCount != null) 'mediaPageCount': mediaPageCount,
      if (mediaThumb != null) 'mediaThumb': mediaThumb,
      if (replyToID != null && replyToID > 0) 'replyToID': replyToID,
      if (replyToContent != null) 'replyToContent': replyToContent,
      if (isStatusReply != 0) 'isStatusReply': isStatusReply,
      if (isForwarded) 'isForwarded': 1,
      if (isViewOnce) 'isViewOnce': 1,
      // Le descripteur n'est envoyé que s'il porte une protection : un
      // document sensible sans protection n'a besoin que du drapeau.
      if (sensible != null) 'isSensitive': 1,
      if (sensible?.protection != null) 'mediaProtection': sensible!.toJson(),
      if (clickSentAt != null) 'clickSentAt': clickSentAt.toIso8601String(),
      // Le serveur ré-intersecte avec les participants : ces ids sont une
      // intention, pas une autorisation.
      if (mentions != null && mentions.isNotEmpty) 'mentions': mentions,
      if (mentionsAll) 'mentionsAll': true,
    };
    // Chemin d'avant le chiffrement, synchrone : compte non inscrit ou fil
    // non chiffré, et aucune émission chiffrée en attente devant. Rien n'est
    // attendu — l'émission reste le premier geste du chemin critique.
    final e2ee = E2eeService.maybeInstance;
    final peutEtreChiffre = e2ee != null &&
        type != 10 &&
        type != 11 &&
        (e2ee.inscritEnMemoire || e2ee.estChiffreeEnMemoire(conversationID));
    if (!peutEtreChiffre && _emissionsEnAttente == 0) {
      _api.sendSocketEvent(SocketEvents.messageSend, payload);
    } else {
      // Émission en file : un message plus long à chiffrer ne doit pas passer
      // derrière le suivant. Le corps ne renvoie rien — un `=>` renverrait le
      // Future attendu (docs/e2ee, chapitre 26).
      _emissionsEnAttente += 1;
      _fileEmission = _fileEmission.then((_) async {
        try {
          await _emettre(payload, type: type);
        } finally {
          _emissionsEnAttente -= 1;
        }
      });
    }
    // Marque la ligne comme « tout juste émise » → backoff outbox.
    _dao.touchEmitted(clientId);
    _ackWatchdog?.arm(clientId, conversationID);
  }



  static DescripteurSensible? _sensibleDe(LocalMessage? m) => m == null
      ? null
      : DescripteurSensible.duMessage(
          isSensitive: m.isSensitive,
          mediaProtection: m.mediaProtection,
        );

  /// Émissions en cours, une par une.
  Future<void> _fileEmission = Future<void>.value();
  int _emissionsEnAttente = 0;

  /// Émet `message:send`, chiffré quand la conversation l'est.
  ///
  /// Conversation chiffrée et chiffrement impossible (réseau, aucun appareil
  /// du correspondant atteint) : RIEN ne part. La ligne reste en file, le
  /// veilleur d'accusé la relancera — un message ne part jamais en clair dans
  /// un fil chiffré.
  Future<void> _emettre(Map<String, dynamic> payload, {required int type}) async {
    try {
      final chiffre = await _chiffrerSiBesoin(payload, type: type);
      final fichierChiffre =
          E2eeService.maybeInstance?.estMediaChiffre(payload['mediaUrl'] as String?) ?? false;
      if (chiffre == null && fichierChiffre) {
        // Fichier chiffré, message en clair : le destinataire n'aurait pas
        // la clé. Ne peut arriver que sur un fil chiffré — on retient.
        throw const _EnvoiRetenu('fichier chiffré, message non chiffré');
      }
      if (chiffre != null) {
        payload
          ..remove('content')
          ..remove('replyToContent')
          ..addAll(chiffre.versJson());
        // Nom et vignette du fichier chiffré : dans la charge seulement.
        if (fichierChiffre) {
          payload
            ..remove('mediaName')
            ..remove('mediaThumb');
        }
      }
      _api.sendSocketEvent(SocketEvents.messageSend, payload);
    } on _EnvoiRetenu catch (e) {
      debugPrint('[MessageSender] message ${payload['clientId']} retenu : ${e.raison}');
    } catch (e) {
      debugPrint('[MessageSender] émission ${payload['clientId']} : $e');
    }
  }

  /// Le corps chiffré de ce message, ou `null` s'il part en clair.
  ///
  /// Aucun appel réseau pour un compte que le chiffrement n'a pas inscrit,
  /// ni pour un groupe (les groupes viennent plus tard). Autocollant et
  /// partage du coffre partent en clair : leur contenu est réécrit par le
  /// serveur à partir de sa propre base.
  Future<EnvoiChiffre?> _chiffrerSiBesoin(
    Map<String, dynamic> payload, {
    required int type,
  }) async {
    final e2ee = E2eeService.maybeInstance;
    if (e2ee == null || type == 10 || type == 11) return null;
    final conversationID = payload['conversationID'] as int;
    final dejaChiffree = await e2ee.estChiffree(conversationID);
    if (!dejaChiffree) {
      if (!await e2ee.estInscrit()) return null;
      final conv = await _dao.getConversation(conversationID);
      if (conv == null || conv.isGroup) return null;
    }
    final replyToID = payload['replyToID'];
    final replyToContent = payload['replyToContent'] as String?;
    try {
      final media = await e2ee.mediaPourCharge(
        payload['mediaUrl'] as String?,
        nom: payload['mediaName'] as String?,
        vignette: payload['mediaThumb'] as String?,
      );
      return await e2ee
          .chiffrer(
            conversationID: conversationID,
            moi: _myId(),
            charge: ChargeE2ee(
              id: payload['clientId'] as String,
              conv: conversationID,
              texte: payload['content'] as String?,
              reponseA: replyToID?.toString(),
              // Sans message cité (réponse à un statut, cité encore sans
              // numéro), le destinataire ne retrouverait pas la citation.
              citation: replyToID == null && (replyToContent?.isNotEmpty ?? false) ? replyToContent : null,
              media: media,
            ),
          )
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      // Fil connu chiffré : on retient. Inconnu (première question au
      // serveur en échec) : on part en clair ; si le fil l'était en fait, le
      // serveur refuse (CONVERSATION_CHIFFREE) et le renvoi repartira
      // chiffré.
      if (dejaChiffree || await e2ee.estChiffree(conversationID)) {
        throw _EnvoiRetenu('$e');
      }
      return null;
    }
  }

  String _newClientId() =>
      'c_${_myId()}_${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(99999)}';
}

class _PendingMediaUpload {
  const _PendingMediaUpload({
    required this.clientId,
    required this.file,
    required this.type,
    required this.mediaName,
    required this.clickSentAt,
    this.content,
    this.mediaDuration,
    this.isForwarded = false,
  });

  final String clientId;
  final File file;
  final int type;
  /// Marqueur d'album ; pour un envoi fichier par fichier, la légende du
  /// premier fichier, sinon `null`.
  final String? content;
  final String mediaName;
  final int? mediaDuration;
  final bool isForwarded;
  final DateTime clickSentAt;
}

/// Un message à chiffrer qui n'a pas pu l'être : il reste en file.
class _EnvoiRetenu implements Exception {
  const _EnvoiRetenu(this.raison);
  final String raison;
}
