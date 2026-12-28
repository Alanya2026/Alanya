//  La file d'attente, l'arrêt programmé et la reprise (28/12/2026).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter_test/flutter_test.dart';

class _Moteur implements SafeboxAudioBackend {
  final ouverts = <String>[];
  final sauts = <Duration>[];
  bool joue = false;
  final temps = StreamController<Duration>.broadcast(sync: true);
  final fins = StreamController<void>.broadcast(sync: true);
  final lectures = StreamController<bool>.broadcast(sync: true);

  @override
  Future<Duration?> open(String source) async {
    ouverts.add(source);
    return const Duration(minutes: 4);
  }

  @override
  Future<void> play() async => joue = true;
  @override
  Future<void> pause() async => joue = false;
  @override
  Future<void> seek(Duration position) async => sauts.add(position);
  @override
  Future<void> stop() async => joue = false;
  @override
  Stream<Duration> get positions => temps.stream;
  @override
  Stream<Duration> get durations => const Stream.empty();
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Stream<void> get completed => fins.stream;
  @override
  Stream<bool> get playingChanges => lectures.stream;
  @override
  Future<void> dispose() async {}
}

SafeboxFile _m(int id, {String family = 'audios'}) => SafeboxFile.fromJson({
      'id': id, 'folderId': 5, 'name': 'm$id.mp3', 'ext': 'mp3', 'family': family, 'plainBytes': 1000,
      'storedBytes': 1016, 'quality': 'original', 'cipherFormat': 'E2C1', 'alsoIn': [],
      'meta': {'title': 'Titre $id', 'artist': 'Elikia', 'durationMs': 98000},
    });

Future<void> _tour() async {
  for (var i = 0; i < 10; i += 1) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Moteur moteur;
  late List<int> demandes;
  SafeboxMusicPlayer lecteur() {
    moteur = _Moteur();
    demandes = [];
    return SafeboxMusicPlayer(
      source: (f) async {
        demandes.add(f.id);
        return '/coffre/${f.id}';
      },
      backend: () => moteur,
    );
  }

  List<int> suite(SafeboxMusicPlayer p) => [for (final f in p.upNext) f.id];

  group('file d\'attente', () {
    test('« Lire ensuite » passe devant, « Ajouter » à la fin ; les photos sont écartées', () async {
      final p = lecteur();
      await p.playQueue([_m(1), _m(2), _m(3)]);
      await p.playNext([_m(8), _m(9, family: 'photos')]);
      await p.addToQueue([_m(7)]);
      expect(p.current!.id, 1);
      expect(suite(p), [8, 2, 3, 7]);
      await p.next();
      expect(p.current!.id, 8);
    });

    test('« Lire ensuite » un morceau déjà à suivre : il change de place, sans doublon', () async {
      final p = lecteur();
      await p.playQueue([_m(1), _m(2), _m(3)]);
      await p.playNext([_m(3)]);
      expect(suite(p), [3, 2]);
    });

    test('rien en cours : la lecture commence', () async {
      final p = lecteur();
      await p.addToQueue([_m(1), _m(2)], title: 'Gospel');
      expect((p.current!.id, p.playing, p.queueTitle), (1, true, 'Gospel'));
    });

    test('déplacer, retirer, jouer tout de suite ; l\'ordre rangé survit à « Aléatoire »', () async {
      final p = lecteur();
      await p.playQueue([_m(1), _m(2), _m(3), _m(4), _m(5)]);
      p.moveUpNext(0, 2);
      expect(suite(p), [3, 4, 2, 5]);
      p.removeUpNext(1);
      expect(suite(p), [3, 2, 5]);
      p.toggleShuffle();
      p.toggleShuffle();
      expect(suite(p), [3, 2, 5]);
      await p.playUpNext(1);
      expect(p.current!.id, 2);
      expect(suite(p), [5]);
      await p.previous();
      expect(p.current!.id, 3);
      p.removeUpNext(9);
      p.moveUpNext(0, 9);
      expect(suite(p), [2, 5], reason: 'une place qui n\'existe pas ne change rien');
    });

    test('en aléatoire aussi : ajouter, déplacer, retirer gardent une file juste', () async {
      final p = lecteur();
      await p.playQueue([for (var i = 1; i <= 6; i += 1) _m(i)], shuffle: true);
      final actuel = p.current!.id;
      await p.playNext([_m(20)]);
      expect(suite(p).first, 20);
      p.moveUpNext(0, 3);
      expect(suite(p)[3], 20);
      p.removeUpNext(3);
      await p.addToQueue([_m(21)]);
      expect(suite(p).last, 21);
      expect({actuel, ...suite(p)}, {1, 2, 3, 4, 5, 6, 21});
      p.toggleShuffle();
      expect(p.current!.id, actuel);
      expect([for (final f in p.tracks) f.id], [1, 2, 3, 4, 5, 6, 21]);
    });
  });

  group('arrêt programmé', () {
    test('après une durée : pause, la file reste', () async {
      final p = lecteur();
      await p.playQueue([_m(1), _m(2)]);
      p.sleepIn(const Duration(milliseconds: 40));
      expect(p.sleepAt, isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect((p.playing, p.active, p.sleepAt), (false, true, null));
      expect(moteur.joue, isFalse);
    });

    test('annulé : la musique continue', () async {
      final p = lecteur();
      await p.playQueue([_m(1)]);
      p.sleepIn(const Duration(milliseconds: 40));
      p.cancelSleep();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(p.playing, isTrue);
    });

    test('fin du morceau : le suivant attend « Lecture »', () async {
      final p = lecteur();
      await p.playQueue([_m(1), _m(2)]);
      p.sleepAfterTrack();
      moteur.fins.add(null);
      await _tour();
      expect((p.current!.id, p.playing, p.sleepAtTrackEnd), (2, false, false));
      expect(moteur.ouverts, ['/coffre/1']);
      await p.togglePlay();
      expect(moteur.ouverts, ['/coffre/1', '/coffre/2']);
      expect(p.playing, isTrue);
    });
  });

  test('écouteurs débranchés : le bouton montre la pause, puis la reprise', () async {
    final p = lecteur();
    await p.playQueue([_m(1)]);
    moteur.lectures.add(false);
    expect(p.playing, isFalse);
    moteur.lectures.add(true);
    expect(p.playing, isTrue);
  });

  group('reprise', () {
    late Directory dossier;
    setUp(() async => dossier = await Directory.systemTemp.createTemp('coffre_reprise'));
    tearDown(() => dossier.delete(recursive: true));

    final recus = <int, SafeboxShareItem>{};
    SafeboxMusicMemory memoire(SafeboxMusicPlayer p, {int? compte}) => SafeboxMusicMemory(
          owner: () => compte,
          player: p,
          receivedItem: (id) => recus[id],
          rememberItem: (e) => recus[e.localId] = e,
          baseDir: () async => dossier,
        );

    /// Le temps que les fichiers s'écrivent.
    Future<void> ecrit() => Future<void>.delayed(const Duration(milliseconds: 200));

    test('la file, le morceau et la position reviennent, en pause, sans rien télécharger', () async {
      final e = SafeboxShareItem.fromJson(9, {
        'id': 91, 'position': 0, 'name': 'recu.mp3', 'ext': 'mp3', 'family': 'audios', 'plainBytes': 1000,
        'storedBytes': 1016, 'available': true, 'quality': 'original', 'meta': {'title': 'Reçu'},
      });
      recus[e.localId] = e;
      final a = lecteur();
      final ma = memoire(a);
      await a.playQueue([_m(1), e.asFile(), _m(3)], start: e.asFile(), title: 'Gospel');
      a.toggleRepeat();
      moteur.temps.add(const Duration(seconds: 42));
      await ecrit();
      await ma.close();

      final texte = await File('${dossier.path}/music/queue.json').readAsString();
      expect(texte, isNot(contains('/coffre/')), reason: 'aucune adresse');
      recus.clear();

      final b = lecteur();
      final mb = memoire(b);
      await mb.restore();
      expect(b.current!.id, e.localId);
      expect((b.playing, b.repeat, b.queueTitle), (false, true, 'Gospel'));
      expect(b.position, const Duration(seconds: 42));
      expect(safeboxTrackTitle(b.current!), 'Reçu');
      expect(suite(b), [3]);
      expect(recus[e.localId]!.shareId, 9, reason: 'on sait où le retrouver');
      expect(demandes, isEmpty);

      await b.resume();
      expect(moteur.sauts, [const Duration(seconds: 42)]);
      expect(b.playing, isTrue);
      await mb.close();
    });

    test('la file d\'un autre compte ne revient pas, et s\'efface', () async {
      final a = lecteur();
      final ma = memoire(a, compte: 1);
      await a.playQueue([_m(1), _m(2)], title: 'Gospel');
      await ecrit();
      await ma.close();
      final b = lecteur();
      await memoire(b, compte: 2).restore();
      expect(b.active, isFalse);
      expect(await File('${dossier.path}/music/queue.json').exists(), isFalse);
    });

    test('la sienne revient', () async {
      final a = lecteur();
      final ma = memoire(a, compte: 1);
      await a.playQueue([_m(1), _m(2)], title: 'Gospel');
      await ecrit();
      await ma.close();
      final b = lecteur();
      await memoire(b, compte: 1).restore();
      expect(b.queueTitle, 'Gospel');
    });

    test('fermer le lecteur oublie tout', () async {
      final a = lecteur();
      final ma = memoire(a);
      await a.playQueue([_m(1)]);
      await ecrit();
      expect(File('${dossier.path}/music/queue.json').existsSync(), isTrue);
      await a.stop();
      await ecrit();
      await ma.close();
      final b = lecteur();
      final mb = memoire(b);
      await mb.restore();
      expect(b.active, isFalse);
      await mb.close();
    });

    test('une position d\'une autre file, ou un fichier abîmé : on repart de rien', () async {
      final a = lecteur();
      final ma = memoire(a);
      await a.playQueue([_m(1), _m(2)]);
      await ecrit();
      await ma.close();
      final position = File('${dossier.path}/music/position.json');
      final j = jsonDecode(await position.readAsString()) as Map<String, dynamic>;
      for (final contenu in [jsonEncode({...j, 'version': 1}), '{abîmé', jsonEncode({...j, 'rank': 12})]) {
        await position.writeAsString(contenu);
        final b = lecteur();
        final mb = memoire(b);
        await mb.restore();
        expect(b.active, isFalse, reason: contenu);
        await mb.close();
      }
    });

    test('une musique déjà lancée n\'est pas remplacée', () async {
      final a = lecteur();
      final ma = memoire(a);
      await a.playQueue([_m(1)]);
      await ecrit();
      await ma.close();
      final b = lecteur();
      await b.playQueue([_m(5)]);
      final mb = memoire(b);
      await mb.restore();
      expect(b.current!.id, 5);
      await mb.close();
    });
  });
}
