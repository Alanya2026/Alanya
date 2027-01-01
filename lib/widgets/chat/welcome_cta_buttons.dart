import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/legal_urls.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/welcome_cta_payload.dart';

/// Boutons d'action sous un message de bienvenue officiel (type 8).
///
/// Un bouton-lien passe par [LegalUrls.lienOuvrable] : dans une version des
/// stores, le site s'ouvre sur ses pages `/app/` (sans offres ni paiement), et
/// un lien vers un autre site n'est pas affiché.
class WelcomeCtaButtons extends StatelessWidget {
  const WelcomeCtaButtons({
    super.key,
    required this.payload,
    required this.onRoute,
    this.isMe = false,
  });

  final WelcomeCtaPayload payload;
  final void Function(String route) onRoute;
  final bool isMe;

  /// Le lien à ouvrir pour [btn], ou `null` s'il ne s'ouvre pas ici.
  static Uri? _lien(WelcomeCtaButton btn) {
    final uri = Uri.tryParse(btn.target.trim());
    return uri == null ? null : LegalUrls.lienOuvrable(uri);
  }

  @override
  Widget build(BuildContext context) {
    final boutons = [
      for (final btn in payload.buttons)
        if (btn.isRoute || _lien(btn) != null) btn,
    ];
    if (boutons.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final btn in boutons)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: TextButton(
              onPressed: () => _handleTap(context, btn),
              style: TextButton.styleFrom(
                foregroundColor: isMe
                    ? context.colors.onPrimary
                    : context.colors.primary,
                backgroundColor: isMe
                    ? context.colors.onPrimary.withValues(alpha: 0.12)
                    : context.colors.primary.withValues(alpha: 0.08),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                ),
                shape: const RoundedRectangleBorder(
                  borderRadius: AppRadius.brSm,
                ),
              ),
              child: Text(
                btn.label,
                style: context.text.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _handleTap(BuildContext context, WelcomeCtaButton btn) async {
    if (btn.isRoute) {
      onRoute(btn.target);
      return;
    }
    final uri = _lien(btn);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
