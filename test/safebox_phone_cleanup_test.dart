import 'dart:convert';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/config/canal_app.dart';
import 'package:talky_flutter/core/services/safebox/safebox_controller.dart';
import 'package:talky_flutter/core/services/safebox/safebox_phone_cleanup.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_settings_screen.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// Le téléphone : seule la corbeille sert ici. [refus] : l'inscrit refuse la
/// confirmation d'Android.
class _Telephone implements SafeboxDeviceSource {
  final appels = <List<String>>[];
  bool refus = false;

  @override
  Future<Set<String>> trashMedia(List<String> mediaIds) async {
    appels.add(mediaIds);
    return refus ? {} : mediaIds.toSet();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Après un ajout depuis le téléphone : garder, demander, ou retirer les
/// originaux, jamais avant qu'ils soient dans le coffre.
void main() {
  // Retirée des versions Android (02/01/2027) ; son code, gardé, reste vérifié.
  setUp(() => CanalApp.essaiSauvegardeAuto = true);
  tearDown(() => CanalApp.essaiSauvegardeAuto = null);
  setUpAll(LocaleController.new);
  final fr = lookupAppLocalizations(const Locale('fr'));

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('le réglage : « garder » par défaut, puis gardé d\'une ouverture à l\'autre', () async {
    expect(await SafeboxPhoneCleanup.load(), SafeboxPhoneCleanup.keep);
    await SafeboxPhoneCleanup.always.save();
    expect(await SafeboxPhoneCleanup.load(), SafeboxPhoneCleanup.always);
  });

  test('seules les photos et vidéos de la galerie peuvent quitter le téléphone', () async {
    // Les extensions de chaque type viennent du serveur.
    final serveur = MockClient((_) async => http.Response(
          jsonEncode({
            'quota': {'quotaBytes': 1 << 30, 'usedBytes': 0, 'pendingBytes': 0, 'trashBytes': 0, 'byRoot': {}},
            'roots': [],
            'limits': {
              'maxFileBytes': 1 << 30,
              'extensions': {'photos': ['jpg'], 'videos': ['mp4'], 'audios': ['mp3'], 'documents': ['pdf']},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        ));
    final c = SafeboxController(api: TalkyApiClient(client: serveur), deviceSource: _Telephone());
    addTearDown(c.dispose);
    await c.refreshOverview();
    SafeboxPick choix(String nom, {String? media}) => SafeboxPick(path: '/x/$nom', name: nom, size: 1, phoneMediaId: media);
    expect(c.phoneTrashable(choix('Plage.jpg', media: '12')), isTrue);
    expect(c.phoneTrashable(choix('Danse.mp4', media: '13')), isTrue);
    expect(c.phoneTrashable(choix('Contrat.pdf', media: '14')), isFalse);
    expect(c.phoneTrashable(choix('Plage.jpg')), isFalse, reason: 'hors de la galerie : on ne sait pas le retirer');
  });

  test('l\'envoi garde l\'original à retirer, même après un redémarrage', () {
    final j = SafeboxUploadJob(
      id: 'p', folderId: 1, name: 'Plage.jpg', mime: null, sourcePath: '/x', sourceSize: 1,
      sourceModifiedMs: 0, ownsSource: false, plainSize: 1, originalSize: null, compressed: false, phoneMediaId: '12',
    );
    expect(SafeboxUploadJob.fromJson(j.toJson()).phoneMediaId, '12');
  });

  test('la liste d\'attente part en un seul lot ; refusée dans Android, elle est oubliée', () async {
    final tel = _Telephone();
    final c = SafeboxController(api: TalkyApiClient(client: MockClient((_) async => http.Response('{}', 404))), deviceSource: tel);
    addTearDown(c.dispose);
    expect(await c.emptyPhoneTrash(), isNull, reason: 'rien à faire');
    await SafeboxPhoneTrash.add('12');
    await SafeboxPhoneTrash.add('13');
    await SafeboxPhoneTrash.add('12');
    expect(await c.emptyPhoneTrash(), 2);
    expect(tel.appels, [['12', '13']], reason: 'une seule confirmation pour tout le lot');
    expect(await SafeboxPhoneTrash.pending(), isEmpty);

    tel.refus = true;
    await SafeboxPhoneTrash.add('14');
    expect(await c.emptyPhoneTrash(), 0);
    expect(await SafeboxPhoneTrash.pending(), isEmpty, reason: 'on ne redemande pas');
  });

  Future<void> monter(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final c = SafeboxController(api: TalkyApiClient(client: MockClient((_) async => http.Response('{}', 404))), deviceSource: _Telephone());
    addTearDown(c.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: home,
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('réglages : « Compression C8x » sous « Ma consommation », puis son explication', (tester) async {
    await monter(tester, const SafeboxSettingsScreen());
    final ligne = find.text(fr.safeboxC8xTitle);
    expect(tester.getTopLeft(ligne).dy, greaterThan(tester.getTopLeft(find.text(fr.safeboxUsageTitle)).dy));
    expect(tester.getTopLeft(ligne).dy, lessThan(tester.getTopLeft(find.text(fr.safeboxPinTitle)).dy));
    await tester.tap(ligne);
    await tester.pumpAndSettle();
    expect(find.text('Ce que la compression C8x change pour vous'), findsOneWidget);
    expect(find.textContaining('8 à 17 fois plus légères', findRichText: true), findsOneWidget);
    expect(find.text("Comment 25 Go peuvent-ils contenir jusqu'à 425 Go ?"), findsOneWidget);
    // Les étoiles du gras ne s'affichent pas.
    expect(find.textContaining('*', findRichText: true), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('réglages : les trois choix expliqués, le choix gardé', (tester) async {
    await monter(tester, const SafeboxSettingsScreen());
    // Refonte du 21/12/2026 : les trois choix sont plus bas, sous le profil
    // et les autres réglages.
    await tester.scrollUntilVisible(find.text(fr.safeboxCleanupNote), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text(fr.safeboxCleanupKeepHint), findsOneWidget);
    expect(find.text(fr.safeboxCleanupAskHint), findsOneWidget);
    expect(find.text(fr.safeboxCleanupAlwaysHint), findsOneWidget);
    expect(find.text(fr.safeboxCleanupNote), findsOneWidget);
    await tester.ensureVisible(find.text(fr.safeboxCleanupAlways));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxCleanupAlways));
    await tester.pumpAndSettle();
    expect(await SafeboxPhoneCleanup.load(), SafeboxPhoneCleanup.always);
    expect(tester.takeException(), isNull);
  });

  testWidgets('« me demander » : la question dit où elles vont, et prévient en HD ou Compressé', (tester) async {
    bool? reponse;
    await monter(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => reponse = await askSafeboxPhoneCleanup(context, count: 3, lighter: true),
          child: const Text('ajouter'),
        ),
      ),
    );
    await tester.tap(find.text('ajouter'));
    await tester.pumpAndSettle();
    expect(find.textContaining(fr.safeboxCleanupAskBody(3)), findsOneWidget);
    expect(find.textContaining(fr.safeboxCleanupLighter), findsOneWidget);
    await tester.tap(find.text(fr.safeboxCleanupDelete));
    await tester.pumpAndSettle();
    expect(reponse, isTrue);
    await tester.tap(find.text('ajouter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxCleanupKeep));
    await tester.pumpAndSettle();
    expect(reponse, isFalse);
  });

  // 11/11/2026 : celles qui ne peuvent pas quitter le téléphone sont dites.
  testWidgets('certaines resteront : dit dans la question, ou dans une fenêtre à part', (tester) async {
    await monter(
      tester,
      Builder(
        builder: (context) => Column(
          children: [
            TextButton(
              onPressed: () => askSafeboxPhoneCleanup(context, count: 2, lighter: false, kept: 3),
              child: const Text('demander'),
            ),
            TextButton(
              onPressed: () => showSafeboxCleanupNotPossible(context, count: 1),
              child: const Text('toujours'),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('demander'));
    await tester.pumpAndSettle();
    expect(find.textContaining(fr.safeboxCleanupNotPossible(3)), findsOneWidget);
    expect(find.textContaining(fr.safeboxCleanupNotPossibleWhy), findsOneWidget);
    await tester.tap(find.text(fr.safeboxCleanupKeep));
    await tester.pumpAndSettle();
    await tester.tap(find.text('toujours'));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxCleanupNotPossibleTitle), findsOneWidget);
    expect(find.textContaining(fr.safeboxCleanupNotPossible(1)), findsOneWidget);
    await tester.tap(find.text(fr.commonOk));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxCleanupNotPossibleTitle), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // 11/11/2026 : « Retirer du téléphone après la sauvegarde ».
  test('après la sauvegarde : proposé une fois, refusé il reste sur la carte sans être redemandé', () async {
    SharedPreferences.setMockInitialValues({
      'safebox_backup_settings_v1': jsonEncode(const SafeboxBackupSettings(
        enabled: true, galleryFolders: {'camera'}, removeFromPhone: true, removeAfterDays: 0,
      ).toJson()),
    });
    final tel = _TelephoneGalerie();
    final store = _Fiches()
      ..faits = {
        'g:1': SafeboxBackupRecord(state: SafeboxBackupState.saved, size: 5000, modifiedMs: tel.date.millisecondsSinceEpoch,
            fp: 'fp1', quality: SafeboxQuality.original),
        'g:2': SafeboxBackupRecord(state: SafeboxBackupState.saved, size: 7000, modifiedMs: tel.date.millisecondsSinceEpoch,
            fp: 'fp2', quality: SafeboxQuality.original),
      };
    final serveur = MockClient((req) async {
      if (req.url.path.endsWith('/backup/check')) {
        final fps = (jsonDecode(req.body) as Map)['fps'] as List;
        expect((jsonDecode(req.body) as Map)['link'], isFalse);
        return http.Response(jsonEncode({'results': {for (final f in fps) f: {'state': 'saved', 'original': true}}}), 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 404);
    });
    final c = SafeboxController(api: TalkyApiClient(client: serveur), deviceSource: tel, backupStore: store);
    addTearDown(c.dispose);
    await c.loadBackupSettings();
    tel.refus = true;
    expect(await c.proposeRemovalFromPhone(), 0, reason: 'refusé dans la fenêtre d\'Android');
    expect(tel.appels.single, unorderedEquals(['1', '2']));
    expect(c.phoneRemovable.length, 2, reason: 'la carte les garde');
    expect(await c.proposeRemovalFromPhone(), isNull, reason: 'pas redemandé d\'office');
    expect(tel.appels.length, 1);
    // Une nouvelle photo sauvegardée : seule elle est proposée.
    tel.ids.add('3');
    store.faits['g:3'] = SafeboxBackupRecord(state: SafeboxBackupState.saved, size: 1, modifiedMs: tel.date.millisecondsSinceEpoch,
        fp: 'fp3', quality: SafeboxQuality.original);
    tel.refus = false;
    expect(await c.proposeRemovalFromPhone(), 1);
    expect(tel.appels.last, ['3']);
    // La carte : le reste, d'un appui.
    expect((await c.removeFromPhone(c.phoneRemovable)).length, 2);
    expect(c.phoneRemovable, isEmpty);
  });

  // 07/12/2026 : aussi en HD ou Compressé, l'application le dit d'abord.
  test('après la sauvegarde : en HD aussi, prévenu avant la fenêtre d\'Android', () async {
    SharedPreferences.setMockInitialValues({
      'safebox_backup_settings_v1': jsonEncode(const SafeboxBackupSettings(
        enabled: true, galleryFolders: {'camera'}, removeFromPhone: true, removeAfterDays: 0,
      ).toJson()),
    });
    final tel = _TelephoneGalerie();
    final store = _Fiches()
      ..faits = {
        'g:1': SafeboxBackupRecord(state: SafeboxBackupState.saved, size: 5000, modifiedMs: tel.date.millisecondsSinceEpoch,
            fp: 'fp1', quality: SafeboxQuality.original),
        'g:2': SafeboxBackupRecord(state: SafeboxBackupState.saved, size: 7000, modifiedMs: tel.date.millisecondsSinceEpoch,
            fp: 'fp2', quality: SafeboxQuality.hd),
      };
    final serveur = MockClient((req) async {
      if (req.url.path.endsWith('/backup/check')) {
        final fps = (jsonDecode(req.body) as Map)['fps'] as List;
        return http.Response(jsonEncode({'results': {for (final f in fps) f: {'state': 'saved', 'original': f == 'fp1'}}}), 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 404);
    });
    final c = SafeboxController(api: TalkyApiClient(client: serveur), deviceSource: tel, backupStore: store);
    addTearDown(c.dispose);
    await c.loadBackupSettings();
    final demandes = <(int, int)>[];
    // « Garder sur le téléphone » : rien ne part, la carte les garde et les signale.
    expect(await c.proposeRemovalFromPhone(confirm: (n, alleges) async {
      demandes.add((n, alleges));
      return false;
    }), 0);
    expect(demandes, [(2, 1)], reason: '2 proposées, dont 1 en HD');
    expect(tel.appels, isEmpty, reason: 'pas de fenêtre d\'Android');
    expect(c.phoneRemovable.length, 2);
    expect(c.phoneRemovableLighter, 1);
    expect(await c.proposeRemovalFromPhone(confirm: (_, _) async => true), isNull, reason: 'pas redemandé d\'office');
    // Depuis la carte : les deux partent, HD comprise.
    expect((await c.removeFromPhone(c.phoneRemovable)).length, 2);
    expect(tel.appels.single, unorderedEquals(['1', '2']));
    expect(c.phoneRemovableLighter, 0);
  });

  // 14/12/2026 : un seul réglage de retrait, ajouts à la main et sauvegarde.
  test('réglage commun : anciens réglages en désaccord → « Me demander », « Garder » décoche la sauvegarde', () async {
    SharedPreferences.setMockInitialValues({
      'safebox_backup_settings_v1': jsonEncode(const SafeboxBackupSettings(
        enabled: true, galleryFolders: {'camera'}, removeFromPhone: true,
      ).toJson()),
    });
    final c = SafeboxController(api: TalkyApiClient(client: MockClient((_) async => http.Response('{}', 404))),
        deviceSource: _TelephoneGalerie(), backupStore: _Fiches());
    addTearDown(c.dispose);
    await c.loadBackupSettings();
    expect(c.phoneCleanup, SafeboxPhoneCleanup.ask, reason: 'sauvegarde : retirer ; ajouts : garder');
    expect(await SafeboxPhoneCleanup.load(), SafeboxPhoneCleanup.ask, reason: 'les ajouts à la main suivent');
    await c.setPhoneCleanup(SafeboxPhoneCleanup.keep);
    expect(c.backupSettings.removeFromPhone, isFalse);
    expect((await SafeboxBackupSettings.load()).removeFromPhone, isFalse);
    // Migration une seule fois : rechargé, « Garder » reste « Garder ».
    await c.loadBackupSettings();
    expect(c.phoneCleanup, SafeboxPhoneCleanup.keep);
    await c.setPhoneCleanup(SafeboxPhoneCleanup.ask);
    expect(c.backupSettings.removeFromPhone, isTrue);
    // Les réglages de la sauvegarde enregistrés ne défont pas le réglage commun.
    await c.saveBackupSettings(c.backupSettings.copyWith(removeFromPhone: false, enabled: false));
    expect(c.backupSettings.removeFromPhone, isTrue);
  });

  test('mise à jour : « Toujours » à la main et sauvegarde qui gardait → « Me demander » ; d\'accord → inchangé', () async {
    Future<SafeboxPhoneCleanup> apres({required bool auto, required String main}) async {
      SharedPreferences.setMockInitialValues({
        'safebox_backup_settings_v1': jsonEncode(SafeboxBackupSettings(
          enabled: true, galleryFolders: const {'camera'}, removeFromPhone: auto,
        ).toJson()),
        'safebox_phone_cleanup_v1': main,
      });
      final c = SafeboxController(api: TalkyApiClient(client: MockClient((_) async => http.Response('{}', 404))),
          deviceSource: _TelephoneGalerie(), backupStore: _Fiches());
      await c.loadBackupSettings();
      final r = c.phoneCleanup;
      c.dispose();
      return r;
    }

    expect(await apres(auto: false, main: 'always'), SafeboxPhoneCleanup.ask);
    expect(await apres(auto: true, main: 'always'), SafeboxPhoneCleanup.always);
    expect(await apres(auto: false, main: 'keep'), SafeboxPhoneCleanup.keep);
    expect(await apres(auto: true, main: 'ask'), SafeboxPhoneCleanup.ask);
  });

  // 14/12/2026 : « Me demander » pour la sauvegarde. Sans l'accès « Gestion
  // des médias », la fenêtre d'Android suit aussitôt : pas de seconde
  // question de l'application. Avec lui, l'application demande, même en Original.
  for (final silencieux in [false, true]) {
    test('« Me demander » et sauvegarde : question de l\'app ${silencieux ? 'avec' : 'sans'} « Gestion des médias »', () async {
      SharedPreferences.setMockInitialValues({
        'safebox_backup_settings_v1': jsonEncode(const SafeboxBackupSettings(
          enabled: true, galleryFolders: {'camera'}, removeAfterDays: 0,
        ).toJson()),
        'safebox_phone_cleanup_v1': 'ask',
      });
      final tel = _TelephoneGalerie();
      final store = _Fiches()
        ..faits = {
          'g:1': SafeboxBackupRecord(state: SafeboxBackupState.saved, size: 5000, modifiedMs: tel.date.millisecondsSinceEpoch,
              fp: 'fp1', quality: SafeboxQuality.original),
        };
      final serveur = MockClient((req) async {
        if (req.url.path.endsWith('/backup/check')) {
          final fps = (jsonDecode(req.body) as Map)['fps'] as List;
          return http.Response(jsonEncode({'results': {for (final f in fps) f: {'state': 'saved', 'original': true}}}), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final c = SafeboxController(api: TalkyApiClient(client: serveur), deviceSource: tel, backupStore: store,
          silentRemoval: () async => silencieux);
      addTearDown(c.dispose);
      await c.loadBackupSettings();
      expect(c.backupSettings.removeFromPhone, isTrue, reason: '« Demander » coche la sauvegarde');
      final demandes = <(int, int)>[];
      expect(await c.proposeRemovalFromPhone(confirm: (n, alleges) async {
        demandes.add((n, alleges));
        return true;
      }), 1);
      expect(demandes, silencieux ? [(1, 0)] : isEmpty);
      expect(tel.appels.single, ['1']);
    });
  }

  // 14/12/2026 : « Toujours retirer » choisi, une seule question simple puis
  // l'écran d'Android ; rien sans Android 12 ou si l'accord est déjà donné.
  testWidgets('« Toujours retirer » : la question simple, « Continuer » ouvre l\'écran d\'Android', (tester) async {
    var ouvert = 0;
    Future<void> proposer(BuildContext context, {bool possible = true, bool deja = false}) => offerSafeboxSilentRemoval(
          context,
          available: () async => possible,
          granted: () async => deja,
          request: () async => ouvert += 1,
        );
    await monter(
      tester,
      Builder(
        builder: (context) => Column(
          children: [
            TextButton(onPressed: () => proposer(context), child: const Text('toujours')),
            TextButton(onPressed: () => proposer(context, possible: false), child: const Text('android11')),
            TextButton(onPressed: () => proposer(context, deja: true), child: const Text('deja')),
          ],
        ),
      ),
    );
    await tester.tap(find.text('toujours'));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxSilentAskTitle), findsOneWidget);
    expect(find.text(fr.safeboxSilentAskBody), findsOneWidget);
    await tester.tap(find.text(fr.safeboxSilentLater));
    await tester.pumpAndSettle();
    expect(ouvert, 0, reason: '« Plus tard » : rien ne change');
    await tester.tap(find.text('toujours'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxSilentContinue));
    await tester.pumpAndSettle();
    expect(ouvert, 1);
    for (final cas in ['android11', 'deja']) {
      await tester.tap(find.text(cas));
      await tester.pumpAndSettle();
      expect(find.text(fr.safeboxSilentAskTitle), findsNothing, reason: cas);
    }
    expect(tester.takeException(), isNull);
  });
}

class _TelephoneGalerie implements SafeboxDeviceSource {
  final date = DateTime(2026, 9, 1);
  final ids = <String>['1', '2'];
  final appels = <List<String>>[];
  bool refus = false;

  @override
  Future<SafeboxMediaAccess> access() async => SafeboxMediaAccess.full;

  @override
  Future<List<SafeboxDeviceItem>> galleryItems({
    required Set<String> folderIds,
    required Set<SafeboxFamily> families,
    DateTime? since,
    bool withSizes = false,
  }) async =>
      [
        for (final id in ids)
          SafeboxDeviceItem(key: 'g:$id', name: 'p$id.jpg', family: SafeboxFamily.photos, size: -1, modified: date, folder: 'Camera'),
      ];

  @override
  Future<Set<String>> trashMedia(List<String> mediaIds) async {
    appels.add(mediaIds);
    if (refus) return {};
    ids.removeWhere(mediaIds.contains);
    return mediaIds.toSet();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Fiches implements SafeboxBackupStore {
  Map<String, SafeboxBackupRecord> faits = {};
  @override
  Future<Map<String, SafeboxBackupRecord>> load() async => Map.of(faits);
  @override
  Future<void> save(Map<String, SafeboxBackupRecord> records) async => faits = Map.of(records);
}
