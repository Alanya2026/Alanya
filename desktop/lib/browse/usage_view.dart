// « Ma consommation » sur ordinateur (refonte du 21/12/2026, maquette
// validée) : en mots simples, ce que l'inscrit a téléchargé ce mois-ci face
// à sa limite, d'où ça vient, ce qui ne compte pas, et comment ça marche.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../ui/common.dart';
import '../ui/style.dart';

class UsageView extends StatefulWidget {
  const UsageView({super.key});

  @override
  State<UsageView> createState() => _UsageViewState();
}

class _UsageViewState extends State<UsageView> {
  Future<SafeboxUsage>? _usage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _usage ??= context.vault.api.fetchSafeboxUsage();
  }

  Future<void> _recharger() async {
    final vault = context.vault;
    setState(() => _usage = vault.api.fetchSafeboxUsage());
    await Future.wait([_usage!.then((_) {}, onError: (_) {}), vault.refresh()]);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final quota = context.vault.overview?.quota;
    return FutureBuilder<SafeboxUsage>(
      future: _usage,
      builder: (context, snap) {
        final u = snap.data;
        return RefreshIndicator(
          onRefresh: _recharger,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(40, 28, 40, 32),
            children: [
              PageHeader(title: l.navUsage, subtitle: l.usageSubtitle),
              if (snap.connectionState != ConnectionState.done)
                const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
              else if (u == null)
                ErrorPanel(error: snap.error, onRetry: _recharger)
              else
                LayoutBuilder(builder: (context, c) {
                  final gauche = [_CeMois(usage: u), _DouViennent(usage: u)];
                  final droite = [_NeComptePas(usage: u), _CommentCaMarche(usage: u, quotaBytes: quota?.quotaBytes)];
                  Widget colonne(List<Widget> cartes) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [for (final w in cartes) Padding(padding: const EdgeInsets.only(bottom: 20), child: w)],
                      );
                  if (c.maxWidth < 860) return colonne([...gauche, ...droite]);
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: colonne(gauche)),
                    const SizedBox(width: 20),
                    Expanded(child: colonne(droite)),
                  ]);
                }),
            ],
          ),
        );
      },
    );
  }
}

const _muet = TextStyle(fontSize: 13, color: Palette.muted, height: 1.4);
const _titre = TextStyle(fontSize: 17, fontWeight: FontWeight.w500);

class _CeMois extends StatelessWidget {
  const _CeMois({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final w = usage.window;
    final limite = usage.limitBytes;
    final couleur = w.reached ? Palette.danger : w.nearLimit ? Palette.warning : Palette.brand;
    final date = dayMonth(context, usage.resetsAt);
    final reste = limite == null ? null : (limite - usage.usedBytes).clamp(0, limite);
    return SCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l.usageThisMonth, style: const TextStyle(fontSize: 14, color: Palette.muted)),
        const SizedBox(height: 8),
        Text.rich(TextSpan(children: [
          TextSpan(
            text: formatBytes(context, usage.usedBytes),
            style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700, letterSpacing: -0.5),
          ),
          TextSpan(
            text: ' ${limite == null ? l.usageNoLimit : l.usageOfAllowed(formatBytes(context, limite))}',
            style: const TextStyle(fontSize: 17, color: Palette.muted),
          ),
        ])),
        if (w.ratio case final ratio?) ...[
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: ratio, minHeight: 12, color: couleur, backgroundColor: Palette.border),
          ),
        ],
        if (usage.current && reste != null && date.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: w.reached ? const Color(0xFFFDECEC) : const Color(0xFFF2F3FB),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              w.reached ? l.usageReached(date) : l.usageLeft(formatBytes(context, reste), date),
              style: const TextStyle(fontSize: 14, height: 1.4),
            ),
          ),
        ],
      ]),
    );
  }
}

class _Ligne extends StatelessWidget {
  const _Ligne({required this.marque, required this.titre, required this.detail, this.valeur});
  final Widget marque;
  final String titre;
  final String detail;
  final String? valeur;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        marque,
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titre, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(detail, style: _muet),
          ]),
        ),
        if (valeur != null) ...[
          const SizedBox(width: 8),
          Text(valeur!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        ],
      ]);
}

Widget _pastille(Color c) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Container(width: 12, height: 12, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
    );

const _partage = Color(0xFF0C8599);

class _DouViennent extends StatelessWidget {
  const _DouViennent({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final sien = usage.ownBytes;
    final recu = usage.receivedBytes + usage.keptBytes;
    int part(int o) => (o * 1000 / (sien + recu)).round().clamp(1, 1000);
    return SCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l.usageWhere(formatBytes(context, usage.usedBytes)), style: _titre),
        if (sien + recu > 0) ...[
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 10,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (sien > 0) Expanded(flex: part(sien), child: const ColoredBox(color: Palette.brand)),
                if (sien > 0 && recu > 0) const SizedBox(width: 2),
                if (recu > 0) Expanded(flex: part(recu), child: const ColoredBox(color: _partage)),
              ]),
            ),
          ),
        ],
        const SizedBox(height: 18),
        _Ligne(marque: _pastille(Palette.brand), titre: l.usageOwnTitle, detail: l.usageOwnHint, valeur: formatBytes(context, sien)),
        const SizedBox(height: 16),
        _Ligne(marque: _pastille(_partage), titre: l.usageSharedTitle, detail: l.usageSharedHint, valeur: formatBytes(context, recu)),
      ]),
    );
  }
}

class _NeComptePas extends StatelessWidget {
  const _NeComptePas({required this.usage});
  final SafeboxUsage usage;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final coche = Container(
      width: 32,
      height: 32,
      decoration: const BoxDecoration(color: Color(0xFFE2F6EC), shape: BoxShape.circle),
      child: const Icon(Icons.check, size: 18, color: Color(0xFF11764A)),
    );
    return SCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l.usageNotCounted, style: _titre),
        const SizedBox(height: 18),
        _Ligne(marque: coche, titre: l.usageUploadsTitle, detail: l.usageUploadsHint(formatBytes(context, usage.uploadBytes))),
        const SizedBox(height: 16),
        _Ligne(marque: coche, titre: l.usageOthersTitle, detail: l.usageOthersHint(formatBytes(context, usage.readByOthersBytes))),
      ]),
    );
  }
}

class _CommentCaMarche extends StatelessWidget {
  const _CommentCaMarche({required this.usage, required this.quotaBytes});
  final SafeboxUsage usage;
  final int? quotaBytes;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final limite = usage.limitBytes;
    final espace = quotaBytes;
    final regles = [
      if (limite != null && usage.factor > 0 && espace != null)
        l.usageRuleLimit(usage.factor, formatBytes(context, limite), formatBytes(context, espace)),
      l.usageRuleReset,
      l.usageRuleResume,
      l.usageRuleOwn,
    ];
    return SCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l.usageHowTitle, style: _titre),
        const SizedBox(height: 12),
        for (final r in regles)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Container(width: 6, height: 6, decoration: const BoxDecoration(color: Palette.brand, shape: BoxShape.circle)),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(r, style: const TextStyle(fontSize: 14, height: 1.45))),
            ]),
          ),
      ]),
    );
  }
}
