import 'dart:async';
import 'dart:convert';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import '../../core/e2ee/e2ee_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/app_log.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/services/call_service.dart';
import '../../core/services/photo_edit_service.dart';
import '../../core/call_limits.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_provider.dart';
import '../../talky_api_client.dart';
import '../../talky_models.dart';
import '../../core/utils/avatar_utils.dart';
import '../../core/utils/group_permissions.dart';
import '../../core/utils/document_file_style.dart';
import '../../core/db/app_database.dart';
import '../../widgets/common/common.dart';
import '../../widgets/image_message_preview.dart';
import '../../widgets/video_message_preview.dart';
import '../calls/group_participants_picker_screen.dart';
import '../meetings/participant_picker_screen.dart';
import 'contact_detail_screen.dart';
import 'conversation_media_screen.dart';
import 'media_viewer_screen.dart';
import '../../widgets/conversation_mute_sheet.dart';
import '../../widgets/conversation_translate_sheet.dart';
import '../../models/group_invite_models.dart';
import 'group_invite/group_invite_link_screen.dart';
import 'group_invite/group_join_requests_screen.dart';

class GroupDetailScreen extends StatefulWidget {
  final int conversationId;
  final String groupName;
  final String? groupAvatar;

  /// Sélecteur de photo (injectable pour les tests) ; par défaut, image_picker.
  final Future<XFile?> Function(ImageSource source)? pickImage;

  /// Rognage d'office de la photo choisie (injectable pour les tests).
  final PhotoEditor editPhoto;

  const GroupDetailScreen({
    super.key,
    required this.conversationId,
    required this.groupName,
    this.groupAvatar,
    this.pickImage,
    this.editPhoto = editPhotoWithFeedback,
  });

  @override
  State<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends State<GroupDetailScreen> {
  /// Dernier état connu, alimenté par le stream Drift. Conservé pour les
  /// callbacks (`_addParticipants`, `_leaveGroup`…) qui ne sont pas dans
  /// l'arbre du `StreamBuilder`.
  Conversation? _group;

  /// Vrai une fois qu'une exclusion a été détectée : empêche de rejouer le
  /// `pop` à chaque frame quand le stream continue d'émettre `null`.
  bool _leaving = false;

  /// Réglages du lien d'invitation et droits (route dédiée : ces champs ne
  /// sont pas dans le cache Drift). Null tant qu'ils ne sont pas lus, ou hors
  /// ligne : la section reste alors masquée.
  GroupInviteSettings? _invite;
  late final TalkyApiClient _api =
      Provider.of<TalkyApiClient>(context, listen: false);

  @override
  void initState() {
    super.initState();
    // Le cache local peut être en retard (participants jamais synchronisés,
    // rôle absent d'une version antérieure) : on redemande au serveur sans
    // bloquer l'affichage, qui part de Drift.
    unawaited(_refresh());
    unawaited(_loadInvite());
    // Une demande arrive ou un autre admin répond : la pastille suit.
    // Un réglage changé ailleurs arrive par conversation:updated.
    _api.onSocketEvent('group:join_requests', _onInviteEvent);
    _api.onSocketEvent('conversation:updated', _onInviteEvent);
  }

  @override
  void dispose() {
    _api.removeSocketListener('group:join_requests', _onInviteEvent);
    _api.removeSocketListener('conversation:updated', _onInviteEvent);
    super.dispose();
  }

  void _onInviteEvent(dynamic data) {
    if (data is! Map) return;
    final id = int.tryParse('${data['conversID']}') ?? 0;
    if (id == widget.conversationId && mounted) unawaited(_loadInvite());
  }

  Future<void> _loadInvite() async {
    try {
      final r = await _api.getGroupInviteSettings(widget.conversationId);
      if (mounted) setState(() => _invite = r);
    } catch (e) {
      // Hors ligne, ou serveur sans la migration 116 : section masquée.
      AppLog.w('GroupDetail', 'réglages du lien illisibles: $e');
    }
  }

  Future<void> _setInviteSettings({bool? onlyAdmins, bool? approve}) async {
    final avant = _invite;
    if (avant != null) {
      // Bascule immédiate, rattrapée par la relecture.
      setState(() => _invite = GroupInviteSettings(
            onlyAdminsCanShareLink: onlyAdmins ?? avant.onlyAdminsCanShareLink,
            approveNewMembers: approve ?? avant.approveNewMembers,
            isAdmin: avant.isAdmin,
            canShare: avant.canShare,
            pendingJoinRequests: avant.pendingJoinRequests,
          ));
    }
    await _runGroupAction(() => _api.updateGroupInviteSettings(
          widget.conversationId,
          onlyAdminsCanShareLink: onlyAdmins,
          approveNewMembers: approve,
        ));
    await _loadInvite();
  }

  void _openInviteLink(Conversation group) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupInviteLinkScreen(
          conversationId: widget.conversationId,
          groupName: group.groupName ?? widget.groupName,
          groupPhoto: group.groupPhoto ?? widget.groupAvatar,
          memberCount: group.participants.length,
          isAdmin: _invite?.isAdmin ?? canChangeSettings(group.myRole),
        ),
      ),
    );
  }

  Future<void> _openJoinRequests(Conversation group) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupJoinRequestsScreen(
          conversationId: widget.conversationId,
          groupName: group.groupName ?? widget.groupName,
        ),
      ),
    );
    unawaited(_loadInvite());
  }

  Future<void> _refresh() async {
    try {
      await context.read<ChatProvider>().repository
          .refreshConversation(widget.conversationId);
    } catch (e) {
      // Hors ligne : la fiche reste consultable depuis le cache.
      AppLog.w('GroupDetail', 'refreshConversation échouée: $e');
    }
  }

  /// Reconstruit le modèle depuis la ligne Drift.
  Conversation _fromLocal(LocalConversation c) => Conversation(
        conversID: c.conversID,
        isGroup: c.isGroup,
        groupName: c.groupName,
        groupPhoto: c.groupPhoto,
        description: c.description,
        createdBy: c.createdBy,
        lastMessage: c.lastMessage,
        lastMessageAt: c.lastMessageAt?.toIso8601String(),
        lastMessageSenderID: c.lastMessageSenderID,
        lastMessageType: c.lastMessageType,
        lastMessageStatus: c.lastMessageStatus,
        onlyAdminsCanSend: c.onlyAdminsCanSend,
        onlyAdminsCanEditInfo: c.onlyAdminsCanEditInfo,
        hideHistoryForNewMembers: c.hideHistoryForNewMembers,
        onlyAdminsCanAddMembers: c.onlyAdminsCanAddMembers,
        unreadCount: c.unreadCount,
        isPinned: c.isPinned,
        isArchived: c.isArchived,
        myRole: c.myRole,
        mentionsOnly: c.mentionsOnly,
        myPendingJoinMsgID: c.myPendingJoinMsgID,
        myHistoryCutoffAt: c.myHistoryCutoffAt?.toIso8601String(),
        participants: _parseParticipants(c.participantsJson),
      );

  List<Participant> _parseParticipants(String json) {
    try {
      final data =
          (jsonDecode(json) as List?)?.cast<Map<String, dynamic>>() ?? [];
      return data.map(Participant.fromJson).toList();
    } catch (_) {
      return [];
    }
  }

  // Conservé pour réactivation des appels de groupe.
  // ignore: unused_element
  Future<void> _startGroupCall(bool isVideo) async {
    if (_group == null) return;
    final auth = context.read<AuthProvider>();
    final me = auth.currentUser;
    if (me == null) return;

    final members = _group!.participants;
    final others = members
        .where((p) => p.alanyaID != me.alanyaID)
        .map((p) => p.user)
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

    final cs = context.read<CallService>();
    if (cs.status != CallStatus.idle) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.aCallIsAlreadyInProgress)),
      );
      return;
    }

    final roster = targets
        .map((u) => GroupParticipantInfo(
              id: u.alanyaID.toString(),
              name: u.displayName,
              photo: u.avatarUrl,
            ))
        .toList();

    final roomId =
        'group_${widget.conversationId}_${DateTime.now().millisecondsSinceEpoch}';

    await cs.createGroupCall(
      roomId: roomId,
      myId: me.alanyaID,
      myName: me.nom.isNotEmpty ? me.nom : me.pseudo,
      myPhoto: me.avatarUrl,
      targetUserIds: targets.map((u) => u.alanyaID).toList(),
      isVideo: isVideo,
      targets: roster,
    );

    if (!mounted) return;
    await cs.navigateToCallUi(context);
  }

  Future<void> _addParticipants() async {
    if (_group == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = context.colors.error;
    final chat = Provider.of<ChatProvider>(context, listen: false);

    final excludeIds =
        _group!.participants.map((p) => p.alanyaID).toSet();

    final picked = await Navigator.push<List<User>>(
      context,
      MaterialPageRoute(
        builder: (_) => ParticipantPickerScreen(
          confirmLabel: context.l10n.add,
          excludeIds: excludeIds,
        ),
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;

    try {
      // Via le repository : la conversation enrichie renvoyée atterrit en
      // Drift, et le StreamBuilder rafraîchit la liste tout seul.
      await chat.repository.addParticipants(
        widget.conversationId,
        picked.map((u) => u.alanyaID).toList(),
      );
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(context.l10n.participantsAdded(picked.length)),
      ));
    } catch (e, st) {
      AppLog.e('GroupDetail', context.l10n.failedToAddParticipants, e, st);
      // Groupe chiffré et application trop ancienne chez un invité : le
      // serveur refuse, et la personne à prévenir est l'invité, pas l'admin.
      final aMettreAJour = e is TalkyException && e.code == 'E2EE_MISE_A_JOUR_REQUISE';
      messenger.showSnackBar(SnackBar(
        content: Text(aMettreAJour
            ? context.l10n.errCodeE2eeMiseAJourRequise
            : context.l10n.unableToAddParticipantsTryAgain),
        backgroundColor: errorColor,
      ));
    }
  }

  // ── Gestion des membres et des infos ────────────────────────────
  //
  // Chaque action passe par le repository et ne touche RIEN localement avant
  // la réponse du serveur : appliquer un retrait puis se le voir refuser (rôle
  // perdu entre-temps) ferait croire l'action faite. Le gating vient de
  // group_permissions.dart, mais c'est le serveur qui décide vraiment.

  ChatProvider get _chat => context.read<ChatProvider>();

  /// Exécute une mutation en affichant l'erreur serveur telle quelle.
  Future<void> _runGroupAction(
    Future<void> Function() action, {
    String? successMessage,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = context.colors.error;
    final echecLabel = context.l10n.groupUpdateFailed;
    try {
      await action();
      if (!mounted || successMessage == null) return;
      messenger.showSnackBar(SnackBar(content: Text(successMessage)));
    } catch (e, st) {
      AppLog.e('GroupDetail', 'action de groupe échouée', e, st);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(echecLabel),
        backgroundColor: errorColor,
      ));
    }
  }

  Future<void> _changeGroupPhoto() async {
    final pick = widget.pickImage;
    final x = pick != null
        ? await pick(ImageSource.gallery)
        : await ImagePicker().pickImage(
            // Même réglage que l'avatar (profile_step, edit_profile_screen) : une
            // photo de groupe ne s'affiche jamais plus grande qu'un portrait de profil.
            source: ImageSource.gallery,
            maxWidth: 1024,
            maxHeight: 1024,
            imageQuality: 85,
          );
    if (x == null || !mounted) return;

    // Rognage proposé d'office : carré, aperçu rond. Abandonner = la photo du
    // groupe ne change pas.
    final cropped = await widget.editPhoto(
      context,
      File(x.path),
      target: PhotoEditTarget.avatar,
    );
    if (cropped == null || !mounted) return;

    final api = Provider.of<TalkyApiClient>(context, listen: false);
    try {
      await _runGroupAction(
        () async {
          // Deux temps, comme à la création : l'upload rend une URL, que la
          // route de groupe enregistre. Le serveur ne reçoit jamais le binaire.
          final res = await api.uploadImage(cropped);
          final url = (res['url'] as String?)?.trim();
          if (url == null || url.isEmpty) {
            throw Exception('upload sans URL');
          }
          await _chat.repository
              .updateGroupInfo(widget.conversationId, groupPhoto: url);
        },
        successMessage: context.l10n.groupInfoUpdated,
      );
    } finally {
      unawaited(PhotoEditService.discard(cropped));
    }
  }

  Future<void> _renameGroup() async {
    final controller = TextEditingController(text: _group?.groupName ?? '');
    final nom = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.renameGroup),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 255,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: ctx.l10n.groupName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(ctx.l10n.commonSave),
          ),
        ],
      ),
    );
    if (nom == null || nom.isEmpty || nom == _group?.groupName) return;
    await _runGroupAction(
      () => _chat.repository
          .updateGroupInfo(widget.conversationId, groupName: nom),
      successMessage: context.l10n.groupInfoUpdated,
    );
  }

  Future<void> _editDescription() async {
    final controller = TextEditingController(text: _group?.description ?? '');
    final desc = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.groupDescription),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 512,
          maxLines: 4,
          minLines: 2,
          textCapitalization: TextCapitalization.sentences,
          decoration:
              InputDecoration(hintText: ctx.l10n.groupDescriptionHint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(ctx.l10n.commonSave),
          ),
        ],
      ),
    );
    if (desc == null || desc == (_group?.description ?? '')) return;
    await _runGroupAction(
      () => _chat.repository
          .updateGroupInfo(widget.conversationId, description: desc),
      successMessage: context.l10n.groupInfoUpdated,
    );
  }

  Future<void> _removeMember(Participant membre) async {
    final nom = membre.displayName;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.removeFromGroup),
        content: Text(ctx.l10n.removeMemberConfirm(nom)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.removeMedia,
                style: TextStyle(color: ctx.colors.error)),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;

    await _runGroupAction(
      () => _chat.repository
          .removeParticipant(widget.conversationId, membre.alanyaID),
      successMessage: context.l10n.removeMemberDone(nom),
    );
  }

  Future<void> _setRole(Participant membre, int role) async {
    await _runGroupAction(
      () => _chat.repository
          .setParticipantRole(widget.conversationId, membre.alanyaID, role),
      successMessage: context.l10n.groupInfoUpdated,
    );
  }

  Future<void> _leaveGroup() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.leaveGroup),
        content: Text(
          // Le propriétaire n'est pas bloqué — il serait prisonnier de son
          // groupe — mais on lui dit ce qui va se passer : le serveur confie
          // la propriété au membre restant le plus ancien.
          (_group?.iAmOwner ?? false)
              ? '${context.l10n.youWillNoLongerSeeThis}\n\n'
                  '${context.l10n.ownerMustTransferOnLeave}'
              : context.l10n.youWillNoLongerSeeThis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.leave,
                style: TextStyle(color: context.colors.error)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    if (!mounted) return;
    try {
      final chat = Provider.of<ChatProvider>(context, listen: false);
      // Le repository ne supprime en local qu'après un aller-retour réussi :
      // si le serveur refuse, la conversation doit rester visible.
      _leaving = true;
      await chat.repository.leaveGroup(widget.conversationId);
      if (mounted) Navigator.pop(context);
    } catch (e, st) {
      _leaving = false;
      AppLog.e('GroupDetail', context.l10n.failedToLeaveGroup, e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(context.l10n.unableToLeaveTheGroupTry),
              backgroundColor: context.colors.error),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.read<ChatProvider>().repository;

    return Scaffold(
      backgroundColor: context.semantic.surfaceMuted,
      appBar: AppBar(
        backgroundColor: context.semantic.surfaceMuted,
        centerTitle: true,
        title: Text(context.l10n.groupInfo),
        // Appels de groupe audio/vidéo — masqués temporairement, à remettre plus tard.
      ),
      // Le stream Drift est la source unique : il rafraîchit la fiche après
      // chaque mutation (réponse HTTP) ET après chaque trame
      // `conversation:updated` d'un autre appareil, sans rechargement manuel.
      body: StreamBuilder<LocalConversation?>(
        stream: repo.watchConversation(widget.conversationId),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const LoadingState();
          }

          final local = snapshot.data;
          if (local == null) {
            // La ligne a disparu du cache : soit je viens d'être retiré
            // (`group:participant:removed` → deleteConversation), soit je viens
            // de partir. On sort de l'écran plutôt que d'afficher une fiche
            // fantôme. Le drapeau évite de rejouer le pop à chaque frame.
            if (!_leaving) {
              _leaving = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(context.l10n.youWereRemovedFromGroup),
                ));
                Navigator.of(context).pop();
              });
            }
            return const LoadingState();
          }

          final group = _fromLocal(local);
          _group = group;

          final myId = context.read<AuthProvider>().currentUser?.alanyaID ?? 0;
          final peutEditer =
              canEditInfo(group.myRole, group.onlyAdminsCanEditInfo);
          final peutAjouter =
              canAddParticipants(group.myRole, group.onlyAdminsCanAddMembers);

          return ListView(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xxl),
            children: [
              _Header(
                // La conversation streamée fait foi : sans ça, le titre
                // resterait figé sur l'argument de navigation après un
                // renommage.
                groupName: group.groupName ?? widget.groupName,
                groupAvatar: widget.groupAvatar,
                groupPhoto: group.groupPhoto,
                memberCount: group.participants.length,
                canEdit: peutEditer,
                onRename: _renameGroup,
                onChangePhoto: _changeGroupPhoto,
              ),
              AppSpacing.vGapLg,
              _DescriptionCard(
                description: group.description,
                canEdit: peutEditer,
                onEdit: _editDescription,
              ),
              if (_invite != null &&
                  (_invite!.canShare || _invite!.isAdmin)) ...[
                AppSpacing.vGapLg,
                _InviteCard(
                  settings: _invite!,
                  onOpenLink:
                      _invite!.canShare ? () => _openInviteLink(group) : null,
                  onOpenRequests: _invite!.isAdmin &&
                          (_invite!.approveNewMembers ||
                              _invite!.pendingJoinRequests > 0)
                      ? () => _openJoinRequests(group)
                      : null,
                ),
              ],
              AppSpacing.vGapLg,
              _MediaCard(
                conversationId: widget.conversationId,
                conversationName: group.groupName ?? widget.groupName,
              ),
              AppSpacing.vGapLg,
              _MembersCard(
                participants: sortParticipantsForDisplay(group.participants),
                myId: myId,
                myRole: group.myRole,
                onAddParticipants: peutAjouter ? _addParticipants : null,
                onRemove: _removeMember,
                onSetRole: _setRole,
              ),
              if (canChangeSettings(group.myRole)) ...[
                AppSpacing.vGapLg,
                _SettingsCard(
                  onlyAdminsCanSend: group.onlyAdminsCanSend,
                  onlyAdminsCanEditInfo: group.onlyAdminsCanEditInfo,
                  hideHistoryForNewMembers: group.hideHistoryForNewMembers,
                  onlyAdminsCanAddMembers: group.onlyAdminsCanAddMembers,
                  onChanged: (send, edit, hideHistory, addMembers) =>
                      _runGroupAction(
                    () => _chat.repository.updateGroupSettings(
                      widget.conversationId,
                      onlyAdminsCanSend: send,
                      onlyAdminsCanEditInfo: edit,
                      hideHistoryForNewMembers: hideHistory,
                      onlyAdminsCanAddMembers: addMembers,
                    ),
                  ),
                ),
              ],
              if (E2eeService.maybeInstance != null) ...[
                _CarteChiffrementGroupe(
                  conversationId: widget.conversationId,
                  estAdministrateur: canChangeSettings(group.myRole),
                ),
              ],
              if (canChangeSettings(group.myRole) && _invite != null) ...[
                AppSpacing.vGapLg,
                _InviteSettingsCard(
                  onlyAdminsCanShareLink: _invite!.onlyAdminsCanShareLink,
                  approveNewMembers: _invite!.approveNewMembers,
                  onOnlyAdminsChanged: (v) => _setInviteSettings(onlyAdmins: v),
                  onApproveChanged: (v) => _setInviteSettings(approve: v),
                ),
              ],
              AppSpacing.vGapLg,
              _Card(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ConversationMuteListTile(
                      conversationId: widget.conversationId,
                      conversationName: group.groupName ?? widget.groupName,
                    ),
                    ConversationTranslateListTile(
                      conversationId: widget.conversationId,
                    ),
                    // C'est ce qui rend enfin effectif le flag `mentionsOnly`,
                    // qu'aucun appelant ne passait : la colonne serveur se
                    // comportait jusqu'ici comme une sourdine totale.
                    SwitchListTile(
                      value: group.mentionsOnly,
                      onChanged: (v) => _runGroupAction(
                        () => _chat.repository
                            .setMentionsOnly(widget.conversationId, v),
                      ),
                      title: Text(context.l10n.mentionsOnlyLabel,
                          style: context.text.titleSmall),
                      subtitle: Text(context.l10n.mentionsOnlySubtitle,
                          style: context.text.bodySmall),
                    ),
                  ],
                ),
              ),
              AppSpacing.vGapLg,
              _DangerCard(onLeave: _leaveGroup),
            ],
          );
        },
      ),
    );
  }
}

// ── CARD CONTAINER ────────────────────────────────────────────────────

class _Card extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const _Card(
      {required this.child,
      this.padding = const EdgeInsets.all(AppSpacing.lg)});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        // En sombre, `surface` est plus foncé que `surfaceMuted` (fond page) :
        // on élève la carte pour garder le contraste carte / fond.
        color: isDark
            ? context.colors.surfaceContainerHigh
            : context.colors.surface,
        borderRadius: AppRadius.brMd,
        boxShadow: isDark ? null : AppShadows.subtle,
        border: isDark
            ? Border.all(color: context.colors.outline.withValues(alpha: 0.55))
            : null,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

// ── HEADER ────────────────────────────────────────────────────────────

class _Header extends StatelessWidget {
  final String groupName;
  final String? groupAvatar;
  final String? groupPhoto;
  final int memberCount;
  final bool canEdit;
  final VoidCallback onRename;
  final VoidCallback onChangePhoto;

  const _Header({
    required this.groupName,
    this.groupAvatar,
    this.groupPhoto,
    required this.memberCount,
    required this.canEdit,
    required this.onRename,
    required this.onChangePhoto,
  });

  @override
  Widget build(BuildContext context) {
    // La photo streamée d'abord : `groupAvatar` n'est que l'argument de
    // navigation, figé au moment de l'ouverture de l'écran.
    final avatarUrl = groupPhoto ?? groupAvatar;

    return _Card(
      padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.xxxl, horizontal: AppSpacing.lg),
      child: Column(
        children: [
          // Avatar tappable quand j'ai le droit d'éditer. La pastille rend
          // l'affordance visible : sans elle, rien n'indique qu'on peut
          // toucher la photo.
          Stack(
            alignment: Alignment.bottomRight,
            children: [
              GestureDetector(
                onTap: canEdit ? onChangePhoto : null,
                child: AppAvatar(
                  imageUrl: avatarUrl?.isNotEmpty == true ? avatarUrl : null,
                  name: groupName,
                  isGroup: true,
                  size: 120,
                ),
              ),
              if (canEdit)
                GestureDetector(
                  onTap: onChangePhoto,
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: context.colors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: context.colors.surface, width: 2),
                    ),
                    child: Icon(
                      Icons.photo_camera_rounded,
                      size: AppIconSize.sm,
                      color: context.colors.onPrimary,
                    ),
                  ),
                ),
            ],
          ),
          AppSpacing.vGapLg,
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  groupName,
                  style: context.text.headlineSmall,
                  textAlign: TextAlign.center,
                ),
              ),
              if (canEdit) ...[
                AppSpacing.hGapSm,
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  iconSize: AppIconSize.sm,
                  visualDensity: VisualDensity.compact,
                  tooltip: context.l10n.renameGroup,
                  color: context.colors.primary,
                  onPressed: onRename,
                ),
              ],
            ],
          ),
          AppSpacing.vGapSm,
          Text(
            context.l10n.groupMembersCount(memberCount),
            style: context.text.bodySmall
                ?.copyWith(color: context.colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

// ── DESCRIPTION ───────────────────────────────────────────────────────

class _DescriptionCard extends StatelessWidget {
  final String? description;
  final bool canEdit;
  final VoidCallback onEdit;

  const _DescriptionCard({
    required this.description,
    required this.canEdit,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final texte = description?.trim() ?? '';
    // Rien à dire et rien à faire : on n'affiche pas une carte vide.
    if (texte.isEmpty && !canEdit) return const SizedBox.shrink();

    return _Card(
      padding: EdgeInsets.zero,
      child: ListTile(
        title: Text(context.l10n.groupDescription,
            style: context.text.titleSmall),
        subtitle: Text(
          texte.isEmpty ? context.l10n.noGroupDescription : texte,
          style: context.text.bodySmall?.copyWith(
            color: texte.isEmpty
                ? context.colors.onSurfaceVariant
                : context.colors.onSurface,
            fontStyle: texte.isEmpty ? FontStyle.italic : null,
          ),
        ),
        trailing: canEdit
            ? Icon(Icons.edit_outlined,
                size: AppIconSize.sm, color: context.colors.primary)
            : null,
        onTap: canEdit ? onEdit : null,
      ),
    );
  }
}

// ── RÉGLAGES DU GROUPE ────────────────────────────────────────────────

/// Les quatre verrous, visibles des seuls administrateurs.
///
/// Ce ne sont que des interrupteurs : le serveur (`groupSendPolicy`,
/// `requireGroupAdmin`, `onlyAdminsCanAddMembers`) fait foi.
class _SettingsCard extends StatelessWidget {
  final bool onlyAdminsCanSend;
  final bool onlyAdminsCanEditInfo;
  final bool hideHistoryForNewMembers;
  final bool onlyAdminsCanAddMembers;
  final void Function(
    bool? send,
    bool? edit,
    bool? hideHistory,
    bool? addMembers,
  ) onChanged;

  const _SettingsCard({
    required this.onlyAdminsCanSend,
    required this.onlyAdminsCanEditInfo,
    required this.hideHistoryForNewMembers,
    required this.onlyAdminsCanAddMembers,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return _Card(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md,
                AppSpacing.lg, AppSpacing.xs),
            child: Text(context.l10n.groupSettings,
                style: context.text.titleSmall),
          ),
          SwitchListTile(
            value: onlyAdminsCanSend,
            onChanged: (v) => onChanged(v, null, null, null),
            title: Text(context.l10n.onlyAdminsCanSendLabel,
                style: context.text.bodyMedium),
            subtitle: Text(context.l10n.onlyAdminsCanSendSubtitle,
                style: context.text.bodySmall),
          ),
          SwitchListTile(
            value: onlyAdminsCanEditInfo,
            onChanged: (v) => onChanged(null, v, null, null),
            title: Text(context.l10n.onlyAdminsCanEditInfoLabel,
                style: context.text.bodyMedium),
            subtitle: Text(context.l10n.onlyAdminsCanEditInfoSubtitle,
                style: context.text.bodySmall),
          ),
          SwitchListTile(
            value: hideHistoryForNewMembers,
            onChanged: (v) => onChanged(null, null, v, null),
            title: Text(context.l10n.hideHistoryForNewMembersLabel,
                style: context.text.bodyMedium),
            subtitle: Text(context.l10n.hideHistoryForNewMembersSubtitle,
                style: context.text.bodySmall),
          ),
          SwitchListTile(
            value: onlyAdminsCanAddMembers,
            onChanged: (v) => onChanged(null, null, null, v),
            title: Text(context.l10n.onlyAdminsCanAddMembersLabel,
                style: context.text.bodyMedium),
            subtitle: Text(context.l10n.onlyAdminsCanAddMembersSubtitle,
                style: context.text.bodySmall),
          ),
        ],
      ),
    );
  }
}

// ── LIEN D'INVITATION ─────────────────────────────────────────────────

/// « Inviter via lien ou QR code » et « Demandes d'adhésion ».
class _InviteCard extends StatelessWidget {
  final GroupInviteSettings settings;
  final VoidCallback? onOpenLink;
  final VoidCallback? onOpenRequests;

  const _InviteCard({
    required this.settings,
    required this.onOpenLink,
    required this.onOpenRequests,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (onOpenLink == null && onOpenRequests == null) {
      return const SizedBox.shrink();
    }
    return _Card(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          if (onOpenLink != null)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: context.colors.primary,
                foregroundColor: context.colors.onPrimary,
                child: const Icon(Icons.link),
              ),
              title: Text(l10n.groupInviteViaLink,
                  style: context.text.titleSmall),
              subtitle: Text(
                settings.approveNewMembers
                    ? l10n.groupInviteViaLinkSubtitleApproval
                    : l10n.groupInviteViaLinkSubtitle,
                style: context.text.bodySmall,
              ),
              trailing: const Icon(Icons.qr_code_2),
              onTap: onOpenLink,
            ),
          if (onOpenRequests != null)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: context.semantic.brandContainer,
                foregroundColor: context.semantic.onBrandContainer,
                child: const Icon(Icons.how_to_reg_outlined),
              ),
              title: Text(l10n.groupJoinRequestsTitle,
                  style: context.text.titleSmall),
              trailing: settings.pendingJoinRequests > 0
                  ? Badge.count(
                      count: settings.pendingJoinRequests,
                      backgroundColor: context.colors.primary,
                      textColor: context.colors.onPrimary,
                      largeSize: 22,
                    )
                  : const Icon(Icons.chevron_right),
              onTap: onOpenRequests,
            ),
        ],
      ),
    );
  }
}

/// Réglages du lien, visibles des seuls administrateurs. Le serveur fait foi.
class _InviteSettingsCard extends StatelessWidget {
  final bool onlyAdminsCanShareLink;
  final bool approveNewMembers;
  final ValueChanged<bool> onOnlyAdminsChanged;
  final ValueChanged<bool> onApproveChanged;

  const _InviteSettingsCard({
    required this.onlyAdminsCanShareLink,
    required this.approveNewMembers,
    required this.onOnlyAdminsChanged,
    required this.onApproveChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _Card(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md,
                AppSpacing.lg, AppSpacing.xs),
            child: Text(l10n.groupInviteLinkTitle,
                style: context.text.titleSmall),
          ),
          SwitchListTile(
            value: onlyAdminsCanShareLink,
            onChanged: onOnlyAdminsChanged,
            title: Text(l10n.onlyAdminsCanShareLinkLabel,
                style: context.text.bodyMedium),
            subtitle: Text(l10n.onlyAdminsCanShareLinkSubtitle,
                style: context.text.bodySmall),
          ),
          SwitchListTile(
            value: approveNewMembers,
            onChanged: onApproveChanged,
            title: Text(l10n.approveNewMembersLabel,
                style: context.text.bodyMedium),
            subtitle: Text(l10n.approveNewMembersSubtitle,
                style: context.text.bodySmall),
          ),
        ],
      ),
    );
  }
}

// ── MEDIA CARD ────────────────────────────────────────────────────────

class _MediaCard extends StatefulWidget {
  final int conversationId;
  final String conversationName;

  const _MediaCard({
    required this.conversationId,
    required this.conversationName,
  });

  @override
  State<_MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<_MediaCard> {
  StreamSubscription<List<LocalMessage>>? _messagesSub;
  List<LocalMessage> _mediaMessages = [];

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _messagesSub?.cancel();
    super.dispose();
  }

  void _init() {
    final chat = context.read<ChatProvider>();
    // Local-first : Drift immédiat, sync réseau en fond.
    _messagesSub =
        chat.watchMessages(widget.conversationId).listen(_onMessages);
    unawaited(chat.repository.syncMessages(widget.conversationId));
  }

  void _onMessages(List<LocalMessage> messages) {
    final media = <LocalMessage>[];
    for (final m in messages) {
      if ((m.type == 1 || m.type == 2 || m.type == 4) &&
          m.mediaUrl != null &&
          m.mediaUrl!.isNotEmpty) {
        media.add(m);
      }
    }
    if (!mounted) return;
    setState(() => _mediaMessages = media.reversed.take(4).toList());
  }

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.mediaLinksAndDocs,
                  style: context.text.titleSmall,
                ),
              ),
              InkWell(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ConversationMediaScreen(
                      conversationId: widget.conversationId,
                      conversationName: widget.conversationName,
                    ),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  child: Row(
                    children: [
                      Text(
                        context.l10n.seeAll,
                        style: context.text.labelMedium?.copyWith(
                          color: context.colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Icon(Icons.chevron_right,
                          color: context.colors.primary, size: AppIconSize.sm),
                    ],
                  ),
                ),
              ),
            ],
          ),
          AppSpacing.vGapLg,
          _mediaMessages.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
                  child: Center(
                    child: Text(
                      context.l10n.noSharedMedia,
                      style: context.text.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant),
                    ),
                  ),
                )
              : SizedBox(
                  height: 80,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _mediaMessages.length,
                    separatorBuilder: (_, __) => AppSpacing.hGapSm,
                    itemBuilder: (context, index) {
                      final msg = _mediaMessages[index];
                      return GestureDetector(
                        onTap: msg.type == 4
                            ? () => _openDoc(msg)
                            : () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => MediaViewerScreen(
                                    isVideo: msg.type == 2,
                                    localPath: msg.localMediaPath,
                                    networkUrl: msg.mediaUrl,
                                    title: msg.mediaName,
                                    msgID: msg.msgID,
                                  ),
                                ),
                              ),
                        child: ClipRRect(
                          borderRadius: AppRadius.brSm,
                          child: SizedBox(
                            width: 80,
                            height: 80,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _buildThumb(msg),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ],
      ),
    );
  }

  Widget _buildThumb(LocalMessage msg) {
    final placeholder = context.colors.surfaceContainerHighest;
    if (msg.type == 4) {
      final style = DocumentFileStyle.fromMessage(
        mediaName: msg.mediaName,
        mediaUrl: msg.mediaUrl,
      );
      return Container(
        color: placeholder,
        child: Center(
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: style.color,
              borderRadius: AppRadius.brSm,
            ),
            child: Center(
              child: Text(
                style.extension,
                style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      );
    }
    if (msg.type == 2) {
      return VideoMessagePreview(
        pendingPath: msg.pendingUploadPath,
        localPath: msg.localMediaPath,
        thumbBase64: msg.mediaThumb,
        durationSeconds: msg.mediaDuration,
        borderRadius: BorderRadius.zero,
        expandToFill: true,
        playIconSize: 22,
        playPadding: 5,
        showDuration: false,
        fallbackColor: placeholder,
      );
    }

    final hasLocal = msg.localMediaPath != null &&
        File(msg.localMediaPath!).existsSync();
    final myId = context.read<ChatProvider>().repository.myId;
    final needsDl = !msg.isViewOnce &&
        msg.senderID != myId &&
        !hasLocal &&
        msg.mediaUrl != null &&
        msg.mediaUrl!.isNotEmpty;

    return ImageMessagePreview(
      localPath: msg.localMediaPath,
      networkUrl: msg.mediaUrl,
      thumbBase64: msg.mediaThumb,
      useBlurredThumb: needsDl,
      borderRadius: BorderRadius.zero,
      expandToFill: true,
      fallbackColor: placeholder,
    );
  }

  Future<void> _openDoc(LocalMessage msg) async {
    String? path = (msg.localMediaPath != null &&
            File(msg.localMediaPath!).existsSync())
        ? msg.localMediaPath
        : null;

    if (path == null) {
      if (msg.mediaUrl == null) return;
      _showLoading();
      final chat = context.read<ChatProvider>();
      final isMine = msg.senderID == chat.repository.myId;
      path = await chat.repository.ensureReceivedMediaLocal(
        msgID: msg.msgID,
        mediaUrl: msg.mediaUrl!,
        type: msg.type,
        isMine: isMine,
        isViewOnce: msg.isViewOnce,
        mediaName: msg.mediaName,
      );
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    } else if (!msg.isViewOnce && msg.msgID != 0) {
      final chat = context.read<ChatProvider>();
      final isMine = msg.senderID == chat.repository.myId;
      await chat.repository.ensureReceivedMediaLocal(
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
          SnackBar(
              content: Text(context.l10n.unableToDownloadTheFile),
              backgroundColor: context.colors.error),
        );
      }
      return;
    }

    final res = await OpenFilex.open(path);
    if (res.type != ResultType.done && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(context.l10n.errAucuneAppPourFichier),
          backgroundColor: context.colors.error,
        ),
      );
    }
  }

  void _showLoading() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => Center(
          child: CircularProgressIndicator(color: context.colors.primary)),
    );
  }
}

// ── MEMBERS CARD ──────────────────────────────────────────────────────

class _MembersCard extends StatelessWidget {
  final List<Participant> participants;
  final int myId;
  final int myRole;
  final VoidCallback? onAddParticipants;
  final void Function(Participant) onRemove;
  final void Function(Participant, int) onSetRole;

  const _MembersCard({
    required this.participants,
    required this.myId,
    required this.myRole,
    required this.onRemove,
    required this.onSetRole,
    this.onAddParticipants,
  });

  @override
  Widget build(BuildContext context) {
    return _Card(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm,
                AppSpacing.lg, AppSpacing.xs),
            child: Text(
              context.l10n.membersOnlyCount(participants.length),
              style: context.text.titleSmall,
            ),
          ),
          if (onAddParticipants != null)
            ListTile(
              leading: Container(
                width: AppSizes.avatarMd,
                height: AppSizes.avatarMd,
                decoration: BoxDecoration(
                  color: context.colors.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.person_add_alt_1,
                    color: context.colors.primary),
              ),
              title: Text(
                context.l10n.addParticipants,
                style: context.text.titleSmall
                    ?.copyWith(color: context.colors.primary),
              ),
              onTap: onAddParticipants,
            ),
          ...participants.map((p) {
            final member = p.user;
            final isYou = member.alanyaID == myId;
            final nom = member.displayName;

            final peutRetirer = canRemove(myRole, p.role, isSelf: isYou);
            final peutChangerRole = canChangeRole(myRole, isSelf: isYou);
            final aDesActions = peutRetirer || peutChangerRole;

            return ListTile(
              leading: AppAvatar(
                imageUrl: hasValidAvatarUrl(member.avatarUrl)
                    ? member.avatarUrl
                    : null,
                name: nom,
                size: AppSizes.avatarMd,
              ),
              title: Row(
                children: [
                  Flexible(
                    child: Text(
                      isYou ? context.l10n.youLabel : nom,
                      style: context.text.titleSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (p.role >= GroupRole.admin) ...[
                    AppSpacing.hGapSm,
                    _RoleBadge(role: p.role),
                  ],
                ],
              ),
              subtitle: (!isYou && member.isOnline)
                  ? Text(
                      context.l10n.online,
                      style: context.text.bodySmall?.copyWith(
                          color: context.semantic.online),
                    )
                  : null,
              // Pas de menu quand il n'y a rien à y mettre : un menu réduit au
              // seul « voir le profil » ferait doublon avec le tap sur la ligne.
              trailing: aDesActions
                  ? PopupMenuButton<String>(
                      icon: Icon(Icons.more_vert,
                          color: context.colors.onSurfaceVariant),
                      onSelected: (value) {
                        switch (value) {
                          case 'promote':
                            onSetRole(p, GroupRole.admin);
                          case 'demote':
                            onSetRole(p, GroupRole.member);
                          case 'remove':
                            onRemove(p);
                        }
                      },
                      itemBuilder: (context) => [
                        if (peutChangerRole && p.role < GroupRole.admin)
                          PopupMenuItem(
                            value: 'promote',
                            child: Text(context.l10n.makeAdmin),
                          ),
                        if (peutChangerRole && p.role == GroupRole.admin)
                          PopupMenuItem(
                            value: 'demote',
                            child: Text(context.l10n.dismissAdmin),
                          ),
                        if (peutRetirer)
                          PopupMenuItem(
                            value: 'remove',
                            child: Text(
                              context.l10n.removeFromGroup,
                              style: TextStyle(color: context.colors.error),
                            ),
                          ),
                      ],
                    )
                  : Icon(Icons.chevron_right,
                      color: context.colors.outlineVariant),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ContactDetailScreen(
                    userId: member.alanyaID,
                    initialName: member.nom,
                    initialAvatar: member.avatarUrl,
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

/// Puce « Propriétaire » / « Admin » à côté du nom.
class _RoleBadge extends StatelessWidget {
  final int role;
  const _RoleBadge({required this.role});

  @override
  Widget build(BuildContext context) {
    final estProprietaire = role == GroupRole.owner;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm, vertical: 1),
      decoration: BoxDecoration(
        color: context.colors.primaryContainer,
        borderRadius: AppRadius.brSm,
      ),
      child: Text(
        estProprietaire ? context.l10n.groupOwner : context.l10n.groupAdmin,
        style: context.text.labelSmall
            ?.copyWith(color: context.colors.onPrimaryContainer),
      ),
    );
  }
}

// ── DANGER CARD ───────────────────────────────────────────────────────

class _DangerCard extends StatelessWidget {
  final VoidCallback onLeave;
  const _DangerCard({required this.onLeave});

  @override
  Widget build(BuildContext context) {
    return _Card(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: onLeave,
        borderRadius: AppRadius.brMd,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg, vertical: AppSpacing.lg + 2),
          child: Row(
            children: [
              Icon(Icons.exit_to_app,
                  color: context.colors.error, size: AppIconSize.md),
              AppSpacing.hGapMd,
              Text(
                context.l10n.leaveGroup2,
                style: context.text.bodyLarge?.copyWith(
                  color: context.colors.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chiffrement de bout en bout du groupe : une ligne d'état, comme les autres
/// réglages. Le chiffrement est automatique — aucun bouton pour l'activer.
/// Un appui ouvre l'explication ; le changement de clé y est relégué en bas,
/// pour les administrateurs d'un groupe chiffré, derrière une confirmation.
class _CarteChiffrementGroupe extends StatefulWidget {
  const _CarteChiffrementGroupe({required this.conversationId, required this.estAdministrateur});
  final int conversationId;
  final bool estAdministrateur;

  @override
  State<_CarteChiffrementGroupe> createState() => _CarteChiffrementGroupeState();
}

class _CarteChiffrementGroupeState extends State<_CarteChiffrementGroupe> {
  @override
  void initState() {
    super.initState();
    // Les infos du groupe aussi : si tout le monde est prêt, il passe en
    // chiffré sans attendre qu'on rouvre la discussion.
    unawaited(E2eeService.maybeInstance?.chiffrerGroupeSiPossible(widget.conversationId));
  }

  Future<void> _ouvrirDetails(DateTime? depuis) async {
    final changer = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _FeuilleChiffrementGroupe(
        depuis: depuis,
        peutChangerCle: depuis != null && widget.estAdministrateur,
      ),
    );
    if (changer == true && mounted) await _confirmerChangementCle();
  }

  Future<void> _confirmerChangementCle() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.e2eeGroupeChangerCleTitre),
        content: Text(l10n.e2eeGroupeChangerCleTexte),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.e2eeGroupeChangerCleConfirmer),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await E2eeService.maybeInstance!.tournerCleGroupe(widget.conversationId);
      messenger.showSnackBar(SnackBar(content: Text(l10n.e2eeGroupeCleChangee)));
    } catch (e) {
      debugPrint('[E2EE] changement de clé du groupe ${widget.conversationId} : $e');
      messenger.showSnackBar(SnackBar(content: Text(l10n.e2eeGroupeCleNonChangee)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final e2ee = E2eeService.maybeInstance!;
    return ValueListenableBuilder<Map<int, DateTime>>(
      valueListenable: e2ee.conversationsChiffrees,
      builder: (context, chiffrees, _) {
        final depuis = chiffrees[widget.conversationId];
        final actif = depuis != null;
        final semantic = context.semantic;
        return Padding(
          padding: const EdgeInsets.only(top: AppSpacing.lg),
          child: _Card(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: actif ? semantic.successContainer : context.colors.surfaceContainerHighest,
                foregroundColor: actif ? semantic.success : context.colors.onSurfaceVariant,
                child: Icon(actif ? Icons.lock_outline : Icons.lock_open_outlined),
              ),
              title: Text(context.l10n.e2eeGroupeLigneTitre, style: context.text.titleSmall),
              subtitle: Text(
                actif ? context.l10n.e2eeGroupeLigneActif : context.l10n.e2eeGroupeInactif,
                style: context.text.bodySmall,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _ouvrirDetails(depuis),
            ),
          ),
        );
      },
    );
  }
}

/// Explication du chiffrement d'un groupe. Rend `true` si l'administrateur
/// demande à changer la clé (la confirmation suit, hors de la feuille).
class _FeuilleChiffrementGroupe extends StatelessWidget {
  const _FeuilleChiffrementGroupe({required this.depuis, required this.peutChangerCle});
  final DateTime? depuis;
  final bool peutChangerCle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final semantic = context.semantic;
    final actif = depuis != null;
    final points = actif
        ? [
            l10n.e2eeGroupeActiveLe(MaterialLocalizations.of(context).formatMediumDate(depuis!.toLocal())),
            l10n.e2eeGroupeRetireNeLitPlus,
          ]
        : const <String>[];

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: CircleAvatar(
              radius: 28,
              backgroundColor: actif ? semantic.successContainer : context.colors.surfaceContainerHighest,
              foregroundColor: actif ? semantic.success : context.colors.onSurfaceVariant,
              child: Icon(actif ? Icons.lock_outline : Icons.lock_open_outlined, size: 28),
            ),
          ),
          AppSpacing.vGapMd,
          Text(
            actif ? l10n.e2eeGroupeFeuilleTitreActif : l10n.e2eeGroupeFeuilleTitreInactif,
            textAlign: TextAlign.center,
            style: context.text.titleMedium,
          ),
          AppSpacing.vGapSm,
          Text(
            actif ? l10n.e2eeGroupeFeuilleTexteActif : l10n.e2eeGroupeFeuilleTexteInactif,
            style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
          ),
          if (points.isNotEmpty) ...[
            AppSpacing.vGapMd,
            for (final p in points)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.check, size: 18, color: semantic.success),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text(p, style: context.text.bodyMedium)),
                  ],
                ),
              ),
          ],
          AppSpacing.vGapLg,
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(MaterialLocalizations.of(context).okButtonLabel),
          ),
          if (peutChangerCle) ...[
            AppSpacing.vGapSm,
            Center(
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: context.colors.onSurfaceVariant,
                  textStyle: context.text.bodySmall?.copyWith(decoration: TextDecoration.underline),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.e2eeGroupeChangerCle),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
