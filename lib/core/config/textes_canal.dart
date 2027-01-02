import '../../l10n/app_localizations.dart';
import 'canal_app.dart';

/// Textes dont la version ordinaire invite à changer d'offre : dans une version
/// des stores, la même information sans cette invitation (voir CanalApp).
extension TextesCanal on AppLocalizations {
  /// « Votre coffre est plein… ».
  String get safeboxQuotaExceededCanal =>
      CanalApp.store ? storeSafeboxQuotaExceeded : safeboxQuotaExceeded;

  /// Alerte d'espace du coffre (80, 95, 100 %).
  String get safeboxAlertBodyCanal =>
      CanalApp.store ? storeSafeboxAlertBody : safeboxAlertBody;

  /// L'espace de l'offre gratuite ; hors stores, avec « les offres payantes
  /// en donnent davantage ».
  String safeboxPlanFreeHintCanal(String size) => CanalApp.store
      ? storeSafeboxPlanFreeHint(size)
      : safeboxPlanFreeHint(size);

  /// Coffre au-delà de l'espace : ce qui dépasse sera supprimé le [date].
  String safeboxOverQuotaPurgeCanal(String date) => CanalApp.store
      ? storeSafeboxOverQuotaPurge(date)
      : safeboxOverQuotaPurge(date);
}
