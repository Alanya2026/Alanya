// Écran 7 : compte, cet ordinateur, fichiers gardés sur l'ordinateur,
// langue, déconnexion.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../browse/subscription_view.dart';
import '../core/app_version.dart';
import '../core/exporter.dart';
import '../core/session_store.dart';
import '../ui/common.dart';
import '../ui/style.dart';
import '../ui/system.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  Future<void> _deconnecter(BuildContext context) async {
    final l = context.l;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.logoutConfirmTitle),
        content: Text(l.logoutConfirmText),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Palette.danger),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.logout),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) await AppScope.of(context).session.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final t = Theme.of(context).textTheme;
    final scope = AppScope.of(context);
    final session = scope.session;
    final langue = scope.locale;
    final connecte = session.connectedAt;
    final nom = session.displayName;
    final vault = scope.vault;
    final quota = vault?.overview?.quota;
    final mois = vault?.overview?.egressMonth;
    final pin = vault?.overview?.pinEnabled ?? false;
    final bureau = scope.desktop;
    // Refonte du 21/12/2026 (maquette validée) : le profil, puis des groupes
    // de lignes, chacune avec ce qu'elle fait, sur deux colonnes.
    final gauche = <Widget>[
      SCard(
        color: kHero,
        child: Row(children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: Colors.white,
            child: Text(nom.isEmpty ? '?' : nom.characters.first.toUpperCase(),
                style: const TextStyle(color: kHero, fontWeight: FontWeight.w700, fontSize: 22)),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(nom.isEmpty ? l.settingsAccount : nom,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500, color: Colors.white)),
              if (session.phone.isNotEmpty) Text(session.phone, style: const TextStyle(fontSize: 13, color: kHeroMuted)),
              const SizedBox(height: 6),
              Text(
                '${computerName()} · ${connecte == null ? l.settingsComputerHint : l.settingsConnectedOn(DateFormat.yMd(Localizations.localeOf(context).toLanguageTag()).format(connecte))}',
                style: const TextStyle(fontSize: 12, color: kHeroMuted, height: 1.4),
              ),
            ]),
          ),
        ]),
      ),
      RowGroup(rows: [
        // « Mon abonnement » (22/12/2026) : toutes les offres, sans bouton.
        InfoRow(
          icon: Icons.workspace_premium_outlined,
          title: l.subscriptionTitle,
          subtitle: quota == null
              ? null
              : quota.plus
                  ? l.planPlus(formatBytes(context, quota.quotaBytes))
                  : l.settingsPlanFreeHint(formatBytes(context, quota.quotaBytes)),
          trailing: RowValue(context.vault.plans != null
              ? currentPlanName(l, context.vault.plans!.current)
              : (quota?.plus ?? false ? 'AlanyaBox Plus' : l.settingsPlanFree)),
          onTap: ShellNav.maybeOf(context)?.openSubscription,
        ),
        InfoRow(
          icon: Icons.bar_chart_rounded,
          iconColor: const Color(0xFF0C8599),
          iconBackground: const Color(0xFFE3F4F7),
          title: l.navUsage,
          subtitle: mois?.limitBytes == null
              ? null
              : l.settingsUsageHint(formatBytes(context, mois!.usedBytes), formatBytes(context, mois.limitBytes!)),
          trailing: mois?.limitBytes == null
              ? const Icon(Icons.chevron_right, color: Palette.muted)
              : RowValue('${(mois!.usedBytes * 100 / mois.limitBytes!).round()} %', color: kHero),
          onTap: ShellNav.maybeOf(context)?.openUsage,
        ),
      ]),
      RowGroup(title: l.settingsSecurity, rows: [
        InfoRow(
          icon: Icons.lock_outline,
          iconColor: const Color(0xFF11764A),
          iconBackground: const Color(0xFFE2F6EC),
          title: l.settingsPin,
          subtitle: l.settingsPinHint,
          trailing: RowValue(pin ? l.settingsPinOn : l.settingsPinOff, color: pin ? const Color(0xFF11764A) : Palette.muted),
        ),
      ]),
    ];
    final droite = <Widget>[
      if (bureau != null)
        ListenableBuilder(
          listenable: bureau,
          builder: (context, _) => RowGroup(title: l.settingsThisComputer, rows: [
            InfoRow(
              icon: Icons.near_me_outlined,
              title: l.settingsKeepRunning,
              subtitle: bureau.trayAvailable ? l.settingsKeepRunningHint : l.settingsTrayUnavailable,
              trailing: Switch(
                value: bureau.trayAvailable && bureau.keepRunning,
                onChanged: bureau.trayAvailable ? bureau.setKeepRunning : null,
              ),
            ),
            InfoRow(
              icon: Icons.power_settings_new,
              title: l.settingsAutostart,
              subtitle: l.settingsAutostartHint,
              trailing: Switch(value: bureau.autostart, onChanged: bureau.setAutostart),
            ),
          ]),
        ),
      const _FichiersOrdinateur(),
      RowGroup(title: l.settingsApp, rows: [
        InfoRow(
          icon: Icons.translate,
          iconColor: const Color(0xFF0C8599),
          iconBackground: const Color(0xFFE3F4F7),
          title: l.settingsLanguage,
          trailing: ListenableBuilder(
            listenable: langue,
            builder: (context, _) => DropdownButton<String?>(
              value: langue.locale?.languageCode,
              underline: const SizedBox.shrink(),
              onChanged: langue.set,
              items: [
                DropdownMenuItem(value: null, child: Text(l.settingsLanguageSystem)),
                const DropdownMenuItem(value: 'fr', child: Text('Français')),
                const DropdownMenuItem(value: 'en', child: Text('English')),
              ],
            ),
          ),
        ),
        InfoRow(
          icon: Icons.info_outline,
          iconColor: Palette.muted,
          iconBackground: const Color(0xFFF4F5F8),
          title: l.settingsVersionTitle,
          subtitle: l.settingsVersion(appVersion),
        ),
      ]),
      SCard(
        child: Wrap(
          spacing: 16,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.logoutTitle, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                const SizedBox(height: 4),
                Text(l.logoutText, style: t.bodySmall?.copyWith(height: 1.5)),
              ]),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Palette.danger, minimumSize: const Size(0, 44), shape: const StadiumBorder()),
              onPressed: () => _deconnecter(context),
              child: Text(l.logout),
            ),
          ],
        ),
      ),
    ];
    Widget colonne(List<Widget> cartes) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final w in cartes) Padding(padding: const EdgeInsets.only(bottom: 20), child: w)],
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(40, 28, 40, 32),
      children: [
        PageHeader(title: l.navSettings),
        LayoutBuilder(builder: (context, c) {
          if (c.maxWidth < 900) return colonne([...gauche, ...droite]);
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: colonne(gauche)),
            const SizedBox(width: 20),
            Expanded(child: colonne(droite)),
          ]);
        }),
      ],
    );
  }
}

class _FichiersOrdinateur extends StatefulWidget {
  const _FichiersOrdinateur();

  @override
  State<_FichiersOrdinateur> createState() => _FichiersOrdinateurState();
}

class _FichiersOrdinateurState extends State<_FichiersOrdinateur> {
  Directory? _dossier;
  int? _gardes;
  bool _vidage = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_dossier == null) _lire();
  }

  Future<void> _lire() async {
    final vault = context.vault;
    final d = await DownloadFolder.get();
    final g = await vault.keptBytes();
    if (mounted) {
      setState(() {
        _dossier = d;
        _gardes = g;
      });
    }
  }

  Future<void> _vider() async {
    setState(() => _vidage = true);
    await context.vault.clearKept();
    await _lire();
    if (mounted) setState(() => _vidage = false);
  }

  Future<void> _changerDossier() async {
    final chemin = await getDirectoryPath(initialDirectory: _dossier?.path, confirmButtonText: context.l.change);
    if (chemin == null) return;
    await DownloadFolder.set(chemin);
    await _lire();
  }

  Future<void> _ouvrirDossier() async {
    final d = _dossier;
    if (d == null) return;
    await d.create(recursive: true);
    await showInFolder(d.path);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final bouton = OutlinedButton.styleFrom(minimumSize: const Size(0, 36), shape: const StadiumBorder());
    return RowGroup(title: l.settingsFiles, rows: [
      InfoRow(
        icon: Icons.folder_outlined,
        iconColor: const Color(0xFF7048E8),
        iconBackground: const Color(0xFFF1ECFF),
        title: l.settingsDownloadFolder,
        subtitle: _dossier?.path ?? '…',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          OutlinedButton(style: bouton, onPressed: _dossier == null ? null : _ouvrirDossier, child: Text(l.open)),
          const SizedBox(width: 8),
          OutlinedButton(style: bouton, onPressed: _changerDossier, child: Text(l.change)),
        ]),
      ),
      InfoRow(
        icon: Icons.photo_library_outlined,
        iconColor: const Color(0xFF7048E8),
        iconBackground: const Color(0xFFF1ECFF),
        title: l.settingsKeptFiles,
        subtitle: _gardes == null ? '…' : l.settingsKeptFilesSize(formatBytes(context, _gardes!)),
        trailing: OutlinedButton(
          style: bouton,
          onPressed: _vidage || (_gardes ?? 0) == 0 ? null : _vider,
          child: Text(l.empty),
        ),
      ),
    ]);
  }
}
