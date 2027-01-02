//  Les réglages du coffre (07/11/2026), ouverts par l'icône de l'accueil :
//  ce que deviennent sur le téléphone les photos et vidéos ajoutées au coffre
//  ou sauvegardées (un seul réglage depuis le 14/12/2026), et l'accès à la
//  sauvegarde automatique. Chaque choix dit ce qu'il fait,
//  pour qu'aucune photo ne disparaisse du téléphone par surprise.
//
//  21/12/2026 : en tête, comme la maquette de l'écran Réglages, « Mon offre »
//  (l'abonnement et son renouvellement) et « Ma consommation » (l'espace, et
//  les téléchargements du mois face à la limite) ; 29/12/2026 : puis
//  « Compression C8x ».

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/canal_app.dart';
import '../../core/config/legal_urls.dart';
import '../../core/config/textes_canal.dart';
import '../../core/services/billing/entitlement_service.dart';
import '../../providers/auth_provider.dart';
import '../../talky_models.dart' show User;
import '../../core/services/billing/entitlements.dart';
import '../../core/services/safebox/safebox_controller.dart';
import '../../core/services/safebox/safebox_phone_cleanup.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../profile/connected_devices_screen.dart';
import 'safebox_backup_screens.dart';
import 'safebox_c8x_screen.dart';
import 'safebox_pin_screens.dart';
import 'safebox_style.dart';
import 'safebox_usage_screen.dart';
import 'safebox_subscription_screen.dart';

Future<void> showSafeboxSettings(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const SafeboxSettingsScreen()));

class SafeboxSettingsScreen extends StatefulWidget {
  const SafeboxSettingsScreen({super.key});

  @override
  State<SafeboxSettingsScreen> createState() => _SafeboxSettingsScreenState();
}

class _SafeboxSettingsScreenState extends State<SafeboxSettingsScreen> {
  SafeboxPhoneCleanup? _choix;

  @override
  void initState() {
    super.initState();
    SafeboxPhoneCleanup.load().then((c) {
      if (mounted) setState(() => _choix = c);
    });
  }

  /// Le même réglage vaut pour la sauvegarde automatique (14/12/2026).
  Future<void> _choisir(SafeboxPhoneCleanup? c) async {
    if (c == null) return;
    setState(() => _choix = c);
    await context.read<SafeboxController>().setPhoneCleanup(c);
    if (c == SafeboxPhoneCleanup.always && mounted) await offerSafeboxSilentRemoval(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = context.watch<SafeboxController>();
    final muet = context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant, height: 1.4);
    Widget choix(SafeboxPhoneCleanup valeur, String titre, String detail) => RadioListTile<SafeboxPhoneCleanup>(
          value: valeur,
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          title: Text(titre),
          subtitle: Text(detail),
        );
    // Refonte du 21/12/2026 (maquette validée) : le profil en tête, puis des
    // groupes de lignes, chacune avec une phrase qui dit ce qu'elle fait.
    return Scaffold(
      backgroundColor: context.semantic.surfaceMuted,
      appBar: safeboxHeroAppBar(context, title: l10n.safeboxSettingsTitle),
      body: _choix == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
              children: [
                const _EnTeteProfil(),
                AppSpacing.vGapLg,
                const SafeboxRowGroup(rows: [_MonOffre(), _MaConsommation(), SafeboxC8xRow()]),
                SafeboxRowGroup(
                  title: l10n.safeboxSettingsSecurity,
                  rows: [
                    SafeboxRow(
                      icon: Icons.lock_outline,
                      iconColor: context.semantic.success,
                      iconBackground: context.semantic.successContainer,
                      title: l10n.safeboxPinTitle,
                      subtitle: l10n.safeboxPinRowHint,
                      value: c.pinEnabled ? l10n.safeboxPinOn : l10n.safeboxPinOff,
                      valueColor: c.pinEnabled ? context.semantic.success : null,
                      onTap: () => showSafeboxPinSettings(context),
                    ),
                    SafeboxRow(
                      icon: Icons.devices_outlined,
                      title: l10n.qrDevicesTitle,
                      subtitle: l10n.safeboxDevicesRowHint,
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ConnectedDevicesScreen())),
                    ),
                  ],
                ),
                SafeboxRowGroup(
                  title: l10n.safeboxSettingsOnThisPhone,
                  rows: [
                    // Pas de sauvegarde automatique sur Android (CanalApp.sauvegardeAutoPermise).
                    if (CanalApp.sauvegardeAutoPermise)
                      SafeboxRow(
                        icon: Icons.cloud_sync_outlined,
                        title: l10n.safeboxBackupTitle,
                        subtitle: l10n.safeboxBackupRowHint,
                        value: c.backupSettings.enabled ? l10n.safeboxBackupEnabled : l10n.safeboxBackupDisabled,
                        onTap: () => showSafeboxBackupSetup(context),
                      ),
                    // L'application de bureau (Windows, Linux) : sa page de téléchargement.
                    SafeboxRow(
                      icon: Icons.computer_outlined,
                      iconColor: AppColors.safeboxShare,
                      iconBackground: AppColors.safeboxShareContainer,
                      title: l10n.safeboxDesktopTitle,
                      subtitle: l10n.safeboxDesktopHint,
                      trailingIcon: Icons.open_in_new,
                      onTap: () => launchUrl(Uri.parse(LegalUrls.desktopVault), mode: LaunchMode.externalApplication),
                    ),
                  ],
                ),
                // Les trois choix restent affichés, chacun avec ce qu'il fait :
                // aucune photo ne doit quitter le téléphone par surprise. La
                // application Android ne lit pas la galerie : rien à retirer.
                if (CanalApp.sauvegardeAutoPermise)
                  SafeboxCard(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.xs, AppSpacing.xl, AppSpacing.xs),
                          child: Text(l10n.safeboxCleanupSection.toUpperCase(),
                              style: context.text.labelMedium?.copyWith(
                                  color: context.colors.onSurfaceVariant, letterSpacing: 0.4, fontWeight: FontWeight.w500)),
                        ),
                        RadioGroup<SafeboxPhoneCleanup>(
                          groupValue: _choix,
                          onChanged: _choisir,
                          child: Column(
                            children: [
                              choix(SafeboxPhoneCleanup.keep, l10n.safeboxCleanupKeep, l10n.safeboxCleanupKeepHint),
                              choix(SafeboxPhoneCleanup.ask, l10n.safeboxCleanupAsk, l10n.safeboxCleanupAskHint),
                              choix(SafeboxPhoneCleanup.always, l10n.safeboxCleanupAlways, l10n.safeboxCleanupAlwaysHint),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.xl, AppSpacing.sm),
                          child: Text(l10n.safeboxCleanupNote, style: muet),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

/// L'en-tête indigo : l'initiale, le nom, l'adresse (masquée) ou le numéro,
/// et l'offre.
class _EnTeteProfil extends StatelessWidget {
  const _EnTeteProfil();

  /// « cl******@exemple.cm » : de quoi reconnaître son adresse.
  static String? _masquer(String email) {
    final adresse = email.trim();
    final at = adresse.lastIndexOf('@');
    if (at < 1) return null;
    final debut = adresse.substring(0, at.clamp(1, 2));
    return '$debut${'*' * (at - debut.length).clamp(3, 8)}${adresse.substring(at)}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Sans le service de connexion (tests d'écran) : pas de nom ni d'adresse.
    User? user;
    try {
      user = context.watch<AuthProvider>().currentUser;
    } on ProviderNotFoundException {
      user = null;
    }
    final quota = context.watch<SafeboxController>().overview?.quota;
    final nom = (user?.nom.trim().isNotEmpty ?? false) ? user!.nom.trim() : (user?.pseudo ?? '');
    final contact = user == null ? '' : (_masquer(user.email) ?? user.alanyaPhone);
    final plan = quota == null
        ? null
        : quota.plus
            ? l10n.safeboxPlanPlus(formatBytes(quota.quotaBytes, l10n))
            : l10n.safeboxPlanFree(formatBytes(quota.quotaBytes, l10n));
    return Container(
      color: kSafeboxHero,
      padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.xl, AppSpacing.xl),
      child: Row(
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: Colors.white,
            child: Text(nom.isEmpty ? '?' : nom.characters.first.toUpperCase(),
                style: context.text.titleLarge?.copyWith(color: kSafeboxHero, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(nom, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: context.text.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w500)),
                if (contact.isNotEmpty)
                  Text(contact, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall?.copyWith(color: kSafeboxHeroMuted)),
                if (plan != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: AppRadius.brPill),
                    child: Text(plan, style: context.text.labelMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w500)),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// « Mon offre » : Gratuit ou Alanya Plus, l'espace, et la date du prochain
/// renouvellement (ou de fin, sans renouvellement automatique).
class _MonOffre extends StatelessWidget {
  const _MonOffre();

  @override
  Widget build(BuildContext context) {
    final quota = context.watch<SafeboxController>().overview?.quota;
    // Sans le service (tests d'écran), l'offre se lit seulement dans l'espace.
    final service = EntitlementService.maybeInstance;
    if (service != null) {
      return ListenableBuilder(listenable: service, builder: (context, _) => _ligne(context, quota, service.current.period));
    }
    return _ligne(context, quota, null);
  }

  Widget _ligne(BuildContext context, SafeboxQuota? quota, PlusPeriod? periode) {
    final l10n = context.l10n;
    final offre = context.watch<SafeboxController>().plans?.current;
    final fin = periode?.endsAt;
    final plus = quota?.plus ?? false;
    final espace = quota == null ? '' : formatBytes(quota.quotaBytes, l10n);
    final String detail;
    if (plus && fin != null) {
      final date = safeboxDayMonth(l10n, fin);
      detail = periode!.autoRenew ? l10n.safeboxPlanRenews(date) : l10n.safeboxPlanEnds(date);
    } else {
      detail = plus ? l10n.safeboxPlanPlus(espace) : l10n.safeboxPlanFreeHintCanal(espace);
    }
    // « Mon abonnement » (22/12/2026) : l'écran du coffre, avec toutes les
    // offres ; le nom vient du serveur dès qu'il est lu.
    return SafeboxRow(
      icon: Icons.workspace_premium_outlined,
      title: l10n.safeboxSubscriptionTitle,
      subtitle: detail,
      value: offre != null ? safeboxCurrentPlanName(l10n, offre) : (plus ? l10n.plusBrand : l10n.safeboxPlanFreeName),
      onTap: () => showSafeboxSubscription(context),
    );
  }
}

/// « Ma consommation » : les téléchargements du mois face à la limite, ou
/// l'espace avec un ancien serveur.
class _MaConsommation extends StatelessWidget {
  const _MaConsommation();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final vue = context.watch<SafeboxController>().overview;
    final mois = vue?.egressMonth;
    final quota = vue?.quota;
    String? detail;
    String? valeur;
    if (mois != null && mois.limitBytes != null) {
      detail = l10n.safeboxUsageRowHint(formatBytes(mois.usedBytes, l10n), formatBytes(mois.limitBytes!, l10n));
      valeur = '${(mois.usedBytes * 100 / mois.limitBytes!).round()} %';
    } else if (quota != null) {
      detail = l10n.safeboxQuotaUsed(formatBytes(quota.usedBytes, l10n), formatBytes(quota.quotaBytes, l10n));
    }
    return SafeboxRow(
      icon: Icons.bar_chart_rounded,
      iconColor: AppColors.safeboxShare,
      iconBackground: AppColors.safeboxShareContainer,
      title: l10n.safeboxUsageTitle,
      subtitle: detail,
      value: valeur,
      valueColor: mois == null ? null : safeboxEgressColor(context, mois),
      onTap: () => showSafeboxUsage(context),
    );
  }
}

/// « Me demander à chaque ajout » : rend vrai pour retirer du téléphone ces
/// [count] photos et vidéos une fois dans le coffre. [lighter] : elles partent
/// en HD ou Compressé, la version du coffre sera moins nette.
Future<bool> askSafeboxPhoneCleanup(BuildContext context, {required int count, required bool lighter, int kept = 0}) async {
  final l10n = context.l10n;
  final oui = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.safeboxCleanupAskTitle),
      content: Text([
        l10n.safeboxCleanupAskBody(count),
        if (lighter) l10n.safeboxCleanupLighter,
        if (kept > 0) '${l10n.safeboxCleanupNotPossible(kept)} ${l10n.safeboxCleanupNotPossibleWhy}',
      ].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.safeboxCleanupKeep)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.safeboxCleanupDelete)),
      ],
    ),
  );
  return oui ?? false;
}

/// Retrait de ce que la sauvegarde a pris, à l'ouverture du coffre : avec
/// « Me demander à chaque fois », ou quand [lighter] des [count] photos et
/// vidéos n'ont dans le coffre qu'une version plus légère (HD, Compressé ;
/// dit avant la fenêtre d'Android, 07/12/2026). Rend vrai pour les retirer.
Future<bool> askSafeboxBackupRemoval(BuildContext context, {required int count, required int lighter}) async {
  final l10n = context.l10n;
  final oui = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.safeboxCleanupAskTitle),
      content: Text([
        l10n.safeboxBackupRemoveAskBody(count),
        if (lighter > 0) l10n.safeboxFreePhoneLighter(lighter),
      ].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.safeboxCleanupKeep)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.safeboxCleanupDelete)),
      ],
    ),
  );
  return oui ?? false;
}

/// Des photos ou vidéos choisies ne peuvent pas quitter le téléphone (prises
/// hors de la galerie : Google Photos, un autre service, un dossier de
/// fichiers ; ou accès aux photos limité) : l'inscrit le sait avant l'envoi,
/// au lieu de les retrouver sans explication (11/11/2026).
Future<void> showSafeboxCleanupNotPossible(BuildContext context, {required int count}) {
  final l10n = context.l10n;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.safeboxCleanupNotPossibleTitle),
      content: Text('${l10n.safeboxCleanupNotPossible(count)}\n\n${l10n.safeboxCleanupNotPossibleWhy}'),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonOk))],
    ),
  );
}

/// « Toujours retirer du téléphone » vient d'être choisi (14/12/2026) :
/// sous Android 12 et plus, sans l'accord déjà donné, une seule question en
/// mots simples, puis l'écran d'Android où l'inscrit active Alanya (accès
/// « Gestion des médias »). « Plus tard » : rien ne change, Android continue
/// de demander confirmation à chaque lot. Aucune option à part dans les
/// réglages : l'inscrit n'a pas à comprendre ce qu'est cet accès.
Future<void> offerSafeboxSilentRemoval(
  BuildContext context, {
  @visibleForTesting Future<bool> Function()? available,
  @visibleForTesting Future<bool> Function()? granted,
  @visibleForTesting Future<void> Function()? request,
}) async {
  if (!await (available ?? SafeboxSilentRemoval.available)()) return;
  if (await (granted ?? SafeboxSilentRemoval.granted)()) return;
  if (!context.mounted) return;
  final l10n = context.l10n;
  final oui = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.safeboxSilentAskTitle),
      content: Text(l10n.safeboxSilentAskBody),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.safeboxSilentLater)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.safeboxSilentContinue)),
      ],
    ),
  );
  if (oui == true) await (request ?? SafeboxSilentRemoval.request)();
}
