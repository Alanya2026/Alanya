// Le vrai moteur (libmpv), sans son : passé si libmpv n'est pas installé.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:alanya_coffre/core/music_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

/// Un WAV de [secondes] : aucun outil à installer.
Uint8List _wav(int secondes) {
  const debit = 8000;
  final n = debit * secondes;
  final b = ByteData(44 + n);
  void txt(int o, String s) {
    for (var i = 0; i < s.length; i += 1) {
      b.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  txt(0, 'RIFF');
  b.setUint32(4, 36 + n, Endian.little);
  txt(8, 'WAVEfmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, debit, Endian.little);
  b.setUint32(28, debit, Endian.little);
  b.setUint16(32, 1, Endian.little);
  b.setUint16(34, 8, Endian.little);
  txt(36, 'data');
  b.setUint32(40, n, Endian.little);
  for (var i = 0; i < n; i += 1) {
    b.setUint8(44 + i, 128 + (60 * sin(i / 5)).round());
  }
  return b.buffer.asUint8List();
}

void main() {
  var moteur = true;
  try {
    MediaKit.ensureInitialized();
  } catch (_) {
    moteur = false;
  }
  final passer = moteur ? false : 'libmpv absent';
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('coffre_musique'));
  tearDown(() => tmp.deleteSync(recursive: true));

  MediaKitBackend creer() => MediaKitBackend(options: const {'ao': 'null'});

  test('une copie locale au nom compliqué se lit, et avance', () async {
    final f = File('${tmp.path}/Été & co #1 (100%).wav')..writeAsBytesSync(_wav(30));
    final m = creer();
    final positions = <Duration>[];
    final suivi = m.positions.listen(positions.add);
    expect((await m.open(f.path))?.inSeconds, 30);
    await m.play();
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(positions.last, greaterThan(const Duration(milliseconds: 500)));
    await suivi.cancel();
    await m.dispose();
  }, skip: passer);

  test('un fichier abîmé : une erreur, pas une lecture figée', () async {
    final f = File('${tmp.path}/faux.mp3')..writeAsBytesSync(Uint8List(5000));
    final m = creer();
    await expectLater(m.open(f.path), throwsA(isA<UnplayableException>()));
    // Et le moteur sert encore pour le suivant.
    final bon = File('${tmp.path}/bon.wav')..writeAsBytesSync(_wav(5));
    expect((await m.open(bon.path))?.inSeconds, 5);
    await m.dispose();
  }, skip: passer);

  test('un serveur qui met 7 secondes à répondre : la lecture attend', () async {
    final son = _wav(30);
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((r) async {
      try {
        await Future<void>.delayed(const Duration(seconds: 7));
        r.response.contentLength = son.length;
        r.response.add(son);
        await r.response.close();
      } catch (_) {}
    });
    final m = creer();
    expect((await m.open('http://127.0.0.1:${s.port}/a.wav'))?.inSeconds, 30);
    await m.dispose();
    await s.close(force: true);
  }, skip: passer, timeout: const Timeout(Duration(seconds: 40)));
}
