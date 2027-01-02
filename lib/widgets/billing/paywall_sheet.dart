import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/config/canal_app.dart';
import '../../core/services/billing/entitlement_service.dart';
import '../../core/services/billing/entitlements.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../screens/billing/redeem_code_screen.dart';
import '../common/app_bottom_sheet.dart';
import 'plus_visuals.dart';

/// Ouvre le panneau d'une fonctionnalité Alanya Plus verrouillée.
///
/// Un refus `SUBSCRIPTION_REQUIRED` n'est pas une panne : c'est une
/// proposition, faite sur la fonctionnalité demandée. `afficherErreur` ouvre
/// ce panneau pour toute route verrouillée côté serveur ; les écrans qui
/// savent déjà, par les droits en cache, que la fonctionnalité est fermée
/// l'ouvrent eux-mêmes par [guardPlus] — sans aller-retour pour rien.
///
/// [outgoing] : le refus vise l'envoi d'un message ou le lancement d'un appel
/// (`feature: "outgoing"` côté serveur), pas une fonctionnalité du catalogue.
Future<void> showPaywall(
  BuildContext context,
  PlusFeature? feature, {
  bool outgoing = false,
}) async {
  if (!context.mounted || _paywallOpen) return;
  // Un seul panneau à la fois : cinq messages refusés d'affilée, ou un refus
  // du serveur pendant que le téléphone ouvrait déjà le sien, n'en empilent pas.
  _paywallOpen = true;
  try {
    await showAppBottomSheet<void>(
      context: context,
      builder: (_) => PaywallSheet(feature: feature, outgoing: outgoing),
    );
  } finally {
    _paywallOpen = false;
  }
}

bool _paywallOpen = false;

/// Vrai si [feature] est ouverte. Sinon ouvre le panneau et rend faux :
///
/// ```dart
/// if (!guardPlus(context, PlusFeature.backup)) return;
/// ```
bool guardPlus(BuildContext context, PlusFeature feature) {
  if (EntitlementService.allows(feature)) return true;
  unawaited(showPaywall(context, feature));
  return false;
}

class PaywallSheet extends StatefulWidget {
  const PaywallSheet({super.key, this.feature, this.outgoing = false});

  /// Nulle quand le serveur n'a pas dit laquelle : texte générique.
  final PlusFeature? feature;

  /// Le refus vise l'émission (message, appel) : régime essai, essai fini.
  final bool outgoing;

  @override
  State<PaywallSheet> createState() => _PaywallSheetState();
}

class _PaywallSheetState extends State<PaywallSheet> {
  void _openRedeem() {
    final navigator = Navigator.of(context);
    navigator.pop();
    unawaited(navigator.push(
      MaterialPageRoute(builder: (_) => const RedeemCodeScreen()),
    ));
  }

  /// Ce qui est fermé, et où s'abonner : la même phrase que dans le coffre,
  /// l'adresse du site en texte simple. Ni prix, ni bouton de paiement, ni
  /// lien, dans aucune version (décision du 02/01/2027, règles de Google
  /// Play). La version des stores n'a pas non plus la saisie d'un code.
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final service = EntitlementService.maybeInstance;
    final store = CanalApp.store;
    final trial = service?.current.isTrialModel ?? false;
    // Le coffre en lecture seule a son texte, même compte restreint : c'est
    // l'ajout au coffre qui vient d'être refusé, pas un envoi.
    final coffre = widget.feature == PlusFeature.safeboxWrite;
    final restricted =
        !coffre && (widget.outgoing || !(service?.canSend ?? true));
    final feature = restricted ? null : widget.feature;
    final (String title, String body) = switch ((store, restricted)) {
      (true, _) when coffre => (l10n.paywallSafeboxWriteTitle, l10n.storeSafeboxWriteBody),
      (true, true) => (l10n.plusCardRestrictedTitle, l10n.storeOutgoingBody),
      (true, false) => (paywallCopy(l10n, feature).$1, l10n.storeFeatureBody),
      (false, true) => (l10n.paywallOutgoingTitle, l10n.paywallOutgoingBody),
      (false, false) when trial && feature == null => (l10n.paywallTrialTitle, l10n.paywallTrialBody),
      (false, false) => paywallCopy(l10n, feature),
    };
    final muted = context.text.bodyMedium?.copyWith(
      color: context.colors.onSurfaceVariant,
      height: 1.45,
    );

    return AppBottomSheet(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.xs,
        AppSpacing.xl,
        AppSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              feature == null
                  ? Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: context.semantic.brandContainer,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Icon(
                        restricted
                            ? Icons.lock_outline_rounded
                            : Icons.workspace_premium_outlined,
                        color: context.colors.primary,
                      ),
                    )
                  : PlusFeatureGlyph(
                      feature: feature,
                      size: 44,
                      radius: AppRadius.sm,
                    ),
              AppSpacing.hGapMd,
              Expanded(
                child: Text(
                  title,
                  style: context.text.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          AppSpacing.vGapMd,
          Text(body, style: muted),
          AppSpacing.vGapMd,
          Text(l10n.safeboxSubscriptionPayment, style: muted),
          AppSpacing.vGapLg,
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(AppSizes.buttonHeight),
            ),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonOk),
          ),
          if (!store && trial) ...[
            AppSpacing.vGapXs,
            TextButton(
              onPressed: _openRedeem,
              child: Text(l10n.paywallHaveCode),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bandeau posé en tête d'un écran dont la fonctionnalité est verrouillée :
/// dit ce qui est fermé, ce qui reste, et mène au panneau.
class PlusLockedBanner extends StatelessWidget {
  const PlusLockedBanner({
    super.key,
    required this.feature,
    required this.text,
  });

  final PlusFeature feature;
  final String text;

  @override
  Widget build(BuildContext context) {
    // Le même dans toutes les versions : le panneau n'a ni prix ni achat.
    return Material(
      color: context.semantic.brandContainer,
      borderRadius: AppRadius.brMd,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showPaywall(context, feature),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
          ),
          child: Row(
            children: [
              Icon(Icons.lock_outline_rounded,
                  size: 20, color: context.colors.primary),
              AppSpacing.hGapMd,
              Expanded(
                child: Text(
                  text,
                  style: context.text.bodySmall?.copyWith(
                    color: context.semantic.onBrandContainer,
                    height: 1.4,
                  ),
                ),
              ),
              AppSpacing.hGapSm,
              Text(
                context.l10n.paywallSeeOffer,
                style: context.text.labelLarge?.copyWith(
                  color: context.colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: context.colors.primary),
            ],
          ),
        ),
      ),
    );
  }
}

/// Titre et texte du panneau, par fonctionnalité.
(String, String) paywallCopy(AppLocalizations l10n, PlusFeature? feature) =>
    switch (feature) {
      PlusFeature.translation => (
          l10n.paywallTranslationTitle,
          l10n.paywallTranslationBody,
        ),
      PlusFeature.backup => (l10n.paywallBackupTitle, l10n.paywallBackupBody),
      PlusFeature.trustedTrips => (
          l10n.paywallTripsTitle,
          l10n.paywallTripsBody,
        ),
      PlusFeature.listRingtones => (
          l10n.paywallRingtonesTitle,
          l10n.paywallRingtonesBody,
        ),
      PlusFeature.stickersPremium => (
          l10n.paywallStickersTitle,
          l10n.paywallStickersBody,
        ),
      PlusFeature.videoHd => (
          l10n.paywallVideoHdTitle,
          l10n.paywallVideoHdBody,
        ),
      PlusFeature.voicemail => (
          l10n.paywallVoicemailTitle,
          l10n.paywallVoicemailBody,
        ),
      PlusFeature.callFilter => (
          l10n.paywallCallFilterTitle,
          l10n.paywallCallFilterBody,
        ),
      PlusFeature.safeboxWrite => (
          l10n.paywallSafeboxWriteTitle,
          l10n.paywallSafeboxWriteBody,
        ),
      _ => (l10n.paywallGenericTitle, l10n.paywallGenericBody),
    };
