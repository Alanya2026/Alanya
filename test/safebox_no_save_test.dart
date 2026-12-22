import 'dart:convert';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talky_flutter/core/services/safebox/safebox_controller.dart';
import 'package:talky_flutter/core/theme/app_theme.dart';
import 'package:talky_flutter/core/theme/locale_controller.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_grid.dart';
import 'package:talky_flutter/screens/safebox/safebox_share_widgets.dart';
import 'package:talky_flutter/screens/safebox/safebox_shared_screens.dart';
import 'package:talky_flutter/screens/safebox/safebox_viewer_screen.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// Partage sans enregistrement (22/12/2026) : la case à l'envoi, et chez le
/// destinataire ni « Garder », ni « Télécharger » des photos et vidéos ; les
/// documents s'ouvrent comme avant.
void main() {
  setUpAll(LocaleController.new);
  final fr = lookupAppLocalizations(const Locale('fr'));
  const go = 1 << 30;

  Map<String, dynamic> element(int id, int position, String name, String family) => {
        'id': id, 'position': position, 'name': name, 'ext': name.split('.').last, 'family': family,
        'plainBytes': 1000, 'storedBytes': 1016, 'available': true, 'quality': 'original',
      };
  final elements = [
    element(91, 0, 'Plage.jpg', 'photos'),
    element(92, 1, 'Danse.mp4', 'videos'),
    element(93, 2, 'Hotel.pdf', 'documents'),
  ];
  final protege = {
    'id': 19, 'conversationId': 50, 'senderId': 3, 'kind': 'batch', 'name': 'Mariage', 'family': 'photos',
    'plainBytes': 3000, 'count': 3, 'families': {'photos': 1, 'videos': 1, 'documents': 1},
    'available': true, 'isSender': false, 'availableCount': 3, 'savedCount': 0, 'noSave': true,
    'sender': {'id': 3, 'name': 'Clarisse'},
    'cover': [element(91, 0, 'Plage.jpg', 'photos')],
  };

  http.Client serveur() => MockClient((req) async {
        final chemin = req.url.path;
        Object? corps;
        if (chemin.endsWith('/safebox')) {
          corps = {
            'quota': {'quotaBytes': 10 * go, 'usedBytes': 0, 'pendingBytes': 0, 'trashBytes': 0, 'byRoot': {}},
            'roots': [
              for (final (i, r) in ['photos', 'videos', 'audios', 'documents', 'albums', 'partager'].indexed)
                {'id': 11 + i, 'root': r},
            ],
            'limits': {'maxFileBytes': go, 'extensions': {}},
          };
        } else if (chemin.endsWith('/shares/19')) {
          corps = protege;
        } else if (chemin.endsWith('/shares/19/items')) {
          corps = {'items': elements, 'nextCursor': null};
        }
        if (corps == null) return http.Response('{"error":"absent","code":"NOT_FOUND"}', 404);
        return http.Response(jsonEncode(corps), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });

  Future<void> monter(WidgetTester tester, Widget ecran, {bool settle = true}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final c = SafeboxController(api: TalkyApiClient(client: serveur()));
    await c.refreshOverview();
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: ecran,
      ),
    ));
    if (settle) await tester.pumpAndSettle();
  }

  /// Fait avancer l'écran : une barre de téléchargement tourne sans fin.
  Future<void> laisserFaire(WidgetTester tester) async {
    for (var i = 0; i < 8; i += 1) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test('la carte le sait ; l\'expéditeur, lui, n\'est privé de rien', () {
    final recu = SafeboxShareInfo.fromJson(protege);
    expect(recu.noSave, isTrue);
    expect(recu.savingBlocked, isTrue);
    final envoye = SafeboxShareInfo.fromJson({...protege, 'isSender': true});
    expect(envoye.savingBlocked, isFalse);
    expect(SafeboxShareInfo.fromJson({...protege, 'noSave': null}).noSave, isFalse, reason: 'anciens partages');
    expect(SafeboxShareCreated.fromJson({'shareId': 4, 'name': 'a', 'family': 'photos', 'plainBytes': 1, 'noSave': true}).noSave,
        isTrue);
  });

  test('seuls les photos et vidéos sont protégées : les autres sont nommés', () {
    final noms = safeboxUnprotectedNames([
      (name: 'Plage.jpg', family: SafeboxFamily.photos),
      (name: 'Contrat.pdf', family: SafeboxFamily.documents),
      (name: 'Danse.mp4', family: SafeboxFamily.videos),
      (name: 'Chant.mp3', family: SafeboxFamily.audios),
    ]);
    expect(noms, ['Contrat.pdf', 'Chant.mp3']);
    expect(safeboxUnprotectedLabel(fr, const []), isNull);
    expect(safeboxUnprotectedLabel(fr, const ['Contrat.pdf']),
        '« Contrat.pdf » pourra quand même être enregistré sur l\'appareil : seules les photos et les vidéos sont protégées.');
    expect(safeboxUnprotectedLabel(fr, noms), startsWith('« Contrat.pdf » et 1 autre fichier pourront'));
  });

  test('« noSave » ne part vers le serveur que coché', () async {
    final corps = <Map<String, dynamic>>[];
    final api = TalkyApiClient(client: MockClient((req) async {
      corps.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response(jsonEncode({'shareId': 4, 'name': 'a', 'family': 'photos', 'plainBytes': 1}), 201,
          headers: {'content-type': 'application/json'});
    }));
    await api.createSafeboxShare(conversationId: 50, fileId: 21);
    await api.createSafeboxShare(conversationId: 50, fileIds: [21, 22], title: 'Lot', noSave: true);
    expect(corps.first.containsKey('noSave'), isFalse);
    expect(corps.last['noSave'], isTrue);
  });

  testWidgets('la case : décochée, puis cochée avec l\'avertissement des documents', (tester) async {
    var coche = false;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('fr'),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) => SafeboxNoSaveSwitch(
            value: coche,
            unprotected: const ['Contrat.pdf'],
            onChanged: (v) => setState(() => coche = v),
          ),
        ),
      ),
    ));
    expect(find.text(fr.safeboxNoSaveTitle), findsOneWidget);
    expect(find.text(fr.safeboxNoSaveHint), findsOneWidget);
    expect(find.textContaining('Contrat.pdf'), findsNothing, reason: 'rien à dire tant que la case est décochée');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(coche, isTrue);
    expect(find.textContaining('« Contrat.pdf » pourra quand même'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('album sans enregistrement : ni « Garder », ni « Tout télécharger »', (tester) async {
    await monter(tester, const SafeboxSharedAlbumScreen(shareId: 19, title: 'Mariage'));
    expect(find.byType(SafeboxGridTile), findsNWidgets(3));
    expect(find.text(fr.safeboxShareSave), findsNothing);
    expect(find.text(fr.safeboxSharedDownloadAll), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('photo d\'un album sans enregistrement : la visionneuse sans actions ni « Ouvrir avec »', (tester) async {
    await monter(tester, const SafeboxSharedAlbumScreen(shareId: 19, title: 'Mariage'));
    await tester.tap(find.byType(SafeboxGridTile).first);
    await laisserFaire(tester);
    final v = tester.widget<SafeboxViewerScreen>(find.byType(SafeboxViewerScreen));
    expect(v.files.map((f) => f.name), ['Plage.jpg', 'Danse.mp4']);
    expect(v.footerBuilder, isNull);
    expect(v.openWith, isFalse);
    expect(find.byIcon(Icons.open_in_new), findsNothing);
    expect(find.text(fr.safeboxDownload), findsNothing);
    expect(find.text(fr.safeboxShareSave), findsNothing);
    await tester.pumpWidget(const SizedBox());
    tester.takeException(); // le téléchargement réel n'a pas de disque ici
  });

  testWidgets('photo seule sans enregistrement : « Voir » seulement', (tester) async {
    await monter(
      tester,
      SafeboxSharedFileScreen(shareId: 19, item: SafeboxShareItem.fromJson(19, element(91, 0, 'Plage.jpg', 'photos'))),
      settle: false,
    );
    await laisserFaire(tester);
    expect(find.text(fr.safeboxSharedView), findsOneWidget);
    expect(find.text(fr.safeboxDownload), findsNothing);
    expect(find.text(fr.safeboxShareSave), findsNothing);
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('document d\'un album sans enregistrement : il s\'ouvre comme avant, sans « Garder »', (tester) async {
    await monter(tester, const SafeboxSharedAlbumScreen(shareId: 19, title: 'Mariage'));
    await tester.tap(find.byType(SafeboxGridTile).at(2));
    await tester.pumpAndSettle();
    expect(find.byType(SafeboxViewerScreen), findsNothing);
    expect(find.text(fr.safeboxSharedDownloadPlay), findsOneWidget);
    expect(find.text(fr.safeboxShareSave), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
