// Les transferts (refonte du 21/12/2026, maquette validée) : un écran à part,
// ouvert par le bouton « Transferts » de l'en-tête. Envois vers le coffre (la
// liste, un par un) et enregistrements sur l'ordinateur ; les barres du bas
// de la fenêtre restent pour suivre d'un coup d'œil.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../core/exporter.dart';
import '../ui/common.dart';
import '../ui/style.dart';
import '../ui/system.dart';
import 'transfer_bar.dart';

class TransfersView extends StatefulWidget {
  const TransfersView({super.key});

  @override
  State<TransfersView> createState() => _TransfersViewState();
}

class _TransfersViewState extends State<TransfersView> {
  int _onglet = 0;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final vault = context.vault;
    return ListenableBuilder(
      listenable: Listenable.merge([vault.uploads, vault.exporter]),
      builder: (context, _) {
        final jobs = vault.uploads.jobs.reversed.toList();
        final enCours = jobs.where((j) => j.state != SafeboxUploadState.completed).toList();
        final tache = vault.exporter.task;
        final nTelechargements = tache?.state == ExportState.running ? 1 : 0;
        Widget onglet(int i, String texte) {
          final on = _onglet == i;
          return Material(
            color: on ? kHero : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => setState(() => _onglet = i),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                child: Text(texte,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: on ? Colors.white : kHero)),
              ),
            ),
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(40, 28, 40, 32),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: Row(children: [
                Expanded(child: Text(l.transfersTitle, style: Theme.of(context).textTheme.headlineSmall)),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(color: Palette.brandContainer, borderRadius: BorderRadius.circular(14)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    onglet(0, '${l.transfersUploads} · ${enCours.length}'),
                    const SizedBox(width: 4),
                    onglet(1, '${l.transfersDownloads} · $nTelechargements'),
                  ]),
                ),
              ]),
            ),
            if (_onglet == 0) ..._envois(context, jobs, enCours) else ..._telechargements(context, tache),
          ],
        );
      },
    );
  }

  List<Widget> _envois(BuildContext context, List<SafeboxUploadJob> jobs, List<SafeboxUploadJob> enCours) {
    final l = context.l;
    final uploads = context.vault.uploads;
    if (jobs.isEmpty) return [_Vide(texte: l.transfersNoUploads)];
    final actifs = enCours.where(uploadActive).toList();
    final total = enCours.fold<int>(0, (s, j) => s + j.storedSize);
    final envoye = enCours.fold<int>(0, (s, j) => s + j.sentBytes);
    final enPause = enCours.any((j) => j.state == SafeboxUploadState.paused);
    final finis = jobs.where((j) => j.state == SafeboxUploadState.completed).toList();
    final pilule = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 40),
      shape: const StadiumBorder(),
      side: const BorderSide(color: Color(0xFFCBD0E0)),
      backgroundColor: Colors.white,
    );
    Widget liste(List<SafeboxUploadJob> js) => SCard(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Column(children: [
            for (var i = 0; i < js.length; i += 1) ...[
              if (i > 0) const Divider(height: 1),
              UploadRow(job: js[i], uploads: uploads),
            ],
          ]),
        );
    return [
      if (enCours.isNotEmpty) ...[
        SCard(
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(TextSpan(children: [
                  TextSpan(text: formatBytes(context, envoye), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
                  TextSpan(text: ' ${l.spaceOutOf(formatBytes(context, total))}', style: const TextStyle(fontSize: 15, color: Palette.muted)),
                ])),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: total <= 0 ? 0 : envoye / total, minHeight: 8, backgroundColor: Palette.border),
                ),
              ]),
            ),
            const SizedBox(width: 24),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (enPause) OutlinedButton(style: pilule, onPressed: uploads.resumePaused, child: Text(l.resumeAll)),
              if (actifs.isNotEmpty) OutlinedButton(style: pilule, onPressed: uploads.pauseAll, child: Text(l.pauseAll)),
              OutlinedButton(
                style: pilule.copyWith(foregroundColor: const WidgetStatePropertyAll(Palette.danger)),
                onPressed: () => confirmCancelAllUploads(context),
                child: Text(l.cancelAll),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 20),
        _Section(l.transfersInProgress),
        liste(enCours),
      ],
      if (finis.isNotEmpty) ...[
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: _Section(l.transfersFinished)),
          TextButton(onPressed: uploads.clearFinished, child: Text(l.clearFinished)),
        ]),
        liste(finis),
      ],
    ];
  }

  List<Widget> _telechargements(BuildContext context, ExportTask? t) {
    final l = context.l;
    final exporter = context.vault.exporter;
    if (t == null) return [_Vide(texte: l.transfersNoDownloads)];
    final enCours = t.state == ExportState.running;
    final titre = switch (t.state) {
      ExportState.running =>
        t.filesTotal > 1 ? l.exportRunningMany(t.label, t.filesDone, t.filesTotal) : l.exportRunning(t.label),
      ExportState.done => l.exportDone(t.label),
      ExportState.failed => l.exportFailed(t.label),
      ExportState.cancelled => l.exportCancelled(t.label),
    };
    return [
      _Section(enCours ? l.transfersInProgress : l.transfersFinished),
      SCard(
        child: Row(children: [
          IconTile(
            icon: switch (t.state) {
              ExportState.running => Icons.download_outlined,
              ExportState.done => Icons.check_circle_outline,
              ExportState.failed => Icons.error_outline,
              ExportState.cancelled => Icons.block_outlined,
            },
            size: 48,
            color: t.state == ExportState.failed ? Palette.danger : kHero,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titre, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
              const SizedBox(height: 6),
              if (enCours) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(value: t.bytesTotal > 0 ? t.progress : null, minHeight: 6, backgroundColor: Palette.border),
                ),
                if (t.bytesTotal > 0) ...[
                  const SizedBox(height: 6),
                  Text('${formatBytes(context, t.bytesDone)} / ${formatBytes(context, t.bytesTotal)}',
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ] else
                Text(t.destination, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
          const SizedBox(width: 12),
          if (enCours && t.filesTotal > 1) TextButton(onPressed: exporter.cancel, child: Text(l.cancel)),
          if (!enCours && t.state != ExportState.failed)
            TextButton(onPressed: () => showInFolder(t.destination), child: Text(l.showInFolder)),
          if (!enCours) IconButton(tooltip: l.close, onPressed: exporter.dismiss, icon: const Icon(Icons.close)),
        ]),
      ),
    ];
  }
}

class _Section extends StatelessWidget {
  const _Section(this.texte);
  final String texte;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(texte, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
      );
}

class _Vide extends StatelessWidget {
  const _Vide({required this.texte});
  final String texte;

  @override
  Widget build(BuildContext context) => SCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Center(child: Text(texte, style: const TextStyle(color: Palette.muted))),
        ),
      );
}
