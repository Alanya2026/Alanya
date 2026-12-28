//  La musique du coffre (lot 4, maquettes « Dossier Musique » et « Lecteur de
//  musique » du 22/12/2026) : l'en-tête d'un dossier Musique (Tout lire,
//  Aléatoire, la phrase et « Ajouter des chansons »), les cartes des listes de
//  lecture, le mini-lecteur en bas des écrans du coffre, et le lecteur
//  plein écran.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';
import 'safebox_style.dart';

/// « 1:38 ».
String safeboxClock(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// L'en-tête d'un dossier Musique ou d'une liste : Tout lire, Aléatoire, et
/// (à la racine) la phrase qui dit comment ça marche, avec « Ajouter des
/// chansons ».
class SafeboxMusicHeader extends StatelessWidget {
  const SafeboxMusicHeader({
    super.key,
    required this.onPlayAll,
    required this.onShuffle,
    this.onAdd,
    this.showHint = true,
    this.busy = false,
  });

  final VoidCallback onPlayAll;
  final VoidCallback onShuffle;
  final VoidCallback? onAdd;
  final bool showHint;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48), shape: const StadiumBorder()),
                  onPressed: busy ? null : onPlayAll,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(l10n.safeboxMusicPlayAll),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), shape: const StadiumBorder()),
                  onPressed: busy ? null : onShuffle,
                  icon: const Icon(Icons.shuffle_rounded),
                  label: Text(l10n.safeboxMusicShuffle),
                ),
              ),
            ],
          ),
        ),
        if (showHint)
          SafeboxCard(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.safeboxMusicHint,
                    style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant, height: 1.4)),
                AppSpacing.vGapMd,
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), shape: const StadiumBorder()),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(l10n.safeboxMusicAddSongs),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Une liste de lecture (un sous-dossier de Musique) : une carte, et son
/// bouton « Lire ».
class SafeboxPlaylistCard extends StatelessWidget {
  const SafeboxPlaylistCard({
    super.key,
    required this.name,
    required this.onOpen,
    required this.onPlay,
    this.onMenu,
    this.detail,
    this.selected = false,
    this.onLongPress,
  });

  final String name;
  final VoidCallback onOpen;
  final VoidCallback onPlay;

  /// Null : pas de menu (une liste reçue, pas encore à soi).
  final VoidCallback? onMenu;

  /// Sous le nom : « 12 morceaux ».
  final String? detail;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Material(
      color: selected ? context.semantic.brandContainer : context.colors.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      elevation: 0.5,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: AppColors.safeboxMusicContainer, borderRadius: BorderRadius.circular(12)),
                  child: const Center(child: Icon(Icons.music_note_rounded, size: 36, color: AppColors.safeboxMusic)),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
                        if (detail != null)
                          Text(detail!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.safeboxMusicPlayPlaylist(name),
                    onPressed: onPlay,
                    style: IconButton.styleFrom(backgroundColor: context.semantic.brandContainer),
                    icon: Icon(Icons.play_arrow_rounded, color: context.colors.primary),
                  ),
                  if (onMenu != null) SizedBox(
                    width: 32,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                      onPressed: onMenu,
                      icon: const Icon(Icons.more_vert, size: 20),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// La carte « Nouvelle liste », en pointillés à la maquette (ici un contour).
class SafeboxNewPlaylistCard extends StatelessWidget {
  const SafeboxNewPlaylistCard({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          side: BorderSide(color: context.colors.outlineVariant, width: 2),
          padding: EdgeInsets.zero,
        ),
        onPressed: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.add),
            const SizedBox(height: 8),
            Text(context.l10n.safeboxMusicNewPlaylist),
          ],
        ),
      );
}

/// Ce qui se passe dans le lecteur (préparation, échec, morceau passé), ou null.
String? safeboxMusicStatus(AppLocalizations l10n, SafeboxMusicPlayer lecteur) {
  if (lecteur.loading) return l10n.safeboxMusicPreparing;
  final saute = lecteur.skipped;
  return switch (lecteur.failure) {
    SafeboxPlayFailure.network => l10n.safeboxMusicErrorNetwork,
    SafeboxPlayFailure.limit => l10n.safeboxMusicErrorLimit,
    SafeboxPlayFailure.track => l10n.safeboxMusicError,
    SafeboxPlayFailure.other => l10n.safeboxMusicErrorOther,
    null when saute != null => l10n.safeboxMusicSkipped(safeboxTrackTitle(saute)),
    null => null,
  };
}

/// Le mini-lecteur, en bas des écrans du coffre tant qu'une file est en
/// cours : pochette, titre, artiste, pause et suivant ; un appui ouvre le
/// lecteur.
class SafeboxMiniPlayer extends StatelessWidget {
  const SafeboxMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final lecteur = context.read<SafeboxController>().music;
    return ListenableBuilder(
      listenable: lecteur,
      builder: (context, _) {
        final f = lecteur.current;
        if (f == null) return const SizedBox.shrink();
        final l10n = context.l10n;
        final duree = lecteur.duration;
        final avance = duree == null || duree.inMilliseconds == 0
            ? 0.0
            : (lecteur.position.inMilliseconds / duree.inMilliseconds).clamp(0.0, 1.0);
        final sousTitre = safeboxMusicStatus(l10n, lecteur) ?? safeboxTrackArtist(f);
        return Material(
          color: const Color(0xFF1A237E),
          child: SafeArea(
            top: false,
            child: InkWell(
              onTap: () => showSafeboxMusicPlayer(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                    value: lecteur.loading ? null : avance,
                    minHeight: 3,
                    backgroundColor: const Color(0xFF3F51B5),
                    color: Colors.white,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 8, AppSpacing.sm, 8),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(color: const Color(0xFF7986CB), borderRadius: BorderRadius.circular(10)),
                          child: const Icon(Icons.music_note_rounded, color: Colors.white),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(safeboxTrackTitle(f),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w500)),
                              if (sousTitre != null)
                                Text(sousTitre,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.bodySmall?.copyWith(color: kSafeboxHeroMuted)),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: lecteur.playing ? l10n.safeboxMusicPause : l10n.safeboxMusicPlay,
                          onPressed: lecteur.loading ? null : lecteur.togglePlay,
                          color: Colors.white,
                          icon: Icon(lecteur.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 28),
                        ),
                        IconButton(
                          tooltip: l10n.safeboxMusicNext,
                          onPressed: lecteur.next,
                          color: Colors.white,
                          icon: const Icon(Icons.skip_next_rounded, size: 28),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

Future<void> showSafeboxMusicPlayer(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => const SafeboxMusicPlayerScreen()));

/// Le lecteur plein écran : pochette, titre, position, commandes, « À
/// suivre ».
class SafeboxMusicPlayerScreen extends StatelessWidget {
  const SafeboxMusicPlayerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final lecteur = context.read<SafeboxController>().music;
    const fond = Color(0xFF1A237E);
    const blanc = Colors.white;
    return ListenableBuilder(
      listenable: lecteur,
      builder: (context, _) {
        final l10n = context.l10n;
        final f = lecteur.current;
        final duree = lecteur.duration ?? Duration.zero;
        final position = lecteur.position > duree && duree > Duration.zero ? duree : lecteur.position;
        final artiste = f == null ? null : safeboxTrackArtist(f);
        final suivants = lecteur.upNext.take(5).toList();
        return Scaffold(
          backgroundColor: fond,
          appBar: AppBar(
            backgroundColor: fond,
            foregroundColor: blanc,
            surfaceTintColor: Colors.transparent,
            leading: IconButton(
              tooltip: l10n.safeboxMusicClose,
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
              onPressed: () => Navigator.pop(context),
            ),
            centerTitle: true,
            title: Column(
              children: [
                Text(l10n.safeboxMusicPlaylist, style: context.text.labelSmall?.copyWith(color: kSafeboxHeroMuted)),
                Text(lecteur.queueTitle ?? l10n.safeboxRootMusic,
                    style: context.text.titleSmall?.copyWith(color: blanc, fontWeight: FontWeight.w500)),
              ],
            ),
            actions: [
              IconButton(
                tooltip: l10n.safeboxMusicStop,
                icon: const Icon(Icons.stop_circle_outlined),
                onPressed: () async {
                  await lecteur.stop();
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
          body: f == null
              ? const SizedBox.shrink()
              : ListView(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.xxl, AppSpacing.sm, AppSpacing.xxl, AppSpacing.xxl),
                  children: [
                    Center(
                      child: Container(
                        width: 280,
                        height: 280,
                        decoration: BoxDecoration(color: const Color(0xFF3F51B5), borderRadius: BorderRadius.circular(24)),
                        child: const Icon(Icons.music_note_rounded, size: 96, color: kSafeboxHeroMuted),
                      ),
                    ),
                    AppSpacing.vGapXl,
                    Text(safeboxTrackTitle(f),
                        style: context.text.headlineSmall?.copyWith(color: blanc, fontWeight: FontWeight.w700)),
                    if (artiste != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(artiste, style: context.text.bodyLarge?.copyWith(color: kSafeboxHeroMuted)),
                      ),
                    AppSpacing.vGapMd,
                    Semantics(
                      label: l10n.safeboxMusicPosition,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: blanc,
                          inactiveTrackColor: const Color(0xFF3F51B5),
                          thumbColor: blanc,
                          overlayColor: blanc.withValues(alpha: 0.12),
                        ),
                        child: Slider(
                          value: duree.inMilliseconds == 0 ? 0 : position.inMilliseconds.toDouble(),
                          max: duree.inMilliseconds == 0 ? 1 : duree.inMilliseconds.toDouble(),
                          onChanged: duree.inMilliseconds == 0
                              ? null
                              : (v) => lecteur.seek(Duration(milliseconds: v.round())),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(safeboxClock(position), style: context.text.labelSmall?.copyWith(color: kSafeboxHeroMuted)),
                          Text(safeboxClock(duree), style: context.text.labelSmall?.copyWith(color: kSafeboxHeroMuted)),
                        ],
                      ),
                    ),
                    AppSpacing.vGapMd,
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          tooltip: l10n.safeboxMusicShuffle,
                          isSelected: lecteur.shuffle,
                          onPressed: lecteur.toggleShuffle,
                          style: IconButton.styleFrom(
                            backgroundColor: lecteur.shuffle ? const Color(0xFF3F51B5) : Colors.transparent,
                          ),
                          icon: Icon(Icons.shuffle_rounded, color: lecteur.shuffle ? blanc : kSafeboxHeroMuted),
                        ),
                        IconButton(
                          tooltip: l10n.safeboxMusicPrevious,
                          onPressed: lecteur.previous,
                          iconSize: 36,
                          icon: const Icon(Icons.skip_previous_rounded, color: blanc),
                        ),
                        SizedBox(
                          width: 76,
                          height: 76,
                          child: IconButton.filled(
                            tooltip: lecteur.playing ? l10n.safeboxMusicPause : l10n.safeboxMusicPlay,
                            style: IconButton.styleFrom(backgroundColor: blanc, foregroundColor: fond),
                            onPressed: lecteur.loading ? null : lecteur.togglePlay,
                            icon: lecteur.loading
                                ? const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3))
                                : Icon(lecteur.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 40),
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.safeboxMusicNext,
                          onPressed: lecteur.next,
                          iconSize: 36,
                          icon: const Icon(Icons.skip_next_rounded, color: blanc),
                        ),
                        IconButton(
                          tooltip: l10n.safeboxMusicRepeat,
                          isSelected: lecteur.repeat,
                          onPressed: lecteur.toggleRepeat,
                          style: IconButton.styleFrom(
                            backgroundColor: lecteur.repeat ? const Color(0xFF3F51B5) : Colors.transparent,
                          ),
                          icon: Icon(Icons.repeat_rounded, color: lecteur.repeat ? blanc : kSafeboxHeroMuted),
                        ),
                      ],
                    ),
                    AppSpacing.vGapLg,
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(color: blanc.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14)),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(lecteur.error != null || lecteur.skipped != null ? Icons.error_outline : Icons.smartphone_rounded,
                              size: 18, color: kSafeboxHeroMuted),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              (lecteur.loading ? null : safeboxMusicStatus(l10n, lecteur)) ?? l10n.safeboxMusicKeptOnPhone,
                              style: context.text.bodySmall?.copyWith(color: kSafeboxHeroMuted, height: 1.4),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (suivants.isNotEmpty) ...[
                      AppSpacing.vGapLg,
                      Text(l10n.safeboxMusicUpNext, style: context.text.titleSmall?.copyWith(color: kSafeboxHeroMuted)),
                      for (final s in suivants)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(color: const Color(0xFF3F51B5), borderRadius: BorderRadius.circular(8)),
                                child: const Icon(Icons.music_note_rounded, size: 20, color: kSafeboxHeroMuted),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(safeboxTrackTitle(s),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.text.titleSmall?.copyWith(color: blanc)),
                                    if (safeboxTrackArtist(s) case final a?)
                                      Text(a, style: context.text.bodySmall?.copyWith(color: kSafeboxHeroMuted)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}

/// La barre du bas des écrans du coffre : le mini-lecteur tant qu'une file
/// est en cours, au-dessus de [other] (la barre de sélection), s'il y en a une.
class SafeboxBottomBar extends StatelessWidget {
  const SafeboxBottomBar({super.key, this.other});
  final Widget? other;

  @override
  Widget build(BuildContext context) {
    final lecteur = context.read<SafeboxController>().music;
    return ListenableBuilder(
      listenable: lecteur,
      builder: (context, _) {
        if (!lecteur.active) return other ?? const SizedBox.shrink();
        if (other == null) return const SafeboxMiniPlayer();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // La marge du bas de l'écran revient à [other].
            MediaQuery.removePadding(context: context, removeBottom: true, child: const SafeboxMiniPlayer()),
            other!,
          ],
        );
      },
    );
  }
}
