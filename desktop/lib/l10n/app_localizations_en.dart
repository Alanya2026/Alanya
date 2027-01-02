// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'AlanyaBox SafeBox';

  @override
  String get safeboxName => 'SafeBox';

  @override
  String get navHome => 'Home';

  @override
  String get navSettings => 'Settings';

  @override
  String get rootPhotos => 'Photos';

  @override
  String get rootVideos => 'Videos';

  @override
  String get rootAudios => 'Audio';

  @override
  String get rootDocuments => 'Documents';

  @override
  String get readOnlyTitle => 'Your SafeBox is read-only';

  @override
  String get readOnlyBody =>
      'You can still view, download, organise and delete your files. Adding new ones requires a subscription.';

  @override
  String get readOnlyBackup => 'Backup paused: your SafeBox is read-only.';

  @override
  String get readOnlyError =>
      'Read-only SafeBox: a subscription is needed to add files.';

  @override
  String get overQuotaTitle => 'Your SafeBox is over your space';

  @override
  String get overQuotaBody =>
      'You can still view, download and delete your files, but not add any.';

  @override
  String overQuotaPurge(String date) {
    return 'What is over will be deleted on $date, newest files first. Free up space or choose a plan before then.';
  }

  @override
  String get rootMusic => 'Music';

  @override
  String get musicPlayAll => 'Play all';

  @override
  String get musicShuffle => 'Shuffle';

  @override
  String get musicHint =>
      'Put your songs here: they play one after another. Each folder plays as its own playlist.';

  @override
  String get musicAddSongs => 'Add songs';

  @override
  String get musicNoSongs => 'No songs here yet.';

  @override
  String get musicPlay => 'Play';

  @override
  String get musicPause => 'Pause';

  @override
  String get musicNext => 'Next song';

  @override
  String get musicPrevious => 'Previous song';

  @override
  String get musicRepeat => 'Repeat the list';

  @override
  String get musicStop => 'Stop playback';

  @override
  String get musicPreparing => 'Getting the song ready…';

  @override
  String get musicError => 'This song can\'t be played.';

  @override
  String musicPreparingPercent(int percent) {
    return 'Getting the song ready… $percent%';
  }

  @override
  String get musicErrorNetwork => 'Connection lost. Press Play to try again.';

  @override
  String get musicErrorLimit => 'Download limit reached. Try again later.';

  @override
  String get musicErrorOther =>
      'Can\'t play right now. Press Play to try again.';

  @override
  String musicSkipped(String name) {
    return '“$name” couldn\'t be played';
  }

  @override
  String get musicVolume => 'Volume';

  @override
  String get musicMute => 'Mute';

  @override
  String get musicUnmute => 'Unmute';

  @override
  String get musicPosition => 'Position in the song';

  @override
  String get rootAlbums => 'Albums';

  @override
  String get rootShare => 'Share';

  @override
  String get back => 'Back';

  @override
  String get refresh => 'Refresh';

  @override
  String get retry => 'Try again';

  @override
  String get cancel => 'Cancel';

  @override
  String get errorNetwork =>
      'Can\'t reach the server. Check your Internet connection and try again.';

  @override
  String get errorGeneric => 'Something went wrong. Try again in a moment.';

  @override
  String bytesB(int n) {
    return '$n B';
  }

  @override
  String bytesKB(String n) {
    return '$n KB';
  }

  @override
  String bytesMB(String n) {
    return '$n MB';
  }

  @override
  String bytesGB(String n) {
    return '$n GB';
  }

  @override
  String bytesTB(String n) {
    return '$n TB';
  }

  @override
  String spaceUsedOf(String used, String total) {
    return '$used of $total';
  }

  @override
  String spaceFree(String free) {
    return '$free free';
  }

  @override
  String spaceTrash(String size) {
    return 'Trash · $size';
  }

  @override
  String fileCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files',
      one: '1 file',
      zero: 'No files',
    );
    return '$_temp0';
  }

  @override
  String get homeFolders => 'Your folders';

  @override
  String get homeRecentAlbums => 'Recent albums';

  @override
  String get folderEmpty => 'Empty';

  @override
  String get folderEmptyHint => 'Add files with “Add”, or drop them here.';

  @override
  String get dateToday => 'Today';

  @override
  String get dateYesterday => 'Yesterday';

  @override
  String get dateUnknown => 'Unknown date';

  @override
  String get loginTitle => 'Connect your SafeBox to this computer';

  @override
  String get loginStep1 => 'Open AlanyaBox on your phone.';

  @override
  String get loginStep2 => 'Go to Account & security › Link a new device.';

  @override
  String get loginStep3 => 'Scan this code, then confirm on your phone.';

  @override
  String get loginSharedComputer =>
      'On a shared computer, sign out when you leave (Settings › Sign out). You can also remove this computer remotely from \"Connected devices\" on your phone.';

  @override
  String get loginEndedRemotely =>
      'This computer was signed out. Scan the code again to use it.';

  @override
  String get loginQrLabel => 'Sign-in QR code';

  @override
  String get loginQrHint => 'The code changes every 90 seconds.';

  @override
  String get loginScannedTitle => 'Code scanned';

  @override
  String get loginScannedText => 'Confirm the sign-in on your phone.';

  @override
  String get loginDeniedTitle => 'Sign-in refused';

  @override
  String get loginDeniedText => 'The sign-in was refused on the phone.';

  @override
  String get loginExpiredTitle => 'Code expired';

  @override
  String get loginExpiredText => 'Show a new code to sign in.';

  @override
  String get loginNewCode => 'New code';

  @override
  String get settingsAccount => 'Account';

  @override
  String get settingsApp => 'App';

  @override
  String get settingsComputerHint =>
      'Shown in \"Connected devices\" on your phone';

  @override
  String settingsConnectedOn(String date) {
    return 'Signed in on $date · shown in \"Connected devices\" on your phone';
  }

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsLanguageSystem => 'System default';

  @override
  String settingsVersion(String version) {
    return 'AlanyaBox SafeBox $version';
  }

  @override
  String get logout => 'Sign out';

  @override
  String get logoutTitle => 'Sign out of this computer';

  @override
  String get logoutText =>
      'Erases everything the app keeps on this computer. Your files stay in your SafeBox.';

  @override
  String get logoutConfirmTitle => 'Sign out?';

  @override
  String get logoutConfirmText =>
      'The app erases what it keeps on this computer. Your files stay in your SafeBox; to come back, you\'ll scan the code again with your phone.';

  @override
  String get close => 'Close';

  @override
  String get save => 'Save';

  @override
  String get open => 'Open';

  @override
  String get empty => 'Empty';

  @override
  String get previous => 'Previous';

  @override
  String get next => 'Next';

  @override
  String get download => 'Download';

  @override
  String get downloadFolder => 'Download folder';

  @override
  String downloadSaved(String path) {
    return 'Saved: $path';
  }

  @override
  String get downloadFailed => 'The download didn\'t finish. Try again.';

  @override
  String get showInFolder => 'Show in folder';

  @override
  String get openWith => 'Open with…';

  @override
  String get openFailed => 'No app on this computer can open this file.';

  @override
  String viewerPosition(int index, int total) {
    return '$index of $total';
  }

  @override
  String get viewerKeys =>
      '← → to move between files · scroll to zoom · Esc to close';

  @override
  String get viewerCannotShow => 'This computer can\'t show this photo here.';

  @override
  String get viewerVideoHint => 'The video opens in the computer\'s player.';

  @override
  String get viewerAudioHint => 'The audio opens in the computer\'s player.';

  @override
  String get viewerDocumentHint =>
      'The document opens with the computer\'s app.';

  @override
  String get viewerPlay => 'Play';

  @override
  String get fileLost =>
      'This file can\'t be found at the host: it can no longer be opened.';

  @override
  String get noteNone => 'No comment.';

  @override
  String get noteAdd => 'Add a comment';

  @override
  String get noteEdit => 'Edit comment';

  @override
  String get noteEditTitle => 'Comment';

  @override
  String get noteHint => 'A few words about this file (up to 200 characters)';

  @override
  String get noteAudio => 'Audio comment';

  @override
  String get noteListen => 'Listen to the audio comment';

  @override
  String exportRunning(String name) {
    return 'Downloading $name';
  }

  @override
  String exportRunningMany(String name, int done, int total) {
    return 'Downloading $name: $done of $total';
  }

  @override
  String exportDone(String name) {
    return '$name is on this computer';
  }

  @override
  String exportFailed(String name) {
    return '$name couldn\'t be downloaded';
  }

  @override
  String exportCancelled(String name) {
    return 'Download of $name stopped';
  }

  @override
  String get settingsFiles => 'Files on this computer';

  @override
  String get settingsDownloadFolder => 'Download folder';

  @override
  String get settingsKeptFiles => 'Files kept for the viewer';

  @override
  String settingsKeptFilesSize(String size) {
    return '$size · 1 GB at most, the oldest are removed · downloaded again when needed';
  }

  @override
  String get add => 'Add';

  @override
  String get addFiles => 'Files…';

  @override
  String get addFolder => 'A folder…';

  @override
  String dropHere(String folder) {
    return 'Drop here to add to $folder';
  }

  @override
  String importScanning(int n) {
    return 'Looking at the files… $n';
  }

  @override
  String importChecking(int done, int total) {
    return 'Comparing with your SafeBox… $done / $total';
  }

  @override
  String importPreparing(int done, int total) {
    return 'Preparing uploads… $done / $total';
  }

  @override
  String importTitle(String folder) {
    return 'Add to $folder';
  }

  @override
  String importSend(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files to upload',
      one: '1 file to upload',
    );
    return '$_temp0 · $size';
  }

  @override
  String importLink(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n files already in your SafeBox, added to the album without uploading them again',
      one:
          '1 file already in your SafeBox, added to the album without uploading it again',
    );
    return '$_temp0';
  }

  @override
  String importAlready(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files already in your SafeBox, not uploaded again',
      one: '1 file already in your SafeBox, not uploaded again',
    );
    return '$_temp0';
  }

  @override
  String importDiverted(int n, String root) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files will go to $root, the folder for their type',
      one: '1 file will go to $root, the folder for its type',
    );
    return '$_temp0';
  }

  @override
  String importTooLarge(int n, String max) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files are over $max and won\'t be uploaded',
      one: '1 file is over $max and won\'t be uploaded',
    );
    return '$_temp0';
  }

  @override
  String importIgnored(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n hidden, empty or shortcut files left out',
      one: '1 hidden, empty or shortcut file left out',
    );
    return '$_temp0';
  }

  @override
  String importFree(String size) {
    return 'Free space in your SafeBox: $size';
  }

  @override
  String importNoRoom(String size) {
    return 'Not enough space: $size short. Empty the trash or add fewer files.';
  }

  @override
  String get importOriginal =>
      'Files are uploaded in Original quality, exactly as they are on the computer. They stay on the computer.';

  @override
  String get importNothing =>
      'Nothing to upload: everything is already in your SafeBox.';

  @override
  String get importStart => 'Upload';

  @override
  String get importFailed => 'The files couldn\'t be read.';

  @override
  String get importBusy => 'Files are already being prepared.';

  @override
  String get uploadsTitle => 'Uploads to your SafeBox';

  @override
  String uploadsRunning(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Uploading $n files',
      one: 'Uploading 1 file',
    );
    return '$_temp0';
  }

  @override
  String uploadsDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files added to your SafeBox',
      one: '1 file added to your SafeBox',
    );
    return '$_temp0';
  }

  @override
  String uploadsFailed(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n uploads didn\'t finish',
      one: '1 upload didn\'t finish',
    );
    return '$_temp0';
  }

  @override
  String uploadsPaused(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n uploads paused',
      one: '1 upload paused',
    );
    return '$_temp0';
  }

  @override
  String get uploadsWaitingNetwork => 'Waiting for the network';

  @override
  String get pauseAll => 'Pause all';

  @override
  String get resumeAll => 'Resume all';

  @override
  String get details => 'Details';

  @override
  String get pause => 'Pause';

  @override
  String get resume => 'Resume';

  @override
  String get clearFinished => 'Clear finished';

  @override
  String speed(String size) {
    return '$size/s';
  }

  @override
  String get uploadQueued => 'Waiting';

  @override
  String get uploadPaused => 'Paused';

  @override
  String get uploadDone => 'In your SafeBox';

  @override
  String get uploadErrorQuota => 'Not enough space in your SafeBox';

  @override
  String get uploadErrorChanged =>
      'The file changed on the computer during the upload';

  @override
  String get uploadErrorMissing => 'The file is no longer on the computer';

  @override
  String get uploadErrorGeneric => 'The upload didn\'t finish';

  @override
  String get change => 'Change';

  @override
  String get newFolder => 'New folder';

  @override
  String get newAlbum => 'New album';

  @override
  String get folderNameLabel => 'Folder name';

  @override
  String get albumNameLabel => 'Album name';

  @override
  String get fileNameLabel => 'File name';

  @override
  String get create => 'Create';

  @override
  String get rename => 'Rename';

  @override
  String get move => 'Move…';

  @override
  String get moveTitle => 'Move to';

  @override
  String get moveHere => 'Move here';

  @override
  String get addToAlbum => 'Add to an album…';

  @override
  String get addToAlbumTitle => 'Add to an album';

  @override
  String get addHere => 'Add here';

  @override
  String addedToAlbum(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files added to the album, without a copy',
      one: '1 file added to the album, without a copy',
    );
    return '$_temp0';
  }

  @override
  String get toTrash => 'Move to trash';

  @override
  String movedToTrash(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n items moved to the trash',
      one: '1 item moved to the trash',
    );
    return '$_temp0';
  }

  @override
  String deleteWhich(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Some of these files are also somewhere else in your SafeBox',
      one: 'This file is also somewhere else in your SafeBox',
    );
    return '$_temp0';
  }

  @override
  String deleteHereOnly(String place) {
    return 'Remove from “$place” only';
  }

  @override
  String deleteHereOnlyHint(String other) {
    return 'It stays in “$other”. No space is freed.';
  }

  @override
  String get deleteEverywhere => 'Delete everywhere';

  @override
  String get deleteEverywhereHint =>
      'It goes to the trash; the space is freed when the trash is emptied.';

  @override
  String selectedCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n items selected',
      one: '1 item selected',
    );
    return '$_temp0';
  }

  @override
  String get selectAll => 'Select all';

  @override
  String get clearSelection => 'Clear selection';

  @override
  String get folderKeysHint =>
      'Double-click to open · Ctrl or Shift + click to select · Delete: trash · F2: rename · right-click: menu';

  @override
  String get errorNameTaken => 'This name is already used in this folder.';

  @override
  String get errorWrongFamily =>
      'This folder doesn\'t accept this type of file.';

  @override
  String get errorInvalidMove => 'A folder can\'t go inside itself.';

  @override
  String get errorTooDeep => 'Too many folder levels.';

  @override
  String get errorFolderLimit => 'Too many folders in your SafeBox.';

  @override
  String get errorInvalidName => 'This name isn\'t valid.';

  @override
  String get errorRootLocked =>
      'Main folders can\'t be renamed, moved or deleted.';

  @override
  String get errorNotFound => 'This item no longer exists.';

  @override
  String get navTrash => 'Trash';

  @override
  String get trashEmptyState => 'The trash is empty';

  @override
  String trashHint(int days) {
    return 'Items stay in the trash for $days days, then are deleted for good. They count towards your space until then.';
  }

  @override
  String get emptyTrash => 'Empty the trash';

  @override
  String get emptyTrashConfirm =>
      'Everything in the trash will be deleted for good. This can\'t be undone.';

  @override
  String get restore => 'Restore';

  @override
  String get restored => 'Restored';

  @override
  String get deleteForever => 'Delete for good';

  @override
  String deleteForeverConfirm(String name) {
    return '“$name” will be deleted for good.';
  }

  @override
  String trashPurgeIn(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Deleted for good in $n days',
      one: 'Deleted for good tomorrow',
      zero: 'Deleted for good today',
    );
    return '$_temp0';
  }

  @override
  String trashFrom(String place) {
    return 'From $place';
  }

  @override
  String get freeUp => 'Free up space';

  @override
  String get freeUpIntro =>
      'The largest files in your SafeBox. The ones you choose are removed everywhere, albums included, so their space is really freed.';

  @override
  String get freeUpHint =>
      'Files in the trash still count towards your space until the trash is emptied.';

  @override
  String freeUpSelected(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files',
      one: '1 file',
    );
    return '$_temp0 · $size';
  }

  @override
  String freeUpTrash(String size) {
    return 'The trash takes up $size';
  }

  @override
  String get freeUpNothing => 'No files in your SafeBox';

  @override
  String get navPcBackup => 'PC backup';

  @override
  String get pcBackupIntro =>
      'Each chosen folder is recreated in Albums with its subfolders, and its files also show up in Photos, Videos, Audio or Documents, using no extra space. A file deleted from the PC stays in your SafeBox; a file deleted from your SafeBox doesn\'t come back.';

  @override
  String get pcBackupSwitch => 'Back up these folders automatically';

  @override
  String get pcBackupOpenOnly =>
      'While the app is running, window open or icon near the clock: a pass at startup, after each change in the folders, and every 15 minutes. In Original quality.';

  @override
  String get pcBackupFolders => 'Backed-up folders';

  @override
  String get pcBackupAddFolder => 'Add a folder…';

  @override
  String get pcBackupNoFolder =>
      'No folder chosen yet. Add Pictures or Documents, for example.';

  @override
  String get pcBackupRemoveFolder => 'Stop backing up this folder';

  @override
  String pcBackupRemoveConfirm(String name) {
    return '“$name” will no longer be backed up. What\'s already in your SafeBox stays there.';
  }

  @override
  String get pcBackupFolderMissing => 'Folder not found on this PC';

  @override
  String get pcBackupAlreadyAdded => 'This folder is already backed up.';

  @override
  String get pcBackupNoType => 'Choose at least one type of file.';

  @override
  String get pcBackupRunNow => 'Back up now';

  @override
  String get pcBackupListing => 'Reading the folders…';

  @override
  String pcBackupChecking(int done, int total) {
    return 'Comparing with your SafeBox… $done / $total';
  }

  @override
  String pcBackupRemaining(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files to upload',
      one: '1 file to upload',
      zero: 'Up to date',
    );
    return '$_temp0';
  }

  @override
  String pcBackupLast(String time) {
    return 'Last pass: $time';
  }

  @override
  String get pcBackupNever => 'No pass yet';

  @override
  String get pcBackupOff => 'Backup is off';

  @override
  String pcBackupQueued(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files uploaded',
      one: '1 file uploaded',
      zero: 'nothing new',
    );
    return '$_temp0';
  }

  @override
  String pcBackupAlready(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n already in your SafeBox',
      one: '1 already in your SafeBox',
    );
    return '$_temp0';
  }

  @override
  String pcBackupSkipped(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n deleted from your SafeBox, not uploaded again',
      one: '1 deleted from your SafeBox, not uploaded again',
    );
    return '$_temp0';
  }

  @override
  String pcBackupNoRoom(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files are waiting for space in your SafeBox',
      one: '1 file is waiting for space in your SafeBox',
    );
    return '$_temp0';
  }

  @override
  String pcBackupUnreadable(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n unreadable files',
      one: '1 unreadable file',
    );
    return '$_temp0';
  }

  @override
  String pcBackupFailed(String reason) {
    return 'The last pass didn\'t finish. $reason';
  }

  @override
  String pcBackupEstimateTitle(String name) {
    return 'Back up “$name”';
  }

  @override
  String get pcBackupTypes => 'What\'s backed up:';

  @override
  String pcBackupEstimate(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files · $size',
      one: '1 file · $size',
      zero: 'No files of these types yet.',
    );
    return '$_temp0';
  }

  @override
  String get pcBackupEstimateHint =>
      'What\'s already in your SafeBox (backed up from your phone, for example) won\'t be uploaded again, so the real upload may be smaller. The newest files go first; if space runs out, the oldest wait.';

  @override
  String get pcBackupStart => 'Back up';

  @override
  String get pcBackupHome => 'PC backup';

  @override
  String updateAvailable(String version) {
    return 'Version $version of AlanyaBox SafeBox is available.';
  }

  @override
  String get updateDownload => 'Download';

  @override
  String get updateLater => 'Later';

  @override
  String get filterWithNote => 'With a comment';

  @override
  String get filterAll => 'All';

  @override
  String get folderCamera => 'Camera';

  @override
  String get folderScreenshots => 'Screenshots';

  @override
  String get folderDownloads => 'Downloaded images';

  @override
  String get pcRemoveTitle => 'Remove from the computer after backup';

  @override
  String get pcRemoveHint =>
      'Photos and videos backed up in your SafeBox go to the computer\'s trash, where you can get them back until it\'s emptied. If SafeBox only has an HD or Compressed version (sent from the phone), that version, less sharp than the original, is what remains. Documents and audio files stay on the computer. The app asks for your go-ahead every time.';

  @override
  String get pcRemoveWhen => 'When to remove them';

  @override
  String pcRemoveAfter(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'After $n days',
      one: 'After 1 day',
    );
    return '$_temp0';
  }

  @override
  String get pcRemoveNow => 'Right away';

  @override
  String get pcRemoveConfirmTitle => 'Remove from the computer?';

  @override
  String get pcRemoveConfirm =>
      'Once they\'re in your SafeBox, and checked with the server just before, photos and videos from the backed-up folders go to the computer\'s trash. If SafeBox only keeps an HD or Compressed version (sent from the phone), that version, less sharp than the original, is what remains. You can get the originals back from the trash until you empty it; SafeBox always keeps its copy. The app asks for your go-ahead every time.';

  @override
  String get pcRemoveConfirmAction => 'Turn on';

  @override
  String pcRemoved(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n photos and videos moved to the computer\'s trash',
      one: '1 photo or video moved to the computer\'s trash',
    );
    return '$_temp0 · $size freed';
  }

  @override
  String pcRemoveAskBody(int n, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n photos and videos from the backed-up folders are in your SafeBox: they can go to the computer\'s trash ($size).',
      one:
          'One photo or video from the backed-up folders is in your SafeBox: it can go to the computer\'s trash ($size).',
    );
    return '$_temp0';
  }

  @override
  String pcRemoveAskLighter(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n of them only have an HD or Compressed version in SafeBox (sent from the phone), less sharp than the original.',
      one:
          'One of them only has an HD or Compressed version in SafeBox (sent from the phone), less sharp than the original.',
    );
    return '$_temp0';
  }

  @override
  String get pcRemoveAskTrash =>
      'You can get them back from the trash until you empty it.';

  @override
  String get pcRemoveAskKeep => 'Keep on the computer';

  @override
  String get pcRemoveAskAction => 'Remove from the computer';

  @override
  String pcRemoveDeclined(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n backed-up photos and videos stay on the computer, as you asked.',
      one: '1 backed-up photo or video stays on the computer, as you asked.',
    );
    return '$_temp0';
  }

  @override
  String get pcRemoveDeclinedAction => 'Offer them again';

  @override
  String get pcBackupRename => 'Rename';

  @override
  String get pcBackupNameLabel => 'Name in your SafeBox';

  @override
  String get pcBackupRenameHint =>
      'The folder takes this name in your SafeBox (its album in Albums, and the source folder in Photos and Videos). The folder on the computer doesn\'t change, and the backup carries on.';

  @override
  String pcBackupTooLarge(int n, String max) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n files are over $max, the SafeBox limit for one file: they stay on the computer',
      one:
          '1 file is over $max, the SafeBox limit for one file: it stays on the computer',
    );
    return '$_temp0';
  }

  @override
  String get trayOpen => 'Open AlanyaBox SafeBox';

  @override
  String get trayBackupNow => 'Back up now';

  @override
  String get trayQuit => 'Quit';

  @override
  String get settingsKeepRunning =>
      'Keep running near the clock when the window is closed';

  @override
  String get settingsKeepRunningHint =>
      'The PC backup and uploads carry on. To really quit: AlanyaBox icon near the clock › Quit.';

  @override
  String get settingsAutostart => 'Start when the computer starts';

  @override
  String get settingsAutostartHint =>
      'AlanyaBox SafeBox opens hidden near the clock when you sign in to the computer, so the PC backup runs without you thinking about it.';

  @override
  String get settingsTrayUnavailable =>
      'The icon near the clock isn\'t available on this system: closing the window quits the app.';

  @override
  String get cancelAll => 'Cancel all';

  @override
  String cancelAllConfirm(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Cancel the $n uploads in progress?',
      one: 'Cancel the upload in progress?',
    );
    return '$_temp0 What\'s already been sent will be lost.';
  }

  @override
  String get cancelAllKeep => 'Keep uploading';

  @override
  String get cancelBackupNote =>
      'PC backup files won\'t restart on their own; “Send again”, in PC backup, will restart them.';

  @override
  String pcBackupCancelled(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n backup files cancelled: they won\'t restart on their own.',
      one: '1 backup file cancelled: it won\'t restart on its own.',
    );
    return '$_temp0';
  }

  @override
  String get pcBackupResend => 'Send again';

  @override
  String get pinLockedTitle => 'SafeBox locked';

  @override
  String get pinLockedSubtitle => 'Enter your 6-digit PIN code.';

  @override
  String get pinWrong => 'Wrong code.';

  @override
  String pinWait(String time) {
    return 'Too many tries. Try again at $time.';
  }

  @override
  String get pinEmailOnly =>
      'Too many tries. On your phone, tap “Forgot your PIN?” to get a code by email.';

  @override
  String get pinSixDigits => 'The PIN code has 6 digits.';

  @override
  String get pinError => 'Couldn\'t check the code. Try again.';

  @override
  String get pinForgotOnPhone =>
      'Forgot it? Open your SafeBox on your phone and tap “Forgot your PIN?”. No access to your email: contact the administrator.';

  @override
  String get pinRemovedNotice =>
      'Your SafeBox PIN code was removed. If you didn\'t ask for this, contact support.';

  @override
  String get pinRemovedOk => 'Got it';

  @override
  String get transfersTitle => 'Transfers';

  @override
  String get transfersUploads => 'Uploads';

  @override
  String get transfersDownloads => 'Downloads';

  @override
  String get transfersInProgress => 'In progress';

  @override
  String get transfersFinished => 'Finished';

  @override
  String get transfersNoUploads => 'No uploads right now.';

  @override
  String get transfersNoDownloads => 'Nothing is being saved to the computer.';

  @override
  String get navUsage => 'My usage';

  @override
  String planPlus(String size) {
    return 'AlanyaBox Plus · $size';
  }

  @override
  String planFree(String size) {
    return 'Free · $size';
  }

  @override
  String get spaceTitle => 'SafeBox space';

  @override
  String spaceOutOf(String total) {
    return 'of $total';
  }

  @override
  String get compressionTitle => 'What C8x compression saves you';

  @override
  String get compressionIntro =>
      'When you add photos and videos in HD or Compressed, C8x compression makes them lighter, so they take up less space in your SafeBox.';

  @override
  String get compressionIfOriginal => 'If everything were in original quality';

  @override
  String get compressionActual => 'What your files take up';

  @override
  String compressionRoomFor(String free) {
    return 'Your $free of free space still fits about';
  }

  @override
  String compressionRoomValue(String size) {
    return '$size of original-quality photos and videos';
  }

  @override
  String get compressionNote =>
      'This is an estimate, based on the photos and videos you\'ve already compressed. Documents are never compressed.';

  @override
  String compressionTimes(int n) {
    return '$n× lighter thanks to C8x compression';
  }

  @override
  String compressionPercent(int p) {
    return '$p% lighter thanks to C8x compression';
  }

  @override
  String get gotIt => 'Got it';

  @override
  String get downloadsMonthTitle => 'Downloads this month';

  @override
  String downloadsMonthDetail(String used, String total, String date) {
    return '$used of $total · resets on $date';
  }

  @override
  String downloadsMonthNoLimit(String used) {
    return '$used this month · no limit';
  }

  @override
  String get pcBackupOffHint =>
      'Off: copy folders from your computer to your SafeBox as they change.';

  @override
  String get usageSubtitle => 'What you download from your SafeBox';

  @override
  String get subscriptionTitle => 'My subscription';

  @override
  String get subscriptionSubtitle => 'Your plan and every SafeBox plan';

  @override
  String get subscriptionYourPlan => 'Your plan';

  @override
  String get subscriptionFreeName => 'Discovery';

  @override
  String get subscriptionFreePrice => 'Free';

  @override
  String get subscriptionTeamName => 'AlanyaBox team';

  @override
  String subscriptionSpace(String size) {
    return '$size of space';
  }

  @override
  String subscriptionMaxFile(String size) {
    return 'Files up to $size';
  }

  @override
  String subscriptionMonthly(String size) {
    return 'Up to $size downloaded per month';
  }

  @override
  String subscriptionValidUntil(String date) {
    return 'Valid until $date';
  }

  @override
  String subscriptionRenews(String date) {
    return 'Renews on $date';
  }

  @override
  String subscriptionEndsIn(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Ends in $days days',
      one: 'Ends tomorrow',
      zero: 'Ends today',
    );
    return '$_temp0';
  }

  @override
  String subscriptionAfterEnd(String size) {
    return 'After that date, your space goes back to $size.';
  }

  @override
  String subscriptionEndsSoonTitle(String plan, String when) {
    return '$plan: $when';
  }

  @override
  String get subscriptionAllPlans => 'All plans';

  @override
  String subscriptionOffer(String space, String file) {
    return '$space · files up to $file';
  }

  @override
  String get subscriptionRecommended => 'Recommended';

  @override
  String get subscriptionPayment =>
      'The subscription is yearly. You can subscribe on our website: alanyabox.com';

  @override
  String get subscriptionC8x => 'C8x storage';

  @override
  String get subscriptionC8xExplain =>
      'C8x storage is the estimated amount of photos and videos you can entrust to AlanyaBox: C8x compression makes them 8 times smaller on average.';

  @override
  String get subscriptionFreeMonths => 'Free for 3 months';

  @override
  String get usageThisMonth => 'This month, you\'ve downloaded';

  @override
  String get usageNoLimit => 'no limit';

  @override
  String usageOfAllowed(String total) {
    return 'of the $total allowed';
  }

  @override
  String usageReached(String date) {
    return 'Limit reached: you can download received files again on $date. Your own files stay available.';
  }

  @override
  String usageLeft(String size, String date) {
    return 'You have $size left until $date.';
  }

  @override
  String usageWhere(String size) {
    return 'Where do these $size come from?';
  }

  @override
  String get usageOwnTitle => 'Your own files';

  @override
  String get usageOwnHint =>
      'Photos, videos and documents opened from your SafeBox';

  @override
  String get usageSharedTitle => 'What others shared with you';

  @override
  String get usageSharedHint =>
      'Files received in your chats, and the ones you kept';

  @override
  String get usageNotCounted => 'What doesn\'t count';

  @override
  String get usageUploadsTitle => 'Adding files to your SafeBox';

  @override
  String usageUploadsHint(String size) {
    return 'You added $size this month: adding files never counts toward this limit.';
  }

  @override
  String get usageOthersTitle => 'Your shares opened by your contacts';

  @override
  String usageOthersHint(String size) {
    return 'They downloaded $size of what you shared: it counts for them, not for you.';
  }

  @override
  String get usageHowTitle => 'How does it work?';

  @override
  String usageRuleLimit(int factor, String limit, String quota) {
    return 'Each month, you can download up to $factor times your SafeBox space ($limit for $quota).';
  }

  @override
  String get usageRuleReset => 'The counter resets on the 1st of each month.';

  @override
  String get usageRuleResume =>
      'Reopening the same file within 2 hours counts only once.';

  @override
  String get usageRuleOwn =>
      'If the limit is reached, your own files always stay available.';

  @override
  String get settingsMyPlan => 'My plan';

  @override
  String get settingsPlanFree => 'Free';

  @override
  String settingsPlanFreeHint(String size) {
    return 'Your space: $size. AlanyaBox Plus gives you more.';
  }

  @override
  String settingsUsageHint(String used, String total) {
    return 'Downloaded this month: $used of $total';
  }

  @override
  String get settingsSecurity => 'Security';

  @override
  String get settingsPin => 'PIN code';

  @override
  String get settingsPinHint =>
      'Asked to open your SafeBox. You choose and change it on your phone.';

  @override
  String get settingsPinOn => 'On';

  @override
  String get settingsPinOff => 'Off';

  @override
  String get settingsThisComputer => 'On this computer';

  @override
  String get settingsVersionTitle => 'Version';

  @override
  String pinDigitsEntered(int count) {
    return '$count of 6 digits entered';
  }

  @override
  String get pinErase => 'Delete';

  @override
  String get rootReceived => 'Received';

  @override
  String get receivedPending => 'Not kept yet';

  @override
  String get receivedPendingHint =>
      'Listen or look before you keep it. Until you do, the sender can remove it.';

  @override
  String get receivedPendingEmpty => 'Nothing waiting';

  @override
  String get receivedKept => 'Kept in my SafeBox';

  @override
  String get receivedKeptHint =>
      'What you keep is yours, even if the sender removes it. Move it wherever you like.';

  @override
  String get receivedKeptEmpty => 'Nothing kept yet';

  @override
  String get receivedShowAll => 'Show all';

  @override
  String get receivedShowMore => 'Show more';

  @override
  String receivedFromOn(String name, String date) {
    return 'From $name, $date';
  }

  @override
  String get receivedUnknown => 'your contact';

  @override
  String get receivedUnavailable => 'No longer available';

  @override
  String get receivedOnPhone =>
      'Open it on your phone: the sender doesn\'t allow saving it.';

  @override
  String get receivedNoSave => 'The sender doesn\'t allow keeping this.';

  @override
  String get listen => 'Listen';

  @override
  String get view => 'View';

  @override
  String get keep => 'Keep';

  @override
  String playlistsCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n playlists',
      one: '1 playlist',
    );
    return '$_temp0';
  }

  @override
  String foldersCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n folders',
      one: '1 folder',
    );
    return '$_temp0';
  }

  @override
  String songsCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n songs',
      one: '1 song',
      zero: 'No songs',
    );
    return '$_temp0';
  }

  @override
  String get keepTitle => 'Keep in my SafeBox';

  @override
  String keepYours(String name) {
    return 'What you keep is yours, even if $name removes it.';
  }

  @override
  String get keepDirect => 'Directly in the folder';

  @override
  String get keepAlready => 'Already in your SafeBox';

  @override
  String keepToAdd(String size, String free) {
    return '$size to add · $free free';
  }

  @override
  String keepFiles(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Keep $n files',
      one: 'Keep 1 file',
      zero: 'Keep',
    );
    return '$_temp0';
  }

  @override
  String keepSongs(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Keep $n songs',
      one: 'Keep 1 song',
      zero: 'Keep',
    );
    return '$_temp0';
  }

  @override
  String keepMissing(String size) {
    return '$size short';
  }

  @override
  String get keepMissingHint =>
      'Free up space, or untick what you don\'t need. You can still open it without keeping it.';

  @override
  String keptIn(String name, String place) {
    return '“$name” is in $place';
  }

  @override
  String get showFiles => 'Show files';

  @override
  String get hideFiles => 'Hide files';

  @override
  String movedTo(String place) {
    return 'Moved to $place';
  }

  @override
  String get moveUndo => 'Undo';

  @override
  String get moveUndone => 'Put back';

  @override
  String movedPartly(String place, int done, int total) {
    return 'Already moved to $place: $done of $total.';
  }

  @override
  String get moveAdvised => 'Suggested';

  @override
  String get moveNotSuitable => 'Not suitable';

  @override
  String moveOnly(String root) {
    String _temp0 = intl.Intl.selectLogic(root, {
      'photos': 'Photos only',
      'videos': 'Videos only',
      'documents': 'Documents only',
      'other': 'Audio only',
    });
    return '$_temp0';
  }

  @override
  String get moveKeepsOrder =>
      'Subfolders and their order are kept. You can undo right after.';

  @override
  String get queueTitle => 'Queue';

  @override
  String get queueNext => 'Play next';

  @override
  String get queueAdd => 'Add to queue';

  @override
  String queueNextDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'These $count songs play next',
      one: 'This song plays next',
    );
    return '$_temp0';
  }

  @override
  String queueAddDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs added to the queue',
      one: '1 song added to the queue',
    );
    return '$_temp0';
  }

  @override
  String queueCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Up next · $count songs',
      one: 'Up next · 1 song',
    );
    return '$_temp0';
  }

  @override
  String get queueEmpty => 'Nothing up next yet.';

  @override
  String get queueRemove => 'Remove from queue';

  @override
  String get queueReorder => 'Drag to change the order';

  @override
  String get sleepTitle => 'Stop the music later';

  @override
  String sleepMinutes(int count) {
    return 'In $count min';
  }

  @override
  String get sleepHour => 'In 1 hour';

  @override
  String get sleepTrackEnd => 'At the end of the song';

  @override
  String get sleepOff => 'Don\'t stop';

  @override
  String sleepOnAt(String time) {
    return 'The music will stop at $time';
  }

  @override
  String get sleepOnTrackEnd => 'The music will stop at the end of the song';
}
