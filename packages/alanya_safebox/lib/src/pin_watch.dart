// Code PIN du coffre (21/12/2026) : l'appareil se souvient qu'un code
// protégeait le coffre. S'il disparaît sans avoir été retiré depuis cet
// appareil (retrait par l'administrateur, ou quelqu'un qui aurait la main sur
// le serveur), l'application prévient l'inscrit. Ce contrôle est fait par
// l'appareil : il ne dépend pas du serveur.

import 'package:shared_preferences/shared_preferences.dart';

class SafeboxPinWatch {
  SafeboxPinWatch._();

  static const _cle = 'safebox_pin_seen';

  /// À chaque lecture de la vue d'ensemble : vrai si le code PIN connu de cet
  /// appareil a disparu (à dire une fois, puis oublié).
  static Future<bool> removedSinceLastSeen(bool enabledNow) async {
    final p = await SharedPreferences.getInstance();
    if (enabledNow) {
      if (p.getBool(_cle) != true) await p.setBool(_cle, true);
      return false;
    }
    if (p.getBool(_cle) != true) return false;
    await p.remove(_cle);
    return true;
  }

  /// L'inscrit retire lui-même son code, ou se déconnecte : rien à signaler.
  /// Ne lève jamais (appelé sans attendre, à la déconnexion).
  static Future<void> forget() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_cle);
    } catch (_) {
      // Préférences indisponibles : au pire, une alerte de trop plus tard.
    }
  }
}
