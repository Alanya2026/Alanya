// Code PIN du coffre (21/12/2026) : le déverrouillage de CET appareil.
//
// Le serveur vérifie le PIN et rend un jeton de 5 minutes, lié au compte, à
// l'appareil et à la version du PIN. Chaque appel au coffre le joint dans
// l'en-tête `X-Safebox-Unlock` ; le serveur le prolonge dans sa réponse tant
// que le coffre sert. Sans lui, une route du coffre répond 423
// SAFEBOX_LOCKED : [SafeboxUnlock.locked] passe à vrai et l'écran ouvert
// demande le code.
//
// Le jeton ne vit qu'en mémoire : l'application relancée redemande le code.

import 'package:flutter/foundation.dart';

/// L'en-tête du jeton, à l'aller comme au retour.
const kSafeboxUnlockHeader = 'X-Safebox-Unlock';

class SafeboxUnlock extends ChangeNotifier {
  SafeboxUnlock({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  String? _token;
  DateTime? _expiresAt;
  bool _locked = false;

  /// Le jeton à joindre, s'il vaut encore.
  String? get token => valid ? _token : null;

  bool get valid => _token != null && _expiresAt != null && _expiresAt!.isAfter(_clock());

  /// Le serveur a répondu « coffre verrouillé » depuis le dernier déverrouillage.
  bool get locked => _locked;

  DateTime? get expiresAt => _expiresAt;

  /// Un nouveau jeton (déverrouillage, changement du PIN, prolongation).
  void store(String? token, Object? expiresAt) {
    if (token == null || token.isEmpty) return;
    final fin = expiresAt is String ? DateTime.tryParse(expiresAt) : expiresAt is DateTime ? expiresAt : null;
    _token = token;
    _expiresAt = (fin ?? _clock().add(const Duration(minutes: 5))).toLocal();
    final etait = _locked;
    _locked = false;
    if (etait) notifyListeners();
  }

  /// Le jeton prolongé que le serveur joint à une réponse.
  void captureHeaders(Map<String, String> headers) {
    final t = headers[kSafeboxUnlockHeader.toLowerCase()];
    if (t != null && t.isNotEmpty) store(t, headers['${kSafeboxUnlockHeader.toLowerCase()}-expires']);
  }

  /// Le serveur a refusé : coffre verrouillé (423 SAFEBOX_LOCKED).
  void reportLocked() {
    _token = null;
    _expiresAt = null;
    if (_locked) return;
    _locked = true;
    notifyListeners();
  }

  /// PIN retiré, ou déconnexion : plus rien à joindre.
  void clear() {
    _token = null;
    _expiresAt = null;
    final etait = _locked;
    _locked = false;
    if (etait) notifyListeners();
  }

  /// Les en-têtes à ajouter à un appel au coffre.
  Map<String, String> get headers => {if (token case final t?) kSafeboxUnlockHeader: t};

  /// Après une réponse : jeton prolongé, ou verrou signalé.
  void onResponse(int statusCode, Map<String, String> headers, String body) {
    captureHeaders(headers);
    if (statusCode == 423 && body.contains('"SAFEBOX_LOCKED"')) reportLocked();
  }
}

/// Le déverrouillage de l'appareil : un seul compte ouvert à la fois.
final safeboxUnlock = SafeboxUnlock();
