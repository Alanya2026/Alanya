// Double envoi (15/12/2026) : l'application ouverte et la tâche de fond
// d'Android reprenaient les mêmes envois gardés en même temps ; chaque fichier
// arrivait deux fois dans le coffre. La tâche de fond rend désormais la main
// ([SafeboxUploadManager.halt]) et le serveur ne crée qu'une réservation par
// envoi (référence de l'envoi), refusant un autre envoi du même contenu vers
// le même dossier.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter_test/flutter_test.dart';

/// Les préférences du téléphone, partagées par les deux moteurs Flutter.
class _Prefs implements SafeboxJobStore {
  final cles = <String, Uint8List>{};
  List<Map<String, dynamic>> brut = [];
  @override
  Future<List<SafeboxUploadJob>> loadJobs() async => [for (final j in brut) SafeboxUploadJob.fromJson(j)];
  @override
  Future<void> saveJobs(List<SafeboxUploadJob> jobs) async => brut = [for (final j in jobs) j.toJson()];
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
      'family': 'photos',
      'plainBytes': 1,
      'storedBytes': 1,
      'cipherFormat': 'SBX1',
    });

/// Le serveur, comme le vrai depuis le 15/12/2026 : une réservation par
/// référence d'envoi ; un autre envoi de la même empreinte refusé.
class _Serveur implements SafeboxTransport {
  var _prochain = 1;
  final parRef = <String, int>{};
  final empreintes = <String, int>{};
  final reserves = <int>[];
  final termines = <int>{};
  final noms = <int, String>{};
  final recus = <int, Set<int>>{};
  Duration lenteur = const Duration(milliseconds: 20);
  bool avecReference = true;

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
    final n = safeboxBlockCount(plainSize, 8 << 20);
    SafeboxUploadTicket ticket(int id, {bool resumed = false}) => SafeboxUploadTicket(
          fileId: id,
          blockSize: 8 << 20,
          blockCount: n,
          size: size,
          blocks: [for (var i = 1; i <= n; i += 1) SafeboxSignedBlock(n: i, size: 0, url: '$id/$i')],
          preview: null,
          urlTtlSeconds: 3600,
          resumed: resumed,
        );
    final deja = avecReference && clientRef != null ? parRef[clientRef] : null;
    if (deja != null) {
      if (termines.contains(deja)) {
        return SafeboxUploadTicket(
            fileId: deja, blockSize: 0, blockCount: 0, size: 0, blocks: const [], preview: null, urlTtlSeconds: 0,
            completed: true);
      }
      return ticket(deja, resumed: true);
    }
    final autre = sourceFp == null ? null : empreintes[sourceFp];
    if (autre != null && !termines.contains(autre)) {
      throw SafeboxHttpException('déjà en cours', 409, code: 'SAFEBOX_ALREADY_UPLOADING');
    }
    final id = _prochain++;
    reserves.add(id);
    noms[id] = name;
    if (clientRef != null) parRef[clientRef] = id;
    if (sourceFp != null) empreintes[sourceFp] = id;
    return ticket(id);
  }

  @override
  Future<void> putBlock(String url, Uint8List bytes, {void Function(int sent)? onProgress, Future<void>? cancel}) async {
    var coupe = false;
    await Future.any([
      Future<void>.delayed(lenteur),
      if (cancel != null) cancel.then((_) => coupe = true),
    ]);
    // Comme le vrai client : un bloc coupé lève une erreur réseau.
    if (coupe) throw SafeboxHttpException('coupé', 0);
    final [id, n] = url.split('/').map(int.parse).toList();
    recus.putIfAbsent(id, () => {}).add(n);
    onProgress?.call(bytes.length);
  }

  @override
  Future<SafeboxFile> complete(int fileId, Uint8List key) async {
    termines.add(fileId);
    return _fichier(fileId, noms[fileId] ?? '?');
  }

  @override
  Future<SafeboxUploadStatus> status(int fileId) async =>
      SafeboxUploadStatus(blockCount: 1, received: (recus[fileId] ?? {}).toList(), missing: const [], previewMissing: false);

  @override
  Future<({List<SafeboxSignedBlock> blocks, SafeboxSignedBlock? preview})> urls(int fileId,
          {List<int> blocks = const [], bool preview = false}) async =>
      (blocks: [for (final n in blocks) SafeboxSignedBlock(n: n, size: 0, url: '$fileId/$n')], preview: null);

  @override
  Future<void> cancel(int fileId) async {}
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('coffre_double'));
  tearDown(() => tmp.deleteSync(recursive: true));

  SafeboxUploadJob envoi(String nom, {String? fp}) {
    final f = File('${tmp.path}/$nom')..writeAsBytesSync(Uint8List(1024));
    final st = f.statSync();
    return SafeboxUploadJob(
      id: 'id-$nom',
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
      sourceFp: fp,
    );
  }

  Future<void> attendre(bool Function() fini) async {
    for (var i = 0; i < 300 && !fini(); i += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(fini(), isTrue);
  }

  bool tousFinis(SafeboxUploadManager m) => m.jobs.every((j) =>
      j.state != SafeboxUploadState.queued && j.state != SafeboxUploadState.running);

  test('la tâche de fond rend la main : envois arrêtés « en file », enregistrés, plus rien ne démarre', () async {
    final serveur = _Serveur()..lenteur = const Duration(seconds: 5);
    final prefs = _Prefs();
    final fond = SafeboxUploadManager(transport: serveur, store: prefs, sleep: (_) async {});
    for (final nom in ['a.jpg', 'b.jpg']) {
      unawaited(fond.enqueue(envoi(nom), safeboxNewFileKey()));
    }
    await attendre(() => serveur.reserves.length == 2);
    final debut = DateTime.now();
    await fond.halt();
    expect(DateTime.now().difference(debut), lessThan(const Duration(seconds: 2)), reason: 'blocs coupés tout de suite');
    expect(fond.jobs.map((j) => j.state), everyElement(SafeboxUploadState.queued));
    expect(prefs.brut.map((j) => j['fileId']), unorderedEquals([1, 2]), reason: 'réservations enregistrées pour l\'application');
    // Ajouté après : enregistré, jamais lancé ici.
    await fond.enqueue(envoi('c.jpg'), safeboxNewFileKey());
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(serveur.reserves.length, 2);
    expect(prefs.brut.length, 3);
  });

  test('passage de relais : l\'application reprend les mêmes réservations, un fichier chacun', () async {
    final serveur = _Serveur()..lenteur = const Duration(milliseconds: 300);
    final prefs = _Prefs();
    final fond = SafeboxUploadManager(transport: serveur, store: prefs, sleep: (_) async {});
    for (final nom in ['a.jpg', 'b.jpg', 'c.jpg']) {
      unawaited(fond.enqueue(envoi(nom), safeboxNewFileKey()));
    }
    await attendre(() => serveur.reserves.isNotEmpty);
    await fond.halt();
    final app = SafeboxUploadManager(transport: serveur, store: prefs, sleep: (_) async {});
    await app.resumeAll();
    await attendre(() => tousFinis(app));
    expect(serveur.reserves.length, 3, reason: 'trois photos, trois fichiers');
    expect(serveur.termines.length, 3);
  });

  test('sans relais (les deux en même temps) : le serveur ne crée qu\'une réservation par envoi', () async {
    final serveur = _Serveur();
    final prefs = _Prefs();
    final fond = SafeboxUploadManager(transport: serveur, store: prefs, sleep: (_) async {});
    for (final nom in ['a.jpg', 'b.jpg', 'c.jpg']) {
      await fond.enqueue(envoi(nom), safeboxNewFileKey());
    }
    final app = SafeboxUploadManager(transport: serveur, store: prefs, sleep: (_) async {});
    await app.resumeAll();
    await attendre(() => tousFinis(app) && tousFinis(fond));
    expect(serveur.reserves.length, 3);
    expect(serveur.termines.length, 3);
    expect(app.jobs.map((j) => j.state), everyElement(SafeboxUploadState.completed),
        reason: 'terminé ici ou ailleurs : terminé, pas en échec');
  });

  test('deux envois différents du même contenu : le second s\'efface sans erreur', () async {
    final serveur = _Serveur()..lenteur = const Duration(milliseconds: 200);
    final m = SafeboxUploadManager(transport: serveur, store: _Prefs(), sleep: (_) async {});
    final empreinte = 'f' * 64;
    await m.enqueue(envoi('a.jpg', fp: empreinte), safeboxNewFileKey());
    await attendre(() => serveur.reserves.length == 1);
    final copie = envoi('a2.jpg', fp: empreinte);
    await m.enqueue(copie, safeboxNewFileKey());
    await attendre(() => tousFinis(m));
    expect(serveur.reserves.length, 1);
    expect(m.jobs.where((j) => j.id == copie.id), isEmpty, reason: 'effacé, pas « en échec »');
    expect(m.jobs.single.state, SafeboxUploadState.completed);
  });
}
