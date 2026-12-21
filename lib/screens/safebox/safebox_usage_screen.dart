//  « Ma consommation » (refonte du 21/12/2026, maquette validée) : en mots
//  simples, ce que l'inscrit a téléchargé ce mois-ci face à sa limite, d'où
//  ça vient, ce qui ne compte pas, et comment ça marche. Ses envois vers le
//  coffre et ses partages ouverts par d'autres sont dits pour information :
//  ils ne comptent pas pour lui.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_presenter.dart';
import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/byte_format.dart';
import '../../l10n/app_localizations.dart';
import 'safebox_pin_screens.dart';
import 'safebox_style.dart';

Future<void> showSafeboxUsage(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const SafeboxUsageScreen()));

/// « 1 janvier », ou « 01/01 » sans données de langue.
String safeboxDayMonth(AppLocalizations l10n, DateTime? d) {
  if (d == null) return '';
  final t = d.toLocal();
  try {
    return DateFormat.MMMMd(l10n.localeName).format(t);
  } catch (_) {
    return '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}';
  }
}

/// Couleur d'une jauge de téléchargement : orange dès 80 %, rouge à 100 %.
Color safeboxEgressColor(BuildContext context, SafeboxEgressWindow w) {
  if (w.reached) return context.colors.error;
  if (w.nearLimit) return Colors.orange.shade700;
  return context.colors.primary;
}

class SafeboxUsageScreen extends StatefulWidget {
  const SafeboxUsageScreen({super.key});

  @override
  State<SafeboxUsageScreen> createState() => _SafeboxUsageScreenState();
}

class _SafeboxUsageScreenState extends State<SafeboxUsageScreen> {
  late Future<SafeboxUsage> _usage;

  @override
  void initState() {
    super.initState();
    _usage = _charger();
  }

  /// Ouvert depuis une notification, coffre verrouillé : le code, puis la page.
  Future<SafeboxUsage> _charger() async {
    final c = context.read<SafeboxController>();
    try {
      return await c.fetchUsage();
    } on SafeboxHttpException catch (e) {
      if (e.code != 'SAFEBOX_LOCKED' || !mounted || !await showSafeboxUnlock(context)) rethrow;
      return c.fetchUsage();
    }
  }

  Future<void> _recharger() async {
    final c = context.read<SafeboxController>();
    setState(() => _usage = _charger());
    await Future.wait([_usage.then((_) {}, onError: (_) {}), c.refreshOverview()]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final quota = context.watch<SafeboxController>().overview?.quota;
    return Scaffold(
      backgroundColor: context.semantic.surfaceMuted,
      appBar: safeboxHeroAppBar(context, title: l10n.safeboxUsageTitle, subtitle: l10n.safeboxUsageSubtitle),
      body: RefreshIndicator(
        onRefresh: _recharger,
        child: FutureBuilder<SafeboxUsage>(
          future: _usage,
          builder: (context, snap) {
            final u = snap.data;
            return ListView(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
              children: [
                if (snap.connectionState != ConnectionState.done)
                  const Padding(padding: EdgeInsets.all(AppSpacing.xxxl), child: Center(child: CircularProgressIndicator()))
                else if (u == null)
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Text(
                      presenterErreur(l10n, snap.error, domaine: ErrorDomain.media, journaliser: false),
                      textAlign: TextAlign.center,
                      style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                    ),
                  )
                else ...[
                  _CeMois(usage: u),
                  _DouViennent(usage: u),
                  _NeComptePas(usage: u),
                  _CommentCaMarche(usage: u, quotaBytes: quota?.quotaBytes),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// « Ce mois-ci, vous avez téléchargé 2,1 Go sur les 3 Go permis. »
class _CeMois extends StatelessWidget {
  const _CeMois({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final w = usage.window;
    final limite = usage.limitBytes;
    final couleur = safeboxEgressColor(context, w);
    final date = safeboxDayMonth(l10n, usage.resetsAt);
    final reste = limite == null ? null : (limite - usage.usedBytes).clamp(0, limite);
    return SafeboxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.safeboxUsageThisMonth, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
          AppSpacing.vGapSm,
          Text.rich(TextSpan(children: [
            TextSpan(
              text: formatBytes(usage.usedBytes, l10n),
              style: context.text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.5),
            ),
            TextSpan(
              text: ' ${limite == null ? l10n.safeboxUsageNoLimit : l10n.safeboxUsageOfAllowed(formatBytes(limite, l10n))}',
              style: context.text.titleSmall?.copyWith(color: context.colors.onSurfaceVariant),
            ),
          ])),
          if (w.ratio case final ratio?) ...[
            AppSpacing.vGapMd,
            ClipRRect(
              borderRadius: AppRadius.brPill,
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 12,
                color: couleur,
                backgroundColor: context.colors.surfaceContainerHighest,
              ),
            ),
          ],
          if (usage.current && reste != null && date.isNotEmpty) ...[
            AppSpacing.vGapMd,
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: AppSpacing.md),
              decoration: BoxDecoration(
                color: w.reached ? context.colors.errorContainer : context.semantic.brandContainer.withValues(alpha: 0.6),
                borderRadius: AppRadius.brMd,
              ),
              child: Row(
                children: [
                  Icon(w.reached ? Icons.block : Icons.event_outlined,
                      size: 20, color: w.reached ? context.colors.error : context.colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      w.reached ? l10n.safeboxUsageReached(date) : l10n.safeboxUsageLeft(formatBytes(reste, l10n), date),
                      style: context.text.bodyMedium?.copyWith(height: 1.4),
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

class _LigneExpliquee extends StatelessWidget {
  const _LigneExpliquee({required this.marque, required this.titre, required this.detail, this.valeur});
  final Widget marque;
  final String titre;
  final String detail;
  final String? valeur;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          marque,
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titre, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(detail, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant, height: 1.4)),
              ],
            ),
          ),
          if (valeur != null) ...[
            AppSpacing.hGapSm,
            Text(valeur!, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          ],
        ],
      );
}

Widget _pastille(Color c) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Container(width: 12, height: 12, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
    );

/// « D'où viennent ces 2,1 Go ? » : ses propres fichiers, ce qu'on lui a partagé.
class _DouViennent extends StatelessWidget {
  const _DouViennent({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final sien = usage.ownBytes;
    final recu = usage.receivedBytes + usage.keptBytes;
    final partage = context.semantic.info;
    return SafeboxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.safeboxUsageWhere(formatBytes(usage.usedBytes, l10n)),
              style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w500)),
          if (sien + recu > 0) ...[
            AppSpacing.vGapMd,
            ClipRRect(
              borderRadius: AppRadius.brPill,
              child: SizedBox(
                height: 10,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (sien > 0) Expanded(flex: _part(sien, sien + recu), child: ColoredBox(color: context.colors.primary)),
                    if (sien > 0 && recu > 0) const SizedBox(width: 2),
                    if (recu > 0) Expanded(flex: _part(recu, sien + recu), child: ColoredBox(color: partage)),
                  ],
                ),
              ),
            ),
          ],
          AppSpacing.vGapLg,
          _LigneExpliquee(
            marque: _pastille(context.colors.primary),
            titre: l10n.safeboxUsageOwnTitle,
            detail: l10n.safeboxUsageOwnHint,
            valeur: formatBytes(sien, l10n),
          ),
          AppSpacing.vGapLg,
          _LigneExpliquee(
            marque: _pastille(partage),
            titre: l10n.safeboxUsageSharedTitle,
            detail: l10n.safeboxUsageSharedHint,
            valeur: formatBytes(recu, l10n),
          ),
        ],
      ),
    );
  }
}

/// Une part sur mille, jamais nulle (les flex de Flutter sont des entiers).
int _part(int octets, int total) => (octets * 1000 / total).round().clamp(1, 1000);

/// « Ce qui ne compte pas » : ses ajouts, et ses partages ouverts par d'autres.
class _NeComptePas extends StatelessWidget {
  const _NeComptePas({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final coche = Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(color: context.semantic.successContainer, shape: BoxShape.circle),
      child: Icon(Icons.check, size: 18, color: context.semantic.success),
    );
    return SafeboxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.safeboxUsageNotCounted, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w500)),
          AppSpacing.vGapLg,
          _LigneExpliquee(
            marque: coche,
            titre: l10n.safeboxUsageUploadsTitle,
            detail: l10n.safeboxUsageUploadsHint(formatBytes(usage.uploadBytes, l10n)),
          ),
          AppSpacing.vGapLg,
          _LigneExpliquee(
            marque: coche,
            titre: l10n.safeboxUsageOthersTitle,
            detail: l10n.safeboxUsageOthersHint(formatBytes(usage.readByOthersBytes, l10n)),
          ),
        ],
      ),
    );
  }
}

/// « Comment ça marche ? » en quatre règles courtes.
class _CommentCaMarche extends StatelessWidget {
  const _CommentCaMarche({required this.usage, required this.quotaBytes});
  final SafeboxUsage usage;
  final int? quotaBytes;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final limite = usage.limitBytes;
    final espace = quotaBytes;
    final regles = [
      if (limite != null && usage.factor > 0 && espace != null)
        l10n.safeboxUsageRuleLimit(usage.factor, formatBytes(limite, l10n), formatBytes(espace, l10n)),
      l10n.safeboxUsageRuleReset,
      l10n.safeboxUsageRuleResume,
      l10n.safeboxUsageRuleOwn,
    ];
    return SafeboxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.safeboxUsageHowTitle, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w500)),
          AppSpacing.vGapMd,
          for (final r in regles)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: context.colors.primary, shape: BoxShape.circle),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(r, style: context.text.bodyMedium?.copyWith(height: 1.45))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
