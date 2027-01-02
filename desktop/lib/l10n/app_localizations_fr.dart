// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get appTitle => 'AlanyaBox Coffre-fort';

  @override
  String get safeboxName => 'Coffre-fort';

  @override
  String get navHome => 'Accueil';

  @override
  String get navSettings => 'Réglages';

  @override
  String get rootPhotos => 'Photos';

  @override
  String get rootVideos => 'Vidéos';

  @override
  String get rootAudios => 'Audio';

  @override
  String get rootDocuments => 'Documents';

  @override
  String get readOnlyTitle => 'Votre coffre est en lecture seule';

  @override
  String get readOnlyBody =>
      'Vous pouvez toujours consulter, télécharger, ranger et supprimer vos fichiers. Pour en ajouter de nouveaux, il faut un abonnement.';

  @override
  String get readOnlyBackup =>
      'Sauvegarde en pause : votre coffre est en lecture seule.';

  @override
  String get readOnlyError =>
      'Coffre en lecture seule : un abonnement est nécessaire pour ajouter.';

  @override
  String get overQuotaTitle => 'Votre coffre dépasse votre espace';

  @override
  String get overQuotaBody =>
      'Vous pouvez encore lire, télécharger et supprimer vos fichiers, mais plus en ajouter.';

  @override
  String overQuotaPurge(String date) {
    return 'Ce qui dépasse sera supprimé le $date, en commençant par les fichiers les plus récents. Libérez de la place ou choisissez une offre d\'ici là.';
  }

  @override
  String get rootMusic => 'Musique';

  @override
  String get musicPlayAll => 'Tout lire';

  @override
  String get musicShuffle => 'Aléatoire';

  @override
  String get musicHint =>
      'Mettez ici vos chansons : elles se jouent à la suite. Chaque dossier se joue comme une liste à part.';

  @override
  String get musicAddSongs => 'Ajouter des chansons';

  @override
  String get musicNoSongs => 'Aucune chanson ici pour l\'instant.';

  @override
  String get musicPlay => 'Lecture';

  @override
  String get musicPause => 'Pause';

  @override
  String get musicNext => 'Morceau suivant';

  @override
  String get musicPrevious => 'Morceau précédent';

  @override
  String get musicRepeat => 'Répéter la liste';

  @override
  String get musicStop => 'Arrêter la lecture';

  @override
  String get musicPreparing => 'Préparation du morceau…';

  @override
  String get musicError => 'Ce morceau ne peut pas être lu.';

  @override
  String musicPreparingPercent(int percent) {
    return 'Préparation du morceau… $percent %';
  }

  @override
  String get musicErrorNetwork =>
      'Connexion perdue. Appuyez sur Lecture pour réessayer.';

  @override
  String get musicErrorLimit =>
      'Limite de téléchargement atteinte. Réessayez plus tard.';

  @override
  String get musicErrorOther =>
      'Lecture impossible pour le moment. Appuyez sur Lecture pour réessayer.';

  @override
  String musicSkipped(String name) {
    return '« $name » n\'a pas pu être lu';
  }

  @override
  String get musicVolume => 'Volume';

  @override
  String get musicMute => 'Couper le son';

  @override
  String get musicUnmute => 'Remettre le son';

  @override
  String get musicPosition => 'Position dans le morceau';

  @override
  String get rootAlbums => 'Albums';

  @override
  String get rootShare => 'Partager';

  @override
  String get back => 'Retour';

  @override
  String get refresh => 'Actualiser';

  @override
  String get retry => 'Réessayer';

  @override
  String get cancel => 'Annuler';

  @override
  String get errorNetwork =>
      'Pas de connexion au serveur. Vérifiez Internet, puis réessayez.';

  @override
  String get errorGeneric =>
      'Une erreur est survenue. Réessayez dans un instant.';

  @override
  String bytesB(int n) {
    return '$n o';
  }

  @override
  String bytesKB(String n) {
    return '$n Ko';
  }

  @override
  String bytesMB(String n) {
    return '$n Mo';
  }

  @override
  String bytesGB(String n) {
    return '$n Go';
  }

  @override
  String bytesTB(String n) {
    return '$n To';
  }

  @override
  String spaceUsedOf(String used, String total) {
    return '$used sur $total';
  }

  @override
  String spaceFree(String free) {
    return '$free libres';
  }

  @override
  String spaceTrash(String size) {
    return 'Corbeille · $size';
  }

  @override
  String fileCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers',
      one: '1 fichier',
      zero: 'Aucun fichier',
    );
    return '$_temp0';
  }

  @override
  String get homeFolders => 'Vos dossiers';

  @override
  String get homeRecentAlbums => 'Albums récents';

  @override
  String get folderEmpty => 'Vide';

  @override
  String get folderEmptyHint =>
      'Ajoutez des fichiers avec « Ajouter », ou déposez-les ici.';

  @override
  String get dateToday => 'Aujourd\'hui';

  @override
  String get dateYesterday => 'Hier';

  @override
  String get dateUnknown => 'Date inconnue';

  @override
  String get loginTitle => 'Connectez votre coffre-fort à cet ordinateur';

  @override
  String get loginStep1 => 'Ouvrez AlanyaBox sur votre téléphone.';

  @override
  String get loginStep2 =>
      'Allez dans Compte et sécurité › Lier un nouvel appareil.';

  @override
  String get loginStep3 => 'Scannez ce code, puis confirmez sur le téléphone.';

  @override
  String get loginSharedComputer =>
      'Sur un ordinateur partagé, déconnectez-vous en partant (Réglages › Se déconnecter). Vous pouvez aussi retirer cet ordinateur à distance depuis « Appareils connectés » sur votre téléphone.';

  @override
  String get loginEndedRemotely =>
      'Cet ordinateur a été déconnecté. Scannez de nouveau le code pour l\'utiliser.';

  @override
  String get loginQrLabel => 'Code QR de connexion';

  @override
  String get loginQrHint => 'Le code change toutes les 90 secondes.';

  @override
  String get loginScannedTitle => 'Code scanné';

  @override
  String get loginScannedText => 'Confirmez la connexion sur votre téléphone.';

  @override
  String get loginDeniedTitle => 'Connexion refusée';

  @override
  String get loginDeniedText => 'La connexion a été refusée sur le téléphone.';

  @override
  String get loginExpiredTitle => 'Code expiré';

  @override
  String get loginExpiredText =>
      'Affichez un nouveau code pour vous connecter.';

  @override
  String get loginNewCode => 'Nouveau code';

  @override
  String get settingsAccount => 'Compte';

  @override
  String get settingsApp => 'Application';

  @override
  String get settingsComputerHint =>
      'Visible dans « Appareils connectés » sur votre téléphone';

  @override
  String settingsConnectedOn(String date) {
    return 'Connecté le $date · visible dans « Appareils connectés » sur votre téléphone';
  }

  @override
  String get settingsLanguage => 'Langue';

  @override
  String get settingsLanguageSystem => 'Celle du système';

  @override
  String settingsVersion(String version) {
    return 'AlanyaBox Coffre-fort $version';
  }

  @override
  String get logout => 'Se déconnecter';

  @override
  String get logoutTitle => 'Se déconnecter de cet ordinateur';

  @override
  String get logoutText =>
      'Efface tout ce que l\'application garde sur cet ordinateur. Vos fichiers restent dans le coffre.';

  @override
  String get logoutConfirmTitle => 'Se déconnecter ?';

  @override
  String get logoutConfirmText =>
      'L\'application efface ce qu\'elle garde sur cet ordinateur. Vos fichiers restent dans le coffre ; pour revenir, il faudra scanner de nouveau le code avec votre téléphone.';

  @override
  String get close => 'Fermer';

  @override
  String get save => 'Enregistrer';

  @override
  String get open => 'Ouvrir';

  @override
  String get empty => 'Vider';

  @override
  String get previous => 'Précédent';

  @override
  String get next => 'Suivant';

  @override
  String get download => 'Télécharger';

  @override
  String get downloadFolder => 'Télécharger le dossier';

  @override
  String downloadSaved(String path) {
    return 'Enregistré : $path';
  }

  @override
  String get downloadFailed => 'Le téléchargement n\'a pas abouti. Réessayez.';

  @override
  String get showInFolder => 'Afficher dans le dossier';

  @override
  String get openWith => 'Ouvrir avec…';

  @override
  String get openFailed =>
      'Aucun logiciel de l\'ordinateur ne sait ouvrir ce fichier.';

  @override
  String viewerPosition(int index, int total) {
    return '$index sur $total';
  }

  @override
  String get viewerKeys =>
      '← → pour passer d\'un fichier à l\'autre · molette pour zoomer · Échap pour fermer';

  @override
  String get viewerCannotShow =>
      'L\'ordinateur ne sait pas afficher cette photo ici.';

  @override
  String get viewerVideoHint =>
      'La vidéo s\'ouvre dans le lecteur de l\'ordinateur.';

  @override
  String get viewerAudioHint =>
      'L\'audio s\'ouvre dans le lecteur de l\'ordinateur.';

  @override
  String get viewerDocumentHint =>
      'Le document s\'ouvre avec le logiciel de l\'ordinateur.';

  @override
  String get viewerPlay => 'Lire';

  @override
  String get fileLost =>
      'Ce fichier est introuvable chez l\'hébergeur : il ne peut plus être ouvert.';

  @override
  String get noteNone => 'Pas de commentaire.';

  @override
  String get noteAdd => 'Ajouter un commentaire';

  @override
  String get noteEdit => 'Modifier le commentaire';

  @override
  String get noteEditTitle => 'Commentaire';

  @override
  String get noteHint =>
      'Quelques mots sur ce fichier (200 caractères au plus)';

  @override
  String get noteAudio => 'Commentaire audio';

  @override
  String get noteListen => 'Écouter le commentaire audio';

  @override
  String exportRunning(String name) {
    return 'Téléchargement de $name';
  }

  @override
  String exportRunningMany(String name, int done, int total) {
    return 'Téléchargement de $name : $done sur $total';
  }

  @override
  String exportDone(String name) {
    return '$name est sur l\'ordinateur';
  }

  @override
  String exportFailed(String name) {
    return '$name n\'a pas pu être téléchargé';
  }

  @override
  String exportCancelled(String name) {
    return 'Téléchargement de $name arrêté';
  }

  @override
  String get settingsFiles => 'Fichiers sur cet ordinateur';

  @override
  String get settingsDownloadFolder => 'Dossier des téléchargements';

  @override
  String get settingsKeptFiles => 'Fichiers gardés pour la visionneuse';

  @override
  String settingsKeptFilesSize(String size) {
    return '$size · 1 Go au plus, les plus anciens s\'effacent · se retéléchargent au besoin';
  }

  @override
  String get add => 'Ajouter';

  @override
  String get addFiles => 'Des fichiers…';

  @override
  String get addFolder => 'Un dossier…';

  @override
  String dropHere(String folder) {
    return 'Déposer ici pour ajouter à $folder';
  }

  @override
  String importScanning(int n) {
    return 'Analyse des fichiers… $n';
  }

  @override
  String importChecking(int done, int total) {
    return 'Comparaison avec le coffre… $done / $total';
  }

  @override
  String importPreparing(int done, int total) {
    return 'Préparation des envois… $done / $total';
  }

  @override
  String importTitle(String folder) {
    return 'Ajouter à $folder';
  }

  @override
  String importSend(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers à envoyer',
      one: '1 fichier à envoyer',
    );
    return '$_temp0 · $size';
  }

  @override
  String importLink(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n fichiers déjà dans le coffre, ajoutés à l\'album sans nouvel envoi',
      one: '1 fichier déjà dans le coffre, ajouté à l\'album sans nouvel envoi',
    );
    return '$_temp0';
  }

  @override
  String importAlready(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers déjà dans le coffre, pas renvoyés',
      one: '1 fichier déjà dans le coffre, pas renvoyé',
    );
    return '$_temp0';
  }

  @override
  String importDiverted(int n, String root) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers iront dans $root, le dossier de leur type',
      one: '1 fichier ira dans $root, le dossier de son type',
    );
    return '$_temp0';
  }

  @override
  String importTooLarge(int n, String max) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers dépassent $max et ne partiront pas',
      one: '1 fichier dépasse $max et ne partira pas',
    );
    return '$_temp0';
  }

  @override
  String importIgnored(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers cachés, vides ou raccourcis laissés de côté',
      one: '1 fichier caché, vide ou raccourci laissé de côté',
    );
    return '$_temp0';
  }

  @override
  String importFree(String size) {
    return 'Place libre dans le coffre : $size';
  }

  @override
  String importNoRoom(String size) {
    return 'Pas assez de place : il manque $size. Videz la corbeille ou ajoutez moins de fichiers.';
  }

  @override
  String get importOriginal =>
      'Les fichiers partent en Original, tels qu\'ils sont sur l\'ordinateur. Ils restent sur l\'ordinateur.';

  @override
  String get importNothing => 'Rien à envoyer : tout est déjà dans le coffre.';

  @override
  String get importStart => 'Envoyer';

  @override
  String get importFailed => 'Les fichiers n\'ont pas pu être lus.';

  @override
  String get importBusy => 'Un ajout est déjà en préparation.';

  @override
  String get uploadsTitle => 'Envois vers le coffre';

  @override
  String uploadsRunning(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Envoi de $n fichiers',
      one: 'Envoi d\'1 fichier',
    );
    return '$_temp0';
  }

  @override
  String uploadsDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers ajoutés au coffre',
      one: '1 fichier ajouté au coffre',
    );
    return '$_temp0';
  }

  @override
  String uploadsFailed(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n envois n\'ont pas abouti',
      one: '1 envoi n\'a pas abouti',
    );
    return '$_temp0';
  }

  @override
  String uploadsPaused(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n envois en pause',
      one: '1 envoi en pause',
    );
    return '$_temp0';
  }

  @override
  String get uploadsWaitingNetwork => 'En attente du réseau';

  @override
  String get pauseAll => 'Tout mettre en pause';

  @override
  String get resumeAll => 'Tout reprendre';

  @override
  String get details => 'Détails';

  @override
  String get pause => 'Pause';

  @override
  String get resume => 'Reprendre';

  @override
  String get clearFinished => 'Effacer les terminés';

  @override
  String speed(String size) {
    return '$size/s';
  }

  @override
  String get uploadQueued => 'En attente';

  @override
  String get uploadPaused => 'En pause';

  @override
  String get uploadDone => 'Dans le coffre';

  @override
  String get uploadErrorQuota => 'Plus assez de place dans le coffre';

  @override
  String get uploadErrorChanged =>
      'Le fichier a changé sur l\'ordinateur pendant l\'envoi';

  @override
  String get uploadErrorMissing => 'Le fichier n\'est plus sur l\'ordinateur';

  @override
  String get uploadErrorGeneric => 'L\'envoi n\'a pas abouti';

  @override
  String get change => 'Changer';

  @override
  String get newFolder => 'Nouveau dossier';

  @override
  String get newAlbum => 'Nouvel album';

  @override
  String get folderNameLabel => 'Nom du dossier';

  @override
  String get albumNameLabel => 'Nom de l\'album';

  @override
  String get fileNameLabel => 'Nom du fichier';

  @override
  String get create => 'Créer';

  @override
  String get rename => 'Renommer';

  @override
  String get move => 'Déplacer…';

  @override
  String get moveTitle => 'Déplacer vers';

  @override
  String get moveHere => 'Déplacer ici';

  @override
  String get addToAlbum => 'Ajouter à un album…';

  @override
  String get addToAlbumTitle => 'Ajouter à un album';

  @override
  String get addHere => 'Ajouter ici';

  @override
  String addedToAlbum(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers ajoutés à l\'album, sans copie',
      one: '1 fichier ajouté à l\'album, sans copie',
    );
    return '$_temp0';
  }

  @override
  String get toTrash => 'Mettre à la corbeille';

  @override
  String movedToTrash(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n éléments mis à la corbeille',
      one: '1 élément mis à la corbeille',
    );
    return '$_temp0';
  }

  @override
  String deleteWhich(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Certains de ces fichiers sont aussi ailleurs dans le coffre',
      one: 'Ce fichier est aussi ailleurs dans le coffre',
    );
    return '$_temp0';
  }

  @override
  String deleteHereOnly(String place) {
    return 'Retirer de « $place » seulement';
  }

  @override
  String deleteHereOnlyHint(String other) {
    return 'Il reste dans « $other ». Aucun espace libéré.';
  }

  @override
  String get deleteEverywhere => 'Supprimer partout';

  @override
  String get deleteEverywhereHint =>
      'Il va à la corbeille ; l\'espace est libéré quand elle est vidée.';

  @override
  String selectedCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n éléments sélectionnés',
      one: '1 élément sélectionné',
    );
    return '$_temp0';
  }

  @override
  String get selectAll => 'Tout sélectionner';

  @override
  String get clearSelection => 'Désélectionner';

  @override
  String get folderKeysHint =>
      'Double-clic pour ouvrir · Ctrl ou Maj + clic pour sélectionner · Suppr : corbeille · F2 : renommer · clic droit : menu';

  @override
  String get errorNameTaken => 'Ce nom est déjà pris dans ce dossier.';

  @override
  String get errorWrongFamily =>
      'Ce dossier n\'accepte pas ce type de fichier.';

  @override
  String get errorInvalidMove => 'Un dossier ne se range pas dans lui-même.';

  @override
  String get errorTooDeep => 'Trop de niveaux de dossiers.';

  @override
  String get errorFolderLimit => 'Trop de dossiers dans le coffre.';

  @override
  String get errorInvalidName => 'Ce nom n\'est pas valide.';

  @override
  String get errorRootLocked =>
      'Les dossiers principaux ne se renomment, ne se déplacent ni ne se suppriment.';

  @override
  String get errorNotFound => 'Cet élément n\'existe plus.';

  @override
  String get navTrash => 'Corbeille';

  @override
  String get trashEmptyState => 'La corbeille est vide';

  @override
  String trashHint(int days) {
    return 'Les éléments restent $days jours dans la corbeille, puis sont supprimés définitivement. Ils comptent dans votre espace jusque-là.';
  }

  @override
  String get emptyTrash => 'Vider la corbeille';

  @override
  String get emptyTrashConfirm =>
      'Tout le contenu de la corbeille sera supprimé définitivement. Impossible de revenir en arrière.';

  @override
  String get restore => 'Restaurer';

  @override
  String get restored => 'Restauré';

  @override
  String get deleteForever => 'Supprimer définitivement';

  @override
  String deleteForeverConfirm(String name) {
    return '« $name » sera supprimé définitivement.';
  }

  @override
  String trashPurgeIn(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Supprimé définitivement dans $n jours',
      one: 'Supprimé définitivement demain',
      zero: 'Supprimé définitivement aujourd\'hui',
    );
    return '$_temp0';
  }

  @override
  String trashFrom(String place) {
    return 'Depuis $place';
  }

  @override
  String get freeUp => 'Libérer de l\'espace';

  @override
  String get freeUpIntro =>
      'Les plus gros fichiers du coffre. Ceux que vous choisissez partent de partout, albums compris, pour que leur place soit vraiment libérée.';

  @override
  String get freeUpHint =>
      'Les fichiers mis à la corbeille comptent encore dans votre espace jusqu\'à ce que la corbeille soit vidée.';

  @override
  String freeUpSelected(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers',
      one: '1 fichier',
    );
    return '$_temp0 · $size';
  }

  @override
  String freeUpTrash(String size) {
    return 'La corbeille occupe $size';
  }

  @override
  String get freeUpNothing => 'Aucun fichier dans le coffre';

  @override
  String get navPcBackup => 'Sauvegarde du PC';

  @override
  String get pcBackupIntro =>
      'Chaque dossier choisi est recréé dans Albums avec ses sous-dossiers, et ses fichiers apparaissent aussi dans Photos, Vidéos, Audios ou Documents, sans place en plus. Un fichier supprimé du PC reste dans le coffre ; un fichier supprimé du coffre ne revient pas.';

  @override
  String get pcBackupSwitch => 'Sauvegarder ces dossiers automatiquement';

  @override
  String get pcBackupOpenOnly =>
      'Tant que l\'application tourne, fenêtre ouverte ou icône près de l\'horloge : un passage au démarrage, après chaque changement dans les dossiers, et toutes les 15 minutes. En Original.';

  @override
  String get pcBackupFolders => 'Dossiers sauvegardés';

  @override
  String get pcBackupAddFolder => 'Ajouter un dossier…';

  @override
  String get pcBackupNoFolder =>
      'Aucun dossier choisi. Ajoutez par exemple Images ou Documents.';

  @override
  String get pcBackupRemoveFolder => 'Ne plus sauvegarder ce dossier';

  @override
  String pcBackupRemoveConfirm(String name) {
    return '« $name » ne sera plus sauvegardé. Ce qui est déjà dans le coffre y reste.';
  }

  @override
  String get pcBackupFolderMissing => 'Dossier introuvable sur ce PC';

  @override
  String get pcBackupAlreadyAdded => 'Ce dossier est déjà sauvegardé.';

  @override
  String get pcBackupNoType => 'Choisissez au moins un type de fichier.';

  @override
  String get pcBackupRunNow => 'Sauvegarder maintenant';

  @override
  String get pcBackupListing => 'Lecture des dossiers…';

  @override
  String pcBackupChecking(int done, int total) {
    return 'Comparaison avec le coffre… $done / $total';
  }

  @override
  String pcBackupRemaining(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers à envoyer',
      one: '1 fichier à envoyer',
      zero: 'À jour',
    );
    return '$_temp0';
  }

  @override
  String pcBackupLast(String time) {
    return 'Dernier passage : $time';
  }

  @override
  String get pcBackupNever => 'Pas encore de passage';

  @override
  String get pcBackupOff => 'Sauvegarde arrêtée';

  @override
  String pcBackupQueued(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers envoyés',
      one: '1 fichier envoyé',
      zero: 'rien de nouveau',
    );
    return '$_temp0';
  }

  @override
  String pcBackupAlready(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n déjà dans le coffre',
      one: '1 déjà dans le coffre',
    );
    return '$_temp0';
  }

  @override
  String pcBackupSkipped(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n supprimés du coffre, pas renvoyés',
      one: '1 supprimé du coffre, pas renvoyé',
    );
    return '$_temp0';
  }

  @override
  String pcBackupNoRoom(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers attendent de la place dans le coffre',
      one: '1 fichier attend de la place dans le coffre',
    );
    return '$_temp0';
  }

  @override
  String pcBackupUnreadable(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers illisibles',
      one: '1 fichier illisible',
    );
    return '$_temp0';
  }

  @override
  String pcBackupFailed(String reason) {
    return 'Le dernier passage n\'a pas abouti. $reason';
  }

  @override
  String pcBackupEstimateTitle(String name) {
    return 'Sauvegarder « $name »';
  }

  @override
  String get pcBackupTypes => 'Ce qui part :';

  @override
  String pcBackupEstimate(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fichiers · $size',
      one: '1 fichier · $size',
      zero: 'Aucun fichier de ces types pour l\'instant.',
    );
    return '$_temp0';
  }

  @override
  String get pcBackupEstimateHint =>
      'Ce qui est déjà dans le coffre (sauvegardé depuis le téléphone, par exemple) ne repartira pas : l\'envoi réel peut être plus léger. Les plus récents partent d\'abord ; si la place manque, les plus anciens attendent.';

  @override
  String get pcBackupStart => 'Sauvegarder';

  @override
  String get pcBackupHome => 'Sauvegarde du PC';

  @override
  String updateAvailable(String version) {
    return 'La version $version d\'AlanyaBox Coffre-fort est disponible.';
  }

  @override
  String get updateDownload => 'Télécharger';

  @override
  String get updateLater => 'Plus tard';

  @override
  String get filterWithNote => 'Avec commentaire';

  @override
  String get filterAll => 'Tout';

  @override
  String get folderCamera => 'Appareil photo';

  @override
  String get folderScreenshots => 'Captures d\'écran';

  @override
  String get folderDownloads => 'Images téléchargées';

  @override
  String get pcRemoveTitle => 'Retirer de l\'ordinateur après la sauvegarde';

  @override
  String get pcRemoveHint =>
      'Les photos et vidéos sauvegardées dans le coffre vont dans la corbeille de l\'ordinateur, d\'où vous pouvez les récupérer tant qu\'elle n\'est pas vidée. Si le coffre n\'en a qu\'une version HD ou Compressé (envoyée depuis le téléphone), c\'est cette version, moins nette que l\'original, qui restera. Les documents et les audios restent sur l\'ordinateur. L\'application vous demande votre accord à chaque fois.';

  @override
  String get pcRemoveWhen => 'Quand les retirer';

  @override
  String pcRemoveAfter(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Après $n jours',
      one: 'Après 1 jour',
    );
    return '$_temp0';
  }

  @override
  String get pcRemoveNow => 'Tout de suite';

  @override
  String get pcRemoveConfirmTitle => 'Retirer de l\'ordinateur ?';

  @override
  String get pcRemoveConfirm =>
      'Une fois dans le coffre, et vérifiées auprès du serveur juste avant, les photos et vidéos des dossiers sauvegardés iront dans la corbeille de l\'ordinateur. Si le coffre n\'en garde qu\'une version HD ou Compressé (envoyée depuis le téléphone), c\'est cette version, moins nette que l\'original, qui restera. Vous pourrez récupérer les originaux depuis la corbeille tant que vous ne la videz pas ; le coffre, lui, garde toujours sa copie. L\'application vous demande votre accord à chaque fois.';

  @override
  String get pcRemoveConfirmAction => 'Activer';

  @override
  String pcRemoved(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n photos et vidéos mises à la corbeille de l\'ordinateur',
      one: '1 photo ou vidéo mise à la corbeille de l\'ordinateur',
    );
    return '$_temp0 · $size libérés';
  }

  @override
  String pcRemoveAskBody(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n photos et vidéos des dossiers sauvegardés sont dans le coffre : elles peuvent aller dans la corbeille de l\'ordinateur ($size).',
      one:
          'Une photo ou vidéo des dossiers sauvegardés est dans le coffre : elle peut aller dans la corbeille de l\'ordinateur ($size).',
    );
    return '$_temp0';
  }

  @override
  String pcRemoveAskLighter(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n d\'entre elles n\'ont dans le coffre qu\'une version HD ou Compressé (envoyée depuis le téléphone), moins nette que l\'original.',
      one:
          'L\'une d\'elles n\'a dans le coffre qu\'une version HD ou Compressé (envoyée depuis le téléphone), moins nette que l\'original.',
    );
    return '$_temp0';
  }

  @override
  String get pcRemoveAskTrash =>
      'Vous pourrez les récupérer depuis la corbeille tant que vous ne la videz pas.';

  @override
  String get pcRemoveAskKeep => 'Garder sur l\'ordinateur';

  @override
  String get pcRemoveAskAction => 'Retirer de l\'ordinateur';

  @override
  String pcRemoveDeclined(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n photos et vidéos sauvegardées restent sur l\'ordinateur à votre demande.',
      one:
          '1 photo ou vidéo sauvegardée reste sur l\'ordinateur à votre demande.',
    );
    return '$_temp0';
  }

  @override
  String get pcRemoveDeclinedAction => 'Les proposer de nouveau';

  @override
  String get pcBackupRename => 'Renommer';

  @override
  String get pcBackupNameLabel => 'Nom dans le coffre';

  @override
  String get pcBackupRenameHint =>
      'Le dossier garde ce nom dans le coffre (son album dans Albums, et le dossier d\'origine dans Photos et Vidéos). Le dossier de l\'ordinateur ne change pas, et la sauvegarde continue.';

  @override
  String pcBackupTooLarge(int n, String max) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n fichiers dépassent $max, la limite d\'un fichier du coffre : ils restent sur l\'ordinateur',
      one:
          '1 fichier dépasse $max, la limite d\'un fichier du coffre : il reste sur l\'ordinateur',
    );
    return '$_temp0';
  }

  @override
  String get trayOpen => 'Ouvrir AlanyaBox Coffre-fort';

  @override
  String get trayBackupNow => 'Sauvegarder maintenant';

  @override
  String get trayQuit => 'Quitter';

  @override
  String get settingsKeepRunning =>
      'Continuer près de l\'horloge quand la fenêtre est fermée';

  @override
  String get settingsKeepRunningHint =>
      'La sauvegarde du PC et les envois continuent. Pour quitter vraiment : icône AlanyaBox près de l\'horloge › Quitter.';

  @override
  String get settingsAutostart => 'Lancer au démarrage de l\'ordinateur';

  @override
  String get settingsAutostartHint =>
      'AlanyaBox Coffre-fort s\'ouvre caché près de l\'horloge à l\'ouverture de votre session : la sauvegarde du PC tourne sans y penser.';

  @override
  String get settingsTrayUnavailable =>
      'L\'icône près de l\'horloge n\'est pas disponible sur ce système : fermer la fenêtre quitte l\'application.';

  @override
  String get cancelAll => 'Tout annuler';

  @override
  String cancelAllConfirm(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Annuler les $n envois en cours ?',
      one: 'Annuler l\'envoi en cours ?',
    );
    return '$_temp0 Ce qui est déjà parti sera perdu.';
  }

  @override
  String get cancelAllKeep => 'Continuer les envois';

  @override
  String get cancelBackupNote =>
      'Ceux de la sauvegarde du PC ne repartiront pas d\'eux-mêmes ; « Les renvoyer », dans Sauvegarde du PC, les relancera.';

  @override
  String pcBackupCancelled(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n fichiers de la sauvegarde annulés : ils ne repartent pas d\'eux-mêmes.',
      one: '1 fichier de la sauvegarde annulé : il ne repart pas de lui-même.',
    );
    return '$_temp0';
  }

  @override
  String get pcBackupResend => 'Les renvoyer';

  @override
  String get pinLockedTitle => 'Coffre verrouillé';

  @override
  String get pinLockedSubtitle => 'Saisissez votre code PIN à 6 chiffres.';

  @override
  String get pinWrong => 'Code incorrect.';

  @override
  String pinWait(String time) {
    return 'Trop d\'essais. Réessayez à $time.';
  }

  @override
  String get pinEmailOnly =>
      'Trop d\'essais. Sur votre téléphone, touchez « Code PIN oublié ? » pour recevoir un code par e-mail.';

  @override
  String get pinSixDigits => 'Le code PIN fait 6 chiffres.';

  @override
  String get pinError => 'Impossible de vérifier le code. Réessayez.';

  @override
  String get pinForgotOnPhone =>
      'Code oublié ? Ouvrez le coffre sur votre téléphone et touchez « Code PIN oublié ? ». Plus accès à votre e-mail : contactez l\'administrateur.';

  @override
  String get pinRemovedNotice =>
      'Le code PIN de votre coffre a été retiré. Si vous ne l\'avez pas demandé, contactez le support.';

  @override
  String get pinRemovedOk => 'J\'ai compris';

  @override
  String get transfersTitle => 'Transferts';

  @override
  String get transfersUploads => 'Envois';

  @override
  String get transfersDownloads => 'Téléchargements';

  @override
  String get transfersInProgress => 'En cours';

  @override
  String get transfersFinished => 'Terminés';

  @override
  String get transfersNoUploads => 'Aucun envoi en cours.';

  @override
  String get transfersNoDownloads =>
      'Rien n\'est en cours d\'enregistrement sur l\'ordinateur.';

  @override
  String get navUsage => 'Ma consommation';

  @override
  String planPlus(String size) {
    return 'AlanyaBox Plus · $size';
  }

  @override
  String planFree(String size) {
    return 'Gratuit · $size';
  }

  @override
  String get spaceTitle => 'Espace du coffre';

  @override
  String spaceOutOf(String total) {
    return 'sur $total';
  }

  @override
  String get compressionTitle => 'Ce que la compression C8x vous fait gagner';

  @override
  String get compressionIntro =>
      'Quand vous ajoutez des photos et des vidéos en HD ou en Compressé, la compression C8x les allège : elles prennent moins de place dans votre coffre.';

  @override
  String get compressionIfOriginal => 'Si tout était en qualité originale';

  @override
  String get compressionActual => 'Ce que vos fichiers occupent';

  @override
  String compressionRoomFor(String free) {
    return 'Dans vos $free libres, il reste de la place pour environ';
  }

  @override
  String compressionRoomValue(String size) {
    return '$size de photos et vidéos en qualité originale';
  }

  @override
  String get compressionNote =>
      'C\'est une estimation, calculée d\'après les photos et vidéos que vous avez déjà compressées. Les documents ne sont jamais compressés.';

  @override
  String compressionTimes(int n) {
    return '$n fois moins lourd grâce à la compression C8x';
  }

  @override
  String compressionPercent(int p) {
    return '$p % plus léger grâce à la compression C8x';
  }

  @override
  String get gotIt => 'J\'ai compris';

  @override
  String get downloadsMonthTitle => 'Téléchargements du mois';

  @override
  String downloadsMonthDetail(String used, String total, String date) {
    return '$used sur $total · se réinitialise le $date';
  }

  @override
  String downloadsMonthNoLimit(String used) {
    return '$used ce mois-ci · sans limite';
  }

  @override
  String get pcBackupOffHint =>
      'Désactivée : copiez des dossiers de l\'ordinateur dans le coffre, au fur et à mesure.';

  @override
  String get usageSubtitle => 'Ce que vous téléchargez depuis le coffre';

  @override
  String get subscriptionTitle => 'Mon abonnement';

  @override
  String get subscriptionSubtitle =>
      'Votre offre et toutes les offres du coffre';

  @override
  String get subscriptionYourPlan => 'Votre offre';

  @override
  String get subscriptionFreeName => 'Découverte';

  @override
  String get subscriptionFreePrice => 'Gratuit';

  @override
  String get subscriptionTeamName => 'Équipe AlanyaBox';

  @override
  String subscriptionSpace(String size) {
    return '$size d\'espace';
  }

  @override
  String subscriptionMaxFile(String size) {
    return 'Fichiers jusqu\'à $size';
  }

  @override
  String subscriptionMonthly(String size) {
    return 'Jusqu\'à $size téléchargés par mois';
  }

  @override
  String subscriptionValidUntil(String date) {
    return 'Valable jusqu\'au $date';
  }

  @override
  String subscriptionRenews(String date) {
    return 'Renouvelé le $date';
  }

  @override
  String subscriptionEndsIn(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Se termine dans $days jours',
      one: 'Se termine demain',
      zero: 'Se termine aujourd\'hui',
    );
    return '$_temp0';
  }

  @override
  String subscriptionAfterEnd(String size) {
    return 'Après cette date, votre espace repasse à $size.';
  }

  @override
  String subscriptionEndsSoonTitle(String plan, String when) {
    return '$plan : $when';
  }

  @override
  String get subscriptionAllPlans => 'Toutes les offres';

  @override
  String subscriptionOffer(String space, String file) {
    return '$space · fichiers jusqu\'à $file';
  }

  @override
  String get subscriptionRecommended => 'Recommandé';

  @override
  String get subscriptionPayment =>
      'L\'abonnement est annuel. Vous pouvez le souscrire sur notre site web : alanyabox.com';

  @override
  String get subscriptionC8x => 'Stockage C8x';

  @override
  String get subscriptionC8xExplain =>
      'Le stockage C8x est le volume estimé de photos et de vidéos que vous pouvez confier à AlanyaBox : la compression C8x divise leur taille par 8 en moyenne.';

  @override
  String get subscriptionFreeMonths => 'Gratuit 3 mois';

  @override
  String get usageThisMonth => 'Ce mois-ci, vous avez téléchargé';

  @override
  String get usageNoLimit => 'sans limite';

  @override
  String usageOfAllowed(String total) {
    return 'sur les $total permis';
  }

  @override
  String usageReached(String date) {
    return 'Limite atteinte : les fichiers reçus pourront de nouveau être téléchargés le $date. Vos propres fichiers restent disponibles.';
  }

  @override
  String usageLeft(String size, String date) {
    return 'Il vous reste $size jusqu\'au $date.';
  }

  @override
  String usageWhere(String size) {
    return 'D\'où viennent ces $size ?';
  }

  @override
  String get usageOwnTitle => 'Vos propres fichiers';

  @override
  String get usageOwnHint =>
      'Photos, vidéos et documents ouverts depuis votre coffre';

  @override
  String get usageSharedTitle => 'Ce qu\'on vous a partagé';

  @override
  String get usageSharedHint =>
      'Fichiers reçus dans vos discussions, et ceux que vous avez gardés';

  @override
  String get usageNotCounted => 'Ce qui ne compte pas';

  @override
  String get usageUploadsTitle => 'Ajouter des fichiers au coffre';

  @override
  String usageUploadsHint(String size) {
    return 'Vous avez ajouté $size ce mois-ci : les ajouts ne comptent jamais dans cette limite.';
  }

  @override
  String get usageOthersTitle => 'Vos partages ouverts par vos contacts';

  @override
  String usageOthersHint(String size) {
    return 'Ils ont téléchargé $size de ce que vous avez partagé : cela compte pour eux, pas pour vous.';
  }

  @override
  String get usageHowTitle => 'Comment ça marche ?';

  @override
  String usageRuleLimit(int factor, String limit, String quota) {
    return 'Chaque mois, vous pouvez télécharger jusqu\'à $factor fois l\'espace de votre coffre ($limit pour $quota).';
  }

  @override
  String get usageRuleReset =>
      'Le compteur se réinitialise le 1er de chaque mois.';

  @override
  String get usageRuleResume =>
      'Rouvrir le même fichier dans les 2 heures ne compte qu\'une fois.';

  @override
  String get usageRuleOwn =>
      'Si la limite est atteinte, vos propres fichiers restent toujours disponibles.';

  @override
  String get settingsMyPlan => 'Mon offre';

  @override
  String get settingsPlanFree => 'Gratuit';

  @override
  String settingsPlanFreeHint(String size) {
    return 'Votre espace : $size. AlanyaBox Plus en donne davantage.';
  }

  @override
  String settingsUsageHint(String used, String total) {
    return 'Téléchargé ce mois-ci : $used sur $total';
  }

  @override
  String get settingsSecurity => 'Sécurité';

  @override
  String get settingsPin => 'Code PIN';

  @override
  String get settingsPinHint =>
      'Demandé pour ouvrir le coffre. Il se choisit et se change sur votre téléphone.';

  @override
  String get settingsPinOn => 'Activé';

  @override
  String get settingsPinOff => 'Désactivé';

  @override
  String get settingsThisComputer => 'Sur cet ordinateur';

  @override
  String get settingsVersionTitle => 'Version';

  @override
  String pinDigitsEntered(int count) {
    return '$count chiffres saisis sur 6';
  }

  @override
  String get pinErase => 'Effacer';

  @override
  String get rootReceived => 'Reçus';

  @override
  String get receivedPending => 'Pas encore gardés';

  @override
  String get receivedPendingHint =>
      'Écoutez ou regardez avant de garder. Tant que ce n\'est pas gardé, l\'expéditeur peut le retirer.';

  @override
  String get receivedPendingEmpty => 'Aucun envoi en attente';

  @override
  String get receivedKept => 'Gardés dans mon coffre';

  @override
  String get receivedKeptHint =>
      'Ce que vous gardez est à vous, même si l\'expéditeur retire son envoi. Rangez-le où vous voulez.';

  @override
  String get receivedKeptEmpty => 'Rien de gardé pour l\'instant';

  @override
  String get receivedShowAll => 'Tout afficher';

  @override
  String get receivedShowMore => 'Afficher la suite';

  @override
  String receivedFromOn(String name, String date) {
    return 'Reçu de $name, le $date';
  }

  @override
  String get receivedUnknown => 'votre contact';

  @override
  String get receivedUnavailable => 'Plus disponible';

  @override
  String get receivedOnPhone =>
      'À ouvrir sur votre téléphone : l\'expéditeur ne permet pas de l\'enregistrer.';

  @override
  String get receivedNoSave =>
      'L\'expéditeur ne permet pas de garder cet envoi.';

  @override
  String get listen => 'Écouter';

  @override
  String get view => 'Voir';

  @override
  String get keep => 'Garder';

  @override
  String playlistsCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n listes',
      one: '1 liste',
    );
    return '$_temp0';
  }

  @override
  String foldersCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n dossiers',
      one: '1 dossier',
    );
    return '$_temp0';
  }

  @override
  String songsCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n morceaux',
      one: '1 morceau',
      zero: 'Aucun morceau',
    );
    return '$_temp0';
  }

  @override
  String get keepTitle => 'Garder dans mon coffre';

  @override
  String keepYours(String name) {
    return 'Ce que vous gardez est à vous, même si $name retire son envoi.';
  }

  @override
  String get keepDirect => 'Directement dans le dossier';

  @override
  String get keepAlready => 'Déjà dans votre coffre';

  @override
  String keepToAdd(String size, String free) {
    return '$size à ajouter · $free libres';
  }

  @override
  String keepFiles(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Garder $n fichiers',
      one: 'Garder 1 fichier',
      zero: 'Garder',
    );
    return '$_temp0';
  }

  @override
  String keepSongs(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Garder $n morceaux',
      one: 'Garder 1 morceau',
      zero: 'Garder',
    );
    return '$_temp0';
  }

  @override
  String keepMissing(String size) {
    return 'Il manque $size';
  }

  @override
  String get keepMissingHint =>
      'Libérez de l\'espace, ou décochez ce dont vous n\'avez pas besoin. Vous pouvez toujours ouvrir cet envoi sans le garder.';

  @override
  String keptIn(String name, String place) {
    return '« $name » est dans $place';
  }

  @override
  String get showFiles => 'Afficher les fichiers';

  @override
  String get hideFiles => 'Masquer les fichiers';

  @override
  String movedTo(String place) {
    return 'Rangé dans $place';
  }

  @override
  String get moveUndo => 'Annuler';

  @override
  String get moveUndone => 'Remis à sa place';

  @override
  String movedPartly(String place, int done, int total) {
    return 'Déjà déplacés vers $place : $done sur $total.';
  }

  @override
  String get moveAdvised => 'Conseillé';

  @override
  String get moveNotSuitable => 'Ne convient pas';

  @override
  String moveOnly(String root) {
    String _temp0 = intl.Intl.selectLogic(root, {
      'photos': 'Des photos seulement',
      'videos': 'Des vidéos seulement',
      'documents': 'Des documents seulement',
      'other': 'Des audios seulement',
    });
    return '$_temp0';
  }

  @override
  String get moveKeepsOrder =>
      'Les sous-dossiers et leur ordre sont conservés. Vous pourrez annuler juste après.';

  @override
  String get queueTitle => 'File d\'attente';

  @override
  String get queueNext => 'Lire ensuite';

  @override
  String get queueAdd => 'Ajouter à la file';

  @override
  String queueNextDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ces $count morceaux suivront',
      one: 'Ce morceau suivra',
    );
    return '$_temp0';
  }

  @override
  String queueAddDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count morceaux ajoutés à la file',
      one: '1 morceau ajouté à la file',
    );
    return '$_temp0';
  }

  @override
  String queueCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'À suivre · $count morceaux',
      one: 'À suivre · 1 morceau',
    );
    return '$_temp0';
  }

  @override
  String get queueEmpty => 'Rien à suivre pour l\'instant.';

  @override
  String get queueRemove => 'Retirer de la file';

  @override
  String get queueReorder => 'Glisser pour changer l\'ordre';

  @override
  String get sleepTitle => 'Arrêter la musique plus tard';

  @override
  String sleepMinutes(int count) {
    return 'Dans $count min';
  }

  @override
  String get sleepHour => 'Dans 1 heure';

  @override
  String get sleepTrackEnd => 'À la fin du morceau';

  @override
  String get sleepOff => 'Ne pas arrêter';

  @override
  String sleepOnAt(String time) {
    return 'La musique s\'arrêtera à $time';
  }

  @override
  String get sleepOnTrackEnd => 'La musique s\'arrêtera à la fin du morceau';
}
