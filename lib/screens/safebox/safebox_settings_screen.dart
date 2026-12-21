//  Les réglages du coffre (07/11/2026), ouverts par l'icône de l'accueil :
//  ce que deviennent sur le téléphone les photos et vidéos ajoutées au coffre
//  ou sauvegardées (un seul réglage depuis le 14/12/2026), et l'accès à la
//  sauvegarde automatique. Chaque choix dit ce qu'il fait,
//  pour qu'aucune photo ne disparaisse du téléphone par surprise.
//
//  21/12/2026 : en tête, comme la maquette de l'écran Réglages, « Mon offre »
//  (l'abonnement et son renouvellement) et « Ma consommation » (l'espace, et
//  les téléchargements du mois face à la limite).

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/billing/entitlement_service.dart';
import '../../core/services/billing/entitlements.dart';
import '../../core/services/safebox/safebox_controller.dart';
import '../../core/services/safebox/safebox_phone_cleanup.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../billing/subscription_screen.dart';
import '../profile/connected_devices_screen.dart';
import 'safebox_backup_screens.dart';
import 'safebox_pin_screens.dart';
import 'safebox_usage_screen.dart';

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
    final muet = context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant);
    Widget choix(SafeboxPhoneCleanup valeur, String titre, String detail) => RadioListTile<SafeboxPhoneCleanup>(
          value: valeur,
          title: Text(titre),
          subtitle: Text(detail),
        );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.safeboxSettingsTitle)),
      body: _choix == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              children: [
                const _MonOffre(),
                const _MaConsommation(),
                // Code PIN (21/12/2026) et appareils du compte (déconnexion).
                ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: Text(l10n.safeboxPinTitle),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(context.watch<SafeboxController>().pinEnabled ? l10n.safeboxPinOn : l10n.safeboxPinOff,
                          style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                  onTap: () => showSafeboxPinSettings(context),
                ),
                ListTile(
                  leading: const Icon(Icons.devices_outlined),
                  title: Text(l10n.qrDevicesTitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ConnectedDevicesScreen())),
                ),
                const Divider(height: 1),
                AppSpacing.vGapLg,
                Padding(
                  padding: AppSpacing.screenH,
                  child: Text(l10n.safeboxCleanupSection.toUpperCase(),
                      style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant, letterSpacing: 0.8)),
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
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.lg),
                  child: Text(l10n.safeboxCleanupNote, style: muet),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.cloud_sync_outlined),
                  title: Text(l10n.safeboxBackupTitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showSafeboxBackupSetup(context),
                ),
                const Divider(height: 1),
                // L'application de bureau (Windows, Linux) : sa page de téléchargement.
                ListTile(
                  leading: const Icon(Icons.computer_outlined),
                  title: Text(l10n.safeboxDesktopTitle),
                  subtitle: Text(l10n.safeboxDesktopHint),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () => launchUrl(Uri.parse('https://www.alanya237.com/coffre'), mode: LaunchMode.externalApplication),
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
    final fin = periode?.endsAt;
    final plus = quota?.plus ?? false;
    final espace = quota == null ? '' : formatBytes(quota.quotaBytes, l10n);
    final String detail;
    if (plus && fin != null) {
      final date = safeboxDayMonth(l10n, fin);
      detail = periode!.autoRenew ? l10n.safeboxPlanRenews(date) : l10n.safeboxPlanEnds(date);
    } else {
      detail = plus ? l10n.safeboxPlanPlus(espace) : l10n.safeboxPlanFree(espace);
    }
    return ListTile(
      leading: const Icon(Icons.workspace_premium_outlined),
      title: Text(l10n.safeboxSettingsMyPlan),
      subtitle: Text(detail),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(plus ? 'Alanya Plus' : l10n.safeboxPlanFreeName,
              style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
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
    if (mois != null && mois.limitBytes != null) {
      detail = l10n.safeboxDownloadsThisMonth(formatBytes(mois.usedBytes, l10n), formatBytes(mois.limitBytes!, l10n));
    } else if (quota != null) {
      detail = l10n.safeboxQuotaUsed(formatBytes(quota.usedBytes, l10n), formatBytes(quota.quotaBytes, l10n));
    }
    final alerte = mois != null && mois.nearLimit;
    return ListTile(
      leading: Icon(Icons.data_usage_outlined, color: alerte ? safeboxEgressColor(context, mois) : null),
      title: Text(l10n.safeboxUsageTitle),
      subtitle: detail == null
          ? null
          : Text(detail, style: alerte ? TextStyle(color: safeboxEgressColor(context, mois)) : null),
      trailing: const Icon(Icons.chevron_right),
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
