//  « Mon abonnement » (lot 3, maquettes du 22/12/2026) : en haut, mon offre et
//  ce que mon coffre a vraiment (espace, taille d'un fichier, téléchargements
//  du mois) avec la fin de la période ; dessous, toutes les offres, montrées
//  sans bouton ; une phrase sur le paiement. Les 7 derniers jours d'une offre
//  payante, un rappel orange (ici et sur l'accueil du coffre).
//
//  Tout vient du serveur (GET /api/safebox/plans) : la liste suit les offres
//  réellement en vente, l'espace celui que le coffre accorde.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/config/canal_app.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_presenter.dart';
import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../l10n/app_localizations.dart';
import 'safebox_style.dart';
import 'safebox_usage_screen.dart' show safeboxDayMonth;

Future<void> showSafeboxSubscription(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const SafeboxSubscriptionScreen()));

/// Le nom de mon offre : celui de l'offre payante, « Découverte », ou
/// « Équipe Alanya ».
String safeboxCurrentPlanName(AppLocalizations l10n, SafeboxCurrentPlan c) {
  if (c.team) return l10n.safeboxSubscriptionTeamName;
  if (c.free) return l10n.safeboxSubscriptionFreeName;
  return safeboxLocalizedName(c.names, l10n.localeName) ?? c.plan ?? '';
}

/// « 6 000 FCFA ».
String safeboxPlanPrice(AppLocalizations l10n, SafeboxPlanOffer o) {
  String montant;
  try {
    montant = NumberFormat.decimalPattern(l10n.localeName).format(o.price);
  } catch (_) {
    montant = '${o.price}';
  }
  return o.currency == 'XAF' ? l10n.safeboxSubscriptionPrice(montant) : '$montant ${o.currency}';
}

/// « par an », « par mois », « pour 6 mois ».
String safeboxPlanPeriod(AppLocalizations l10n, int months) => switch (months) {
      12 => l10n.safeboxSubscriptionPerYear,
      1 => l10n.safeboxSubscriptionPerMonth,
      _ => l10n.safeboxSubscriptionPerMonths(months),
    };

class SafeboxSubscriptionScreen extends StatefulWidget {
  const SafeboxSubscriptionScreen({super.key});

  @override
  State<SafeboxSubscriptionScreen> createState() => _SafeboxSubscriptionScreenState();
}

class _SafeboxSubscriptionScreenState extends State<SafeboxSubscriptionScreen> {
  late Future<SafeboxPlans> _plans;

  @override
  void initState() {
    super.initState();
    _plans = context.read<SafeboxController>().refreshPlans();
  }

  Future<void> _recharger() async {
    setState(() => _plans = context.read<SafeboxController>().refreshPlans());
    await _plans.then((_) {}, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      backgroundColor: context.semantic.surfaceMuted,
      appBar: safeboxHeroAppBar(context, title: l10n.safeboxSubscriptionTitle),
      body: RefreshIndicator(
        onRefresh: _recharger,
        child: FutureBuilder<SafeboxPlans>(
          future: _plans,
          builder: (context, snap) {
            final p = snap.data;
            return ListView(
              padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
              children: [
                if (snap.connectionState != ConnectionState.done)
                  const Padding(padding: EdgeInsets.all(AppSpacing.xxxl), child: Center(child: CircularProgressIndicator()))
                else if (p == null)
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Text(
                      presenterErreur(l10n, snap.error, domaine: ErrorDomain.media, journaliser: false),
                      textAlign: TextAlign.center,
                      style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                    ),
                  )
                else ...[
                  _MonOffre(plans: p),
                  // Version des stores : mon offre seulement — ni la liste des
                  // offres et de leurs prix, ni le paiement (voir CanalApp).
                  if (!CanalApp.store) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.xl, AppSpacing.sm),
                      child: Text(l10n.safeboxSubscriptionAllPlans,
                          style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
                    ),
                    _ToutesLesOffres(plans: p),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
                      child: Text(l10n.safeboxSubscriptionPayment,
                          style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                    ),
                  ],
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// La carte indigo du haut : mon offre, ce qu'elle donne, sa fin.
class _MonOffre extends StatelessWidget {
  const _MonOffre({required this.plans});
  final SafeboxPlans plans;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = plans.current;
    final offre = c.plan == null ? null : plans.offers.where((o) => o.code == c.plan).firstOrNull;
    // Version des stores : pas de prix.
    final pastille = c.team || CanalApp.store
        ? null
        : c.free
            ? l10n.safeboxSubscriptionFreePrice
            : offre == null
                ? null
                : '${safeboxPlanPrice(l10n, offre)} ${safeboxPlanPeriod(l10n, offre.durationMonths)}';
    const blanc = Colors.white;
    final inclus = [
      l10n.safeboxSubscriptionSpace(formatBytes(c.quotaBytes, l10n)),
      l10n.safeboxSubscriptionMaxFile(formatBytes(c.maxFileBytes, l10n)),
      if (c.monthlyBytes != null) l10n.safeboxSubscriptionMonthly(formatBytes(c.monthlyBytes!, l10n)),
    ];
    return SafeboxCard(
      color: kSafeboxHero,
      margin: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.safeboxSubscriptionYourPlan, style: context.text.bodyMedium?.copyWith(color: kSafeboxHeroMuted)),
          AppSpacing.vGapXs,
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(safeboxCurrentPlanName(l10n, c),
                  style: context.text.headlineSmall?.copyWith(color: blanc, fontWeight: FontWeight.w700)),
              if (pastille != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(color: blanc.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
                  child: Text(pastille, style: context.text.labelMedium?.copyWith(color: blanc)),
                ),
            ],
          ),
          AppSpacing.vGapMd,
          for (final ligne in inclus)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Row(
                children: [
                  const Icon(Icons.check_rounded, size: 18, color: kSafeboxHeroMuted),
                  const SizedBox(width: 10),
                  Expanded(child: Text(ligne, style: context.text.bodyMedium?.copyWith(color: blanc))),
                ],
              ),
            ),
          if (c.endsAt != null) ...[
            AppSpacing.vGapXs,
            c.endsSoon(DateTime.now())
                ? SafeboxEndsSoonNotice(plans: plans, onHero: true)
                : Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(color: blanc.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                    child: Row(
                      children: [
                        const Icon(Icons.event_outlined, size: 18, color: blanc),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            c.autoRenew
                                ? l10n.safeboxSubscriptionRenews(safeboxDayMonth(l10n, c.endsAt))
                                : l10n.safeboxSubscriptionValidUntil(_dateLongue(l10n, c.endsAt!)),
                            style: context.text.bodyMedium?.copyWith(color: blanc),
                          ),
                        ),
                      ],
                    ),
                  ),
          ],
        ],
      ),
    );
  }
}

/// « 14 mars 2027 ».
String _dateLongue(AppLocalizations l10n, DateTime d) {
  try {
    return DateFormat.yMMMMd(l10n.localeName).format(d.toLocal());
  } catch (_) {
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}

/// Le rappel des 7 derniers jours : « Plus : se termine dans 5 jours. Après
/// cette date, votre espace repasse à 1 Go. » Sur la carte indigo, ou seul
/// (accueil du coffre, appui : « Mon abonnement »).
class SafeboxEndsSoonNotice extends StatelessWidget {
  const SafeboxEndsSoonNotice({super.key, required this.plans, this.onHero = false, this.onTap});
  final SafeboxPlans plans;
  final bool onHero;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = plans.current;
    final jours = c.daysLeft(DateTime.now()) ?? 0;
    final quand = l10n.safeboxSubscriptionEndsIn(jours);
    final orange = Colors.orange.shade800;
    final texte = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          onHero ? quand : l10n.safeboxSubscriptionEndsSoonTitle(safeboxCurrentPlanName(l10n, c), quand),
          style: context.text.titleSmall?.copyWith(color: const Color(0xFF5F3700), fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Text(l10n.safeboxSubscriptionAfterEnd(formatBytes(plans.freeQuotaBytes, l10n)),
            style: context.text.bodySmall?.copyWith(color: const Color(0xFF5F3700))),
      ],
    );
    return Material(
      color: const Color(0xFFFFF1DC),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.schedule_rounded, size: 20, color: orange),
              const SizedBox(width: 10),
              Expanded(child: texte),
              if (onTap != null) Icon(Icons.chevron_right, color: orange),
            ],
          ),
        ),
      ),
    );
  }
}

/// La liste des offres, sans bouton : l'offre gratuite d'abord, puis celles en
/// vente ; la mienne marquée « Votre offre ».
class _ToutesLesOffres extends StatelessWidget {
  const _ToutesLesOffres({required this.plans});
  final SafeboxPlans plans;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = plans.current;
    final lignes = <Widget>[
      _LigneOffre(
        name: l10n.safeboxSubscriptionFreeName,
        detail: l10n.safeboxSubscriptionOffer(
            formatBytes(plans.freeQuotaBytes, l10n), formatBytes(plans.freeMaxFileBytes, l10n)),
        price: l10n.safeboxSubscriptionFreePrice,
        period: null,
        mine: c.free && !c.team,
        recommended: false,
      ),
      for (final o in plans.offers)
        _LigneOffre(
          name: safeboxLocalizedName(o.names, l10n.localeName) ?? o.code,
          detail: l10n.safeboxSubscriptionOffer(
              formatBytes(o.safeboxBytes ?? plans.freeQuotaBytes, l10n), formatBytes(o.maxFileBytes, l10n)),
          price: safeboxPlanPrice(l10n, o),
          period: safeboxPlanPeriod(l10n, o.durationMonths),
          mine: o.code == c.plan,
          recommended: o.recommended,
        ),
    ];
    return SafeboxCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < lignes.length; i += 1) ...[
            if (i > 0) Divider(height: 1, color: context.colors.outlineVariant),
            lignes[i],
          ],
        ],
      ),
    );
  }
}

class _LigneOffre extends StatelessWidget {
  const _LigneOffre({
    required this.name,
    required this.detail,
    required this.price,
    required this.period,
    required this.mine,
    required this.recommended,
  });

  final String name;
  final String detail;
  final String price;
  final String? period;
  final bool mine;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget pastille(String texte, Color fond, Color couleur) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: fond, borderRadius: BorderRadius.circular(10)),
          child: Text(texte, style: context.text.labelSmall?.copyWith(color: couleur, fontWeight: FontWeight.w500)),
        );
    return Container(
      color: mine ? context.semantic.brandContainer : null,
      padding: const EdgeInsets.fromLTRB(AppSpacing.xl, 14, AppSpacing.lg, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(name,
                        style: context.text.titleSmall?.copyWith(
                          fontWeight: FontWeight.w500,
                          color: mine ? context.colors.primary : null,
                        )),
                    if (mine) pastille(l10n.safeboxSubscriptionYourPlanBadge, context.colors.primary, Colors.white),
                    if (recommended && !mine)
                      pastille(l10n.safeboxSubscriptionRecommended, const Color(0xFFFDECEA), const Color(0xFFB3261E)),
                  ],
                ),
                const SizedBox(height: 3),
                Text(detail, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
              ],
            ),
          ),
          AppSpacing.hGapSm,
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(price, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (period != null)
                Text(period!, style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)),
            ],
          ),
        ],
      ),
    );
  }
}
