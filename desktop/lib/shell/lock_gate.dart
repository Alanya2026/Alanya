// Code PIN du coffre sur l'ordinateur (21/12/2026).
//
// Un coffre protégé par un code PIN demande le code avant de montrer quoi que
// ce soit ; la barre latérale reste. Le serveur vérifie tout : un jeton de
// 5 minutes, prolongé chaque minute tant que la fenêtre est visible. Fenêtre
// cachée ou réduite : plus de prolongation, le coffre se reverrouille 5
// minutes plus tard. La sauvegarde du PC continue (routes ouvertes).
//
// Gérer le code (l'activer, le changer, le récupérer par e-mail) se fait sur
// le téléphone.

import 'dart:async';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/desktop_api.dart';
import '../ui/common.dart';

class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child});

  final Widget child;

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  Timer? _prolonger;
  Timer? _horloge;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prolonger = Timer.periodic(const Duration(minutes: 1), (_) => _prolongerSiOuvert());
    // Le jeton expire sans prévenir : relire l'état de temps en temps.
    _horloge = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _prolonger?.cancel();
    _horloge?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
  }

  Future<void> _prolongerSiOuvert() async {
    if (!mounted || !_visible || !safeboxUnlock.valid) return;
    if (!(context.vault.overview?.pinEnabled ?? false)) return;
    try {
      await context.vault.api.renewSafeboxPin();
    } catch (_) {
      // Réseau coupé : le jeton tient encore quelques minutes.
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return ListenableBuilder(
      listenable: Listenable.merge([vault, safeboxUnlock]),
      builder: (context, _) {
        final verrouille = (vault.overview?.pinEnabled ?? false) && !safeboxUnlock.valid;
        final contenu = verrouille ? const _EcranCode() : widget.child;
        if (!vault.pinRemovedNotice) return contenu;
        // Le code PIN a disparu sans avoir été retiré ici : le dire.
        return Column(children: [
          Container(
            width: double.infinity,
            color: Palette.warningContainer,
            padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
            child: Row(children: [
              const Icon(Icons.warning_amber_rounded, color: Palette.warning),
              const SizedBox(width: 10),
              Expanded(child: Text(context.l.pinRemovedNotice, style: const TextStyle(color: Palette.warning))),
              TextButton(
                onPressed: () => setState(() => vault.pinRemovedNotice = false),
                child: Text(context.l.pinRemovedOk),
              ),
            ]),
          ),
          Expanded(child: contenu),
        ]);
      },
    );
  }
}

class _EcranCode extends StatefulWidget {
  const _EcranCode();

  @override
  State<_EcranCode> createState() => _EcranCodeState();
}

class _EcranCodeState extends State<_EcranCode> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  String? _erreur;
  bool _occupe = false;

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  String _heure(DateTime d) {
    final t = d.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  String _texteErreur(Object e) {
    final l = context.l;
    if (e is! SafeboxHttpException) return l.pinError;
    final details = e is DesktopHttpException ? e.details : const <String, dynamic>{};
    switch (e.code) {
      case 'SAFEBOX_PIN_WRONG':
      case 'SAFEBOX_PIN_BLOCKED':
        if (details['emailOnly'] == true) return l.pinEmailOnly;
        final fin = DateTime.tryParse('${details['lockedUntil'] ?? ''}');
        if (fin != null) return l.pinWait(_heure(fin));
        return e.code == 'SAFEBOX_PIN_WRONG' ? l.pinWrong : l.pinEmailOnly;
      case 'SAFEBOX_PIN_INVALID':
        return l.pinSixDigits;
    }
    return l.pinError;
  }

  Future<void> _valider(String pin) async {
    if (pin.length != 6 || _occupe) return;
    setState(() {
      _occupe = true;
      _erreur = null;
    });
    final vault = context.vault;
    try {
      await vault.api.unlockSafeboxPin(pin);
      await vault.refresh();
    } catch (e) {
      if (!mounted) return;
      setState(() => _erreur = _texteErreur(e));
      _ctrl.clear();
      _focus.requestFocus();
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final t = Theme.of(context).textTheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_outline, size: 56, color: Palette.brand),
            const SizedBox(height: 16),
            Text(l.pinLockedTitle, style: t.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(l.pinLockedSubtitle, style: t.bodyMedium?.copyWith(color: Palette.muted), textAlign: TextAlign.center),
            const SizedBox(height: 24),
            TextField(
              controller: _ctrl,
              focusNode: _focus,
              autofocus: true,
              enabled: !_occupe,
              obscureText: true,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 28, letterSpacing: 16),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: const InputDecoration(counterText: '', hintText: '••••••'),
              onChanged: (v) {
                if (v.length == 6) _valider(v);
              },
              onSubmitted: _valider,
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 40,
              child: _occupe
                  ? const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
                  : _erreur == null
                      ? null
                      : Text(_erreur!, style: t.bodyMedium?.copyWith(color: Palette.danger), textAlign: TextAlign.center),
            ),
            const SizedBox(height: 8),
            Text(l.pinForgotOnPhone, style: t.bodySmall?.copyWith(color: Palette.muted), textAlign: TextAlign.center),
          ]),
        ),
      ),
    );
  }
}
