// Ranger (lot D5) : renommer, créer, déplacer, ajouter à un album, mettre à
// la corbeille. Mêmes routes et mêmes règles que le téléphone :
//  - un fichier ou un dossier va partout où son contenu est accepté
//    (safeboxMoveRoots, dans le paquet commun) ; « Annuler » juste après ;
//  - un album reçoit des fichiers sans copie (l'espace ne change pas) ;
//  - un fichier rangé à plusieurs endroits : « ici seulement » ou « partout »,
//    seul « partout » libère sa place (quand la corbeille est vidée).

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../ui/common.dart';

// ── Petites fenêtres ───────────────────────────────────────────────────────

void showSnack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, width: 480));

/// Un message et ses boutons (« Ouvrir », « Annuler »).
void showSnackActions(ScaffoldMessengerState messager, String texte, List<(String, VoidCallback)> actions) {
  messager
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      width: 560,
      duration: const Duration(seconds: 8),
      content: Row(children: [
        Expanded(child: Text(texte, maxLines: 4, overflow: TextOverflow.ellipsis)),
        for (final (nom, action) in actions)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFC5CAE9)),
            onPressed: () {
              messager.hideCurrentSnackBar();
              action();
            },
            child: Text(nom),
          ),
      ]),
    ));
}

void showErrorSnack(BuildContext context, Object e) => showSnack(context, errorText(context, e));

/// Demande un nom. Pour un fichier ([keepExtension]), seul le nom sans
/// l'extension est sélectionné au départ.
Future<String?> askName(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  int maxLength = 80,
  bool keepExtension = false,
  String? hint,
}) {
  final champ = TextEditingController(text: initial);
  final point = initial.lastIndexOf('.');
  champ.selection = TextSelection(
    baseOffset: 0,
    extentOffset: keepExtension && point > 0 ? point : initial.length,
  );
  return showDialog<String>(
    context: context,
    builder: (context) {
      void valider() {
        final nom = champ.text.trim();
        if (nom.isNotEmpty) Navigator.pop(context, nom);
      }

      return AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (hint != null) ...[
              Text(hint, style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.45)),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: champ,
              autofocus: true,
              maxLength: maxLength > 0 ? maxLength : null,
              decoration: InputDecoration(labelText: label),
              onSubmitted: (_) => valider(),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l.cancel)),
          ListenableBuilder(
            listenable: champ,
            builder: (context, _) => FilledButton(
              onPressed: champ.text.trim().isEmpty ? null : valider,
              child: Text(action),
            ),
          ),
        ],
      );
    },
  ).whenComplete(champ.dispose);
}

/// Confirmation d'une action qui ne se rattrape pas.
Future<bool> confirmDanger(BuildContext context, {required String message, required String action}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: SizedBox(width: 420, child: Text(message, style: const TextStyle(height: 1.4))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.l.cancel)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Palette.danger),
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Un fichier aussi rangé ailleurs : vrai = partout, faux = ici seulement.
Future<bool?> askHereOrEverywhere(BuildContext context, {required int count, required String here, required String elsewhere}) {
  final l = context.l;
  Widget choix(BuildContext context, {required bool partout, required IconData icone, required String titre, required String detail}) =>
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        leading: Icon(icone, color: partout ? Palette.danger : Palette.brand),
        title: Text(titre, style: TextStyle(color: partout ? Palette.danger : null, fontWeight: FontWeight.w500)),
        subtitle: Text(detail),
        onTap: () => Navigator.pop(context, partout),
      );
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l.deleteWhich(count)),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          choix(context,
              partout: false,
              icone: Icons.remove_circle_outline,
              titre: l.deleteHereOnly(here),
              detail: l.deleteHereOnlyHint(elsewhere)),
          const SizedBox(height: 6),
          choix(context,
              partout: true, icone: Icons.delete_outline, titre: l.deleteEverywhere, detail: l.deleteEverywhereHint),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(l.cancel))],
    ),
  );
}

/// Choisit un dossier d'arrivée parmi [roots] et leurs sous-dossiers, ou null.
/// Le dossier actuel ([currentParentId]) et les dossiers déplacés ([moving])
/// ne sont pas proposés. [advised] est marqué « Conseillé » ; [unsuitable]
/// restent visibles, avec la raison.
Future<SafeboxFolder?> pickDestination(
  BuildContext context, {
  required List<SafeboxRoot> roots,
  required int currentParentId,
  Set<int> moving = const {},
  SafeboxRoot? advised,
  List<SafeboxRoot> unsuitable = const [],
  String? title,
  String? action,
}) =>
    showDialog<SafeboxFolder>(
      context: context,
      // AppScope est au-dessus de MaterialApp : la fenêtre y a accès.
      builder: (_) => _ChoixDossier(
        roots: roots,
        currentParentId: currentParentId,
        moving: moving,
        advised: advised,
        unsuitable: unsuitable,
        title: title ?? context.l.moveTitle,
        action: action ?? context.l.moveHere,
      ),
    );

class _ChoixDossier extends StatefulWidget {
  const _ChoixDossier({
    required this.roots,
    required this.currentParentId,
    required this.moving,
    required this.advised,
    required this.unsuitable,
    required this.title,
    required this.action,
  });
  final List<SafeboxRoot> roots;
  final int currentParentId;
  final Set<int> moving;
  final SafeboxRoot? advised;
  final List<SafeboxRoot> unsuitable;
  final String title;
  final String action;

  @override
  State<_ChoixDossier> createState() => _ChoixDossierState();
}

class _ChoixDossierState extends State<_ChoixDossier> {
  /// Le chemin parcouru ; vide = la liste des racines.
  final List<SafeboxFolder> _chemin = [];
  SafeboxFolderPage? _page;
  Object? _erreur;
  int? _essai;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_chemin.isEmpty && _page == null && _uneSeule) {
      final id = context.vault.rootId(widget.roots.single);
      if (id != null) _ouvrir(id);
    }
  }

  /// Un seul endroit possible, rien à expliquer : on y entre directement.
  bool get _uneSeule => widget.roots.length == 1 && widget.unsuitable.isEmpty;

  Future<void> _ouvrir(int id) async {
    _essai = id;
    setState(() {
      _page = null;
      _erreur = null;
    });
    try {
      final p = await context.vault.folder(id);
      if (!mounted) return;
      setState(() {
        _page = p;
        _chemin.add(p.folder);
      });
    } catch (e) {
      if (mounted) setState(() => _erreur = e);
    }
  }

  Future<void> _remonter() async {
    if (_chemin.length <= 1) {
      setState(() {
        _chemin.clear();
        _page = null;
      });
      return;
    }
    _chemin.removeLast();
    final parent = _chemin.removeLast();
    await _ouvrir(parent.id);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final vault = context.vault;
    final page = _page;
    final ici = _chemin.isEmpty ? null : _chemin.last;
    final racines = _chemin.isEmpty && !_uneSeule;
    final peutRevenir = _chemin.length > 1 || (_chemin.isNotEmpty && !_uneSeule);
    return AlertDialog(
      title: Row(children: [
        if (peutRevenir) IconButton(tooltip: l.back, onPressed: _remonter, icon: const Icon(Icons.arrow_back)),
        Expanded(child: Text(ici == null ? widget.title : folderName(context, ici), overflow: TextOverflow.ellipsis)),
      ]),
      content: SizedBox(
        width: 480,
        height: 360,
        child: racines
            ? ListView(children: [
                for (final r in widget.roots)
                  if (vault.rootId(r) != null)
                    ListTile(
                      leading: Icon(rootIcon(r), color: Palette.brand),
                      title: Text(rootName(context, r)),
                      trailing: r == widget.advised
                          ? Text(l.moveAdvised,
                              style: const TextStyle(fontSize: 13, color: Color(0xFF2F7D4F), fontWeight: FontWeight.w500))
                          : const Icon(Icons.chevron_right),
                      onTap: () => _ouvrir(vault.rootId(r)!),
                    ),
                if (widget.unsuitable.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
                    child: Text(l.moveNotSuitable, style: Theme.of(context).textTheme.bodySmall),
                  ),
                  for (final r in widget.unsuitable)
                    ListTile(
                      enabled: false,
                      dense: true,
                      leading: Icon(rootIcon(r)),
                      title: Text(rootName(context, r)),
                      subtitle: r.family == null ? null : Text(l.moveOnly(r.family!.name)),
                    ),
                ],
                if (widget.moving.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(l.moveKeepsOrder, style: Theme.of(context).textTheme.bodySmall),
                  ),
              ])
            : _erreur != null
                ? ErrorPanel(error: _erreur, onRetry: () => _ouvrir(_essai!))
                : page == null
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(children: [
                        for (final d in page.folders)
                          if (!widget.moving.contains(d.id))
                            ListTile(
                              leading: const Icon(Icons.folder_outlined, color: Palette.brand),
                              title: Text(folderName(context, d)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => _ouvrir(d.id),
                            ),
                      ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.cancel)),
        FilledButton(
          onPressed: ici != null && page != null && ici.id != widget.currentParentId ? () => Navigator.pop(context, ici) : null,
          child: Text(widget.action),
        ),
      ],
    );
  }
}

// ── Les actions ────────────────────────────────────────────────────────────

String placeName(BuildContext context, SafeboxPlace p) => p.folderName ?? rootName(context, p.root);

/// Renomme un fichier ; vrai s'il a changé.
Future<bool> renameFile(BuildContext context, SafeboxFile f) async {
  final l = context.l;
  final vault = context.vault;
  final nom = await askName(
    context,
    title: l.rename,
    label: l.fileNameLabel,
    action: l.rename,
    initial: f.name,
    maxLength: vault.overview?.limits.fileNameMax ?? 180,
    keepExtension: true,
  );
  if (nom == null || nom == f.name || !context.mounted) return false;
  try {
    await vault.api.updateSafeboxFile(f.id, name: nom);
    return true;
  } catch (e) {
    if (context.mounted) showErrorSnack(context, e);
    return false;
  }
}

Future<bool> renameFolder(BuildContext context, SafeboxFolder d) async {
  final l = context.l;
  final vault = context.vault;
  final nom = await askName(
    context,
    title: l.rename,
    label: d.root == SafeboxRoot.albums ? l.albumNameLabel : l.folderNameLabel,
    action: l.rename,
    initial: d.name ?? '',
    maxLength: vault.overview?.limits.folderNameMax ?? 80,
  );
  if (nom == null || nom == d.name || !context.mounted) return false;
  try {
    await vault.api.updateSafeboxFolder(d.id, name: nom);
    return true;
  } catch (e) {
    if (context.mounted) showErrorSnack(context, e);
    return false;
  }
}

/// « Nouveau dossier » (« Nouvel album » à la racine d'Albums).
Future<bool> createFolder(BuildContext context, SafeboxFolder parent) async {
  final l = context.l;
  final vault = context.vault;
  final album = parent.root == SafeboxRoot.albums && parent.parentId == null;
  final nom = await askName(
    context,
    title: album ? l.newAlbum : l.newFolder,
    label: album ? l.albumNameLabel : l.folderNameLabel,
    action: l.create,
    maxLength: vault.overview?.limits.folderNameMax ?? 80,
  );
  if (nom == null || !context.mounted) return false;
  try {
    await vault.api.createSafeboxFolder(parentId: parent.id, name: nom);
    return true;
  } catch (e) {
    if (context.mounted) showErrorSnack(context, e);
    return false;
  }
}

/// Déplace des fichiers et des dossiers, puis le dit, avec « Ouvrir »
/// ([onOpen]) et « Annuler » ; vrai si quelque chose a bougé.
Future<bool> moveItems(
  BuildContext context, {
  required SafeboxRoot root,
  required int currentFolderId,
  required List<SafeboxFile> files,
  required List<SafeboxFolder> folders,
  void Function(SafeboxRoot root, int folderId)? onOpen,
}) async {
  final l = context.l;
  final vault = context.vault;
  final messager = ScaffoldMessenger.of(context);
  final SafeboxFolder? cible;
  try {
    final familles = {for (final f in files) f.family};
    for (final d in folders) {
      familles.addAll(await vault.familiesIn(d));
    }
    if (!context.mounted) return false;
    final choix = safeboxMoveRoots(
      current: root,
      families: familles,
      available: {for (final r in SafeboxRoot.values) if (vault.rootId(r) != null) r},
      withFolders: folders.isNotEmpty,
      freeFolders: vault.hasReceived,
    );
    cible = await pickDestination(
      context,
      roots: choix.possible,
      advised: choix.advised,
      unsuitable: choix.unsuitable,
      currentParentId: currentFolderId,
      moving: {for (final d in folders) d.id},
    );
  } catch (e) {
    if (context.mounted) showErrorSnack(context, e);
    return false;
  }
  if (cible == null || !context.mounted) return false;
  final arrivee = cible;
  final nom = folderName(context, arrivee);
  // Ce qui est vraiment parti : « Annuler » ne ramène que cela, même après une
  // coupure au milieu.
  final retours = <Future<void> Function(int dossier)>[];
  var parti = false;
  Future<void> annuler() async {
    try {
      while (retours.isNotEmpty) {
        await retours.last(currentFolderId);
        retours.removeLast();
      }
      messager.showSnackBar(SnackBar(content: Text(l.moveUndone), behavior: SnackBarBehavior.floating, width: 480));
    } catch (e) {
      if (messager.mounted) {
        showSnackActions(messager, errorText(messager.context, e), [(l.moveUndo, () => unawaited(annuler()))]);
      }
    }
    vault
      ..folderChanged(currentFolderId)
      ..folderChanged(arrivee.id);
  }

  try {
    for (final d in folders) {
      Future<void> vers(int dossier) => vault.api.updateSafeboxFolder(d.id, parentId: dossier);
      await vers(arrivee.id);
      retours.add(vers);
      parti = true;
    }
    for (final f in files) {
      Future<void> vers(int dossier) => vault.api.updateSafeboxFile(f.id, folderId: dossier);
      await vers(arrivee.id);
      retours.add(vers);
      parti = true;
    }
    showSnackActions(messager, l.movedTo(nom), [
      if (onOpen != null) (l.open, () => onOpen(arrivee.root, arrivee.id)),
      (l.moveUndo, () => unawaited(annuler())),
    ]);
  } catch (e) {
    if (!parti) {
      if (context.mounted) showErrorSnack(context, e);
    } else if (messager.mounted) {
      showSnackActions(
        messager,
        '${l.movedPartly(nom, retours.length, folders.length + files.length)}\n${errorText(messager.context, e)}',
        [(l.moveUndo, () => unawaited(annuler()))],
      );
    }
  }
  vault.folderChanged(arrivee.id);
  return parti;
}

/// Ajoute des fichiers à un album, sans copie.
Future<void> addToAlbum(BuildContext context, List<SafeboxFile> files, {required int currentFolderId}) async {
  final l = context.l;
  final vault = context.vault;
  if (files.isEmpty) return;
  final cible = await pickDestination(
    context,
    roots: const [SafeboxRoot.albums],
    currentParentId: currentFolderId,
    title: l.addToAlbumTitle,
    action: l.addHere,
  );
  if (cible == null || !context.mounted) return;
  try {
    for (var i = 0; i < files.length; i += 50) {
      final morceau = files.sublist(i, (i + 50).clamp(0, files.length));
      await vault.api.addSafeboxFilesToFolder(cible.id, [for (final f in morceau) f.id]);
    }
    if (context.mounted) showSnack(context, l.addedToAlbum(files.length));
    vault.folderChanged(cible.id);
  } catch (e) {
    if (context.mounted) showErrorSnack(context, e);
  }
}

/// Met à la corbeille ; vrai si quelque chose est parti. [here] : le nom du
/// dossier où l'on est, pour « Retirer de … seulement ».
Future<bool> trashItems(
  BuildContext context, {
  required List<SafeboxFile> files,
  required List<SafeboxFolder> folders,
  required String here,
}) async {
  final l = context.l;
  final vault = context.vault;
  if (files.isEmpty && folders.isEmpty) return false;
  var partout = false;
  final ailleurs = files.where((f) => f.alsoIn.isNotEmpty).toList();
  if (ailleurs.isNotEmpty) {
    final autres = {for (final f in ailleurs) for (final p in f.alsoIn) placeName(context, p)}.join(', ');
    final choix = await askHereOrEverywhere(context, count: ailleurs.length, here: here, elsewhere: autres);
    if (choix == null || !context.mounted) return false;
    partout = choix;
  }
  var n = 0;
  try {
    for (final d in folders) {
      await vault.api.trashSafeboxFolder(d.id);
      n += 1;
    }
    for (final f in files) {
      await vault.api.trashSafeboxFile(f.id, everywhere: partout);
      await vault.downloads.evict(f.id);
      if (partout) {
        for (final p in f.alsoIn) {
          await vault.downloads.evict(p.fileId);
        }
      }
      n += 1;
    }
    if (context.mounted) showSnack(context, l.movedToTrash(n));
  } catch (e) {
    if (context.mounted) showErrorSnack(context, e);
  }
  unawaited(vault.refresh());
  return n > 0;
}
