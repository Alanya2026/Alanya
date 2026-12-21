//  Ce que la compression fait gagner (refonte du 21/12/2026) : un bouton sur
//  la carte d'espace (« 4 fois moins lourd grâce à la compression »), et le
//  détail dans une fenêtre : la taille d'origine face à la taille réelle, et
//  ce que l'espace libre peut encore recevoir en photos et vidéos d'origine.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../l10n/app_localizations.dart';
import '../../widgets/common/app_bottom_sheet.dart';

/// Le texte du bouton, ou null si la compression n'a rien fait gagner de
/// visible : « 4 fois moins lourd… » dès 2 fois, sinon « 35 % plus léger… ».
String? safeboxCompressionLabel(AppLocalizations l10n, SafeboxQuota q) {
  final origine = q.originalBytesToShow;
  if (origine == null || q.usedBytes <= 0) return null;
  final fois = origine / q.usedBytes;
  if (fois >= 2) return l10n.safeboxCompressionTimes(fois.floor());
  final pourcent = ((1 - q.usedBytes / origine) * 100).round();
  return pourcent <= 0 ? null : l10n.safeboxCompressionPercent(pourcent);
}

Future<void> showSafeboxCompressionDetails(BuildContext context, SafeboxQuota quota) => showAppBottomSheet<void>(
      context: context,
      builder: (ctx) => _Detail(quota: quota),
    );

class _Detail extends StatelessWidget {
  const _Detail({required this.quota});
  final SafeboxQuota quota;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final origine = quota.originalBytesToShow ?? quota.usedBytes;
    final part = origine <= 0 ? 1.0 : (quota.usedBytes / origine).clamp(0.02, 1.0);
    final contenance = quota.freeBytesAsOriginals;
    final muet = context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant);
    Widget barre(String titre, int octets, double remplie, Color couleur, Color fond) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(titre, style: muet)),
                Text(formatBytes(octets, l10n), style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: AppRadius.brPill,
              child: LinearProgressIndicator(value: remplie, minHeight: 14, color: couleur, backgroundColor: fond),
            ),
          ],
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xxl, AppSpacing.sm, AppSpacing.xxl, AppSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.safeboxCompressionTitle, style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w500)),
            AppSpacing.vGapSm,
            Text(l10n.safeboxCompressionIntro, style: muet?.copyWith(height: 1.45)),
            AppSpacing.vGapXl,
            barre(l10n.safeboxCompressionIfOriginal, origine, 1, context.semantic.brandContainer,
                context.semantic.brandContainer),
            AppSpacing.vGapLg,
            barre(l10n.safeboxCompressionActual, quota.usedBytes, part, context.colors.primary,
                context.colors.surfaceContainerHighest),
            if (contenance != null) ...[
              AppSpacing.vGapXl,
              Container(
                padding: const EdgeInsets.all(AppSpacing.lg),
                decoration: BoxDecoration(color: context.semantic.brandContainer.withValues(alpha: 0.6), borderRadius: AppRadius.brMd),
                child: Row(
                  children: [
                    Icon(Icons.photo_library_outlined, color: context.colors.primary, size: 28),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.safeboxCompressionRoomFor(formatBytes(quota.freeBytes, l10n)), style: muet),
                          const SizedBox(height: 2),
                          Text(l10n.safeboxCompressionRoomValue(formatBytes(contenance, l10n)),
                              style: context.text.titleMedium
                                  ?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            AppSpacing.vGapLg,
            Text(l10n.safeboxCompressionNote,
                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant, height: 1.5)),
            AppSpacing.vGapXl,
            FilledButton(onPressed: () => Navigator.pop(context), child: Text(l10n.safeboxGotIt)),
          ],
        ),
      ),
    );
  }
}
