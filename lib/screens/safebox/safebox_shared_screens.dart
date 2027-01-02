//  Les écrans ouverts depuis la carte d'un partage (lot 9, maquettes
//  « PartageFichier » et « PartageAlbum » du 24/10/2026) : un fichier seul ou
//  un élément d'un lot (aperçu, qui l'a envoyé, « Télécharger et lire »,
//  « Garder dans mon coffre »), et un lot (la grille avec un filtre par type,
//  « Garder dans mon coffre », « Tout télécharger »). Les deux rappellent
//  que le contenu reste disponible tant que l'expéditeur le garde, et la
//  limite de téléchargements.

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../l10n/app_localizations.dart';
import '../../talky_api_client.dart';
import '../../widgets/common/app_avatar.dart';
import 'safebox_download_sheet.dart';
import 'safebox_grid.dart';
import 'safebox_keep_sheet.dart';
import 'safebox_music_widgets.dart';
import 'safebox_share_widgets.dart';
import 'safebox_shared_listen.dart';
import 'safebox_viewer_screen.dart';
import 'safebox_widgets.dart';
import '../../core/config/textes_canal.dart';

/// Au-delà, « Wi-Fi conseillé ».
const int _gros = 50 << 20;

/// Les erreurs d'un téléchargement ou d'un « Garder » reçus.
void _erreurPartage(BuildContext context, Object e) {
  final l10n = context.l10n;
  if (e is TalkyException && e.code == 'SAFEBOX_QUOTA_EXCEEDED') {
    safeboxSnack(context, l10n.safeboxQuotaExceededCanal, error: true);
  } else {
    safeboxShowError(context, e);
  }
}

/// « Chiffré. Disponible tant que Clarisse le garde dans son coffre-fort. »
class _Rappel extends StatelessWidget {
  const _Rappel({required this.sender});
  final String sender;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        color: context.semantic.brandContainer,
        child: Row(
          children: [
            Icon(Icons.lock_outline, size: 16, color: context.colors.primary),
            AppSpacing.hGapSm,
            Expanded(
              child: Text(context.l10n.safeboxSharedAvailableWhile(sender), style: context.text.bodySmall),
            ),
          ],
        ),
      );
}

String _expediteur(AppLocalizations l10n, SafeboxShareInfo? info) =>
    info?.sender?.name ?? l10n.safeboxSharedSender;

// ── Un fichier ───────────────────────────────────────────────────────────────

/// Un fichier reçu : celui d'un partage simple, ou un élément d'un lot ([item]).
class SafeboxSharedFileScreen extends StatefulWidget {
  const SafeboxSharedFileScreen({super.key, required this.shareId, this.title, this.blur, this.item});

  final int shareId;
  final String? title;

  /// Mini-image floue du message, affichée avant l'aperçu net.
  final String? blur;

  /// Un élément d'un lot ; null pour le fichier d'un partage simple.
  final SafeboxShareItem? item;

  @override
  State<SafeboxSharedFileScreen> createState() => _SafeboxSharedFileScreenState();
}

class _SafeboxSharedFileScreenState extends State<SafeboxSharedFileScreen> {
  SafeboxShareInfo? _info;
  bool _charge = false;
  bool _surLeTelephone = false;

  /// Déjà dans les fichiers du téléphone (pas seulement dans l'espace privé).
  bool _enregistre = false;
  bool _occupe = false;

  /// Gardé pendant cet écran : l'élément d'un lot ne se relit pas tout seul.
  bool _garde = false;

  SafeboxController get _c => context.read<SafeboxController>();
  SafeboxShareItem? get _element => widget.item ?? _info?.asItem();

  @override
  void initState() {
    super.initState();
    _info = _c.shareInfoCached(widget.shareId);
    _charger();
  }

  Future<void> _charger({bool refresh = false}) async {
    SafeboxShareInfo? info;
    try {
      info = await _c.shareInfo(widget.shareId, refresh: refresh);
      // La carte d'abord : un échec en lisant le téléphone ne doit pas faire
      // oublier qu'elle est sans enregistrement.
      if (mounted) setState(() => _info = info);
      final element = widget.item ?? info?.asItem();
      final local = element != null && element.available && await _c.hasReceivedItem(element);
      final enregistre = element != null && await _c.received.location(-element.localId) != null;
      if (!mounted) return;
      setState(() {
        _surLeTelephone = local;
        _enregistre = enregistre;
        _charge = true;
      });
    } catch (e) {
      if (mounted) setState(() => _charge = true);
    }
  }

  Future<void> _telecharger() async {
    final element = _element;
    if (element == null) return;
    final l10n = context.l10n;
    setState(() => _occupe = true);
    try {
      final r = await _c.fetchReceivedItem(element);
      if (!mounted) return;
      setState(() {
        _surLeTelephone = true;
        _enregistre = !r.saveFailed;
      });
      if (r.published) safeboxSnack(context, l10n.safeboxSavedToDownloads);
      if (r.saveFailed) safeboxSnack(context, l10n.safeboxSaveToDownloadsFailed, error: true);
      // Une photo ou une vidéo se regarde dans la visionneuse.
      if (safeboxViewable(element.asFile())) return;
      final ouvert = await _c.received.open(r.location, element.mime);
      if (!ouvert && mounted) safeboxSnack(context, l10n.safeboxOpenFailed, error: true);
    } on TalkyException catch (e) {
      if (!mounted) return;
      if (e.code == 'SAFEBOX_SHARE_REVOKED') {
        await _charger(refresh: true);
      } else {
        _erreurPartage(context, e);
      }
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  /// Dans la visionneuse : rien n'arrive dans les fichiers du téléphone.
  /// Sans enregistrement : écran protégé.
  Future<void> _voir() async {
    final element = _element;
    if (element == null) return;
    await safeboxWithScreenProtection(
      _info?.savingBlocked ?? false,
      () => showSafeboxViewer(
        context,
        files: [element.asFile()],
        initialIndex: 0,
        showNotes: false,
        download: (_) => _c.openReceivedItem(element),
        openWith: !(_info?.savingBlocked ?? false),
      ),
    );
    unawaited(_c.releaseReceivedCopies());
    if (mounted) await _charger();
  }

  Future<void> _garder() async {
    final element = _element;
    if (element == null) return;
    setState(() => _occupe = true);
    try {
      if (!await safeboxKeepShareFile(context, widget.shareId, itemId: element.id)) return;
      if (!mounted) return;
      _garde = true;
      await _charger(refresh: true);
    } on TalkyException catch (e) {
      if (!mounted) return;
      if (e.code == 'SAFEBOX_SHARE_REVOKED') {
        await _charger(refresh: true);
      } else {
        _erreurPartage(context, e);
      }
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final info = _info;
    final element = _element;
    final c = context.watch<SafeboxController>();
    final progres = element == null ? null : c.downloads.progressOf(element.localId);
    final disponible = element != null && element.available && (info?.available ?? true);
    final dejaGarde = _garde || element?.savedFileId != null;
    final visible = disponible && !element.lost && safeboxViewable(element.asFile());
    // Sans enregistrement (22/12/2026) : ni « Garder », ni « Télécharger »
    // d'une photo ou d'une vidéo ; un document ou un audio s'ouvre comme avant.
    final bloque = info?.savingBlocked ?? false;
    final protege = bloque && element != null && safeboxNoSaveProtects(element.family);
    final meta = element?.meta;
    final duree = meta?.durationLabel;
    final nom = element?.name ?? widget.title ?? '';
    final flou = safeboxDecodeBlur(widget.blur);
    final expediteur = _expediteur(l10n, info);
    final detail = element == null
        ? null
        : [
            safeboxSizeAndQuality(l10n, formatBytes(element.plainBytes, l10n), element.quality),
            ?duree,
            if (meta?.pages != null) l10n.safeboxMetaPages(meta!.pages!),
          ].join(' · ');

    return Scaffold(
      appBar: AppBar(title: Text(l10n.safeboxSharedFileTitle)),
      body: !_charge && info == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                AspectRatio(
                  aspectRatio: 16 / 10,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (flou != null) SafeboxBlur(bytes: flou) else ColoredBox(color: context.semantic.brandContainer),
                      if (element != null && disponible && element.previewUrl != null)
                        SafeboxFileThumb(file: element.asFile(), fill: true)
                      else if (flou == null && element != null)
                        Center(child: Icon(safeboxRootIcon(element.family.root), size: 56, color: context.colors.primary)),
                      if (element?.family == SafeboxFamily.videos)
                        Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), shape: BoxShape.circle),
                            child: const Padding(
                              padding: EdgeInsets.all(AppSpacing.md),
                              child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 32),
                            ),
                          ),
                        ),
                      if (duree != null)
                        Positioned(right: AppSpacing.md, bottom: AppSpacing.md, child: SafeboxImageLabel(duree)),
                      if (visible) Positioned.fill(child: Material(type: MaterialType.transparency, child: InkWell(onTap: _voir))),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(nom, style: context.text.titleLarge),
                      if (detail != null) ...[
                        AppSpacing.vGapXs,
                        Text(detail, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
                      ],
                      AppSpacing.vGapMd,
                      Row(
                        children: [
                          AppAvatar(imageUrl: info?.sender?.avatarUrl, name: expediteur, size: 40),
                          AppSpacing.hGapSm,
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l10n.safeboxSharedBy(expediteur), style: context.text.titleSmall),
                                if (info?.createdAt != null)
                                  Text(safeboxDate(context, info!.createdAt),
                                      style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _Rappel(sender: expediteur),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!disponible)
                        Text(
                          info?.removedByModeration == true
                              ? l10n.safeboxShareRemovedByModeration
                              : info?.revokedBySender == true
                                  ? l10n.safeboxShareRevoked
                                  : l10n.safeboxSharedUnavailable,
                          style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                        )
                      else if (element.lost)
                        Text(l10n.safeboxShareLost, style: context.text.bodyMedium?.copyWith(color: context.colors.error))
                      else ...[
                        if (progres != null) ...[
                          LinearProgressIndicator(value: progres),
                          AppSpacing.vGapSm,
                        ],
                        if (visible) ...[
                          FilledButton.icon(
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                            onPressed: _voir,
                            icon: const Icon(Icons.visibility_outlined),
                            label: Text(l10n.safeboxSharedView),
                          ),
                          if (!_enregistre && !protege) ...[
                            AppSpacing.vGapSm,
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                              onPressed: _occupe ? null : _telecharger,
                              icon: const Icon(Icons.download_rounded),
                              label: Text(l10n.safeboxDownload),
                            ),
                          ],
                        ] else
                          FilledButton.icon(
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                            onPressed: _occupe ? null : _telecharger,
                            icon: Icon(_surLeTelephone ? Icons.open_in_new : Icons.download_rounded),
                            label: Text(_surLeTelephone ? l10n.safeboxOpen : l10n.safeboxSharedDownloadPlay),
                          ),
                        AppSpacing.vGapSm,
                        if (bloque)
                          const SizedBox.shrink()
                        else if (dejaGarde)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.check_circle, size: 18, color: context.semantic.success),
                              AppSpacing.hGapXs,
                              Text(l10n.safeboxShareSaved, style: context.text.bodyMedium),
                            ],
                          )
                        else
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                            onPressed: _occupe ? null : _garder,
                            icon: const Icon(Icons.lock_outline),
                            label: Text(l10n.safeboxShareSave),
                          ),
                        if (element.plainBytes >= _gros) ...[
                          AppSpacing.vGapSm,
                          Text(
                            l10n.safeboxSharedWifiAdvised(formatBytes(element.plainBytes, l10n)),
                            textAlign: TextAlign.center,
                            style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

// ── Un lot ───────────────────────────────────────────────────────────────────

/// Un album ou une sélection reçus en une seule carte. Dès deux morceaux de
/// musique, il s'écoute comme une liste de lecture, sans rien garder
/// (28/12/2026). Un dossier envoyé avec ses sous-dossiers se parcourt comme
/// chez l'expéditeur : chaque sous-dossier s'ouvre, ou se lit, à part.
class SafeboxSharedAlbumScreen extends StatefulWidget {
  const SafeboxSharedAlbumScreen({
    super.key,
    required this.shareId,
    this.title,
    this.fromChat = false,
    this.autoplay = false,
    this.path = const [],
  });
  final int shareId;

  /// Le nom de l'envoi, ou du sous-dossier affiché.
  final String? title;

  /// Le sous-dossier affiché (`[Gospel]`) ; vide : tout l'envoi.
  final List<String> path;

  /// Ouvert depuis la carte de la discussion.
  final bool fromChat;

  /// « Écouter » sur la carte : la lecture commence dès que la liste est là.
  final bool autoplay;

  @override
  State<SafeboxSharedAlbumScreen> createState() => _SafeboxSharedAlbumScreenState();
}

class _SafeboxSharedAlbumScreenState extends State<SafeboxSharedAlbumScreen> {
  SafeboxShareInfo? _info;
  List<SafeboxShareItem>? _elements;
  Object? _erreur;
  SafeboxFamily? _filtre;
  bool _occupe = false;

  /// Sans réseau : seulement les morceaux copiés sur le téléphone.
  bool _horsLigne = false;
  late bool _aLancer = widget.autoplay;

  SafeboxController get _c => context.read<SafeboxController>();

  @override
  void initState() {
    super.initState();
    _info = _c.shareInfoCached(widget.shareId);
    _charger();
  }

  Future<void> _charger({bool refresh = false}) async {
    try {
      final info = await _c.shareInfo(widget.shareId, refresh: refresh);
      final elements = info == null ? const <SafeboxShareItem>[] : await _c.shareItems(widget.shareId);
      if (!mounted) return;
      setState(() {
        _info = info;
        _elements = elements;
        _erreur = null;
        _horsLigne = false;
      });
      if (info != null && info.available) unawaited(_c.offline.scan(info, _audios));
      _lancer();
    } catch (e) {
      // Sans réseau, ce qui a été copié sur le téléphone s'écoute quand même.
      final copie = _elements == null && SafeboxPlayFailure.of(e) == SafeboxPlayFailure.network
          ? await _c.offlineShare(widget.shareId)
          : null;
      if (!mounted) return;
      setState(() {
        _erreur = e;
        if (copie == null) return;
        _info = copie.info;
        _elements = copie.items;
        _horsLigne = true;
      });
      if (copie != null) _lancer();
    }
  }

  /// Le réseau est peut-être revenu ; sinon la copie reste affichée.
  Future<void> _reessayer() async {
    setState(() {
      _elements = null;
      _erreur = null;
    });
    await _charger();
  }

  void _lancer() {
    if (!_aLancer) return;
    _aLancer = false;
    if (_audiosIci.isNotEmpty) _ecouter();
  }

  /// Les morceaux de tout l'envoi : ce que copie « Écouter sans connexion ».
  List<SafeboxShareItem> get _audios => _morceauxDe(_disponibles);

  /// Ceux que l'on peut jouer ici, sous-dossiers compris, dans l'ordre.
  List<SafeboxShareItem> get _audiosIci => _morceauxDe(_ici);

  static List<SafeboxShareItem> _morceauxDe(List<SafeboxShareItem> elements) => [
        for (final e in elements)
          if (e.family == SafeboxFamily.audios) e,
      ];

  /// Est-ce dans le sous-dossier [chemin], ou plus bas ?
  static bool _sous(List<String> chemin, SafeboxShareItem e) =>
      e.path.length >= chemin.length && listEquals(e.path.sublist(0, chemin.length), chemin);

  /// Les éléments disponibles du sous-dossier affiché, et de ceux dedans.
  List<SafeboxShareItem> get _ici => [for (final e in _disponibles) if (_sous(widget.path, e)) e];

  /// Les sous-dossiers directs de celui affiché, dans l'ordre de l'expéditeur.
  List<({String nom, List<String> chemin, List<SafeboxShareItem> elements})> get _sousDossiers {
    final n = widget.path.length;
    final parNom = <String, List<SafeboxShareItem>>{};
    for (final e in _ici) {
      if (e.path.length > n) (parNom[e.path[n]] ??= []).add(e);
    }
    return [for (final d in parNom.entries) (nom: d.key, chemin: [...widget.path, d.key], elements: d.value)];
  }

  /// Une liste de lecture à partir de deux morceaux ; sans réseau, dès le
  /// premier : il n'y a rien d'autre à montrer.
  bool get _ecoutable => _audiosIci.length >= 2 || _horsLigne;

  void _ecouter({SafeboxShareItem? start, bool shuffle = false, List<SafeboxShareItem>? liste, String? nom}) =>
      unawaited(_c.music.playQueue(
        [for (final e in liste ?? _audiosIci) e.asFile()],
        start: start?.asFile(),
        shuffle: shuffle,
        title: nom ?? widget.path.lastOrNull ?? _info?.name ?? widget.title,
      ));

  Future<void> _ouvrirSousDossier(String nom, List<String> chemin) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SafeboxSharedAlbumScreen(shareId: widget.shareId, title: nom, path: chemin),
      ),
    );
    // Gardé depuis le sous-dossier : l'état se relit.
    if (mounted && !_horsLigne) await _charger(refresh: true);
  }

  List<SafeboxShareItem> get _disponibles => (_elements ?? const []).where((e) => e.available && !e.lost).toList();

  Future<void> _garder() async {
    setState(() => _occupe = true);
    try {
      final garde = await safeboxKeepShare(
        context,
        _info!,
        items: _elements,
        // Ouvert sur une liste : elle seule est cochée.
        only: widget.path.isEmpty ? null : {for (final e in _ici) e.id},
      );
      if (garde && mounted) await _charger(refresh: true);
    } on TalkyException catch (e) {
      if (!mounted) return;
      if (e.code == 'SAFEBOX_SHARE_REVOKED') {
        await _charger(refresh: true);
      } else {
        _erreurPartage(context, e);
      }
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _toutTelecharger(String titre) async {
    final l10n = context.l10n;
    final fichiers = [for (final e in _ici) e.asFile()];
    if (fichiers.isEmpty) return;
    final choix = await showSafeboxDownloadSheet(context, selection: const [], folderName: titre);
    if (choix == null || !mounted) return;
    _c.exports.start(fichiers, target: choix.target, title: titre);
    safeboxSnack(context, l10n.safeboxDownloadStarted);
  }

  /// Une photo ou une vidéo s'ouvre dans la visionneuse, avec les autres
  /// éléments affichés ; le reste, sur sa fiche.
  void _ouvrirElement(SafeboxShareItem e) {
    if (!e.available) {
      safeboxSnack(context, context.l10n.safeboxSharedUnavailable);
      return;
    }
    if (safeboxViewable(e.asFile())) {
      final medias = [
        for (final x in _elements ?? const <SafeboxShareItem>[])
          if (listEquals(x.path, widget.path) && x.available && safeboxViewable(x.asFile()) && (_filtre == null || x.family == _filtre)) x,
      ];
      final parId = {for (final x in medias) x.localId: x};
      // Gardés hors de la zone d'actions, qui disparaît avec les barres.
      final gardes = <int>{};
      final publies = <int>{};
      // Sans enregistrement : pas d'actions sous l'élément, écran protégé.
      final bloque = _info?.savingBlocked ?? false;
      unawaited(safeboxWithScreenProtection(
        bloque,
        () => showSafeboxViewer(
          context,
          files: [for (final x in medias) x.asFile()],
          initialIndex: medias.indexWhere((x) => x.localId == e.localId),
          showNotes: false,
          download: (f) => _c.openReceivedItem(parId[f.id]!),
          openWith: !bloque,
          footerBuilder: bloque
              ? null
              : (_, f) => _ActionsRecu(
                    key: ValueKey(f.id),
                    shareId: widget.shareId,
                    item: parId[f.id]!,
                    kept: gardes,
                    published: publies,
                  ),
        ),
      ).then((_) {
        // Enregistrés sur le téléphone : la copie privée, gardée le temps de
        // les regarder, ne sert plus.
        for (final id in publies) {
          unawaited(_c.downloads.evict(id));
        }
        unawaited(_c.releaseReceivedCopies());
        if (mounted) _charger(refresh: true);
      }));
      return;
    }
    _ouvrirFiche(e);
  }

  void _ouvrirFiche(SafeboxShareItem e) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => SafeboxSharedFileScreen(shareId: widget.shareId, item: e)),
      );

  Widget? _filtres(AppLocalizations l10n, List<SafeboxShareItem> elements) {
    final parType = <SafeboxFamily, int>{};
    for (final e in elements) {
      parType[e.family] = (parType[e.family] ?? 0) + 1;
    }
    if (parType.length < 2) return null;
    Widget puce(SafeboxFamily? f, String label) => Padding(
          padding: const EdgeInsets.only(right: AppSpacing.sm),
          child: ChoiceChip(label: Text(label), selected: _filtre == f, onSelected: (_) => setState(() => _filtre = f)),
        );
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xs),
        children: [
          puce(null, '${l10n.safeboxFilterAll} · ${elements.length}'),
          for (final f in SafeboxFamily.values)
            if (parType.containsKey(f)) puce(f, '${SafeboxController.rootLabel(f.root, l10n)} · ${parType[f]}'),
        ],
      ),
    );
  }

  Widget _titre(String texte) => Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.md, AppSpacing.xl, AppSpacing.sm),
        child: Text(texte, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
      );

  /// De la musique : des cartes de listes de lecture, comme dans Musique. Le
  /// reste : des dossiers.
  List<Widget> _sousDossiersEnSlivers(
    AppLocalizations l10n,
    List<({String nom, List<String> chemin, List<SafeboxShareItem> elements})> dossiers,
  ) {
    String detail(List<SafeboxShareItem> e, {required bool musique}) =>
        safeboxContentLabel(l10n, folders: 0, files: e.length, music: musique);
    final listes = [for (final d in dossiers) if (d.elements.every((e) => e.family == SafeboxFamily.audios)) d];
    final autres = [for (final d in dossiers) if (!listes.contains(d)) d];
    return [
      if (listes.isNotEmpty) ...[
        SliverToBoxAdapter(child: _titre(l10n.safeboxMusicPlaylists)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          sliver: SliverGrid.count(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 0.95,
            children: [
              for (final d in listes)
                SafeboxPlaylistCard(
                  name: d.nom,
                  detail: detail(d.elements, musique: true),
                  onOpen: () => _ouvrirSousDossier(d.nom, d.chemin),
                  onPlay: () => _ecouter(liste: d.elements, nom: d.nom),
                ),
            ],
          ),
        ),
      ],
      SliverList.list(
        children: [
          for (final d in autres)
            ListTile(
              leading: Icon(Icons.folder_outlined, color: context.colors.primary),
              title: Text(d.nom),
              subtitle: Text(detail(d.elements, musique: false)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _ouvrirSousDossier(d.nom, d.chemin),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final info = _info;
    final elements = _elements;
    final titre = widget.path.lastOrNull ?? info?.name ?? widget.title ?? '';
    final expediteur = _expediteur(l10n, info);
    final disponibles = _ici;
    // Directement dans le dossier affiché ; ses sous-dossiers sont à part.
    final directs = [for (final e in elements ?? const <SafeboxShareItem>[]) if (listEquals(e.path, widget.path)) e];
    final visibles = [for (final e in directs) if (_filtre == null || e.family == _filtre) e];
    final sousDossiers = _sousDossiers;
    final toutGarde = widget.path.isEmpty
        ? info?.allKept ?? false
        : disponibles.isNotEmpty && disponibles.every((e) => e.savedFileId != null);
    final tailleDispo = disponibles.fold<int>(0, (s, e) => s + e.plainBytes);
    final filtres = elements == null ? null : _filtres(l10n, directs);
    // La musique en liste ; le reste (ou un morceau isolé) dans la grille.
    final ecoutable = info != null && info.available && _ecoutable;
    final morceaux = [
      if (ecoutable)
        for (final e in visibles)
          if (e.family == SafeboxFamily.audios) e,
    ];
    final enGrille = ecoutable ? [for (final e in visibles) if (e.family != SafeboxFamily.audios) e] : visibles;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(titre, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (info != null)
              Text(
                [
                  l10n.safeboxSharedFrom(expediteur),
                  if (widget.path.isEmpty) ...[
                    safeboxBatchLabel(l10n, count: info.count, folders: info.folderCount, families: info.families),
                    formatBytes(info.plainBytes, l10n),
                  ] else ...[
                    safeboxContentLabel(l10n,
                        folders: sousDossiers.length,
                        files: disponibles.length,
                        music: disponibles.every((e) => e.family == SafeboxFamily.audios)),
                    formatBytes(tailleDispo, l10n),
                  ],
                ].join(' · '),
                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
      // Le mini-lecteur, au-dessus des boutons. Sans enregistrement, ou sans
      // réseau : ni « Garder », ni « Tout télécharger ».
      bottomNavigationBar: SafeboxBottomBar(
        other: info == null || !info.available || disponibles.isEmpty || info.savingBlocked || _horsLigne
          ? null
          : SafeArea(
              child: Material(
                color: context.colors.surface,
                elevation: 3,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: toutGarde
                                ? Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.check_circle, size: 18, color: context.semantic.success),
                                      AppSpacing.hGapXs,
                                      Flexible(child: Text(l10n.safeboxSharedAllKept, style: context.text.bodyMedium)),
                                    ],
                                  )
                                : OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                                    onPressed: _occupe ? null : _garder,
                                    icon: const Icon(Icons.lock_outline, size: 18),
                                    label: Text(l10n.safeboxShareSave, textAlign: TextAlign.center),
                                  ),
                          ),
                          AppSpacing.hGapSm,
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                              onPressed: () => _toutTelecharger(titre),
                              icon: const Icon(Icons.download_rounded, size: 18),
                              label: Text(l10n.safeboxSharedDownloadAll),
                            ),
                          ),
                        ],
                      ),
                      AppSpacing.vGapSm,
                      Text(
                        [
                          if (!toutGarde) l10n.safeboxSharedKeepAlbumHint(formatBytes(tailleDispo, l10n)),
                        ].join(' '),
                        textAlign: TextAlign.center,
                        style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      ),
      body: _erreur != null && elements == null
          ? Center(child: TextButton(onPressed: _charger, child: Text(l10n.safeboxRetry)))
          : elements == null
              ? const Center(child: CircularProgressIndicator())
              : info == null
                  ? Center(child: Text(l10n.safeboxShareUnavailableHere))
                  : CustomScrollView(
                      slivers: [
                        SliverToBoxAdapter(child: _Rappel(sender: expediteur)),
                        if (_horsLigne)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, 0),
                              child: Row(
                                children: [
                                  Icon(Icons.wifi_off_rounded, size: 18, color: context.colors.onSurfaceVariant),
                                  AppSpacing.hGapSm,
                                  Expanded(child: Text(l10n.safeboxOfflineMode, style: context.text.bodyMedium)),
                                  TextButton(onPressed: _reessayer, child: Text(l10n.safeboxRetry)),
                                ],
                              ),
                            ),
                          ),
                        if (ecoutable)
                          SliverToBoxAdapter(
                            child: SafeboxMusicHeader(
                              showHint: false,
                              onPlayAll: _ecouter,
                              onShuffle: () => _ecouter(shuffle: true),
                            ),
                          )
                        else
                          const SliverToBoxAdapter(child: AppSpacing.vGapMd),
                        // Pour tout l'envoi : dans un sous-dossier, ils prêteraient à confusion.
                        if (ecoutable && !_horsLigne && widget.path.isEmpty)
                          SliverToBoxAdapter(child: SafeboxOfflineCard(info: info, tracks: _audios)),
                        if (widget.path.isEmpty)
                          SliverToBoxAdapter(child: SafeboxSeeInChat(info: info, fromChat: widget.fromChat)),
                        if (!info.available)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              child: Text(
                                info.removedByModeration ? l10n.safeboxShareRemovedByModeration : l10n.safeboxShareRevoked,
                                style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                              ),
                            ),
                          ),
                        if (sousDossiers.isNotEmpty) ..._sousDossiersEnSlivers(l10n, sousDossiers),
                        if (sousDossiers.isNotEmpty && morceaux.isNotEmpty)
                          SliverToBoxAdapter(child: _titre(l10n.safeboxMusicTracks)),
                        if (filtres != null) SliverToBoxAdapter(child: filtres),
                        SliverList.builder(
                          itemCount: morceaux.length,
                          itemBuilder: (_, i) => SafeboxSharedTrackTile(
                            item: morceaux[i],
                            onPlay: () => _ecouter(start: morceaux[i]),
                            onDetails: _horsLigne ? null : () => _ouvrirFiche(morceaux[i]),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.all(AppSpacing.sm),
                          sliver: SliverGrid.builder(
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              mainAxisSpacing: AppSpacing.xs,
                              crossAxisSpacing: AppSpacing.xs,
                            ),
                            itemCount: enGrille.length,
                            itemBuilder: (_, i) {
                              final e = enGrille[i];
                              final tuile = SafeboxGridTile(
                                file: e.asFile(),
                                selecting: false,
                                selected: false,
                                onTap: () => _ouvrirElement(e),
                                onLongPress: () => _ouvrirElement(e),
                              );
                              return e.available ? tuile : Opacity(opacity: 0.4, child: tuile);
                            },
                          ),
                        ),
                      ],
                    ),
    );
  }
}

/// Sous un élément reçu, dans la visionneuse : l'enregistrer sur le téléphone,
/// ou le garder dans mon coffre.
class _ActionsRecu extends StatefulWidget {
  const _ActionsRecu({
    super.key,
    required this.shareId,
    required this.item,
    required this.kept,
    required this.published,
  });
  final int shareId;
  final SafeboxShareItem item;

  /// Ceux gardés ou enregistrés depuis l'ouverture de la visionneuse.
  final Set<int> kept;
  final Set<int> published;

  @override
  State<_ActionsRecu> createState() => _ActionsRecuState();
}

class _ActionsRecuState extends State<_ActionsRecu> {
  late bool _garde = widget.item.savedFileId != null || widget.kept.contains(widget.item.localId);
  bool _enregistre = false;
  bool _occupe = false;
  SafeboxController get _c => context.read<SafeboxController>();

  @override
  void initState() {
    super.initState();
    _c.received.location(-widget.item.localId).then((l) {
      if (mounted && l != null) setState(() => _enregistre = true);
    }, onError: (Object _) {});
  }

  Future<void> _agir(Future<void> Function() action) async {
    setState(() => _occupe = true);
    try {
      await action();
    } on TalkyException catch (e) {
      if (mounted) _erreurPartage(context, e);
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _telecharger() => _agir(() async {
        final l10n = context.l10n;
        final r = await _c.fetchReceivedItem(widget.item, keepPrivateCopy: true);
        if (r.published) widget.published.add(widget.item.localId);
        if (!mounted) return;
        setState(() => _enregistre = !r.saveFailed);
        safeboxSnack(context, r.saveFailed ? l10n.safeboxSaveToDownloadsFailed : l10n.safeboxSavedToDownloads, error: r.saveFailed);
      });

  Future<void> _garder() => _agir(() async {
        if (!safeboxPeutAjouter(context)) return;
        final l10n = context.l10n;
        final f = await _c.saveShare(widget.shareId, itemId: widget.item.id);
        widget.kept.add(widget.item.localId);
        if (!mounted) return;
        setState(() => _garde = true);
        // Par-dessus la visionneuse : où c'est, sans bouton pour la quitter.
        final recus = f.folderId == _c.overview?.rootIds[SafeboxRoot.recus];
        safeboxSnack(context, recus
            ? l10n.safeboxKeptIn(f.name, l10n.safeboxRootReceived)
            : l10n.safeboxShareSavedToast);
      });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Le thème donne toute la largeur aux boutons : ici, ils la partagent.
    final style = TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(0, 48));
    Widget libelle(String texte) => Text(texte, maxLines: 1, overflow: TextOverflow.ellipsis);
    return ColoredBox(
      color: Colors.black54,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            if (!_enregistre)
              Expanded(
                child: TextButton.icon(
                  style: style,
                  onPressed: _occupe ? null : _telecharger,
                  icon: const Icon(Icons.download_rounded),
                  label: libelle(l10n.safeboxDownload),
                ),
              ),
            Expanded(
              child: _garde
                  ? TextButton.icon(
                      style: style,
                      onPressed: null,
                      icon: Icon(Icons.check_circle, color: context.semantic.success),
                      label: Text(l10n.safeboxShareSaved,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
                    )
                  : TextButton.icon(
                      style: style,
                      onPressed: _occupe ? null : _garder,
                      icon: const Icon(Icons.lock_outline),
                      label: libelle(l10n.safeboxShareSave),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
