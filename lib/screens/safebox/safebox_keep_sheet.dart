//  « Garder dans mon coffre » (maquettes « RcGarder » et « RcPlace » du
//  28/12/2026) : tout l'envoi, ou seulement les listes et les fichiers cochés,
//  avec la place que cela prend. Pas assez de place : ce qu'il manque, et
//  « Libérer de l'espace ». Une fois gardé : où c'est, « Ouvrir », « Déplacer ».

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../talky_api_client.dart';
import '../../widgets/common/app_bottom_sheet.dart';
import 'safebox_folder_screen.dart';
import 'safebox_free_up_screen.dart';
import 'safebox_move_picker.dart';
import 'safebox_share_widgets.dart';
import 'safebox_widgets.dart';

/// Un sous-dossier de l'envoi, ou ce qui est directement dedans.
typedef _Groupe = ({List<String> path, List<SafeboxShareItem> items});

/// Garde l'envoi [info] : en entier, ou ce que l'inscrit coche. [items] : ses
/// éléments s'ils sont déjà là ; [only] : ce qui est coché au départ (tout,
/// sinon). Rend vrai si quelque chose a été gardé.
Future<bool> safeboxKeepShare(
  BuildContext context,
  SafeboxShareInfo info, {
  List<SafeboxShareItem>? items,
  Set<int>? only,
}) async {
  if (!safeboxPeutAjouter(context)) return false;
  final c = context.read<SafeboxController>();
  final l10n = context.l10n;
  final navigateur = Navigator.of(context);
  final messager = ScaffoldMessenger.of(context);
  final tous = items ?? await c.shareItems(info.id);
  if (!context.mounted) return false;
  final garde = await showAppBottomSheet<SafeboxFolder>(
    context: context,
    builder: (_) => _FeuilleGarder(
      info: info,
      items: [for (final e in tous) if (e.available && !e.lost) e],
      only: only,
    ),
  );
  if (garde == null) return false;
  safeboxSnackActions(
    messager,
    l10n.safeboxKeptIn(garde.name ?? info.name, SafeboxController.rootLabel(garde.root, l10n)),
    [
      (
        l10n.safeboxOpen,
        () => unawaited(navigateur.push(
              MaterialPageRoute(builder: (_) => SafeboxFolderScreen(folderId: garde.id, root: garde.root)),
            )),
      ),
      if (garde.parentId case final parent?)
        (
          l10n.safeboxMove,
          () {
            if (navigateur.mounted) {
              unawaited(safeboxMove(navigateur.context, folders: [garde], from: parent, root: garde.root));
            }
          },
        ),
    ],
  );
  return true;
}

/// Garde un fichier seul, ou l'élément [itemId] d'un lot, dans Reçus, et le dit.
/// Laisse passer les erreurs : chaque écran sait quoi en faire. Rend faux si
/// rien n'a été gardé (coffre en lecture seule : le panneau l'a dit).
Future<bool> safeboxKeepShareFile(BuildContext context, int shareId, {int itemId = 0}) async {
  if (!safeboxPeutAjouter(context)) return false;
  final c = context.read<SafeboxController>();
  final l10n = context.l10n;
  final navigateur = Navigator.of(context);
  final messager = ScaffoldMessenger.of(context);
  final f = await c.saveShare(shareId, itemId: itemId);
  final recus = c.overview?.rootIds[SafeboxRoot.recus];
  // Déjà dans mon coffre, il est resté où je l'avais rangé : le serveur dit où.
  final racine = f.folderRoot ?? (f.folderId == recus ? SafeboxRoot.recus : f.family.root);
  safeboxSnackActions(messager, l10n.safeboxKeptIn(f.name, SafeboxController.rootLabel(racine, l10n)), [
    (
      l10n.safeboxOpen,
      () => unawaited(navigateur.push(
            MaterialPageRoute(builder: (_) => SafeboxFolderScreen(folderId: f.folderId, root: racine)),
          )),
    ),
    (
      l10n.safeboxMove,
      () {
        if (navigateur.mounted) {
          unawaited(safeboxMove(navigateur.context, files: [f], from: f.folderId, root: racine));
        }
      },
    ),
  ]);
  return true;
}

class _FeuilleGarder extends StatefulWidget {
  const _FeuilleGarder({required this.info, required this.items, this.only});
  final SafeboxShareInfo info;
  final List<SafeboxShareItem> items;
  final Set<int>? only;

  @override
  State<_FeuilleGarder> createState() => _FeuilleGarderState();
}

class _FeuilleGarderState extends State<_FeuilleGarder> {
  late final List<_Groupe> _groupes = safeboxItemsByFolder(widget.items);
  final Set<int> _choisis = {};
  final Set<int> _ouverts = {};
  bool _occupe = false;

  /// Ce que le serveur dit qu'il manque : il connaît les contenus en double.
  int? _manqueServeur;

  SafeboxController get _c => context.read<SafeboxController>();

  @override
  void initState() {
    super.initState();
    for (final g in _groupes) {
      // Un sous-dossier déjà entièrement gardé n'est pas gardé une deuxième fois.
      if (_toutLa(g)) continue;
      _choisis.addAll([
        for (final e in g.items)
          if (widget.only?.contains(e.id) ?? true) e.id,
      ]);
    }
    unawaited(_c.refreshOverview());
  }

  bool _toutLa(_Groupe g) => g.items.every((e) => e.savedFileId != null);

  /// Ce qui sera vraiment ajouté : cochés, et pas encore dans mon coffre.
  Iterable<SafeboxShareItem> get _nouveaux => widget.items.where((e) => _choisis.contains(e.id) && e.savedFileId == null);

  /// Une chanson présente dans deux listes ne prend sa place qu'une fois.
  int get _octets => {
        for (final item in _nouveaux) '${item.name}|${item.plainBytes}': item.storedBytes ?? item.plainBytes,
      }.values.fold(0, (s, n) => s + n);

  void _basculer(Iterable<SafeboxShareItem> elements, bool oui) => setState(() {
        _manqueServeur = null;
        final ids = [for (final e in elements) e.id];
        oui ? _choisis.addAll(ids) : _choisis.removeAll(ids);
      });

  Future<void> _garder() async {
    setState(() => _occupe = true);
    try {
      final tout = widget.items.every((e) => _choisis.contains(e.id));
      final dossier = await _c.saveShareBatch(widget.info.id, itemIds: tout ? null : _choisis.toList());
      if (mounted) Navigator.pop(context, dossier);
    } catch (e) {
      if (!mounted) return;
      if (e is TalkyException && e.code == 'SAFEBOX_QUOTA_EXCEEDED') {
        final vue = await _c.refreshOverview();
        if (!mounted) return;
        final libre = vue == null ? 0 : vue.quota.quotaBytes - vue.quota.usedBytes;
        setState(() => _manqueServeur = (_octets - libre).clamp(1, 1 << 50));
      } else {
        // Une feuille cacherait le message : elle se ferme.
        final messager = Navigator.of(context);
        safeboxShowError(context, e);
        messager.pop();
      }
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final quota = context.watch<SafeboxController>().overview?.quota;
    final libre = quota == null ? null : (quota.quotaBytes - quota.usedBytes).clamp(0, 1 << 62);
    final octets = _octets;
    final manque = _manqueServeur ?? (libre == null || octets <= libre ? 0 : octets - libre);
    final nouveaux = _nouveaux.length;
    final musique = safeboxOnlyMusic(widget.info.families);
    final muet = context.colors.onSurfaceVariant;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.xl, AppSpacing.xl, AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.safeboxShareSave, style: context.text.titleLarge),
                  AppSpacing.vGapXs,
                  Text(l10n.safeboxKeepYours(widget.info.sender?.name ?? l10n.safeboxSharedSender),
                      style: context.text.bodyMedium?.copyWith(color: muet)),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final (i, g) in _groupes.indexed) ..._groupe(context, i, g, musique),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.md, AppSpacing.xl, AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (manque > 0) ...[
                    Text(l10n.safeboxKeepMissing(formatBytes(manque, l10n)),
                        style: context.text.titleSmall?.copyWith(color: context.colors.error)),
                    AppSpacing.vGapXs,
                    Text(musique ? l10n.safeboxKeepMissingHintMusic : l10n.safeboxKeepMissingHint,
                        style: context.text.bodySmall?.copyWith(color: muet)),
                    AppSpacing.vGapSm,
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      onPressed: () async {
                        await Navigator.push(
                            context, MaterialPageRoute(builder: (_) => const SafeboxFreeUpScreen()));
                        if (!mounted) return;
                        await _c.refreshOverview();
                        if (mounted) setState(() => _manqueServeur = null);
                      },
                      icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                      label: Text(l10n.safeboxFreeUpTitle),
                    ),
                    AppSpacing.vGapSm,
                  ] else ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(l10n.safeboxKeepToAdd(formatBytes(octets, l10n)), style: context.text.titleSmall),
                        if (libre != null)
                          Text(l10n.safeboxFreeSpace(formatBytes(libre, l10n)),
                              style: context.text.bodySmall?.copyWith(color: muet)),
                      ],
                    ),
                    AppSpacing.vGapMd,
                  ],
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                    onPressed: _occupe || manque > 0 || nouveaux == 0 ? null : _garder,
                    child: _occupe
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : Text(nouveaux == 0
                            ? l10n.safeboxShareSave
                            : musique
                                ? l10n.safeboxKeepSongs(nouveaux)
                                : l10n.safeboxKeepFiles(nouveaux)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Une case par sous-dossier ; la flèche montre ses fichiers, un par un.
  List<Widget> _groupe(BuildContext context, int i, _Groupe g, bool musique) {
    final l10n = context.l10n;
    final la = _toutLa(g);
    final n = g.items.where((e) => _choisis.contains(e.id)).length;
    final ouvert = _ouverts.contains(i);
    final taille = formatBytes(g.items.fold<int>(0, (s, e) => s + e.plainBytes), l10n);
    final titre = g.path.isNotEmpty
        ? g.path.join(' › ')
        : _groupes.length > 1
            ? l10n.safeboxKeepDirect
            : widget.info.name;
    return [
      ListTile(
        leading: Checkbox(
          tristate: true,
          value: la || n == g.items.length ? true : (n == 0 ? false : null),
          onChanged: la || _occupe ? null : (_) => _basculer(g.items, n < g.items.length),
        ),
        title: Text(titre, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(la
            ? l10n.safeboxKeepAlready
            : '${safeboxContentLabel(l10n, folders: 0, files: g.items.length, music: musique)} · $taille'),
        trailing: la
            ? null
            : IconButton(
                tooltip: titre,
                icon: Icon(ouvert ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                onPressed: () => setState(() => ouvert ? _ouverts.remove(i) : _ouverts.add(i)),
              ),
        onTap: la || _occupe ? null : () => _basculer(g.items, n < g.items.length),
      ),
      if (ouvert)
        for (final e in g.items)
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.xl),
            child: ListTile(
              dense: true,
              leading: Checkbox(
                value: _choisis.contains(e.id),
                onChanged: _occupe ? null : (oui) => _basculer([e], oui ?? false),
              ),
              title: Text(e.family == SafeboxFamily.audios ? safeboxTrackTitle(e.asFile()) : e.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(e.savedFileId != null ? l10n.safeboxKeepAlready : formatBytes(e.plainBytes, l10n)),
              onTap: _occupe ? null : () => _basculer([e], !_choisis.contains(e.id)),
            ),
          ),
    ];
  }
}
