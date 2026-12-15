import 'dart:io';
import 'dart:typed_data';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/talky_api_client.dart';

const _mio = 1 << 20;

/// Faux serveur : il tient la liste des blocs « reçus chez MEGA ».
class _FauxServeur implements SafeboxTransport {
  int prochainId = 100;
  int blockSize = _mio;
  final Map<int, ({int size, int plain, int preview})> envois = {};
  final Map<int, Set<int>> recus = {};
  final Set<int> apercus = {};
  final List<String> appels = [];

  /// Erreurs à lever, dans l'ordre, au prochain envoi de bloc.
  final List<TalkyException> erreursPut = [];

  /// Blocs en cours d'envoi, et le plus grand nombre vu en même temps.
  int enVol = 0;
  int enVolMax = 0;

  /// Temps que met un bloc à partir.
  Duration delai = const Duration(milliseconds: 20);
  TalkyException? erreurReserve;
  bool statusIntrouvable = false;
  int incompletUneFois = 0;
  bool annule = false;
  Map<String, dynamic>? derniereMeta;
  String? derniereEmpreinte;
  String? derniereQualite;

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
    appels.add('reserve');
    derniereMeta = meta;
    derniereEmpreinte = sourceFp;
    derniereQualite = quality;
    if (erreurReserve != null) throw erreurReserve!;
    final id = prochainId++;
    final n = safeboxBlockCount(plainSize, blockSize);
    envois[id] = (size: size, plain: plainSize, preview: previewSize);
    recus[id] = {};
    return SafeboxUploadTicket(
      fileId: id,
      blockSize: blockSize,
      blockCount: n,
      size: size,
      blocks: [for (var i = 1; i <= n; i += 1) SafeboxSignedBlock(n: i, size: 0, url: 'blk:$id:$i')],
      preview: previewSize > 0 ? SafeboxSignedBlock(n: 0, size: previewSize, url: 'apercu:$id') : null,
      urlTtlSeconds: 86400,
    );
  }

  @override
  Future<SafeboxUploadStatus> status(int fileId) async {
    appels.add('status');
    if (statusIntrouvable) throw TalkyException('introuvable', 404, code: 'SAFEBOX_NOT_FOUND');
    // Comme le serveur : un envoi inconnu (abandonné) répond 404.
    final e = envois[fileId];
    if (e == null) throw TalkyException('introuvable', 404, code: 'SAFEBOX_NOT_FOUND');
    final n = safeboxBlockCount(e.plain, blockSize);
    final r = recus[fileId]!;
    return SafeboxUploadStatus(
      blockCount: n,
      received: r.toList()..sort(),
      missing: [for (var i = 1; i <= n; i += 1) if (!r.contains(i)) i],
      previewMissing: e.preview > 0 && !apercus.contains(fileId),
    );
  }

  @override
  Future<({List<SafeboxSignedBlock> blocks, SafeboxSignedBlock? preview})> urls(
    int fileId, {
    List<int> blocks = const [],
    bool preview = false,
  }) async {
    appels.add('urls');
    return (
      blocks: [for (final n in blocks) SafeboxSignedBlock(n: n, size: 0, url: 'blk:$fileId:$n')],
      preview: preview ? SafeboxSignedBlock(n: 0, size: 0, url: 'apercu:$fileId') : null,
    );
  }

  @override
  Future<void> putBlock(String url, Uint8List bytes, {void Function(int sent)? onProgress, Future<void>? cancel}) async {
    appels.add('put $url');
    if (erreursPut.isNotEmpty) throw erreursPut.removeAt(0);
    final parts = url.split(':');
    final id = int.parse(parts[1]);
    if (parts[0] == 'apercu') {
      expect(bytes.length, envois[id]!.preview);
      apercus.add(id);
      return;
    }
    final n = int.parse(parts[2]);
    final plan = safeboxPlanBlock(n, plainSize: envois[id]!.plain, blockSize: blockSize);
    expect(bytes.length, plan.cipherLength, reason: 'bloc $n de la mauvaise taille');
    enVol += 1;
    if (enVol > enVolMax) enVolMax = enVol;
    // Le réseau prend son temps : les autres blocs ont le temps de partir.
    final coupe = await Future.any([
      Future<void>.delayed(delai).then((_) => false),
      if (cancel != null) cancel.then((_) => true),
    ]);
    enVol -= 1;
    // Coupé par la pause ou l'annulation : comme une requête interrompue.
    if (coupe) throw TalkyException('interrompu', 0);
    onProgress?.call(bytes.length);
    recus[id]!.add(n);
  }

  @override
  Future<SafeboxFile> complete(int fileId, Uint8List key) async {
    appels.add('complete');
    if (incompletUneFois > 0) {
      incompletUneFois -= 1;
      recus[fileId]!.remove(2);
      throw TalkyException('incomplet', 409, code: 'SAFEBOX_UPLOAD_INCOMPLETE');
    }
    // Comme le serveur : un envoi inconnu (abandonné) répond 404.
    final e = envois[fileId];
    if (e == null) throw TalkyException('introuvable', 404, code: 'SAFEBOX_NOT_FOUND');
    final n = safeboxBlockCount(e.plain, blockSize);
    expect(recus[fileId]!.length, n, reason: 'tous les blocs doivent être chez MEGA');
    if (e.preview > 0) expect(apercus, contains(fileId));
    return SafeboxFile(
      id: fileId, folderId: 1, name: 'f', ext: 'pdf', mime: null, family: SafeboxFamily.documents,
      plainBytes: e.plain, storedBytes: e.size, originalBytes: null, compressed: false,
      cipherFormat: kSafeboxCipherFormat, key: key, previewUrl: null,
    );
  }

  @override
  Future<void> cancel(int fileId) async {
    appels.add('cancel');
    annule = true;
  }
}

class _MemoireStore implements SafeboxJobStore {
  List<SafeboxUploadJob> gardes = [];
  final Map<String, Uint8List> cles = {};
  @override
  Future<List<SafeboxUploadJob>> loadJobs() async =>
      gardes.map((j) => SafeboxUploadJob.fromJson(j.toJson())).toList();
  @override
  Future<void> saveJobs(List<SafeboxUploadJob> jobs) async =>
      gardes = jobs.map((j) => SafeboxUploadJob.fromJson(j.toJson())).toList();
  @override
  Future<Uint8List?> loadKey(String jobId) async => cles[jobId];
  @override
  Future<void> saveKey(String jobId, Uint8List key) async => cles[jobId] = key;
  @override
  Future<void> deleteKey(String jobId) async => cles.remove(jobId);
}

final _reseau = TalkyException('réseau', 0);
final _cle = Uint8List.fromList(List<int>.generate(32, (i) => i));
Future<Uint8List> _fauxChiffrement(List<int> key, Uint8List plain, SafeboxBlockPlan plan) async =>
    Uint8List(plan.cipherLength);

void main() {
  late Directory dossier;
  late _FauxServeur serveur;
  late _MemoireStore store;
  final attentes = <Duration>[];

  setUp(() async {
    dossier = await Directory.systemTemp.createTemp('coffre_test');
    serveur = _FauxServeur();
    store = _MemoireStore();
    attentes.clear();
  });
  tearDown(() => dossier.delete(recursive: true));

  SafeboxUploadManager gestionnaire() => SafeboxUploadManager(
        transport: serveur,
        store: store,
        sleep: (d) async => attentes.add(d),
        encrypt: _fauxChiffrement,
      );

  /// 2,5 Mio : 3 blocs de 1 Mio chiffrés.
  Future<SafeboxUploadJob> travail({int taille = kSafeboxChunkPlainBytes * 2 + 1000, int apercu = 0, bool possede = false}) async {
    final f = File('${dossier.path}/source.bin');
    await f.writeAsBytes(Uint8List(taille));
    String? cheminApercu;
    if (apercu > 0) {
      cheminApercu = '${dossier.path}/apercu.bin';
      await File(cheminApercu).writeAsBytes(Uint8List(apercu));
    }
    final st = await f.stat();
    return SafeboxUploadJob(
      id: 'j1', folderId: 1, name: 'f.pdf', mime: 'application/pdf',
      sourcePath: f.path, sourceSize: st.size, sourceModifiedMs: st.modified.millisecondsSinceEpoch,
      ownsSource: possede, plainSize: taille, originalSize: null, compressed: false,
      quality: possede ? 'compressed' : 'original',
      previewPath: cheminApercu, previewSize: apercu,
    );
  }

  Future<SafeboxFile> attendreFin(SafeboxUploadManager m) => m.completed.first.timeout(const Duration(seconds: 10));

  Future<void> attendreEtat(SafeboxUploadManager m, SafeboxUploadState etat) async {
    for (var i = 0; i < 200; i += 1) {
      if (m.jobs.isNotEmpty && m.jobs.first.state == etat) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('état $etat jamais atteint (${m.jobs.map((j) => '${j.state} ${j.errorCode}')})');
  }

  test('envoi complet : réserve, 3 blocs, aperçu, fin ; la clé est oubliée', () async {
    final m = gestionnaire();
    final fin = attendreFin(m);
    await m.enqueue(await travail(apercu: 500, possede: true), _cle);
    final f = await fin;
    expect(f.id, 100);
    expect(serveur.derniereQualite, 'compressed', reason: 'le format choisi part au serveur');
    expect(serveur.recus[100], {1, 2, 3});
    expect(serveur.appels.where((a) => a.startsWith('put blk')).length, 3);
    expect(store.cles, isEmpty);
    expect(store.gardes, isEmpty);
    expect(File('${dossier.path}/source.bin').existsSync(), isFalse, reason: 'copie de compression supprimée');
    expect(m.jobs.single.progress, 1.0);
  });

  test('plusieurs blocs en vol : trois à la fois, jamais plus, et tous arrivent', () async {
    final m = gestionnaire();
    final fin = attendreFin(m);
    // 7 blocs.
    await m.enqueue(await travail(taille: kSafeboxChunkPlainBytes * 6 + 10), _cle);
    await fin;
    expect(serveur.recus[100], {1, 2, 3, 4, 5, 6, 7});
    expect(serveur.enVolMax, 3);
    expect(m.jobs.single.progress, 1.0);
  });

  test('coupures passagères : réessayées, puis l\'envoi aboutit', () async {
    serveur.erreursPut.addAll([_reseau, _reseau]);
    final m = gestionnaire();
    final fin = attendreFin(m);
    await m.enqueue(await travail(), _cle);
    await fin;
    expect(attentes, const [Duration(seconds: 2), Duration(seconds: 5)]);
    expect(serveur.recus[100], {1, 2, 3});
  });

  test('réseau absent pour de bon : « attend le réseau », puis reprise au retour', () async {
    serveur.erreursPut.addAll([_reseau, _reseau, _reseau, _reseau, _reseau]);
    final m = gestionnaire();
    await m.enqueue(await travail(), _cle);
    await attendreEtat(m, SafeboxUploadState.waitingNetwork);
    expect(m.jobs.first.errorCode, 'NETWORK');
    final fin = attendreFin(m);
    await m.resumeAll();
    await fin;
    expect(serveur.appels.where((a) => a == 'status').length, 1, reason: 'la reprise demande ce qui est arrivé');
    expect(serveur.appels.where((a) => a == 'reserve').length, 1, reason: 'pas de nouvelle réservation');
  });

  test('redémarrage de l\'application : seuls les blocs absents repartent', () async {
    final job = await travail();
    // Simule un arrêt après le bloc 1 : l'état gardé sur le téléphone le dit.
    final ticket = await serveur.reserve(
      folderId: 1, name: 'f.pdf', mime: null, size: job.storedSize, plainSize: job.plainSize,
      cipherFormat: kSafeboxCipherFormat,
    );
    serveur.recus[ticket.fileId]!.add(1);
    job
      ..fileId = ticket.fileId
      ..blockSize = ticket.blockSize
      ..blockCount = ticket.blockCount
      ..done.add(1);
    store.gardes = [job];
    store.cles['j1'] = _cle;
    serveur.appels.clear();

    final m2 = gestionnaire();
    final fin = attendreFin(m2);
    await m2.resumeAll();
    await fin;
    // Plusieurs blocs en vol : l'ordre d'arrivée n'est pas fixé.
    expect(serveur.appels.where((a) => a.startsWith('put')).toList(),
        unorderedEquals(['put blk:100:2', 'put blk:100:3']));
  });

  test('envoi abandonné côté serveur (404) : nouvelle réservation, tout repart', () async {
    final job = await travail();
    job
      ..fileId = 55
      ..blockSize = _mio
      ..blockCount = 3
      ..done.addAll([1, 2]);
    store.gardes = [job];
    store.cles['j1'] = _cle;
    serveur.statusIntrouvable = true;
    final m = gestionnaire();
    final fin = attendreFin(m);
    await m.resumeAll();
    final f = await fin;
    expect(f.id, 100);
    expect(serveur.recus[100], {1, 2, 3});
  });

  test('MEGA n\'a pas tout à la fin : le bloc manquant est renvoyé', () async {
    serveur.incompletUneFois = 1;
    final m = gestionnaire();
    final fin = attendreFin(m);
    await m.enqueue(await travail(), _cle);
    await fin;
    expect(serveur.appels.where((a) => a == 'put blk:100:2').length, 2);
  });

  test('adresse expirée (403) : une nouvelle, et le bloc passe', () async {
    serveur.erreursPut.add(TalkyException('expirée', 403, code: 'SAFEBOX_BLOCK_REJECTED'));
    final m = gestionnaire();
    final fin = attendreFin(m);
    await m.enqueue(await travail(), _cle);
    await fin;
    expect(serveur.appels, contains('urls'));
  });

  test('fichier d\'origine modifié pendant l\'envoi : arrêt, rien n\'est rechiffré', () async {
    final m = gestionnaire();
    final job = await travail();
    await File(job.sourcePath).writeAsBytes(Uint8List(job.plainSize + 1));
    await m.enqueue(job, _cle);
    await attendreEtat(m, SafeboxUploadState.failed);
    expect(m.jobs.first.errorCode, 'SAFEBOX_SOURCE_CHANGED');
    expect(serveur.appels, isEmpty);
  });

  test('espace plein : échec avec le code du serveur, pas de nouvel essai', () async {
    serveur.erreurReserve = TalkyException('plein', 409, code: 'SAFEBOX_QUOTA_EXCEEDED');
    final m = gestionnaire();
    await m.enqueue(await travail(), _cle);
    await attendreEtat(m, SafeboxUploadState.failed);
    expect(m.jobs.first.errorCode, 'SAFEBOX_QUOTA_EXCEEDED');
    expect(attentes, isEmpty);
  });

  test('annulation : le serveur libère l\'espace, la clé et la copie partent', () async {
    serveur.erreursPut.addAll(List.filled(5, _reseau));
    final m = gestionnaire();
    await m.enqueue(await travail(possede: true), _cle);
    await attendreEtat(m, SafeboxUploadState.waitingNetwork);
    await m.cancel('j1');
    expect(serveur.annule, isTrue);
    expect(store.cles, isEmpty);
    expect(m.jobs, isEmpty);
    expect(File('${dossier.path}/source.bin').existsSync(), isFalse);
  });

  test('« Tout annuler » : tous partent de la liste d\'un coup, le serveur libère ce qui était réservé', () async {
    serveur.erreursPut.addAll(List.filled(5, _reseau));
    final m = gestionnaire();
    await m.enqueue(await travail(possede: true), _cle);
    await attendreEtat(m, SafeboxUploadState.waitingNetwork);
    final attente = SafeboxUploadJob(
      id: 'j2', folderId: 1, name: 'b.bin', mime: null, sourcePath: '/x', sourceSize: 1,
      sourceModifiedMs: 0, ownsSource: false, plainSize: 10, originalSize: null, compressed: false,
    )..state = SafeboxUploadState.paused;
    await m.enqueue(attente, _cle);
    var notifications = 0;
    m.addListener(() => notifications += 1);
    await m.cancelMany(['j1', 'j2', 'inconnu']);
    expect(m.jobs, isEmpty);
    expect(notifications, 1, reason: 'une seule mise à jour de l\'écran');
    expect(serveur.appels.where((a) => a == 'cancel'), hasLength(1), reason: 'j2 n\'avait rien réservé');
    expect(store.cles, isEmpty);
    expect(store.gardes, isEmpty);
  });

  test('débit : mesuré sur les dernières secondes, oublié après une pause', () {
    final job = SafeboxUploadJob(
      id: 'v', folderId: 1, name: 'v.mp4', mime: null, sourcePath: '/x', sourceSize: 1,
      sourceModifiedMs: 0, ownsSource: false, plainSize: 8 << 20, originalSize: null, compressed: false,
    )..blockSize = 8 << 20;
    final t0 = DateTime(2026, 10, 31, 12);
    job.sampleSpeed(t0);
    expect(job.bytesPerSecond, isNull, reason: 'pas encore une seconde de mesure');
    job.inFlightBytes = 4 << 20;
    job.sampleSpeed(t0.add(const Duration(seconds: 2)));
    expect(job.bytesPerSecond, 2 << 20, reason: '4 Mio en 2 s');
    // Après une longue pause, la mesure repart de zéro.
    job.sampleSpeed(t0.add(const Duration(minutes: 5)));
    expect(job.bytesPerSecond, isNull);
  });

  test('format choisi : gardé avec l\'envoi, même après un redémarrage', () {
    final j = SafeboxUploadJob(
      id: 'q', folderId: 1, name: 'v.mp4', mime: null, sourcePath: '/x', sourceSize: 1,
      sourceModifiedMs: 0, ownsSource: true, plainSize: 1, originalSize: 5, compressed: true, quality: 'hd',
    );
    expect(SafeboxUploadJob.fromJson(j.toJson()).quality, 'hd');
    // Un envoi préparé avant le 24/10/2026 n'en avait pas.
    expect(SafeboxUploadJob.fromJson(j.toJson()..remove('quality')).quality, isNull);
  });

  test('pause pendant un bloc lent : prise en compte tout de suite, sans nouvel essai', () async {
    serveur.delai = const Duration(seconds: 30);
    final m = gestionnaire();
    await m.enqueue(await travail(), _cle);
    await attendreEtat(m, SafeboxUploadState.running);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final debut = DateTime.now();
    await m.pause(m.jobs.single.id);
    await attendreEtat(m, SafeboxUploadState.paused);
    expect(DateTime.now().difference(debut), lessThan(const Duration(seconds: 2)),
        reason: 'sans attendre la fin des blocs en vol');
    expect(attentes, isEmpty, reason: 'une coupure voulue n\'est pas réessayée');
    expect(serveur.recus[100], isEmpty);
  });

  test('pause : arrêt entre deux blocs, rien de perdu, puis reprise sans nouvelle réservation', () async {
    final m = gestionnaire();
    await m.enqueue(await travail(), _cle);
    await m.pause(m.jobs.single.id);
    await attendreEtat(m, SafeboxUploadState.paused);
    expect(serveur.appels.where((a) => a.startsWith('put blk')).length, lessThan(3));
    expect(m.busy, isFalse, reason: 'le service de premier plan peut s\'arrêter');
    final fin = attendreFin(m);
    await m.resume(m.jobs.single.id);
    await fin;
    expect(serveur.recus[100], {1, 2, 3});
    expect(serveur.appels.where((a) => a == 'reserve').length, 1);
  });

  test('pause d\'un envoi en attente : tout de suite ; gardée au redémarrage ; « tout reprendre »', () async {
    final m = gestionnaire();
    await m.pauseAll(); // rien à mettre en pause : sans effet
    final j = await travail();
    await m.enqueue(j, _cle);
    await m.pauseAll();
    await attendreEtat(m, SafeboxUploadState.paused);
    // Un redémarrage (resumeAll) ne relance pas ce que l'inscrit a mis en pause.
    await m.resumeAll();
    expect(m.jobs.single.state, SafeboxUploadState.paused);
    final fin = attendreFin(m);
    await m.resumePaused();
    await fin;
  });

  group('« Seulement en Wi-Fi » et empreinte de l\'original (lot 10)', () {
    var wifi = false;
    SafeboxUploadManager avecReseau() => SafeboxUploadManager(
          transport: serveur,
          store: store,
          sleep: (d) async => attentes.add(d),
          encrypt: _fauxChiffrement,
          unmetered: () async => wifi,
        );

    Future<SafeboxUploadJob> sauvegarde() async {
      final j = await travail();
      return SafeboxUploadJob(
        id: j.id, folderId: j.folderId, name: j.name, mime: j.mime, sourcePath: j.sourcePath,
        sourceSize: j.sourceSize, sourceModifiedMs: j.sourceModifiedMs, ownsSource: false,
        plainSize: j.plainSize, originalSize: null, compressed: false, quality: 'original',
        sourceFp: 'ab' * 32, wifiOnly: true, backupKey: 'g:42',
      );
    }

    test('sur données mobiles : attend le Wi-Fi, repart à son retour, avec l\'empreinte', () async {
      wifi = false;
      final m = avecReseau();
      await m.enqueue(await sauvegarde(), _cle);
      await attendreEtat(m, SafeboxUploadState.waitingWifi);
      expect(serveur.appels, isEmpty, reason: 'rien ne part sur les données mobiles');
      final gardes = store.gardes.single;
      expect([gardes.wifiOnly, gardes.backupKey, gardes.sourceFp], [true, 'g:42', 'ab' * 32]);
      wifi = true;
      final fin = attendreFin(m);
      await m.resumeWaitingWifi();
      await fin;
      expect(serveur.derniereEmpreinte, 'ab' * 32);
    });

    test('« Envoyer avec les données mobiles » lève la règle', () async {
      wifi = false;
      final m = avecReseau();
      await m.enqueue(await sauvegarde(), _cle);
      await attendreEtat(m, SafeboxUploadState.waitingWifi);
      final fin = attendreFin(m);
      await m.allowMobileData();
      await fin;
      expect(m.jobs.single.wifiOnly, isFalse);
    });

    test('un envoi ajouté par la tâche de fond apparaît en relisant', () async {
      final m = gestionnaire();
      await m.resumeAll();
      expect(m.jobs, isEmpty);
      store.gardes = [await sauvegarde()];
      await m.reload();
      expect(m.jobs.single.backupKey, 'g:42');
    });
  });
}
