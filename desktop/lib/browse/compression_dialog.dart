// Ce que la compression fait gagner (refonte du 21/12/2026) : le bouton de la
// carte d'espace, et le détail dans une fenêtre au centre de l'écran.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../ui/common.dart';
import '../ui/style.dart';

/// Le texte du bouton, ou null si la compression n'a rien fait gagner de
/// visible : « 4 fois moins lourd… » dès 2 fois, sinon « 35 % plus léger… ».
/// Même règle que sur le téléphone.
String? compressionLabel(AppLocalizations l, SafeboxQuota q) {
  final origine = q.originalBytesToShow;
  if (origine == null || q.usedBytes <= 0) return null;
  final fois = origine / q.usedBytes;
  if (fois >= 2) return l.compressionTimes(fois.floor());
  final pourcent = ((1 - q.usedBytes / origine) * 100).round();
  return pourcent <= 0 ? null : l.compressionPercent(pourcent);
}

Future<void> showCompressionDialog(BuildContext context, SafeboxQuota quota) => showDialog<void>(
      context: context,
      builder: (context) => _Detail(quota: quota),
    );

class _Detail extends StatelessWidget {
  const _Detail({required this.quota});
  final SafeboxQuota quota;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final origine = quota.originalBytesToShow ?? quota.usedBytes;
    final part = origine <= 0 ? 1.0 : (quota.usedBytes / origine).clamp(0.02, 1.0);
    final contenance = quota.freeBytesAsOriginals;
    const muet = TextStyle(fontSize: 14, color: Palette.muted);
    Widget barre(String titre, int octets, double remplie, Color couleur, Color fond) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(titre, style: muet)),
            Text(formatBytes(context, octets), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ]),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: LinearProgressIndicator(value: remplie, minHeight: 14, color: couleur, backgroundColor: fond),
          ),
        ]);
    return Dialog(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(24))),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(32, 28, 32, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(l.compressionTitle, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w500))),
              IconButton(tooltip: l.close, onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
            const SizedBox(height: 8),
            Text(l.compressionIntro, style: muet.copyWith(height: 1.45)),
            const SizedBox(height: 22),
            barre(l.compressionIfOriginal, origine, 1, const Color(0xFFC5CAE9), const Color(0xFFC5CAE9)),
            const SizedBox(height: 18),
            barre(l.compressionActual, quota.usedBytes, part, Palette.brand, Palette.border),
            if (contenance != null) ...[
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: const Color(0xFFF2F3FB), borderRadius: BorderRadius.circular(16)),
                child: Row(children: [
                  const IconTile(icon: Icons.photo_library_outlined, size: 44),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.compressionRoomFor(formatBytes(context, quota.freeBytes)), style: muet),
                      const SizedBox(height: 2),
                      Text(l.compressionRoomValue(formatBytes(context, contenance)),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kHero)),
                    ]),
                  ),
                ]),
              ),
            ],
            const SizedBox(height: 18),
            Text(l.compressionNote, style: const TextStyle(fontSize: 12, color: Palette.muted, height: 1.5)),
            const SizedBox(height: 20),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44), shape: const StadiumBorder()),
                onPressed: () => Navigator.pop(context),
                child: Text(l.gotIt),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
