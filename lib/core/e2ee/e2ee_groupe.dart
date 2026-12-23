/// Chiffrement de bout en bout des GROUPES : le trousseau.
///
/// ── Le principe ──
///
///   · une clé de groupe par VERSION, 32 octets tirés au hasard par l'appareil
///     d'un administrateur ; les versions sont indépendantes (aucune ne se
///     déduit d'une autre : un exclu qui garde v1 ne calcule pas v2) ;
///   · un message est chiffré UNE fois (AES-256-GCM, nonce aléatoire), collé à
///     son contexte par des données associées, et SIGNÉ par la clé d'identité
///     de l'appareil expéditeur (XEdDSA) — tous les membres ont la même clé,
///     sans signature n'importe lequel écrirait au nom d'un autre ;
///   · le trousseau (toutes les versions) est déposé sur le serveur dans une
///     BOÎTE par appareil membre, scellée pour la clé d'identité de cet
///     appareil (X25519 éphémère + HKDF + AES-GCM) et signée par le déposant.
///     L'appareil la relit quand il veut, sans administrateur en ligne.
///
/// Le serveur ne voit ni clé ni texte ; il numérote les versions et refuse un
/// message qui n'est pas à la version courante.
///
/// Dart pur, sans Flutter : se teste hors de l'application.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

/// Format d'un message de groupe (premier octet du corps).
const int kFormatGroupe = 0x01;

/// Format d'une boîte (premier octet).
const int kFormatBoite = 0x01;

const int _tailleCle = 32;
const int _tailleNonce = 12;
const int _tailleEtiquette = 16;
const int _tailleSignature = 64;
const int _taillePublique = 33;

const String _infoBoite = 'alanya-boite-v1';

/// Un corps, une boîte ou un trousseau refusé : on le dit, on ne devine pas.
class GroupeInvalide implements Exception {
  const GroupeInvalide(this.raison);
  final String raison;
  @override
  String toString() => 'GroupeInvalide($raison)';
}

/// Une version de la clé du groupe.
class VersionCle {
  const VersionCle({required this.n, required this.cle, required this.creeLe});
  final int n;
  final Uint8List cle;

  /// Millisecondes depuis 1970.
  final int creeLe;

  Map<String, Object> versJson() => {'n': n, 'cle': base64Encode(cle), 'le': creeLe};
}

/// Ce qui lie un message à SA place : le serveur ne peut ni le déplacer vers
/// un autre groupe, ni l'attribuer à un autre membre ou appareil, ni le servir
/// sous une autre version. Le message lui-même est désigné dans la charge
/// (`id`, vérifié à la lecture), son numéro n'existant qu'après l'envoi.
class ContexteGroupe {
  const ContexteGroupe({
    required this.conv,
    required this.version,
    required this.expediteur,
    required this.appareil,
  });
  final int conv;
  final int version;
  final int expediteur;
  final int appareil;

  Uint8List aad() {
    if (version < 1) throw const GroupeInvalide('version invalide');
    return Uint8List.fromList(
      utf8.encode('alanya-groupe-v1\n$conv\n$version\n$expediteur\n$appareil'),
    );
  }
}

/// Le contexte d'une boîte : le groupe, l'appareil destinataire et le
/// déposant. Une boîte déplacée vers un autre appareil ou un autre groupe ne
/// s'ouvre pas.
class ContexteBoite {
  const ContexteBoite({
    required this.conv,
    required this.destinataire,
    required this.destinataireAppareil,
    required this.deposant,
    required this.deposantAppareil,
  });
  final int conv;
  final int destinataire;
  final int destinataireAppareil;
  final int deposant;
  final int deposantAppareil;

  Uint8List aad() => Uint8List.fromList(utf8.encode(
        '$_infoBoite\n$conv\n$destinataire\n$destinataireAppareil\n$deposant\n$deposantAppareil',
      ));
}

Uint8List _aleatoire(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
}

Uint8List _concat(List<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.takeBytes();
}

/// Une clé de groupe neuve.
Uint8List genererCleGroupe() => _aleatoire(_tailleCle);

// ── Signature (XEdDSA, clé d'identité Signal) ─────────────────────────────

Uint8List _signer(IdentityKeyPair identite, Uint8List message) =>
    Curve.calculateSignature(identite.getPrivateKey(), message);

/// La signature est-elle valide ? [clePublique] : 33 octets (0x05 + 32).
bool signatureValide(Uint8List clePublique, Uint8List message, Uint8List signature) {
  if (signature.length != _tailleSignature) return false;
  try {
    return Curve.verifySignature(Curve.decodePoint(clePublique, 0), message, signature);
  } catch (_) {
    return false;
  }
}

// ── AES-256-GCM ───────────────────────────────────────────────────────────

final AesGcm _aes = AesGcm.with256bits();

Future<Uint8List> _chiffrerGcm(Uint8List cle, Uint8List nonce, Uint8List aad, List<int> clair) async {
  final b = await _aes.encrypt(clair, secretKey: SecretKey(cle), nonce: nonce, aad: aad);
  return _concat([b.cipherText, b.mac.bytes]);
}

Future<Uint8List> _dechiffrerGcm(Uint8List cle, Uint8List nonce, Uint8List aad, Uint8List chiffre) async {
  if (chiffre.length < _tailleEtiquette) throw const GroupeInvalide('chiffré tronqué');
  final clair = await _aes.decrypt(
    SecretBox(
      chiffre.sublist(0, chiffre.length - _tailleEtiquette),
      nonce: nonce,
      mac: Mac(chiffre.sublist(chiffre.length - _tailleEtiquette)),
    ),
    secretKey: SecretKey(cle),
    aad: aad,
  );
  return Uint8List.fromList(clair);
}

// ── Le message de groupe ──────────────────────────────────────────────────

/// Un message chiffré : `corps` = base64(0x01 | nonce | chiffré+étiquette |
/// signature), `nonce` redit à part (le serveur le range dans sa colonne).
typedef CorpsGroupe = ({String corps, String nonce});

/// Chiffre et signe [clair] (la charge du message, `ChargeE2ee.encoder`).
Future<CorpsGroupe> chiffrerMessageGroupe(
  String clair,
  Uint8List cle,
  ContexteGroupe contexte,
  IdentityKeyPair identite,
) async {
  if (cle.length != _tailleCle) throw const GroupeInvalide('clé de groupe invalide');
  final aad = contexte.aad();
  final nonce = _aleatoire(_tailleNonce);
  final chiffre = await _chiffrerGcm(cle, nonce, aad, utf8.encode(clair));
  final signature = _signer(identite, _concat([aad, nonce, chiffre]));
  return (
    corps: base64Encode(_concat([
      [kFormatGroupe],
      nonce,
      chiffre,
      signature,
    ])),
    nonce: base64Encode(nonce),
  );
}

/// Vérifie PUIS déchiffre. [clePubliqueExpediteur] : l'identité de l'appareil
/// expéditeur. Lève [GroupeInvalide].
///
/// La signature d'abord : on ne fait rien du contenu d'un inconnu.
Future<String> dechiffrerMessageGroupe(
  String corps,
  Uint8List cle,
  ContexteGroupe contexte,
  Uint8List clePubliqueExpediteur,
) async {
  final Uint8List brut;
  try {
    brut = base64Decode(corps);
  } on FormatException {
    throw const GroupeInvalide('corps illisible');
  }
  if (brut.length < 1 + _tailleNonce + _tailleEtiquette + _tailleSignature) {
    throw const GroupeInvalide('corps trop court');
  }
  if (brut[0] != kFormatGroupe) throw const GroupeInvalide('format inconnu');
  if (cle.length != _tailleCle) throw const GroupeInvalide('clé de groupe invalide');
  final nonce = Uint8List.sublistView(brut, 1, 1 + _tailleNonce);
  final chiffre = Uint8List.sublistView(brut, 1 + _tailleNonce, brut.length - _tailleSignature);
  final signature = Uint8List.sublistView(brut, brut.length - _tailleSignature);
  final aad = contexte.aad();
  if (!signatureValide(clePubliqueExpediteur, _concat([aad, nonce, chiffre]), signature)) {
    throw const GroupeInvalide('signature refusée');
  }
  try {
    return utf8.decode(await _dechiffrerGcm(cle, nonce, aad, chiffre));
  } on SecretBoxAuthenticationError {
    throw const GroupeInvalide('mauvaise clé, mauvaise version ou contexte déplacé');
  }
}

// ── Le trousseau ──────────────────────────────────────────────────────────

/// Le clair d'une boîte : toutes les versions connues du groupe.
String ecrireTrousseau(int conv, List<VersionCle> versions) {
  final tries = [...versions]..sort((a, b) => a.n.compareTo(b.n));
  return jsonEncode({
    'v': 1,
    'type': 'trousseau',
    'conv': conv,
    'versions': [for (final v in tries) v.versJson()],
  });
}

/// Lit et vérifie un trousseau ; [convAttendue] est celle de la boîte.
List<VersionCle> lireTrousseau(String clair, int convAttendue) {
  final Object? brut;
  try {
    brut = jsonDecode(clair);
  } on FormatException {
    throw const GroupeInvalide('trousseau illisible');
  }
  if (brut is! Map || brut['v'] != 1 || brut['type'] != 'trousseau') {
    throw const GroupeInvalide('trousseau mal formé');
  }
  if (brut['conv'] != convAttendue) {
    throw const GroupeInvalide('trousseau rattaché à un autre groupe');
  }
  final liste = brut['versions'];
  if (liste is! List || liste.isEmpty) throw const GroupeInvalide('trousseau vide');
  final vues = <int>{};
  final versions = <VersionCle>[];
  for (final x in liste) {
    if (x is! Map) throw const GroupeInvalide('version mal formée');
    final n = x['n'];
    if (n is! int || n < 1 || !vues.add(n)) throw const GroupeInvalide('numéro de version invalide');
    final Uint8List cle;
    try {
      cle = base64Decode('${x['cle']}');
    } on FormatException {
      throw const GroupeInvalide('clé illisible');
    }
    if (cle.length != _tailleCle) throw const GroupeInvalide('clé de mauvaise taille');
    final le = x['le'];
    versions.add(VersionCle(n: n, cle: cle, creeLe: le is num ? le.toInt() : 0));
  }
  versions.sort((a, b) => a.n.compareTo(b.n));
  return versions;
}

/// Fusionne [recu] dans [connu]. Une version déjà connue avec une AUTRE clé
/// est refusée : personne ne doit pouvoir remplacer une clé existante.
List<VersionCle> fusionnerTrousseau(List<VersionCle> connu, List<VersionCle> recu) {
  final parN = {for (final v in connu) v.n: v};
  for (final v in recu) {
    final deja = parN[v.n];
    if (deja != null) {
      if (base64Encode(deja.cle) != base64Encode(v.cle)) {
        throw GroupeInvalide('version ${v.n} déjà connue avec une autre clé');
      }
      continue;
    }
    parN[v.n] = v;
  }
  return parN.values.toList()..sort((a, b) => a.n.compareTo(b.n));
}

// ── La boîte ──────────────────────────────────────────────────────────────

Future<Uint8List> _cleDeBoite(Uint8List partage) async {
  final k = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
    secretKey: SecretKey(partage),
    nonce: Uint8List(32),
    info: utf8.encode(_infoBoite),
  );
  return Uint8List.fromList(await k.extractBytes());
}

/// Scelle [clair] pour l'appareil dont l'identité publique est
/// [clePubliqueDestinataire] (33 octets), signé par [deposant].
///
/// `base64( 0x01 | éphémère 33 | nonce 12 | AES-GCM | signature 64 )`
Future<String> scellerBoite(
  String clair,
  Uint8List clePubliqueDestinataire,
  ContexteBoite contexte,
  IdentityKeyPair deposant,
) async {
  final eph = Curve.generateKeyPair();
  final partage = Curve.calculateAgreement(
    Curve.decodePoint(clePubliqueDestinataire, 0),
    eph.privateKey,
  );
  final pub = eph.publicKey.serialize();
  final nonce = _aleatoire(_tailleNonce);
  final aad = contexte.aad();
  final chiffre = await _chiffrerGcm(await _cleDeBoite(partage), nonce, aad, utf8.encode(clair));
  final signature = _signer(deposant, _concat([aad, pub, nonce, chiffre]));
  return base64Encode(_concat([
    [kFormatBoite],
    pub,
    nonce,
    chiffre,
    signature,
  ]));
}

/// Ouvre une boîte : signature d'abord (identité du déposant), déchiffrement
/// ensuite. Lève [GroupeInvalide].
Future<String> ouvrirBoite(
  String corps,
  IdentityKeyPair destinataire,
  ContexteBoite contexte,
  Uint8List clePubliqueDeposant,
) async {
  final Uint8List brut;
  try {
    brut = base64Decode(corps);
  } on FormatException {
    throw const GroupeInvalide('boîte illisible');
  }
  const min = 1 + _taillePublique + _tailleNonce + _tailleEtiquette + _tailleSignature;
  if (brut.length < min || brut[0] != kFormatBoite) throw const GroupeInvalide('boîte mal formée');
  final eph = Uint8List.sublistView(brut, 1, 1 + _taillePublique);
  final nonce = Uint8List.sublistView(brut, 1 + _taillePublique, 1 + _taillePublique + _tailleNonce);
  final chiffre = Uint8List.sublistView(
    brut,
    1 + _taillePublique + _tailleNonce,
    brut.length - _tailleSignature,
  );
  final signature = Uint8List.sublistView(brut, brut.length - _tailleSignature);
  final aad = contexte.aad();
  if (!signatureValide(clePubliqueDeposant, _concat([aad, eph, nonce, chiffre]), signature)) {
    throw const GroupeInvalide('boîte : signature refusée');
  }
  try {
    final partage = Curve.calculateAgreement(Curve.decodePoint(eph, 0), destinataire.getPrivateKey());
    return utf8.decode(await _dechiffrerGcm(await _cleDeBoite(partage), nonce, aad, chiffre));
  } on SecretBoxAuthenticationError {
    throw const GroupeInvalide('boîte : ouverture refusée');
  }
}
