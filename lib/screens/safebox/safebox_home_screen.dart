//  Le coffre-fort (lot 8, maquettes validées le 24/10/2026) : quatre onglets,
//  Accueil · Fichiers · Partager · Transferts.
//
//  L'accueil réunit les versions A et B des maquettes, sans le bouton
//  « Ajouter des fichiers » du bas de A : la carte de l'espace et sa
//  répartition par dossier, l'état des envois, la carte Partager, les quatre
//  dossiers remplis depuis le téléphone, les albums récents, « Libérer de
//  l'espace » et la corbeille, et un bouton « + ».

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/config/canal_app.dart';
import '../../core/config/textes_canal.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_presenter.dart';
import '../../core/services/billing/entitlement_service.dart';
import '../../core/services/billing/entitlements.dart';
import '../../core/services/safebox/safebox_backup_background.dart';
import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../widgets/billing/paywall_sheet.dart';
import '../../widgets/common/app_bottom_sheet.dart';
import 'safebox_music_widgets.dart';
import 'safebox_backup_screens.dart';
import 'safebox_folder_screen.dart';
import 'safebox_free_up_screen.dart';
import 'safebox_compression_details.dart';
import 'safebox_pin_screens.dart';
import 'safebox_style.dart';
import 'safebox_settings_screen.dart';
import 'safebox_transfers_screen.dart';
import 'safebox_trash_screen.dart';
import 'safebox_usage_screen.dart';
import 'safebox_widgets.dart';
import 'safebox_subscription_screen.dart';

/// Couleur d'un dossier racine dans la barre de l'espace.
Color safeboxRootColor(SafeboxRoot r) => switch (r) {
      SafeboxRoot.photos => AppColors.safeboxPhotos,
      SafeboxRoot.videos => AppColors.safeboxVideos,
      SafeboxRoot.audios => AppColors.safeboxAudios,
      SafeboxRoot.documents => AppColors.safeboxDocuments,
      SafeboxRoot.musique => AppColors.safeboxMusic,
      SafeboxRoot.albums => AppColors.safeboxAlbums,
      SafeboxRoot.partager => AppColors.safeboxShare,
      SafeboxRoot.recus => AppColors.safeboxReceived,
    };

/// Ouvre un dossier racine, puis relit l'espace au retour.
Future<void> _ouvrirRacine(BuildContext context, SafeboxRoot r, {bool ajouter = false}) async {
  final c = context.read<SafeboxController>();
  final id = c.overview?.rootIds[r];
  if (id == null) return;
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => SafeboxFolderScreen(folderId: id, root: r, openPickerOnStart: ajouter)),
  );
  if (context.mounted) await c.refreshOverview();
}

/// Le coffre-fort, en un seul écran (30/10/2026) : l'espace, l'état des envois
/// et de la sauvegarde, les six dossiers, les albums récents. Les transferts
/// s'ouvrent depuis la carte d'état ou l'icône de la barre ; Partager, comme
/// les autres dossiers.
class SafeboxHomeScreen extends StatefulWidget {
  const SafeboxHomeScreen({super.key});

  @override
  State<SafeboxHomeScreen> createState() => _SafeboxHomeScreenState();
}

class _SafeboxHomeScreenState extends State<SafeboxHomeScreen> with WidgetsBindingObserver {
  late final SafeboxController _c = context.read<SafeboxController>();

  /// Code PIN (21/12/2026) : le déverrouillage est prolongé chaque minute tant
  /// que l'accueil du coffre est dans la pile (donc tant qu'un écran du coffre
  /// est ouvert) ; il tombe 5 minutes après qu'on l'a quitté.
  Timer? _prolonger;
  bool _demandeEnCours = false;

  /// L'inscrit a fermé l'écran du code : l'accueil montre « Déverrouiller »,
  /// sans le lui reproposer de lui-même.
  bool _refuse = false;

  @override
  void initState() {
    super.initState();
    _c.ensureStarted();
    _c.refreshOverview();
    WidgetsBinding.instance.addObserver(this);
    _c.addListener(_surveiller);
    safeboxUnlock.addListener(_verrouille);
    _prolonger = Timer.periodic(const Duration(minutes: 1), (_) => _c.renewPin());
    // Vue déjà lue avant d'entrer : la musique d'avant revient tout de suite.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _surveiller();
    });
    // Des originaux arrivés pendant que le coffre était fermé.
    WidgetsBinding.instance.addPostFrameCallback((_) => _viderTelephone());
  }

  @override
  void dispose() {
    _prolonger?.cancel();
    safeboxUnlock.removeListener(_verrouille);
    _c.removeListener(_surveiller);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Un écran du coffre s'est vu refuser l'accès (423) : redemander le code.
  void _verrouille() {
    if (safeboxUnlock.locked) _demanderLeCode();
  }

  Future<void> _demanderLeCode() async {
    if (_demandeEnCours || !mounted) return;
    _demandeEnCours = true;
    final ok = await showSafeboxUnlock(context);
    _demandeEnCours = false;
    _refuse = !ok;
    if (ok) await _c.refreshOverview();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _viderTelephone();
  }

  void _surveiller() {
    if (_c.overview != null && _c.unlocked) unawaited(_c.restoreMusic());
    if (_c.phoneTrashReady) _viderTelephone();
    // Le code PIN a disparu sans avoir été retiré depuis cet appareil.
    if (_c.takePinRemovedNotice()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final l10n = context.l10n;
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(l10n.safeboxPinRemovedTitle),
            content: Text(l10n.safeboxPinRemovedBody),
            actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonOk))],
          ),
        );
      });
    }
    // À l'entrée du coffre, une fois la vue d'ensemble lue : le code d'abord.
    if (!_c.unlocked && !_demandeEnCours && !_refuse) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _demanderLeCode());
    }
  }

  /// Les photos et vidéos arrivées dans le coffre quittent le téléphone (réglage
  /// « Après un ajout ») : seulement application ouverte, Android demandant
  /// confirmation.
  Future<void> _viderTelephone() async {
    if (!mounted || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    final n = await _c.emptyPhoneTrash();
    if (n != null && n > 0 && mounted) safeboxSnack(context, context.l10n.safeboxCleanupDone(n));
    // Le même réglage, pour la sauvegarde : ce qui n'a jamais été proposé.
    if (!mounted || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    final m = await _c.proposeRemovalFromPhone(
      confirm: (n, alleges) async =>
          mounted && await askSafeboxBackupRemoval(context, count: n, lighter: alleges),
    );
    if (m != null && m > 0 && mounted) safeboxSnack(context, context.l10n.safeboxFreePhoneDone(m));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: safeboxUnlock, builder: (_, _) => const _Accueil());
}

/// Coffre protégé par un code PIN, pas encore ouvert sur cet appareil.
class _Verrouille extends StatelessWidget {
  const _Verrouille();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xxxl),
      child: Column(
        children: [
          Icon(Icons.lock_outline, size: 56, color: context.colors.primary),
          AppSpacing.vGapLg,
          Text(l10n.safeboxLockedNotice, textAlign: TextAlign.center, style: context.text.titleMedium),
          AppSpacing.vGapLg,
          FilledButton.icon(
            onPressed: () async {
              final c = context.read<SafeboxController>();
              if (await showSafeboxUnlock(context)) await c.refreshOverview();
            },
            icon: const Icon(Icons.lock_open),
            label: Text(l10n.safeboxUnlockButton),
          ),
        ],
      ),
    );
  }
}

class _Accueil extends StatelessWidget {
  const _Accueil();

  Future<void> _ajouter(BuildContext context) async {
    final l10n = context.l10n;
    final vue = context.read<SafeboxController>().overview;
    if (vue == null || !safeboxPeutAjouter(context)) return;
    final r = await showAppBottomSheet<SafeboxRoot>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(l10n.safeboxAddTo, style: ctx.text.titleSmall)),
            const Divider(height: 1),
            for (final r in [SafeboxRoot.albums, SafeboxRoot.partager, ...SafeboxFamily.values.map((f) => f.root), SafeboxRoot.musique])
              if (vue.rootIds[r] != null)
                ListTile(
                  leading: Icon(safeboxRootIcon(r), color: ctx.colors.primary),
                  title: Text(SafeboxController.rootLabel(r, l10n)),
                  onTap: () => Navigator.pop(ctx, r),
                ),
          ],
        ),
      ),
    );
    if (r != null && context.mounted) await _ouvrirRacine(context, r, ajouter: true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = context.watch<SafeboxController>();
    final vue = c.overview;
    final actifs = c.uploads.jobs.where(safeboxUploadActive).length + c.exports.tasks.where((t) => !t.finished).length;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.safeboxTitle),
        actions: [
          IconButton(
            tooltip: l10n.safeboxSettingsTitle,
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => showSafeboxSettings(context),
          ),
          IconButton(
            tooltip: l10n.safeboxTabTransfers,
            icon: Badge(isLabelVisible: actifs > 0, label: Text('$actifs'), child: const Icon(Icons.swap_vert)),
            onPressed: () => showSafeboxTransfers(context),
          ),
        ],
      ),
      bottomNavigationBar: const SafeboxBottomBar(),
      floatingActionButton: vue == null || !c.unlocked
          ? null
          : FloatingActionButton(
              heroTag: 'coffre_ajouter',
              tooltip: l10n.safeboxAddFiles,
              onPressed: () => _ajouter(context),
              child: const Icon(Icons.add),
            ),
      body: RefreshIndicator(
        onRefresh: c.refreshOverview,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(0, AppSpacing.md, 0, 96),
          children: [
            if (vue == null && c.overviewError != null)
              Padding(
                padding: AppSpacing.card,
                child: Text(
                  presenterErreur(l10n, c.overviewError, domaine: ErrorDomain.media),
                  style: context.text.bodyMedium?.copyWith(color: context.colors.error),
                ),
              )
            else if (vue == null)
              const Padding(padding: EdgeInsets.all(AppSpacing.xxxl), child: Center(child: CircularProgressIndicator()))
            else if (!c.unlocked)
              const _Verrouille()
            else ...[
              // Les 7 derniers jours d'une offre payante (22/12/2026).
              if (c.plans case final p? when p.current.endsSoon(DateTime.now()))
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
                  child: SafeboxEndsSoonNotice(plans: p, onTap: () => showSafeboxSubscription(context)),
                ),
              const _AvisSauvegardeArretee(),
              // Lecture seule (lot 4) : ce qui reste permis, et ce qui ne l'est plus.
              if (vue.readOnly)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
                  child: PlusLockedBanner(feature: PlusFeature.safeboxWrite, text: l10n.safeboxReadOnlyBanner),
                ),
              _CarteEspace(quota: vue.quota),
              if (vue.egressMonth case final e?) _CarteTelechargements(egress: e),
              const _CarteEtat(),
              // Android : l'application ne lit pas la galerie : rien à retirer du téléphone.
              if (CanalApp.sauvegardeAutoPermise) const _CarteMemoire(),
              _Titre(l10n.safeboxMyFolders),
              // Musique et Reçus seulement si le serveur les a (migrations 130 et 133).
              _GrilleRacines(roots: [
                for (final r in SafeboxRoot.values)
                  if ((r != SafeboxRoot.musique && r != SafeboxRoot.recus) || vue.rootIds[r] != null) r,
              ]),
              _AlbumsRecents(albumsId: vue.rootIds[SafeboxRoot.albums]),
              const _LignesBas(),
            ],
          ],
        ),
      ),
    );
  }
}

/// Teinte claire d'un dossier racine, lisible sur la carte indigo.
Color _teinteSurIndigo(SafeboxRoot r) => switch (r) {
      SafeboxRoot.photos => const Color(0xFFE8EAF6),
      SafeboxRoot.videos => const Color(0xFF9FA8DA),
      SafeboxRoot.audios => const Color(0xFF7986CB),
      SafeboxRoot.documents => const Color(0xFFB197FC),
      SafeboxRoot.musique => const Color(0xFFFFCC80),
      SafeboxRoot.albums => const Color(0xFFE1BEE7),
      SafeboxRoot.partager => const Color(0xFF80DEEA),
      SafeboxRoot.recus => const Color(0xFFA5D6A7),
    };

/// La carte indigo de l'espace (refonte du 21/12/2026) : ce qui est occupé
/// sur ce qui est offert, une barre par type de fichier, ce qui reste libre,
/// et ce que la compression a fait gagner, en un bouton qui ouvre le détail.
class _CarteEspace extends StatelessWidget {
  const _CarteEspace({required this.quota});
  final SafeboxQuota quota;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final total = quota.quotaBytes <= 0 ? 1 : quota.quotaBytes;
    final parts = [
      for (final r in SafeboxRoot.values)
        if ((quota.byRoot[r]?.bytes ?? 0) > 0) (root: r, bytes: quota.byRoot[r]!.bytes),
    ];
    // Pour mille de l'espace : une part non nulle reste visible.
    final flex = [for (final p in parts) (p.bytes * 1000 / total).round().clamp(4, 1000)];
    final reste = (1000 - flex.fold<int>(0, (s, f) => s + f)).clamp(0, 1000);
    final plan = quota.plus
        ? l10n.safeboxPlanPlus(formatBytes(quota.quotaBytes, l10n))
        : l10n.safeboxPlanFree(formatBytes(quota.quotaBytes, l10n));
    final gain = safeboxCompressionLabel(l10n, quota);
    const blanc = Colors.white;
    return SafeboxCard(
      color: kSafeboxHero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(l10n.safeboxSpaceTitle, style: context.text.bodyMedium?.copyWith(color: kSafeboxHeroMuted)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: blanc.withValues(alpha: 0.14), borderRadius: AppRadius.brPill),
                child: Text(plan, style: context.text.labelMedium?.copyWith(color: blanc, fontWeight: FontWeight.w500)),
              ),
            ],
          ),
          AppSpacing.vGapMd,
          Text.rich(TextSpan(children: [
            TextSpan(
              text: formatBytes(quota.usedBytes, l10n),
              style: context.text.headlineMedium?.copyWith(color: blanc, fontWeight: FontWeight.w700, letterSpacing: -0.5),
            ),
            TextSpan(
              text: ' ${l10n.safeboxQuotaOutOf(formatBytes(quota.quotaBytes, l10n))}',
              style: context.text.titleSmall?.copyWith(color: kSafeboxHeroMuted),
            ),
          ])),
          AppSpacing.vGapMd,
          ClipRRect(
            borderRadius: AppRadius.brPill,
            child: SizedBox(
              height: 10,
              child: Row(
                // Sans enfant, une ColoredBox prend la hauteur minimale : étirée,
                // elle remplit les 10 px de la barre.
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < parts.length; i += 1) ...[
                    if (i > 0) const SizedBox(width: 3),
                    Expanded(flex: flex[i], child: ColoredBox(color: _teinteSurIndigo(parts[i].root))),
                  ],
                  if (reste > 0) Expanded(flex: reste, child: ColoredBox(color: blanc.withValues(alpha: 0.14))),
                ],
              ),
            ),
          ),
          if (parts.isNotEmpty) ...[
            AppSpacing.vGapMd,
            LayoutBuilder(
              builder: (context, c) {
                final largeur = (c.maxWidth - AppSpacing.lg) / 2;
                return Wrap(
                  spacing: AppSpacing.lg,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final p in parts)
                      SizedBox(
                        width: largeur,
                        child: Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(color: _teinteSurIndigo(p.root), shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(SafeboxController.rootLabel(p.root, l10n),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.bodySmall?.copyWith(color: const Color(0xFFE8EAF6))),
                            ),
                            Text(formatBytes(p.bytes, l10n),
                                style: context.text.bodySmall?.copyWith(color: blanc, fontWeight: FontWeight.w500)),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          AppSpacing.vGapMd,
          Divider(height: 1, color: blanc.withValues(alpha: 0.14)),
          AppSpacing.vGapMd,
          Text(l10n.safeboxFreeSpace(formatBytes(quota.freeBytes, l10n)),
              style: context.text.bodySmall?.copyWith(color: kSafeboxHeroMuted)),
          // Ce que la compression a fait gagner : un bouton, le détail à un toucher.
          if (gain != null) ...[
            AppSpacing.vGapSm,
            Material(
              color: blanc.withValues(alpha: 0.14),
              borderRadius: AppRadius.brPill,
              child: InkWell(
                borderRadius: AppRadius.brPill,
                onTap: () => showSafeboxCompressionDetails(context, quota),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(gain,
                            style: context.text.bodySmall?.copyWith(color: blanc, fontWeight: FontWeight.w500)),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.info_outline, size: 18, color: blanc, semanticLabel: l10n.safeboxCompressionTitle),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (quota.overQuota) ...[
            AppSpacing.vGapSm,
            // La date du surplus (nouvelle grille, 60 jours), sinon celle de
            // la fin d'un abonnement.
            _Depassement(purgeAfter: quota.surplusPurgeAt ?? context.watch<EntitlementService>().current.purgeAfter),
          ],
        ],
      ),
    );
  }
}

/// « Téléchargements du mois » (21/12/2026) : un anneau, orange dès 80 %,
/// rouge à 100 % ; un appui ouvre « Ma consommation ».
class _CarteTelechargements extends StatelessWidget {
  const _CarteTelechargements({required this.egress});
  final SafeboxEgressWindow egress;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final limite = egress.limitBytes;
    final couleur = safeboxEgressColor(context, egress);
    final ratio = egress.ratio;
    final detail = limite == null
        ? l10n.safeboxDownloadsMonthNoLimitDetail(formatBytes(egress.usedBytes, l10n))
        : l10n.safeboxDownloadsMonthDetail(
            formatBytes(egress.usedBytes, l10n), formatBytes(limite, l10n), safeboxDayMonth(l10n, egress.resetsAt));
    return SafeboxCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: () => showSafeboxUsage(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.lg, AppSpacing.md, AppSpacing.lg),
          child: Row(
            children: [
              SizedBox(
                width: 56,
                height: 56,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.expand(
                      child: CircularProgressIndicator(
                        value: ratio ?? 0,
                        strokeWidth: 6,
                        strokeCap: StrokeCap.round,
                        color: couleur,
                        backgroundColor: context.colors.surfaceContainerHighest,
                      ),
                    ),
                    if (ratio != null)
                      Text('${(egress.usedBytes * 100 / limite!).round()} %',
                          style: context.text.labelMedium?.copyWith(color: couleur, fontWeight: FontWeight.w700))
                    else
                      Icon(Icons.download_outlined, color: couleur),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.safeboxDownloadsMonthTitle, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(detail, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: context.colors.outline),
            ],
          ),
        ),
      ),
    );
  }
}

/// L'état des envois : en échec, en attente du réseau, en cours, en pause, ou
/// tout est en sécurité. Un appui ouvre les transferts.
/// L'état du coffre en une carte : les envois (qui ouvrent les transferts),
/// puis la sauvegarde automatique.
class _CarteEtat extends StatelessWidget {
  const _CarteEtat();

  @override
  Widget build(BuildContext context) {
    // Rien en route : la ligne des envois n'apprend rien (« Tous vos fichiers
    // sont en sécurité ») ; les transferts restent à l'icône du haut. L'attente
    // du Wi-Fi est dite par la ligne de la sauvegarde.
    final calme = context.select<SafeboxController, bool>((c) => c.uploads.jobs.every(
        (j) => j.state == SafeboxUploadState.completed || j.state == SafeboxUploadState.waitingWifi));
    return _Carte(
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!calme) ...[
            const _LigneEnvois(),
            if (CanalApp.sauvegardeAutoPermise)
              Divider(height: 1, indent: AppSpacing.md, endIndent: AppSpacing.md, color: context.colors.outlineVariant),
          ],
          // Pas de sauvegarde automatique sur Android (CanalApp.sauvegardeAutoPermise).
          if (CanalApp.sauvegardeAutoPermise) const _LigneSauvegarde(),
        ],
      ),
    );
  }
}

class _LigneEnvois extends StatelessWidget {
  const _LigneEnvois();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final jobs = context.watch<SafeboxController>().uploads.jobs;
    int n(SafeboxUploadState s) => jobs.where((j) => j.state == s).length;
    final enCours =
        jobs.where((j) => j.state == SafeboxUploadState.running || j.state == SafeboxUploadState.queued).toList();
    final total = enCours.fold<int>(0, (s, j) => s + j.storedSize);
    final envoye = enCours.fold<int>(0, (s, j) => s + j.sentBytes);
    final (IconData icone, Color couleur, Color fond, String titre, String detail) = n(SafeboxUploadState.failed) > 0
        ? (Icons.error_outline, context.colors.error, context.colors.errorContainer,
            l10n.safeboxStatusFailed(n(SafeboxUploadState.failed)), l10n.safeboxStatusOpen)
        : n(SafeboxUploadState.waitingNetwork) > 0
            ? (Icons.wifi_off, context.semantic.warning, context.semantic.warningContainer,
                l10n.safeboxStatusWaiting(n(SafeboxUploadState.waitingNetwork)), l10n.safeboxUploadWaitingNetwork)
            : enCours.isNotEmpty
                ? (Icons.cloud_upload_outlined, context.colors.primary, context.semantic.brandContainer,
                    l10n.safeboxTransfersCount(enCours.length),
                    l10n.safeboxUploadRunning(total <= 0 ? 0 : (envoye * 100 ~/ total)))
                : n(SafeboxUploadState.paused) > 0
                    ? (Icons.pause_circle_outline, context.colors.onSurfaceVariant,
                        context.colors.surfaceContainerHighest, l10n.safeboxStatusPaused(n(SafeboxUploadState.paused)),
                        l10n.safeboxStatusOpen)
                    : (Icons.check, context.semantic.success, context.semantic.successContainer,
                        l10n.safeboxStatusSafe, l10n.safeboxStatusSafeHint);
    return ListTile(
      leading: CircleAvatar(backgroundColor: fond, child: Icon(icone, color: couleur)),
      title: Text(titre, style: context.text.titleSmall),
      subtitle: Text(detail),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showSafeboxTransfers(context),
    );
  }
}

/// La sauvegarde automatique (lot 10) : « Activer », ou son état — à jour,
/// fichiers en route, en attente de Wi-Fi (« Envoyer avec les données
/// mobiles »), de la charge, espace plein, accès refusé.
class _LigneSauvegarde extends StatelessWidget {
  const _LigneSauvegarde();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = context.watch<SafeboxController>();
    final r = c.backupSettings;
    Widget petitBouton(String label, VoidCallback onPressed) => FilledButton.tonal(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md)),
          onPressed: onPressed,
          child: Text(label),
        );
    if (!r.enabled) {
      return ListTile(
        leading: CircleAvatar(
          backgroundColor: context.semantic.brandContainer,
          child: Icon(Icons.cloud_sync_outlined, color: context.colors.primary),
        ),
        title: Text(l10n.safeboxBackupTitle, style: context.text.titleSmall),
        subtitle: Text(l10n.safeboxBackupPitch),
        trailing: petitBouton(l10n.safeboxBackupActivate, () => showSafeboxBackupSetup(context)),
        onTap: () => showSafeboxBackupSetup(context),
      );
    }
    final dernier = c.lastBackup;
    final wifi = c.backupWaitingWifi;
    final enRoute = c.backupUploading;
    final p = c.backupProgress;
    final fraction = c.backupFraction;
    // Avant le premier compte, ou pendant la recherche des fichiers : rien
    // n'est encore « à jour » (11/11/2026 : l'accueil le disait à tort).
    final cherche = p == null || p.listing;
    final restants = p?.remaining ?? c.backupRemaining;
    final eta = c.backupEta;
    final (IconData icone, Color couleur, String detail, (String, VoidCallback)? action) =
        c.mediaAccess == SafeboxMediaAccess.denied && r.documentFolders.isEmpty
            ? (Icons.block, context.colors.error, l10n.safeboxBackupNoAccess,
                (l10n.safeboxBackupAllow, () => showSafeboxBackupSetup(context)))
            : cherche
                ? (Icons.manage_search, context.colors.primary, l10n.safeboxBackupSearching, null)
                : dernier?.stop == SafeboxBackupStop.spaceFull
                    ? (Icons.cloud_off_outlined, context.colors.error, l10n.safeboxBackupSpaceFull(dernier!.noRoom), null)
                    : wifi > 0
                        ? (Icons.wifi_off, context.semantic.warning, l10n.safeboxBackupWaitingWifi(wifi),
                            (l10n.safeboxBackupUseMobile, c.allowMobileData))
                        : p.analysing
                            ? (Icons.cloud_upload_outlined, context.colors.primary,
                                l10n.safeboxBackupAnalysing(p.checked, p.toCheck), null)
                            : enRoute == 0 && (dernier?.waitingCharge ?? 0) > 0
                                ? (Icons.battery_charging_full, context.semantic.warning,
                                    l10n.safeboxBackupWaitingCharge(dernier!.waitingCharge), null)
                                : restants > 0
                                    ? (Icons.cloud_upload_outlined, context.colors.primary,
                                        [
                                          l10n.safeboxBackupRemaining(restants),
                                          if (eta != null)
                                            eta.inSeconds < 60
                                                ? l10n.safeboxBackupEtaSoon
                                                : l10n.safeboxBackupEtaMinutes((eta.inSeconds / 60).ceil()),
                                        ].join(' · '),
                                        null)
                                    : c.mediaAccess == SafeboxMediaAccess.limited
                                        ? (Icons.photo_library_outlined, context.semantic.warning, l10n.safeboxBackupLimited,
                                            (l10n.safeboxBackupWiden, () => showSafeboxBackupSetup(context)))
                                        : (Icons.check, context.semantic.success,
                                            [
                                              l10n.safeboxBackupUpToDate,
                                              // Illisibles (dans le cloud, supprimés…) : hors du compte, mais dits.
                                              if (p.unreadable > 0) l10n.safeboxBackupUnreadable(p.unreadable),
                                            ].join(' · '),
                                            null);
    // La barre : animée pendant la recherche, sinon sur tous les fichiers
    // retenus (elle n'avance que dans un sens).
    final barre = !(c.mediaAccess == SafeboxMediaAccess.denied && r.documentFolders.isEmpty) && (cherche || restants > 0);
    return ListTile(
      leading: CircleAvatar(backgroundColor: couleur.withValues(alpha: 0.12), child: Icon(icone, color: couleur)),
      title: Text(l10n.safeboxBackupTitle, style: context.text.titleSmall),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(detail, style: TextStyle(color: couleur)),
          if (barre) ...[
            AppSpacing.vGapSm,
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                key: const ValueKey('safebox-backup-progress'),
                value: cherche ? null : fraction,
                minHeight: 6,
              ),
            ),
            if (!cherche && p.total > 0) ...[
              const SizedBox(height: 4),
              Text(l10n.safeboxBackupProgressCount(p.done, p.total), style: context.text.bodySmall),
            ],
          ],
        ],
      ),
      trailing: action != null ? petitBouton(action.$1, action.$2) : const Icon(Icons.chevron_right),
      onTap: () => showSafeboxBackupSetup(context),
    );
  }
}

/// « Libérer la mémoire du téléphone » : les photos et vidéos sauvegardées qui
/// peuvent quitter le téléphone ([SafeboxController.phoneRemovable]) ; celles
/// gardées en HD ou Compressé sont signalées (07/12/2026).
/// Avec « Retirer du téléphone après la sauvegarde », elle garde aussi celles
/// refusées dans la confirmation d'Android, sans la redemander d'office
/// (11/11/2026). Android demande lui-même la confirmation.
class _CarteMemoire extends StatefulWidget {
  const _CarteMemoire();

  @override
  State<_CarteMemoire> createState() => _CarteMemoireState();
}

class _CarteMemoireState extends State<_CarteMemoire> {
  bool _occupe = false;

  Future<void> _liberer() async {
    final c = context.read<SafeboxController>();
    setState(() => _occupe = true);
    try {
      final retires = await c.removeFromPhone(c.phoneRemovable);
      if (!mounted) return;
      if (retires.isNotEmpty) safeboxSnack(context, context.l10n.safeboxFreePhoneDone(retires.length));
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final liste = context.select<SafeboxController, List<SafeboxDeviceItem>>((c) => c.phoneRemovable);
    if (liste.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
    final photos = liste.where((i) => i.family == SafeboxFamily.photos).length;
    final videos = liste.where((i) => i.family == SafeboxFamily.videos).length;
    final taille = liste.fold<int>(0, (s, i) => s + (i.size > 0 ? i.size : 0));
    final alleges = context.select<SafeboxController, int>((c) => c.phoneRemovableLighter);
    return _Carte(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.phone_android, color: context.semantic.warning),
              AppSpacing.hGapSm,
              Expanded(child: Text(l10n.safeboxFreePhoneTitle, style: context.text.titleSmall)),
            ],
          ),
          AppSpacing.vGapSm,
          Text(l10n.safeboxFreePhoneBody(photos, videos, formatBytes(taille, l10n)), style: context.text.bodySmall),
          if (alleges > 0) ...[
            AppSpacing.vGapXs,
            Text(l10n.safeboxFreePhoneLighter(alleges),
                style: context.text.bodySmall?.copyWith(color: context.semantic.warning)),
          ],
          AppSpacing.vGapSm,
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 36)),
              onPressed: _occupe ? null : _liberer,
              child: Text(l10n.safeboxFreePhoneAction),
            ),
          ),
        ],
      ),
    );
  }
}

class _GrilleRacines extends StatelessWidget {
  const _GrilleRacines({required this.roots});
  final List<SafeboxRoot> roots;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final vue = context.watch<SafeboxController>().overview;
    if (vue == null) return const SizedBox.shrink();
    // Trois colonnes (refonte du 21/12/2026) : une tuile par dossier, l'icône
    // au-dessus, le nombre puis la taille.
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
      child: GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.92,
        children: [
          for (final r in roots)
            Container(
              decoration: const BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(16)), boxShadow: AppShadows.subtle),
              child: Material(
                color: context.colors.surface,
                borderRadius: const BorderRadius.all(Radius.circular(16)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: vue.rootIds[r] == null ? null : () => _ouvrirRacine(context, r),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SafeboxIconTile(
                          icon: safeboxRootIcon(r),
                          color: switch (r) {
                            SafeboxRoot.partager => AppColors.safeboxShare,
                            SafeboxRoot.recus => AppColors.safeboxReceived,
                            _ => null,
                          },
                          background: switch (r) {
                            SafeboxRoot.partager => AppColors.safeboxShareContainer,
                            SafeboxRoot.recus => AppColors.safeboxReceivedContainer,
                            _ => null,
                          },
                        ),
                        const Spacer(),
                        Text(SafeboxController.rootLabel(r, l10n),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          switch (vue.quota.byRoot[r]) {
                            final u? when u.files > 0 => '${l10n.safeboxFilesCount(u.files)}\n${formatBytes(u.bytes, l10n)}',
                            _ => l10n.safeboxRootSummary(0, ''),
                          },
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Les trois derniers albums remplis, chacun en mosaïque de quatre aperçus
/// (photos et vidéos d'abord), en une seule demande au serveur ; les autres
/// sont derrière « Tout voir ».
class _AlbumsRecents extends StatefulWidget {
  const _AlbumsRecents({required this.albumsId});
  final int? albumsId;

  @override
  State<_AlbumsRecents> createState() => _AlbumsRecentsState();
}

class _AlbumsRecentsState extends State<_AlbumsRecents> {
  static const _nombre = 3;
  List<SafeboxRecentAlbum>? _albums;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final albums = await context.read<SafeboxController>().api.fetchSafeboxRecentAlbums(limit: _nombre);
      if (mounted) setState(() => _albums = albums);
    } catch (_) {
      if (mounted) setState(() => _albums = const []);
    }
  }

  Future<void> _ouvrir(SafeboxFolder d) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SafeboxFolderScreen(folderId: d.id, root: SafeboxRoot.albums)),
    );
    if (mounted) await _charger();
  }

  Future<void> _nouvelAlbum() async {
    final l10n = context.l10n;
    final c = context.read<SafeboxController>();
    final nom = await safeboxAskName(
      context,
      title: l10n.safeboxNewAlbum,
      label: l10n.safeboxFolderName,
      action: l10n.safeboxCreate,
      maxLength: c.overview?.limits.folderNameMax ?? 80,
    );
    if (nom == null || widget.albumsId == null || !mounted) return;
    try {
      final d = await c.api.createSafeboxFolder(parentId: widget.albumsId!, name: nom);
      if (mounted) await _ouvrir(d);
    } catch (e) {
      if (mounted) safeboxShowError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final albums = _albums;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.sm, 0),
          child: Row(
            children: [
              Expanded(child: Text(l10n.safeboxRecentAlbums, style: context.text.titleMedium)),
              IconButton(
                tooltip: l10n.safeboxNewAlbum,
                icon: Icon(Icons.add, color: context.colors.primary),
                onPressed: widget.albumsId == null ? null : _nouvelAlbum,
              ),
              TextButton(
                onPressed: () => _ouvrirRacine(context, SafeboxRoot.albums).then((_) => _charger()),
                child: Text(l10n.safeboxSeeAll),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: albums == null
              ? const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()))
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < _nombre; i += 1) ...[
                      if (i > 0) AppSpacing.hGapSm,
                      Expanded(
                        child: i < albums.length
                            ? _CarteAlbum(key: ValueKey(albums[i].folder.id), album: albums[i], onTap: () => _ouvrir(albums[i].folder))
                            // La première place libre invite à créer un album.
                            : i == albums.length && widget.albumsId != null
                                ? _CarteNouvelAlbum(onTap: _nouvelAlbum)
                                : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _CarteAlbum extends StatelessWidget {
  const _CarteAlbum({super.key, required this.album, required this.onTap});
  final SafeboxRecentAlbum album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final couverture = album.cover;
    return InkWell(
      borderRadius: AppRadius.brMd,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: AppRadius.brMd,
            child: AspectRatio(
              aspectRatio: 1,
              child: GridView.count(
                crossAxisCount: 2,
                mainAxisSpacing: 2,
                crossAxisSpacing: 2,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                children: [
                  for (var i = 0; i < 4; i += 1)
                    i < couverture.length
                        ? SafeboxFileThumb(file: couverture[i], fill: true)
                        : ColoredBox(color: context.semantic.brandContainer),
                ],
              ),
            ),
          ),
          AppSpacing.vGapXs,
          Text(album.folder.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
          Text(
            context.l10n.safeboxAlbumItems(album.fileCount),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _CarteNouvelAlbum extends StatelessWidget {
  const _CarteNouvelAlbum({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: AppRadius.brMd,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: AppRadius.brMd,
                  border: Border.all(color: context.colors.outlineVariant),
                ),
                child: Icon(Icons.add, color: context.colors.primary, size: AppIconSize.lg),
              ),
            ),
            AppSpacing.vGapXs,
            Text(context.l10n.safeboxNewAlbum, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
          ],
        ),
      );
}

/// « Libérer de l'espace » et la corbeille, sous l'accueil et l'onglet Fichiers.
class _LignesBas extends StatelessWidget {
  const _LignesBas();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = context.watch<SafeboxController>();
    final corbeille = c.overview?.quota.trashBytes ?? 0;
    final groupe = SafeboxRowGroup(
      rows: [
        SafeboxRow(
          icon: Icons.cleaning_services_outlined,
          iconColor: context.semantic.warning,
          iconBackground: context.semantic.warningContainer,
          title: l10n.safeboxFreeUpTitle,
          subtitle: l10n.safeboxFreeUpSubtitle,
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const SafeboxFreeUpScreen()));
            if (context.mounted) await c.refreshOverview();
          },
        ),
        SafeboxRow(
          icon: Icons.delete_outline,
          iconColor: context.colors.onSurfaceVariant,
          iconBackground: context.semantic.surfaceMuted,
          title: l10n.safeboxTrash,
          subtitle: corbeille > 0 ? l10n.safeboxTrashSubtitle(formatBytes(corbeille, l10n)) : l10n.safeboxTrashEmpty,
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const SafeboxTrashScreen()));
            if (context.mounted) await c.refreshOverview();
          },
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        groupe,
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.xs, AppSpacing.xl, AppSpacing.md),
          child: Text(l10n.safeboxC8xHomeNote,
              style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant, height: 1.4)),
        ),
      ],
    );
  }
}

// ── Fichiers ───────────────────────────────────────────────────────────────

class _Titre extends StatelessWidget {
  const _Titre(this.texte);
  final String texte;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.md, AppSpacing.lg, AppSpacing.sm),
        child: Text(texte, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w500)),
      );
}

class _Carte extends StatelessWidget {
  const _Carte({required this.child, this.padding = AppSpacing.card});
  final Widget child;
  final EdgeInsetsGeometry padding;

  // Le fond est un Material, et non une décoration : les ListTile y peignent
  // leur effet d'appui.
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
        decoration: BoxDecoration(borderRadius: AppRadius.brMd, boxShadow: AppShadows.subtle),
        child: Material(
          color: context.colors.surface,
          borderRadius: AppRadius.brMd,
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      );
}

/// Fin d'Alanya Plus avec un coffre plus gros que l'espace offert : lecture
/// seule, puis suppression de l'excédent à la date de purge de l'abonnement
/// (30 jours après l'échéance, décision du 15/10/2026).
class _Depassement extends StatelessWidget {
  const _Depassement({required this.purgeAfter});
  final DateTime? purgeAfter;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      padding: AppSpacing.card,
      decoration: BoxDecoration(color: context.colors.errorContainer, borderRadius: AppRadius.brSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.safeboxOverQuotaTitle,
              style: context.text.titleSmall?.copyWith(color: context.colors.onErrorContainer)),
          AppSpacing.vGapXs,
          Text(
            [
              l10n.safeboxOverQuotaBody,
              if (purgeAfter != null) l10n.safeboxOverQuotaPurgeCanal(safeboxDate(context, purgeAfter)),
            ].join(' '),
            style: context.text.bodySmall?.copyWith(color: context.colors.onErrorContainer),
          ),
        ],
      ),
    );
  }
}

/// Sauvegarde automatique retirée de l'application (02/01/2027) : dit à ceux
/// qui l'avaient activée, jusqu'à ce qu'ils touchent OK.
class _AvisSauvegardeArretee extends StatefulWidget {
  const _AvisSauvegardeArretee();

  @override
  State<_AvisSauvegardeArretee> createState() => _AvisSauvegardeArreteeState();
}

class _AvisSauvegardeArreteeState extends State<_AvisSauvegardeArretee> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    unawaited(_lire());
  }

  Future<void> _lire() async {
    final oui = await safeboxBackupStoppedNotice();
    if (mounted && oui) setState(() => _visible = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final l10n = context.l10n;
    const encre = Color(0xFF5F3700);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
      child: Material(
        color: const Color(0xFFFFF1DC),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.safeboxBackupStoppedTitle,
                  style: context.text.titleSmall?.copyWith(color: encre, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(l10n.safeboxBackupStoppedBody, style: context.text.bodySmall?.copyWith(color: encre, height: 1.4)),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    setState(() => _visible = false);
                    unawaited(safeboxBackupStoppedRead());
                  },
                  child: Text(l10n.commonOk),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
