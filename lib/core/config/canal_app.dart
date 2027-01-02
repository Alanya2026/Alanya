import 'package:flutter/foundation.dart';

/// D'où vient cette version de l'application.
enum Canal {
  /// L'APK du site (alanyabox.com/android).
  apk,

  /// Google Play.
  play,

  /// App Store.
  appstore,
}

/// Le canal de cette version : l'APK du site, Google Play ou l'App Store.
///
/// Fixé à la compilation (`--dart-define=CANAL=play`), `apk` par défaut. Une
/// version iOS est toujours celle de l'App Store : on n'installe rien d'autre
/// sur un iPhone, et rien ne doit y mener à un paiement, même compilée sans
/// l'option.
///
/// Les versions des stores ne montrent ni prix, ni bouton d'achat, ni lien vers
/// un paiement : Google Play (règles sur les paiements) et Apple (3.1.1,
/// 3.1.3(f)) refusent qu'une application fasse payer ou envoie payer ailleurs
/// que chez eux. L'achat se fait sur alanyabox.com, relié au compte par l'ID
/// AlanyaBox ; ces versions n'en parlent pas. Elles disent les faits (une
/// offre, une date), sans « abonnez-vous ».
///
/// Le canal part aussi au serveur ([kEnTeteCanalApp], champ `canal` de la
/// socket) : il marque le compte (`users.app_store`), et le serveur n'envoie
/// plus à ces comptes de message qui mène au paiement.
abstract final class CanalApp {
  /// La valeur passée à la compilation.
  static const String defini = String.fromEnvironment('CANAL', defaultValue: 'apk');

  /// Paquet de la version Google Play, pour le lien de mise à jour.
  static const String paquetPlay =
      String.fromEnvironment('PLAY_PACKAGE', defaultValue: 'com.alanyabox.com');

  /// Fiche App Store (`https://apps.apple.com/app/id…`), connue une fois
  /// l'application créée dans App Store Connect.
  static const String _ficheAppStore = String.fromEnvironment('APPSTORE_URL');

  /// La sauvegarde automatique des photos du téléphone dans le coffre (et le
  /// ménage qui l'accompagne) lit toute la galerie. Google Play n'accepte
  /// l'accès à toutes les photos que pour une application dont c'est le cœur
  /// (galerie, sauvegarde de photos) : les versions Android s'en passent, sauf
  /// décision contraire (`--dart-define=SAUVEGARDE_AUTO_PLAY=true`).
  static const bool _sauvegardeAutoPlay =
      bool.fromEnvironment('SAUVEGARDE_AUTO_PLAY');

  static Canal? _essai;

  static Canal get canal {
    final essai = _essai;
    if (essai != null) return essai;
    switch (defini) {
      case 'play':
        return Canal.play;
      case 'appstore':
        return Canal.appstore;
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return Canal.appstore;
    }
    return Canal.apk;
  }

  /// Les règles des stores (pas de prix, pas d'achat, pas de lien vers un
  /// paiement) valent pour toutes les versions, APK du site compris : décision
  /// du 02/01/2027, les versions sont identiques. Seuls restent propres à
  /// chaque canal [valeur] et le lien de mise à jour.
  static bool get store => true;

  /// La valeur de l'en-tête [kEnTeteCanalApp] : `apk`, `play` ou `appstore`.
  static String get valeur => canal.name;

  /// Où trouver une version plus récente quand le serveur refuse celle-ci :
  /// la fiche du store, ou `null` pour l'APK (la page de téléchargement du
  /// site, voir `kLienApkParDefaut`).
  static String? get lienMiseAJour => switch (canal) {
        Canal.play =>
          'https://play.google.com/store/apps/details?id=${Uri.encodeQueryComponent(paquetPlay)}',
        Canal.appstore => _ficheAppStore.startsWith('https://')
            ? _ficheAppStore
            : 'https://apps.apple.com/',
        Canal.apk => null,
      };

  /// Un lien de mise à jour acceptable pour ce canal : dans un store, la fiche
  /// du store seulement, jamais l'APK du site.
  static bool lienMiseAJourAdmis(Uri uri) => switch (canal) {
        Canal.play => uri.host == 'play.google.com',
        Canal.appstore => uri.host == 'apps.apple.com',
        Canal.apk => true,
      };

  /// La sauvegarde automatique des photos (et le ménage du téléphone) est-elle
  /// proposée dans cette version ?
  ///
  /// Non sur Android, APK du site compris (02/01/2027, versions identiques).
  static bool get sauvegardeAutoPermise =>
      essaiSauvegardeAuto ?? (canal == Canal.appstore || _sauvegardeAutoPlay);

  /// Tests : la sauvegarde automatique, dont le code reste, rouverte.
  @visibleForTesting
  static bool? essaiSauvegardeAuto;

  /// Tests : se faire passer pour un canal ; `null` rend la valeur compilée.
  @visibleForTesting
  static set essai(Canal? canal) => _essai = canal;
}

/// En-tête HTTP qui porte [CanalApp.valeur].
const String kEnTeteCanalApp = 'X-Alanya-Canal';
