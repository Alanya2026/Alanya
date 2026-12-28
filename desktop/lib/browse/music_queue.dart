// La file d'attente et l'arrêt programmé sur ordinateur (maquette « RcPc » du
// 28/12/2026) : « Lire ensuite » et « Ajouter à la file », le panneau de la
// file au-dessus de la barre de lecture, et « Arrêter la musique plus tard ».

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../ui/common.dart';

/// Met les morceaux de [files] dans la file, et le dit. Rien en cours : la
/// lecture commence, la barre le montre.
Future<void> enqueueMusic(BuildContext context, List<SafeboxFile> files, {required bool next, String? title}) async {
  final lecteur = context.vault.music;
  final l = context.l;
  void dire(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s)));
  final n = files.where((f) => f.family == SafeboxFamily.audios && !f.lost).length;
  if (n == 0) return dire(l.musicNoSongs);
  if (lecteur.active) dire(next ? l.queueNextDone(n) : l.queueAddDone(n));
  await (next ? lecteur.playNext(files, title: title) : lecteur.addToQueue(files, title: title));
}

String _heure(BuildContext context, DateTime d) => TimeOfDay.fromDateTime(d).format(context);

/// L'horloge de la barre : arrêter la musique plus tard.
class SleepButton extends StatelessWidget {
  const SleepButton({super.key, required this.player, this.dense = false});
  final SafeboxMusicPlayer player;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final a = player.sleepAt;
    final actif = a != null || player.sleepAtTrackEnd;
    return PopupMenuButton<void Function()>(
      tooltip: a != null
          ? l.sleepOnAt(_heure(context, a))
          : actif
              ? l.sleepOnTrackEnd
              : l.sleepTitle,
      style: IconButton.styleFrom(
        backgroundColor: actif ? Palette.brand : Colors.transparent,
        visualDensity: dense ? VisualDensity.compact : null,
      ),
      icon: const Icon(Icons.bedtime_outlined, size: 22, color: Colors.white),
      onSelected: (f) => f(),
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: Text(a == null ? l.sleepTitle : l.sleepOnAt(_heure(context, a)),
              style: const TextStyle(fontSize: 13, color: Palette.muted)),
        ),
        for (final m in const [15, 30])
          PopupMenuItem(value: () => player.sleepIn(Duration(minutes: m)), child: Text(l.sleepMinutes(m))),
        PopupMenuItem(value: () => player.sleepIn(const Duration(hours: 1)), child: Text(l.sleepHour)),
        PopupMenuItem(
          value: player.sleepAfterTrack,
          child: Row(children: [
            Expanded(child: Text(l.sleepTrackEnd)),
            if (player.sleepAtTrackEnd) const Icon(Icons.check_rounded, size: 18, color: Palette.brandDark),
          ]),
        ),
        if (actif) PopupMenuItem(value: player.cancelSleep, child: Text(l.sleepOff)),
      ],
    );
  }
}

/// La file d'attente, en panneau au-dessus de la barre de lecture.
Future<void> showMusicQueue(BuildContext context) {
  final lecteur = context.vault.music;
  return showDialog<void>(
    context: context,
    barrierColor: Colors.transparent,
    builder: (context) => Align(
      alignment: Alignment.bottomRight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 84),
        child: Material(
          elevation: 12,
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 400,
            height: 460,
            child: ListenableBuilder(listenable: lecteur, builder: (context, _) => _File(player: lecteur)),
          ),
        ),
      ),
    ),
  );
}

class _File extends StatelessWidget {
  const _File({required this.player});
  final SafeboxMusicPlayer player;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final f = player.current;
    final suivants = player.upNext;
    // Le même morceau peut être deux fois dans la file.
    final vus = <int, int>{};
    final cles = [for (final s in suivants) ValueKey((s.id, vus[s.id] = (vus[s.id] ?? 0) + 1))];
    Widget nom(SafeboxFile f, {Color? couleur}) {
      final artiste = safeboxTrackArtist(f);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(safeboxTrackTitle(f),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: couleur)),
        if (artiste != null)
          Text(artiste,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Palette.muted)),
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
        child: Row(children: [
          Expanded(child: Text(l.queueTitle, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          IconButton(tooltip: l.close, icon: const Icon(Icons.close_rounded, size: 20), onPressed: () => Navigator.pop(context)),
        ]),
      ),
      if (f != null)
        Container(
          color: Palette.brandContainer,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(children: [
            const Icon(Icons.equalizer_rounded, size: 20, color: Palette.brandDark),
            const SizedBox(width: 12),
            Expanded(child: nom(f, couleur: Palette.brandDark)),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(suivants.isEmpty ? l.queueEmpty : l.queueCount(suivants.length),
            style: const TextStyle(fontSize: 13, color: Palette.muted)),
      ),
      Expanded(
        child: ReorderableListView.builder(
          buildDefaultDragHandles: false,
          padding: const EdgeInsets.only(bottom: 8),
          itemCount: suivants.length,
          onReorderItem: player.moveUpNext,
          itemBuilder: (context, i) => InkWell(
            key: cles[i],
            onTap: () => unawaited(player.playUpNext(i)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
              child: Row(children: [
                Expanded(child: nom(suivants[i])),
                IconButton(
                  tooltip: l.queueRemove,
                  icon: const Icon(Icons.close_rounded, size: 18, color: Palette.muted),
                  onPressed: () => player.removeUpNext(i),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: Tooltip(
                    message: l.queueReorder,
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle_rounded, size: 20, color: Palette.muted)),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}
