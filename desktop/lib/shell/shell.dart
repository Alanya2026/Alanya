// La fenêtre une fois connecté : barre latérale à gauche, contenu à droite.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';

import '../backup/pc_backup_view.dart';
import '../browse/folder_view.dart';
import '../browse/free_up_view.dart';
import '../browse/home_view.dart';
import '../browse/trash_view.dart';
import '../core/app_version.dart';
import '../core/pc_backup.dart';
import '../settings/settings_view.dart';
import '../ui/common.dart';
import '../ui/system.dart';
import '../browse/usage_view.dart';
import '../browse/subscription_view.dart';
import '../browse/music_bar.dart';
import '../core/exporter.dart';
import '../ui/style.dart';
import 'export_bar.dart';
import 'lock_gate.dart';
import 'transfer_bar.dart';
import 'transfers_view.dart';

/// Ce que montre la partie droite.
sealed class Destination {
  const Destination();
}

class HomeDestination extends Destination {
  const HomeDestination();
}

/// Un dossier du coffre ; [root] dit quelle entrée de la barre est active.
class FolderDestination extends Destination {
  const FolderDestination(this.root, this.folderId);
  final SafeboxRoot root;
  final int folderId;
}

class SettingsDestination extends Destination {
  const SettingsDestination();
}

class TrashDestination extends Destination {
  const TrashDestination();
}

class FreeUpDestination extends Destination {
  const FreeUpDestination();
}

class PcBackupDestination extends Destination {
  const PcBackupDestination();
}

/// « Ma consommation » (21/12/2026).
class UsageDestination extends Destination {
  const UsageDestination();
}

/// « Mon abonnement » (22/12/2026).
class SubscriptionDestination extends Destination {
  const SubscriptionDestination();
}

/// Les transferts : envois et enregistrements sur l'ordinateur (21/12/2026).
class TransfersDestination extends Destination {
  const TransfersDestination();
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  Destination _ici = const HomeDestination();
  final List<Destination> _precedents = [];

  PcBackup? _sauvegarde;
  bool _question = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = context.vault;
    if (v.overview == null && !v.loading) v.refresh();
    final b = v.pcBackup;
    if (!identical(b, _sauvegarde)) {
      _sauvegarde?.removeListener(_verifierRetrait);
      _sauvegarde = b..addListener(_verifierRetrait);
      _verifierRetrait();
    }
  }

  @override
  void dispose() {
    _sauvegarde?.removeListener(_verifierRetrait);
    super.dispose();
  }

  /// « Retirer de l'ordinateur après la sauvegarde » : la question, dès
  /// qu'un retrait attend (07/12/2026). Fenêtre cachée près de l'horloge :
  /// rien ne part ; la question est là quand elle se rouvre.
  void _verifierRetrait() {
    final b = _sauvegarde;
    if (_question || b == null || b.pendingRemoval == null) return;
    _question = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final p = b.pendingRemoval;
        if (!mounted || p == null) return;
        final oui = await askPcRemoval(context, p);
        // Option retirée entre-temps : plus rien à faire.
        if (!identical(b.pendingRemoval, p)) return;
        oui ? await b.confirmRemoval() : await b.declineRemoval();
      } finally {
        _question = false;
      }
    });
  }

  void _aller(Destination d, {bool garderRetour = true}) {
    if (garderRetour) _precedents.add(_ici);
    setState(() => _ici = d);
  }

  void _racine(SafeboxRoot r) {
    final id = context.vault.rootId(r);
    if (id == null) return;
    _precedents.clear();
    _aller(FolderDestination(r, id), garderRetour: false);
  }

  /// Une entrée de la barre latérale : l'historique repart de zéro.
  void _principal(Destination d) {
    _precedents.clear();
    _aller(d, garderRetour: false);
  }

  void _retour() {
    if (_precedents.isEmpty) return;
    setState(() => _ici = _precedents.removeLast());
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListenableBuilder(
          listenable: vault,
          builder: (context, _) => _Barre(
            ici: _ici,
            onHome: () {
              _precedents.clear();
              _aller(const HomeDestination(), garderRetour: false);
            },
            onRoot: _racine,
            onSettings: () => _principal(const SettingsDestination()),
            onTrash: () => _principal(const TrashDestination()),
            onFreeUp: () => _principal(const FreeUpDestination()),
            onPcBackup: () => _principal(const PcBackupDestination()),
            onUsage: () => _principal(const UsageDestination()),
          ),
        ),
        Expanded(
          child: Column(children: [
            const _NouvelleVersion(),
            Expanded(
              // Code PIN (21/12/2026) : le contenu attend le code. Chaque écran
              // peut ouvrir les transferts et « Ma consommation » (ShellNav).
              child: ListenableBuilder(
                listenable: Listenable.merge([vault.uploads, vault.exporter]),
                builder: (context, _) => ShellNav(
                  openTransfers: () => _aller(const TransfersDestination()),
                  openUsage: () => _principal(const UsageDestination()),
                  openSubscription: () => _aller(const SubscriptionDestination()),
                  transfersCount: vault.uploads.jobs.where((j) =>
                          j.state != SafeboxUploadState.completed && j.state != SafeboxUploadState.failed).length +
                      (vault.exporter.task?.state == ExportState.running ? 1 : 0),
                  child: LockGate(child: switch (_ici) {
            HomeDestination() => HomeView(
                onOpenRoot: _racine,
                onOpenFolder: (root, id) => _aller(FolderDestination(root, id)),
                onFreeUp: () => _aller(const FreeUpDestination()),
                onPcBackup: () => _principal(const PcBackupDestination()),
              ),
            FolderDestination(:final root, :final folderId) => FolderView(
                key: ValueKey(folderId),
                root: root,
                folderId: folderId,
                onOpenFolder: (id) => _aller(FolderDestination(root, id)),
                onOpenElsewhere: (r, id) => _aller(FolderDestination(r, id)),
                onBack: _precedents.isEmpty ? null : _retour,
              ),
            SettingsDestination() => const SettingsView(),
            TrashDestination() => const TrashView(),
            PcBackupDestination() => const PcBackupView(),
            FreeUpDestination() => FreeUpView(onOpenTrash: () => _aller(const TrashDestination())),
            UsageDestination() => const UsageView(),
            SubscriptionDestination() => const SubscriptionView(),
            TransfersDestination() => const TransfersView(),
              }),
                ),
              ),
            ),
            const TransferBar(),
            const ExportBar(),
            const MusicBar(),
          ]),
        ),
      ]),
    );
  }
}

class _Barre extends StatelessWidget {
  const _Barre({
    required this.ici,
    required this.onHome,
    required this.onRoot,
    required this.onSettings,
    required this.onTrash,
    required this.onFreeUp,
    required this.onPcBackup,
    required this.onUsage,
  });

  final Destination ici;
  final VoidCallback onHome;
  final void Function(SafeboxRoot) onRoot;
  final VoidCallback onSettings;
  final VoidCallback onTrash;
  final VoidCallback onFreeUp;
  final VoidCallback onPcBackup;
  final VoidCallback onUsage;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final vault = context.vault;
    final quota = vault.overview?.quota;
    final ici = this.ici;
    return Container(
      width: 240,
      decoration: const BoxDecoration(color: Colors.white, border: Border(right: BorderSide(color: Palette.border))),
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 18),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: Palette.brand, borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.lock_outline, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.safeboxName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const Text('AlanyaBox', style: TextStyle(fontSize: 12, color: Palette.muted)),
            ]),
          ]),
        ),
        Expanded(
          child: ListView(children: [
            _Entree(icon: Icons.home_outlined, label: l.navHome, active: ici is HomeDestination, onTap: onHome),
            const _Separateur(),
            // Reçus en premier ; lui et Musique seulement si le serveur les a
            // (migrations 133 et 130).
            for (final r in [SafeboxRoot.recus, ...SafeboxRoot.values.where((r) => r != SafeboxRoot.recus)])
              if ((r != SafeboxRoot.musique && r != SafeboxRoot.recus) || vault.rootId(r) != null)
                _Entree(
                  icon: rootIcon(r),
                  label: rootName(context, r),
                  count: quota?.byRoot[r]?.files,
                  active: ici is FolderDestination && ici.root == r,
                  onTap: vault.rootId(r) == null ? null : () => onRoot(r),
                ),
            const _Separateur(),
            _Entree(
              icon: Icons.backup_outlined,
              label: l.navPcBackup,
              active: ici is PcBackupDestination,
              onTap: onPcBackup,
            ),
            _Entree(icon: Icons.cleaning_services_outlined, label: l.freeUp, active: ici is FreeUpDestination, onTap: onFreeUp),
            _Entree(icon: Icons.delete_outline, label: l.navTrash, active: ici is TrashDestination, onTap: onTrash),
            const _Separateur(),
            _Entree(icon: Icons.bar_chart_rounded, label: l.navUsage, active: ici is UsageDestination, onTap: onUsage),
            _Entree(
              icon: Icons.settings_outlined,
              label: l.navSettings,
              active: ici is SettingsDestination,
              onTap: onSettings,
            ),
          ]),
        ),
        if (quota != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                l.spaceUsedOf(formatBytes(context, quota.usedBytes), formatBytes(context, quota.quotaBytes)),
                style: const TextStyle(fontSize: 12, color: Palette.muted),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: quota.ratio,
                  minHeight: 6,
                  backgroundColor: Palette.border,
                  color: quota.ratio > 0.9 ? Palette.danger : Palette.brand,
                ),
              ),
              const SizedBox(height: 4),
            ]),
          ),
      ]),
    );
  }
}

class _Separateur extends StatelessWidget {
  const _Separateur();

  @override
  Widget build(BuildContext context) =>
      const Padding(padding: EdgeInsets.symmetric(vertical: 8, horizontal: 8), child: Divider(height: 1));
}

class _Entree extends StatelessWidget {
  const _Entree({required this.icon, required this.label, required this.active, required this.onTap, this.count});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  /// Le nombre de fichiers d'un dossier, en gris à droite.
  final int? count;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: active ? Palette.brandContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                Icon(icon, size: 20, color: active ? Palette.brandDark : Palette.text),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      color: active ? Palette.brandDark : Palette.text,
                      fontWeight: active ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ),
                if (count != null && count! > 0)
                  Text('$count', style: const TextStyle(fontSize: 12, color: Palette.muted)),
              ]),
            ),
          ),
        ),
      );
}

/// « Nouvelle version disponible » : lien vers la page de téléchargement.
class _NouvelleVersion extends StatelessWidget {
  const _NouvelleVersion();

  @override
  Widget build(BuildContext context) {
    final u = AppScope.of(context).updates;
    if (u == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final v = u.available;
        if (v == null) return const SizedBox.shrink();
        final l = context.l;
        return Container(
          color: Palette.brandContainer,
          padding: const EdgeInsets.fromLTRB(24, 8, 16, 8),
          child: Row(children: [
            const Icon(Icons.system_update_alt, color: Palette.brandDark),
            const SizedBox(width: 12),
            Expanded(child: Text(l.updateAvailable(v), style: const TextStyle(color: Palette.brandDark, fontWeight: FontWeight.w500))),
            TextButton(onPressed: u.dismiss, child: Text(l.updateLater)),
            const SizedBox(width: 4),
            FilledButton(onPressed: () => openUrl(kDownloadPageUrl), child: Text(l.updateDownload)),
          ]),
        );
      },
    );
  }
}
