import 'canal_app.dart';

/// Adresses publiques d'AlanyaBox : le site alanyabox.com (pages légales,
/// aide, téléchargements) et les hôtes des liens partagés.
///
/// Depuis le lot 7 (31/12/2026), le site sert aussi les liens partagés
/// (`/g/` groupe, `/s/` pack de stickers, `/q/` code contact), relayés vers le
/// serveur de l'application. L'API, elle, ne change pas (TalkyApiClient).
///
/// Les versions des stores (CanalApp.store) ouvrent les pages sous `/app/` :
/// les mêmes textes, sans menu ni lien vers les offres et le paiement, que le
/// site interdit d'y ajouter (outils/rendu.py, verifier_app).
///
/// L'adresse de support n'est pas ici : elle vient du back-office
/// (SupportContact, `GET /api/site/contenu`).
abstract final class LegalUrls {
  /// Site public, et hôte des liens que l'app fabrique.
  static const String baseHost = 'https://alanyabox.com';

  /// Hôtes dont l'app reconnaît les liens `/g/` et `/s/` : le site, et l'ancien
  /// nom pour les liens déjà partagés (le serveur les redirige vers le site).
  static const Set<String> linkHosts = {'alanyabox.com', 'www.alanya237.com'};

  /// Racine des pages ouvertes depuis l'app : le site, ou ses pages `/app/`
  /// dans une version des stores.
  static String get _pages => CanalApp.store ? '$baseHost/app' : baseHost;

  static String get termsOfService => '$_pages/conditions';
  static String get privacyPolicy => '$_pages/confidentialite';
  static String get openSourceLicenses => '$_pages/licences';

  /// Centre d'aide : aussi le repli du support quand l'adresse est illisible.
  static String get helpCenter => '$_pages/aide';

  /// Page de téléchargement Android (APK) du site. Jamais ouverte depuis une
  /// version des stores (voir `lienMiseAJourParDefaut`).
  static const String androidDownload = '$baseHost/android';

  /// Page du coffre-fort sur ordinateur (Windows, Linux).
  static String get desktopVault => '$_pages/coffre';

  /// Pages du site qui ont leur version `/app/` (outils/rendu.py, PAGES_APP).
  static const Set<String> pagesApp = {
    'conditions',
    'confidentialite',
    'aide',
    'licences',
    'coffre',
  };

  /// Un lien reçu (bouton d'un message officiel…) à ouvrir depuis l'app.
  ///
  /// Dans l'APK : tel quel. Dans une version des stores : une page
  /// d'alanyabox.com devient sa page `/app/` — l'aide pour celles qui n'en
  /// ont pas, dont l'accueil et les offres —, et un lien vers un autre site
  /// n'est pas ouvert (`null`) : il pourrait mener à un paiement.
  static Uri? lienOuvrable(Uri uri) {
    if (!CanalApp.store) return uri;
    if (uri.scheme != 'https' ||
        uri.host != 'alanyabox.com' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) {
      return null;
    }
    final segments = [
      for (final s in uri.pathSegments)
        if (s.isNotEmpty) s,
    ];
    if (segments.isNotEmpty && segments.first == 'app') segments.removeAt(0);
    var page = segments.isEmpty ? '' : segments.first;
    if (page.endsWith('.html')) page = page.substring(0, page.length - 5);
    if (!pagesApp.contains(page)) return Uri.parse(helpCenter);
    final lien = Uri.parse('$_pages/$page');
    return uri.fragment.isEmpty ? lien : lien.replace(fragment: uri.fragment);
  }
}
