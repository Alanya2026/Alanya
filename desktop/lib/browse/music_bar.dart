// La musique du coffre sur ordinateur (lot 4) : la barre de lecture en bas
// de la fenêtre (titre, artiste, commandes, position), visible tant qu'une
// file est en cours, et l'en-tête d'un dossier Musique (Tout lire,
// Aléatoire, la phrase et « Ajouter des chansons »).

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/vault.dart';
import '../ui/common.dart';
import '../ui/style.dart';
import 'music_queue.dart';

String _horloge(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// La barre de lecture, sous le contenu de la fenêtre.
class MusicBar extends StatefulWidget {
  const MusicBar({super.key});

  @override
  State<MusicBar> createState() => _MusicBarState();
}

class _MusicBarState extends State<MusicBar> {
  /// Le volume d'avant « Couper le son ».
  double _avantMuet = 1;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_touche);
  }

  Vault? _coffre;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = context.vault;
    if (identical(v, _coffre)) return;
    _oublier();
    _coffre = v..addListener(_reprendre);
    safeboxUnlock.addListener(_reprendre);
    _reprendre();
  }

  void _oublier() {
    _coffre?.removeListener(_reprendre);
    safeboxUnlock.removeListener(_reprendre);
  }

  /// La musique d'avant revient, en pause, une fois le coffre ouvert : ses
  /// titres ne se montrent pas avant le code.
  void _reprendre() {
    final o = _coffre?.overview;
    if (o == null || (o.pinEnabled && !safeboxUnlock.valid)) return;
    _oublier();
    unawaited(_coffre!.restoreMusic());
  }

  @override
  void dispose() {
    _oublier();
    HardwareKeyboard.instance.removeHandler(_touche);
    super.dispose();
  }

  /// La barre d'espace : lecture ou pause, sauf quand on écrit, qu'un bouton
  /// est choisi au clavier, ou qu'une fenêtre est ouverte par-dessus.
  bool _touche(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.space || !mounted) return false;
    final lecteur = context.vault.music;
    if (!lecteur.active || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final ici = FocusManager.instance.primaryFocus?.context;
    if (ici != null &&
        (ici.widget is EditableText ||
            ici.findAncestorWidgetOfExactType<EditableText>() != null ||
            Actions.maybeFind<ActivateIntent>(ici) != null)) {
      return false;
    }
    unawaited(lecteur.togglePlay());
    return true;
  }

  void _muet() {
    final vault = context.vault;
    final v = vault.music.volume;
    if (v > 0) _avantMuet = v;
    unawaited(vault.setMusicVolume(v > 0 ? 0 : _avantMuet));
  }

  /// Sous le titre : ce qui se passe, sinon l'artiste.
  String _sousTitre(SafeboxMusicPlayer lecteur, SafeboxFile f) {
    final l = context.l;
    if (lecteur.loading) {
      final p = context.vault.downloads.progressOf(f.id);
      return p == null ? l.musicPreparing : l.musicPreparingPercent((p * 100).floor().clamp(0, 100));
    }
    final saute = lecteur.skipped;
    return switch (lecteur.failure) {
      SafeboxPlayFailure.network => l.musicErrorNetwork,
      SafeboxPlayFailure.limit => l.musicErrorLimit,
      SafeboxPlayFailure.track => l.musicError,
      SafeboxPlayFailure.other => l.musicErrorOther,
      null when saute != null => l.musicSkipped(safeboxTrackTitle(saute)),
      null => safeboxTrackArtist(f) ?? lecteur.queueTitle ?? l.rootMusic,
    };
  }

  @override
  Widget build(BuildContext context) {
    final lecteur = context.vault.music;
    return ListenableBuilder(
      listenable: Listenable.merge([lecteur, context.vault.downloads]),
      builder: (context, _) {
        final f = lecteur.current;
        if (f == null) return const SizedBox.shrink();
        final l = context.l;
        final duree = lecteur.duration ?? Duration.zero;
        final position = duree > Duration.zero && lecteur.position > duree ? duree : lecteur.position;
        const blanc = Colors.white;
        // Fenêtre étroite : tout se serre, aucun bouton ne disparaît.
        var serre = false;
        Widget bouton(String aide, IconData icone, VoidCallback? appui, {bool actif = false, double taille = 22}) => IconButton(
              visualDensity: serre ? VisualDensity.compact : null,
              tooltip: aide,
              onPressed: appui,
              isSelected: actif,
              style: IconButton.styleFrom(backgroundColor: actif ? Palette.brand : Colors.transparent),
              icon: Icon(icone, size: taille, color: actif || appui != null ? blanc : kHeroMuted),
            );
        return Material(
          color: const Color(0xFF1A237E),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
            child: LayoutBuilder(builder: (context, place) {
              serre = place.maxWidth < 860;
              return Row(children: [
              if (!serre) ...[
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: const Color(0xFF7986CB), borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.music_note_rounded, color: blanc),
                ),
                const SizedBox(width: 12),
              ],
              SizedBox(
                width: serre ? 130 : 240,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(safeboxTrackTitle(f),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: blanc)),
                  Text(
                    _sousTitre(lecteur, f),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: kHeroMuted),
                  ),
                ]),
              ),
              const SizedBox(width: 12),
              bouton(l.musicShuffle, Icons.shuffle_rounded, lecteur.toggleShuffle, actif: lecteur.shuffle),
              bouton(l.musicPrevious, Icons.skip_previous_rounded, lecteur.previous, taille: 28),
              IconButton.filled(
                tooltip: lecteur.playing ? l.musicPause : l.musicPlay,
                style: IconButton.styleFrom(backgroundColor: blanc, foregroundColor: const Color(0xFF1A237E)),
                onPressed: lecteur.loading ? null : lecteur.togglePlay,
                icon: lecteur.loading
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                    : Icon(lecteur.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 28),
              ),
              bouton(l.musicNext, Icons.skip_next_rounded, lecteur.next, taille: 28),
              bouton(l.musicRepeat, Icons.repeat_rounded, lecteur.toggleRepeat, actif: lecteur.repeat),
              const SizedBox(width: 12),
              Text(_horloge(position), style: const TextStyle(fontSize: 12, color: kHeroMuted)),
              Expanded(
                child: Semantics(
                  label: l.musicPosition,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: blanc,
                      inactiveTrackColor: Palette.brand,
                      thumbColor: blanc,
                      overlayColor: blanc.withValues(alpha: 0.12),
                    ),
                    child: Slider(
                      value: duree.inMilliseconds == 0 ? 0 : position.inMilliseconds.toDouble(),
                      max: duree.inMilliseconds == 0 ? 1 : duree.inMilliseconds.toDouble(),
                      onChanged: duree.inMilliseconds == 0 ? null : (v) => lecteur.seek(Duration(milliseconds: v.round())),
                    ),
                  ),
                ),
              ),
              Text(_horloge(duree), style: const TextStyle(fontSize: 12, color: kHeroMuted)),
              const SizedBox(width: 8),
              bouton(
                lecteur.volume > 0 ? l.musicMute : l.musicUnmute,
                lecteur.volume > 0 ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                _muet,
              ),
              // Fenêtre étroite : le bouton seul, la position garde sa place.
              if (place.maxWidth >= 1000)
                SizedBox(
                  width: 110,
                  child: Semantics(
                    label: l.musicVolume,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: blanc,
                        inactiveTrackColor: Palette.brand,
                        thumbColor: blanc,
                        overlayColor: blanc.withValues(alpha: 0.12),
                      ),
                      child: Slider(
                        value: lecteur.volume,
                        onChanged: lecteur.setVolume,
                        onChangeEnd: context.vault.setMusicVolume,
                      ),
                    ),
                  ),
                ),
              SleepButton(player: lecteur, dense: serre),
              bouton(l.queueTitle, Icons.queue_music_rounded, () => showMusicQueue(context)),
              bouton(l.musicStop, Icons.close_rounded, lecteur.stop),
              ]);
            }),
          ),
        );
      },
    );
  }
}

/// L'en-tête d'un dossier Musique ou d'une liste de lecture.
class MusicHeader extends StatelessWidget {
  const MusicHeader({super.key, required this.onPlayAll, required this.onShuffle, required this.onAdd, this.showHint = true, this.busy = false});

  final VoidCallback onPlayAll;
  final VoidCallback onShuffle;
  final VoidCallback onAdd;
  final bool showHint;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 16, 32, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 10, runSpacing: 10, children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
            onPressed: busy ? null : onPlayAll,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(l.musicPlayAll),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
            onPressed: busy ? null : onShuffle,
            icon: const Icon(Icons.shuffle_rounded),
            label: Text(l.musicShuffle),
          ),
        ]),
        if (showHint) ...[
          const SizedBox(height: 16),
          SCard(
            padding: const EdgeInsets.all(20),
            child: Row(children: [
              Expanded(child: Text(l.musicHint, style: const TextStyle(fontSize: 14, color: Palette.muted, height: 1.4))),
              const SizedBox(width: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
                onPressed: onAdd,
                icon: const Icon(Icons.add, size: 18),
                label: Text(l.musicAddSongs),
              ),
            ]),
          ),
        ],
      ]),
    );
  }
}
