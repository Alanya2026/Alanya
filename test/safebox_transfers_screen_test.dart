import 'dart:convert';
import 'dart:typed_data';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/config/canal_app.dart';
import 'package:talky_flutter/core/services/safebox/safebox_controller.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_transfers_screen.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// Les envois gardés d'une session à l'autre, en mémoire.
class _Memoire implements SafeboxJobStore {
  _Memoire(this.jobs);
  List<SafeboxUploadJob> jobs;
  @override
  Future<List<SafeboxUploadJob>> loadJobs() async => jobs;
  @override
  Future<void> saveJobs(List<SafeboxUploadJob> j) async => jobs = j;
  @override
  Future<Uint8List?> loadKey(String jobId) async => null;
  @override
  Future<void> saveKey(String jobId, Uint8List key) async {}
  @override
  Future<void> deleteKey(String jobId) async {}
}

/// Annuler un envoi : possible en cours, en attente ou en pause, après confirmation.
void main() {
  // Retirée des versions Android (02/01/2027) ; son code, gardé, reste vérifié.
  setUp(() => CanalApp.essaiSauvegardeAuto = true);
  tearDown(() => CanalApp.essaiSauvegardeAuto = null);
  setUpAll(LocaleController.new);
  final fr = lookupAppLocalizations(const Locale('fr'));

  testWidgets('envoi en pause : « Reprendre » et « Annuler », qui demande confirmation', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final job = SafeboxUploadJob(
      id: 'p', folderId: 11, name: 'Film.mkv', mime: null, sourcePath: '/x', sourceSize: 1,
      sourceModifiedMs: 0, ownsSource: false, plainSize: 1 << 20, originalSize: null, compressed: false,
    )..state = SafeboxUploadState.paused;
    final api = TalkyApiClient(client: MockClient((_) async => http.Response('{}', 404)));
    final envois = SafeboxUploadManager(transport: ApiSafeboxTransport(api), store: _Memoire([job]));
    await envois.resumeAll();
    final c = SafeboxController(api: api, uploadManager: envois);
    addTearDown(c.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const SafeboxTransfersView(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byTooltip(fr.safeboxResume), findsOneWidget);
    await tester.tap(find.byTooltip(fr.safeboxCancelUpload));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxCancelUploadConfirm('Film.mkv')), findsOneWidget);
    // Un faux geste : on renonce, l'envoi reste.
    await tester.tap(find.text(MaterialLocalizations.of(tester.element(find.byType(AlertDialog))).cancelButtonLabel));
    await tester.pumpAndSettle();
    expect(envois.jobs, hasLength(1));
    await tester.tap(find.byTooltip(fr.safeboxCancelUpload));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(fr.safeboxCancelUpload)));
    await tester.pumpAndSettle();
    expect(envois.jobs, isEmpty);
    expect(tester.takeException(), isNull);
  });

  // 07/12/2026, retours d'un testeur.
  testWidgets('« Tout annuler » : tout part, la sauvegarde ne relance pas ses fichiers, « Les renvoyer » le fait', (tester) async {
    SharedPreferences.setMockInitialValues({
      'safebox_backup_settings_v1': jsonEncode(const SafeboxBackupSettings(
        enabled: true,
        families: {SafeboxFamily.photos},
        galleryFolders: {'camera'},
      ).toJson()),
      'safebox_backup_records_v1': jsonEncode({
        'g:1': const SafeboxBackupRecord(state: SafeboxBackupState.queued, size: 1, modifiedMs: 0, jobId: 'auto').toJson(),
      }),
    });
    SafeboxUploadJob job(String id, String nom, {String? cle}) => SafeboxUploadJob(
          id: id, folderId: 11, name: nom, mime: null, sourcePath: '/x', sourceSize: 1,
          sourceModifiedMs: 0, ownsSource: false, plainSize: 1 << 20, originalSize: null, compressed: false,
          backupKey: cle,
        )..state = SafeboxUploadState.paused;
    final api = TalkyApiClient(client: MockClient((_) async => http.Response('{}', 404)));
    final envois = SafeboxUploadManager(
      transport: ApiSafeboxTransport(api),
      store: _Memoire([job('auto', 'IMG_1.jpg', cle: 'g:1'), job('main', 'Contrat.pdf')]),
    );
    await envois.resumeAll();
    final c = SafeboxController(api: api, uploadManager: envois);
    addTearDown(c.dispose);
    await c.loadBackupSettings();
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const SafeboxTransfersView(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxCancelAll));
    await tester.pumpAndSettle();
    expect(find.text('${fr.safeboxCancelAllConfirm(2)}\n\n${fr.safeboxCancelBackupNote}'), findsOneWidget);
    // On renonce : rien ne bouge.
    await tester.tap(find.text(fr.safeboxCancelAllKeep));
    await tester.pumpAndSettle();
    expect(envois.jobs, hasLength(2));
    await tester.tap(find.text(fr.safeboxCancelAll));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(fr.safeboxCancelAll)));
    await tester.pumpAndSettle();
    expect(envois.jobs, isEmpty);
    expect((await c.backup.records())['g:1']!.state, SafeboxBackupState.cancelled,
        reason: 'le fichier de la sauvegarde ne repart pas de lui-même');
    expect(c.backupCancelled, 1);
    expect(find.text(fr.safeboxBackupCancelled(1)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('safebox-backup-resend')));
    await tester.pumpAndSettle();
    expect(await c.backup.records(), isEmpty, reason: 'il repartira au prochain passage, comme neuf');
    expect(c.backupCancelled, 0);
    expect(find.text(fr.safeboxBackupCancelled(1)), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
