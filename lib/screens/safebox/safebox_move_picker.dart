//  Déplacer dans le coffre (maquette « RcDeplacer » du 28/12/2026) : d'abord
//  l'un des dossiers de l'accueil qui acceptent tout ce que l'on déplace, le
//  plus indiqué en tête, puis un dossier dedans. Ceux qui ne conviennent pas
//  restent visibles, avec la raison. Juste après : « Rangé dans Musique »,
//  Ouvrir, Annuler.

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/safebox/safebox_controller.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_presenter.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/common/app_bottom_sheet.dart';
import 'safebox_folder_screen.dart';
import 'safebox_widgets.dart';

/// Déplace [folders] et [files] depuis le dossier [from] (de la racine
/// [root]) vers [to], ou vers le dossier choisi, puis le dit, avec « Ouvrir »
/// et « Annuler ». [onUndone] : l'écran d'origine se relit après « Annuler ».
/// Rend faux si l'inscrit a renoncé.
Future<bool> safeboxMove(
  BuildContext context, {
  List<SafeboxFolder> folders = const [],
  List<SafeboxFile> files = const [],
  required int from,
  required SafeboxRoot root,
  SafeboxFolder? to,
  VoidCallback? onUndone,
}) async {
  final c = context.read<SafeboxController>();
  final l10n = context.l10n;
  final navigateur = Navigator.of(context);
  final messager = ScaffoldMessenger.of(context);
  try {
    var cible = to;
    if (cible == null) {
      final vue = c.overview ?? await c.refreshOverview();
      final familles = {for (final f in files) f.family};
      for (final d in folders) {
        familles.addAll(await c.familiesIn(d));
      }
      if (vue == null || !context.mounted) return false;
      final choix = safeboxMoveRoots(
        current: root,
        families: familles,
        available: vue.rootIds.keys.toSet(),
        withFolders: folders.isNotEmpty,
        freeFolders: vue.rootIds[SafeboxRoot.recus] != null,
      );
      final racine = await _choisirRacine(context, choix, withFolders: folders.isNotEmpty);
      if (racine == null || !context.mounted) return false;
      cible = await pickSafeboxDestination(
        context,
        startFolderId: vue.rootIds[racine]!,
        currentParentId: from,
        movingFolderIds: {for (final d in folders) d.id},
      );
    }
    final arrivee = cible;
    if (arrivee == null) return false;
    final lieu = SafeboxController.folderLabel(arrivee, l10n);
    // Ce qui est vraiment parti : « Annuler » ne ramène que cela, même après
    // une coupure au milieu.
    final retours = <Future<void> Function(int dossier)>[];
    Future<void> annuler() async {
      try {
        while (retours.isNotEmpty) {
          await retours.last(from);
          retours.removeLast();
        }
        messager.showSnackBar(SnackBar(content: Text(l10n.safeboxMoveUndone)));
      } catch (e) {
        safeboxSnackActions(messager, presenterErreur(l10n, e, domaine: ErrorDomain.media), [
          (l10n.safeboxMoveUndo, () => unawaited(annuler())),
        ]);
      }
      unawaited(c.refreshOverview());
      onUndone?.call();
    }

    try {
      for (final d in folders) {
        Future<void> vers(int dossier) => c.api.updateSafeboxFolder(d.id, parentId: dossier);
        await vers(arrivee.id);
        retours.add(vers);
      }
      for (final f in files) {
        Future<void> vers(int dossier) => c.api.updateSafeboxFile(f.id, folderId: dossier);
        await vers(arrivee.id);
        retours.add(vers);
      }
    } catch (e) {
      if (retours.isEmpty) rethrow;
      unawaited(c.refreshOverview());
      safeboxSnackActions(
        messager,
        '${l10n.safeboxMovedPartly(lieu, retours.length, folders.length + files.length)}\n'
        '${presenterErreur(l10n, e, domaine: ErrorDomain.media)}',
        [(l10n.safeboxMoveUndo, () => unawaited(annuler()))],
      );
      return true;
    }
    unawaited(c.refreshOverview());
    safeboxSnackActions(messager, l10n.safeboxMovedTo(lieu), [
      (
        l10n.safeboxOpen,
        () => unawaited(navigateur.push(
              MaterialPageRoute(builder: (_) => SafeboxFolderScreen(folderId: arrivee.id, root: arrivee.root)),
            )),
      ),
      (l10n.safeboxMoveUndo, () => unawaited(annuler())),
    ]);
    return true;
  } catch (e) {
    if (context.mounted) safeboxShowError(context, e);
    return true;
  }
}

/// Le dossier de l'accueil où ranger.
Future<SafeboxRoot?> _choisirRacine(
  BuildContext context,
  ({SafeboxRoot? advised, List<SafeboxRoot> possible, List<SafeboxRoot> unsuitable}) choix, {
  required bool withFolders,
}) {
  final l10n = context.l10n;
  return showAppBottomSheet<SafeboxRoot>(
    context: context,
    builder: (ctx) {
      final muet = ctx.colors.onSurfaceVariant;
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(title: Text(l10n.safeboxMoveToRoot, style: ctx.text.titleSmall)),
              const Divider(height: 1),
              for (final r in choix.possible)
                ListTile(
                  leading: Icon(safeboxRootIcon(r), color: ctx.colors.primary),
                  title: Text(SafeboxController.rootLabel(r, l10n)),
                  trailing: r == choix.advised
                      ? Text(l10n.safeboxMoveAdvised,
                          style: ctx.text.bodySmall
                              ?.copyWith(color: ctx.semantic.success, fontWeight: FontWeight.w500))
                      : const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(ctx, r),
                ),
              if (choix.unsuitable.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, 0),
                  child: Text(l10n.safeboxMoveNotSuitable, style: ctx.text.bodySmall?.copyWith(color: muet)),
                ),
                for (final r in choix.unsuitable)
                  ListTile(
                    enabled: false,
                    dense: true,
                    leading: Icon(safeboxRootIcon(r)),
                    title: Text(SafeboxController.rootLabel(r, l10n)),
                    subtitle: r.family == null ? null : Text(l10n.safeboxMoveOnly(r.family!.name)),
                  ),
              ],
              if (withFolders)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
                  child: Text(l10n.safeboxMoveKeepsOrder, style: ctx.text.bodySmall?.copyWith(color: muet)),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Rend le dossier choisi, ou null. `currentParentId` est le dossier actuel
/// (non proposé) ; -1 quand tout dossier convient (ajout à un album).
Future<SafeboxFolder?> pickSafeboxDestination(
  BuildContext context, {
  required int startFolderId,
  required int currentParentId,
  Set<int> movingFolderIds = const {},
  String? actionLabel,
}) =>
    Navigator.push<SafeboxFolder>(
      context,
      MaterialPageRoute(
        builder: (_) => _ChoixDossier(
          folderId: startFolderId,
          currentParentId: currentParentId,
          movingFolderIds: movingFolderIds,
          actionLabel: actionLabel,
        ),
      ),
    );

class _ChoixDossier extends StatefulWidget {
  const _ChoixDossier({
    required this.folderId,
    required this.currentParentId,
    this.movingFolderIds = const {},
    this.actionLabel,
  });
  final int folderId;
  final int currentParentId;
  /// Les dossiers déplacés : ni eux ni leur contenu ne peuvent les recevoir.
  final Set<int> movingFolderIds;
  final String? actionLabel;

  @override
  State<_ChoixDossier> createState() => _ChoixDossierState();
}

class _ChoixDossierState extends State<_ChoixDossier> {
  SafeboxFolderPage? _page;

  @override
  void initState() {
    super.initState();
    context.read<SafeboxController>().api.fetchSafeboxFolder(widget.folderId).then((p) {
      if (mounted) setState(() => _page = p);
    }).catchError((Object e) {
      if (mounted) safeboxShowError(context, e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final page = _page;
    final ici = widget.folderId != widget.currentParentId;
    return Scaffold(
      appBar: AppBar(
        title: Text(page == null ? l10n.safeboxMove : SafeboxController.folderLabel(page.folder, l10n)),
      ),
      body: page == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                for (final d in page.folders)
                  if (!widget.movingFolderIds.contains(d.id))
                    ListTile(
                      leading: Icon(Icons.folder_outlined, color: context.colors.primary),
                      title: Text(d.name ?? ''),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        final choisi = await pickSafeboxDestination(
                          context,
                          startFolderId: d.id,
                          currentParentId: widget.currentParentId,
                          movingFolderIds: widget.movingFolderIds,
                          actionLabel: widget.actionLabel,
                        );
                        if (choisi != null && context.mounted) Navigator.pop(context, choisi);
                      },
                    ),
              ],
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: AppSpacing.card,
          child: FilledButton.icon(
            onPressed: page != null && ici ? () => Navigator.pop(context, page.folder) : null,
            icon: const Icon(Icons.drive_file_move_outlined),
            label: Text(widget.actionLabel ?? l10n.safeboxMoveHere),
          ),
        ),
      ),
    );
  }
}
