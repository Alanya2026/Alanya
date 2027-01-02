// Reçus sur PC (maquette « RcPc » du 28/12/2026) : les envois pas encore
// gardés (Écouter ou Voir, Garder) et la fenêtre « Garder dans mon coffre »,
// tout ou une partie. Ce qui est gardé est montré par folder_view.dart.

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../ui/common.dart';
import '../ui/style.dart';
import '../viewer/viewer_screen.dart';
import 'actions.dart';
import 'thumbnail.dart';

/// Que de l'audio.
bool onlyMusic(Map<SafeboxFamily, int> families) => families.length == 1 && families.containsKey(SafeboxFamily.audios);

/// « 2 listes · 21 morceaux », « 3 dossiers · 40 fichiers ».
String contentLabel(BuildContext context, {required int folders, required int files, required bool music}) {
  final l = context.l;
  return [
    if (folders > 0) music ? l.playlistsCount(folders) : l.foldersCount(folders),
    music ? l.songsCount(files) : l.fileCount(files),
  ].join(' · ');
}

/// « Reçu de Paul, le 28 déc. 2026 ».
String receivedFrom(BuildContext context, SafeboxShareSender? sender, DateTime? date) {
  final l = context.l;
  final locale = Localizations.localeOf(context).toLanguageTag();
  return l.receivedFromOn(sender?.name ?? l.receivedUnknown, date == null ? '…' : DateFormat.yMMMd(locale).format(date));
}

/// Un titre de section et sa phrase d'explication.
class ReceivedTitle extends StatelessWidget {
  const ReceivedTitle({super.key, required this.text, required this.hint});
  final String text;
  final String hint;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500)),
        const SizedBox(height: 2),
        Text(hint, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
      ]);
}

/// « Pas encore gardés ».
class PendingShares extends StatefulWidget {
  const PendingShares({super.key, required this.receivedId, required this.version, required this.onKept});

  /// Le dossier Reçus : ce qui y arrive relit la liste.
  final int receivedId;

  /// Change quand l'inscrit demande une actualisation.
  final int version;
  final VoidCallback onKept;

  @override
  State<PendingShares> createState() => _PendingSharesState();
}

class _PendingSharesState extends State<PendingShares> {
  /// Au départ : ce qui est déjà gardé reste visible sans défiler.
  static const _montres = 4;

  final List<SafeboxShareInfo> _envois = [];
  int? _suite;
  bool _lu = false;
  bool _tout = false;
  bool _occupeSuite = false;
  int? _occupe;
  Object? _erreur;
  StreamSubscription<int>? _changements;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _changements ??= context.vault.folderChanges.listen((id) {
      if (id == widget.receivedId) unawaited(_charger());
    });
    if (!_lu && _erreur == null) unawaited(_charger());
  }

  @override
  void didUpdateWidget(PendingShares old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) unawaited(_charger());
  }

  @override
  void dispose() {
    unawaited(_changements?.cancel());
    super.dispose();
  }

  Future<void> _charger() async {
    try {
      final p = await context.vault.api.fetchReceivedSafeboxShares(pending: true);
      if (!mounted) return;
      setState(() {
        _envois
          ..clear()
          ..addAll(p.shares);
        _suite = p.nextCursor;
        _lu = true;
        _erreur = null;
      });
    } catch (e) {
      if (mounted) setState(() => _erreur = e);
    }
  }

  Future<void> _charge() async {
    setState(() => _occupeSuite = true);
    try {
      final p = await context.vault.api.fetchReceivedSafeboxShares(pending: true, cursor: _suite);
      if (!mounted) return;
      setState(() {
        _envois.addAll(p.shares);
        _suite = p.nextCursor;
      });
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _occupeSuite = false);
    }
  }

  /// Écouter ou voir, sans garder.
  Future<void> _ouvrir(SafeboxShareInfo s, {required bool musique}) async {
    final vault = context.vault;
    setState(() => _occupe = s.id);
    try {
      final fichiers = [
        for (final e in await vault.shareItems(s.id))
          if (e.available && !e.lost) e.asFile(),
      ];
      if (!mounted || fichiers.isEmpty) return;
      if (musique) {
        await vault.music.playQueue(fichiers, title: s.name);
      } else {
        unawaited(openViewer(context, fichiers, 0));
      }
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _occupe = null);
    }
  }

  Future<void> _garder(SafeboxShareInfo s) async {
    setState(() => _occupe = s.id);
    try {
      if (await keepShare(context, s)) widget.onKept();
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _occupe = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final visibles = _tout ? _envois : _envois.take(_montres).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ReceivedTitle(text: l.receivedPending, hint: l.receivedPendingHint),
      if (_erreur != null && !_lu)
        Row(children: [
          Expanded(child: Text(errorText(context, _erreur))),
          TextButton(onPressed: _charger, child: Text(l.retry)),
        ])
      else if (!_lu)
        const LinearProgressIndicator(minHeight: 2)
      else if (_envois.isEmpty)
        Text(l.receivedPendingEmpty, style: const TextStyle(color: Palette.muted)),
      for (final s in visibles)
        _Envoi(
          key: ValueKey(s.id),
          share: s,
          busy: _occupe == s.id,
          onOpen: (musique) => _ouvrir(s, musique: musique),
          onKeep: () => _garder(s),
        ),
      if (!_tout && _envois.length > _montres)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: () => setState(() => _tout = true), child: Text(l.receivedShowAll)),
        )
      else if (_suite != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: _occupeSuite ? null : _charge, child: Text(l.receivedShowMore)),
        ),
    ]);
  }
}

class _Envoi extends StatelessWidget {
  const _Envoi({super.key, required this.share, required this.busy, required this.onOpen, required this.onKeep});
  final SafeboxShareInfo share;
  final bool busy;
  final void Function(bool musique) onOpen;
  final VoidCallback onKeep;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final s = share;
    final familles = s.isBatch ? s.families : {s.family: 1};
    final musique = onlyMusic(familles);
    // « Empêcher l'enregistrement » protège les photos et les vidéos : le PC ne
    // bloque pas les captures d'écran, elles s'ouvrent sur le téléphone.
    final telephone = s.savingBlocked &&
        (familles.containsKey(SafeboxFamily.photos) || familles.containsKey(SafeboxFamily.videos));
    final couverture = s.cover.firstOrNull;
    final petit = Theme.of(context).textTheme.bodySmall;
    final taille = formatBytes(context, s.plainBytes);
    final note = !s.available
        ? l.receivedUnavailable
        : telephone
            ? l.receivedOnPhone
            : s.savingBlocked
                ? l.receivedNoSave
                : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          SizedBox(
            width: 48,
            height: 48,
            child: couverture != null && s.available && !telephone
                ? Thumbnail(file: couverture.asFile())
                : IconTile(icon: musique ? Icons.queue_music_rounded : s.isBatch ? Icons.folder_outlined : familyIcon(s.family), size: 48),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
              Text(
                s.isBatch
                    ? '${contentLabel(context, folders: s.folderCount, files: s.count, music: musique)} · $taille'
                    : taille,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: petit,
              ),
              Text(receivedFrom(context, s.sender, s.createdAt), maxLines: 1, overflow: TextOverflow.ellipsis, style: petit),
              if (note != null) Text(note, style: petit?.copyWith(color: Palette.text)),
            ]),
          ),
          const SizedBox(width: 12),
          if (busy)
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
          else if (s.available) ...[
            if (!telephone)
              OutlinedButton.icon(
                onPressed: () => onOpen(musique),
                icon: Icon(musique ? Icons.play_arrow_rounded : Icons.visibility_outlined, size: 18),
                label: Text(musique ? l.listen : l.view),
              ),
            if (!s.savingBlocked) ...[
              const SizedBox(width: 8),
              FilledButton(onPressed: onKeep, child: Text(l.keep)),
            ],
          ],
        ]),
      ),
    );
  }
}

// ── Garder ─────────────────────────────────────────────────────────────────

/// Garde l'envoi [info] : un fichier tout de suite, un lot en entier ou ce que
/// l'inscrit coche. Vrai si quelque chose a été gardé. Laisse passer les erreurs.
Future<bool> keepShare(BuildContext context, SafeboxShareInfo info) async {
  if (!await canAddToVault(context) || !context.mounted) return false;
  final l = context.l;
  final vault = context.vault;
  final messager = ScaffoldMessenger.of(context);
  final String nom;
  final int dossier;
  final SafeboxRoot racine;
  if (info.isBatch) {
    final tous = await vault.shareItems(info.id);
    if (!context.mounted) return false;
    final garde = await showDialog<SafeboxFolder>(
      context: context,
      builder: (_) => _Garder(info: info, items: [for (final e in tous) if (e.available && !e.lost) e]),
    );
    if (garde == null) return false;
    // Complété ailleurs que dans Reçus s'il avait déjà été rangé.
    (nom, dossier, racine) = (garde.name ?? info.name, garde.parentId ?? garde.id, garde.root);
    if (onlyMusic(info.families)) vault.musicFolders.add(garde.id);
  } else {
    final f = await vault.api.saveSafeboxShare(info.id);
    final recus = f.folderId == vault.rootId(SafeboxRoot.recus);
    // Déjà dans le coffre, il est resté où il était rangé : le serveur dit où.
    (nom, dossier, racine) = (f.name, f.folderId, f.folderRoot ?? (recus ? SafeboxRoot.recus : f.family.root));
  }
  if (context.mounted) {
    messager.showSnackBar(SnackBar(
      content: Text(l.keptIn(nom, rootName(context, racine))),
      behavior: SnackBarBehavior.floating,
      width: 480,
    ));
  }
  vault.folderChanged(dossier);
  return true;
}

class _Garder extends StatefulWidget {
  const _Garder({required this.info, required this.items});
  final SafeboxShareInfo info;
  final List<SafeboxShareItem> items;

  @override
  State<_Garder> createState() => _GarderState();
}

class _GarderState extends State<_Garder> {
  late final _groupes = safeboxItemsByFolder(widget.items);
  final Set<int> _choisis = {};
  final Set<int> _ouverts = {};
  bool _occupe = false;
  Object? _erreur;

  /// Ce que le serveur dit qu'il manque : il connaît les contenus en double.
  int? _manqueServeur;

  @override
  void initState() {
    super.initState();
    for (final g in _groupes) {
      // Un sous-dossier déjà entièrement gardé n'est pas gardé une deuxième fois.
      if (!_toutLa(g.items)) _choisis.addAll([for (final e in g.items) e.id]);
    }
  }

  static bool _toutLa(List<SafeboxShareItem> items) => items.every((e) => e.savedFileId != null);

  Iterable<SafeboxShareItem> get _nouveaux =>
      widget.items.where((e) => _choisis.contains(e.id) && e.savedFileId == null);

  /// Une chanson présente dans deux listes ne prend sa place qu'une fois.
  int get _octets => {
        for (final e in _nouveaux) '${e.name}|${e.plainBytes}': e.storedBytes ?? e.plainBytes,
      }.values.fold(0, (s, n) => s + n);

  int? get _libre => switch (context.vault.overview?.quota) {
        null => null,
        final q => (q.quotaBytes - q.usedBytes).clamp(0, 1 << 62),
      };

  void _basculer(Iterable<SafeboxShareItem> elements, bool oui) => setState(() {
        _manqueServeur = null;
        _erreur = null;
        final ids = [for (final e in elements) e.id];
        oui ? _choisis.addAll(ids) : _choisis.removeAll(ids);
      });

  Future<void> _garder() async {
    final vault = context.vault;
    setState(() {
      _occupe = true;
      _erreur = null;
    });
    try {
      final tout = widget.items.every((e) => _choisis.contains(e.id));
      final d = await vault.api.saveSafeboxShareBatch(widget.info.id, itemIds: tout ? null : _choisis.toList());
      if (mounted) Navigator.pop(context, d);
    } catch (e) {
      if (e is SafeboxHttpException && e.code == 'SAFEBOX_QUOTA_EXCEEDED') {
        await vault.refresh();
        if (mounted) setState(() => _manqueServeur = (_octets - (_libre ?? 0)).clamp(1, 1 << 50));
      } else if (mounted) {
        setState(() => _erreur = e);
      }
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final petit = Theme.of(context).textTheme.bodySmall;
    final musique = onlyMusic(widget.info.families);
    final libre = _libre;
    final octets = _octets;
    final manque = _manqueServeur ?? (libre == null || octets <= libre ? 0 : octets - libre);
    final n = _nouveaux.length;
    return AlertDialog(
      title: Text(l.keepTitle),
      content: SizedBox(
        width: 520,
        height: 420,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l.keepYours(widget.info.sender?.name ?? l.receivedUnknown), style: petit),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(children: [
              for (final (i, g) in _groupes.indexed) ..._groupe(context, i, g.path, g.items, musique),
            ]),
          ),
          const SizedBox(height: 10),
          if (_erreur != null)
            Text(errorText(context, _erreur), style: const TextStyle(color: Palette.danger))
          else if (manque > 0) ...[
            Text(l.keepMissing(formatBytes(context, manque)),
                style: const TextStyle(color: Palette.danger, fontWeight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(l.keepMissingHint, style: petit),
          ] else if (libre != null)
            Text(l.keepToAdd(formatBytes(context, octets), formatBytes(context, libre))),
        ]),
      ),
      actions: [
        TextButton(onPressed: _occupe ? null : () => Navigator.pop(context), child: Text(l.cancel)),
        FilledButton(
          onPressed: _occupe || manque > 0 || n == 0 ? null : _garder,
          child: _occupe
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(musique ? l.keepSongs(n) : l.keepFiles(n)),
        ),
      ],
    );
  }

  /// Une case par sous-dossier ; la flèche montre ses fichiers, un par un.
  List<Widget> _groupe(BuildContext context, int i, List<String> chemin, List<SafeboxShareItem> items, bool musique) {
    final l = context.l;
    final la = _toutLa(items);
    final n = items.where((e) => _choisis.contains(e.id)).length;
    final ouvert = _ouverts.contains(i);
    final titre = chemin.isNotEmpty
        ? chemin.join(' › ')
        : _groupes.length > 1
            ? l.keepDirect
            : widget.info.name;
    final taille = formatBytes(context, items.fold(0, (s, e) => s + e.plainBytes));
    return [
      ListTile(
        leading: Checkbox(
          tristate: true,
          value: la || n == items.length ? true : (n == 0 ? false : null),
          onChanged: la || _occupe ? null : (_) => _basculer(items, n < items.length),
        ),
        title: Text(titre, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(la
            ? l.keepAlready
            : '${contentLabel(context, folders: 0, files: items.length, music: musique)} · $taille'),
        trailing: la
            ? null
            : IconButton(
                tooltip: ouvert ? l.hideFiles : l.showFiles,
                icon: Icon(ouvert ? Icons.expand_less : Icons.expand_more),
                onPressed: () => setState(() => ouvert ? _ouverts.remove(i) : _ouverts.add(i)),
              ),
        onTap: la || _occupe ? null : () => _basculer(items, n < items.length),
      ),
      if (ouvert)
        for (final e in items)
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: ListTile(
              dense: true,
              leading: Checkbox(
                value: _choisis.contains(e.id),
                onChanged: _occupe ? null : (oui) => _basculer([e], oui ?? false),
              ),
              title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(e.savedFileId != null ? l.keepAlready : formatBytes(context, e.plainBytes)),
              onTap: _occupe ? null : () => _basculer([e], !_choisis.contains(e.id)),
            ),
          ),
    ];
  }
}
