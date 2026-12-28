//  La file d'attente et l'arrêt programmé (maquette « RcLecteur » du
//  28/12/2026) : « Lire ensuite » et « Ajouter à la file » dans les menus, « À
//  suivre » à réordonner dans le lecteur, et le menu du lecteur (garder ce
//  morceau, arrêter la musique plus tard ou tout de suite).

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/common/app_bottom_sheet.dart';
import 'safebox_keep_sheet.dart';
import 'safebox_style.dart';
import 'safebox_widgets.dart';

/// Ce que rendent les lignes de [safeboxQueueTiles].
const kSafeboxQueueNext = 'ensuite';
const kSafeboxQueueAdd = 'file';

/// « Lire ensuite » et « Ajouter à la file », dans un menu du bas.
List<Widget> safeboxQueueTiles(BuildContext context) => [
      ListTile(
        leading: const Icon(Icons.playlist_play_rounded),
        title: Text(context.l10n.safeboxQueueNext),
        onTap: () => Navigator.pop(context, kSafeboxQueueNext),
      ),
      ListTile(
        leading: const Icon(Icons.playlist_add_rounded),
        title: Text(context.l10n.safeboxQueueAdd),
        onTap: () => Navigator.pop(context, kSafeboxQueueAdd),
      ),
    ];

/// Met les morceaux de [files] dans la file, et le dit. Rien en cours : la
/// lecture commence, le mini-lecteur le montre.
Future<void> safeboxEnqueue(BuildContext context, List<SafeboxFile> files, {required bool next, String? title}) async {
  final lecteur = context.read<SafeboxController>().music;
  final l10n = context.l10n;
  final n = files.where((f) => f.family == SafeboxFamily.audios && !f.lost).length;
  if (n == 0) return safeboxSnack(context, l10n.safeboxMusicNoSongs);
  final enCours = lecteur.active;
  final fait = next ? lecteur.playNext(files, title: title) : lecteur.addToQueue(files, title: title);
  if (enCours) safeboxSnack(context, next ? l10n.safeboxQueueNextDone(n) : l10n.safeboxQueueAddDone(n));
  await fait;
}

String _heure(BuildContext context, DateTime d) => TimeOfDay.fromDateTime(d).format(context);

/// « La musique s'arrêtera à 22:45 », ou null.
String? safeboxSleepLabel(BuildContext context, SafeboxMusicPlayer lecteur) {
  final l10n = context.l10n;
  final a = lecteur.sleepAt;
  if (a != null) return l10n.safeboxSleepOnAt(_heure(context, a));
  return lecteur.sleepAtTrackEnd ? l10n.safeboxSleepOnTrackEnd : null;
}

/// « À suivre », dans le lecteur : un appui joue le morceau, la poignée change
/// l'ordre, la croix le retire de la file.
class SafeboxUpNext extends StatelessWidget {
  const SafeboxUpNext({super.key, required this.player});
  final SafeboxMusicPlayer player;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final suivants = player.upNext;
    if (suivants.isEmpty) return const SliverToBoxAdapter(child: SizedBox.shrink());
    // Le même morceau peut être deux fois dans la file.
    final vus = <int, int>{};
    final cles = [for (final f in suivants) ValueKey((f.id, vus[f.id] = (vus[f.id] ?? 0) + 1))];
    return SliverMainAxisGroup(slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xxl, AppSpacing.lg, AppSpacing.xxl, AppSpacing.xs),
        sliver: SliverToBoxAdapter(
          child: Text('${l10n.safeboxMusicUpNext} · ${l10n.safeboxSongsCount(suivants.length)}',
              style: context.text.titleSmall?.copyWith(color: kSafeboxHeroMuted)),
        ),
      ),
      SliverReorderableList(
        itemCount: suivants.length,
        onReorderItem: player.moveUpNext,
        itemBuilder: (context, i) {
          final f = suivants[i];
          final artiste = safeboxTrackArtist(f);
          return Material(
            key: cles[i],
            color: const Color(0xFF1A237E),
            child: ListTile(
              contentPadding: const EdgeInsets.only(left: AppSpacing.xxl, right: AppSpacing.sm),
              onTap: () => unawaited(player.playUpNext(i)),
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: const Color(0xFF3F51B5), borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.music_note_rounded, size: 20, color: kSafeboxHeroMuted),
              ),
              title: Text(safeboxTrackTitle(f),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleSmall?.copyWith(color: Colors.white)),
              subtitle: artiste == null
                  ? null
                  : Text(artiste,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall?.copyWith(color: kSafeboxHeroMuted)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: l10n.safeboxQueueRemove,
                  color: kSafeboxHeroMuted,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => player.removeUpNext(i),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: Semantics(
                    label: l10n.safeboxQueueReorder,
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(Icons.drag_handle_rounded, color: kSafeboxHeroMuted),
                    ),
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    ]);
  }
}

/// Le menu du lecteur : garder un morceau reçu, arrêter la musique plus tard,
/// ou tout de suite.
Future<void> showSafeboxPlayerMenu(BuildContext context) async {
  final c = context.read<SafeboxController>();
  final lecteur = c.music;
  final f = lecteur.current;
  if (f == null) return;
  // Un morceau reçu, pas encore gardé, que l'expéditeur laisse garder.
  final recu = c.receivedItem(f.id);
  SafeboxShareInfo? envoi;
  if (recu != null && recu.savedFileId == null) {
    try {
      envoi = await c.shareInfo(recu.shareId);
    } catch (_) {
      // Sans réseau : le reste du menu sert quand même.
    }
  }
  if (!context.mounted) return;
  final action = await showAppBottomSheet<String>(
    context: context,
    builder: (_) => _MenuLecteur(
      player: lecteur,
      canKeep: envoi != null && envoi.available && !envoi.savingBlocked,
    ),
  );
  if (!context.mounted) return;
  switch (action) {
    case 'garder':
      try {
        await safeboxKeepShareFile(context, recu!.shareId, itemId: recu.id);
      } catch (e) {
        if (context.mounted) safeboxShowError(context, e);
      }
    case 'fermer':
      await lecteur.stop();
      if (context.mounted) Navigator.pop(context);
  }
}

class _MenuLecteur extends StatelessWidget {
  const _MenuLecteur({required this.player, required this.canKeep});
  final SafeboxMusicPlayer player;
  final bool canKeep;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final f = player.current;
        if (f == null) return const SizedBox.shrink();
        final a = player.sleepAt;
        final aucun = a == null && !player.sleepAtTrackEnd;
        Widget choix(String texte, VoidCallback appui, {bool choisi = false}) => ChoiceChip(
              label: Text(texte),
              selected: choisi,
              onSelected: (_) => appui(),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  title: Text(safeboxTrackTitle(f),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                  subtitle: Text([?safeboxTrackArtist(f), ?f.meta?.durationLabel].join(' · ')),
                ),
                const Divider(height: 1),
                if (canKeep)
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: Text(l10n.safeboxMusicKeepTrack),
                    onTap: () => Navigator.pop(context, 'garder'),
                  ),
                ListTile(
                  leading: const Icon(Icons.bedtime_outlined),
                  title: Text(l10n.safeboxSleepTitle),
                  trailing: a == null ? null : Text(l10n.safeboxSleepAt(_heure(context, a)), style: context.text.bodySmall),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
                  child: Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.xs, children: [
                    for (final m in const [15, 30]) choix(l10n.safeboxSleepMinutes(m), () => player.sleepIn(Duration(minutes: m))),
                    choix(l10n.safeboxSleepHour, () => player.sleepIn(const Duration(hours: 1))),
                    choix(l10n.safeboxSleepTrackEnd, player.sleepAfterTrack, choisi: player.sleepAtTrackEnd),
                    choix(l10n.safeboxSleepOff, player.cancelSleep, choisi: aucun),
                  ]),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.stop_circle_outlined),
                  title: Text(l10n.safeboxMusicStop),
                  onTap: () => Navigator.pop(context, 'fermer'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
