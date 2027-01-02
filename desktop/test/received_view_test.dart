// Reçus sur PC (28/12/2026) : ce qui n'est pas encore gardé, ce qui l'est,
// garder une partie, ranger ailleurs et annuler.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alanya_coffre/browse/actions.dart';
import 'package:alanya_coffre/browse/folder_view.dart';
import 'package:alanya_coffre/core/desktop_api.dart';
import 'package:alanya_coffre/core/session.dart';
import 'package:alanya_coffre/core/session_store.dart';
import 'package:alanya_coffre/core/settings.dart';
import 'package:alanya_coffre/core/vault.dart';
import 'package:alanya_coffre/l10n/app_localizations.dart';
import 'package:alanya_coffre/ui/common.dart';
import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Envois implements SafeboxJobStore {
  @override
  Future<List<SafeboxUploadJob>> loadJobs() async => const [];
  @override
  Future<void> saveJobs(List<SafeboxUploadJob> jobs) async {}
  @override
  Future<Uint8List?> loadKey(String jobId) async => null;
  @override
  Future<void> saveKey(String jobId, Uint8List key) async {}
  @override
  Future<void> deleteKey(String jobId) async {}
}

class _Moteur implements SafeboxAudioBackend {
  final _fini = StreamController<void>.broadcast();
  final _temps = StreamController<Duration>.broadcast();
  @override
  Future<Duration?> open(String source) async => const Duration(minutes: 3);
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop() async {}
  @override
  Stream<Duration> get positions => _temps.stream;
  @override
  Stream<Duration> get durations => _temps.stream;
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Stream<void> get completed => _fini.stream;
  @override
  Stream<bool> get playingChanges => const Stream.empty();
  @override
  Future<void> dispose() async {}
}

const _recus = 8;
const _paul = {'id': 5, 'name': 'Paul'};

Map<String, dynamic> _envoi(int id, String nom, {Map<String, int> familles = const {'audios': 3}, int dossiers = 0, bool noSave = false}) => {
      'id': id,
      'conversationId': 3,
      'senderId': 5,
      'kind': 'batch',
      'name': nom,
      'family': familles.keys.first,
      'families': familles,
      'count': familles.values.fold(0, (s, n) => s + n),
      'folderCount': dossiers,
      'plainBytes': 9 << 20,
      'available': true,
      'isSender': false,
      'noSave': noSave,
      'sender': _paul,
      'createdAt': '2026-12-27T10:00:00Z',
    };

Map<String, dynamic> _element(int id, String nom, List<String> chemin, {int octets = 3 << 20}) => {
      'id': id,
      'position': id,
      'name': nom,
      'ext': 'mp3',
      'family': 'audios',
      'plainBytes': octets,
      'storedBytes': octets,
      'available': true,
      'path': chemin,
    };

void main() {
  late Directory tmp;
  late Vault vault;
  late List<String> appels;
  late List<(SafeboxRoot, int)> ailleurs;
  late List<Map<String, dynamic>> elements;
  var libre = 100 << 20;

  /// Le serveur refuse de déplacer le dossier 61.
  var bloque = false;
  var lectureSeule = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('coffre_recus');
    appels = [];
    ailleurs = [];
    libre = 100 << 20;
    lectureSeule = false;
    elements = [
      _element(1, 'Intro.mp3', const []),
      _element(2, 'Louange.mp3', const ['Gospel']),
      _element(3, 'Grace.mp3', const ['Gospel']),
    ];
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Map<String, dynamic> dossier(int id, String? nom, {int? parent = _recus, String racine = 'recus', bool recu = false}) => {
        'id': id,
        'parentId': parent,
        'root': racine,
        'name': nom,
        'depth': parent == null ? 0 : 1,
        if (recu) ...{
          'summary': {'folders': 2, 'files': 21, 'plainBytes': 92 << 20, 'families': {'audios': 21}},
          'received': {'shareId': 40, 'conversationId': 3, 'sender': _paul, 'sentAt': '2026-12-20T10:00:00Z'},
        },
      };

  Object? repondre(http.Request req) {
    final chemin = req.url.path.replaceFirst('/api/safebox', '');
    if (req.method != 'GET') appels.add('${req.method} $chemin ${req.body}');
    return switch ((req.method, chemin)) {
      ('GET', '' || '/') => {
          'readOnly': lectureSeule,
          'quota': {'quotaBytes': 200 << 20, 'usedBytes': (200 << 20) - libre},
          'roots': [
            for (final (i, r) in const ['photos', 'videos', 'audios', 'documents', 'musique', 'albums', 'partager', 'recus'].indexed)
              {'root': r, 'id': i + 1},
          ],
          'limits': <String, dynamic>{},
        },
      ('GET', '/shares/received') => {
          'shares': [
            _envoi(50, 'Ma musique', dossiers: 1),
            _envoi(51, 'Mariage', familles: const {'photos': 12}, noSave: true),
          ],
        },
      ('GET', '/shares/50/items') => {'items': elements},
      ('GET', '/folders/$_recus') => {
          'folder': dossier(_recus, null, parent: null),
          'breadcrumbs': <Object>[],
          'folders': [dossier(60, 'Makossa', recu: true)],
          'files': <Object>[],
        },
      ('GET', '/folders/5') => {
          'folder': dossier(5, null, parent: null, racine: 'musique'),
          'breadcrumbs': <Object>[],
          'folders': <Object>[],
          'files': <Object>[],
        },
      ('POST', '/shares/50/save') => {'folder': dossier(61, 'Ma musique'), 'files': 1},
      ('PATCH', '/folders/61') when bloque => null,
      ('PATCH', '/folders/61') => dossier(61, 'Zouk', parent: (jsonDecode(req.body) as Map)['parentId'] as int, racine: 'musique'),
      ('PATCH', '/folders/60') => dossier(60, 'Makossa', parent: (jsonDecode(req.body) as Map)['parentId'] as int, racine: 'musique'),
      _ => null,
    };
  }

  Future<void> monter(WidgetTester tester) async {
    final api = DesktopApi(
      store: SessionStore(),
      client: MockClient((req) async {
        final r = repondre(req);
        return http.Response(jsonEncode(r ?? {'error': 'absent'}), r == null ? 404 : 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    )..setTokens(access: 'a', refresh: 'r');
    vault = Vault(api, baseDir: () async => tmp, jobStore: _Envois(), audioBackend: _Moteur.new);
    await tester.runAsync(vault.refresh);
    tester.view.physicalSize = const Size(1360, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
      session: Session(api: api, store: SessionStore()),
      locale: LocaleSetting(),
      vault: vault,
      child: MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: FolderView(
            root: SafeboxRoot.recus,
            folderId: _recus,
            onOpenFolder: (_) {},
            onOpenElsewhere: (r, id) => ailleurs.add((r, id)),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  /// La fenêtre s'ouvre ; la roue de la ligne, derrière, tourne toujours.
  Future<void> ouvrirGarder(WidgetTester tester) async {
    await tester.tap(find.text('Garder'));
    for (var i = 0; i < 5; i += 1) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> demonter(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    vault.dispose();
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('les envois en attente, puis ce qui est gardé ; rien ne s\'y dépose', (tester) async {
    await monter(tester);
    expect(find.text('Pas encore gardés'), findsOneWidget);
    expect(find.text('1 liste · 3 morceaux · 9 Mo'), findsOneWidget);
    expect(find.text('Gardés dans mon coffre'), findsOneWidget);
    expect(find.text('2 listes · 21 morceaux · 92 Mo'), findsOneWidget);
    expect(find.textContaining('Reçu de Paul'), findsNWidgets(3));
    expect(find.text('Écouter'), findsNWidgets(2), reason: 'l\'envoi et le dossier gardé');
    // Des photos protégées : ni Voir ni Garder sur un PC.
    expect(find.textContaining('À ouvrir sur votre téléphone'), findsOneWidget);
    expect(find.text('Voir'), findsNothing);
    expect(find.text('Garder'), findsOneWidget);
    expect(find.text('Ajouter'), findsNothing);
    expect(find.text('Nouveau dossier'), findsNothing);
    await demonter(tester);
  });

  testWidgets('écouter sans garder : l\'envoi se joue dans l\'ordre de l\'expéditeur', (tester) async {
    await monter(tester);
    await tester.tap(find.text('Écouter').first);
    await tester.pump();
    await tester.pump();
    final liste = [vault.music.current!, ...vault.music.upNext];
    expect(liste.map((f) => f.name), ['Intro.mp3', 'Louange.mp3', 'Grace.mp3']);
    expect(liste.every((f) => f.id < 0), isTrue);
    expect(vault.music.queueTitle, 'Ma musique');
    expect(appels, isEmpty, reason: 'rien n\'a été gardé');
    await demonter(tester);
  });

  testWidgets('lecture seule : « Garder » explique, rien ne part au serveur', (tester) async {
    lectureSeule = true;
    await monter(tester);
    await ouvrirGarder(tester);
    expect(find.text('Votre coffre est en lecture seule'), findsOneWidget);
    expect(find.text('Garder 3 morceaux'), findsNothing);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    expect(appels, isEmpty);
    await demonter(tester);
  });

  testWidgets('garder une partie seulement', (tester) async {
    await monter(tester);
    await ouvrirGarder(tester);
    expect(find.text('Garder 3 morceaux'), findsOneWidget);
    expect(find.text('9 Mo à ajouter · 100 Mo libres'), findsOneWidget);
    await tester.tap(find.text('Gospel'));
    await tester.pump();
    await tester.tap(find.text('Garder 1 morceau'));
    await tester.pumpAndSettle();
    expect(appels, ['POST /shares/50/save {"into":"recus","itemIds":[1]}']);
    expect(find.text('« Ma musique » est dans Reçus'), findsOneWidget);
    await demonter(tester);
  });

  testWidgets('pas assez de place : ce qu\'il manque, et décocher suffit', (tester) async {
    libre = 4 << 20;
    await monter(tester);
    await ouvrirGarder(tester);
    expect(find.text('Il manque 5 Mo'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Garder 3 morceaux')).onPressed, isNull);
    await tester.tap(find.text('Gospel'));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Garder 1 morceau')).onPressed, isNotNull);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(appels, isEmpty);
    await demonter(tester);
  });

  testWidgets('ranger dans Musique, puis annuler', (tester) async {
    await monter(tester);
    await tester.tap(find.text('Déplacer…'));
    await tester.pumpAndSettle();
    expect(find.text('Conseillé'), findsOneWidget);
    expect(find.text('Des photos seulement'), findsOneWidget);
    await tester.tap(find.text('Musique'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Déplacer ici'));
    await tester.pumpAndSettle();
    expect(appels, ['PATCH /folders/60 {"parentId":5}']);
    expect(find.text('Rangé dans Musique'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(appels.last, 'PATCH /folders/60 {"parentId":$_recus}');
    expect(find.text('Remis à sa place'), findsOneWidget);
    await demonter(tester);
  });

  testWidgets('déplacement coupé au milieu : dit ce qui est parti, « Annuler » ne ramène que cela', (tester) async {
    addTearDown(() => bloque = false);
    bloque = true;
    await monter(tester);
    final ctx = tester.element(find.byType(FolderView));
    SafeboxFolder d(int id) => SafeboxFolder.fromJson(dossier(id, 'D$id', recu: true));
    final fini = moveItems(ctx, root: SafeboxRoot.recus, currentFolderId: _recus, files: const [], folders: [d(60), d(61)]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Musique'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Déplacer ici'));
    await tester.pumpAndSettle();
    expect(await fini, isTrue);
    expect(find.textContaining('Déjà déplacés vers Musique : 1 sur 2.'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(appels, [
      'PATCH /folders/60 {"parentId":5}', 'PATCH /folders/61 {"parentId":5}', 'PATCH /folders/60 {"parentId":$_recus}',
    ]);
    expect(find.text('Remis à sa place'), findsOneWidget);
    await demonter(tester);
  });

  testWidgets('« Ouvrir » après un déplacement mène au bon endroit', (tester) async {
    await monter(tester);
    await tester.tap(find.text('Déplacer…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Musique'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Déplacer ici'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(SnackBar), matching: find.text('Ouvrir')));
    await tester.pumpAndSettle();
    expect(ailleurs, [(SafeboxRoot.musique, 5)]);
    await demonter(tester);
  });
}
