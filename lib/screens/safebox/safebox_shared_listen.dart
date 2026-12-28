//  Écouter un envoi reçu (maquettes « Réception et écoute » du 28/12/2026) :
//  ce que l'écran d'un lot reçu montre en plus quand il contient de la
//  musique. « Écouter sans connexion », « Voir dans la discussion », et la
//  liste des morceaux.

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/db/app_database.dart';
import '../../core/db/chat_dao.dart';
import '../../core/services/notification_navigation.dart';
import '../../core/services/safebox/safebox_controller.dart';
import '../../core/services/safebox/safebox_offline_shares.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/common/app_bottom_sheet.dart';
import 'safebox_music_queue.dart';
import 'safebox_style.dart';
import 'safebox_widgets.dart';

/// Au-delà, « Wi-Fi conseillé ».
const int _gros = 50 << 20;

/// L'interrupteur « Écouter sans connexion » d'un envoi, avec ce qu'il reste à
/// copier, l'avancement, ou la raison de l'arrêt. Rien tant que l'on ne sait
/// pas ce qui est déjà sur le téléphone.
class SafeboxOfflineCard extends StatelessWidget {
  const SafeboxOfflineCard({super.key, required this.info, required this.tracks});
  final SafeboxShareInfo info;
  final List<SafeboxShareItem> tracks;

  String _detail(AppLocalizations l10n, SafeboxOfflineState e) {
    if (!e.on) {
      if (e.complete) return l10n.safeboxOfflineNothing;
      final taille = formatBytes(e.missingBytes, l10n);
      return e.missingBytes > _gros ? l10n.safeboxOfflineToCopyWifi(taille) : l10n.safeboxOfflineToCopy(taille);
    }
    if (e.running) return l10n.safeboxOfflineCopying(e.done, e.total);
    if (e.complete) return l10n.safeboxOfflineDone(formatBytes(e.totalBytes, l10n));
    return switch (e.failure) {
      SafeboxPlayFailure.network => l10n.safeboxOfflinePausedNetwork(e.done, e.total),
      SafeboxPlayFailure.limit => l10n.safeboxOfflinePausedLimit(e.done, e.total),
      _ => l10n.safeboxOfflinePaused(e.done, e.total),
    };
  }

  @override
  Widget build(BuildContext context) {
    final copies = context.read<SafeboxController>().offline;
    return ListenableBuilder(
      listenable: copies,
      builder: (context, _) {
        final e = copies.stateOf(info.id);
        if (e == null) return const SizedBox.shrink();
        final l10n = context.l10n;
        final interrompue = e.on && !e.running && !e.complete;
        return SafeboxCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: interrompue ? () => unawaited(copies.keep(info, tracks)) : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.md, AppSpacing.md),
                  child: Row(
                    children: [
                      const SafeboxIconTile(icon: Icons.download_for_offline_outlined),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(l10n.safeboxOfflineTitle,
                                style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
                            const SizedBox(height: 2),
                            Text(_detail(l10n, e),
                                style: context.text.bodySmall
                                    ?.copyWith(color: context.colors.onSurfaceVariant, height: 1.35)),
                          ],
                        ),
                      ),
                      AppSpacing.hGapSm,
                      Semantics(
                        label: l10n.safeboxOfflineTitle,
                        child: Switch(
                          value: e.on,
                          onChanged: (oui) async {
                            if (oui) return copies.keep(info, tracks);
                            await copies.drop(info.id);
                            if (context.mounted) safeboxSnack(context, context.l10n.safeboxOfflineErased);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (e.running) LinearProgressIndicator(value: e.progress, minHeight: 3),
            ],
          ),
        );
      },
    );
  }
}

/// Le message qui porte l'envoi [shareId], s'il est encore sur ce téléphone.
Future<int?> _messageDe(BuildContext context, int conversationId, int shareId) async {
  final base = context.read<AppDatabase?>();
  if (base == null) return null;
  final moi = context.read<AuthProvider?>()?.currentUser?.alanyaID ?? 0;
  try {
    final dao = ChatDao(base);
    if (await dao.getConversation(conversationId) == null) return null;
    return (await dao.safeboxShareMessage(conversationId, shareId, myId: moi))?.msgID;
  } catch (e) {
    debugPrint('[Coffre] message de l\'envoi $shareId introuvable : $e');
    return null;
  }
}

/// « Voir dans la discussion », pour ce que l'on a gardé dans Reçus.
Future<void> safeboxOpenOrigin(BuildContext context, SafeboxOrigin origin) async {
  final m = await _messageDe(context, origin.conversationId, origin.shareId);
  if (!context.mounted) return;
  if (m == null) {
    safeboxSnack(context, context.l10n.safeboxMessageGone);
    return;
  }
  await NotificationNavigation.openConversation(
    context,
    {'conversationId': '${origin.conversationId}', 'title': ?origin.sender?.name},
    focusMessageId: m,
  );
}

/// « Voir dans la discussion » : revient au message qui porte cet envoi.
/// Absent si ce message n'est plus sur le téléphone.
class SafeboxSeeInChat extends StatefulWidget {
  const SafeboxSeeInChat({super.key, required this.info, this.fromChat = false});
  final SafeboxShareInfo info;

  /// L'écran vient d'être ouvert depuis la discussion : il suffit d'y revenir.
  final bool fromChat;

  @override
  State<SafeboxSeeInChat> createState() => _SafeboxSeeInChatState();
}

class _SafeboxSeeInChatState extends State<SafeboxSeeInChat> {
  int? _message;

  @override
  void initState() {
    super.initState();
    if (!widget.fromChat) unawaited(_chercher());
  }

  Future<void> _chercher() async {
    final m = await _messageDe(context, widget.info.conversationId, widget.info.id);
    if (mounted && m != null) setState(() => _message = m);
  }

  void _ouvrir() {
    if (widget.fromChat) {
      Navigator.pop(context);
      return;
    }
    unawaited(NotificationNavigation.openConversation(
      context,
      {'conversationId': '${widget.info.conversationId}', 'title': ?widget.info.sender?.name},
      focusMessageId: _message,
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.fromChat && _message == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final nom = widget.info.sender?.name;
    return SafeboxCard(
      padding: EdgeInsets.zero,
      child: SafeboxRow(
        icon: Icons.chat_bubble_outline_rounded,
        title: l10n.safeboxSeeInChat,
        subtitle: [
          if (nom != null) l10n.safeboxSharedBy(nom),
          safeboxDate(context, widget.info.createdAt),
        ].where((t) => t.isNotEmpty).join(' · '),
        onTap: _ouvrir,
      ),
    );
  }
}

/// Un morceau reçu : un appui le joue, et les suivants à la suite.
class SafeboxSharedTrackTile extends StatelessWidget {
  const SafeboxSharedTrackTile({super.key, required this.item, required this.onPlay, this.onDetails});
  final SafeboxShareItem item;
  final VoidCallback onPlay;

  /// Sa fiche : le télécharger ou le garder seul.
  final VoidCallback? onDetails;

  Future<void> _menu(BuildContext context) async {
    final l10n = context.l10n;
    final f = item.asFile();
    final action = await showAppBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(safeboxTrackTitle(f), maxLines: 2, overflow: TextOverflow.ellipsis, style: ctx.text.titleSmall)),
            const Divider(height: 1),
            ...safeboxQueueTiles(ctx),
            if (onDetails != null)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.safeboxTrackDetails),
                onTap: () => Navigator.pop(ctx, 'fiche'),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    if (action == 'fiche') return onDetails?.call();
    await safeboxEnqueue(context, [f], next: action == kSafeboxQueueNext);
  }

  @override
  Widget build(BuildContext context) {
    final lecteur = context.read<SafeboxController>().music;
    final l10n = context.l10n;
    final f = item.asFile();
    final ici = item.available && !item.lost;
    return ListenableBuilder(
      listenable: lecteur,
      builder: (context, _) {
        final enCours = lecteur.current?.id == item.localId;
        final detail = ici
            ? [?safeboxTrackArtist(f), item.meta?.durationLabel ?? formatBytes(item.plainBytes, l10n)].join(' · ')
            : l10n.safeboxSharedUnavailable;
        return ListTile(
          enabled: ici,
          selected: enCours,
          leading: SafeboxIconTile(
            icon: enCours && lecteur.playing ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
            color: AppColors.safeboxMusic,
            background: AppColors.safeboxMusicContainer,
            size: 44,
          ),
          title: Text(safeboxTrackTitle(f), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: ici
              ? IconButton(
                  tooltip: l10n.safeboxMusicMore,
                  icon: const Icon(Icons.more_vert),
                  onPressed: () => _menu(context),
                )
              : null,
          onTap: ici ? onPlay : null,
        );
      },
    );
  }
}
