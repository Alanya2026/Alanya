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
import 'package:talky_flutter/core/utils/safebox_share_payload.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_folder_screen.dart';
import 'package:talky_flutter/screens/safebox/safebox_free_up_screen.dart';
import 'package:talky_flutter/screens/safebox/safebox_keep_sheet.dart';
import 'package:talky_flutter/screens/safebox/safebox_move_picker.dart';
import 'package:talky_flutter/screens/safebox/safebox_music_widgets.dart';
import 'package:talky_flutter/screens/safebox/safebox_received_widgets.dart';
import 'package:talky_flutter/screens/safebox/safebox_shared_listen.dart';
import 'package:talky_flutter/screens/safebox/safebox_shared_screens.dart';
import 'package:talky_flutter/talky_api_client.dart';

/// Lot 3 (28/12/2026) : le dossier Reçus. Garder tout ou une partie d'un
/// envoi, avec ses sous-dossiers ; ranger ailleurs, et annuler.
void main() {
  setUpAll(LocaleController.new);
  final fr = lookupAppLocalizations(const Locale('fr'));

  const racines = {
    'photos': 11, 'videos': 12, 'audios': 13, 'documents': 14, 'albums': 15, 'partager': 16, 'musique': 17, 'recus': 18,
  };

  Map<String, dynamic> morceau(int id, String nom, List<String> chemin, {int taille = 1000, int? garde}) => {
        'id': id, 'position': id - 91, 'name': '$nom.mp3', 'ext': 'mp3', 'family': 'audios',
        'plainBytes': taille, 'storedBytes': taille, 'available': true, 'quality': 'original',
        'meta': {'title': nom}, 'path': chemin, 'savedFileId': ?garde,
      };
  List<Map<String, dynamic>> envoi() => [
        morceau(91, 'Intro', []),
        morceau(92, 'Ave', ['Gospel']),
        morceau(93, 'Gloria', ['Gospel']),
        morceau(94, 'Live 1', ['Gospel', 'Live']),
        morceau(95, 'Soul', ['Makossa']),
      ];

  late List<Map<String, dynamic>> elements;
  late int occupe;
  late List<Map<String, dynamic>> dossiersRecus;
  late List<Map<String, dynamic>> enAttente;
  late List<(String, Map<String, dynamic>)> demandes;
  String? refus;

  setUp(() {
    elements = envoi();
    occupe = 0;
    refus = null;
    demandes = [];
    enAttente = [];
    dossiersRecus = [
      {
        'id': 40, 'parentId': 18, 'root': 'recus', 'name': 'Ma musique', 'depth': 1,
        'received': {'shareId': 9, 'conversationId': 50, 'sender': {'id': 3, 'name': 'Paul'}, 'sentAt': '2026-12-28T13:20:00Z'},
        'summary': {'folders': 2, 'files': 21, 'plainBytes': 92000, 'families': {'audios': 21}},
      },
      {
        'id': 41, 'parentId': 18, 'root': 'recus', 'name': 'Kribi', 'depth': 1,
        'received': {'shareId': 8, 'conversationId': 51, 'sender': {'id': 4, 'name': 'Awa'}, 'sentAt': '2026-12-20T13:20:00Z'},
        'summary': {'folders': 0, 'files': 12, 'plainBytes': 5000, 'families': {'photos': 11, 'videos': 1}},
      },
    ];
  });

  Map<String, dynamic> carte() => {
        'id': 9, 'conversationId': 50, 'senderId': 3, 'kind': 'batch', 'name': 'Ma musique', 'family': 'audios',
        'plainBytes': 5000, 'count': 5, 'families': {'audios': 5}, 'folderCount': 3,
        'available': true, 'isSender': false, 'availableCount': 5, 'savedCount': 0,
        'sender': {'id': 3, 'name': 'Paul'}, 'createdAt': '2026-12-28T13:20:00Z', 'cover': [],
      };

  /// Le dossier que le serveur refuse de déplacer.
  int? bloque;

  /// Où le serveur dit que se trouve le fichier gardé seul (null : ancien serveur).
  String? racineGardee;

  http.Client serveur({bool avecRecus = true}) => MockClient((req) async {
        http.Response rendre(Object corps, [int code = 200]) =>
            http.Response(jsonEncode(corps), code, headers: {'content-type': 'application/json; charset=utf-8'});
        final chemin = req.url.path.replaceFirst(RegExp(r'^.*/safebox'), '');
        final corps = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
        if (req.method != 'GET') demandes.add(('${req.method} $chemin', corps));
        final dossier = RegExp(r'^/folders/(\d+)$').firstMatch(chemin);
        if (chemin.isEmpty) {
          return rendre({
            'quota': {'quotaBytes': 10000, 'usedBytes': occupe, 'pendingBytes': 0, 'trashBytes': 0, 'byRoot': {}},
            'roots': [
              for (final r in racines.entries)
                if (avecRecus || r.key != 'recus') {'id': r.value, 'root': r.key},
            ],
            'limits': {'maxFileBytes': 1 << 30, 'extensions': {}},
          });
        }
        if (chemin == '/shares/9') return rendre(carte());
        if (chemin == '/shares/9/items') return rendre({'items': elements, 'nextCursor': null});
        if (chemin == '/shares/received') return rendre({'shares': enAttente, 'nextCursor': null});
        if (chemin == '/shares/8/save') {
          return rendre({
            'id': 70, 'folderId': 44, 'name': 'Noce.jpg', 'ext': 'jpg', 'family': 'photos', 'plainBytes': 16,
            'folderRoot': ?racineGardee,
          });
        }
        if (chemin == '/shares/9/save') {
          if (refus != null) return rendre({'error': 'non', 'code': refus}, 409);
          return rendre({
            'folder': {'id': 40, 'parentId': 18, 'root': 'recus', 'name': 'Ma musique', 'depth': 1},
            'files': 5,
          });
        }
        if (dossier != null && req.method == 'PATCH') {
          if ('/folders/$bloque' == chemin) return rendre({'error': 'non', 'code': 'SAFEBOX_NAME_TAKEN'}, 409);
          return rendre({'id': int.parse(dossier[1]!), 'parentId': corps['parentId'], 'root': 'musique', 'name': 'x', 'depth': 1});
        }
        if (dossier != null) {
          final id = int.parse(dossier[1]!);
          final racine = racines.entries.where((r) => r.value == id).firstOrNull;
          return rendre({
            'folder': {
              'id': id, 'parentId': racine == null ? 18 : null, 'root': racine?.key ?? 'recus',
              'name': racine == null ? 'Ma musique' : null, 'depth': racine == null ? 1 : 0,
            },
            'breadcrumbs': [],
            'folders': id == 18 ? dossiersRecus : [],
            'files': [],
            'nextCursor': null,
          });
        }
        return rendre({'error': 'absent', 'code': 'NOT_FOUND'}, 404);
      });

  Future<SafeboxController> monter(WidgetTester tester, Widget ecran, {bool avecRecus = true}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final c = SafeboxController(api: TalkyApiClient(client: serveur(avecRecus: avecRecus)));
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
    await tester.pumpAndSettle();
    return c;
  }

  group('où ranger', () {
    final tout = SafeboxRoot.values.toSet();
    test('de la musique reçue : Musique conseillée, Photos ne convient pas', () {
      final r = safeboxMoveRoots(
          current: SafeboxRoot.recus, families: {SafeboxFamily.audios}, available: tout, withFolders: true);
      expect(r.advised, SafeboxRoot.musique);
      expect(r.possible, [
        SafeboxRoot.musique, SafeboxRoot.recus, SafeboxRoot.audios, SafeboxRoot.albums, SafeboxRoot.partager,
      ]);
      expect(r.unsuitable, [SafeboxRoot.photos, SafeboxRoot.videos, SafeboxRoot.documents]);
    });

    test('types mélangés : Albums ou Partager ; Reçus seulement à ce qui y est', () {
      final r = safeboxMoveRoots(
          current: SafeboxRoot.partager, families: {SafeboxFamily.audios, SafeboxFamily.photos}, available: tout);
      expect(r.possible, [SafeboxRoot.albums, SafeboxRoot.partager]);
      expect([...r.possible, ...r.unsuitable], isNot(contains(SafeboxRoot.recus)));
    });

    test('dossier vide : partout ; déjà au bon endroit : rien à conseiller', () {
      expect(safeboxMoveRoots(current: SafeboxRoot.recus, families: {}, available: tout, withFolders: true).unsuitable, isEmpty);
      expect(safeboxMoveRoots(current: SafeboxRoot.photos, families: {SafeboxFamily.photos}, available: tout).advised, isNull);
    });

    test('serveur sans Reçus : un dossier reste dans sa racine, ou passe d\'Audios à Musique', () {
      final sans = tout.difference({SafeboxRoot.recus});
      expect(
          safeboxMoveRoots(
              current: SafeboxRoot.albums, families: {SafeboxFamily.audios}, available: sans,
              withFolders: true, freeFolders: false).possible,
          [SafeboxRoot.albums]);
      expect(
          safeboxMoveRoots(
              current: SafeboxRoot.audios, families: {SafeboxFamily.audios}, available: sans,
              withFolders: true, freeFolders: false).possible,
          [SafeboxRoot.musique, SafeboxRoot.audios]);
    });
  });

  test('message : le nombre de sous-dossiers fait l\'aller-retour', () {
    const p = SafeboxSharePayload(
        share: 9, name: 'Ma musique', size: 1, family: SafeboxFamily.audios, kind: SafeboxShareKind.batch,
        count: 41, families: {SafeboxFamily.audios: 41}, folders: 3);
    expect(SafeboxSharePayload.tryParse(p.encode())!.folders, 3);
  });

  for (final (racine, lieu) in [('albums', 'Albums'), (null, 'Photos')]) {
    testWidgets('fichier déjà rangé ailleurs, le serveur dit $racine : le message annonce $lieu', (tester) async {
      racineGardee = racine;
      addTearDown(() => racineGardee = null);
      await monter(
        tester,
        Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(onPressed: () => safeboxKeepShareFile(ctx, 8), child: const Text('garder')),
          ),
        ),
      );
      await tester.tap(find.text('garder'));
      await tester.pumpAndSettle();
      expect(find.text(fr.safeboxKeptIn('Noce.jpg', lieu)), findsOneWidget);
    });
  }

  testWidgets('envoi avec sous-listes : des cartes, chacune s\'ouvre avec les siennes', (tester) async {
    await monter(tester, const SafeboxSharedAlbumScreen(shareId: 9, title: 'Ma musique'));
    expect(find.byType(SafeboxPlaylistCard), findsNWidgets(2));
    expect(find.textContaining('3 listes · 5 morceaux'), findsOneWidget);
    expect(find.byType(SafeboxSharedTrackTile), findsOneWidget, reason: 'Intro seule est directement dedans');
    await tester.tap(find.text('Gospel'));
    await tester.pumpAndSettle();
    expect(find.byType(SafeboxSharedTrackTile), findsNWidgets(2));
    expect(find.byType(SafeboxPlaylistCard), findsOneWidget, reason: 'Live');
    expect(find.byType(SafeboxOfflineCard), findsNothing, reason: 'pour tout l\'envoi seulement');
    // Garder depuis Gospel : seule cette liste (et celle qu'elle contient) est cochée.
    await tester.tap(find.text(fr.safeboxShareSave));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxKeepSongs(3)));
    await tester.pumpAndSettle();
    expect(demandes.single.$1, 'POST /shares/9/save');
    expect(demandes.single.$2['into'], 'recus');
    expect(demandes.single.$2['itemIds'], unorderedEquals([92, 93, 94]));
    expect(find.text(fr.safeboxKeptIn('Ma musique', 'Reçus')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('garder : tout est coché, une liste se décoche, un morceau aussi', (tester) async {
    elements[4]['savedFileId'] = 70; // Makossa : déjà dans le coffre
    await monter(tester, const SafeboxSharedAlbumScreen(shareId: 9, title: 'Ma musique'));
    await tester.tap(find.text(fr.safeboxShareSave));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxKeepYours('Paul')), findsOneWidget);
    expect(find.text(fr.safeboxKeepAlready), findsOneWidget);
    expect(find.text(fr.safeboxKeepDirect), findsOneWidget);
    expect(find.text(fr.safeboxKeepSongs(4)), findsOneWidget);
    await tester.tap(find.text('Gospel › Live'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.ancestor(of: find.text('Gospel').last, matching: find.byType(ListTile)),
        matching: find.byIcon(Icons.expand_more_rounded)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxKeepSongs(2)));
    await tester.pumpAndSettle();
    expect(demandes.single.$2['itemIds'], unorderedEquals([91, 93]));
    expect(tester.takeException(), isNull);
  });

  testWidgets('pas assez de place : ce qu\'il manque, et décocher suffit', (tester) async {
    occupe = 6000;
    await monter(tester, const SafeboxSharedAlbumScreen(shareId: 9, title: 'Ma musique'));
    await tester.tap(find.text(fr.safeboxShareSave));
    await tester.pumpAndSettle();
    expect(find.textContaining('Il manque'), findsOneWidget);
    expect(find.text(fr.safeboxKeepMissingHintMusic), findsOneWidget);
    expect(find.text(fr.safeboxFreeUpTitle), findsOneWidget);
    expect(find.byType(SafeboxFreeUpScreen), findsNothing);
    final bouton = find.widgetWithText(FilledButton, fr.safeboxKeepSongs(5));
    expect(tester.widget<FilledButton>(bouton).onPressed, isNull);
    await tester.tap(find.text('Makossa').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Il manque'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, fr.safeboxKeepSongs(4))).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('le serveur refuse faute de place : la feuille reste et le dit', (tester) async {
    refus = 'SAFEBOX_QUOTA_EXCEEDED';
    await monter(tester, const SafeboxSharedAlbumScreen(shareId: 9, title: 'Ma musique'));
    await tester.tap(find.text(fr.safeboxShareSave));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxKeepSongs(5)));
    await tester.pumpAndSettle();
    expect(demandes.single.$2.containsKey('itemIds'), isFalse, reason: 'tout');
    expect(find.textContaining('Il manque'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Reçus : ce qu\'il y a dedans, de qui, et ranger dans Musique, puis annuler', (tester) async {
    enAttente = [carte()];
    await monter(tester, const SafeboxFolderScreen(folderId: 18, root: SafeboxRoot.recus));
    expect(find.text('${fr.safeboxReceivedTabKept} · 2'), findsOneWidget);
    expect(find.text('${fr.safeboxReceivedTabPending} · 1'), findsOneWidget);
    expect(find.textContaining('2 listes · 21 morceaux'), findsOneWidget);
    expect(find.textContaining('12 fichiers'), findsOneWidget);
    expect(find.textContaining('Reçu de Paul, le 28 déc'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byType(SafeboxTidyCard), findsOneWidget);
    await tester.tap(find.text(fr.safeboxTidyDo));
    await tester.pumpAndSettle();
    expect(demandes.last, isA<(String, Map<String, dynamic>)>());
    expect((demandes.last.$1, demandes.last.$2['parentId']), ('PATCH /folders/40', 17));
    expect(find.text(fr.safeboxMovedTo('Musique')), findsOneWidget);
    await tester.tap(find.text(fr.safeboxMoveUndo));
    await tester.pumpAndSettle();
    expect((demandes.last.$1, demandes.last.$2['parentId']), ('PATCH /folders/40', 18));
    expect(find.text(fr.safeboxMoveUndone), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('déplacement coupé au milieu : dit ce qui est parti, « Annuler » ne ramène que cela', (tester) async {
    addTearDown(() => bloque = null);
    bloque = 41;
    SafeboxFolder d(int id, {SafeboxRoot racine = SafeboxRoot.recus, int? parent = 18}) =>
        SafeboxFolder(id: id, parentId: parent, root: racine, name: parent == null ? null : 'D$id', depth: 1);
    var relu = 0;
    await monter(
      tester,
      Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => safeboxMove(ctx,
                folders: [d(40), d(41), d(42)], from: 18, root: SafeboxRoot.recus,
                to: d(17, racine: SafeboxRoot.musique, parent: null), onUndone: () => relu += 1),
            child: const Text('ranger'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ranger'));
    await tester.pumpAndSettle();
    expect(find.textContaining(fr.safeboxMovedPartly('Musique', 1, 3)), findsOneWidget);
    expect(demandes.map((x) => x.$1), ['PATCH /folders/40', 'PATCH /folders/41']);
    // La remise en place échoue une fois : « Annuler » reste proposé.
    bloque = 40;
    await tester.tap(find.text(fr.safeboxMoveUndo));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxMoveUndone), findsNothing);
    bloque = null;
    await tester.tap(find.text(fr.safeboxMoveUndo));
    await tester.pumpAndSettle();
    expect((demandes.last.$1, demandes.last.$2['parentId']), ('PATCH /folders/40', 18));
    expect(demandes.length, 4);
    expect(find.text(fr.safeboxMoveUndone), findsOneWidget);
    expect(relu, 2);
  });

  testWidgets('« Laisser ici » ne repose pas la question', (tester) async {
    final c = await monter(tester, const SafeboxFolderScreen(folderId: 18, root: SafeboxRoot.recus));
    await tester.tap(find.text(fr.safeboxTidyNot));
    await tester.pumpAndSettle();
    expect(find.byType(SafeboxTidyCard), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(ChangeNotifierProvider<SafeboxController>.value(
      value: c,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const SafeboxFolderScreen(folderId: 18, root: SafeboxRoot.recus),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Ma musique'), findsOneWidget);
    expect(find.byType(SafeboxTidyCard), findsNothing);
  });

  testWidgets('menu d\'un dossier reçu, puis Déplacer : Musique conseillée, Photos grisée', (tester) async {
    await monter(tester, const SafeboxFolderScreen(folderId: 18, root: SafeboxRoot.recus));
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxShareListen), findsOneWidget);
    expect(find.text(fr.safeboxSeeInChat), findsOneWidget);
    await tester.tap(find.text(fr.safeboxMove));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxMoveAdvised), findsOneWidget);
    expect(find.text(fr.safeboxMoveNotSuitable), findsOneWidget);
    expect(find.text('Des photos seulement'), findsOneWidget);
    expect(find.text(fr.safeboxMoveKeepsOrder), findsOneWidget);
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.safeboxMoveHere));
    await tester.pumpAndSettle();
    expect((demandes.last.$1, demandes.last.$2['parentId']), ('PATCH /folders/40', 15));
    expect(find.text(fr.safeboxMovedTo('Albums')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('« Pas encore gardés » : garder retire de la liste', (tester) async {
    enAttente = [carte()];
    await monter(tester, const SafeboxFolderScreen(folderId: 18, root: SafeboxRoot.recus));
    await tester.tap(find.textContaining(fr.safeboxReceivedTabPending));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 listes · 5 morceaux'), findsOneWidget);
    expect(find.text(fr.safeboxShareListen), findsOneWidget);
    await tester.tap(find.text(fr.safeboxShareSave));
    await tester.pumpAndSettle();
    enAttente = [];
    await tester.tap(find.text(fr.safeboxKeepSongs(5)));
    await tester.pumpAndSettle();
    expect(find.text(fr.safeboxReceivedPendingEmpty), findsOneWidget);
    expect(find.text(fr.safeboxReceivedTabPending), findsOneWidget, reason: 'plus de nombre');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Partager : seulement mes envois, et le chemin vers Reçus', (tester) async {
    await monter(tester, const SafeboxFolderScreen(folderId: 16, root: SafeboxRoot.partager));
    expect(find.byType(TabBar), findsNothing);
    expect(find.text(fr.safeboxShareSentInfo), findsOneWidget);
    await tester.tap(find.text(fr.safeboxReceivedMovedHere));
    await tester.pumpAndSettle();
    expect(find.textContaining(fr.safeboxReceivedTabKept), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
