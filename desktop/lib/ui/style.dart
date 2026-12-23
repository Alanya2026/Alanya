// Le style des écrans du coffre sur ordinateur (refonte du 21/12/2026,
// maquettes validées) : cartes arrondies, carré d'icône teinté, ligne avec
// sa phrase explicative, en-tête de page avec le bouton Transferts.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'common.dart';

/// L'indigo profond de la carte d'espace et du profil.
const Color kHero = Color(0xFF283593);

/// Texte secondaire posé sur [kHero].
const Color kHeroMuted = Color(0xFFC5CAE9);

const BorderRadius kCardRadius = BorderRadius.all(Radius.circular(20));

const List<BoxShadow> kCardShadow = [BoxShadow(color: Color(0x0F1A237E), blurRadius: 3, offset: Offset(0, 1))];

/// Une carte blanche arrondie. Le fond est un Material : les lignes y
/// peignent leur effet d'appui.
class SCard extends StatelessWidget {
  const SCard({super.key, required this.child, this.padding = const EdgeInsets.all(24), this.color = Colors.white});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(borderRadius: kCardRadius, boxShadow: kCardShadow),
        child: Material(
          color: color,
          borderRadius: kCardRadius,
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      );
}

/// Un carré arrondi teinté qui porte une icône.
class IconTile extends StatelessWidget {
  const IconTile({super.key, required this.icon, this.color = kHero, this.background = Palette.brandContainer, this.size = 40});

  final IconData icon;
  final Color color;
  final Color background;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(size * 0.3)),
        child: Icon(icon, size: size * 0.55, color: color),
      );
}

/// Une ligne : icône, titre, phrase explicative, puis une valeur ou un
/// contrôle à droite.
class InfoRow extends StatelessWidget {
  const InfoRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.iconColor = kHero,
    this.iconBackground = Palette.brandContainer,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Color iconColor;
  final Color iconBackground;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(children: [
            IconTile(icon: icon, color: iconColor, background: iconBackground),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: const TextStyle(fontSize: 13, color: Palette.muted, height: 1.4)),
                ],
              ]),
            ),
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ]),
        ),
      );
}

/// Une valeur à droite d'une [InfoRow].
class RowValue extends StatelessWidget {
  const RowValue(this.text, {super.key, this.color = Palette.muted});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: color));
}

/// Des lignes dans une carte, séparées d'un trait, avec un titre facultatif
/// en petites capitales.
class RowGroup extends StatelessWidget {
  const RowGroup({super.key, this.title, required this.rows});
  final String? title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => SCard(
        padding: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 2),
              child: Text(title!.toUpperCase(),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, letterSpacing: 0.4, color: Palette.muted)),
            ),
          for (var i = 0; i < rows.length; i += 1) ...[
            if (i > 0) const Divider(height: 1, indent: 20, endIndent: 20),
            rows[i],
          ],
        ]),
      );
}

/// Ce que la coquille de la fenêtre offre aux écrans : ouvrir les
/// transferts et « Ma consommation » depuis n'importe où.
class ShellNav extends InheritedWidget {
  const ShellNav({
    super.key,
    required this.openTransfers,
    required this.openUsage,
    required this.openSubscription,
    required this.transfersCount,
    required super.child,
  });

  final VoidCallback openTransfers;
  final VoidCallback openUsage;

  /// « Mon abonnement » (22/12/2026).
  final VoidCallback openSubscription;

  /// Transferts en cours, pour le bouton de l'en-tête.
  final int transfersCount;

  static ShellNav? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ShellNav>();

  @override
  bool updateShouldNotify(ShellNav old) => old.transfersCount != transfersCount;
}

/// L'en-tête d'une page : titre, sous-titre, puis le bouton Transferts.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const []});

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final nav = ShellNav.maybeOf(context);
    final n = nav?.transfersCount ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: const TextStyle(fontSize: 14, color: Palette.muted)),
            ],
          ]),
        ),
        ...actions,
        if (nav != null) ...[
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: nav.openTransfers,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 40),
              backgroundColor: Colors.white,
              foregroundColor: kHero,
              side: const BorderSide(color: Palette.border),
              shape: const StadiumBorder(),
            ),
            icon: const Icon(Icons.swap_vert, size: 18),
            label: Text(n > 0 ? '${context.l.transfersTitle} · $n' : context.l.transfersTitle),
          ),
        ],
      ]),
    );
  }
}

/// « 1 janvier » : un jour et son mois, dans la langue de l'application.
String dayMonth(BuildContext context, DateTime? d) {
  if (d == null) return '';
  final t = d.toLocal();
  try {
    return DateFormat.MMMMd(Localizations.localeOf(context).toLanguageTag()).format(t);
  } catch (_) {
    return '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}';
  }
}
