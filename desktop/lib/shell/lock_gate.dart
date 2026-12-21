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
import '../ui/style.dart';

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

  /// Un chiffre du pavé cliquable : comme une touche du clavier.
  void _taper(String chiffre) {
    if (_occupe || _ctrl.text.length >= 6) return;
    _ctrl.text += chiffre;
    _focus.requestFocus();
    setState(() {});
    if (_ctrl.text.length == 6) _valider(_ctrl.text);
  }

  void _effacer() {
    if (_occupe || _ctrl.text.isEmpty) return;
    _ctrl.text = _ctrl.text.substring(0, _ctrl.text.length - 1);
    _focus.requestFocus();
    setState(() {});
  }

  // Refonte du 21/12/2026 (maquette validée) : six points et un pavé de
  // chiffres cliquable ; le clavier de l'ordinateur marche aussi (le champ,
  // invisible, garde le focus).
  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final saisis = _ctrl.text.length;
    Widget touche(String chiffre) => _Touche(
          label: chiffre,
          onTap: _occupe ? null : () => _taper(chiffre),
          child: Text(chiffre, style: const TextStyle(fontSize: 24)),
        );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: SCard(
          padding: const EdgeInsets.fromLTRB(40, 36, 40, 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 76,
                height: 76,
                decoration: const BoxDecoration(color: Palette.brandContainer, shape: BoxShape.circle),
                child: const Icon(Icons.lock_outline, size: 34, color: kHero),
              ),
              const SizedBox(height: 18),
              Text(l.pinLockedTitle, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w500), textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(l.pinLockedSubtitle, style: const TextStyle(fontSize: 14, color: Palette.muted), textAlign: TextAlign.center),
              // Le champ du clavier de l'ordinateur : invisible, il garde le focus.
              SizedBox(
                width: 1,
                height: 1,
                child: Opacity(
                  opacity: 0,
                  child: TextField(
                    controller: _ctrl,
                    focusNode: _focus,
                    autofocus: true,
                    enabled: !_occupe,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                    onChanged: (v) {
                      setState(() {});
                      if (v.length == 6) _valider(v);
                    },
                    onSubmitted: _valider,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Semantics(
                label: l.pinDigitsEntered(saisis),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < 6; i += 1)
                    Container(
                      width: 16,
                      height: 16,
                      margin: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < saisis ? Palette.brand : Colors.transparent,
                        border: Border.all(color: Palette.brand, width: 2),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 40,
                child: _occupe
                    ? const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
                    : _erreur == null
                        ? null
                        : Text(_erreur!, style: const TextStyle(fontSize: 14, color: Palette.danger), textAlign: TextAlign.center),
              ),
              for (final rangee in const [
                ['1', '2', '3'],
                ['4', '5', '6'],
                ['7', '8', '9'],
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (final c in rangee) touche(c)]),
                ),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const SizedBox(width: 64 + 2 * 12),
                touche('0'),
                _Touche(
                  label: l.pinErase,
                  fond: Colors.transparent,
                  onTap: _occupe ? null : _effacer,
                  child: const Icon(Icons.backspace_outlined, color: Palette.muted),
                ),
              ]),
              const SizedBox(height: 20),
              Text(l.pinForgotOnPhone,
                  style: const TextStyle(fontSize: 13, color: Palette.muted, height: 1.5), textAlign: TextAlign.center),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Touche extends StatelessWidget {
  const _Touche({required this.label, required this.child, this.onTap, this.fond = const Color(0xFFF4F5F8)});
  final String label;
  final Widget child;
  final VoidCallback? onTap;
  final Color fond;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Semantics(
          button: true,
          label: label,
          excludeSemantics: true,
          child: Material(
            color: fond,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(width: 64, height: 64, child: Center(child: child)),
            ),
          ),
        ),
      );
}
