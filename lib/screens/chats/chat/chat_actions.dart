// Handlers & logique de l'écran de chat : envoi, médias, vocal, appels.
// part of chat_detail_screen.dart.
part of '../chat_detail_screen.dart';

/// Barre de réaction rapide (menu long-press) — mêmes emojis que
/// WhatsApp/Messenger pour rester dans les habitudes des utilisateurs.
const List<String> _quickReactionEmojis = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

/// Grand côté maximal d'une photo choisie dans la galerie, en pixels.
///
/// Le sélecteur réduit la photo lui-même, en gardant la proportion, mais sans
/// la recompresser (aucune `imageQuality`) : l'encodage final, en WebP, revient
/// à ImageUploadCompressor au moment de l'envoi. Deux compressions successives
/// dégraderaient l'image pour rien. Une photo envoyée comme *document* garde,
/// elle, sa qualité d'origine.
final double _kChatPhotoMaxSide = kCompressedImageLongSide.toDouble();

extension _ChatActions on _ChatDetailScreenState {
  /// Un message système n'est ni sélectionnable, ni transférable, ni
  /// supprimable : ce n'est pas un contenu, c'est une trace d'événement.
  bool _isSelectableMessage(LocalMessage msg) =>
      msg.msgID > 0 && !msg.isDeleted && msg.type != kSystemMessageType;

  bool _isMessageSelected(LocalMessage msg) =>
      _selectedMsgIDs.contains(msg.msgID);

  bool _isAlbumPartiallySelected(List<LocalMessage> items) =>
      items.any((m) => _selectedMsgIDs.contains(m.msgID));

  List<LocalMessage> _resolveSelectedMessages() {
    return _currentMessages
        .where((m) => _selectedMsgIDs.contains(m.msgID))
        .toList()
      ..sort((a, b) => a.sendAt.compareTo(b.sendAt));
  }

  void _enterSelectionMode(LocalMessage seed) {
    if (!_isSelectableMessage(seed)) return;
    _exitSearchMode(refocusInput: false);
    rebuild(() {
      _selectionMode = true;
      _selectedMsgIDs
        ..clear()
        ..add(seed.msgID);
    });
  }

  void _enterSelectionModeAlbum(List<LocalMessage> items) {
    final ids = items
        .where(_isSelectableMessage)
        .map((m) => m.msgID)
        .toSet();
    if (ids.isEmpty) return;
    _exitSearchMode(refocusInput: false);
    rebuild(() {
      _selectionMode = true;
      _selectedMsgIDs
        ..clear()
        ..addAll(ids);
    });
  }

  void _exitSelectionMode() {
    rebuild(() {
      _selectionMode = false;
      _selectedMsgIDs.clear();
    });
  }

  void _toggleSelection(LocalMessage msg) {
    if (!_selectionMode || !_isSelectableMessage(msg)) return;
    final id = msg.msgID;

    if (_selectedMsgIDs.contains(id)) {
      rebuild(() {
        _selectedMsgIDs.remove(id);
        if (_selectedMsgIDs.isEmpty) _selectionMode = false;
      });
      return;
    }

    if (_selectedMsgIDs.length >= _maxSelectionCount) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.maxMessages(_maxSelectionCount))),
      );
      return;
    }

    rebuild(() => _selectedMsgIDs.add(id));
  }

  void _replyToSelected() {
    final selected = _resolveSelectedMessages();
    if (selected.length != 1) return;
    rebuild(() => _replyTo = selected.first);
    _exitSelectionMode();
    _inputFocus.requestFocus();
  }

  Future<void> _shareSelected() async {
    final selected = _resolveSelectedMessages();
    if (selected.isEmpty) return;
    if (!selected.every(canForwardMessage)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.oneOrMoreMessagesCannotBe),
        ),
      );
      return;
    }

    for (final msg in selected) {
      final ok = await MessageShareService.instance.shareMessage(
        message: msg,
        repository: _chat.repository,
      );
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.unableToShareTheMessage)),
        );
        return;
      }
    }
    _exitSelectionMode();
  }

  Future<void> _togglePinSelected() async {
    final selected = _resolveSelectedMessages();
    if (selected.length != 1) return;
    await _togglePin(selected.first);
    if (mounted) _exitSelectionMode();
  }

  void _showInfoSelected() {
    final selected = _resolveSelectedMessages();
    if (selected.length != 1) return;
    _showMessageInfo(selected.first);
    _exitSelectionMode();
  }

  /// Faut-il proposer « Supprimer pour tous » pour ce message ? Même règle que le
  /// serveur (`message_deletion_policy.dart`) : 72 h, expéditeur ou administrateur
  /// de groupe. Le serveur tranche ; ceci évite seulement une option qui échouerait.
  bool _canDeleteForAllMsg(LocalMessage m) {
    if (m.isDeleted) return false;
    final myId = _myId;
    if (myId == null) return false;
    // En attente d'envoi : le message n'est jamais parti, aucune règle serveur.
    if (m.msgID == 0) return m.senderID == myId;
    final senderRole = widget.isGroup
        ? _groupParticipants.where((p) => p.alanyaID == m.senderID).firstOrNull?.role
        : null;
    return canDeleteForAll(
      senderID: m.senderID,
      sendAt: m.sendAt,
      type: m.type,
      isDeleted: m.isDeleted,
      myId: myId,
      isGroup: widget.isGroup,
      myRole: _myGroupRole,
      senderRole: senderRole,
    );
  }

  /// Exécute une suppression : un refus du serveur (72 h dépassées, droits) est
  /// dit à l'utilisateur, et le message est déjà revenu à l'écran.
  Future<bool> _runDelete(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (e) {
      if (mounted) afficherErreur(context, e, domaine: ErrorDomain.chat);
      return false;
    }
  }

  Future<void> _deleteSelected({required bool forAll}) async {
    final ids = _selectedMsgIDs.toList();
    if (ids.isEmpty) return;
    final ok = await _runDelete(() => _chat.repository.deleteMessages(
          ids,
          forAll: forAll,
          conversationID: _convId,
        ));
    if (!mounted) return;
    if (ok) _exitSelectionMode();
  }

  void _showDeleteSelectedMenu() {
    final selected = _resolveSelectedMessages();
    if (selected.isEmpty) return;
    final canDeleteForAll = selected.every(_canDeleteForAllMsg);
    final muted = context.colors.onSurfaceVariant;
    final error = context.colors.error;

    showAppBottomSheet(
      context: context,
      builder: (_) => AppBottomSheet(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: Icon(Icons.delete_outline, color: muted),
              title: Text(context.l10n.deleteForMe),
              onTap: () {
                Navigator.pop(context);
                _deleteSelected(forAll: false);
              },
            ),
            if (canDeleteForAll)
              ListTile(
                leading: Icon(Icons.delete_forever, color: error),
                title: Text(context.l10n.deleteForEveryone),
                onTap: () {
                  Navigator.pop(context);
                  _deleteSelected(forAll: true);
                },
              ),
            AppSpacing.vGapSm,
          ],
        ),
      ),
    );
  }

  Future<void> _forwardSelected() async {
    final selected = _resolveSelectedMessages();
    if (selected.isEmpty) return;
    if (!selected.every(canForwardMessage)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.oneOrMoreMessagesCannotBe),
        ),
      );
      return;
    }

    final bool? ok;
    if (selected.length == 1) {
      ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ForwardMessageScreen(
            message: selected.first,
            excludeConversationId: _convId,
          ),
        ),
      );
    } else {
      ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ForwardMessageScreen(
            messages: selected,
            excludeConversationId: _convId,
          ),
        ),
      );
    }

    if (ok == true && mounted) _exitSelectionMode();
  }

  /// Mentions réellement présentes dans le texte au moment de l'envoi.
  ///
  /// Rien en 1-1 : `@Tous` y serait absurde et un homonyme ne doit pas
  /// déclencher de ciblage.
  ({List<int> ids, bool all}) _resolveMentionsForSend(String text) {
    if (!widget.isGroup) return (ids: const <int>[], all: false);
    final membres = _groupParticipants;
    if (membres.isEmpty) return (ids: const <int>[], all: false);

    final trouvees = resolveMentions(
      text,
      membres,
      allLabelFr: '@Tous',
      allLabelEn: '@All',
    );
    return (
      ids: trouvees
          .where((m) => m.userId != null)
          .map((m) => m.userId!)
          .toSet()
          .toList(),
      all: trouvees.any((m) => m.isAll),
    );
  }

  /// Envoi d'un sticker depuis le plateau (`type = 10`).
  ///
  /// Le verrou Plus est **imposé par le serveur** ; le catalogue (`locked`)
  /// ne sert qu'à l'afficher et à éviter un aller-retour inutile. Un sticker
  /// de pack verrouillé ouvre l'offre au lieu de partir.
  Future<void> _sendSticker(StickerEntry entry) async {
    if (_inputBlocked || _myId == null) return;
    if (entry.locked) {
      unawaited(openPlusOffer(context, feature: PlusFeature.stickersPremium));
      return;
    }
    final convId = await _ensureConversation();
    if (convId == null || !mounted) return;
    _dismissUnreadSeparator();

    // Même résolution de citation que `_sendMessage` : msgID frais.
    final reply = _replyTo;
    int? replyId;
    String? replyContent;
    if (reply != null) {
      replyContent = _previewOf(reply);
      replyId = reply.msgID > 0 ? reply.msgID : null;
      if (replyId == null) {
        for (final m in _currentMessages) {
          if (m.clientId == reply.clientId && m.msgID > 0) {
            replyId = m.msgID;
            break;
          }
        }
      }
    }

    await _chat.repository.sendSticker(
      conversationID: convId,
      sticker: entry.payload,
      mediaUrl: entry.sticker.url,
      replyToID: replyId,
      replyToContent: replyContent,
    );
    unawaited(context.read<StickerRepository>().markUsed(entry.sticker.stickerId));
    if (!mounted) return;
    rebuild(() => _replyTo = null);
    _scrollToBottom();
  }

  Future<void> _sendMessage() async {
    if (_inputBlocked) return;
    final text = _messageController.text.trim();
    if (text.isEmpty || _myId == null) return;

    final convId = await _ensureConversation();
    if (convId == null) return;

    // Répondre = on quitte le mode « rattrapage » : plus de bandeau non lus.
    _dismissUnreadSeparator();

    // Résoudre un msgID frais : le snapshot `_replyTo` peut encore avoir
    // msgID=0 si la vidéo était en cours d'ack au moment du long-press.
    final reply = _replyTo;
    int? replyId;
    String? replyContent;
    if (reply != null) {
      replyContent = _previewOf(reply);
      replyId = reply.msgID > 0 ? reply.msgID : null;
      if (replyId == null) {
        for (final m in _currentMessages) {
          if (m.clientId == reply.clientId && m.msgID > 0) {
            replyId = m.msgID;
            break;
          }
        }
      }
    }

    // Résolu sur le TEXTE FINAL, pas sur ce qui a été choisi dans l'overlay :
    // l'utilisateur a pu effacer un « @Marc » après l'avoir inséré, et une
    // notification partirait alors sans trace visible dans le message.
    final mentions = _resolveMentionsForSend(text);

    _chat.repository.sendText(
      conversationID: convId,
      content: text,
      replyToID: replyId,
      replyToContent: replyContent,
      mentions: mentions.ids,
      mentionsAll: mentions.all,
    );

    _messageController.clear();
    _clearDraft();
    rebuild(() {
      _hasText = false;
      _replyTo = null;
    });
    _stopTyping();
    _scrollToBottom();
  }

  String _previewOf(LocalMessage m) {
    // Vue unique : ne jamais exposer la légende hors de la visionneuse.
    if (m.isViewOnce) return _mediaLabel(m.type, mediaName: m.mediaName);
    // Localisation : JSON lat/lng — ne jamais exposer le content brut.
    if (m.type == 5) return locationPreviewLabel(m.content);
    // Contact : JSON — ne jamais exposer le content brut.
    if (m.type == 7) return contactPreviewLabel(m.content);
    // Sticker : JSON — « 😂 Sticker », jamais le content brut.
    if (m.type == kStickerMessageType) return stickerPreviewLabel(m.content);
    // Boutons de bienvenue : JSON également. Sans ce cas, une citation affichait
    // `{"buttons":[…]}` tel quel.
    if (m.type == kWelcomeCtaMessageType) {
      final cta = WelcomeCtaPayload.tryParse(m.content);
      if (cta != null && cta.buttons.isNotEmpty) {
        return cta.buttons.map((b) => b.label).join(' · ');
      }
      return context.l10n.discussionFallback;
    }
    // Message système : JSON aussi. Le swipe-répondre est déjà neutralisé par
    // le court-circuit de rendu, mais la citation reste protégée ici.
    if (m.type == kSystemMessageType) {
      return SystemEventPayload.tryParse(m.content)
              ?.label(_myId ?? 0, context.l10n) ??
          '';
    }
    // Trajet : JSON — afficher un libellé lisible au lieu du payload brut.
    if (m.type == kTripMessageType) {
      final trajet = TripCardPayload.tryParse(m.content);
      if (trajet != null) return trajet.previewLabel(context.l10n);
      return context.l10n.tripsCardFallback;
    }
    // Fichier du coffre : JSON — le nom, jamais le payload.
    if (m.type == kSafeboxShareMessageType) {
      return SafeboxSharePayload.tryParse(m.content)?.previewLabel(context.l10n) ??
          context.l10n.safeboxShareFallback;
    }
    // Item d'album : aperçu du média seul (pas du groupe).
    if (isAlbumMarkerContent(m.content)) {
      return _mediaLabel(m.type, mediaName: m.mediaName);
    }
    // Conserver les marqueurs (*gras*, etc.) : la citation les rend via parseRichSpans.
    if (m.content != null && m.content!.isNotEmpty) return m.content!;
    // Fichier : préférer le nom (ex. document.pdf) au libellé générique.
    if (m.type == 4) {
      final name = m.mediaName?.trim();
      if (name != null && name.isNotEmpty) return name;
    }
    return _mediaLabel(m.type, mediaName: m.mediaName);
  }

  Future<void> _pickLocation() async {
    final convId = await _ensureConversation();
    if (convId == null || !mounted) return;

    final result = await Navigator.push<LocationSendResult>(
      context,
      MaterialPageRoute(builder: (_) => const LocationPickerScreen()),
    );
    if (result == null || !mounted) return;

    await _chat.repository.sendLocation(
      conversationID: convId,
      location: result.payload,
    );
    _scrollToBottom();
  }

  /// Ouvre le hub des trajets.
  ///
  /// Volontairement, on n'envoie **rien** dans cette conversation : un trajet
  /// s'adresse au cercle de confiance en entier, pas à l'interlocuteur du
  /// moment. Le menu n'est qu'un raccourci — la carte arrivera d'elle-même
  /// chez les membres du cercle, celui-ci compris s'il en fait partie.
  Future<void> _startTrip() async {
    if (!mounted) return;
    Navigator.pop(context); // referme la feuille de pièces jointes
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TripsHubScreen()),
    );
  }

  Future<void> _pickContact() async {
    final convId = await _ensureConversation();
    if (convId == null || !mounted) return;

    final payload = await showAppBottomSheet<ContactPayload>(
      context: context,
      builder: (_) => const SharePreferredContactSheet(),
    );
    if (payload == null || !mounted) return;

    await _chat.repository.sendContact(
      conversationID: convId,
      contact: payload,
    );
    _scrollToBottom();
  }

  /// Envoi d'un fichier du coffre-fort (type 11). Un fichier pris dans le
  /// coffre part tout de suite ; un fichier du téléphone partira de lui-même
  /// à la fin de son dépôt (SafeboxController, envoyeur posé par l'accueil).
  Future<void> _pickSafebox() async {
    final convId = await _ensureConversation();
    if (convId == null || !mounted) return;
    final payload = await showSafeboxSend(context, conversationId: convId);
    if (payload == null || !mounted) return;
    await _chat.repository.sendSafeboxShare(conversationID: convId, payload: payload);
    _scrollToBottom();
  }

  /// Fichiers trop lourds pour une discussion : le coffre-fort les envoie
  /// jusqu'à 1 Go (conception du coffre, section 07). Ils entrent dans le
  /// coffre de l'expéditeur puis partent ici. Sans coffre joignable, ou si
  /// aucun ne tient même dans le coffre, le refus habituel ([sinon]).
  Future<void> _proposerCoffre(List<SafeboxPick> fichiers, {required VoidCallback sinon}) async {
    if (fichiers.isEmpty || !mounted) return;
    final coffre = context.read<SafeboxController>();
    var vue = coffre.overview;
    if (vue == null) {
      try {
        vue = await coffre.refreshOverview();
      } catch (_) {}
    }
    if (!mounted) return;
    final max = vue?.limits.maxFileBytes ?? 0;
    // Coffre en lecture seule : il ne prend plus de fichiers, la proposition
    // n'a pas lieu d'être.
    final eligibles =
        vue?.readOnly == true ? <SafeboxPick>[] : fichiers.where((f) => f.size > 0 && f.size <= max).toList();
    if (eligibles.isEmpty) {
      sinon();
      return;
    }
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.lock_outline),
        title: Text(l10n.safeboxOfferTitle),
        content: Text(eligibles.length == 1
            ? l10n.safeboxOfferBody(
                formatBytes(eligibles.first.size, l10n), MediaUploadLimits.maxMegabytes, formatBytes(max, l10n))
            : l10n.safeboxOfferBodyMany(eligibles.length, MediaUploadLimits.maxMegabytes, formatBytes(max, l10n))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.safeboxOfferAction)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final convId = await _ensureConversation();
    if (convId == null || !mounted) return;
    await sendPhoneFilesViaSafebox(context, conversationId: convId, picks: eligibles);
  }

  static SafeboxPick _pickDe(File f, {String? nom}) => SafeboxPick(
        path: f.path,
        name: (nom != null && nom.trim().isNotEmpty) ? nom : f.path.split('/').last,
        size: f.existsSync() ? f.lengthSync() : 0,
      );

  bool _canEditMessage(LocalMessage msg) {
    // Fil chiffré : seul un texte écrit APRÈS le passage en chiffré se
    // modifie — rescellé pour tous les appareils, jamais en clair. Un ancien
    // message en clair, non : le texte modifié entrerait lisible dans un fil
    // annoncé chiffré. Ni un message dont cet appareil n'a pas le texte.
    final depuis = _e2eeDepuis;
    if (depuis != null) {
      if (msg.type != 0 || msg.sendAt.isBefore(depuis)) return false;
      if (msg.msgID == 0 || !e2eeEstTexteReel(msg.content)) return false;
    }
    final sent = msg.sendAt.toUtc();
    return DateTime.now().toUtc().difference(sent) <= _messageEditWindow;
  }

  void _showMessageMenu(LocalMessage msg, bool isMe) {
    final officialIncoming = !isMe && _isOfficialPeer;
    final isText = msg.type == 0;
    final primary = context.colors.primary;
    final error = context.colors.error;
    final muted = context.colors.onSurfaceVariant;
    showAppBottomSheet(
      context: context,
      builder: (_) => AppBottomSheet(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (msg.msgID != 0 && !msg.isDeleted && !officialIncoming)
              _buildQuickReactionBar(msg),
            if (_isSelectableMessage(msg))
              ListTile(
                leading: Icon(Icons.check_circle_outline, color: primary),
                title: Text(context.l10n.select),
                onTap: () {
                  Navigator.pop(context);
                  _enterSelectionMode(msg);
                },
              ),
            // Si le message est en échec d'envoi, on propose en priorité le retry.
            if (isMe && msg.status == 4 && msg.failureCode == null)
              ListTile(
                leading: Icon(Icons.refresh, color: primary),
                title: Text(context.l10n.retrySending),
                onTap: () {
                  Navigator.pop(context);
                  _chat.repository.retryMessage(msg.clientId);
                },
              ),
            if (!officialIncoming)
              ListTile(
                leading: Icon(Icons.reply, color: primary),
                title: Text(context.l10n.reply),
                onTap: () {
                  Navigator.pop(context);
                  rebuild(() => _replyTo = msg);
                  _inputFocus.requestFocus();
                },
              ),
            if (canForwardMessage(msg))
              ListTile(
                leading: Icon(Icons.forward, color: primary),
                title: Text(context.l10n.forward),
                onTap: () {
                  Navigator.pop(context);
                  _openForwardPicker(msg);
                },
              ),
            if (_canSaveMediaToDevice(msg))
              ListTile(
                leading: Icon(Icons.download_rounded, color: primary),
                title: Text(MediaSaveFeedback.actionLabel(context, msg.type)),
                onTap: () {
                  Navigator.pop(context);
                  _saveMediaToDevice(msg);
                },
              ),
            // Document sensible : seule une copie SIGNÉE sort.
            if (msg.isSensitive && !msg.isDeleted && msg.status != 0)
              ListTile(
                leading: Icon(Icons.download_rounded, color: primary),
                title: Text(context.l10n.sensitiveSaveSigned),
                onTap: () {
                  Navigator.pop(context);
                  _saveSensitiveCopy(msg);
                },
              ),
            if (canForwardMessage(msg))
              ListTile(
                leading: Icon(Icons.share_outlined, color: primary),
                title: Text(context.l10n.share),
                onTap: () {
                  Navigator.pop(context);
                  _shareMessage(msg);
                },
              ),
            // Traduction à la demande : le chemin pour l'historique, pour qui a
            // désactivé l'automatique, et le rattrapage quand la détection a
            // renvoyé « indéterminé ». Masqué si le message est déjà traduit.
            if (!isMe &&
                translatableTextOf(msg) != null &&
                msg.translationState != MessageTranslationState.done)
              ListTile(
                leading: Icon(Icons.translate, color: primary),
                title: Text(context.l10n.translate),
                onTap: () async {
                  Navigator.pop(context);
                  // Un contact abonné ouvre la traduction des messages échangés
                  // avec lui : le panneau payant ne s'affiche que si ni l'un ni
                  // l'autre n'y a droit.
                  final peerHasPlus = resolveAccountBadge(
                        _peerAccountType,
                        _peerVerificationStatus,
                      ) ==
                      AccountBadge.cocheVerifiee;
                  if (!peerHasPlus &&
                      !guardPlus(context, PlusFeature.translation)) {
                    return;
                  }
                  final service = MessageTranslationService.maybeInstance;
                  if (service == null) return;
                  var outcome = await service.translateNow(msg);
                  if (!mounted) return;

                  // Modèle manquant : on propose le téléchargement ici même.
                  // L'utilisateur vient de demander une traduction — l'envoyer
                  // la chercher dans les réglages lui faisait cinq étapes, et
                  // donnait l'impression que le bouton n'avait rien fait.
                  final source = outcome.sourceLang;
                  if (outcome.state == MessageTranslationState.missingModel &&
                      source != null &&
                      source.isNotEmpty) {
                    if (await promptTranslationModelDownload(context, source)) {
                      if (!mounted) return;
                      outcome = await service.translateNow(msg);
                    }
                    if (!mounted) return;
                  }
                  final state = outcome.state;

                  // `done` et `missingModel` se voient dans la bulle : elle
                  // affiche la traduction ou le bouton de téléchargement.
                  // Les deux autres issues ne changent rien à l'écran — sans
                  // ce retour, l'action semblerait n'avoir servi à rien.
                  final l10n = context.l10n;
                  final String? message = switch (state) {
                    MessageTranslationState.skipped =>
                      l10n.translationUnavailable,
                    MessageTranslationState.failed => l10n.translationFailed,
                    _ => null,
                  };
                  if (message != null) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(message)));
                  }
                },
              ),
            if (msg.msgID != 0 && !msg.isDeleted)
              ListTile(
                leading: Icon(
                  msg.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                  color: primary,
                ),
                title: Text(msg.isPinned ? context.l10n.unpin2 : context.l10n.pin),
                onTap: () {
                  Navigator.pop(context);
                  _togglePin(msg);
                },
              ),
            if (isText && msg.content != null && !estEnAttenteE2ee(msg.content))
              ListTile(
                leading: Icon(Icons.copy, color: primary),
                title: Text(context.l10n.copy),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: msg.content!));
                  Navigator.pop(context);
                },
              ),
            // Un sticker n'est jamais modifiable (isText exclut le type 10).
            if (isMe && isText && !msg.isDeleted && _canEditMessage(msg))
              ListTile(
                leading: Icon(Icons.edit, color: primary),
                title: Text(context.l10n.edit),
                onTap: () {
                  Navigator.pop(context);
                  _showEditDialog(msg);
                },
              ),
            if (_canDeleteForAllMsg(msg))
              ListTile(
                leading: Icon(Icons.delete_forever, color: error),
                title: Text(context.l10n.deleteForEveryone),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(_runDelete(() => _chat.repository.deleteMessage(
                        msg.msgID,
                        forAll: true,
                        conversationID: _convId,
                        clientId: msg.msgID == 0 ? msg.clientId : null,
                      )));
                },
              ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: muted),
              title: Text(context.l10n.deleteForMe),
              onTap: () {
                Navigator.pop(context);
                _chat.repository.deleteMessage(
                  msg.msgID,
                  forAll: false,
                  conversationID: _convId,
                  clientId: msg.msgID == 0 ? msg.clientId : null,
                );
              },
            ),
            if (msg.msgID != 0)
              ListTile(
                leading: Icon(Icons.info_outline, color: primary),
                title: Text(context.l10n.infoAction),
                onTap: () {
                  Navigator.pop(context);
                  _showMessageInfo(msg);
                },
              ),
            // Signaler ne concerne que ce qu'on reçoit d'un tiers : son propre
            // message se supprime, et le compte officiel se signale à personne.
            // `msgID != 0` est requis — le serveur ne connaît pas encore un
            // message qui n'a pas fini de partir.
            if (!isMe && !officialIncoming && msg.msgID != 0 && !msg.isDeleted)
              ListTile(
                leading: Icon(Icons.flag_outlined, color: error),
                title: Text(context.l10n.reportAction),
                onTap: () {
                  Navigator.pop(context);
                  showReportSheet(
                    context,
                    targetType: 'message',
                    targetId: msg.msgID,
                  );
                },
              ),
            AppSpacing.vGapSm,
          ],
        ),
      ),
    );
  }

  /// Rangée d'emojis rapides + bouton « plus » en haut du menu long-press.
  /// L'emoji déjà utilisé par l'utilisateur (le cas échéant) est mis en avant.
  Widget _buildQuickReactionBar(LocalMessage msg) {
    final mine = _currentReactionsByMsg[msg.msgID]
        ?.where((r) => r.userID == _myId)
        .map((r) => r.emoji)
        .toList();
    final myEmoji = (mine != null && mine.isNotEmpty) ? mine.first : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final emoji in _quickReactionEmojis)
            _QuickReactionButton(
              emoji: emoji,
              selected: emoji == myEmoji,
              onTap: () {
                _toggleReaction(msg, emoji);
                Navigator.pop(context);
              },
            ),
          Semantics(
            button: true,
            label: context.l10n.moreReactions,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () {
                Navigator.pop(context);
                _openReactionPicker(msg);
              },
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xs),
                child: Icon(Icons.add_circle_outline, color: context.colors.onSurfaceVariant),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Pose/retire ma réaction sur [msg] (une seule réaction par utilisateur :
  /// un nouvel emoji remplace le précédent, le même emoji le retire).
  Future<void> _toggleReaction(LocalMessage msg, String emoji) async {
    if (msg.msgID == 0 || _myId == null) return;
    final mine = _currentReactionsByMsg[msg.msgID]
        ?.where((r) => r.userID == _myId)
        .toList();
    final currentEmoji = (mine != null && mine.isNotEmpty) ? mine.first.emoji : null;
    final removing = currentEmoji == emoji;
    _applyOptimisticReaction(msg.msgID, removing ? null : emoji);
    try {
      if (removing) {
        await _chat.repository.removeReaction(
          msg.msgID,
          conversationID: _convId,
        );
      } else {
        await _chat.repository.setReaction(
          msg.msgID,
          emoji,
          conversationID: _convId,
        );
      }
    } catch (_) {
      _applyOptimisticReaction(msg.msgID, currentEmoji);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailedPleaseTryAgain)),
      );
    }
  }

  /// Sélecteur d'emoji complet (« + » de la barre rapide), pour réagir avec
  /// un emoji hors des 6 choix par défaut.
  void _openReactionPicker(LocalMessage msg) {
    showAppBottomSheet(
      context: context,
      builder: (_) => AppBottomSheet(
        child: SizedBox(
          height: 280,
          child: EmojiPicker(
            onEmojiSelected: (category, emoji) {
              _toggleReaction(msg, emoji.emoji);
              Navigator.pop(context);
            },
            config: const Config(height: 280),
          ),
        ),
      ),
    );
  }

  /// Feuille « Détails du message ».
  ///
  /// Vue EXPÉDITEUR (mes messages) : Livré à (deliveredAt), Lu à (readAt)
  /// — context.l10n.sentAt retiré (peu utile pour l'expéditeur).
  ///
  /// Vue DESTINATAIRE (messages reçus) : Appui sur envoyer (clickSentAt) et
  /// Envoyé à (sendAt).
  ///
  /// Vue DESTINATAIRE (messages reçus) : Appui sur envoyer (clickSentAt)
  /// uniquement — context.l10n.sentAt retiré (redondant, peu utile pour le destinataire).
  void _showMessageInfo(LocalMessage msg) {
    final isMe = msg.senderID == _myId;

    // Mon message de groupe, confirmé par le serveur : qui l'a lu, reçu, ou pas
    // encore reçu, membre par membre.
    final convId = _convId;
    if (widget.isGroup && isMe && msg.msgID > 0 && convId != null) {
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => GroupMessageInfoScreen(
          message: msg,
          conversationId: convId,
        ),
      ));
      return;
    }

    String fmt(DateTime? d) {
      if (d == null) return '—';
      final l = d.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      return context.l10n.dateAtTimeFull(l.day, l.month, l.year, '${two(l.hour)}:${two(l.minute)}:${two(l.second)}');
    }

    // Fuseau horaire lisible à partir du nom (pays de l'expéditeur, ex.
    // "Africa/Douala") et du décalage en heures renvoyés par le serveur
    // (dérivés via jointure `users` → `pays`, jamais stockés par message).
    // Si l'info n'est pas encore disponible (ancien message / hors-ligne),
    // on retombe sur le fuseau de CET appareil.
    String tzLabel(String? name, int? offsetHours) {
      String tzName;
      int offMin;
      if (name != null && name.isNotEmpty && offsetHours != null) {
        tzName = name;
        offMin = offsetHours * 60;
      } else {
        final now = DateTime.now();
        tzName = now.timeZoneName;
        offMin = now.timeZoneOffset.inMinutes;
      }
      final sign = offMin.isNegative ? '-' : '+';
      final h = (offMin.abs() ~/ 60).toString().padLeft(2, '0');
      final m = (offMin.abs() % 60).toString().padLeft(2, '0');
      return '$tzName (UTC$sign$h:$m)';
    }

    Widget line(IconData icon, String label, String value, {String? tz}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: context.colors.onSurfaceVariant),
              AppSpacing.hGapSm,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style: context.text.labelSmall
                            ?.copyWith(color: context.colors.onSurfaceVariant)),
                    Text(value, style: context.text.bodyMedium),
                    if (tz != null)
                      Text(tz,
                          style: context.text.labelSmall
                              ?.copyWith(color: context.colors.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
        );

    final rows = <Widget>[];
    // Fuseau horaire unique du message (celui de l'expéditeur, capturé une
    // seule fois à l'envoi) — affiché à côté de chaque horodatage.
    final tz = tzLabel(msg.messageTz, msg.messageTzOffset);
    if (isMe) {
      rows.add(line(
        Icons.done_all_outlined,
        context.l10n.deliveredAt,
        msg.deliveredAt != null ? fmt(msg.deliveredAt) : context.l10n.notDeliveredYet,
      ));
      rows.add(line(
        Icons.visibility_outlined,
        context.l10n.readAt,
        msg.readAt != null ? fmt(msg.readAt) : context.l10n.notYetRead,
      ));
    } else {
      rows.add(line(
        Icons.touch_app_outlined,
        context.l10n.sentOnTapSend,
        msg.clickSentAt != null ? fmt(msg.clickSentAt) : '—',
      ));
      rows.add(line(Icons.send_outlined, context.l10n.sentAt, fmt(msg.sendAt)));
    }
    rows.add(line(Icons.public, context.l10n.timeZoneLabel, tz));

    showAppBottomSheet(
      context: context,
      builder: (_) => AppBottomSheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(context.l10n.messageDetails, style: context.text.titleSmall),
            ),
            ...rows,
            AppSpacing.vGapSm,
          ],
        ),
      ),
    );
  }

  void _openForwardPicker(LocalMessage msg) {
    if (!canForwardMessage(msg)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.thisMessageCannotBeForwardedRight),
        ),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ForwardMessageScreen(
          message: msg,
          excludeConversationId: _convId,
        ),
      ),
    );
  }

  /// Une vue unique ne laisse aucune trace, un message supprimé n'a plus de
  /// contenu, et seuls les types photo/vidéo/document ont une destination sur
  /// l'appareil.
  bool _canSaveMediaToDevice(LocalMessage msg) {
    if (msg.isViewOnce || msg.isDeleted) return false;
    // Document sensible : jamais l'original ; seule une copie signée sort.
    if (msg.isSensitive) return false;
    if (msg.type != 1 && msg.type != 2 && msg.type != 4) return false;
    final hasLocal = msg.localMediaPath != null &&
        File(msg.localMediaPath!).existsSync();
    final hasUrl = msg.mediaUrl != null && msg.mediaUrl!.isNotEmpty;
    return hasLocal || hasUrl;
  }

  Future<void> _saveMediaToDevice(
    LocalMessage msg, {
    bool force = false,
  }) async {
    if (!_canSaveMediaToDevice(msg)) return;

    // Déjà sur l'appareil : on l'annonce plutôt que de créer un doublon en
    // silence — la copie supplémentaire reste offerte, mais assumée.
    if (!force &&
        await AlanyaMediaExportService.instance.isExported(msg.msgID)) {
      if (!mounted) return;
      MediaSaveFeedback.showAlreadySaved(
        context,
        msg.type,
        onSaveAgain: () => _saveMediaToDevice(msg, force: true),
      );
      return;
    }

    final ok = await AlanyaMediaExportService.instance.saveNow(
      type: msg.type,
      localPath: msg.localMediaPath,
      networkUrl: msg.mediaUrl,
      mediaName: msg.mediaName,
      msgID: msg.msgID,
    );
    if (!mounted) return;
    if (ok) {
      MediaSaveFeedback.showSaved(context, msg.type);
    } else {
      MediaSaveFeedback.showFailed(context);
    }
  }

  Future<void> _shareMessage(LocalMessage msg) async {
    if (!canForwardMessage(msg)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.thisMessageCannotBeSharedRight),
        ),
      );
      return;
    }

    final ok = await MessageShareService.instance.shareMessage(
      message: msg,
      repository: _chat.repository,
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.unableToShareTheMessage)),
      );
    }
  }

  void _openForwardAlbumPicker(List<LocalMessage> items) {
    if (!canForwardAlbum(items)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.thisAlbumCannotBeForwardedRight),
        ),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ForwardMessageScreen(
          albumItems: items,
          excludeConversationId: _convId,
        ),
      ),
    );
  }

  Future<void> _downloadAlbumMedia(List<LocalMessage> items) async {
    final pending = items.where(_needsMediaDownload).toList();
    if (pending.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.albumMediaAlreadyDownloaded)),
      );
      return;
    }

    final marker = parseAlbumMarker(items.first.content);
    final albumKey = marker?.albumId ?? items.first.msgID.toString();
    rebuild(() => _downloadingAlbumIds.add(albumKey));
    try {
      for (final msg in pending) {
        final path = await _downloadReceivedMedia(msg);
        if (!mounted) return;
        if (path == null) return;
      }
    } finally {
      if (mounted) {
        rebuild(() => _downloadingAlbumIds.remove(albumKey));
      } else {
        _downloadingAlbumIds.remove(albumKey);
      }
    }
  }

  String? _albumDownloadKey(List<LocalMessage> items) {
    if (items.isEmpty) return null;
    final marker = parseAlbumMarker(items.first.content);
    return marker?.albumId ?? items.first.msgID.toString();
  }

  void _showAlbumMenu(List<LocalMessage> items, bool isMe) {
    final primary = context.colors.primary;
    final error = context.colors.error;
    final muted = context.colors.onSurfaceVariant;
    showAppBottomSheet(
      context: context,
      builder: (_) => AppBottomSheet(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: Icon(Icons.check_circle_outline, color: primary),
              title: Text(context.l10n.selectCount(items.length)),
              onTap: () {
                Navigator.pop(context);
                _enterSelectionModeAlbum(items);
              },
            ),
            if (canForwardAlbum(items))
              ListTile(
                leading: Icon(Icons.forward, color: primary),
                title: Text(context.l10n.forwardAlbumCount(items.length)),
                onTap: () {
                  Navigator.pop(context);
                  _openForwardAlbumPicker(items);
                },
              ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: muted),
              title: Text(context.l10n.deleteForMe),
              onTap: () {
                Navigator.pop(context);
                final ids = items
                    .map((m) => m.msgID)
                    .where((id) => id > 0)
                    .toList();
                if (ids.isNotEmpty) {
                  _chat.repository.deleteMessages(
                    ids,
                    forAll: false,
                    conversationID: _convId,
                  );
                }
              },
            ),
            if (items.every(_canDeleteForAllMsg))
              ListTile(
                leading: Icon(Icons.delete_forever, color: error),
                title: Text(context.l10n.deleteForEveryone),
                onTap: () {
                  Navigator.pop(context);
                  final ids = items
                      .map((m) => m.msgID)
                      .where((id) => id > 0)
                      .toList();
                  if (ids.isNotEmpty) {
                    unawaited(_runDelete(() => _chat.repository.deleteMessages(
                          ids,
                          forAll: true,
                          conversationID: _convId,
                        )));
                  }
                },
              ),
            AppSpacing.vGapSm,
          ],
        ),
      ),
    );
  }

  Future<void> _togglePin(LocalMessage msg) async {
    if (msg.msgID == 0) return;
    try {
      await _chat.repository.setMessagePinned(msg.msgID, !msg.isPinned);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailedPleaseTryAgain)),
      );
    }
  }

  void _showEditDialog(LocalMessage msg) {
    if (!_canEditMessage(msg)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.editingIsOnlyPossibleWithin30),
        ),
      );
      return;
    }
    final ctrl = TextEditingController(text: msg.content ?? '');
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(context.l10n.editMessage),
        content: TextField(controller: ctrl, autofocus: true, maxLines: null),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.commonCancel)),
          ElevatedButton(
            onPressed: () {
              final t = ctrl.text.trim();
              if (t.isNotEmpty && msg.msgID != 0) _chat.repository.editMessage(msg.msgID, t);
              Navigator.pop(context);
            },
            child: Text(context.l10n.commonSave),
          ),
        ],
      ),
    );
  }

  // ── Médias ─────────────────────────────────────────────────────────
  /// Le menu des pièces jointes (docs/design/feuille-pieces-jointes.md).
  ///
  /// Deux étages. En haut, une grille régulière de quatre colonnes pour les
  /// envois de tous les jours, la galerie en tête (photos ET vidéos, comme
  /// l'attend quiconque ouvre une galerie). En bas, les deux envois protégés,
  /// en cartes qui disent ce qu'ils font : « Sensible » et « Coffre-fort »
  /// seuls, sous une icône, ne s'expliquaient pas.
  ///
  /// La vue unique se choisit sur l'écran d'envoi, à côté de la légende.
  void _showAttachSheet() {
    final sem = context.semantic;
    final l10n = context.l10n;
    showAppBottomSheet(
      context: context,
      builder: (_) => AppBottomSheet(
        // Défile si l'écran est trop bas (téléphone couché).
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _attachGrid([
                _attachTile(Icons.photo_library_outlined, l10n.gallery, sem.info, _pickFromGallery),
                _attachTile(Icons.photo_camera_outlined, l10n.camera, context.colors.primary, _pickImageFromCamera),
                _attachTile(Icons.description_outlined, l10n.attachDocument, sem.warning, _pickFile),
                _attachTile(Icons.music_note_outlined, l10n.music, context.colors.tertiary, _pickMusic),
                _attachTile(Icons.location_on_outlined, l10n.location2, sem.success, _pickLocation),
                _attachTile(Icons.person_outline, l10n.contact2, sem.info, _pickContact),
                // Voisin de « position » : c'est là que vit le réflexe « je
                // partage où je suis ». Une position est un instantané, un
                // trajet un engagement à confirmer son arrivée.
                _attachTile(Icons.route_outlined, l10n.attachTrip, context.colors.primary, _startTrip),
              ]),
              AppSpacing.vGapMd,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                child: Text(
                  l10n.attachProtectedSection,
                  style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant),
                ),
              ),
              AppSpacing.vGapSm,
              // Hauteur commune : les deux cartes s'alignent même quand un
              // titre passe sur deux lignes.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Document sensible : visionneuse protégée seulement, ni
                    // transfert ni partage, copie signée à l'enregistrement.
                    Expanded(
                      child: _attachProtected(
                        Icons.verified_user_outlined,
                        l10n.attachSensitiveTitle,
                        l10n.attachSensitiveDetail,
                        context.colors.error,
                        _pickSensitive,
                      ),
                    ),
                    AppSpacing.hGapSm,
                    // Coffre-fort : les fichiers trop gros pour une discussion,
                    // qui passent par le coffre et non par les médias.
                    Expanded(
                      child: _attachProtected(
                        Icons.lock_outline,
                        l10n.safeboxShareAttach,
                        l10n.attachSafeboxDetail,
                        context.colors.primary,
                        _pickSafebox,
                      ),
                    ),
                  ],
                ),
              ),
              AppSpacing.vGapSm,
            ],
          ),
        ),
      ),
    );
  }

  /// Grille de [colonnes] entrées de même largeur, alignée à gauche : la
  /// dernière rangée se complète de cases vides, jamais d'entrées invisibles.
  Widget _attachGrid(List<Widget> entrees, {int colonnes = 4}) {
    final rangees = <Widget>[];
    for (var i = 0; i < entrees.length; i += colonnes) {
      final rang = entrees.sublist(i, i + colonnes > entrees.length ? entrees.length : i + colonnes);
      rangees.add(Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final e in rang) Expanded(child: e),
          for (var k = rang.length; k < colonnes; k++) const Expanded(child: SizedBox()),
        ],
      ));
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rangees);
  }

  /// Une entrée de la grille : pastille arrondie teintée, libellé dessous.
  Widget _attachTile(IconData icon, String label, Color color, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: () {
          Navigator.pop(context);
          onTap();
        },
        borderRadius: AppRadius.brMd,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: color.withAlpha(28), borderRadius: AppRadius.brLg),
                child: Icon(icon, color: color, size: 26),
              ),
              AppSpacing.vGapSm,
              Text(
                label,
                style: context.text.bodySmall?.copyWith(fontWeight: FontWeight.w500),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Une carte d'envoi protégé : ce que c'est, et ce que ça garantit.
  Widget _attachProtected(IconData icon, String titre, String detail, Color color, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: '$titre. $detail',
      excludeSemantics: true,
      child: Material(
        color: color.withAlpha(18),
        borderRadius: AppRadius.brMd,
        child: InkWell(
          onTap: () {
            Navigator.pop(context);
            onTap();
          },
          borderRadius: AppRadius.brMd,
          // Icône au-dessus : le titre a toute la largeur de la carte
          // (« Document sensible » ne tenait pas à côté de l'icône sur un
          // écran de 360 dp).
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: 24),
                AppSpacing.vGapSm,
                Text(
                  titre,
                  style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Galerie : photos et vidéos ensemble, dans un même envoi (album mixte).
  Future<void> _pickFromGallery() async {
    final limit = ChatRepository.maxAlbumItems;
    final picked = await _picker.pickMultipleMedia(
      maxWidth: _kChatPhotoMaxSide,
      maxHeight: _kChatPhotoMaxSide,
      limit: limit < 2 ? 2 : limit,
    );
    if (picked.isEmpty) return;
    if (picked.length > limit && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${context.l10n.maxMedias(limit)} ${context.l10n.albumFirstOnly(limit)}'),
        ),
      );
    }
    final retenus = picked.take(limit).toList();
    final videos = await _videoItemsFrom([for (final x in retenus) if (_estVideo(x)) x]);
    final items = <AlbumSendItem>[];
    var v = 0;
    for (final x in retenus) {
      if (!_estVideo(x)) {
        items.add(AlbumSendItem(file: File(x.path), type: 1));
      } else {
        // Une vidéo écartée (trop lourde, proposée au coffre) laisse sa place.
        while (v < videos.length && videos[v].file.path != x.path) {
          v++;
        }
        if (v < videos.length) items.add(videos[v++]);
      }
    }
    await _composeAndSendMedia(items);
  }

  /// Le sélecteur rend un mélange : la nature se lit au type MIME, à défaut à
  /// l'extension.
  static bool _estVideo(XFile x) {
    final mime = x.mimeType ?? lookupMimeType(x.path) ?? lookupMimeType(x.name) ?? '';
    return mime.startsWith('video/');
  }

  /// Photos de la galerie, au plus [limit] (le surplus est signalé).
  Future<List<AlbumSendItem>> _pickPhotoItems(int limit) async {
    if (limit <= 0) return const [];
    final picked = await _picker.pickMultiImage(
      maxWidth: _kChatPhotoMaxSide,
      maxHeight: _kChatPhotoMaxSide,
      limit: limit < 2 ? 2 : limit,
    );
    if (picked.isEmpty) return const [];

    if (picked.length > limit) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${context.l10n.maxPhotos(ChatRepository.maxAlbumItems)} '
              '${context.l10n.albumFirstOnly(ChatRepository.maxAlbumItems)}',
            ),
          ),
        );
      }
    }

    return picked
        .take(limit)
        .map((x) => AlbumSendItem(file: File(x.path), type: 1))
        .toList();
  }

  Future<int?> _readVideoDuration(File file) async {
    final ctrl = VideoPlayerController.file(file);
    try {
      await ctrl.initialize();
      return ctrl.value.duration.inSeconds;
    } catch (e) {
      debugPrint('[ChatDetail] durée vidéo non lue ($e)');
      return null;
    } finally {
      await ctrl.dispose();
    }
  }

  Future<void> _pickImageFromCamera() async {
    final result = await Navigator.push<CameraResult>(
      context,
      MaterialPageRoute(
        builder: (_) => CameraScreen(onPickFromGallery: _pickFromGallery),
      ),
    );
    if (result == null || !mounted) return;

    final type = result.isVideo ? 2 : 1;
    int? durSec;
    if (result.isVideo) {
      durSec = await _readVideoDuration(File(result.file.path));
    }
    await _composeAndSendMedia(
      [AlbumSendItem(file: File(result.file.path), type: type, duration: durSec)],
    );
  }

  /// Vidéos de la galerie, au plus [limit] ; les trop lourdes sont écartées
  /// (et signalées).
  Future<List<AlbumSendItem>> _pickVideoItems(int limit) async {
    if (limit <= 0) return const [];
    final picked = await _picker.pickMultiVideo(limit: limit < 2 ? 2 : limit);
    if (picked.isEmpty) return const [];

    if (picked.length > limit && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${context.l10n.maxVideos(ChatRepository.maxAlbumItems)} '
            '${context.l10n.albumFirstOnly(ChatRepository.maxAlbumItems)}',
          ),
        ),
      );
    }

    return _videoItemsFrom(picked.take(limit).toList());
  }

  /// Les vidéos choisies, prêtes à partir : les trop lourdes pour une
  /// discussion sont écartées et proposées par le coffre-fort.
  Future<List<AlbumSendItem>> _videoItemsFrom(List<XFile> limited) async {
    if (limited.isEmpty) return const [];
    final items = <AlbumSendItem>[];
    final tropLourdes = <({File file, String? name, int estime})>[];
    for (final x in limited) {
      final file = File(x.path);
      // C'est la vidéo compressée qui partira : on juge sur son poids estimé,
      // pas sur celui du fichier filmé.
      final size = await estimateMediaUploadBytes(file, type: 2);
      if (size > MediaUploadLimits.maxBytes) {
        tropLourdes.add((file: file, name: x.name, estime: size));
        continue;
      }
      final durSec = await _readVideoDuration(file);
      items.add(AlbumSendItem(file: file, type: 2, duration: durSec));
    }
    // Trop lourdes pour les médias de discussion : proposées par le coffre-fort.
    if (tropLourdes.isNotEmpty) {
      await _proposerCoffre(
        [for (final v in tropLourdes) _pickDe(v.file, nom: v.name)],
        sinon: () {
          if (!mounted) return;
          final mb = (tropLourdes.first.estime / (1024 * 1024)).toStringAsFixed(1);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.videoTooLarge(mb, MediaUploadLimits.maxMegabytes)),
            backgroundColor: AppColors.error,
          ));
        },
      );
    }
    return items;
  }

  /// Ouvre l'écran d'envoi (retouche, légende, vue unique), puis envoie le(s)
  /// média(s). Le bouton « + » de l'album rouvre le même sélecteur (photos
  /// ou vidéos, comme le premier média).
  Future<void> _composeAndSendMedia(List<AlbumSendItem> items) async {
    if (items.isEmpty || _myId == null) return;
    if (!mounted) return;

    final max = ChatRepository.maxAlbumItems;
    final photos = items.first.type == 1;
    final result = await Navigator.push<MediaSendResult>(
      context,
      MaterialPageRoute(
        builder: (_) => MediaSendScreen(
          items: items,
          // Vue unique : réservée aux discussions 1-1 (pas les groupes).
          allowViewOnce: !widget.isGroup,
          recipientName: widget.userName,
          maxItems: max,
          onAddMore: () async {
            // L'écran d'envoi ne garde que ce qui tient dans l'album.
            return photos ? _pickPhotoItems(max) : _pickVideoItems(max);
          },
        ),
        fullscreenDialog: true,
      ),
    );
    if (result == null || !mounted) return;
    if (_myId == null) return;
    final viewOnce = result.viewOnce;

    // Photos retouchées dans l'aperçu : elles remplacent leur original, et
    // suivent le chemin habituel (outbox, vignette, upload).
    final toSend = result.items ?? items;
    if (toSend.length == 1) {
      // _sendMediaFile joue déjà le son d'envoi immédiatement (avant réseau).
      final item = toSend.first;
      _sendMediaFile(
        item.file,
        type: item.type,
        name: item.mediaName,
        duration: item.duration,
        viewOnce: viewOnce,
        content: result.caption,
      );
      return;
    }

    final convId = await _ensureConversation();
    if (convId == null) return;
    _chat.repository.sendMediaAlbum(
      conversationID: convId,
      items: toSend,
      content: result.caption,
    );
    _scrollToBottom();
  }

  Future<void> _pickFile() async {
    final res = await FilePicker.platform.pickFiles(
      withData: false,
      allowMultiple: true,
    );
    await _sendPickedFiles(res?.files, type: 4);
  }

  /// Documents sensibles : un ou plusieurs fichiers, de n'importe quel type. Le type de
  /// message suit le fichier (image, vidéo, audio, sinon document), pour que
  /// la visionneuse protégée sache l'afficher.
  Future<void> _pickSensitive() async {
    final res = await FilePicker.platform.pickFiles(
      withData: false,
      allowMultiple: true,
    );
    final picked = res?.files;
    if (picked == null || picked.isEmpty || _myId == null) return;

    // Mêmes bornes que les autres fichiers : nombre et poids.
    final max = ChatRepository.maxAlbumItems;
    if (picked.length > max && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            '${context.l10n.maxFiles(max)} ${context.l10n.albumFirstOnly(max)}'),
      ));
    }
    var items = <AlbumSendItem>[];
    var tropLourds = 0;
    for (final f in picked.take(max)) {
      final path = f.path;
      if (path == null) continue;
      final local = File(path);
      if ((local.existsSync() ? local.lengthSync() : 0) > MediaUploadLimits.maxBytes) {
        tropLourds++;
        continue;
      }
      items.add(AlbumSendItem(
        file: local,
        type: typeMessagePourFichier(f.name),
        mediaName: f.name,
        duration: typeMessagePourFichier(f.name) == 3
            ? await MusicMetadataService.durationSeconds(path)
            : null,
        sensible: const DescripteurSensible(),
      ));
    }
    if (!mounted) return;
    if (tropLourds > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(context.l10n.filesSkippedTooLarge(
            tropLourds, MediaUploadLimits.maxMegabytes)),
        backgroundColor: AppColors.error,
      ));
    }
    if (items.isEmpty) return;

    // Une copie SIGNÉE ne repart pas en « sensible » : re-signée au nom du
    // destinataire, elle perdrait l'empreinte de qui l'a fait sortir la
    // première fois. Elle peut partir en document ordinaire, qui la garde.
    final signees = <AlbumSendItem>[
      for (final i in items)
        if (await DetecteurCopieSignee.estCopieSigneeFichier(i.file.path)) i,
    ];
    if (signees.isNotEmpty) {
      if (!mounted) return;
      final ordinaire = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.l10n.sensitiveAlreadySignedTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ctx.l10n.sensitiveAlreadySignedBody),
              AppSpacing.vGapSm,
              for (final i in signees)
                Text('• ${i.mediaName ?? i.file.path.split('/').last}',
                    style: ctx.text.bodySmall),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.l10n.sensitiveSendAsOrdinary),
            ),
          ],
        ),
      );
      if (ordinaire != true) return;
      items = [for (final i in items) signees.contains(i) ? i.sansSensible() : i];
    }

    // Les PDF sensibles : l'expéditeur règle UNE FOIS, pour tous ceux de
    // l'envoi, la protection de la copie qui sortira (impression, mots de
    // passe).
    bool pdfSensible(AlbumSendItem i) =>
        i.sensible != null &&
        (i.mediaName ?? i.file.path).toLowerCase().endsWith('.pdf');
    final nbPdf = items.where(pdfSensible).length;
    if (nbPdf > 0) {
      if (!mounted) return;
      final choix = await demanderProtectionPdf(context, nombre: nbPdf);
      if (choix == null) return;
      items = [
        for (final i in items)
          pdfSensible(i)
              ? i.avecSensible(DescripteurSensible(protection: choix.protection))
              : i,
      ];
    }

    // Aperçu : passer d'un fichier à l'autre, en retirer, ajouter une légende.
    if (!mounted) return;
    final result = await Navigator.push<ApercuDocumentsResult>(
      context,
      MaterialPageRoute(
        builder: (_) => ApercuDocumentsSensibles(
          items: items,
          recipientName: widget.userName,
        ),
        fullscreenDialog: true,
      ),
    );
    if (result == null || result.items.isEmpty || !mounted) return;

    final convId = await _ensureConversation();
    if (convId == null) return;
    _dismissUnreadSeparator();
    await _chat.repository.sendMediaFiles(
      conversationID: convId,
      items: result.items,
      content: result.caption,
    );
    _scrollToBottom();
  }

  /// Import de morceaux : envoyés en `type = 3` comme un vocal, c'est le nom
  /// de fichier qui les distinguera à l'affichage.
  Future<void> _pickMusic() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.audio,
      withData: false,
      allowMultiple: true,
    );
    await _sendPickedFiles(res?.files, type: 3);
  }

  /// Envoie une sélection de documents / morceaux : un message par fichier
  /// (pas d'album — le regroupement ne couvre que les photos et vidéos).
  Future<void> _sendPickedFiles(
    List<PlatformFile>? picked, {
    required int type,
  }) async {
    if (picked == null || picked.isEmpty || _myId == null) return;

    final max = ChatRepository.maxAlbumItems;
    if (picked.length > max && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${context.l10n.maxFiles(max)} ${context.l10n.albumFirstOnly(max)}',
          ),
        ),
      );
    }

    final items = <AlbumSendItem>[];
    final tropLourds = <SafeboxPick>[];
    for (final file in picked.take(max)) {
      final path = file.path;
      if (path == null) continue;

      final local = File(path);
      final size = local.existsSync() ? local.lengthSync() : 0;
      if (size > MediaUploadLimits.maxBytes) {
        tropLourds.add(_pickDe(local, nom: file.name));
        continue;
      }

      // Sans durée lue ici, la bulle afficherait 0:00 avant la première lecture.
      final durSec =
          type == 3 ? await MusicMetadataService.durationSeconds(path) : null;
      items.add(AlbumSendItem(
        file: local,
        type: type,
        mediaName: file.name,
        duration: durSec,
      ));
    }

    if (!mounted) return;
    if (items.isNotEmpty) {
      final convId = await _ensureConversation();
      if (convId == null) return;

      await _chat.repository.sendMediaFiles(
        conversationID: convId,
        items: items,
      );
      _scrollToBottom();
    }
    await _proposerCoffre(tropLourds, sinon: () {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          context.l10n.filesSkippedTooLarge(tropLourds.length, MediaUploadLimits.maxMegabytes),
        ),
        backgroundColor: AppColors.error,
      ));
    });
  }

  Future<void> _sendMediaFile(
    File file, {
    required int type,
    String? name,
    int? duration,
    bool viewOnce = false,
    String? content,
  }) async {
    if (_myId == null) return;

    // Vérif de taille (locale) AVANT le son : pas de son si rejeté. Pour une
    // vidéo, c'est le poids estimé après compression qui compte.
    final size = await estimateMediaUploadBytes(file, type: type);
    if (size > MediaUploadLimits.maxBytes) {
      if (!mounted) return;
      // Un vocal ne dépasse jamais la limite ; une vidéo filmée, si.
      await _proposerCoffre([_pickDe(file, nom: name)], sinon: () {
        if (!mounted) return;
        final mb = (size / (1024 * 1024)).toStringAsFixed(1);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(type == 2
              ? context.l10n.videoTooLarge(mb, MediaUploadLimits.maxMegabytes)
              : context.l10n.fileTooLarge(mb, MediaUploadLimits.maxMegabytes)),
          backgroundColor: AppColors.error,
        ));
      });
      return;
    }

    final convId = await _ensureConversation();
    if (convId == null) return;

    // Média / vocal : même sémantique que l'envoi texte pour le bandeau.
    _dismissUnreadSeparator();

    await _chat.repository.sendMediaFile(
      conversationID: convId,
      type: type,
      file: file,
      mediaName: name,
      mediaDuration: duration,
      content: content,
      isViewOnce: viewOnce,
    );
    _scrollToBottom();
  }

  // ── Messages vocaux ────────────────────────────────────────────────
  Future<void> _startRecording() async {
    if (!await _recorder.hasPermission()) return;
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(kVoiceRecordConfig, path: path);
    if (!mounted) return;
    rebuild(() {
      _isRecording = true;
      _recordSeconds = 0;
      _voiceViewOnce = false;
    });
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) rebuild(() => _recordSeconds++);
    });
  }

  Future<void> _stopRecording({required bool send}) async {
    _recordTimer?.cancel();
    final path = await _recorder.stop();
    final seconds = _recordSeconds;
    if (mounted) rebuild(() => _isRecording = false);

    if (send && path != null && seconds >= 1) {
      _sendMediaFile(File(path), type: 3, name: context.l10n.voiceMessage, duration: seconds, viewOnce: _voiceViewOnce);
    } else if (path != null) {
      // Annulé ou trop court → supprimer le fichier temporaire.
      try {
        File(path).deleteSync();
      } catch (_) { /* fichier temporaire déjà absent — ignoré */ }
    }
  }

  void _onTextChanged(String value) {
    final has = value.trim().isNotEmpty;
    // Dès la première frappe (même espaces), le bandeau non lus n'a plus lieu.
    if (value.isNotEmpty) _dismissUnreadSeparator();
    if (has != _hasText) rebuild(() => _hasText = has);
    _refreshMentionSuggestions(value);
    if (_convId == null) return;
    _scheduleDraftSave();
    if (value.isEmpty) {
      _stopTyping();
      return;
    }
    // Throttle : le typing:start partait à CHAQUE caractère (200 events socket
    // pour un message de 200 caractères, rediffusés à tous les participants).
    // Un rafraîchissement toutes les 2,5 s suffit à entretenir l'indicateur.
    final now = DateTime.now();
    if (_lastTypingSentAt == null ||
        now.difference(_lastTypingSentAt!) > const Duration(milliseconds: 2500)) {
      _apiClient.sendSocketEvent(
          SocketEvents.typingStart, {'conversationID': _convId});
      _lastTypingSentAt = now;
    }
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 3), _stopTyping);
  }

  /// Ouvre / met à jour / ferme l'overlay de suggestions de mention.
  ///
  /// La requête est relue depuis la position réelle du curseur : taper au
  /// milieu d'un texte doit proposer les membres pour CE « @ » là, pas pour le
  /// dernier de la ligne.
  /// Ferme l'overlay de mention.
  ///
  /// Les TROIS champs doivent retomber ensemble : l'overlay ne se masque que si
  /// `_mentionQuery == null`, ou si les candidats sont vides ET que `@Tous`
  /// n'est pas proposé. Ne vider que les candidats laissait un panneau mort
  /// affiché au-dessus du clavier, réduit à la seule ligne « @Tous », dont le
  /// tap ne faisait rien. Deux frappes suffisaient : « @ » puis une espace.
  void _closeMentionOverlay() {
    if (_mentionQuery == null &&
        _mentionCandidates.isEmpty &&
        !_mentionOfferAll) {
      return;
    }
    rebuild(() {
      _mentionQuery = null;
      _mentionCandidates = const [];
      _mentionOfferAll = false;
    });
  }

  void _refreshMentionSuggestions(String value) {
    if (!widget.isGroup || _groupParticipants.isEmpty) {
      _closeMentionOverlay();
      return;
    }

    final caret = _messageController.selection.baseOffset;
    final query = extractMentionQuery(value, caret);
    if (query == null) {
      _closeMentionOverlay();
      return;
    }

    final q = foldForMention(query);
    final membres = _groupParticipants
        .where((p) => p.alanyaID != _myId)
        .where((p) =>
            q.isEmpty ||
            foldForMention(p.nom).startsWith(q) ||
            foldForMention(p.displayName).startsWith(q))
        .take(6)
        .toList();

    // @Tous épinglé en tête tant que la requête en est un préfixe. Ouvert à
    // tous les membres (décision produit) : aucune règle de rôle ici.
    final proposeTous =
        q.isEmpty || foldForMention(context.l10n.mentionAll).contains(q);

    rebuild(() {
      _mentionQuery = query;
      _mentionCandidates = membres;
      _mentionOfferAll = proposeTous;
    });
  }

  /// Remplace la plage « @requête » par le libellé choisi.
  void _insertMention({Participant? membre}) {
    final texte = _messageController.text;
    final caret = _messageController.selection.baseOffset;
    if (caret < 0) return;

    // La requête est RELUE depuis la position actuelle du curseur, et non
    // reprise de `_mentionQuery` : déplacer le curseur ne déclenche pas
    // `onChanged`, donc l'overlay pouvait rester ouvert avec une requête
    // périmée. Le décalage qui en résultait faisait au mieux un tap sans
    // effet, au pire un splice qui mangeait du texte ailleurs dans la phrase.
    final query = extractMentionQuery(texte, caret);
    if (query == null) {
      _closeMentionOverlay();
      return;
    }

    // Début de la plage : le « @ » qui précède la requête.
    final debut = caret - query.length - 1;
    if (debut < 0 || debut >= texte.length || texte[debut] != '@') {
      _closeMentionOverlay();
      return;
    }

    final libelle =
        membre != null ? '@${membre.nom}' : context.l10n.mentionAll;
    final remplace = '${texte.substring(0, debut)}$libelle ${texte.substring(caret)}';
    final nouveauCaret = debut + libelle.length + 1;

    _messageController.value = TextEditingValue(
      text: remplace,
      selection: TextSelection.collapsed(offset: nouveauCaret),
    );
    rebuild(() {
      _mentionCandidates = const [];
      _mentionQuery = null;
      _mentionOfferAll = false;
      _hasText = remplace.trim().isNotEmpty;
    });
  }

  void _stopTyping() {
    _typingTimer?.cancel();
    // Réarme le throttle : après un stop explicite, une nouvelle frappe doit
    // pouvoir réémettre typing:start immédiatement.
    _lastTypingSentAt = null;
    if (_convId == null) return;
    _apiClient.sendSocketEvent(SocketEvents.typingStop, {'conversationID': _convId});
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    final pixels = _scrollController.position.pixels;
    // Loin dans l'historique : saut immédiat (évite d'animer des milliers de px).
    if (pixels > 800) {
      _scrollController.jumpTo(0);
      _syncAtBottom();
      return;
    }
    _scrollController
        .animateTo(
          0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        )
        // Un animateTo depuis une position déjà à 0 ne notifie personne, et une
        // animation interrompue s'arrête où elle veut : sans ce point final,
        // l'état restait sur ce qu'en avait compris le dernier événement de
        // scroll.
        .whenComplete(_syncAtBottom);
  }

  /// Saute à la mention suivante et décrémente la pastille.
  ///
  /// Parcourt la liste FIGÉE à l'ouverture, pas l'état vivant : `markAsRead`
  /// a déjà tout passé en lu avant le premier rendu, donc une requête sur
  /// `status < 3` reviendrait vide et le bouton ne ferait rien.
  ///
  /// Le curseur n'avance que si le saut a réussi — sinon un message
  /// introuvable consommerait une mention sans que l'utilisateur ait rien vu.
  Future<void> _jumpToNextMention() async {
    // Un second appui pendant que le premier saut charge encore l'historique
    // consommait deux entrées : une mention passée sous le nez, et la pastille
    // qui perdait 2 d'un coup.
    if (_mentionJumpInFlight) return;
    if (_mentionJumpIndex >= _openMentionMsgIds.length) return;
    final cible = _openMentionMsgIds[_mentionJumpIndex];
    _mentionJumpInFlight = true;

    try {
      await _scrollToReply(cible, silent: true);
    } finally {
      _mentionJumpInFlight = false;
    }
    if (!mounted) return;

    // Décrémente : la pastille montre ce qu'il RESTE à voir, et le bouton
    // disparaît de lui-même une fois la dernière mention atteinte.
    rebuild(() => _mentionJumpIndex++);
  }

  /// Bouton « @ » avec le nombre de mentions non lues, posé AU-DESSUS du
  /// bouton « aller en bas » — même gabarit, pour qu'ils se lisent comme une
  /// pile cohérente.
  Widget _buildMentionJumpButton(int count) {
    final colors = context.colors;
    return Semantics(
      label: context.l10n.jumpToMention,
      button: true,
      child: Material(
        color: colors.surface,
        shape: const CircleBorder(),
        elevation: 3,
        shadowColor: Colors.black26,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _jumpToNextMention,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Text(
                  '@',
                  style: context.text.titleMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Positioned(
                  top: -4,
                  right: -4,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 18),
                    height: 18,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      color: colors.error,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: colors.surface, width: 2),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      // Au-delà de 99 la pastille déborderait la bulle.
                      count > 99 ? '99+' : '$count',
                      style: context.text.labelSmall?.copyWith(
                        color: colors.onError,
                        fontWeight: FontWeight.w700,
                        fontSize: 10.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScrollToBottomButton() {
    final colors = context.colors;
    return Material(
      color: colors.surface,
      shape: const CircleBorder(),
      elevation: 3,
      shadowColor: Colors.black26,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _scrollToBottom,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(
            Icons.keyboard_arrow_down_rounded,
            color: colors.onSurfaceVariant,
            size: AppIconSize.md,
          ),
        ),
      ),
    );
  }

  /// [silent] : aucune SnackBar d'échec. Un positionnement automatique — à
  /// l'ouverture sur le premier non-lu — ne doit pas reprocher à l'utilisateur
  /// un message qu'il n'a pas demandé.
  /// [highlight] : le cadre temporaire, superflu quand la position elle-même
  /// et le séparateur suffisent à situer le lecteur.
  Future<void> _scrollToReply(
    int replyToID, {
    bool silent = false,
    bool highlight = true,
  }) async {
    final convId = _convId;
    if (convId == null || replyToID <= 0) return;

    // `_suppressAutoScroll` suffit à geler le recentrage automatique pendant le
    // saut. On ne décrète plus « on a quitté le bas » avant de savoir où l'on
    // va : quand la cible était déjà à l'écran — une citation, une mention à
    // quelques lignes — la révélation n'avait aucune position à changer, donc
    // aucun événement de scroll pour rétablir la vérité, et le bouton
    // s'affichait sans qu'on ait bougé du dernier message.
    _suppressAutoScroll = true;

    try {
      final found = await _ensureMessageLoaded(convId, replyToID);
      if (!mounted) return;
      if (!found) {
        if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.messageNotFoundInThisConversation)),
          );
        }
        return;
      }

      final messages = await _chat.watchMessages(convId).first;
      final index = messages.indexWhere((m) => m.msgID == replyToID);
      if (index < 0) return;

      rebuild(() => _pendingScrollMsgId = replyToID);
      await WidgetsBinding.instance.endOfFrame;

      if (await _tryRevealMessage(replyToID, highlight: highlight)) return;

      final estimated = _estimateScrollOffset(index, messages);
      if (_scrollController.hasClients) {
        final max = _scrollController.position.maxScrollExtent;
        await _scrollController.animateTo(
          estimated.clamp(0.0, max),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }

      for (var i = 0; i < 12; i++) {
        await WidgetsBinding.instance.endOfFrame;
        if (await _tryRevealMessage(replyToID, highlight: highlight)) return;

        if (!_scrollController.hasClients) break;
        final max = _scrollController.position.maxScrollExtent;
        final nudge = (i + 1) * 150.0;
        final target = i.isEven
            ? (estimated - nudge).clamp(0.0, max)
            : (estimated + nudge * 0.5).clamp(0.0, max);
        await _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeInOut,
        );
      }

      if (mounted && !silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.unableToDisplayTheMessage)),
        );
      }
    } finally {
      if (mounted) {
        rebuild(() => _pendingScrollMsgId = null);
        _suppressAutoScroll = false;
        // Le saut a pu se terminer n'importe où, y compris là d'où il partait.
        _syncAtBottom();
      }
    }
  }

  Future<bool> _tryRevealMessage(int msgID, {bool highlight = true}) async {
    if (!mounted) return false;
    final ctx = _messageKeys[msgID]?.currentContext;
    if (ctx == null) return false;
    await Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
      alignment: 0.35,
    );
    if (highlight) _highlightMessage(msgID);
    if (mounted) rebuild(() => _pendingScrollMsgId = null);
    return true;
  }

  double _estimateScrollOffset(int index, List<LocalMessage> messages) {
    const dateH = 42.0;
    var offset = AppSpacing.lg.toDouble();
    final feedIndex = messages.length - 1 - index;
    for (var i = 0; i <= feedIndex; i++) {
      final msgIdx = messages.length - 1 - i;
      final m = messages[msgIdx];
      if (i < messages.length - 1) {
        final olderAbove = messages[messages.length - 2 - i];
        if (!_sameDay(olderAbove.sendAt.toLocal(), m.sendAt.toLocal())) {
          offset += dateH;
        }
      }
      if (widget.isGroup && m.senderID != _myId) offset += 22;
      offset += _estimateBubbleHeight(m);
    }
    return offset;
  }

  double _estimateBubbleHeight(LocalMessage m) {
    var h = 56.0;
    if (m.replyToContent != null && m.replyToContent!.isNotEmpty) h += 36;
    switch (m.type) {
      case 1:
      case 2:
        return h + 130;
      case 3:
        return h + 8;
      case 4:
        return h - 4;
      default:
        final lines = ((m.content?.length ?? 0) / 38).ceil().clamp(1, 8);
        return h + lines * 18;
    }
  }

  Future<bool> _ensureMessageLoaded(int convId, int msgID) async {
    for (var i = 0; i < 50; i++) {
      final messages = await _chat.watchMessages(convId).first;
      if (messages.any((m) => m.msgID == msgID)) return true;
      final loaded = await _chat.repository.loadOlderMessages(convId);
      if (loaded == 0) return false;
    }
    return false;
  }

  void _highlightMessage(int msgID) {
    _highlightTimer?.cancel();
    rebuild(() => _highlightMsgId = msgID);
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) rebuild(() => _highlightMsgId = null);
    });
  }

  String _formatTime(DateTime sendAt) {
    final dt = sendAt.toLocal();
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  /// Propose de rappeler suite à un tap sur une entrée du journal d'appels.
  /// Affiche une option correspondant au type de l'appel du log (vocal ou
  /// vidéo), avec la possibilité de basculer vers l'autre type avant de
  /// lancer l'appel.
  void _showCallBackOptions(LocalCall call) {
    final callWasVideo = call.type == 1;
    final name = widget.userName;
    final primary = context.colors.primary;

    showAppBottomSheet(
      context: context,
      builder: (_) => AppBottomSheet(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
              child: Text(
                context.l10n.callBackName(name),
                style: context.text.titleSmall,
              ),
            ),
            ListTile(
              leading: Icon(
                callWasVideo ? Icons.videocam_rounded : Icons.call_rounded,
                color: primary,
              ),
              title: Text(callWasVideo ? context.l10n.videoCall : context.l10n.voiceCall),
              onTap: () {
                Navigator.pop(context);
                _initiateCall(isVideo: callWasVideo);
              },
            ),
            ListTile(
              leading: Icon(
                callWasVideo ? Icons.call_rounded : Icons.videocam_rounded,
                color: context.colors.onSurfaceVariant,
              ),
              title: Text(callWasVideo ? context.l10n.voiceCall : context.l10n.videoCall),
              onTap: () {
                Navigator.pop(context);
                _initiateCall(isVideo: !callWasVideo);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _initiateCall({required bool isVideo}) async {
    if (_callsDisabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.cannotCallThisContact)),
      );
      return;
    }
    if (widget.isGroup) {
      await _initiateGroupCall(isVideo: isVideo);
      return;
    }
    if (widget.userId == null) return;
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final me = auth.currentUser;
    if (me == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.profileUnavailableTryAgain)),
      );
      return;
    }
    final callService = Provider.of<CallService>(context, listen: false);
    if (!mounted) return;
    await callService.initiateCall(
      targetUserId: widget.userId!,
      myId: me.alanyaID,
      myName: me.nom.isNotEmpty ? me.nom : me.pseudo,
      myPhoto: me.avatarUrl,
      targetUserName: widget.userName,
      targetUserPhoto: widget.avatarUrl,
      isVideo: isVideo,
    );
    if (!mounted) return;
    if (callService.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(callService.errorMessage!),
        backgroundColor: AppColors.error,
        duration: const Duration(seconds: 4),
      ));
      return;
    }
    await callService.navigateToCallUi(context);
  }

  Future<void> _initiateGroupCall({required bool isVideo}) async {
    final convId = _convId;
    if (convId == null) return;

    final auth = Provider.of<AuthProvider>(context, listen: false);
    final me = auth.currentUser;
    if (me == null) return;

    final conversation = await _chat.repository.watchConversation(convId).first;
    if (!mounted || conversation == null || !conversation.isGroup) return;

    final parts = decodeParticipants(conversation.participantsJson);
    final others = parts
        .where((participant) => participant['alanyaID'].toString() != me.alanyaID.toString())
        .map((participant) => User.fromJson(Map<String, dynamic>.from(participant)))
        .toList();

    if (others.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.noOtherMembersToCall)),
      );
      return;
    }

    List<User> targets;
    final maxOthers = CallLimits.maxSelectable(isVideo: isVideo);
    if (others.length <= maxOthers) {
      targets = others;
    } else {
      final picked = await Navigator.push<List<User>>(
        context,
        MaterialPageRoute(
          builder: (_) => GroupParticipantsPickerScreen(
            members: others,
            isVideo: isVideo,
          ),
        ),
      );
      if (picked == null || picked.isEmpty || !mounted) return;
      targets = picked;
    }

    final callService = Provider.of<CallService>(context, listen: false);
    if (callService.status != CallStatus.idle) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.aCallIsAlreadyInProgress)),
      );
      return;
    }

    final roster = targets
        .map((user) => GroupParticipantInfo(
              id: user.alanyaID.toString(),
              name: user.displayName,
              photo: user.avatarUrl,
            ))
        .toList();

    final roomId = 'group_${convId}_${DateTime.now().millisecondsSinceEpoch}';

    await callService.createGroupCall(
      roomId: roomId,
      myId: me.alanyaID,
      myName: me.nom.isNotEmpty ? me.nom : me.pseudo,
      myPhoto: me.avatarUrl,
      targetUserIds: targets.map((user) => user.alanyaID).toList(),
      isVideo: isVideo,
      targets: roster,
    );

    if (!mounted) return;
    await callService.navigateToCallUi(context);
  }

  String _presenceLabel() {
    if (_blockedByThem) return '';
    // Le compte officiel diffuse et ne converse pas : sa saisie est verrouillée
    // (ComposerLock.official). Afficher « en ligne » ou « Vu à 14:32 » y ferait
    // croire à quelqu'un qui lit et pourrait répondre.
    if (_isOfficialPeer) return '';
    final uid = widget.userId;
    if (uid == null) return '';
    return _chat.presenceLabel(uid);
  }

  bool _hasLocal(LocalMessage msg) {
    final override = _localMediaPathOverrides[msg.msgID];
    if (override != null && File(override).existsSync()) return true;
    return msg.localMediaPath != null && File(msg.localMediaPath!).existsSync();
  }

  String? _effectiveLocalPath(LocalMessage msg) {
    final override = _localMediaPathOverrides[msg.msgID];
    if (override != null && File(override).existsSync()) return override;
    return msg.localMediaPath;
  }

  /// Média reçu non view-once sans fichier local → téléchargement manuel requis.
  bool _needsMediaDownload(LocalMessage msg) {
    if (msg.isViewOnce) return false;
    if (_myId != null && msg.senderID == _myId) return false;
    if (_hasLocal(msg)) return false;
    if (msg.type != 1 && msg.type != 2 && msg.type != 4) return false;
    final url = msg.mediaUrl;
    return url != null && url.isNotEmpty;
  }

  /// Média jamais téléchargé dont le fichier a été purgé côté serveur (>30
  /// jours, cf. `mediaRetention.js`) : `mediaUrl` a été vidée, il n'y a donc
  /// plus rien à récupérer — contrairement à `_needsMediaDownload`, retenter
  /// un téléchargement ne peut pas aboutir.
  /// « Ce média n'est plus récupérable » — la question que pose l'interface.
  ///
  /// Deux situations distinctes y répondent oui, et il a fallu les réunir : ce
  /// prédicat ne testait que la PREMIÈRE, ce qui le rendait aveugle au
  /// fonctionnement actuel du serveur.
  ///
  ///  1. `mediaUrl` est vide — l'adresse a été effacée en base. C'est le cas
  ///     d'un média « vue unique » consommé, et celui des médias qu'avait vidés
  ///     l'ancienne purge référentielle.
  ///  2. L'adresse existe mais désigne une tranche de 24 h que le serveur a
  ///     supprimée. Le stockage partitionné **ne vide jamais `mediaUrl`** — la
  ///     conception a délibérément écarté un `UPDATE` de masse sur `message` —
  ///     donc le premier test ne peut plus jamais être vrai pour ces médias-là.
  ///     Sans ce second cas, vidéos, audios et fichiers restaient muets.
  ///
  /// L'ordre compte : une copie locale l'emporte sur tout le reste. Un média
  /// déjà téléchargé reste ouvrable indéfiniment, même quand le serveur a
  /// supprimé l'original — c'est la règle produit du chantier de rétention.
  bool _isExpiredMedia(LocalMessage msg) {
    if (msg.isViewOnce) return false;
    if (_hasLocal(msg)) return false;
    if (msg.type != 1 && msg.type != 2 && msg.type != 3 && msg.type != 4) {
      return false;
    }
    final url = msg.mediaUrl;
    if (url == null || url.isEmpty) return true;
    return MediaExpiryPolicy.isExpired(url);
  }

  /// Nom à citer dans l'alerte, ou `null` si le média vient de nous.
  ///
  /// Sur son propre média, « Demandez à X de vous le renvoyer » n'a aucun sens :
  /// l'appelant bascule alors sur la formule qui s'adresse à l'utilisateur.
  String? _expiredMediaSenderName(LocalMessage msg) {
    if (msg.senderID == _myId) return null;
    final alias = ContactAliases.of(msg.senderID);
    if (alias != null) return alias;
    final nom = msg.senderNom?.trim();
    if (nom != null && nom.isNotEmpty) return nom;
    final pseudo = msg.senderPseudo?.trim();
    if (pseudo != null && pseudo.isNotEmpty) return pseudo;
    // En tête-à-tête, le titre de la conversation EST le correspondant.
    if (!widget.isGroup) {
      final titre = widget.userName.trim();
      if (titre.isNotEmpty) return titre;
    }
    return null;
  }

  /// Alerte « ce média n'est plus là », avec ce qu'il reste à faire.
  ///
  /// Le constat seul — « Ce média n'est plus disponible » — se lit comme une
  /// panne : l'utilisateur réessaie, change de réseau, s'interroge. La seconde
  /// ligne ferme cette impasse en nommant la personne à solliciter. C'est le
  /// parti de WhatsApp, et il vaut mieux qu'une explication du mécanisme :
  /// l'utilisateur n'a pas besoin de savoir que le serveur garde trente jours,
  /// il a besoin de savoir quoi faire maintenant.
  void _showMediaExpiredSnackBar([LocalMessage? msg]) {
    if (!mounted) return;
    final l10n = context.l10n;
    final nom = msg == null ? null : _expiredMediaSenderName(msg);
    final action = nom != null
        ? l10n.mediaExpiredAskSender(nom)
        : l10n.mediaExpiredResendYourself;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.mediaNoLongerAvailable,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(action),
          ],
        ),
      ),
    );
  }

  Future<String?> _downloadReceivedMedia(LocalMessage msg) async {
    final url = msg.mediaUrl;
    if (url == null || url.isEmpty || msg.msgID == 0) return null;
    if (_mediaDownloadingIds.contains(msg.msgID)) return null;

    rebuild(() => _mediaDownloadingIds.add(msg.msgID));
    try {
      final isMine = _myId != null && msg.senderID == _myId;
      final path = await _chat.repository.ensureReceivedMediaLocal(
        msgID: msg.msgID,
        mediaUrl: url,
        type: msg.type,
        isMine: isMine,
        isViewOnce: msg.isViewOnce,
        mediaName: msg.mediaName,
        isSensitive: msg.isSensitive,
      );
      if (path == null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.unableToDownloadTheMedia),
            backgroundColor: AppColors.error,
          ),
        );
      } else if (path != null && mounted) {
        rebuild(() => _localMediaPathOverrides[msg.msgID] = path);
      }
      return path;
    } finally {
      if (mounted) {
        rebuild(() => _mediaDownloadingIds.remove(msg.msgID));
      } else {
        _mediaDownloadingIds.remove(msg.msgID);
      }
    }
  }

  Widget _mediaDownloadBadge({required bool downloading}) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: AppColors.black.withValues(alpha: 0.55),
        shape: BoxShape.circle,
      ),
      child: Center(
        child: downloading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppColors.white,
                ),
              )
            : const Icon(Icons.download_rounded, color: AppColors.white, size: 26),
      ),
    );
  }

  /// Pastille « média expiré », à la place exacte de l'icône de téléchargement.
  ///
  /// Une horloge, sans un mot. Elle occupe la même position et les mêmes
  /// mesures que [_mediaDownloadBadge] : celui qui connaît la flèche comprend
  /// qu'il se passe autre chose, sans qu'on ait à l'écrire.
  ///
  /// Le libellé complet appartient à l'alerte, déclenchée par l'appui — pas au
  /// fil. Une conversation contenant dix médias anciens afficherait sinon dix
  /// fois la même phrase, alors qu'une seule suffit, au moment où on la
  /// demande.
  Widget _mediaExpiredBadge() {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: AppColors.black.withValues(alpha: 0.55),
        shape: BoxShape.circle,
      ),
      child: const Center(
        child: Icon(Icons.history_toggle_off_rounded,
            color: AppColors.white, size: 26),
      ),
    );
  }

  Future<void> _openViewer(LocalMessage msg, {required bool isVideo}) async {
    await _openAlbumViewer([msg], initialIndex: 0);
  }

  Future<void> _openAlbumViewer(
    List<LocalMessage> items, {
    required int initialIndex,
  }) async {
    if (_selectionMode && items.isNotEmpty) {
      _toggleSelection(items[initialIndex.clamp(0, items.length - 1)]);
      return;
    }

    final target = items.isEmpty
        ? null
        : items[initialIndex.clamp(0, items.length - 1)];
    if (target != null && _isExpiredMedia(target)) {
      _showMediaExpiredSnackBar(target);
      return;
    }
    if (target != null && _needsMediaDownload(target)) {
      final path = await _downloadReceivedMedia(target);
      if (path == null) return;
    }

    var loaderShown = false;
    final prepared = await buildMediaViewerItems(
      items,
      _chat.repository,
      myId: _myId,
      loadingForIndex: initialIndex,
      onLoadingVideo: () {
        if (!mounted || loaderShown) return;
        loaderShown = true;
        _showLoading();
      },
      onLoadingDone: () {
        if (mounted && loaderShown) {
          Navigator.of(context, rootNavigator: true).pop();
          loaderShown = false;
        }
      },
    );

    if (!mounted) return;
    if (loaderShown) {
      Navigator.of(context, rootNavigator: true).pop();
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MediaViewerScreen(
          items: prepared,
          initialIndex: initialIndex.clamp(0, prepared.length - 1),
        ),
      ),
    );
  }

  void _openAlbumMediaList(List<LocalMessage> items, {required int initialIndex}) {
    final sorted = sortAlbumMessages(items);
    final albumMsgIds = sorted.map((m) => m.msgID).toSet();
    final inheritedSelection = _selectionMode
        ? _selectedMsgIDs.where(albumMsgIds.contains).toSet()
        : null;
    final startInSelection = inheritedSelection != null &&
        inheritedSelection.isNotEmpty;

    Navigator.push<Set<int>>(
      context,
      MaterialPageRoute(
        builder: (_) => AlbumMediaListScreen(
          messages: sorted,
          initialIndex: initialIndex.clamp(0, sorted.length - 1),
          excludeConversationId: _convId,
          conversationId: _convId,
          initialSelectionMode: startInSelection,
          initialSelectedIds: inheritedSelection,
          onReply: (msg) {
            rebuild(() => _replyTo = msg);
            _inputFocus.requestFocus();
          },
          onShowInfo: _showMessageInfo,
          canDeleteForAll: _canDeleteForAllMsg,
        ),
      ),
    ).then((returnedSelection) {
      if (!mounted || returnedSelection == null) return;
      rebuild(() {
        _selectedMsgIDs.removeWhere(albumMsgIds.contains);
        _selectedMsgIDs.addAll(returnedSelection);
        _selectionMode = _selectedMsgIDs.isNotEmpty;
      });
    });
  }

  /// Ouvre un média à vue unique. Le média n'est jamais mis en cache : on
  /// l'affiche en flux depuis le réseau, puis on le « consomme » à la fermeture
  /// de la visionneuse (marque vu + efface toute trace locale ; le serveur
  /// supprime le fichier une fois que tous les destinataires ont vu).
  Future<void> _openViewOnce(LocalMessage msg) async {
    if (_selectionMode) {
      _toggleSelection(msg);
      return;
    }
    if (msg.viewedAt != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.thisMediaHasAlreadyBeenOpened)),
      );
      return;
    }
    if (msg.senderID == _myId) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.viewOnceMediaVisibleOnlyOnce)),
      );
      return;
    }
    if (msg.mediaUrl == null || msg.mediaUrl!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.thisMediaIsNoLongerAvailable)),
      );
      return;
    }

    // Bloque les captures d'écran (Android FLAG_SECURE + iOS) le temps de
    // l'affichage. Best-effort : n'empêche jamais l'ouverture en cas d'échec.
    try {
      await ScreenProtector.preventScreenshotOn();
    } catch (_) {/* non supporté sur la plateforme — ignoré */}

    final caption = msg.content?.trim();
    // Fichier déjà pré-téléchargé (1ᵉʳ tap) → ouverture instantanée. `takePath`
    // transfère la propriété du temp à la visionneuse (qui le supprimera).
    // Si null (pas pré-téléchargé), la visionneuse télécharge comme avant.
    final localPath = ViewOnceDownloadManager.instance.takePath(msg.msgID);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ViewOnceViewerScreen(
          type: msg.type,
          mediaUrl: msg.mediaUrl!,
          localPath: localPath,
          caption: caption != null && caption.isNotEmpty ? caption : null,
        ),
      ),
    );

    try {
      await ScreenProtector.preventScreenshotOff();
    } catch (_) {/* ignoré */}

    // Consommé à la fermeture : marque vu localement + notifie le serveur.
    await _chat.repository.markViewed(msg.msgID);
  }

  /// Document sensible : toujours la visionneuse protégée, jamais la galerie
  /// ni une autre application.
  Future<void> _openSensitive(LocalMessage msg) async {
    if (_selectionMode) {
      _toggleSelection(msg);
      return;
    }
    String? path;
    for (final p in [msg.localMediaPath, _localMediaPathOverrides[msg.msgID]]) {
      if (p != null && File(p).existsSync()) {
        path = p;
        break;
      }
    }
    if (path == null) {
      if (_isExpiredMedia(msg)) {
        _showMediaExpiredSnackBar(msg);
        return;
      }
      path = await _downloadReceivedMedia(msg);
      if (path == null) return;
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VisionneuseDocumentSensible(
          msgID: msg.msgID,
          type: msg.type,
          fichier: File(path!),
          titre: msg.mediaName ?? context.l10n.sensitiveDocumentBadge,
          onEnregistrer: () => _saveSensitiveCopy(msg, clair: path),
        ),
      ),
    );
  }

  /// Enregistre une copie SIGNÉE d'un document sensible (bords, métadonnées,
  /// empreinte), et note le geste au serveur.
  Future<void> _saveSensitiveCopy(LocalMessage msg, {String? clair}) async {
    var path = clair;
    if (path == null || !File(path).existsSync()) {
      path = null;
      for (final p in [msg.localMediaPath, _localMediaPathOverrides[msg.msgID]]) {
        if (p != null && File(p).existsSync()) {
          path = p;
          break;
        }
      }
    }
    if (path == null) {
      if (_isExpiredMedia(msg)) {
        _showMediaExpiredSnackBar(msg);
        return;
      }
      path = await _downloadReceivedMedia(msg);
      if (path == null) return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final sortie = SortieDocumentSensible(
      _apiClient,
      numero: context.read<AuthProvider>().currentUser?.alanyaPhone ?? '',
    );
    try {
      final r = await sortie.enregistrer(
        clair: File(path),
        msgID: msg.msgID,
        type: msg.type,
        nom: msg.mediaName ?? path.split('/').last,
        jeSuisExpediteur: msg.senderID == _myId,
        protection: DescripteurSensible.duMessage(
          isSensitive: msg.isSensitive,
          mediaProtection: msg.mediaProtection,
        )?.protection,
      );
      messenger.showSnackBar(SnackBar(
        content: Text(!r.enregistree
            ? l10n.sensitiveSaveFailed
            : r.copie.signee
                ? l10n.sensitiveSavedSigned
                : l10n.sensitiveSavedUnsigned),
        backgroundColor: r.enregistree ? null : AppColors.error,
      ));
    } on ProtectionImpossible {
      // L'expéditeur a voulu un PDF protégé : sans protection, rien ne sort.
      messenger.showSnackBar(SnackBar(
        content: Text(l10n.pdfProtectionFailed),
        backgroundColor: AppColors.error,
      ));
    } catch (_) {
      messenger.showSnackBar(SnackBar(
        content: Text(l10n.sensitiveSaveFailed),
        backgroundColor: AppColors.error,
      ));
    }
  }

  void _showLoading() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
  }

  // Télécharge si besoin puis ouvre le fichier avec l'app système (PDF, doc…).
  Future<void> _openFile(LocalMessage msg) async {
    if (_selectionMode) {
      _toggleSelection(msg);
      return;
    }
    String? path =
        (msg.localMediaPath != null && File(msg.localMediaPath!).existsSync())
            ? msg.localMediaPath
            : null;

    if (path == null) {
      if (_isExpiredMedia(msg)) {
        _showMediaExpiredSnackBar(msg);
        return;
      }
      if (_needsMediaDownload(msg)) {
        path = await _downloadReceivedMedia(msg);
      } else {
        _showLoading();
        final isMine = _myId != null && msg.senderID == _myId;
        path = await _chat.repository.ensureReceivedMediaLocal(
          msgID: msg.msgID,
          mediaUrl: msg.mediaUrl!,
          type: msg.type,
          isMine: isMine,
          isViewOnce: msg.isViewOnce,
          mediaName: msg.mediaName,
        );
        if (mounted) Navigator.of(context, rootNavigator: true).pop();
      }
    } else if (!msg.isViewOnce && msg.msgID != 0) {
      final isMine = _myId != null && msg.senderID == _myId;
      await _chat.repository.ensureReceivedMediaLocal(
        msgID: msg.msgID,
        mediaUrl: msg.mediaUrl ?? '',
        type: msg.type,
        isMine: isMine,
        isViewOnce: false,
        mediaName: msg.mediaName,
        existingLocalPath: path,
      );
    }

    if (path == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.unableToDownloadTheFile), backgroundColor: AppColors.error),
        );
      }
      return;
    }

    // PDF → visionneuse intégrée (lue depuis le fichier local déjà téléchargé).
    if (_isPdf(msg)) {
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PdfViewerScreen(
            path: path!,
            title: msg.mediaName ?? context.l10n.pdfDocument,
          ),
        ),
      );
      return;
    }

    final res = await OpenFilex.open(path);
    if (res.type != ResultType.done && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.errAucuneAppPourFichier), backgroundColor: AppColors.error),
      );
    }
  }

  String _mediaLabel(int type, {String? mediaName}) {
    switch (type) {
      case 1:
        return context.l10n.photo;
      case 2:
        return context.l10n.video;
      case 3:
        if (audioKindFromName(mediaName) == AudioMessageKind.music) {
          return context.l10n.musicPreview(
            musicTitleFromName(mediaName, fallback: context.l10n.music),
          );
        }
        return context.l10n.audio;
      case 4:
        return context.l10n.file;
      case 5:
        return context.l10n.location;
      case 7:
        return context.l10n.contact;
      case kStickerMessageType:
        return context.l10n.stickerWord;
      case kSafeboxShareMessageType:
        return context.l10n.safeboxShareFallback;
      default:
        // Type inconnu (client plus ancien) : sans ça la bulle est vide.
        return context.l10n.mediaFallback;
    }
  }

  void _toggleEmoji() {
    if (_showEmoji) {
      rebuild(() => _showEmoji = false);
      _inputFocus.requestFocus();
    } else {
      FocusScope.of(context).unfocus(); // ferme le clavier système
      rebuild(() => _showEmoji = true);
    }
  }

  String _fmtRec(int s) =>
      '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

/// Bouton emoji de la barre de réaction rapide — grossit et se met en
/// évidence quand c'est déjà la réaction active de l'utilisateur.
class _QuickReactionButton extends StatelessWidget {
  const _QuickReactionButton({
    required this.emoji,
    required this.selected,
    required this.onTap,
  });

  final String emoji;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${context.l10n.reactToMessage} $emoji',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppDurations.fast,
          padding: const EdgeInsets.all(AppSpacing.xs),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? context.colors.primaryContainer : Colors.transparent,
          ),
          child: Text(
            emoji,
            style: TextStyle(fontSize: selected ? 26 : 22),
          ),
        ),
      ),
    );
  }
}

