import 'dart:convert';
import 'dart:io';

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
import 'package:talky_flutter/screens/safebox/safebox_backup_screens.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// Lot 10 : l'activation de la sauvegarde automatique, avec un faux téléphone.
void main() {
  // Retirée des versions Android (02/01/2027) ; son code, gardé, reste vérifié.
  setUp(() => CanalApp.essaiSauvegardeAuto = true);
  tearDown(() => CanalApp.essaiSauvegardeAuto = null);
  setUpAll(LocaleController.new);
  final fr = lookupAppLocalizations(const Locale('fr'));
  const go = 1 << 30;

  final serveur = MockClient((req) async {
    if (req.url.path.endsWith('/safebox')) {
      return http.Response(
        jsonEncode({
          'quota': {'quotaBytes': 10 * go, 'usedBytes': go, 'pendingBytes': 0, 'trashBytes': 0, 'byRoot': {}},
          'roots': [
            for (final (i, r) in ['photos', 'videos', 'audios', 'documents', 'albums', 'partager'].indexed)
              {'id': 11 + i, 'root': r},
          ],
          'limits': {'maxFileBytes': go, 'extensions': {}},
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    return http.Response('{"error":"absent","code":"NOT_FOUND"}', 404);
  });

  Future<SafeboxController> monter(WidgetTester tester, _Telephone tel) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final c = SafeboxController(api: TalkyApiClient(client: serveur), deviceSource: tel);
    await c.refreshOverview();
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const SafeboxBackupSetupScreen(),
      ),
    ));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    return c;
  }

  testWidgets('activation : dossiers cochés d\'office, estimation, Original présélectionné', (tester) async {
    final c = await monter(tester, _Telephone(SafeboxMediaAccess.full));
    expect(find.text(fr.safeboxBackupStep1), findsOneWidget);
    expect(find.text(fr.safeboxBackupGranted), findsOneWidget);
    expect(find.text(fr.safeboxBackupPhotosDesc(2, '4 Mo')), findsOneWidget);
    final camera = tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, fr.safeboxFolderCamera));
    final captures = tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, fr.safeboxFolderScreenshots));
    expect([camera.value, captures.value], [true, false]);
    await tester.tap(find.text(fr.safeboxBackupContinue));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxBackupStep2), findsOneWidget);
    expect(find.textContaining(fr.safeboxBackupFits('').split(' ').first), findsOneWidget);
    expect(find.text(fr.safeboxBackupWifiOnly), findsOneWidget);
    await tester.tap(find.text(fr.safeboxBackupEnable));
    await tester.pumpAndSettle();
    final r = c.backupSettings;
    expect(r.enabled, isTrue);
    expect(r.galleryFolders, {'camera'});
    expect(r.qualityOf(SafeboxFamily.photos), SafeboxQuality.original, reason: 'tout tient : Original');
    expect(r.wifiOnly && r.chargingOnly, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  // 11/11/2026 : « Retirer du téléphone après la sauvegarde », non par défaut.
  // 14/12/2026 : le même réglage que les ajouts à la main.
  testWidgets('retirer du téléphone : « Garder » d\'abord, puis le délai, réglage commun gardé', (tester) async {
    final c = await monter(tester, _Telephone(SafeboxMediaAccess.full));
    await tester.tap(find.text(fr.safeboxBackupContinue));
    await tester.pumpAndSettle();
    final garder = find.byKey(const ValueKey('safebox-backup-remove-keep'));
    final toujours = find.byKey(const ValueKey('safebox-backup-remove-always'));
    await tester.scrollUntilVisible(find.text(fr.safeboxBackupRemoveShared), 200, scrollable: find.byType(Scrollable).last);
    // Entièrement à l'écran, pas sous le bouton du bas.
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.widget<RadioGroup<SafeboxPhoneCleanup>>(
            find.ancestor(of: garder, matching: find.byType(RadioGroup<SafeboxPhoneCleanup>))).groupValue,
        SafeboxPhoneCleanup.keep);
    expect(find.text(fr.safeboxBackupRemoveWhen), findsNothing);
    expect(find.text(fr.safeboxBackupRemoveShared), findsOneWidget);
    await tester.tap(toujours);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text(fr.safeboxBackupRemoveShared), 200, scrollable: find.byType(Scrollable).last);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxBackupRemoveAfter(30)), findsOneWidget);
    await tester.tap(find.text(fr.safeboxBackupRemoveAfter(7)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxBackupEnable));
    await tester.pumpAndSettle();
    expect([c.backupSettings.removeFromPhone, c.backupSettings.removeAfterDays], [true, 7]);
    expect(await SafeboxPhoneCleanup.load(), SafeboxPhoneCleanup.always, reason: 'les ajouts à la main suivent');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  // 14/12/2026 : l'explication de « Compresser seulement pendant la charge »,
  // en avant, et qui suit l'interrupteur.
  testWidgets('compresser pendant la charge : la raison en avant, le texte suit l\'interrupteur', (tester) async {
    final c = await monter(tester, _Telephone(SafeboxMediaAccess.full));
    await tester.tap(find.text(fr.safeboxBackupContinue));
    await tester.pumpAndSettle();
    final encadre = find.byKey(const ValueKey('safebox-backup-charging-why'));
    await tester.scrollUntilVisible(encadre, 200, scrollable: find.byType(Scrollable).last);
    expect(find.text(fr.safeboxBackupChargingWhy), findsOneWidget);
    expect(tester.widget<Text>(find.text(fr.safeboxBackupChargingWhy)).style?.fontWeight, FontWeight.w700);
    expect(find.text(fr.safeboxBackupChargingOnlyHint), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('safebox-backup-charging')));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxBackupChargingOff), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  // 07/12/2026 (retours d'un testeur) : les documents, jamais compressés,
  // s'écartent depuis l'écran de l'estimation.
  testWidgets('documents trop lourds : écartés depuis l\'estimation, Original présélectionné de nouveau', (tester) async {
    final tel = _Telephone(SafeboxMediaAccess.full, documents: [
      SafeboxDeviceItem(key: 'd:1', name: 'archive.zip', family: SafeboxFamily.documents, size: 12 * go, modified: DateTime(2026)),
    ]);
    final c = await monter(tester, tel);
    final ajouter = find.text(fr.safeboxBackupAddFolder);
    await tester.scrollUntilVisible(ajouter, 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(ajouter);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.text(fr.safeboxBackupContinue));
    await tester.pumpAndSettle();
    final debut = fr.safeboxBackupOverflows('').split(' ').first;
    expect(find.textContaining(debut), findsOneWidget, reason: '12 Go de documents ne tiennent pas dans 9 Go');
    expect(find.textContaining(fr.safeboxBackupHdPreselected('').split(':').first), findsOneWidget);
    final interrupteur = find.byKey(const ValueKey('safebox-backup-documents'));
    await tester.scrollUntilVisible(interrupteur, 200, scrollable: find.byType(Scrollable).last);
    expect(tester.widget<SwitchListTile>(interrupteur).value, isTrue);
    expect(find.text(fr.safeboxBackupDocsNeverCompressed), findsOneWidget);
    await tester.tap(interrupteur);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(interrupteur).value, isFalse);
    // Le total, en haut de l'écran : recalculé sans les documents.
    final tient = find.textContaining(fr.safeboxBackupFits('').split(' ').first);
    await tester.scrollUntilVisible(tient, -200, scrollable: find.byType(Scrollable).last);
    expect(tient, findsOneWidget);
    expect(find.textContaining(debut), findsNothing);
    expect(find.textContaining(fr.safeboxBackupHdPreselected('').split(':').first), findsNothing);
    await tester.tap(find.text(fr.safeboxBackupEnable));
    await tester.pumpAndSettle();
    final r = c.backupSettings;
    expect(r.families.contains(SafeboxFamily.documents), isFalse);
    expect(r.documentFolders.length, 1, reason: 'le dossier reste choisi, prêt à être rallumé');
    expect(r.qualityOf(SafeboxFamily.photos), SafeboxQuality.original, reason: 'sans les documents, tout tient');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('sans autorisation : l\'écran la demande d\'abord', (tester) async {
    final tel = _Telephone(SafeboxMediaAccess.denied);
    final c = await monter(tester, tel);
    expect(find.text(fr.safeboxBackupPermissionTitle), findsOneWidget);
    tel.acces = SafeboxMediaAccess.full;
    await tester.tap(find.text(fr.safeboxBackupAllow));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text(fr.safeboxBackupStep1), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
}

class _Telephone implements SafeboxDeviceSource {
  _Telephone(this.acces, {this.documents = const []});
  SafeboxMediaAccess acces;

  /// Le contenu du dossier de documents que l'inscrit choisit (aucun si vide).
  final List<SafeboxDeviceItem> documents;

  @override
  Future<SafeboxMediaAccess> access() async => acces;
  @override
  Future<SafeboxMediaAccess> requestAccess() async => acces;
  @override
  Future<List<SafeboxDeviceFolder>> galleryFolders() async => const [
        SafeboxDeviceFolder(id: 'camera', name: 'Camera', count: 2),
        SafeboxDeviceFolder(id: 'screenshots', name: 'Screenshots', count: 1),
      ];

  @override
  Future<List<SafeboxDeviceItem>> galleryItems({
    required Set<String> folderIds,
    required Set<SafeboxFamily> families,
    DateTime? since,
    bool withSizes = false,
  }) async =>
      [
        if (folderIds.contains('camera') && families.contains(SafeboxFamily.photos))
          for (final i in [1, 2])
            SafeboxDeviceItem(
              key: 'g:$i', name: 'p$i.jpg', family: SafeboxFamily.photos, size: 2 << 20,
              modified: DateTime(2026), folder: 'Camera', width: 4000, height: 3000,
            ),
      ];

  @override
  Future<SafeboxDocumentFolder?> pickDocumentFolder() async =>
      documents.isEmpty ? null : const SafeboxDocumentFolder(uri: 'content://docs', name: 'Docs');
  @override
  Future<List<SafeboxDeviceItem>> documentItems(SafeboxDocumentFolder folder, {DateTime? since}) async => documents;
  @override
  Future<File?> open(SafeboxDeviceItem item) async => null;
  @override
  Future<Set<String>> delete(List<SafeboxDeviceItem> items) async => {};

  @override
  Future<Set<String>> trashMedia(List<String> mediaIds) async => mediaIds.toSet();
  @override
  Future<({int free, int total})?> storage() async => null;
}
