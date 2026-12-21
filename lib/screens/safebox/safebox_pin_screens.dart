//  Code PIN du coffre (21/12/2026) : saisie à 6 cases, écran de
//  déverrouillage, « Code PIN oublié » (code par e-mail) et réglages
//  (activer, changer, désactiver).
//
//  Le serveur vérifie tout : ces écrans ne font que demander le code et dire,
//  en mots simples, ce qu'il a répondu (code faux, attente, e-mail seulement).
//  Sans accès à son e-mail, l'inscrit est invité à contacter l'administrateur.

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_presenter.dart';
import '../../core/services/safebox/safebox_controller.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../talky_api_client.dart' show TalkyException;
import 'safebox_usage_screen.dart' show safeboxDayMonth;

// ── Lecture des refus du serveur ────────────────────────────────────────────

String? _code(Object e) => e is SafeboxHttpException ? e.code : null;

Map<String, dynamic> _details(Object e) => e is TalkyException ? (e.details ?? const {}) : const {};

String _heure(DateTime d) {
  final t = d.toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// La phrase d'un refus lié au PIN, ou celle de l'erreur générale.
String safeboxPinErrorText(AppLocalizations l10n, Object e) {
  final d = _details(e);
  switch (_code(e)) {
    case 'SAFEBOX_PIN_WRONG':
      if (d['emailOnly'] == true) return l10n.safeboxPinEmailOnly;
      final fin = DateTime.tryParse('${d['lockedUntil'] ?? ''}');
      if (fin != null) return l10n.safeboxPinWait(_heure(fin));
      return l10n.safeboxPinWrong(int.tryParse('${d['attemptsLeft'] ?? ''}') ?? 0);
    case 'SAFEBOX_PIN_BLOCKED':
      if (d['emailOnly'] == true) return l10n.safeboxPinEmailOnly;
      final fin = DateTime.tryParse('${d['lockedUntil'] ?? ''}');
      return fin == null ? l10n.safeboxPinEmailOnly : l10n.safeboxPinWait(_heure(fin));
    case 'SAFEBOX_PIN_EMAIL_REQUIRED':
      return l10n.safeboxPinNeedsEmail;
    case 'SAFEBOX_PIN_CODE_WRONG':
      return l10n.safeboxPinCodeWrong(int.tryParse('${d['attemptsLeft'] ?? ''}') ?? 0);
    case 'SAFEBOX_PIN_CODE_EXPIRED':
      return l10n.safeboxPinCodeExpired;
    case 'SAFEBOX_PIN_CODE_LIMIT':
      return l10n.safeboxPinCodeLimit;
    case 'SAFEBOX_PIN_INVALID':
      return l10n.safeboxPinSixDigits;
  }
  return presenterErreur(l10n, e, domaine: ErrorDomain.media, journaliser: false);
}

// ── Saisie à 6 cases ────────────────────────────────────────────────────────

/// Six cases, un champ caché derrière : le clavier numérique du téléphone,
/// le collage d'un code reçu par e-mail. [onCompleted] au sixième chiffre.
class SafeboxPinField extends StatefulWidget {
  const SafeboxPinField({super.key, required this.onCompleted, this.obscure = true, this.enabled = true});

  final ValueChanged<String> onCompleted;
  final bool obscure;
  final bool enabled;

  @override
  State<SafeboxPinField> createState() => SafeboxPinFieldState();
}

class SafeboxPinFieldState extends State<SafeboxPinField> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();

  /// Vide les cases (après un code faux).
  void clear() {
    _ctrl.clear();
    setState(() {});
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texte = _ctrl.text;
    return GestureDetector(
      onTap: () => _focus.requestFocus(),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Opacity(
            opacity: 0,
            child: SizedBox(
              width: 1,
              height: 1,
              child: TextField(
                controller: _ctrl,
                focusNode: _focus,
                autofocus: true,
                enabled: widget.enabled,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                autofillHints: widget.obscure ? null : const [AutofillHints.oneTimeCode],
                onChanged: (v) {
                  setState(() {});
                  if (v.length == 6) widget.onCompleted(v);
                },
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 6; i += 1)
                Container(
                  width: 44,
                  height: 52,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: AppRadius.brSm,
                    border: Border.all(
                      color: i == texte.length && widget.enabled ? context.colors.primary : context.colors.outlineVariant,
                      width: i == texte.length && widget.enabled ? 2 : 1,
                    ),
                  ),
                  child: i < texte.length
                      ? (widget.obscure
                          ? Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(color: context.colors.onSurface, shape: BoxShape.circle))
                          : Text(texte[i], style: context.text.titleLarge))
                      : null,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Le code PIN au clavier de l'application (refonte du 21/12/2026) : six
/// points et un pavé de chiffres, comme une application bancaire ; pas de
/// clavier du téléphone. [onCompleted] au sixième chiffre.
class SafeboxPinPad extends StatefulWidget {
  const SafeboxPinPad({super.key, required this.onCompleted, this.enabled = true});

  final ValueChanged<String> onCompleted;
  final bool enabled;

  @override
  State<SafeboxPinPad> createState() => SafeboxPinPadState();
}

class SafeboxPinPadState extends State<SafeboxPinPad> {
  String _code = '';

  /// Vide les points (après un code faux).
  void clear() => setState(() => _code = '');

  void _taper(String chiffre) {
    if (!widget.enabled || _code.length >= 6) return;
    HapticFeedback.selectionClick();
    setState(() => _code += chiffre);
    if (_code.length == 6) widget.onCompleted(_code);
  }

  void _effacer() {
    if (!widget.enabled || _code.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _code = _code.substring(0, _code.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget touche(String chiffre) => _Touche(
          label: chiffre,
          onTap: widget.enabled ? () => _taper(chiffre) : null,
          child: Text(chiffre, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w400)),
        );
    return Column(
      children: [
        Semantics(
          label: l10n.safeboxPinDigitsEntered(_code.length),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 6; i += 1)
                Container(
                  width: 16,
                  height: 16,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _code.length ? context.colors.primary : Colors.transparent,
                    border: Border.all(color: context.colors.primary, width: 2),
                  ),
                ),
            ],
          ),
        ),
        AppSpacing.vGapXl,
        for (final rangee in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (final c in rangee) touche(c)]),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(width: 72 + 2 * 14),
            touche('0'),
            _Touche(
              label: l10n.safeboxPinErase,
              fond: Colors.transparent,
              onTap: widget.enabled ? _effacer : null,
              child: Icon(Icons.backspace_outlined, color: context.colors.onSurfaceVariant),
            ),
          ],
        ),
      ],
    );
  }
}

class _Touche extends StatelessWidget {
  const _Touche({required this.label, required this.child, this.onTap, this.fond});
  final String label;
  final Widget child;
  final VoidCallback? onTap;
  final Color? fond;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Semantics(
          button: true,
          label: label,
          excludeSemantics: true,
          child: Material(
            color: fond ?? context.semantic.surfaceMuted,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(width: 72, height: 72, child: Center(child: child)),
            ),
          ),
        ),
      );
}

/// Une page qui demande un code à 6 chiffres et le rend (null si on quitte).
class _PagePin extends StatefulWidget {
  const _PagePin({required this.title, required this.subtitle, this.check});

  final String title;
  final String subtitle;

  /// Vérifie le code avant de le rendre ; rend une phrase d'erreur, ou null.
  final Future<String?> Function(String pin)? check;

  @override
  State<_PagePin> createState() => _PagePinState();
}

class _PagePinState extends State<_PagePin> {
  final _champ = GlobalKey<SafeboxPinPadState>();
  String? _erreur;
  bool _occupe = false;

  Future<void> _saisi(String pin) async {
    if (widget.check == null) {
      Navigator.pop(context, pin);
      return;
    }
    setState(() => _occupe = true);
    final erreur = await widget.check!(pin);
    if (!mounted) return;
    if (erreur == null) {
      Navigator.pop(context, pin);
      return;
    }
    setState(() {
      _occupe = false;
      _erreur = erreur;
    });
    _champ.currentState?.clear();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: _CorpsPin(
          titre: widget.title,
          sousTitre: widget.subtitle,
          erreur: _erreur,
          champ: SafeboxPinPad(key: _champ, onCompleted: _saisi, enabled: !_occupe),
          occupe: _occupe,
        ),
      );
}

class _CorpsPin extends StatelessWidget {
  const _CorpsPin({
    required this.titre,
    required this.sousTitre,
    required this.champ,
    this.erreur,
    this.occupe = false,
    this.bas = const [],
  });

  final String titre;
  final String sousTitre;
  final Widget champ;
  final String? erreur;
  final bool occupe;
  final List<Widget> bas;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Center(
              child: Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(color: context.semantic.brandContainer, shape: BoxShape.circle),
                child: Icon(Icons.lock_outline, size: 36, color: context.colors.primary),
              ),
            ),
            AppSpacing.vGapLg,
            Text(titre, textAlign: TextAlign.center, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w500)),
            AppSpacing.vGapSm,
            Text(sousTitre,
                textAlign: TextAlign.center,
                style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
            AppSpacing.vGapXl,
            champ,
            AppSpacing.vGapLg,
            SizedBox(
              height: 48,
              child: Center(
                child: occupe
                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                    : erreur == null
                        ? null
                        : Text(erreur!,
                            textAlign: TextAlign.center,
                            style: context.text.bodyMedium?.copyWith(color: context.colors.error)),
              ),
            ),
            ...bas,
          ],
        ),
      );
}

Future<String?> _demanderPin(BuildContext context, String titre, String sousTitre,
        {Future<String?> Function(String pin)? check}) =>
    Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => _PagePin(title: titre, subtitle: sousTitre, check: check)),
    );

/// Un nouveau PIN, saisi deux fois ; null si l'inscrit abandonne.
Future<String?> _nouveauPin(BuildContext context, {required String titre}) async {
  final l10n = context.l10n;
  final premier = await _demanderPin(context, titre, l10n.safeboxPinSixDigits);
  if (premier == null || !context.mounted) return null;
  final second = await _demanderPin(context, l10n.safeboxPinConfirm, l10n.safeboxPinSixDigits,
      check: (pin) async => pin == premier ? null : l10n.safeboxPinMismatch);
  return second;
}

// ── Déverrouillage ──────────────────────────────────────────────────────────

/// Écran de déverrouillage ; rend vrai une fois le coffre ouvert.
Future<bool> showSafeboxUnlock(BuildContext context) async {
  if (safeboxUnlock.valid) return true;
  final ok = await Navigator.push<bool>(
    context,
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const SafeboxUnlockScreen()),
  );
  return ok ?? false;
}

class SafeboxUnlockScreen extends StatefulWidget {
  const SafeboxUnlockScreen({super.key});

  @override
  State<SafeboxUnlockScreen> createState() => _SafeboxUnlockScreenState();
}

class _SafeboxUnlockScreenState extends State<SafeboxUnlockScreen> {
  final _champ = GlobalKey<SafeboxPinPadState>();
  String? _erreur;
  bool _occupe = false;

  Future<void> _saisi(String pin) async {
    setState(() => _occupe = true);
    try {
      await context.read<SafeboxController>().unlockPin(pin);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _occupe = false;
        _erreur = safeboxPinErrorText(context.l10n, e);
      });
      _champ.currentState?.clear();
    }
  }

  Future<void> _oublie() async {
    final ok = await showSafeboxPinForgot(context);
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(),
      body: _CorpsPin(
        titre: l10n.safeboxUnlockTitle,
        sousTitre: l10n.safeboxUnlockSubtitle,
        erreur: _erreur,
        occupe: _occupe,
        champ: SafeboxPinPad(key: _champ, onCompleted: _saisi, enabled: !_occupe),
        bas: [
          Center(child: TextButton(onPressed: _occupe ? null : _oublie, child: Text(l10n.safeboxPinForgot))),
        ],
      ),
    );
  }
}

// ── Code PIN oublié ─────────────────────────────────────────────────────────

/// Envoie un code par e-mail, puis le demande avec un nouveau PIN. Rend vrai
/// si le PIN a été remplacé (le coffre est alors ouvert sur cet appareil).
Future<bool> showSafeboxPinForgot(BuildContext context) async {
  final ok = await Navigator.push<bool>(
    context,
    MaterialPageRoute(builder: (_) => const _EcranOublie()),
  );
  return ok ?? false;
}

class _EcranOublie extends StatefulWidget {
  const _EcranOublie();

  @override
  State<_EcranOublie> createState() => _EcranOublieState();
}

class _EcranOublieState extends State<_EcranOublie> {
  final _champ = GlobalKey<SafeboxPinFieldState>();
  String? _email;
  String? _erreur;
  bool _sansEmail = false;
  bool _occupe = true;

  @override
  void initState() {
    super.initState();
    _envoyer();
  }

  Future<void> _envoyer() async {
    setState(() {
      _occupe = true;
      _erreur = null;
    });
    try {
      final email = await context.read<SafeboxController>().forgotPin();
      if (mounted) setState(() => _email = email);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sansEmail = _code(e) == 'SAFEBOX_PIN_EMAIL_REQUIRED';
        _erreur = _sansEmail ? null : safeboxPinErrorText(context.l10n, e);
      });
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _codeSaisi(String code) async {
    final l10n = context.l10n;
    final nouveau = await _nouveauPin(context, titre: l10n.safeboxPinEnterNew);
    if (nouveau == null || !mounted) {
      _champ.currentState?.clear();
      return;
    }
    setState(() => _occupe = true);
    try {
      await context.read<SafeboxController>().resetPin(code, nouveau);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.safeboxPinResetDone)));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _occupe = false;
        _erreur = safeboxPinErrorText(l10n, e);
      });
      _champ.currentState?.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Sans accès à l'e-mail : la demande d'aide à l'administrateur (21/12/2026).
    final admin = Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Column(
        children: [
          if (_sansEmail)
            Text(l10n.safeboxPinNoEmailContactAdmin,
                textAlign: TextAlign.center,
                style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
          TextButton.icon(
            onPressed: _occupe ? null : () => demanderAideAdmin(context),
            icon: const Icon(Icons.support_agent),
            label: Text(l10n.safeboxPinHelpButton),
          ),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.safeboxPinForgot)),
      body: _sansEmail
          ? Padding(padding: const EdgeInsets.all(AppSpacing.xl), child: admin)
          : _CorpsPin(
              titre: l10n.safeboxPinCodeLabel,
              sousTitre: _email == null ? '' : l10n.safeboxPinCodeSent(_email!),
              erreur: _erreur,
              occupe: _occupe,
              champ: SafeboxPinField(key: _champ, obscure: false, onCompleted: _codeSaisi, enabled: !_occupe),
              bas: [
                Center(child: TextButton(onPressed: _occupe ? null : _envoyer, child: Text(l10n.safeboxPinCodeResend))),
                admin,
              ],
            ),
    );
  }
}

// ── Demande d'aide à l'administrateur (21/12/2026) ──────────────────────────

String _dateHeure(AppLocalizations l10n, DateTime? d) =>
    d == null ? '' : '${safeboxDayMonth(l10n, d)} ${_heure(d)}';

/// « Je n'ai plus accès à mon e-mail » : explique ce qui va se passer, prend
/// un message facultatif, envoie la demande. Rend vrai si elle est partie.
Future<bool> demanderAideAdmin(BuildContext context) async {
  final l10n = context.l10n;
  final c = context.read<SafeboxController>();
  final message = TextEditingController();
  final oui = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.safeboxPinHelpTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.safeboxPinHelpBody),
            AppSpacing.vGapMd,
            TextField(
              controller: message,
              maxLength: 500,
              maxLines: 3,
              minLines: 1,
              decoration: InputDecoration(hintText: l10n.safeboxPinHelpMessageHint),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.safeboxPinHelpSend)),
      ],
    ),
  );
  final texte = message.text;
  message.dispose();
  if (oui != true || !context.mounted) return false;
  try {
    final aide = await c.requestPinHelp(message: texte);
    if (!context.mounted) return true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.safeboxPinHelpTitle),
        content: Text(l10n.safeboxPinHelpSent(_dateHeure(l10n, aide.availableAt))),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonOk))],
      ),
    );
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(safeboxPinErrorText(l10n, e))));
    }
    return false;
  }
}

// ── Réglages du code PIN ────────────────────────────────────────────────────

Future<void> showSafeboxPinSettings(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const SafeboxPinSettingsScreen()));

class SafeboxPinSettingsScreen extends StatefulWidget {
  const SafeboxPinSettingsScreen({super.key});

  @override
  State<SafeboxPinSettingsScreen> createState() => _SafeboxPinSettingsScreenState();
}

class _SafeboxPinSettingsScreenState extends State<SafeboxPinSettingsScreen> {
  SafeboxPinStatus? _etat;
  Object? _erreur;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final e = await context.read<SafeboxController>().pinStatus();
      if (mounted) setState(() => _etat = e);
    } catch (e) {
      if (mounted) setState(() => _erreur = e);
    }
  }

  void _dire(String texte) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texte)));

  Future<void> _activer() async {
    final l10n = context.l10n;
    final c = context.read<SafeboxController>();
    final pin = await _nouveauPin(context, titre: l10n.safeboxPinChoose);
    if (pin == null || !mounted) return;
    try {
      await c.enablePin(pin);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.safeboxPinTitle),
          content: Text(l10n.safeboxPinEnabledDone),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonOk))],
        ),
      );
    } catch (e) {
      if (mounted) _dire(safeboxPinErrorText(l10n, e));
    }
    await _charger();
  }

  Future<void> _changer() async {
    final l10n = context.l10n;
    final c = context.read<SafeboxController>();
    // L'ancien PIN est vérifié tout de suite (il déverrouille aussi l'appareil).
    final ancien = await _demanderPin(context, l10n.safeboxPinEnterCurrent, l10n.safeboxPinSixDigits, check: (pin) async {
      try {
        await c.unlockPin(pin);
        return null;
      } catch (e) {
        return safeboxPinErrorText(l10n, e);
      }
    });
    if (ancien == null || !mounted) return;
    final nouveau = await _nouveauPin(context, titre: l10n.safeboxPinEnterNew);
    if (nouveau == null || !mounted) return;
    try {
      await c.changePin(ancien, nouveau);
      if (mounted) _dire(l10n.safeboxPinChangedDone);
    } catch (e) {
      if (mounted) _dire(safeboxPinErrorText(l10n, e));
    }
    await _charger();
  }

  Future<void> _desactiver() async {
    final l10n = context.l10n;
    final c = context.read<SafeboxController>();
    final pin = await _demanderPin(context, l10n.safeboxPinDisable, l10n.safeboxPinEnterCurrent, check: (pin) async {
      try {
        await c.disablePin(pin);
        return null;
      } catch (e) {
        return safeboxPinErrorText(l10n, e);
      }
    });
    if (pin != null && mounted) _dire(l10n.safeboxPinDisabledDone);
    await _charger();
  }

  Future<void> _annulerAide() async {
    final l10n = context.l10n;
    try {
      await context.read<SafeboxController>().cancelPinHelp();
      if (mounted) _dire(l10n.safeboxPinHelpCancelled);
    } catch (e) {
      if (mounted) _dire(safeboxPinErrorText(l10n, e));
    }
    await _charger();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final e = _etat;
    final muet = context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.safeboxPinTitle)),
      body: e == null
          ? Center(
              child: _erreur == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Text(safeboxPinErrorText(l10n, _erreur!), textAlign: TextAlign.center),
                    ),
            )
          : ListView(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
                  child: Text(l10n.safeboxPinIntro, style: context.text.bodyMedium),
                ),
                // Demande d'aide en cours : la dire, et pouvoir l'annuler (« Ce n'est pas moi »).
                if (e.help case final aide?)
                  Container(
                    margin: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
                    padding: AppSpacing.card,
                    decoration: BoxDecoration(
                      color: context.colors.errorContainer.withValues(alpha: 0.5),
                      borderRadius: AppRadius.brMd,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.safeboxPinHelpPending(_dateHeure(l10n, aide.availableAt)), style: context.text.bodyMedium),
                        AppSpacing.vGapSm,
                        OutlinedButton(onPressed: _annulerAide, child: Text(l10n.safeboxPinHelpCancel)),
                      ],
                    ),
                  ),
                if (!e.enabled) ...[
                  if (!e.hasEmail)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
                      child: Text(l10n.safeboxPinNeedsEmail, style: context.text.bodyMedium?.copyWith(color: context.colors.error)),
                    ),
                  Padding(
                    padding: AppSpacing.screenH,
                    child: FilledButton.icon(
                      onPressed: e.hasEmail ? _activer : null,
                      icon: const Icon(Icons.lock_outline),
                      label: Text(l10n.safeboxPinEnable),
                    ),
                  ),
                ] else ...[
                  ListTile(
                    leading: const Icon(Icons.password),
                    title: Text(l10n.safeboxPinChange),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _changer,
                  ),
                  ListTile(
                    leading: const Icon(Icons.help_outline),
                    title: Text(l10n.safeboxPinForgot),
                    subtitle: e.email == null ? null : Text(l10n.safeboxPinCodeTo(e.email!)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await showSafeboxPinForgot(context);
                      await _charger();
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.lock_open, color: context.colors.error),
                    title: Text(l10n.safeboxPinDisable, style: TextStyle(color: context.colors.error)),
                    onTap: _desactiver,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, 0),
                    child: Text(l10n.safeboxPinContactAdmin, style: muet),
                  ),
                  if (e.help == null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                        child: TextButton.icon(
                          onPressed: () async {
                            if (await demanderAideAdmin(context)) await _charger();
                          },
                          icon: const Icon(Icons.support_agent),
                          label: Text(l10n.safeboxPinHelpButton),
                        ),
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}
