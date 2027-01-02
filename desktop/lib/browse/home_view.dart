// Écran 2 : l'accueil (refonte du 21/12/2026, maquette validée). La carte
// d'espace indigo et ce que la compression a fait gagner, les téléchargements
// du mois et la sauvegarde du PC, les six dossiers, les albums récents.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../core/pc_backup.dart';
import '../ui/common.dart';
import '../ui/style.dart';
import 'actions.dart';
import 'compression_dialog.dart';
import 'subscription_view.dart';
import 'thumbnail.dart';

class HomeView extends StatelessWidget {
  const HomeView({
    super.key,
    required this.onOpenRoot,
    required this.onOpenFolder,
    required this.onFreeUp,
    required this.onPcBackup,
  });

  final void Function(SafeboxRoot) onOpenRoot;
  final void Function(SafeboxRoot root, int folderId) onOpenFolder;
  final VoidCallback onFreeUp;
  final VoidCallback onPcBackup;

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final l = context.l;
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        final o = vault.overview;
        if (o == null) {
          return vault.error != null
              ? ErrorPanel(error: vault.error, onRetry: vault.refresh)
              : const Center(child: CircularProgressIndicator());
        }
        return RefreshIndicator(
          onRefresh: vault.refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(40, 28, 40, 32),
            children: [
              PageHeader(title: l.navHome, actions: [
                IconButton(
                  tooltip: l.refresh,
                  onPressed: vault.loading ? null : vault.refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ]),
              // Les 7 derniers jours d'une offre payante (22/12/2026).
              if (vault.plans case final p? when p.current.endsSoon(DateTime.now()))
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: EndsSoonNotice(plans: p, onTap: ShellNav.maybeOf(context)?.openSubscription),
                ),
              // Essai fini, aucun abonnement : ce qui reste permis.
              if (o.readOnly)
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Palette.warningContainer, borderRadius: BorderRadius.circular(14)),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Icon(Icons.lock_outline_rounded, color: Palette.warning),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(l.readOnlyTitle, style: const TextStyle(fontWeight: FontWeight.w600, color: Palette.warning)),
                          const SizedBox(height: 4),
                          Text(
                            '${l.readOnlyBody} ${l.subscriptionPayment}',
                            style: const TextStyle(fontSize: 13, color: Palette.text, height: 1.4),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                ),
              // Le coffre dépasse son espace (nouvelle grille, lot 5).
              if (o.quota.overQuota)
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: const Color(0xFFFDECEA), borderRadius: BorderRadius.circular(14)),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Icon(Icons.warning_amber_rounded, color: Palette.danger),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(l.overQuotaTitle, style: const TextStyle(fontWeight: FontWeight.w600, color: Palette.danger)),
                          const SizedBox(height: 4),
                          Text(
                            [
                              l.overQuotaBody,
                              if (o.quota.surplusPurgeAt != null) l.overQuotaPurge(dayMonth(context, o.quota.surplusPurgeAt)),
                            ].join(' '),
                            style: const TextStyle(fontSize: 13, color: Palette.text, height: 1.4),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                ),
              LayoutBuilder(builder: (context, c) {
                final espace = _Espace(quota: o.quota);
                final droite = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (o.egressMonth case final e?) ...[_Telechargements(egress: e), const SizedBox(height: 20)],
                  _SauvegardePc(onOpen: onPcBackup),
                ]);
                if (c.maxWidth < 860) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [espace, const SizedBox(height: 20), droite]);
                }
                return IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 2, child: espace),
                    const SizedBox(width: 20),
                    Expanded(child: droite),
                  ]),
                );
              }),
              const SizedBox(height: 28),
              _Titre(l.homeFolders),
              const SizedBox(height: 12),
              LayoutBuilder(builder: (context, c) {
                final colonnes = c.maxWidth > 980 ? 6 : 3;
                const ecart = 16.0;
                final largeur = (c.maxWidth - ecart * (colonnes - 1)) / colonnes;
                return Wrap(spacing: ecart, runSpacing: ecart, children: [
                  for (final r in SafeboxRoot.values)
                    if ((r != SafeboxRoot.musique && r != SafeboxRoot.recus) || o.rootIds[r] != null)
                      SizedBox(
                        width: largeur,
                        child: _Dossier(root: r, usage: o.quota.byRoot[r], onTap: () => onOpenRoot(r)),
                      ),
                ]);
              }),
              const SizedBox(height: 28),
              _Titre(l.homeRecentAlbums),
              const SizedBox(height: 12),
              Wrap(spacing: 16, runSpacing: 16, children: [
                for (final a in vault.recentAlbums)
                  _Album(album: a, onTap: () => onOpenFolder(SafeboxRoot.albums, a.folder.id)),
                if (o.rootIds[SafeboxRoot.albums] case final albums?)
                  _NouvelAlbum(
                    onTap: () async {
                      final parent = SafeboxFolder(id: albums, parentId: null, root: SafeboxRoot.albums, name: null, depth: 0);
                      if (await createFolder(context, parent)) await vault.refresh();
                    },
                  ),
              ]),
            ],
          ),
        );
      },
    );
  }
}

class _Titre extends StatelessWidget {
  const _Titre(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500));
}

/// Teinte claire d'un dossier racine, lisible sur la carte indigo.
Color _teinte(SafeboxRoot r) => switch (r) {
      SafeboxRoot.photos => const Color(0xFFE8EAF6),
      SafeboxRoot.videos => const Color(0xFF9FA8DA),
      SafeboxRoot.audios => const Color(0xFF7986CB),
      SafeboxRoot.documents => const Color(0xFFB197FC),
      SafeboxRoot.musique => const Color(0xFFFFCC80),
      SafeboxRoot.albums => const Color(0xFFE1BEE7),
      SafeboxRoot.partager => const Color(0xFF80DEEA),
      SafeboxRoot.recus => const Color(0xFFA5D6A7),
    };

/// La carte indigo de l'espace : occupé sur offert, une barre par type, ce
/// qui reste libre, et ce que la compression a fait gagner (un bouton).
class _Espace extends StatelessWidget {
  const _Espace({required this.quota});
  final SafeboxQuota quota;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final total = quota.quotaBytes <= 0 ? 1 : quota.quotaBytes;
    final parts = [
      for (final r in SafeboxRoot.values)
        if ((quota.byRoot[r]?.bytes ?? 0) > 0) (root: r, bytes: quota.byRoot[r]!.bytes),
    ];
    final flex = [for (final p in parts) (p.bytes * 1000 / total).round().clamp(4, 1000)];
    final reste = (1000 - flex.fold<int>(0, (s, f) => s + f)).clamp(0, 1000);
    final gain = compressionLabel(l, quota);
    final plan = quota.plus ? l.planPlus(formatBytes(context, quota.quotaBytes)) : l.planFree(formatBytes(context, quota.quotaBytes));
    const blanc = Colors.white;
    return SCard(
      color: kHero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(l.spaceTitle, style: const TextStyle(fontSize: 14, color: kHeroMuted))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: blanc.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
            child: Text(plan, style: const TextStyle(fontSize: 12, color: blanc, fontWeight: FontWeight.w500)),
          ),
        ]),
        const SizedBox(height: 14),
        Text.rich(TextSpan(children: [
          TextSpan(
            text: formatBytes(context, quota.usedBytes),
            style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700, color: blanc, letterSpacing: -0.5),
          ),
          TextSpan(text: ' ${l.spaceOutOf(formatBytes(context, quota.quotaBytes))}', style: const TextStyle(fontSize: 17, color: kHeroMuted)),
        ])),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 12,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < parts.length; i += 1) ...[
                if (i > 0) const SizedBox(width: 3),
                Expanded(flex: flex[i], child: ColoredBox(color: _teinte(parts[i].root))),
              ],
              if (reste > 0) Expanded(flex: reste, child: ColoredBox(color: blanc.withValues(alpha: 0.14))),
            ]),
          ),
        ),
        if (parts.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 24, runSpacing: 8, children: [
            for (final p in parts)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: _teinte(p.root), shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Text(rootName(context, p.root), style: const TextStyle(fontSize: 13, color: Color(0xFFE8EAF6))),
                const SizedBox(width: 6),
                Text(formatBytes(context, p.bytes), style: const TextStyle(fontSize: 13, color: blanc, fontWeight: FontWeight.w500)),
              ]),
            if (quota.trashBytes > 0)
              Text(l.spaceTrash(formatBytes(context, quota.trashBytes)), style: const TextStyle(fontSize: 13, color: kHeroMuted)),
          ]),
        ],
        const SizedBox(height: 14),
        Divider(height: 1, color: blanc.withValues(alpha: 0.14)),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(l.spaceFree(formatBytes(context, quota.freeBytes)), style: const TextStyle(fontSize: 13, color: kHeroMuted))),
          if (gain != null)
            Material(
              color: blanc.withValues(alpha: 0.14),
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: () => showCompressionDialog(context, quota),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 7, 10, 7),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(gain, style: const TextStyle(fontSize: 13, color: blanc, fontWeight: FontWeight.w500)),
                    const SizedBox(width: 6),
                    Icon(Icons.info_outline, size: 18, color: blanc, semanticLabel: l.compressionTitle),
                  ]),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// Les téléchargements du mois : un anneau, orange dès 80 %, rouge à 100 %.
class _Telechargements extends StatelessWidget {
  const _Telechargements({required this.egress});
  final SafeboxEgressWindow egress;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final limite = egress.limitBytes;
    final ratio = egress.ratio;
    final couleur = egress.reached ? Palette.danger : egress.nearLimit ? Palette.warning : Palette.brand;
    final detail = limite == null
        ? l.downloadsMonthNoLimit(formatBytes(context, egress.usedBytes))
        : l.downloadsMonthDetail(formatBytes(context, egress.usedBytes), formatBytes(context, limite), dayMonth(context, egress.resetsAt));
    return SCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: ShellNav.maybeOf(context)?.openUsage,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(children: [
            SizedBox(
              width: 60,
              height: 60,
              child: Stack(alignment: Alignment.center, children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: ratio ?? 0,
                    strokeWidth: 6,
                    strokeCap: StrokeCap.round,
                    color: couleur,
                    backgroundColor: Palette.border,
                  ),
                ),
                if (ratio != null)
                  Text('${(egress.usedBytes * 100 / limite!).round()} %',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: couleur))
                else
                  Icon(Icons.download_outlined, color: couleur),
              ]),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.downloadsMonthTitle, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                const SizedBox(height: 4),
                Text(detail, style: const TextStyle(fontSize: 13, color: Palette.muted, height: 1.4)),
              ]),
            ),
            const Icon(Icons.chevron_right, color: Palette.muted),
          ]),
        ),
      ),
    );
  }
}

class _Dossier extends StatelessWidget {
  const _Dossier({required this.root, required this.usage, required this.onTap});
  final SafeboxRoot root;
  final SafeboxRootUsage? usage;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final u = usage;
    final (teinte, fond) = switch (root) {
      SafeboxRoot.partager => (const Color(0xFF0C8599), const Color(0xFFE3F4F7)),
      SafeboxRoot.recus => (const Color(0xFF2F7D4F), const Color(0xFFE4F3E9)),
      _ => (kHero, Palette.brandContainer),
    };
    return SCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(
              icon: rootIcon(root),
              size: 44,
              color: teinte,
              background: fond,
            ),
            const SizedBox(height: 14),
            Text(rootName(context, root), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              u == null || u.files == 0 ? l.folderEmpty : '${l.fileCount(u.files)} · ${formatBytes(context, u.bytes)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ]),
        ),
      ),
    );
  }
}

class _Album extends StatelessWidget {
  const _Album({required this.album, required this.onTap});
  final SafeboxRecentAlbum album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final couvertures = album.cover.take(4).toList();
    return SizedBox(
      width: 180,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: couvertures.isEmpty
                  ? const ColoredBox(
                      color: Palette.brandContainer,
                      child: Center(child: Icon(Icons.grid_view_outlined, color: Palette.brand, size: 40)),
                    )
                  : GridView.count(
                      crossAxisCount: couvertures.length == 1 ? 1 : 2,
                      mainAxisSpacing: 2,
                      crossAxisSpacing: 2,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [for (final f in couvertures) Thumbnail(file: f, radius: 0)],
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Text(folderName(context, album.folder), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
          Text(context.l.fileCount(album.fileCount), style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

/// « Nouvel album » : une tuile en pointillés, au bout des albums récents.
class _NouvelAlbum extends StatelessWidget {
  const _NouvelAlbum({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 180,
        height: 180,
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFCBD0E0), width: 2),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.add, color: Palette.brand, size: 30),
              const SizedBox(height: 8),
              Text(context.l.newAlbum, style: const TextStyle(color: Palette.brand, fontWeight: FontWeight.w500)),
            ]),
          ),
        ),
      );
}

/// L'état de la sauvegarde du PC : verte quand elle est à jour, une
/// invitation quand elle est éteinte.
class _SauvegardePc extends StatelessWidget {
  const _SauvegardePc({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final b = context.vault.pcBackup;
    return ListenableBuilder(
      listenable: Listenable.merge([b, b.engine.progress]),
      builder: (context, _) {
        final l = context.l;
        final active = b.settings.toEngine().enabled;
        final PcBackup(:running, :lastReport) = b;
        final p = b.engine.progress.value;
        final texte = !active
            ? l.pcBackupOffHint
            : b.paused
                ? l.readOnlyBackup
                : running && (p?.listing ?? true)
                    ? l.pcBackupListing
                    : running && p != null && p.analysing
                        ? l.pcBackupChecking(p.checked, p.toCheck)
                        : l.pcBackupRemaining(p?.remaining ?? 0);
        final ajour = active && !b.paused && !running && (p?.remaining ?? 0) == 0;
        const vert = Color(0xFF11764A);
        return SCard(
          color: ajour ? const Color(0xFFE2F6EC) : Colors.white,
          padding: EdgeInsets.zero,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(children: [
                Icon(running ? Icons.sync : Icons.backup_outlined, color: ajour ? vert : Palette.brand, size: 26),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.pcBackupHome,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: ajour ? vert : Palette.text)),
                    const SizedBox(height: 4),
                    Text(
                      [
                        texte,
                        if (!b.paused && lastReport != null && lastReport.noRoom > 0) l.pcBackupNoRoom(lastReport.noRoom),
                      ].join(' · '),
                      style: TextStyle(fontSize: 13, color: ajour ? const Color(0xFF2E5C46) : Palette.muted, height: 1.4),
                    ),
                  ]),
                ),
                const Icon(Icons.chevron_right, color: Palette.muted),
              ]),
            ),
          ),
        );
      },
    );
  }
}
