//  « Compression C8x » (29/12/2026) : ce que la compression change pour
//  l'inscrit, ouvert depuis les réglages du coffre, sous « Ma consommation ».
//  Le texte est celui de l'équipe, revu avec elle ; `*…*` y marque le gras, comme dans une
//  discussion.

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import 'safebox_style.dart';

Future<void> showSafeboxC8x(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const SafeboxC8xScreen()));

/// La ligne des réglages.
class SafeboxC8xRow extends StatelessWidget {
  const SafeboxC8xRow({super.key});

  @override
  Widget build(BuildContext context) => SafeboxRow(
        icon: Icons.compress_rounded,
        iconColor: AppColors.safeboxMusic,
        iconBackground: AppColors.safeboxMusicContainer,
        title: context.l10n.safeboxC8xTitle,
        subtitle: context.l10n.safeboxC8xRowHint,
        onTap: () => showSafeboxC8x(context),
      );
}

class SafeboxC8xScreen extends StatelessWidget {
  const SafeboxC8xScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final titre = context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700);
    final corps = context.text.bodyMedium?.copyWith(height: 1.5);
    return Scaffold(
      backgroundColor: context.semantic.surfaceMuted,
      appBar: safeboxHeroAppBar(context, title: l10n.safeboxC8xTitle),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        children: [
          SafeboxCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.safeboxC8xHeading, style: titre),
                AppSpacing.vGapMd,
                _Gras(l10n.safeboxC8xIntro, style: corps),
                AppSpacing.vGapLg,
                _Point(l10n.safeboxC8xExample, style: corps),
                AppSpacing.vGapSm,
                _Point(l10n.safeboxC8xResult, style: corps),
              ],
            ),
          ),
          SafeboxCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.safeboxC8xHowTitle, style: titre),
                AppSpacing.vGapMd,
                _Gras(l10n.safeboxC8xHowBody, style: corps),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.texte, {this.style});
  final String texte;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('•  ', style: style?.copyWith(fontWeight: FontWeight.w700)),
          Expanded(child: _Gras(texte, style: style)),
        ],
      );
}

/// Un texte où `*…*` est en gras.
class _Gras extends StatelessWidget {
  const _Gras(this.texte, {this.style});
  final String texte;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(
          children: [
            for (final (i, morceau) in texte.split('*').indexed)
              TextSpan(text: morceau, style: i.isOdd ? const TextStyle(fontWeight: FontWeight.w700) : null),
          ],
        ),
        style: style,
      );
}
