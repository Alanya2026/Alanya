import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Chiffrement des fichiers d'un message chiffré : photo, vidéo, vocal,
/// document.
///
/// ── Le principe ──
///
/// Chaque fichier reçoit une clé AES-256 tirée au hasard sur le téléphone de
/// l'expéditeur. Le fichier part chiffré vers le stockage ; la clé, elle, ne
/// voyage QUE dans la charge chiffrée du message (`ChargeE2ee.media`). Le
/// serveur et le stockage ne voient que des octets opaques.
///
/// ── Le format « AEM1 » ──
///
/// ```
/// "AEM1" | préfixe de nonce (8 octets) | bloc 0 | bloc 1 | … | bloc final
/// bloc = chiffré AES-GCM (≤ 64 Kio) | étiquette (16 octets)
/// nonce du bloc i = préfixe (8) | i sur 4 octets gros-boutiens, bit de poids
///                   fort posé pour le DERNIER bloc
/// ```
///
/// Des blocs plutôt qu'un seul AES-GCM sur tout le fichier : une vidéo de
/// 100 Mo n'a jamais à tenir en mémoire, ni au chiffrement ni au
/// déchiffrement. Le numéro dans le nonce interdit de permuter des blocs ; le
/// bit « dernier » interdit de tronquer le fichier à une frontière de bloc
/// (construction STREAM, Hoang–Reyhanitabar–Rogaway–Vizár 2015). Un fichier
/// vide donne un seul bloc final, vide.
///
/// Le préfixe « AEM1 » est en clair : il dit seulement « fichier chiffré » —
/// ce que le serveur sait déjà, puisque le message l'est. Il sert à ne jamais
/// prendre un fichier chiffré pour un média lisible (cache, lecteur).
const List<int> kMagicFichierChiffre = [0x41, 0x45, 0x4D, 0x31]; // "AEM1"

/// Taille d'un bloc en clair.
const int kTailleBlocFichier = 64 * 1024;

const int _tailleEtiquette = 16;
const int _taillePrefixe = 8;
const int _tailleEntete = 4 + _taillePrefixe;
const int _bitDernier = 0x80000000;

/// Le fichier n'est pas un fichier chiffré lisible avec cette clé : altéré,
/// tronqué, ou chiffré pour une autre clé.
class FichierIllisible implements Exception {
  const FichierIllisible(this.raison);
  final String raison;
  @override
  String toString() => 'FichierIllisible($raison)';
}

/// Une clé neuve de 32 octets.
Uint8List nouvelleCleFichier() {
  final r = Random.secure();
  return Uint8List.fromList(List<int>.generate(32, (_) => r.nextInt(256)));
}

/// Le fichier commence-t-il par l'en-tête « AEM1 » ?
bool estFichierChiffre(String chemin) {
  RandomAccessFile? f;
  try {
    f = File(chemin).openSync();
    final tete = f.readSync(4);
    return tete.length == 4 &&
        tete[0] == kMagicFichierChiffre[0] &&
        tete[1] == kMagicFichierChiffre[1] &&
        tete[2] == kMagicFichierChiffre[2] &&
        tete[3] == kMagicFichierChiffre[3];
  } catch (_) {
    return false;
  } finally {
    f?.closeSync();
  }
}

/// Canal du chiffrement natif (Android : `FichierChiffreBridge.kt`, même
/// format). L'AES-GCM en Dart plafonne à quelques Mo/s — des dizaines de
/// secondes pour une vidéo ; le natif utilise les instructions AES du
/// processeur. Le Dart reste le repli : tests, iOS, canal absent.
const MethodChannel _canal = MethodChannel('com.alanya237.alanya/e2ee_fichier');

/// Faux tant que le natif a répondu « absent » : on ne le redemande plus.
bool _natifAbsent = false;

Future<bool> _parNatif(String methode, String source, String destination, Uint8List cle) async {
  if (_natifAbsent || !Platform.isAndroid) return false;
  try {
    final chrono = Stopwatch()..start();
    await _canal.invokeMethod<void>(methode, {'source': source, 'destination': destination, 'cle': cle});
    debugPrint('[E2EE] fichier $methode (natif) : ${File(source).lengthSync()} octets en ${chrono.elapsedMilliseconds} ms');
    return true;
  } on MissingPluginException {
    _natifAbsent = true;
    return false;
  } on PlatformException catch (e) {
    if (e.code == 'illisible') throw FichierIllisible(e.message ?? 'illisible');
    rethrow;
  }
}

/// Chiffre [source] vers [destination] avec [cle], hors du fil de l'interface.
Future<void> chiffrerFichier(String source, String destination, Uint8List cle) async {
  if (await _parNatif('chiffrer', source, destination, cle)) return;
  await Isolate.run(() => chiffrerFichierSync(source, destination, cle));
}

/// Déchiffre [source] vers [destination]. Lève [FichierIllisible] ; la
/// destination n'existe alors pas (rien de partiel n'est laissé).
Future<void> dechiffrerFichier(String source, String destination, Uint8List cle) async {
  if (await _parNatif('dechiffrer', source, destination, cle)) return;
  await Isolate.run(() => dechiffrerFichierSync(source, destination, cle));
}

Uint8List _nonce(Uint8List prefixe, int index, bool dernier) {
  final n = Uint8List(12)..setRange(0, _taillePrefixe, prefixe);
  final compteur = (index & 0x7fffffff) | (dernier ? _bitDernier : 0);
  ByteData.sublistView(n).setUint32(_taillePrefixe, compteur);
  return n;
}

void chiffrerFichierSync(String source, String destination, Uint8List cle) {
  if (cle.length != 32) throw ArgumentError('clé de ${cle.length} octets');
  final aes = DartAesGcm.with256bits();
  final cleData = SecretKeyData(cle);
  final prefixe = nouvelleCleFichier().sublist(0, _taillePrefixe);
  final entree = File(source).openSync();
  final sortie = File(destination).openSync(mode: FileMode.write);
  try {
    final total = entree.lengthSync();
    sortie.writeFromSync(kMagicFichierChiffre);
    sortie.writeFromSync(prefixe);
    var lu = 0;
    var index = 0;
    do {
      final taille = min(kTailleBlocFichier, total - lu);
      final clair = entree.readSync(taille);
      if (clair.length != taille) throw const FileSystemException('lecture incomplète');
      lu += taille;
      final dernier = lu >= total;
      final boite = aes.encryptSync(clair, secretKeyData: cleData, nonce: _nonce(prefixe, index, dernier));
      sortie.writeFromSync(boite.cipherText);
      sortie.writeFromSync(boite.mac.bytes);
      index++;
      if (dernier) break;
    } while (true);
  } finally {
    entree.closeSync();
    sortie.closeSync();
  }
}

void dechiffrerFichierSync(String source, String destination, Uint8List cle) {
  if (cle.length != 32) throw const FichierIllisible('clé invalide');
  final aes = DartAesGcm.with256bits();
  final cleData = SecretKeyData(cle);
  final partiel = File('$destination.dechiffrement');
  final entree = File(source).openSync();
  RandomAccessFile? sortie;
  try {
    final total = entree.lengthSync();
    if (total < _tailleEntete + _tailleEtiquette) throw const FichierIllisible('trop court');
    final entete = entree.readSync(_tailleEntete);
    for (var i = 0; i < 4; i++) {
      if (entete[i] != kMagicFichierChiffre[i]) throw const FichierIllisible('en-tête absent');
    }
    final prefixe = Uint8List.fromList(entete.sublist(4));
    sortie = partiel.openSync(mode: FileMode.write);
    const tailleBlocChiffre = kTailleBlocFichier + _tailleEtiquette;
    var pos = _tailleEntete;
    var index = 0;
    while (true) {
      final reste = total - pos;
      final taille = min(tailleBlocChiffre, reste);
      if (taille < _tailleEtiquette) throw const FichierIllisible('bloc tronqué');
      final bloc = entree.readSync(taille);
      pos += taille;
      final dernier = pos >= total;
      final List<int> clair;
      try {
        clair = aes.decryptSync(
          SecretBox(
            bloc.sublist(0, taille - _tailleEtiquette),
            nonce: _nonce(prefixe, index, dernier),
            mac: Mac(bloc.sublist(taille - _tailleEtiquette)),
          ),
          secretKeyData: cleData,
        );
      } on SecretBoxAuthenticationError {
        throw FichierIllisible('bloc $index altéré');
      }
      sortie.writeFromSync(clair);
      index++;
      if (dernier) break;
    }
    sortie.closeSync();
    sortie = null;
    final dest = File(destination);
    if (dest.existsSync()) dest.deleteSync();
    partiel.renameSync(destination);
  } catch (_) {
    try {
      sortie?.closeSync();
    } catch (_) {}
    if (partiel.existsSync()) partiel.deleteSync();
    rethrow;
  } finally {
    entree.closeSync();
  }
}
