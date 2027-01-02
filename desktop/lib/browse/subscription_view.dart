// « Mon abonnement » sur ordinateur (lot 3, 22/12/2026) : à gauche mon offre
// et ce que mon coffre a vraiment, avec la fin de la période (rappel orange
// les 7 derniers jours) ; à droite toutes les offres, sans bouton ni prix,
// avec leur « stockage C8x » (grille officielle du 02/01/2027) ; dessous, où
// souscrire. Tout vient de GET /api/safebox/plans.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../ui/common.dart';
import '../ui/style.dart';

/// Le nom de mon offre : celui de l'offre payante, « Découverte », ou
/// « Équipe Alanya ».
String currentPlanName(AppLocalizations l, SafeboxCurrentPlan c) {
  if (c.team) return l.subscriptionTeamName;
  if (c.free) return l.subscriptionFreeName;
  return safeboxLocalizedName(c.names, l.localeName) ?? c.plan ?? '';
}

class SubscriptionView extends StatefulWidget {
  const SubscriptionView({super.key});

  @override
  State<SubscriptionView> createState() => _SubscriptionViewState();
}

class _SubscriptionViewState extends State<SubscriptionView> {
  Future<SafeboxPlans>? _plans;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _plans ??= context.vault.refreshPlans();
  }

  Future<void> _recharger() async {
    setState(() => _plans = context.vault.refreshPlans());
    await _plans!.then((_) {}, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return FutureBuilder<SafeboxPlans>(
      future: _plans,
      builder: (context, snap) {
        final p = snap.data;
        return RefreshIndicator(
          onRefresh: _recharger,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(40, 28, 40, 32),
            children: [
              PageHeader(title: l.subscriptionTitle, subtitle: l.subscriptionSubtitle),
              if (snap.connectionState != ConnectionState.done)
                const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
              else if (p == null)
                ErrorPanel(error: snap.error, onRetry: _recharger)
              else
                LayoutBuilder(builder: (context, c) {
                  final gauche = _MonOffre(plans: p);
                  final droite = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(l.subscriptionAllPlans, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                    _ToutesLesOffres(plans: p),
                    const SizedBox(height: 12),
                    Text('${l.subscriptionC8xExplain}\n\n${l.subscriptionPayment}', style: const TextStyle(fontSize: 13, color: Palette.muted)),
                  ]);
                  if (c.maxWidth < 860) {
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [gauche, const SizedBox(height: 24), droite]);
                  }
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 4, child: gauche),
                    const SizedBox(width: 24),
                    Expanded(flex: 5, child: droite),
                  ]);
                }),
            ],
          ),
        );
      },
    );
  }
}

/// La carte indigo : mon offre, ce qu'elle donne, sa fin.
class _MonOffre extends StatelessWidget {
  const _MonOffre({required this.plans});
  final SafeboxPlans plans;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final c = plans.current;
    final pastille = c.free && !c.team ? l.subscriptionFreePrice : null;
    final inclus = [
      l.subscriptionSpace(formatBytes(context, c.quotaBytes)),
      l.subscriptionMaxFile(formatBytes(context, c.maxFileBytes)),
      if (c.monthlyBytes != null) l.subscriptionMonthly(formatBytes(context, c.monthlyBytes!)),
    ];
    return SCard(
      color: kHero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l.subscriptionYourPlan, style: const TextStyle(fontSize: 13, color: kHeroMuted)),
        const SizedBox(height: 4),
        Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(currentPlanName(l, c), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white)),
          if (pastille != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
              child: Text(pastille, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white)),
            ),
        ]),
        const SizedBox(height: 16),
        for (final ligne in inclus)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              const Icon(Icons.check_rounded, size: 18, color: kHeroMuted),
              const SizedBox(width: 10),
              Expanded(child: Text(ligne, style: const TextStyle(fontSize: 15, color: Colors.white))),
            ]),
          ),
        if (c.endsAt != null) ...[
          const SizedBox(height: 8),
          c.endsSoon(DateTime.now())
              ? EndsSoonNotice(plans: plans, onHero: true)
              : Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    const Icon(Icons.event_outlined, size: 18, color: Colors.white),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        c.autoRenew
                            ? l.subscriptionRenews(dayMonth(context, c.endsAt))
                            : l.subscriptionValidUntil(_dateLongue(l, c.endsAt!)),
                        style: const TextStyle(fontSize: 14, color: Colors.white),
                      ),
                    ),
                  ]),
                ),
        ],
      ]),
    );
  }
}

String _dateLongue(AppLocalizations l, DateTime d) {
  try {
    return DateFormat.yMMMMd(l.localeName).format(d.toLocal());
  } catch (_) {
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}

/// Le rappel des 7 derniers jours, sur la carte indigo ou sur l'accueil.
class EndsSoonNotice extends StatelessWidget {
  const EndsSoonNotice({super.key, required this.plans, this.onHero = false, this.onTap});
  final SafeboxPlans plans;
  final bool onHero;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final c = plans.current;
    final quand = l.subscriptionEndsIn(c.daysLeft(DateTime.now()) ?? 0);
    const brun = Color(0xFF5F3700);
    return Material(
      color: const Color(0xFFFFF1DC),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.schedule_rounded, size: 20, color: Colors.orange.shade800),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(onHero ? quand : l.subscriptionEndsSoonTitle(currentPlanName(l, c), quand),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: brun)),
                const SizedBox(height: 2),
                Text(l.subscriptionAfterEnd(formatBytes(context, plans.freeQuotaBytes)),
                    style: const TextStyle(fontSize: 13, color: brun)),
              ]),
            ),
            if (onTap != null) Icon(Icons.chevron_right, color: Colors.orange.shade800),
          ]),
        ),
      ),
    );
  }
}

/// Les offres, sans bouton : la gratuite d'abord, la mienne marquée.
class _ToutesLesOffres extends StatelessWidget {
  const _ToutesLesOffres({required this.plans});
  final SafeboxPlans plans;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final c = plans.current;
    final lignes = <Widget>[
      _Ligne(
        name: l.subscriptionFreeName,
        detail: l.subscriptionOffer(formatBytes(context, plans.freeQuotaBytes), formatBytes(context, plans.freeMaxFileBytes)),
        c8x: formatBytes(context, safeboxC8xBytes(plans.freeQuotaBytes)),
        badge: l.subscriptionFreeMonths,
        mine: c.free && !c.team,
        recommended: false,
      ),
      for (final o in plans.offers)
        _Ligne(
          name: safeboxLocalizedName(o.names, l.localeName) ?? o.code,
          detail: l.subscriptionOffer(
              formatBytes(context, o.safeboxBytes ?? plans.freeQuotaBytes), formatBytes(context, o.maxFileBytes)),
          c8x: formatBytes(context, safeboxC8xBytes(o.safeboxBytes ?? plans.freeQuotaBytes)),
          mine: o.code == c.plan,
          recommended: o.recommended,
        ),
    ];
    return SCard(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < lignes.length; i += 1) ...[
          if (i > 0) const Divider(height: 1, color: Palette.border),
          lignes[i],
        ],
      ]),
    );
  }
}

class _Ligne extends StatelessWidget {
  const _Ligne({
    required this.name,
    required this.detail,
    required this.c8x,
    required this.mine,
    required this.recommended,
    this.badge,
  });

  final String name;
  final String detail;

  /// « 200 Go » : le stockage C8x de l'offre.
  final String c8x;
  final String? badge;
  final bool mine;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    Widget pastille(String texte, Color fond, Color couleur) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: fond, borderRadius: BorderRadius.circular(10)),
          child: Text(texte, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: couleur)),
        );
    return Container(
      color: mine ? Palette.brandContainer : null,
      padding: const EdgeInsets.fromLTRB(20, 14, 18, 14),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(name,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: mine ? kHero : Palette.text)),
              if (mine) pastille(l.subscriptionYourPlan, kHero, Colors.white),
              if (badge != null) pastille(badge!, Palette.background, Palette.muted),
              if (recommended && !mine) pastille(l.subscriptionRecommended, const Color(0xFFFDECEA), Palette.danger),
            ]),
            const SizedBox(height: 3),
            Text(detail, style: const TextStyle(fontSize: 13, color: Palette.muted)),
          ]),
        ),
        const SizedBox(width: 12),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(c8x, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          Text(l.subscriptionC8x, style: const TextStyle(fontSize: 12, color: Palette.muted)),
        ]),
      ]),
    );
  }
}
