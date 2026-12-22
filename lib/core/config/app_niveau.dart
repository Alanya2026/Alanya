import 'package:flutter/foundation.dart';

/// Niveau de cette version de l'application.
///
/// Un entier, distinct du numéro de version (figé à `1.0.0+1` dans le
/// pubspec) : il ne monte que lorsqu'une version rend les précédentes
/// incompatibles avec le serveur, par exemple parce qu'elles ne savent pas
/// lire les messages chiffrés. Le back-office fixe le niveau minimal
/// (`app_niveau_min`) ; en dessous, le serveur répond 426
/// `APP_MISE_A_JOUR_REQUISE` aux portes de session (connexion, inscription,
/// réinitialisation, renouvellement du jeton, socket) et l'application affiche
/// l'écran de mise à jour.
///
/// À relever en même temps que `NativeAuth.NIVEAU_APP` côté Android : un test
/// vérifie que les deux valeurs sont égales.
const int kNiveauApp = 1;

/// En-tête HTTP qui porte [kNiveauApp].
const String kEnTeteNiveauApp = 'X-Alanya-Niveau';

/// Code du refus « application trop ancienne ».
const String kCodeMiseAJourRequise = 'APP_MISE_A_JOUR_REQUISE';

/// Lien de l'APK quand le serveur n'en donne pas : la release « apk » que
/// `android-release.yml` remplace à chaque push sur main.
const String kLienApkParDefaut =
    'https://github.com/Alanya2026/Alanya/releases/download/apk/alanya.apk';

/// Signal global « cette version est trop ancienne ».
///
/// Alimenté par le client HTTP et par la socket ; écouté par la racine de
/// l'application, qui recouvre alors tout d'un écran bloquant. Le signal ne
/// retombe pas : seule une nouvelle version, installée, le fait disparaître.
class MiseAJourRequise {
  MiseAJourRequise._();

  /// Lien de téléchargement à proposer, ou `null` tant que rien n'est refusé.
  static final ValueNotifier<String?> lien = ValueNotifier<String?>(null);

  /// Le serveur a refusé cette version. [url] : le lien qu'il propose ; seul
  /// un lien https est retenu, sinon [kLienApkParDefaut].
  static void signaler([Object? url]) {
    final u = url?.toString().trim() ?? '';
    final uri = Uri.tryParse(u);
    final retenu =
        uri != null && uri.scheme == 'https' && uri.host.isNotEmpty ? u : kLienApkParDefaut;
    if (lien.value != retenu) lien.value = retenu;
  }

  /// Signale si ce refus est celui d'une version trop ancienne ; rend `true`
  /// dans ce cas.
  static bool signalerSiRefus({int? statut, String? code, Object? url}) {
    if (code != kCodeMiseAJourRequise && statut != 426) return false;
    signaler(url);
    return true;
  }

  @visibleForTesting
  static void reinitialiser() => lien.value = null;
}
