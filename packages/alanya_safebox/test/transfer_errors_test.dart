// Les cinq défauts de transfert de l'audit du 14/12/2026 :
// 1. un bloc coupé par le réseau remonte comme une erreur réseau ;
// 2. une panne momentanée (5xx) est réessayée, envois et téléchargements ;
// 3. une fin d'envoi dont la réponse s'est perdue n'est pas renvoyée en entier ;
// 4. « Tout annuler » pendant la réservation libère l'espace réservé ;
// 5. une erreur imprévue met l'envoi en échec, la file continue.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FauxHttp implements SafeboxHttp {
  _FauxHttp(this.transferClient);
  @override
  final http.Client transferClient;
  @override
  Duration get stallTimeout => const Duration(seconds: 5);
  @override
  Future<dynamic> send(String method, String path, {Map<String, String>? query, Object? body}) async => {};
  @override
  SafeboxHttpException transferFailure(SafeboxTransferFailure kind, {int status = 0, String? code, Object? cause}) =>
      SafeboxHttpException(kind.name, status, code: code, cause: cause);
}

class _Magasin implements SafeboxJobStore {
  final cles = <String, Uint8List>{};
  @override
  Future<List<SafeboxUploadJob>> loadJobs() async => const [];
  @override
  Future<void> saveJobs(List<SafeboxUploadJob> jobs) async {}
  @override
  Future<Uint8List?> loadKey(String jobId) async => cles[jobId];
  @override
  Future<void> saveKey(String jobId, Uint8List key) async => cles[jobId] = key;
  @override
  Future<void> deleteKey(String jobId) async => cles.remove(jobId);
}

SafeboxFile _fichier(int id, String nom) => SafeboxFile.fromJson({
      'id': id,
      'folderId': 1,
      'name': nom,
      'family': 'documents',
      'plainBytes': 1,
      'storedBytes': 1,
      'cipherFormat': 'SBX1',
    });

/// Un serveur réglable : [bloc] décide du sort de chaque envoi de bloc.
class _Serveur implements SafeboxTransport {
  var _prochain = 1;
  final reserves = <int>[];
  final annules = <int>[];
  final termines = <int>[];
  final noms = <int, String>{};
  Future<void> Function(String nom)? bloc;
  Future<void>? reserveRetenue;
  SafeboxHttpException? etat;

  /// Fichiers déjà terminés côté serveur (fin d'envoi rejouable).
  final dejaAuCoffre = <int>{};

  @override
  Future<SafeboxUploadTicket> reserve({
    required int folderId,
    required String name,
    required String? mime,
    required int size,
    required int plainSize,
    required String cipherFormat,
    int? originalSize,
    bool compressed = false,
    String? quality,
    int previewSize = 0,
    Map<String, dynamic>? meta,
    String? sourceFp,
    String? clientRef,
  }) async {
    if (reserveRetenue != null) await reserveRetenue;
    final id = _prochain++;
    reserves.add(id);
    noms[id] = name;
    final n = safeboxBlockCount(plainSize, 8 << 20);
    return SafeboxUploadTicket(
      fileId: id,
      blockSize: 8 << 20,
      blockCount: n,
      size: size,
      blocks: [for (var i = 1; i <= n; i += 1) SafeboxSignedBlock(n: i, size: 0, url: '$name/$i')],
      preview: null,
      urlTtlSeconds: 3600,
    );
  }

  @override
  Future<void> putBlock(String url, Uint8List bytes, {void Function(int sent)? onProgress, Future<void>? cancel}) async {
    await bloc?.call(url.split('/').first);
    onProgress?.call(bytes.length);
  }

  @override
  Future<SafeboxFile> complete(int fileId, Uint8List key) async {
    if (!reserves.contains(fileId) && !dejaAuCoffre.contains(fileId)) {
      throw SafeboxHttpException('introuvable', 404, code: 'SAFEBOX_NOT_FOUND');
    }
    termines.add(fileId);
    return _fichier(fileId, noms[fileId] ?? 'ancien');
  }

  @override
  Future<SafeboxUploadStatus> status(int fileId) async {
    if (etat != null) throw etat!;
    return const SafeboxUploadStatus(blockCount: 0, received: [], missing: [], previewMissing: false);
  }

  @override
  Future<({List<SafeboxSignedBlock> blocks, SafeboxSignedBlock? preview})> urls(int fileId,
          {List<int> blocks = const [], bool preview = false}) async =>
      (blocks: [for (final n in blocks) SafeboxSignedBlock(n: n, size: 0, url: '${noms[fileId]}/$n')], preview: null);

  @override
  Future<void> cancel(int fileId) async => annules.add(fileId);
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('coffre_erreurs'));
  tearDown(() => tmp.deleteSync(recursive: true));

  SafeboxUploadJob envoi(String nom, {int? fileId}) {
    final f = File('${tmp.path}/$nom')..writeAsBytesSync(Uint8List(1024));
    final st = f.statSync();
    return SafeboxUploadJob(
      id: nom,
      folderId: 1,
      name: nom,
      mime: null,
      sourcePath: f.path,
      sourceSize: st.size,
      sourceModifiedMs: st.modified.millisecondsSinceEpoch,
      ownsSource: false,
      plainSize: st.size,
      originalSize: null,
      compressed: false,
      fileId: fileId,
      blockSize: fileId == null ? 0 : 8 << 20,
      blockCount: fileId == null ? 0 : 1,
    );
  }

  Future<void> attendre(bool Function() fini) async {
    for (var i = 0; i < 200 && !fini(); i += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(fini(), isTrue);
  }

  bool arrete(SafeboxUploadJob j) =>
      j.state != SafeboxUploadState.queued && j.state != SafeboxUploadState.running;

  group('1. bloc coupé par le réseau', () {
    for (final (nom, erreur) in [
      ('ClientException', http.ClientException('Connection reset')),
      ('SocketException', const SocketException('Network is unreachable')),
      ('HandshakeException', const HandshakeException('Connection terminated during handshake')),
    ]) {
      test('$nom : erreur réseau (statut 0), réessayée', () async {
        final api = SafeboxClient(_FauxHttp(MockClient((_) async => throw erreur)));
        await expectLater(
          api.putSafeboxBlock('https://stockage/bloc', Uint8List(10)),
          throwsA(isA<SafeboxHttpException>().having((e) => e.statusCode, 'statusCode', 0)),
        );
      });
    }

    test('téléchargement : poignée de main TLS ratée = erreur réseau', () async {
      final api = SafeboxClient(_FauxHttp(MockClient((_) async => throw const HandshakeException('coupé'))));
      await expectLater(
        api.getSafeboxBlock('https://stockage/bloc', onBytes: (_) {}),
        throwsA(isA<SafeboxHttpException>().having((e) => e.statusCode, 'statusCode', 0)),
      );
    });
  });

  test('5. erreur imprévue : l\'envoi passe en échec, le suivant part quand même', () async {
    final serveur = _Serveur()..bloc = (nom) async {
      if (nom == 'a.pdf') throw StateError('imprévu');
    };
    final m = SafeboxUploadManager(transport: serveur, store: _Magasin(), sleep: (_) async {}, parallelSmallFiles: 1);
    await m.enqueue(envoi('a.pdf'), safeboxNewFileKey());
    await m.enqueue(envoi('b.pdf'), safeboxNewFileKey());
    await attendre(() => m.jobs.every(arrete));
    final a = m.jobs.firstWhere((j) => j.id == 'a.pdf');
    expect(a.state, SafeboxUploadState.failed);
    expect(a.errorCode, 'SAFEBOX_UNEXPECTED');
    expect(m.jobs.firstWhere((j) => j.id == 'b.pdf').state, SafeboxUploadState.completed);
  });

  group('2. panne momentanée (5xx)', () {
    test('envoi : 503 deux fois puis accepté, terminé', () async {
      var essais = 0;
      final serveur = _Serveur()..bloc = (_) async {
        if (++essais <= 2) throw SafeboxHttpException('occupé', 503, code: 'SAFEBOX_BLOCK_REJECTED');
      };
      final m = SafeboxUploadManager(transport: serveur, store: _Magasin(), sleep: (_) async {});
      await m.enqueue(envoi('a.pdf'), safeboxNewFileKey());
      await attendre(() => arrete(m.jobs.single));
      expect(m.jobs.single.state, SafeboxUploadState.completed);
      expect(essais, 3);
    });

    test('envoi : panne qui dure, échec (pas d\'attente du réseau sans fin) ; refus 400 jamais réessayé', () async {
      var essais = 0;
      final serveur = _Serveur()..bloc = (nom) async {
        essais += 1;
        throw SafeboxHttpException('x', nom == 'a.pdf' ? 503 : 400, code: 'SAFEBOX_BLOCK_REJECTED');
      };
      final m = SafeboxUploadManager(transport: serveur, store: _Magasin(), sleep: (_) async {}, parallelSmallFiles: 1);
      await m.enqueue(envoi('a.pdf'), safeboxNewFileKey());
      await attendre(() => arrete(m.jobs.single));
      expect(m.jobs.single.state, SafeboxUploadState.failed);
      expect(essais, 5, reason: '1 + 4 nouveaux essais');
      essais = 0;
      await m.enqueue(envoi('b.pdf'), safeboxNewFileKey());
      await attendre(() => m.jobs.every(arrete));
      expect(essais, 1);
    });

    test('téléchargement : 503 puis le bloc', () async {
      final cle = safeboxNewFileKey();
      final clair = Uint8List.fromList(List.generate(1000, (i) => i % 251));
      final plan = safeboxPlanBlock(1, plainSize: clair.length, blockSize: 8 << 20);
      final chiffre = await safeboxEncryptBlock(cle, clair, plan);
      var essais = 0;
      final transport = _Lecture(
        lePlan: SafeboxDownloadPlan(
          file: _fichier(7, 'a.bin'),
          key: cle,
          blockSize: 8 << 20,
          blockCount: 1,
          blocks: [const SafeboxSignedBlock(n: 1, size: 0, url: 'b1')],
        ),
        bloc: () {
          if (++essais == 1) throw SafeboxHttpException('occupé', 503);
          return chiffre;
        },
      );
      final d = SafeboxDownloadManager(transport: transport, baseDir: () async => tmp, sleep: (_) async {});
      final f = SafeboxFile.fromJson({
        'id': 7, 'folderId': 1, 'name': 'a.bin', 'family': 'documents',
        'plainBytes': clair.length, 'storedBytes': chiffre.length, 'cipherFormat': 'SBX1',
      });
      final sortie = await d.fetch(f);
      expect(await sortie.readAsBytes(), clair);
      expect(essais, 2);
    });
  });

  test('3. reprise après une fin d\'envoi réussie dont la réponse s\'est perdue : pas de nouvel envoi', () async {
    final serveur = _Serveur()
      ..etat = SafeboxHttpException('introuvable', 404, code: 'SAFEBOX_NOT_FOUND')
      ..dejaAuCoffre.add(42);
    final m = SafeboxUploadManager(transport: serveur, store: _Magasin(), sleep: (_) async {});
    final termines = <SafeboxFile>[];
    m.completed.listen(termines.add);
    await m.enqueue(envoi('a.pdf', fileId: 42), safeboxNewFileKey());
    await attendre(() => arrete(m.jobs.single));
    expect(m.jobs.single.state, SafeboxUploadState.completed);
    expect(serveur.reserves, isEmpty, reason: 'rien renvoyé');
    expect(termines.single.id, 42);
  });

  test('3. reprise d\'un envoi abandonné côté serveur : il repart', () async {
    final serveur = _Serveur()..etat = SafeboxHttpException('introuvable', 404, code: 'SAFEBOX_NOT_FOUND');
    final m = SafeboxUploadManager(transport: serveur, store: _Magasin(), sleep: (_) async {});
    await m.enqueue(envoi('a.pdf', fileId: 42), safeboxNewFileKey());
    await attendre(() => arrete(m.jobs.single));
    expect(m.jobs.single.state, SafeboxUploadState.completed);
    expect(serveur.reserves, [1]);
  });

  test('4. « Tout annuler » pendant la réservation : l\'espace réservé est libéré', () async {
    final retenue = Completer<void>();
    final serveur = _Serveur()..reserveRetenue = retenue.future;
    final m = SafeboxUploadManager(transport: serveur, store: _Magasin(), sleep: (_) async {});
    await m.enqueue(envoi('a.pdf'), safeboxNewFileKey());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await m.cancelMany(['a.pdf']);
    expect(serveur.annules, isEmpty, reason: 'rien de réservé encore');
    retenue.complete();
    await attendre(() => serveur.annules.isNotEmpty);
    expect(serveur.annules, [1]);
    expect(serveur.termines, isEmpty);
    expect(m.jobs, isEmpty);
  });
}

class _Lecture implements SafeboxDownloadTransport {
  _Lecture({required this.lePlan, required this.bloc});
  final SafeboxDownloadPlan lePlan;
  final Uint8List Function() bloc;

  @override
  Future<SafeboxDownloadPlan> plan(int fileId) async => lePlan;
  @override
  Future<SafeboxDownloadPlan> sharePlan(int shareId, {int itemId = 0}) async => lePlan;
  @override
  Future<void> getBlock(String url, {int from = 0, required void Function(List<int> bytes) onBytes}) async =>
      onBytes(bloc().sublist(from));
  @override
  Future<Uint8List> getPreview(String url) async => Uint8List(0);
}
