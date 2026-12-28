//  Reçus (maquette « RcRecus » du 28/12/2026) : ce que chaque dossier gardé
//  contient et qui l'a envoyé, et la proposition de le ranger dans Musique.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import 'safebox_share_widgets.dart';
import 'safebox_style.dart';
import 'safebox_widgets.dart';

class SafeboxReceivedFolderIcon extends StatelessWidget {
  const SafeboxReceivedFolderIcon({super.key, required this.summary});
  final SafeboxFolderSummary summary;

  @override
  Widget build(BuildContext context) => summary.isMusic
      ? const SafeboxIconTile(
          icon: Icons.queue_music_rounded,
          color: AppColors.safeboxMusic,
          background: AppColors.safeboxMusicContainer,
          size: 44,
        )
      : const SafeboxIconTile(icon: Icons.folder_outlined, size: 44);
}

/// « Reçu de Paul, le 28 déc. 2026 ».
class SafeboxReceivedFrom extends StatelessWidget {
  const SafeboxReceivedFrom({super.key, required this.origin});
  final SafeboxOrigin origin;

  @override
  Widget build(BuildContext context) => Text(
        context.l10n.safeboxReceivedFromOn(
          origin.sender?.name ?? context.l10n.safeboxSharedSender,
          safeboxDate(context, origin.sentAt),
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
      );
}

/// « 2 listes · 21 morceaux · 92 Mo », puis de qui.
class SafeboxReceivedDetail extends StatelessWidget {
  const SafeboxReceivedDetail({super.key, required this.folder});
  final SafeboxFolder folder;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = folder.summary!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${safeboxContentLabel(l10n, folders: s.folders, files: s.files, music: s.isMusic)}'
          ' · ${formatBytes(s.plainBytes, l10n)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (folder.received != null) SafeboxReceivedFrom(origin: folder.received!),
      ],
    );
  }
}

/// « Ranger « Ma musique » dans Musique ? »
class SafeboxTidyCard extends StatelessWidget {
  const SafeboxTidyCard({super.key, required this.name, required this.onTidy, required this.onLeave});
  final String name;
  final VoidCallback onTidy;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeboxCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.safeboxTidyTitle(name), style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
          const SizedBox(height: 2),
          Text(l10n.safeboxTidyHint,
              style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
          AppSpacing.vGapMd,
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: onTidy,
                  child: Text(l10n.safeboxTidyDo),
                ),
              ),
              AppSpacing.hGapSm,
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: onLeave,
                  child: Text(l10n.safeboxTidyNot),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
