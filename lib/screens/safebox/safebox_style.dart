//  Le style commun des écrans du coffre (refonte du 21/12/2026, maquettes
//  validées) : cartes arrondies, carré d'icône teinté, ligne de réglage avec
//  sa phrase explicative (« ne pas faire réfléchir l'utilisateur »), en-tête
//  indigo.

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';

/// L'indigo profond des en-têtes et de la carte d'espace.
const Color kSafeboxHero = AppColors.safeboxPhotos;

/// Texte secondaire posé sur [kSafeboxHero].
const Color kSafeboxHeroMuted = Color(0xFFC5CAE9);

const BorderRadius kSafeboxCardRadius = BorderRadius.all(Radius.circular(20));

/// Une carte blanche arrondie du coffre. Le fond est un Material : les
/// lignes y peignent leur effet d'appui.
class SafeboxCard extends StatelessWidget {
  const SafeboxCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.xl),
    this.margin = const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        decoration: const BoxDecoration(borderRadius: kSafeboxCardRadius, boxShadow: AppShadows.subtle),
        child: Material(
          color: color ?? context.colors.surface,
          borderRadius: kSafeboxCardRadius,
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      );
}

/// Un carré arrondi teinté qui porte une icône.
class SafeboxIconTile extends StatelessWidget {
  const SafeboxIconTile({super.key, required this.icon, this.color, this.background, this.size = 40});

  final IconData icon;
  final Color? color;
  final Color? background;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: background ?? context.semantic.brandContainer,
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: Icon(icon, size: size * 0.55, color: color ?? context.colors.primary),
      );
}

/// Une ligne de réglage : icône, titre, phrase explicative, valeur, chevron.
class SafeboxRow extends StatelessWidget {
  const SafeboxRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.valueColor,
    this.iconColor,
    this.iconBackground,
    this.onTap,
    this.trailingIcon = Icons.chevron_right,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? value;
  final Color? valueColor;
  final Color? iconColor;
  final Color? iconBackground;
  final VoidCallback? onTap;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.md, AppSpacing.md, AppSpacing.md),
          child: Row(
            children: [
              SafeboxIconTile(icon: icon, color: iconColor, background: iconBackground),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!,
                          style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant, height: 1.35)),
                    ],
                  ],
                ),
              ),
              if (value != null && value!.isNotEmpty) ...[
                AppSpacing.hGapSm,
                Text(value!,
                    style: context.text.bodyMedium?.copyWith(
                      color: valueColor ?? context.colors.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    )),
              ],
              if (trailingIcon != null) Icon(trailingIcon, color: context.colors.outline),
            ],
          ),
        ),
      );
}

/// Des lignes [SafeboxRow] dans une carte, séparées d'un trait, avec un titre
/// facultatif en petites capitales.
class SafeboxRowGroup extends StatelessWidget {
  const SafeboxRowGroup({super.key, this.title, required this.rows});

  final String? title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => SafeboxCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.lg, AppSpacing.xl, 2),
                child: Text(title!.toUpperCase(),
                    style: context.text.labelMedium
                        ?.copyWith(color: context.colors.onSurfaceVariant, letterSpacing: 0.4, fontWeight: FontWeight.w500)),
              ),
            for (var i = 0; i < rows.length; i += 1) ...[
              if (i > 0) Divider(height: 1, indent: AppSpacing.xl, color: context.colors.outlineVariant),
              rows[i],
            ],
          ],
        ),
      );
}

/// Un en-tête indigo pour les écrans secondaires du coffre (Ma consommation,
/// Réglages, Transferts) : titre et sous-titre.
PreferredSizeWidget safeboxHeroAppBar(BuildContext context, {required String title, String? subtitle, PreferredSizeWidget? bottom}) =>
    AppBar(
      backgroundColor: kSafeboxHero,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: subtitle == null ? kToolbarHeight : 68,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: context.text.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w500)),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(subtitle, style: context.text.bodySmall?.copyWith(color: kSafeboxHeroMuted)),
            ),
        ],
      ),
      bottom: bottom,
    );
