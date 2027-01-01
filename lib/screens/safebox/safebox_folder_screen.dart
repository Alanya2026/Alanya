//  Un dossier du coffre-fort : sous-dossiers, fichiers, envois en cours.
//
//  Lot 8 (maquettes du 24/10/2026) : photos et vidéos par jour, albums de
//  tous types avec un filtre par type, sélection multiple (appui long) et sa
//  barre Télécharger · Envoyer · Album · Déplacer · Supprimer, feuille
//  « Télécharger » (galerie ou ZIP).
//
//  Lot 9 : le dossier Partager a deux onglets, « Mes envois » (ses fichiers,
//  chacun avec ce qu'il est devenu : « Pas encore envoyé », « Famille Ngono ·
//  téléchargé par 5 sur 8 »…) et « Reçus » ; une sélection part en un seul
//  message.
//
//  28/12/2026 : ce que l'on reçoit a son dossier, Reçus (« Gardés » et « Pas
//  encore gardés ») ; Partager ne montre plus que mes envois.

import 'dart:async';
import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/safebox/safebox_controller.dart';
import '../../core/services/safebox/safebox_phone_cleanup.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../l10n/app_localizations.dart';
import '../../widgets/common/app_bottom_sheet.dart';
import 'safebox_music_queue.dart';
import 'safebox_music_widgets.dart';
import 'safebox_backup_screens.dart';
import 'safebox_chat_picker.dart';
import 'safebox_compression_sheet.dart';
import 'safebox_download_sheet.dart';
import 'safebox_file_picker.dart';
import 'safebox_grid.dart';
import 'safebox_move_picker.dart';
import 'safebox_note_widgets.dart';
import 'safebox_received_list.dart';
import 'safebox_received_widgets.dart';
import 'safebox_settings_screen.dart';
import 'safebox_shared_listen.dart';
import 'safebox_share_widgets.dart';
import 'safebox_transfers_screen.dart';
import 'safebox_viewer_screen.dart';
import 'safebox_widgets.dart';

class SafeboxFolderScreen extends StatefulWidget {
  const SafeboxFolderScreen({super.key, required this.folderId, required this.root, this.openPickerOnStart = false, this.music = false});
  final int folderId;
  final SafeboxRoot root;

  /// Un dossier de Reçus qui ne contient que de la musique : il s'écoute
  /// comme une liste de lecture.
  final bool music;

  /// Ouvre tout de suite le choix des fichiers (bouton « + » de l'accueil).
  final bool openPickerOnStart;

  @override
  State<SafeboxFolderScreen> createState() => _SafeboxFolderScreenState();
}

class _SafeboxFolderScreenState extends State<SafeboxFolderScreen> with SingleTickerProviderStateMixin {
  SafeboxFolderPage? _page;
  final List<SafeboxFile> _fichiers = [];
  int? _suite;
  bool _chargeSuite = false;
  Object? _erreur;
  StreamSubscription<SafeboxFile>? _abonnement;
  final ScrollController _defilement = ScrollController();

  /// Fichiers sélectionnés (appui long) : la barre d'actions remplace le bouton « + ».
  final Set<int> _choisis = {};

  /// Sous-dossiers sélectionnés, avec ou sans fichiers (31/10/2026).
  final Set<int> _dossiersChoisis = {};

  /// Filtre par type, dans Albums et Partager ; null : tout.
  SafeboxFamily? _filtre;

  /// Filtre par dossier d'origine du téléphone, dans Photos et Vidéos (lot
  /// 10) ; null : tout.
  String? _filtreSource;

  /// « Avec commentaire » : seulement les photos commentées.
  bool _commentees = false;
  bool _choixOuvert = false;

  /// Racine Reçus : « Gardés » et « Pas encore gardés ». Racine Partager d'un
  /// serveur sans Reçus : « Mes envois » et « Reçus » (lot 9).
  TabController? _onglets;

  /// La racine elle-même, pas un de ses sous-dossiers.
  late final bool _estRacine = _c.overview?.rootIds[widget.root] == widget.folderId;
  bool get _recus => widget.root == SafeboxRoot.recus && _estRacine;
  bool get _mesEnvois => widget.root == SafeboxRoot.partager && _estRacine;

  /// « Pas encore gardés · 2 » ; null tant qu'on ne sait pas.
  String? _aGarder;

  /// Le dossier que l'on propose de ranger dans Musique.
  SafeboxFolder? _aRanger;

  SafeboxController get _c => context.read<SafeboxController>();
  bool get _grille =>
      widget.root == SafeboxRoot.photos ||
      widget.root == SafeboxRoot.videos ||
      widget.root == SafeboxRoot.albums ||
      (widget.root == SafeboxRoot.recus && !_estRacine && _fichiers.isNotEmpty && _fichiers.every(safeboxViewable));

  /// Musique (lot 4) : se joue comme une liste de lecture ; ses
  /// sous-dossiers sont des listes.
  bool get _musique =>
      widget.root == SafeboxRoot.musique ||
      widget.music ||
      (widget.root == SafeboxRoot.recus &&
          !_estRacine &&
          _fichiers.length > 1 &&
          _fichiers.every((f) => f.family == SafeboxFamily.audios));
  bool _prepareLecture = false;

  /// Lit les morceaux de [folderId] et de ses sous-dossiers.
  Future<void> _jouerDossier(int folderId, {required bool shuffle, String? title}) async {
    setState(() => _prepareLecture = true);
    try {
      final tous = await _c.filesIn(folderId);
      final audios = [for (final f in tous) if (f.family == SafeboxFamily.audios) f];
      if (!mounted) return;
      if (audios.isEmpty) {
        safeboxSnack(context, context.l10n.safeboxMusicNoSongs);
        return;
      }
      await _c.music.playQueue(audios, shuffle: shuffle, title: title);
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    } finally {
      if (mounted) setState(() => _prepareLecture = false);
    }
  }

  String? get _nomDuDossier {
    final page = _page;
    return page == null ? null : SafeboxController.folderLabel(page.folder, context.l10n);
  }

  /// Photos et vidéos se parcourent par jour.
  bool get _parJour => widget.root == SafeboxRoot.photos || widget.root == SafeboxRoot.videos;

  bool get _selection => _choisis.isNotEmpty || _dossiersChoisis.isNotEmpty;
  List<SafeboxFolder> get _dossiersSelectionnes =>
      [for (final d in _page?.folders ?? const <SafeboxFolder>[]) if (_dossiersChoisis.contains(d.id)) d];
  List<SafeboxFile> get _visibles => _fichiers
      .where((f) =>
          (_filtre == null || f.family == _filtre) &&
          (_filtreSource == null || f.meta?.source == _filtreSource) &&
          (!_commentees || f.note != null))
      .toList();
  List<SafeboxFile> get _selectionnes => _fichiers.where((f) => _choisis.contains(f.id)).toList();

  @override
  void initState() {
    super.initState();
    if (_recus || (_mesEnvois && !_c.hasReceivedRoot)) {
      _onglets = TabController(length: 2, vsync: this)
        ..addListener(() {
          if (_onglets!.indexIsChanging) return;
          if (_selection) _quitterSelection();
          setState(() {});
        });
    }
    _charger();
    if (_recus) unawaited(_compterAGarder());
    _abonnement = _c.uploads.completed.listen((f) {
      if (f.folderId == widget.folderId) _charger();
    });
    _defilement.addListener(() {
      if (_defilement.position.extentAfter < 400) _chargerSuite();
    });
  }

  @override
  void dispose() {
    _abonnement?.cancel();
    _onglets?.dispose();
    _defilement.dispose();
    super.dispose();
  }

  Future<void> _charger() async {
    try {
      final p = await _c.api.fetchSafeboxFolder(widget.folderId);
      if (!mounted) return;
      setState(() {
        _page = p;
        _fichiers
          ..clear()
          ..addAll(p.files);
        _suite = p.nextCursor;
        _erreur = null;
        _choisis.removeWhere((id) => !_fichiers.any((f) => f.id == id));
        _dossiersChoisis.removeWhere((id) => !p.folders.any((d) => d.id == id));
      });
      if (_recus) unawaited(_proposerDeRanger(p.folders));
      if (widget.openPickerOnStart && !_choixOuvert) {
        _choixOuvert = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _ajouterFichiers();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _erreur = e);
    }
  }

  // ── Reçus ────────────────────────────────────────────────────────────────

  static const _cleLaisses = 'safebox_received_left_v1';

  /// Un dossier de musique qui vient d'arriver : le ranger dans Musique ? Une
  /// seule proposition à la fois, jamais deux fois pour le même dossier.
  Future<void> _proposerDeRanger(List<SafeboxFolder> dossiers) async {
    final laisses = (await SharedPreferences.getInstance()).getStringList(_cleLaisses) ?? const [];
    if (!mounted) return;
    setState(() => _aRanger = _c.overview?.rootIds[SafeboxRoot.musique] == null
        ? null
        : dossiers
            .where((d) => (d.summary?.isMusic ?? false) && d.summary!.files > 1 && !laisses.contains('${d.id}'))
            .firstOrNull);
  }

  Future<void> _laisserIci(SafeboxFolder d) async {
    setState(() => _aRanger = null);
    final prefs = await SharedPreferences.getInstance();
    // Les 200 derniers : la liste ne grossit pas sans fin.
    final ids = [...?prefs.getStringList(_cleLaisses), '${d.id}'];
    await prefs.setStringList(_cleLaisses, ids.length > 200 ? ids.sublist(ids.length - 200) : ids);
  }

  Future<void> _compterAGarder() async {
    try {
      _noterAGarder(await _c.receivedShares(pending: true));
    } catch (_) {
      // Sans réseau : l'onglet le dira lui-même, avec « Réessayer ».
    }
  }

  void _noterAGarder(SafeboxReceivedPage p) {
    if (!mounted) return;
    final n = p.shares.length;
    setState(() => _aGarder = n == 0 ? '' : ' · $n${p.nextCursor == null ? '' : '+'}');
  }

  Future<void> _ouvrirDossier(SafeboxFolder d) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SafeboxFolderScreen(
          folderId: d.id,
          root: widget.root,
          music: d.summary?.isMusic ?? (widget.music && widget.root == SafeboxRoot.recus),
        ),
      ),
    );
    if (mounted) await _charger();
  }

  /// Tout le dossier affiché (ses fichiers, pas ses sous-dossiers), pages comprises.
  Future<List<SafeboxFile>> _toutLeDossier() async {
    final tous = [..._fichiers];
    var suite = _suite;
    while (suite != null) {
      final p = await _c.api.fetchSafeboxFolder(widget.folderId, cursor: suite);
      tous.addAll(p.files);
      suite = p.nextCursor;
    }
    return tous;
  }

  Future<void> _chargerSuite() async {
    if (_suite == null || _chargeSuite) return;
    _chargeSuite = true;
    try {
      final p = await _c.api.fetchSafeboxFolder(widget.folderId, cursor: _suite);
      if (!mounted) return;
      setState(() {
        _fichiers.addAll(p.files);
        _suite = p.nextCursor;
      });
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    } finally {
      _chargeSuite = false;
    }
  }

  // ── Ajouter ──────────────────────────────────────────────────────────────

  Future<void> _menuAjouter() async {
    final l10n = context.l10n;
    final choix = await showAppBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: Text(l10n.safeboxAddFiles),
              onTap: () => Navigator.pop(ctx, 'fichiers'),
            ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: Text(l10n.safeboxNewFolder),
              onTap: () => Navigator.pop(ctx, 'dossier'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choix == 'fichiers') await _ajouterFichiers();
    if (choix == 'dossier') await _nouveauDossier();
  }

  Future<void> _nouveauDossier() async {
    final l10n = context.l10n;
    final nom = await safeboxAskName(
      context,
      title: l10n.safeboxNewFolder,
      label: l10n.safeboxFolderName,
      action: l10n.safeboxCreate,
      maxLength: _c.overview?.limits.folderNameMax ?? 80,
    );
    if (nom == null || !mounted) return;
    try {
      await _c.api.createSafeboxFolder(parentId: widget.folderId, name: nom);
      await _charger();
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  Future<void> _ajouterFichiers() async {
    final l10n = context.l10n;
    final page = _page;
    if (page == null) return;
    if (!safeboxPeutAjouter(context)) return;
    // Albums et Partager acceptent tous les types.
    final type = switch (widget.root) {
      SafeboxRoot.photos => FileType.image,
      SafeboxRoot.videos => FileType.video,
      SafeboxRoot.audios || SafeboxRoot.musique => FileType.audio,
      SafeboxRoot.documents || SafeboxRoot.albums || SafeboxRoot.partager || SafeboxRoot.recus => FileType.any,
    };
    final choisis = await pickSafeboxPhoneFiles(context, type: type, askGalleryAccess: widget.root != SafeboxRoot.documents);
    if (choisis == null || !mounted) {
      if (choisis != null) forgetSafeboxPickCopies(choisis);
      return;
    }
    final tri = _c.triage(choisis, page.folder);
    forgetSafeboxPickCopies(tri.rejected.map((r) => r.pick));
    if (tri.rejected.isNotEmpty) {
      final r = tri.rejected.first;
      final message = switch (r.reason) {
        SafeboxRejectReason.wrongFamily =>
          l10n.safeboxWrongFamily(SafeboxController.rootLabel((r.expectedFamily ?? SafeboxFamily.documents).root, l10n)),
        SafeboxRejectReason.tooLarge =>
          l10n.safeboxFileTooLarge(formatBytes(_c.overview?.limits.maxFileBytes ?? 0, l10n)),
        SafeboxRejectReason.empty || SafeboxRejectReason.unreadable => l10n.safeboxEmptyFile,
      };
      safeboxSnack(context, '${r.pick.name} : $message', error: true);
    }
    // Déjà en route (compression longue, envoi en cours) : pas une seconde fois.
    final deja = _c.alreadyInProgress(tri.ok);
    if (deja.isNotEmpty) {
      safeboxSnack(context, l10n.safeboxAlreadyAdding(deja.length, deja.first.name));
      forgetSafeboxPickCopies(deja);
      tri.ok.removeWhere(deja.contains);
    }
    if (tri.ok.isEmpty) return;

    // Original, HD ou Compressé (décision du 24/10/2026), espace compris.
    final qualite = await askSafeboxQuality(context, picks: tri.ok, folder: page.folder);
    if (qualite == null || !mounted) {
      forgetSafeboxPickCopies(tri.ok);
      return;
    }
    // Réglage « Après un ajout » : les photos et vidéos de la galerie quittent
    // le téléphone une fois dans le coffre, jamais avant.
    final effacables = tri.ok.where(_c.phoneTrashable).length;
    // Photos et vidéos qui ne pourront pas quitter le téléphone : dit, plutôt
    // que de les y laisser en silence (11/11/2026).
    final medias = tri.ok.where((p) {
      final f = _c.familyOf(p.name);
      return f == SafeboxFamily.photos || f == SafeboxFamily.videos;
    }).length;
    final restent = medias - effacables;
    final reglage = await SafeboxPhoneCleanup.load();
    if (!mounted) return;
    final supprimer = switch (reglage) {
      SafeboxPhoneCleanup.keep => false,
      SafeboxPhoneCleanup.always => effacables > 0,
      SafeboxPhoneCleanup.ask => effacables > 0 &&
          await askSafeboxPhoneCleanup(context,
              count: effacables, lighter: qualite != SafeboxQuality.original, kept: restent),
    };
    if (!mounted) return;
    // « Toujours », ou « Demander » sans rien à proposer : la fenêtre seule le dit.
    if (restent > 0 && (reglage == SafeboxPhoneCleanup.always || (reglage == SafeboxPhoneCleanup.ask && effacables == 0))) {
      await showSafeboxCleanupNotPossible(context, count: restent);
      if (!mounted) return;
    }
    safeboxSnack(context, l10n.safeboxPreparing);
    final echecs = await _c.addFiles(tri.ok, page.folder, quality: qualite, deleteFromPhone: supprimer);
    if (echecs.isNotEmpty && mounted) {
      safeboxSnack(context, l10n.safeboxCompressionFailed(echecs.length, echecs.first), error: true);
    }
  }

  // ── Fichiers ─────────────────────────────────────────────────────────────

  Future<File?> _telecharger(SafeboxFile f) async {
    final dejaLa = await _c.downloads.cached(f);
    if (dejaLa != null) return dejaLa;
    if (!mounted) return null;
    final futur = _c.downloads.fetch(f);
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _DialogueTelechargement(file: f, futur: futur),
    ));
    try {
      return await futur;
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
      return null;
    }
  }

  Future<void> _ouvrir(SafeboxFile f) async {
    final fichier = await _telecharger(f);
    if (fichier == null || !mounted) return;
    final r = await OpenFilex.open(fichier.path);
    if (r.type != ResultType.done && mounted) safeboxSnack(context, context.l10n.safeboxOpenFailed, error: true);
  }

  /// Une photo ou une vidéo s'ouvre dans la visionneuse du dossier, avec les
  /// autres et leurs commentaires ; les autres fichiers, dans l'application
  /// du téléphone qui sait les lire.
  Future<void> _ouvrirFichier(SafeboxFile f) async {
    // Musique, et ce que l'on a reçu : le morceau joue, puis les suivants.
    if ((_musique || widget.root == SafeboxRoot.recus) && f.family == SafeboxFamily.audios) {
      await _c.music.playQueue(_visibles, start: f, title: _nomDuDossier);
      return;
    }
    if (!safeboxViewable(f)) return _ouvrir(f);
    List<SafeboxFile> medias() => _visibles.where(safeboxViewable).toList();
    final liste = medias();
    var commentaireChange = false;
    await showSafeboxViewer(
      context,
      files: liste,
      initialIndex: liste.indexWhere((x) => x.id == f.id),
      loadMore: () async {
        await _chargerSuite();
        return medias();
      },
      onNoteChanged: () => commentaireChange = true,
    );
    if (commentaireChange && mounted) await _charger();
  }

  Future<void> _commenter(SafeboxFile f) async {
    final r = await showSafeboxNoteEditor(context, f);
    if (r != null && mounted) await _charger();
  }

  Future<void> _exporter(SafeboxFile f) async {
    final fichier = await _telecharger(f);
    if (fichier == null) return;
    await SharePlus.instance.share(ShareParams(files: [XFile(fichier.path)]));
  }

  /// Le fichier part dans les discussions choisies.
  Future<void> _envoyerDansDiscussion(SafeboxFile f) => _envoyerCartes(fichiers: [f]);

  Future<void> _renommerFichier(SafeboxFile f) async {
    final l10n = context.l10n;
    final nom = await safeboxAskName(
      context,
      title: l10n.safeboxRename,
      label: l10n.safeboxFileName,
      action: l10n.safeboxRename,
      initial: f.name,
      maxLength: _c.overview?.limits.fileNameMax ?? 180,
    );
    if (nom == null || nom == f.name || !mounted) return;
    try {
      await _c.api.updateSafeboxFile(f.id, name: nom);
      await _charger();
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  /// Déplace, puis relit le dossier ; « Annuler » le relit aussi.
  Future<bool> _deplacer({
    List<SafeboxFolder> dossiers = const [],
    List<SafeboxFile> fichiers = const [],
    SafeboxFolder? vers,
  }) async {
    final fait = await safeboxMove(
      context,
      folders: dossiers,
      files: fichiers,
      from: widget.folderId,
      root: widget.root,
      to: vers,
      onUndone: () {
        if (mounted) unawaited(_charger());
      },
    );
    if (fait && mounted) await _charger();
    return fait;
  }

  /// Dans un album, sans copie (décision du 24/10/2026) : l'espace ne change pas.
  Future<void> _ajouterAUnAlbum(SafeboxFile f) async {
    final l10n = context.l10n;
    final albums = _c.overview?.rootIds[SafeboxRoot.albums];
    if (albums == null) return;
    final cible = await pickSafeboxDestination(
      context,
      startFolderId: albums,
      currentParentId: -1,
      actionLabel: l10n.safeboxAddToAlbumHere,
    );
    if (cible == null || !mounted) return;
    try {
      await _c.addToAlbum([f], cible.id);
      if (!mounted) return;
      safeboxSnack(context, l10n.safeboxAddedToAlbum);
      await _charger(); // « Aussi dans … » apparaît
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  /// Le même contenu est ailleurs dans le coffre : retirer d'ici seulement
  /// (rien n'est libéré) ou supprimer partout. Null si l'inscrit renonce.
  Future<bool?> _icOuPartout(SafeboxFile f) {
    final l10n = context.l10n;
    final page = _page;
    final ici = page == null ? SafeboxController.rootLabel(widget.root, l10n) : SafeboxController.folderLabel(page.folder, l10n);
    final ailleurs = f.alsoIn.map((p) => SafeboxController.placeLabel(p, l10n)).toSet().join(', ');
    return showAppBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: ctx.text.titleSmall),
              subtitle: Text(l10n.safeboxDeleteWhich),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.remove_circle_outline),
              title: Text(l10n.safeboxDeleteHereOnly(ici)),
              subtitle: Text(l10n.safeboxDeleteHereOnlyHint(ailleurs)),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: ctx.colors.error),
              title: Text(l10n.safeboxDeleteEverywhere, style: TextStyle(color: ctx.colors.error)),
              subtitle: Text(l10n.safeboxDeleteEverywhereHint),
              onTap: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _supprimerFichier(SafeboxFile f) async {
    var partout = false;
    if (f.alsoIn.isNotEmpty) {
      final choix = await _icOuPartout(f);
      if (choix == null || !mounted) return;
      partout = choix;
    }
    try {
      await _c.trashFile(f, everywhere: partout);
      if (mounted) safeboxSnack(context, context.l10n.safeboxMovedToTrash);
      await _charger();
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  Future<void> _menuFichier(SafeboxFile f) async {
    final l10n = context.l10n;
    final action = await showAppBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: ctx.text.titleSmall)),
            const Divider(height: 1),
            ListTile(leading: const Icon(Icons.open_in_new), title: Text(l10n.safeboxOpen), onTap: () => Navigator.pop(ctx, 'ouvrir')),
            if (f.family == SafeboxFamily.audios) ...safeboxQueueTiles(ctx),
            if (f.received != null)
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: Text(l10n.safeboxSeeInChat),
                onTap: () => Navigator.pop(ctx, 'discussion'),
              ),
            if (f.family == SafeboxFamily.photos)
              ListTile(
                leading: const Icon(Icons.add_comment_outlined),
                title: Text(f.note == null ? l10n.safeboxNoteAdd : l10n.safeboxNoteEdit),
                onTap: () => Navigator.pop(ctx, 'commentaire'),
              ),
            ListTile(
              leading: const Icon(Icons.collections_bookmark_outlined),
              title: Text(l10n.safeboxAddToAlbum),
              onTap: () => Navigator.pop(ctx, 'album'),
            ),
            ListTile(leading: const Icon(Icons.send_outlined), title: Text(l10n.safeboxSendToChat), onTap: () => Navigator.pop(ctx, 'envoyer')),
            ListTile(leading: const Icon(Icons.ios_share), title: Text(l10n.safeboxExport), onTap: () => Navigator.pop(ctx, 'exporter')),
            ListTile(leading: const Icon(Icons.edit_outlined), title: Text(l10n.safeboxRename), onTap: () => Navigator.pop(ctx, 'renommer')),
            ListTile(leading: const Icon(Icons.drive_file_move_outlined), title: Text(l10n.safeboxMove), onTap: () => Navigator.pop(ctx, 'deplacer')),
            ListTile(
              leading: Icon(Icons.delete_outline, color: ctx.colors.error),
              title: Text(l10n.safeboxDelete, style: TextStyle(color: ctx.colors.error)),
              onTap: () => Navigator.pop(ctx, 'supprimer'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'ouvrir':
        await _ouvrirFichier(f);
      case kSafeboxQueueNext || kSafeboxQueueAdd:
        await safeboxEnqueue(context, [f], next: action == kSafeboxQueueNext);
      case 'discussion':
        await safeboxOpenOrigin(context, f.received!);
      case 'commentaire':
        await _commenter(f);
      case 'album':
        await _ajouterAUnAlbum(f);
      case 'envoyer':
        await _envoyerDansDiscussion(f);
      case 'exporter':
        await _exporter(f);
      case 'renommer':
        await _renommerFichier(f);
      case 'deplacer':
        await _deplacer(fichiers: [f]);
      case 'supprimer':
        await _supprimerFichier(f);
    }
  }

  // ── Sélection ────────────────────────────────────────────────────────────

  void _basculer(SafeboxFile f) => setState(() {
        if (!_choisis.remove(f.id)) _choisis.add(f.id);
      });

  void _basculerDossier(SafeboxFolder d) => setState(() {
        if (!_dossiersChoisis.remove(d.id)) _dossiersChoisis.add(d.id);
      });

  void _quitterSelection() => setState(() {
        _choisis.clear();
        _dossiersChoisis.clear();
      });

  String _titreDossier(AppLocalizations l10n) {
    final page = _page;
    return page == null ? SafeboxController.rootLabel(widget.root, l10n) : SafeboxController.folderLabel(page.folder, l10n);
  }

  /// La feuille « Télécharger » : la sélection, ou tout le dossier.
  Future<void> _versLeTelephone({List<SafeboxFile> selection = const []}) async {
    final l10n = context.l10n;
    final choix = await showSafeboxDownloadSheet(context, selection: selection, folderName: _titreDossier(l10n));
    if (choix == null || !mounted) return;
    try {
      final fichiers = choix.wholeFolder ? await _toutLeDossier() : selection;
      if (fichiers.isEmpty || !mounted) return;
      // Nom du téléchargement (et du ZIP) : « Kribi 2026 », ou « Kribi 2026 · 5 sélectionnés ».
      final titre = choix.wholeFolder
          ? _titreDossier(l10n)
          : '${_titreDossier(l10n)} · ${l10n.safeboxSelectedCount(fichiers.length)}';
      _c.exports.start(fichiers, target: choix.target, title: titre);
      _quitterSelection();
      safeboxSnack(context, l10n.safeboxDownloadStarted);
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  Future<void> _envoyerSelection() => _envoyerCartes(dossiers: _dossiersSelectionnes, fichiers: _selectionnes);

  /// « Envoyer l'album » du menu ⋮ : ce dossier, avec ses sous-dossiers.
  Future<void> _envoyerLeDossier() async {
    final dossier = _page?.folder;
    if (dossier != null) await _envoyerCartes(dossiers: [dossier]);
  }

  /// Envoie des dossiers (tout leur contenu, sous-dossiers compris) et des
  /// fichiers choisis à part, dans les mêmes discussions : une carte par
  /// dossier, au nom du dossier, une pour les fichiers ; au-delà de 500
  /// fichiers, la carte se découpe (« Kribi · 1/3 »). Une coupure au milieu
  /// laisse l'écran du choix ouvert : réessayer n'envoie que ce qui manque.
  Future<void> _envoyerCartes({List<SafeboxFolder> dossiers = const [], List<SafeboxFile> fichiers = const []}) async {
    final l10n = context.l10n;
    // Le dossier d'où vient chaque carte : elle arrive avec ses sous-dossiers
    // (un serveur sans Reçus ne sait pas les transmettre).
    final origines = <SafeboxFolder?>[];
    final morceaux = <(String?, List<SafeboxFile>)>[];
    var decoupe = false;
    void ajouter(SafeboxFolder? d, String? nom, List<SafeboxFile> lot) {
      final parts = safeboxShareParts([(nom, lot)]);
      morceaux.addAll(parts);
      if (parts.length > 1) decoupe = true;
      origines.addAll([for (final _ in parts) _c.hasReceivedRoot ? d : null]);
    }

    try {
      for (final d in dossiers) {
        ajouter(d, SafeboxController.folderLabel(d, l10n), await _c.filesIn(d.id));
      }
      ajouter(null, fichiers.length > 1 ? _titreDossier(l10n) : null, fichiers);
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
      return;
    }
    if (!mounted) return;
    if (morceaux.isEmpty) {
      safeboxSnack(context, l10n.safeboxFolderEmpty);
      return;
    }
    final tous = [for (final (_, lot) in morceaux) ...lot];
    // Ce qui est déjà parti : « morceau:discussion ». Gardé d'un essai à l'autre.
    final partis = <String>{};
    final retenusDe = <int, List<SafeboxFile>>{};
    final n = await sendSafeboxToConversations(
      context,
      file: tous.first,
      others: tous.length - 1,
      folder: dossiers.length == 1 && fichiers.isEmpty
          ? (
              name: SafeboxController.folderLabel(dossiers.single, l10n),
              files: tous,
              asIs: _c.hasReceivedRoot && tous.any((f) => f.folderId != dossiers.single.id),
            )
          : null,
      parts: decoupe ? morceaux.length : 0,
      unprotected: safeboxUnprotectedNames([for (final f in tous) (name: f.name, family: f.family)]),
      send: (ctx, ids, noSave) async {
        // Une vidéo H.265 qu'un membre ne lirait pas : demandée une par une,
        // une seule fois.
        for (final (i, (_, lot)) in morceaux.indexed) {
          if (retenusDe.containsKey(i)) continue;
          final retenus = <SafeboxFile>[];
          for (final f in lot) {
            if (!ctx.mounted) return null;
            if (await confirmSafeboxHevcSend(ctx, f, ids)) retenus.add(f);
          }
          retenusDe[i] = retenus;
        }
        final envoye = await safeboxSendParts(
          parts: morceaux.length,
          conversationIds: ids,
          done: partis,
          send: (i, conv) async {
            final retenus = retenusDe[i]!;
            if (retenus.isNotEmpty) {
              await _c.sendToConversations(retenus, [conv],
                  album: origines[i], title: morceaux[i].$1, noSave: noSave);
            }
          },
        );
        return envoye && retenusDe.values.any((r) => r.isNotEmpty) ? ids.length : null;
      },
    );
    if (n == null || !mounted) return;
    _quitterSelection();
    await _charger();
  }

  /// « Tout sélectionner » : tout le dossier, pas seulement les fichiers déjà
  /// affichés (les dossiers se chargent par pages de 100).
  Future<void> _toutSelectionner() async {
    try {
      final tous = await _toutLeDossier();
      if (!mounted) return;
      setState(() {
        _fichiers
          ..clear()
          ..addAll(tous);
        _suite = null;
        _choisis.addAll(_visibles.map((f) => f.id));
        _dossiersChoisis.addAll(_page?.folders.map((d) => d.id) ?? const <int>[]);
      });
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  Future<void> _ajouterSelectionAUnAlbum() async {
    final l10n = context.l10n;
    final albums = _c.overview?.rootIds[SafeboxRoot.albums];
    if (albums == null) return;
    final cible = await pickSafeboxDestination(
      context,
      startFolderId: albums,
      currentParentId: -1,
      actionLabel: l10n.safeboxAddToAlbumHere,
    );
    if (cible == null || !mounted) return;
    try {
      await _c.addToAlbum(_selectionnes, cible.id);
      if (!mounted) return;
      safeboxSnack(context, l10n.safeboxAddedToAlbum);
      _quitterSelection();
      await _charger();
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  Future<void> _deplacerSelection() async {
    if (await _deplacer(dossiers: _dossiersSelectionnes, fichiers: _selectionnes) && mounted) _quitterSelection();
  }

  Future<void> _supprimerSelection() async {
    final fichiers = _selectionnes;
    final dossiers = _dossiersSelectionnes;
    if (fichiers.isEmpty && dossiers.isEmpty) return;
    var partout = false;
    final ailleurs = fichiers.where((f) => f.alsoIn.isNotEmpty).toList();
    if (ailleurs.isNotEmpty) {
      final choix = await _icOuPartout(ailleurs.first);
      if (choix == null || !mounted) return;
      partout = choix;
    }
    try {
      for (final d in dossiers) {
        await _c.api.trashSafeboxFolder(d.id);
      }
      for (final f in fichiers) {
        await _c.trashFile(f, everywhere: partout);
      }
      if (dossiers.isNotEmpty) unawaited(_c.refreshOverview());
      if (mounted) safeboxSnack(context, context.l10n.safeboxMovedToTrash);
      _quitterSelection();
      await _charger();
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
      await _charger();
    }
  }

  // ── Sous-dossiers ────────────────────────────────────────────────────────

  Future<void> _menuDossier(SafeboxFolder d) async {
    final l10n = context.l10n;
    final action = await showAppBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (d.summary?.isMusic ?? _musique)
              ListTile(
                leading: const Icon(Icons.play_arrow_rounded),
                title: Text(l10n.safeboxShareListen),
                onTap: () => Navigator.pop(ctx, 'ecouter'),
              ),
            if (d.summary?.isMusic ?? _musique) ...safeboxQueueTiles(ctx),
            if (d.received != null)
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: Text(l10n.safeboxSeeInChat),
                onTap: () => Navigator.pop(ctx, 'discussion'),
              ),
            // Tout le dossier en une seule carte, comme « Envoyer l'album » du menu ⋮.
            ListTile(
              leading: const Icon(Icons.send_outlined),
              title: Text(widget.root == SafeboxRoot.albums ? l10n.safeboxSendAlbum : l10n.safeboxSendFolder),
              onTap: () => Navigator.pop(ctx, 'envoyer'),
            ),
            ListTile(leading: const Icon(Icons.edit_outlined), title: Text(l10n.safeboxRename), onTap: () => Navigator.pop(ctx, 'renommer')),
            ListTile(leading: const Icon(Icons.drive_file_move_outlined), title: Text(l10n.safeboxMove), onTap: () => Navigator.pop(ctx, 'deplacer')),
            ListTile(
              leading: Icon(Icons.delete_outline, color: ctx.colors.error),
              title: Text(l10n.safeboxDelete, style: TextStyle(color: ctx.colors.error)),
              onTap: () => Navigator.pop(ctx, 'supprimer'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    try {
      switch (action) {
        case 'ecouter':
          await _jouerDossier(d.id, shuffle: false, title: d.name);
          return;
        case kSafeboxQueueNext || kSafeboxQueueAdd:
          final morceaux = await _c.filesIn(d.id);
          if (mounted) await safeboxEnqueue(context, morceaux, next: action == kSafeboxQueueNext, title: d.name);
          return;
        case 'discussion':
          await safeboxOpenOrigin(context, d.received!);
          return;
        case 'envoyer':
          await _envoyerCartes(dossiers: [d]);
          return;
        case 'renommer':
          final nom = await safeboxAskName(
            context,
            title: l10n.safeboxRename,
            label: l10n.safeboxFolderName,
            action: l10n.safeboxRename,
            initial: d.name ?? '',
            maxLength: _c.overview?.limits.folderNameMax ?? 80,
          );
          if (nom == null || nom == d.name) return;
          await _c.api.updateSafeboxFolder(d.id, name: nom);
        case 'deplacer':
          await _deplacer(dossiers: [d]);
          return;
        case 'supprimer':
          await _c.api.trashSafeboxFolder(d.id);
          if (mounted) safeboxSnack(context, l10n.safeboxMovedToTrash);
          unawaited(_c.refreshOverview());
      }
      await _charger();
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  // ── Affichage ────────────────────────────────────────────────────────────

  void _toucherFichier(SafeboxFile f) => _selection ? _basculer(f) : _ouvrirFichier(f);

  Widget _tuile(SafeboxFile f) => SafeboxGridTile(
        file: f,
        selecting: _selection,
        selected: _choisis.contains(f.id),
        onTap: () => _toucherFichier(f),
        onLongPress: () => _basculer(f),
      );

  SliverGridDelegate get _grilleDelegue => const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: AppSpacing.xs,
        crossAxisSpacing: AppSpacing.xs,
      );

  /// Les fichiers : par jour (photos, vidéos), en grille (albums), ou en liste.
  Widget _titreMusique(String texte) => Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.md, AppSpacing.xl, AppSpacing.sm),
        child: Text(texte, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
      );

  /// Musique : les sous-dossiers en cartes de listes de lecture, et
  /// « Nouvelle liste ».
  List<Widget> _listesDeLecture(AppLocalizations l10n, List<SafeboxFolder> dossiers) => [
        SliverToBoxAdapter(child: _titreMusique(l10n.safeboxMusicPlaylists)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          sliver: SliverGrid.count(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 0.95,
            children: [
              for (final d in dossiers)
                SafeboxPlaylistCard(
                  name: d.name ?? '',
                  onOpen: () => _ouvrirDossier(d),
                  onPlay: () => _jouerDossier(d.id, shuffle: false, title: d.name),
                  onMenu: () => _menuDossier(d),
                  onLongPress: () => _basculerDossier(d),
                ),
              SafeboxNewPlaylistCard(onTap: _nouveauDossier),
            ],
          ),
        ),
      ];

  List<Widget> _fichiersEnSlivers(AppLocalizations l10n) {
    final fichiers = _visibles;
    if (_grille && _parJour) {
      return [
        for (final g in safeboxGroupByDay(fichiers)) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
              child: Text(safeboxDayLabel(context, g.day), style: context.text.titleSmall),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            sliver: SliverGrid.builder(
              gridDelegate: _grilleDelegue,
              itemCount: g.files.length,
              itemBuilder: (_, i) => _tuile(g.files[i]),
            ),
          ),
        ],
      ];
    }
    if (_grille) {
      return [
        SliverPadding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          sliver: SliverGrid.builder(
            gridDelegate: _grilleDelegue,
            itemCount: fichiers.length,
            itemBuilder: (_, i) => _tuile(fichiers[i]),
          ),
        ),
      ];
    }
    return [
      SliverList.builder(
        itemCount: fichiers.length,
        itemBuilder: (_, i) {
          final f = fichiers[i];
          return ListTile(
            selected: _choisis.contains(f.id),
            leading: _selection
                ? Checkbox(value: _choisis.contains(f.id), onChanged: (_) => _basculer(f))
                : SafeboxFileThumb(file: f),
            title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text([
                  formatBytes(f.plainBytes, l10n),
                  if (f.quality == SafeboxQuality.hd) l10n.safeboxQualityHd,
                  if (f.quality == SafeboxQuality.compressed) l10n.safeboxQualityCompressed,
                  safeboxDate(context, f.createdAt),
                ].join(' · ')),
                if (f.received != null) SafeboxReceivedFrom(origin: f.received!),
                if (f.lost) const SafeboxLostBadge(),
                if (f.note != null) SafeboxNoteLine(note: f.note!),
                if (f.alsoIn.isNotEmpty)
                  Text(
                    l10n.safeboxAlsoIn(SafeboxController.placeLabel(f.alsoIn.first, l10n)),
                    style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                  ),
                if (_mesEnvois)
                  _EtatEnvoi(sent: f.sent)
                else if (f.sent != null)
                  SafeboxSentBadge(sent: f.sent!),
              ],
            ),
            trailing: _selection
                ? null
                : _mesEnvois && f.sent == null
                    ? FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                        ),
                        onPressed: () => _envoyerDansDiscussion(f),
                        child: Text(l10n.safeboxSend),
                      )
                    : IconButton(icon: const Icon(Icons.more_vert), onPressed: () => _menuFichier(f)),
            onTap: () => _toucherFichier(f),
            onLongPress: () => _basculer(f),
          );
        },
      ),
    ];
  }

  /// « Avec commentaire », quand une photo du dossier en a un. Choisi, il
  /// charge d'abord tout le dossier : le filtre ne manque aucune photo.
  Widget? _puceCommentees(AppLocalizations l10n) {
    if (!_commentees && !_fichiers.any((f) => f.note != null)) return null;
    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.sm),
      child: FilterChip(
        avatar: const Icon(Icons.chat_bubble_outline, size: 16),
        label: Text(l10n.safeboxFilterWithNote),
        selected: _commentees,
        onSelected: (oui) async {
          if (oui && _suite != null) {
            try {
              final tous = await _toutLeDossier();
              if (!mounted) return;
              setState(() {
                _fichiers
                  ..clear()
                  ..addAll(tous);
                _suite = null;
              });
            } catch (e) {
              if (mounted) safeboxShowError(context, e);
              return;
            }
          }
          if (mounted) setState(() => _commentees = oui);
        },
      ),
    );
  }

  Widget _barreFiltres(List<Widget> puces) => SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xs),
          children: puces,
        ),
      );

  /// Filtre par dossier d'origine, quand Photos ou Vidéos en mélange
  /// plusieurs (« Appareil photo · 912 », « WhatsApp · 328 »).
  Widget? _filtresSource(AppLocalizations l10n) {
    if (!_parJour) return null;
    final commentees = _puceCommentees(l10n);
    final parSource = <String, int>{};
    for (final f in _fichiers) {
      final src = f.meta?.source;
      if (src != null) parSource[src] = (parSource[src] ?? 0) + 1;
    }
    if (parSource.isEmpty || (parSource.length < 2 && parSource.values.first == _fichiers.length)) {
      return commentees == null ? null : _barreFiltres([commentees]);
    }
    final sources = parSource.keys.toList()..sort((a, b) => parSource[b]!.compareTo(parSource[a]!));
    Widget puce(String? src, String label) => Padding(
          padding: const EdgeInsets.only(right: AppSpacing.sm),
          child: ChoiceChip(
            label: Text(label),
            selected: _filtreSource == src,
            onSelected: (_) => setState(() => _filtreSource = src),
          ),
        );
    return _barreFiltres([
      ?commentees,
      puce(null, l10n.safeboxFilterAll),
      for (final src in sources) puce(src, '${safeboxPhoneFolderLabel(l10n, src)} · ${parSource[src]}'),
    ]);
  }

  /// Filtre par type, quand le dossier en mélange plusieurs (Albums, Partager).
  Widget? _filtres(AppLocalizations l10n) {
    if (_parJour) return _filtresSource(l10n);
    if (widget.root != SafeboxRoot.albums && widget.root != SafeboxRoot.partager && widget.root != SafeboxRoot.recus) {
      return null;
    }
    final commentees = widget.root == SafeboxRoot.albums ? _puceCommentees(l10n) : null;
    final familles = _fichiers.map((f) => f.family).toSet();
    if (familles.length < 2) return commentees == null ? null : _barreFiltres([commentees]);
    Widget puce(SafeboxFamily? f, String label) => Padding(
          padding: const EdgeInsets.only(right: AppSpacing.sm),
          child: ChoiceChip(
            label: Text(label),
            selected: _filtre == f,
            onSelected: (_) => setState(() => _filtre = f),
          ),
        );
    return _barreFiltres([
      ?commentees,
      puce(null, l10n.safeboxFilterAll),
      for (final f in SafeboxFamily.values)
        if (familles.contains(f)) puce(f, SafeboxController.rootLabel(f.root, l10n)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = context.watch<SafeboxController>();
    final page = _page;
    final envois = c.uploads.jobs
        .where((j) => j.folderId == widget.folderId && j.state != SafeboxUploadState.completed)
        .toList();
    final filtres = page == null ? null : _filtres(l10n);

    return PopScope(
      canPop: !_selection,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _selection) _quitterSelection();
      },
      child: Scaffold(
        appBar: _selection
            ? AppBar(
                leading: IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close),
                  onPressed: _quitterSelection,
                ),
                title: Text(l10n.safeboxSelectedCount(_choisis.length + _dossiersChoisis.length)),
                actions: [
                  TextButton(
                    onPressed: _toutSelectionner,
                    child: Text(l10n.safeboxSelectAll),
                  ),
                ],
              )
            : AppBar(
                title: Text(_titreDossier(l10n)),
                bottom: _onglets == null
                    ? null
                    : TabBar(
                        controller: _onglets,
                        tabs: _recus
                            ? [
                                Tab(text: '${l10n.safeboxReceivedTabKept}${_nombreGardes(page)}'),
                                Tab(text: '${l10n.safeboxReceivedTabPending}${_aGarder ?? ''}'),
                              ]
                            : [
                                // Sans nombre : « Mes envois · 1 » se lisait « 1 personne ».
                                Tab(text: l10n.safeboxShareTabSent),
                                Tab(text: l10n.safeboxShareTabReceived),
                              ],
                      ),
                actions: [
                  if (c.uploads.jobs.isNotEmpty)
                    IconButton(
                      tooltip: l10n.safeboxTabTransfers,
                      icon: const Icon(Icons.swap_vert),
                      onPressed: () => showSafeboxTransfers(context),
                    ),
                  if (page != null && _fichiers.isNotEmpty)
                    PopupMenuButton<String>(
                      onSelected: (v) {
                        if (v == 'telecharger') _versLeTelephone();
                        if (v == 'envoyer') _envoyerLeDossier();
                      },
                      itemBuilder: (_) => [
                        // Un album ou un sous-dossier : tout part en une seule carte.
                        if (page.folder.depth > 0)
                          PopupMenuItem(
                            value: 'envoyer',
                            child: ListTile(
                              leading: const Icon(Icons.send_outlined),
                              title: Text(widget.root == SafeboxRoot.albums ? l10n.safeboxSendAlbum : l10n.safeboxSendFolder),
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        PopupMenuItem(
                          value: 'telecharger',
                          child: ListTile(
                            leading: const Icon(Icons.download_outlined),
                            title: Text(l10n.safeboxDownloadFolderAction),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
        // Rien ne s'ajoute à la main dans Reçus : il se remplit en gardant.
        floatingActionButton: page == null || _selection || _recus || _onglets?.index == 1
            ? null
            : FloatingActionButton(
                heroTag: 'coffre_dossier_${widget.folderId}',
                onPressed: _menuAjouter,
                tooltip: l10n.safeboxAddFiles,
                child: const Icon(Icons.add),
              ),
        bottomNavigationBar: SafeboxBottomBar(other: _selection ? _barreSelection(l10n) : null),
        body: _onglets == null
            ? _corps(l10n, page, envois, filtres)
            : TabBarView(
                controller: _onglets,
                children: [
                  _corps(l10n, page, envois, filtres),
                  if (_recus)
                    SafeboxReceivedList(
                      pending: true,
                      onLoaded: _noterAGarder,
                      onKept: _charger,
                    )
                  else
                    const SafeboxReceivedList(),
                ],
              ),
      ),
    );
  }

  /// « Gardés · 3 », « Gardés · 100+ ».
  String _nombreGardes(SafeboxFolderPage? page) {
    final n = (page?.folders.length ?? 0) + _fichiers.length;
    return page == null || n == 0 ? '' : ' · $n${_suite == null ? '' : '+'}';
  }

  Future<void> _rangerDansMusique(SafeboxFolder d) async {
    final musique = _c.overview?.rootIds[SafeboxRoot.musique];
    if (musique == null) return;
    await _deplacer(
      dossiers: [d],
      vers: SafeboxFolder(id: musique, parentId: null, root: SafeboxRoot.musique, name: null, depth: 0),
    );
  }

  /// En tête de « Mes envois » : l'explication, puis, quand des fichiers ont
  /// été téléchargés par tous, la place à libérer et « Supprimer ».
  Widget _enTeteMesEnvois(AppLocalizations l10n) {
    final recusParTous = _fichiers.where((f) => f.sent?.receivedByAll ?? false).toList();
    // Un contenu encore ailleurs dans le coffre ne libère rien.
    final aLiberer = recusParTous.where((f) => f.alsoIn.isEmpty).fold<int>(0, (s, f) => s + f.storedBytes);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          safeboxShareInfoLine(context, l10n.safeboxShareSentInfo),
          if (_c.overview?.rootIds[SafeboxRoot.recus] case final recus?)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(0, 44), padding: EdgeInsets.zero),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => SafeboxFolderScreen(folderId: recus, root: SafeboxRoot.recus)),
                ),
                icon: const Icon(Icons.move_to_inbox_outlined, size: 18),
                label: Text(l10n.safeboxReceivedMovedHere),
              ),
            ),
          if (recusParTous.isNotEmpty) ...[
            AppSpacing.vGapSm,
            Material(
              color: context.colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.brLg,
                side: BorderSide(color: context.colors.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: context.semantic.successContainer,
                      child: Icon(Icons.check, color: context.semantic.success),
                    ),
                    AppSpacing.hGapMd,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.safeboxShareAllReceived(recusParTous.length), style: context.text.titleSmall),
                          Text(l10n.safeboxShareToFree(formatBytes(aLiberer, l10n)),
                              style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        foregroundColor: context.colors.error,
                        side: BorderSide(color: context.colors.error.withValues(alpha: 0.4)),
                      ),
                      onPressed: () => _supprimerRecusParTous(recusParTous),
                      child: Text(l10n.safeboxDelete),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Supprime de Partager ce que tout le monde a déjà ; l'inscrit le décide lui-même.
  Future<void> _supprimerRecusParTous(List<SafeboxFile> fichiers) async {
    final l10n = context.l10n;
    final ok = await safeboxConfirm(
      context,
      message: l10n.safeboxShareDeleteAllReceived(fichiers.length),
      action: l10n.safeboxDelete,
    );
    if (!ok || !mounted) return;
    try {
      for (final f in fichiers) {
        await _c.trashFile(f);
      }
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
    if (mounted) await _charger();
  }

  /// Le contenu du dossier ; dans Partager, le premier onglet (« Mes envois »).
  Widget _corps(AppLocalizations l10n, SafeboxFolderPage? page, List<SafeboxUploadJob> envois, Widget? filtres) {
    return _erreur != null && page == null
        ? Center(
            child: Padding(
              padding: AppSpacing.card,
              child: TextButton(onPressed: _charger, child: Text(l10n.safeboxRetry)),
            ),
          )
        : page == null
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _charger,
                child: CustomScrollView(
                  controller: _defilement,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (_mesEnvois) SliverToBoxAdapter(child: _enTeteMesEnvois(l10n)),
                    if (_recus)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: safeboxShareInfoLine(context, l10n.safeboxReceivedKeptInfo),
                        ),
                      ),
                    if (_recus && !_selection)
                      if (_aRanger case final d?)
                        SliverToBoxAdapter(
                          child: SafeboxTidyCard(
                            name: d.name ?? '',
                            onTidy: () => _rangerDansMusique(d),
                            onLeave: () => _laisserIci(d),
                          ),
                        ),
                    if (filtres != null) SliverToBoxAdapter(child: filtres),
                    if (_musique && !_selection)
                      SliverToBoxAdapter(
                        child: SafeboxMusicHeader(
                          busy: _prepareLecture,
                          showHint: page.folder.isRoot,
                          onPlayAll: () => _jouerDossier(widget.folderId, shuffle: false, title: _nomDuDossier),
                          onShuffle: () => _jouerDossier(widget.folderId, shuffle: true, title: _nomDuDossier),
                          onAdd: _ajouterFichiers,
                        ),
                      ),
                    if (_musique && !_selection) ..._listesDeLecture(l10n, page.folders),
                    // Le build écoute le contrôleur : l'avancement se rafraîchit.
                    SliverList.list(children: [
                      for (final p in _c.preparations)
                        if (p.folderId == widget.folderId) _LignePreparation(preparation: p),
                    ]),
                    if (envois.isNotEmpty)
                      SliverList.list(children: [for (final j in envois) _LigneEnvoiDossier(job: j)]),
                    // Les sous-dossiers se sélectionnent comme les fichiers : appui
                    // long, puis toucher pour en ajouter ; leur menu reste au ⋮.
                    SliverList.list(children: [
                      for (final d in _musique && !_selection ? const <SafeboxFolder>[] : page.folders)
                        ListTile(
                          leading: d.summary == null
                              ? Icon(Icons.folder_outlined, color: context.colors.primary)
                              : SafeboxReceivedFolderIcon(summary: d.summary!),
                          title: Text(d.name ?? ''),
                          subtitle: d.summary == null ? null : SafeboxReceivedDetail(folder: d),
                          selected: _dossiersChoisis.contains(d.id),
                          trailing: _selection
                              ? Checkbox(value: _dossiersChoisis.contains(d.id), onChanged: (_) => _basculerDossier(d))
                              : IconButton(icon: const Icon(Icons.more_vert), onPressed: () => _menuDossier(d)),
                          onLongPress: () => _basculerDossier(d),
                          onTap: _selection
                              ? () => _basculerDossier(d)
                              : () => _ouvrirDossier(d),
                        ),
                    ]),
                    if (page.folders.isEmpty && _fichiers.isEmpty && envois.isEmpty)
                      _musique
                          ? SliverToBoxAdapter(
                              child: page.folder.isRoot
                                  ? const SizedBox.shrink()
                                  : Padding(
                                      padding: AppSpacing.card,
                                      child: Text(l10n.safeboxMusicNoSongs,
                                          textAlign: TextAlign.center,
                                          style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
                                    ),
                            )
                          : SliverFillRemaining(hasScrollBody: false, child: _Vide(l10n: l10n, recus: _recus))
                    else ...[
                      if (_musique && _fichiers.isNotEmpty && !_selection)
                        SliverToBoxAdapter(child: _titreMusique(l10n.safeboxMusicTracks)),
                      ..._fichiersEnSlivers(l10n),
                    ],
                    const SliverToBoxAdapter(child: SizedBox(height: 96)),
                  ],
                ),
              );
  }

  /// Télécharger · Envoyer · Album · Déplacer · Supprimer (et « Plus » pour un
  /// seul fichier : renommer, commenter, ouvrir avec…).
  Widget _barreSelection(AppLocalizations l10n) {
    final selection = _selectionnes;
    final avecDossiers = _dossiersChoisis.isNotEmpty;
    final taille = selection.fold<int>(0, (s, f) => s + f.plainBytes);
    Widget action(IconData icone, String label, VoidCallback? onTap, {Color? couleur}) => Expanded(
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadius.brMd,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icone, color: couleur ?? context.colors.primary),
                  AppSpacing.vGapXs,
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall?.copyWith(color: couleur ?? context.colors.onSurface)),
                ],
              ),
            ),
          ),
        );
    return SafeArea(
      child: Material(
        color: context.colors.surface,
        elevation: 3,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xs),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                avecDossiers
                    ? [
                        l10n.safeboxFoldersCount(_dossiersChoisis.length),
                        if (selection.isNotEmpty) l10n.safeboxFilesCount(selection.length),
                      ].join(' · ')
                    : '${l10n.safeboxSelectedCount(selection.length)} · ${formatBytes(taille, l10n)}',
                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
              ),
              // Avec des dossiers : envoyer, déplacer, supprimer.
              Row(
                children: [
                  if (!avecDossiers)
                    action(Icons.download_outlined, l10n.safeboxDownload, () => _versLeTelephone(selection: selection)),
                  action(Icons.send_outlined, l10n.safeboxSendToChat, _envoyerSelection),
                  if (!avecDossiers)
                    action(Icons.collections_bookmark_outlined, l10n.safeboxAddToAlbum, _ajouterSelectionAUnAlbum),
                  action(Icons.drive_file_move_outlined, l10n.safeboxMove, _deplacerSelection),
                  action(Icons.delete_outline, l10n.safeboxDelete, _supprimerSelection, couleur: context.colors.error),
                  if (!avecDossiers && selection.length == 1)
                    action(Icons.more_horiz, MaterialLocalizations.of(context).moreButtonTooltip, () {
                      final f = selection.single;
                      _quitterSelection();
                      _menuFichier(f);
                    }),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ce qu'est devenu un fichier de Partager : « Pas encore envoyé »,
/// « Etchome n'a pas encore téléchargé » (discussion à deux), « Envoyé dans
/// Famille Ngono · téléchargé par 5 sur 8 ». Le nom seul suivi de
/// « personne n'a… » se lisait comme une contradiction.
class _EtatEnvoi extends StatelessWidget {
  const _EtatEnvoi({required this.sent});
  final SafeboxSent? sent;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = sent;
    TextStyle? style(Color c) => context.text.bodySmall?.copyWith(color: c, fontWeight: FontWeight.w500);
    if (s == null) return Text(l10n.safeboxShareNotSent, style: style(context.colors.onSurfaceVariant));
    // Serveur d'avant le lot 9 : pas de discussion ni de « reçu par ».
    if (s.received == null || s.lastConversationId == null) return SafeboxSentBadge(sent: s);
    return SafeboxConversationName(
      conversationId: s.lastConversationId,
      builder: (context, nom, groupe) {
        // Une seule personne : on la nomme. Envoyé dans plusieurs discussions,
        // les chiffres valent pour toutes.
        if (nom != null && groupe == false && s.shares == 1 && s.recipients == 1) {
          return s.receivedByAll
              ? Text(l10n.safeboxShareStatusPersonDone(nom), style: style(context.semantic.success))
              : Text(l10n.safeboxShareStatusPersonNone(nom), style: style(context.semantic.warning));
        }
        final discussion = nom ?? l10n.safeboxShareConvFallback;
        if (s.receivedByAll) return Text(l10n.safeboxShareStatusAll(discussion), style: style(context.semantic.success));
        if (s.received == 0) return Text(l10n.safeboxShareStatusNone(discussion), style: style(context.semantic.warning));
        return Text(l10n.safeboxShareStatusSome(discussion, s.received!, s.recipients), style: style(context.colors.primary));
      },
    );
  }
}

class _Vide extends StatelessWidget {
  const _Vide({required this.l10n, this.recus = false});
  final AppLocalizations l10n;
  final bool recus;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(AppSpacing.xxxl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(recus ? Icons.move_to_inbox_outlined : Icons.folder_open_outlined, size: 56, color: context.colors.outlineVariant),
            AppSpacing.vGapMd,
            Text(recus ? l10n.safeboxReceivedKeptEmpty : l10n.safeboxFolderEmpty, style: context.text.titleMedium),
            AppSpacing.vGapXs,
            Text(recus ? l10n.safeboxReceivedKeptEmptyHint : l10n.safeboxFolderEmptyHint,
                textAlign: TextAlign.center, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
          ],
        ),
      );
}

/// Un fichier en préparation (compression) : il n'est pas encore dans la
/// liste des envois, mais l'inscrit voit qu'il avance.
class _LignePreparation extends StatelessWidget {
  const _LignePreparation({required this.preparation});
  final SafeboxPreparation preparation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = preparation.progress;
    return ListTile(
      leading: SizedBox(width: 32, height: 32, child: CircularProgressIndicator(value: p, strokeWidth: 3)),
      title: Text(preparation.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(p == null ? l10n.safeboxPreparing : l10n.safeboxCompressing((p * 100).floor())),
    );
  }
}

class _LigneEnvoiDossier extends StatelessWidget {
  const _LigneEnvoiDossier({required this.job});
  final SafeboxUploadJob job;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final enCours = job.state == SafeboxUploadState.running;
    final texte = switch (job.state) {
      SafeboxUploadState.running => l10n.safeboxUploadRunning((job.progress * 100).floor()),
      SafeboxUploadState.waitingNetwork => l10n.safeboxUploadWaitingNetwork,
      SafeboxUploadState.failed => safeboxUploadErrorText(context, job.errorCode),
      _ => l10n.safeboxUploadQueued,
    };
    return ListTile(
      leading: SizedBox(
        width: 32,
        height: 32,
        child: CircularProgressIndicator(value: enCours ? job.progress : null, strokeWidth: 3),
      ),
      title: Text(job.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(texte,
          style: TextStyle(color: job.state == SafeboxUploadState.failed ? context.colors.error : null)),
      onTap: () => showSafeboxTransfers(context),
    );
  }
}

class _DialogueTelechargement extends StatefulWidget {
  const _DialogueTelechargement({required this.file, required this.futur});
  final SafeboxFile file;
  final Future<File> futur;

  @override
  State<_DialogueTelechargement> createState() => _DialogueTelechargementState();
}

class _DialogueTelechargementState extends State<_DialogueTelechargement> {
  @override
  void initState() {
    super.initState();
    // Une seule fois : le dialogue se ferme quand le téléchargement se termine,
    // réussi ou non (l'erreur est affichée par l'écran du dossier).
    widget.futur.whenComplete(() {
      if (mounted) Navigator.of(context).pop();
    }).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final progres = context.watch<SafeboxController>().downloads.progressOf(widget.file.id);
    return AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.file.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          AppSpacing.vGapMd,
          LinearProgressIndicator(value: progres),
          AppSpacing.vGapSm,
          Text(context.l10n.safeboxDownloading(((progres ?? 0) * 100).floor())),
        ],
      ),
    );
  }
}
