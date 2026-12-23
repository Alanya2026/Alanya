import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/e2ee/e2ee_verrou_processus.dart';

/// Un isolate qui prend le verrou [tours] fois et signale chaque entrée et
/// chaque sortie au témoin.
Future<void> _disputer((SendPort, String, String, int) args) async {
  final (temoin, nom, qui, tours) = args;
  final verrou = VerrouProcessus(nom: nom, intervalle: const Duration(milliseconds: 2));
  for (var i = 0; i < tours; i++) {
    await verrou.tenir(() async {
      temoin.send('$qui+');
      await Future<void>.delayed(const Duration(milliseconds: 3));
      temoin.send('$qui-');
    });
  }
  temoin.send('$qui:fini');
}

/// Un isolate qui prend le verrou puis meurt sans le rendre.
Future<void> _mourirVerrouEnMain((SendPort, String) args) async {
  final (temoin, nom) = args;
  final port = ReceivePort();
  final pris = IsolateNameServer.registerPortWithName(port.sendPort, nom);
  temoin.send(pris);
  // Sortie brutale : ni `finally`, ni libération.
  Isolate.exit();
}

void main() {
  test('deux isolates se disputent le verrou : jamais deux dedans à la fois', () async {
    const nom = 'test.verrou.exclusion';
    const tours = 15;
    final temoin = ReceivePort();
    final evenements = <String>[];
    final finis = Completer<void>();
    var fini = 0;
    temoin.listen((m) {
      evenements.add(m as String);
      if (m.endsWith(':fini') && ++fini == 2) finis.complete();
    });

    await Isolate.spawn(_disputer, (temoin.sendPort, nom, 'A', tours));
    await Isolate.spawn(_disputer, (temoin.sendPort, nom, 'B', tours));
    await finis.future.timeout(const Duration(seconds: 60));
    temoin.close();

    final passages = evenements.where((e) => !e.endsWith(':fini')).toList();
    expect(passages.length, 4 * tours);
    String? dedans;
    for (final e in passages) {
      final qui = e.substring(0, 1);
      if (e.endsWith('+')) {
        expect(dedans, isNull, reason: '$qui entre pendant que $dedans est dedans');
        dedans = qui;
      } else {
        expect(dedans, qui);
        dedans = null;
      }
    }
    expect(IsolateNameServer.lookupPortByName(nom), isNull, reason: 'verrou rendu');
  });

  test('un détenteur mort est repris après un ping sans réponse', () async {
    const nom = 'test.verrou.mort';
    final temoin = ReceivePort();
    final pris = temoin.first;
    await Isolate.spawn(_mourirVerrouEnMain, (temoin.sendPort, nom));
    expect(await pris, isTrue);
    expect(IsolateNameServer.lookupPortByName(nom), isNotNull, reason: 'le nom reste pris après la mort');

    final verrou = VerrouProcessus(
      nom: nom,
      patience: const Duration(milliseconds: 200),
      delaiPing: const Duration(milliseconds: 200),
    );
    final debut = DateTime.now();
    final r = await verrou.tenir(() async => 'dedans').timeout(const Duration(seconds: 10));
    expect(r, 'dedans');
    expect(DateTime.now().difference(debut), lessThan(const Duration(seconds: 5)));
    expect(IsolateNameServer.lookupPortByName(nom), isNull);
  });

  test('un détenteur vivant n\'est pas dépossédé ; l\'échéance fait abandonner', () async {
    const nom = 'test.verrou.vivant';
    final verrou = VerrouProcessus(
      nom: nom,
      intervalle: const Duration(milliseconds: 10),
      patience: const Duration(milliseconds: 100),
      delaiPing: const Duration(milliseconds: 100),
    );
    final relache = Completer<void>();
    final detenteur = verrou.tenir(() => relache.future);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    await expectLater(
      verrou.tenir(
        () async => fail('ne doit pas entrer'),
        echeance: DateTime.now().add(const Duration(milliseconds: 600)),
      ),
      throwsA(isA<TimeoutException>()),
    );
    // Toujours au même détenteur malgré plusieurs pings.
    expect(IsolateNameServer.lookupPortByName(nom), isNotNull);

    relache.complete();
    await detenteur;
    expect(await verrou.tenir(() async => 2), 2);
  });
}
