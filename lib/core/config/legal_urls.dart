/// Adresses publiques d'AlanyaBox : le site alanyabox.com (pages légales,
/// aide, téléchargements) et les hôtes des liens partagés.
///
/// Depuis le lot 7 (31/12/2026), le site sert aussi les liens partagés
/// (`/g/` groupe, `/s/` pack de stickers, `/q/` code contact), relayés vers le
/// serveur de l'application. L'API, elle, ne change pas (TalkyApiClient).
///
/// L'adresse de support n'est pas ici : elle vient du back-office
/// (SupportContact, `GET /api/site/contenu`).
abstract final class LegalUrls {
  /// Site public, et hôte des liens que l'app fabrique.
  static const String baseHost = 'https://alanyabox.com';

  /// Hôtes dont l'app reconnaît les liens `/g/` et `/s/` : le site, et l'ancien
  /// nom pour les liens déjà partagés (le serveur les redirige vers le site).
  static const Set<String> linkHosts = {'alanyabox.com', 'www.alanya237.com'};

  static const String termsOfService = '$baseHost/conditions';
  static const String privacyPolicy = '$baseHost/confidentialite';
  static const String openSourceLicenses = '$baseHost/licences';

  /// Centre d'aide : aussi le repli du support quand l'adresse est illisible.
  static const String helpCenter = '$baseHost/aide';

  /// Page de téléchargement Android (APK) du site.
  static const String androidDownload = '$baseHost/android';

  /// Page du coffre-fort sur ordinateur (Windows, Linux).
  static const String desktopVault = '$baseHost/coffre';
}
