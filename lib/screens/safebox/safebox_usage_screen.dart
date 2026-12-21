//  « Ma consommation » (21/12/2026) : l'espace du coffre, puis ce que
//  l'inscrit a téléchargé ce mois-ci face à sa limite (3 fois l'espace offert
//  par défaut, réglé dans l'admin), jour par jour, et d'où ça vient. Les envois
//  vers le coffre et ses partages lus par d'autres sont montrés pour
//  information : ils ne comptent pas pour lui.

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

Future<void> showSafeboxUsage(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const SafeboxUsageScreen()));

/// « le 1er janvier » est trop propre à chaque langue : la date seule, comme
/// le reste de l'application (« 1 janvier »), ou « 01/01 » sans données de
/// langue.
String safeboxDayMonth(AppLocalizations l10n, DateTime? d) {
  if (d == null) return '';
  final t = d.toLocal();
  try {
    return DateFormat.MMMMd(l10n.localeName).format(t);
  } catch (_) {
    return '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}';
  }
}

String _nomDuMois(AppLocalizations l10n, SafeboxUsage u) {
  final ym = u.yearMonth;
  if (ym == null) return u.period;
  try {
    return DateFormat.MMMM(l10n.localeName).format(DateTime(ym.year, ym.month));
  } catch (_) {
    return u.period;
  }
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
    final vue = context.watch<SafeboxController>().overview;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.safeboxUsageTitle)),
      body: RefreshIndicator(
        onRefresh: _recharger,
        child: FutureBuilder<SafeboxUsage>(
          future: _usage,
          builder: (context, snap) {
            final u = snap.data;
            return ListView(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              children: [
                if (vue != null) _CarteEspace(quota: vue.quota),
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
                  _CarteMois(usage: u),
                  _Lignes(usage: u),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg),
                    child: Text(l10n.safeboxUsageNote,
                        style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Carte extends StatelessWidget {
  const _Carte({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
        decoration: BoxDecoration(borderRadius: AppRadius.brMd, boxShadow: AppShadows.subtle),
        child: Material(
          color: context.colors.surface,
          borderRadius: AppRadius.brMd,
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: AppSpacing.card, child: child),
        ),
      );
}

class _Jauge extends StatelessWidget {
  const _Jauge({required this.ratio, required this.color});
  final double ratio;
  final Color color;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: AppRadius.brPill,
        child: LinearProgressIndicator(
          value: ratio,
          minHeight: 8,
          color: color,
          backgroundColor: context.colors.surfaceContainerHighest,
        ),
      );
}

/// Couleur d'une jauge de téléchargement : orange dès 80 %, rouge à 100 %.
Color safeboxEgressColor(BuildContext context, SafeboxEgressWindow w) {
  if (w.reached) return context.colors.error;
  if (w.nearLimit) return Colors.orange.shade700;
  return context.colors.primary;
}

class _CarteEspace extends StatelessWidget {
  const _CarteEspace({required this.quota});
  final SafeboxQuota quota;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _Carte(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.safeboxSpaceTitle, style: context.text.labelLarge?.copyWith(color: context.colors.onSurfaceVariant)),
          AppSpacing.vGapSm,
          Text(l10n.safeboxQuotaUsed(formatBytes(quota.usedBytes, l10n), formatBytes(quota.quotaBytes, l10n)),
              style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          AppSpacing.vGapSm,
          _Jauge(ratio: quota.ratio, color: quota.overQuota ? context.colors.error : context.colors.primary),
        ],
      ),
    );
  }
}

class _CarteMois extends StatelessWidget {
  const _CarteMois({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final w = usage.window;
    final ratio = w.ratio;
    final couleur = safeboxEgressColor(context, w);
    final limite = usage.limitBytes;
    return _Carte(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(l10n.safeboxUsageDownloadsIn(_nomDuMois(l10n, usage)),
                    style: context.text.labelLarge?.copyWith(color: context.colors.onSurfaceVariant)),
              ),
              if (ratio != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
                  decoration: BoxDecoration(color: couleur.withValues(alpha: 0.12), borderRadius: AppRadius.brPill),
                  child: Text('${(usage.usedBytes * 100 / limite!).round()} %',
                      style: context.text.labelMedium?.copyWith(color: couleur, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          AppSpacing.vGapSm,
          Text.rich(TextSpan(children: [
            TextSpan(
              text: formatBytes(usage.usedBytes, l10n),
              style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            TextSpan(
              text: limite == null ? '  ${l10n.safeboxUsageNoLimit}' : '  ${l10n.safeboxQuotaOutOf(formatBytes(limite, l10n))}',
              style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
            ),
          ])),
          if (ratio != null) ...[
            AppSpacing.vGapSm,
            _Jauge(ratio: ratio, color: couleur),
          ],
          AppSpacing.vGapLg,
          _Barres(usage: usage),
          if (usage.current && usage.resetsAt != null) ...[
            AppSpacing.vGapMd,
            Text(
              w.reached ? l10n.safeboxUsageReached(safeboxDayMonth(l10n, usage.resetsAt)) : l10n.safeboxUsageResets(safeboxDayMonth(l10n, usage.resetsAt)),
              style: context.text.bodySmall?.copyWith(color: w.reached ? couleur : context.colors.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// Une barre par jour du mois : ses fichiers en bas, ce qu'il a reçu au-dessus.
class _Barres extends StatelessWidget {
  const _Barres({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final ym = usage.yearMonth;
    if (ym == null) return const SizedBox.shrink();
    final nbJours = DateUtils.getDaysInMonth(ym.year, ym.month);
    final parJour = {for (final d in usage.days) d.dayOfMonth: d};
    final max = usage.days.fold<int>(0, (m, d) => d.totalBytes > m ? d.totalBytes : m);
    final sien = context.colors.primary;
    final recu = context.colors.tertiary;
    final l10n = context.l10n;
    String jour(int j) => safeboxDayMonth(l10n, DateTime(ym.year, ym.month, j));
    return Column(
      children: [
        SizedBox(
          height: 72,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var j = 1; j <= nbJours; j += 1)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Builder(builder: (_) {
                      final d = parJour[j];
                      if (d == null || max == 0 || d.totalBytes == 0) {
                        return Container(height: 2, color: context.colors.surfaceContainerHighest);
                      }
                      final h = 72 * d.totalBytes / max;
                      final hSien = h * d.ownBytes / d.totalBytes;
                      return Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(height: h - hSien, color: recu),
                          Container(height: hSien, color: sien),
                        ],
                      );
                    }),
                  ),
                ),
            ],
          ),
        ),
        AppSpacing.vGapXs,
        Row(
          children: [
            Text(jour(1), style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)),
            const Spacer(),
            Text(jour(nbJours), style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)),
          ],
        ),
      ],
    );
  }
}

class _Lignes extends StatelessWidget {
  const _Lignes({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget ligne(Color couleur, String titre, String? detail, int octets) => ListTile(
          leading: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: couleur, borderRadius: BorderRadius.circular(3)),
          ),
          minLeadingWidth: 12,
          title: Text(titre),
          subtitle: detail == null ? null : Text(detail),
          trailing: Text(formatBytes(octets, l10n),
              style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
        );
    return _Carte(
      child: Column(
        children: [
          ligne(context.colors.primary, l10n.safeboxUsageOwn, null, usage.ownBytes),
          const Divider(height: 1),
          ligne(context.colors.tertiary, l10n.safeboxUsageReceived, l10n.safeboxUsageReceivedHint,
              usage.receivedBytes + usage.keptBytes),
          const Divider(height: 1),
          ligne(Colors.teal, l10n.safeboxUsageUploads, l10n.safeboxUsageUploadsHint, usage.uploadBytes),
          const Divider(height: 1),
          ligne(context.colors.outline, l10n.safeboxUsageReadByOthers, l10n.safeboxUsageReadByOthersHint,
              usage.readByOthersBytes),
        ],
      ),
    );
  }
}
