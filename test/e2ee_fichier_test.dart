import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/core/e2ee/e2ee_charge.dart';
import 'package:talky_flutter/core/e2ee/e2ee_fichier.dart';

/// Format « AEM1 » des fichiers chiffrés : aller-retour, et refus de tout
/// fichier altéré, tronqué ou ouvert avec une autre clé.
void main() {
  late Directory dossier;
  setUp(() => dossier = Directory.systemTemp.createTempSync('e2ee_fichier_'));
  tearDown(() => dossier.deleteSync(recursive: true));

  Uint8List octets(int n) {
    final r = Random(n);
    return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
  }

  String chemin(String nom) => '${dossier.path}/$nom';

  for (final taille in [0, 1, 1000, kTailleBlocFichier - 1, kTailleBlocFichier, kTailleBlocFichier + 1, 3 * kTailleBlocFichier + 17]) {
    test('aller-retour de $taille octets', () async {
      final clair = octets(taille);
      File(chemin('a')).writeAsBytesSync(clair);
      final cle = nouvelleCleFichier();
      await chiffrerFichier(chemin('a'), chemin('a.aem'), cle);
      final chiffre = File(chemin('a.aem')).readAsBytesSync();
      expect(estFichierChiffre(chemin('a.aem')), isTrue);
      expect(estFichierChiffre(chemin('a')), isFalse);
      final blocs = taille == 0 ? 1 : (taille + kTailleBlocFichier - 1) ~/ kTailleBlocFichier;
      expect(chiffre.length, 12 + taille + 16 * blocs);
      await dechiffrerFichier(chemin('a.aem'), chemin('a.out'), cle);
      expect(File(chemin('a.out')).readAsBytesSync(), clair);
    });
  }

  Future<void> attendreRefus(Uint8List chiffre, Uint8List cle) async {
    File(chemin('x.aem')).writeAsBytesSync(chiffre);
    await expectLater(
      dechiffrerFichier(chemin('x.aem'), chemin('x.out'), cle),
      throwsA(isA<FichierIllisible>()),
    );
    expect(File(chemin('x.out')).existsSync(), isFalse, reason: 'rien de partiel');
    expect(File('${chemin('x.out')}.dechiffrement').existsSync(), isFalse);
  }

  test('un octet modifié : refusé', () async {
    File(chemin('a')).writeAsBytesSync(octets(2 * kTailleBlocFichier));
    final cle = nouvelleCleFichier();
    await chiffrerFichier(chemin('a'), chemin('a.aem'), cle);
    final chiffre = File(chemin('a.aem')).readAsBytesSync();
    chiffre[100000] ^= 1;
    await attendreRefus(chiffre, cle);
  });

  test('tronqué à une frontière de bloc : refusé (bit « dernier »)', () async {
    File(chemin('a')).writeAsBytesSync(octets(2 * kTailleBlocFichier + 5));
    final cle = nouvelleCleFichier();
    await chiffrerFichier(chemin('a'), chemin('a.aem'), cle);
    final chiffre = File(chemin('a.aem')).readAsBytesSync();
    await attendreRefus(Uint8List.sublistView(chiffre, 0, 12 + 2 * (kTailleBlocFichier + 16)), cle);
  });

  test('blocs permutés : refusés', () async {
    File(chemin('a')).writeAsBytesSync(octets(2 * kTailleBlocFichier));
    final cle = nouvelleCleFichier();
    await chiffrerFichier(chemin('a'), chemin('a.aem'), cle);
    final c = File(chemin('a.aem')).readAsBytesSync();
    const b = kTailleBlocFichier + 16;
    final permute = Uint8List.fromList([...c.sublist(0, 12), ...c.sublist(12 + b, 12 + 2 * b), ...c.sublist(12, 12 + b)]);
    await attendreRefus(permute, cle);
  });

  test('autre clé : refusé', () async {
    File(chemin('a')).writeAsBytesSync(octets(5000));
    await chiffrerFichier(chemin('a'), chemin('a.aem'), nouvelleCleFichier());
    await attendreRefus(File(chemin('a.aem')).readAsBytesSync(), nouvelleCleFichier());
  });

  test('deux chiffrements du même fichier diffèrent (préfixe de nonce aléatoire)', () async {
    File(chemin('a')).writeAsBytesSync(octets(100));
    final cle = nouvelleCleFichier();
    await chiffrerFichier(chemin('a'), chemin('1.aem'), cle);
    await chiffrerFichier(chemin('a'), chemin('2.aem'), cle);
    expect(File(chemin('1.aem')).readAsBytesSync(), isNot(File(chemin('2.aem')).readAsBytesSync()));
  });

  group('Charge : fichier joint', () {
    test('clé, nom et vignette font l\'aller-retour', () {
      final cle = base64Encode(nouvelleCleFichier());
      final c = ChargeE2ee(id: 'c1', conv: 3, media: MediaE2ee(cle: cle, nom: 'contrat.pdf', vignette: 'AAAA'));
      final lue = ChargeE2ee.lire(c.encoder(), clientIdAttendu: 'c1', convAttendue: 3);
      expect(lue.media?.cle, cle);
      expect(lue.media?.nom, 'contrat.pdf');
      expect(lue.media?.vignette, 'AAAA');
      expect(lue.texte, isNull);
    });

    test('clé mal formée : le message reste lisible, sans fichier', () {
      final brut = '${ChargeE2ee.prefixe}${jsonEncode({'v': 2, 'id': 'c1', 'conv': 3, 'texte': 'salut', 'media': {'k': 'AAAA'}})}';
      final lue = ChargeE2ee.lire(brut, clientIdAttendu: 'c1', convAttendue: 3);
      expect(lue.texte, 'salut');
      expect(lue.media, isNull);
    });

    test('rescellement : la clé de réactions ajoutée garde le fichier', () {
      final m = MediaE2ee(cle: base64Encode(nouvelleCleFichier()));
      final c = ChargeE2ee(id: 'c1', conv: 3, media: m).avecCleReactions('cr');
      expect(c.media?.cle, m.cle);
    });
  });
}
