import 'dart:convert';
import 'dart:typed_data';

import 'package:talky_flutter/core/e2ee/e2ee_groupe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

void main() {
  final alice = generateIdentityKeyPair();
  final bob = generateIdentityKeyPair();
  final eve = generateIdentityKeyPair();
  Uint8List pub(IdentityKeyPair k) => k.getPublicKey().serialize();
  const ctx = ContexteGroupe(conv: 42, version: 1, expediteur: 10, appareil: 264);

  group('message de groupe', () {
    test('aller-retour', () async {
      final cle = genererCleGroupe();
      final c = await chiffrerMessageGroupe('{"id":"x","t":"salut"}', cle, ctx, alice);
      expect(base64Decode(c.corps)[0], kFormatGroupe);
      expect(await dechiffrerMessageGroupe(c.corps, cle, ctx, pub(alice)), '{"id":"x","t":"salut"}');
    });

    test('mauvais signataire refusé', () async {
      final cle = genererCleGroupe();
      final c = await chiffrerMessageGroupe('a', cle, ctx, eve);
      expect(() => dechiffrerMessageGroupe(c.corps, cle, ctx, pub(alice)), throwsA(isA<GroupeInvalide>()));
    });

    test('contexte déplacé refusé (autre groupe, version, expéditeur, appareil)', () async {
      final cle = genererCleGroupe();
      final c = await chiffrerMessageGroupe('a', cle, ctx, alice);
      for (final autre in const [
        ContexteGroupe(conv: 43, version: 1, expediteur: 10, appareil: 264),
        ContexteGroupe(conv: 42, version: 2, expediteur: 10, appareil: 264),
        ContexteGroupe(conv: 42, version: 1, expediteur: 11, appareil: 264),
        ContexteGroupe(conv: 42, version: 1, expediteur: 10, appareil: 265),
      ]) {
        expect(() => dechiffrerMessageGroupe(c.corps, cle, autre, pub(alice)), throwsA(isA<GroupeInvalide>()));
      }
    });

    test('mauvaise clé refusée', () async {
      final c = await chiffrerMessageGroupe('a', genererCleGroupe(), ctx, alice);
      expect(() => dechiffrerMessageGroupe(c.corps, genererCleGroupe(), ctx, pub(alice)),
          throwsA(isA<GroupeInvalide>()));
    });

    test('un octet changé refusé', () async {
      final cle = genererCleGroupe();
      final c = await chiffrerMessageGroupe('abc', cle, ctx, alice);
      final b = base64Decode(c.corps);
      b[20] ^= 1;
      expect(() => dechiffrerMessageGroupe(base64Encode(b), cle, ctx, pub(alice)), throwsA(isA<GroupeInvalide>()));
    });
  });

  group('trousseau et boîte', () {
    const cb = ContexteBoite(conv: 42, destinataire: 255, destinataireAppareil: 262, deposant: 10, deposantAppareil: 264);
    test('boîte : aller-retour, trousseau relu', () async {
      final v = [VersionCle(n: 1, cle: genererCleGroupe(), creeLe: 1), VersionCle(n: 2, cle: genererCleGroupe(), creeLe: 2)];
      final boite = await scellerBoite(ecrireTrousseau(42, v), pub(bob), cb, alice);
      final lu = lireTrousseau(await ouvrirBoite(boite, bob, cb, pub(alice)), 42);
      expect(lu.map((x) => x.n), [1, 2]);
      expect(base64Encode(lu[1].cle), base64Encode(v[1].cle));
    });

    test('boîte : autre destinataire, autre déposant, autre contexte refusés', () async {
      final boite = await scellerBoite(ecrireTrousseau(42, [VersionCle(n: 1, cle: genererCleGroupe(), creeLe: 1)]), pub(bob), cb, alice);
      expect(() => ouvrirBoite(boite, eve, cb, pub(alice)), throwsA(isA<GroupeInvalide>()));
      expect(() => ouvrirBoite(boite, bob, cb, pub(eve)), throwsA(isA<GroupeInvalide>()));
      const ailleurs = ContexteBoite(conv: 42, destinataire: 255, destinataireAppareil: 999, deposant: 10, deposantAppareil: 264);
      expect(() => ouvrirBoite(boite, bob, ailleurs, pub(alice)), throwsA(isA<GroupeInvalide>()));
    });

    test('trousseau d\'un autre groupe refusé', () {
      final t = ecrireTrousseau(42, [VersionCle(n: 1, cle: genererCleGroupe(), creeLe: 1)]);
      expect(() => lireTrousseau(t, 43), throwsA(isA<GroupeInvalide>()));
    });

    test('fusion : ajoute, refuse une clé remplacée', () {
      final k1 = VersionCle(n: 1, cle: genererCleGroupe(), creeLe: 1);
      final k2 = VersionCle(n: 2, cle: genererCleGroupe(), creeLe: 2);
      expect(fusionnerTrousseau([k1], [k1, k2]).map((v) => v.n), [1, 2]);
      expect(() => fusionnerTrousseau([k1], [VersionCle(n: 1, cle: genererCleGroupe(), creeLe: 1)]),
          throwsA(isA<GroupeInvalide>()));
    });
  });
}
