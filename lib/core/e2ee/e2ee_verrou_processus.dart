import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart';

/// Un seul détenteur à la fois dans TOUT le processus, quel que soit
/// l'isolate.
///
/// ── Pourquoi `VerrouSequentiel` ne suffit plus ──
///
/// `VerrouSequentiel` (e2ee_service.dart) ordonne les opérations d'UN
/// isolate. Or, sur Android, un message chiffré reçu app en arrière-plan est
/// aussi ouvert par l'isolate du gestionnaire de notifications
/// (`firebaseMessagingBackgroundHandler`), pendant que l'isolate de l'app
/// peut recevoir le même message par la socket. Deux déchiffrements qui
/// partent du même état de session : l'un réécrit l'état de l'autre, et la
/// session est cassée pour de bon (docs/e2ee, chapitres 11 et 19).
///
/// ── Comment ──
///
/// `IsolateNameServer.registerPortWithName` est atomique dans tout le
/// processus et rend `false` si le nom est déjà pris : c'est la prise du
/// verrou. On réessaie toutes les [intervalle].
///
/// Un isolate peut mourir verrou en main (moteur d'arrière-plan détruit) : le
/// nom resterait pris pour toujours. Après [patience] d'attente, on envoie
/// donc un « ping » au port du détenteur ; un isolate vivant répond aussitôt,
/// même occupé (sa boucle d'événements tourne pendant qu'il attend la base).
/// Sans réponse sous [delaiPing], le détenteur est mort : on retire son nom
/// et on prend le verrou.
class VerrouProcessus {
  VerrouProcessus({
    this.nom = kNomVerrouE2ee,
    this.intervalle = const Duration(milliseconds: 50),
    this.patience = const Duration(seconds: 5),
    this.delaiPing = const Duration(seconds: 3),
  });

  /// Nom partagé par tous les isolates qui touchent à l'état Signal.
  static const String kNomVerrouE2ee = 'alanya.e2ee.verrou';

  final String nom;
  final Duration intervalle;
  final Duration patience;
  final Duration delaiPing;

  /// Exécute [action] verrou tenu. [echeance] : au-delà, l'attente du verrou
  /// est abandonnée par une [TimeoutException] (l'action, elle, n'est jamais
  /// interrompue une fois commencée).
  Future<T> tenir<T>(Future<T> Function() action, {DateTime? echeance}) async {
    final port = ReceivePort();
    // Le détenteur répond à tout ping, tant qu'il vit.
    port.listen((message) {
      if (message is SendPort) message.send(true);
    });
    try {
      await _prendre(port.sendPort, echeance);
      try {
        return await action();
      } finally {
        _rendre(port.sendPort);
      }
    } finally {
      port.close();
    }
  }

  Future<void> _prendre(SendPort moi, DateTime? echeance) async {
    SendPort? detenteurObserve;
    var depuis = DateTime.now();
    while (true) {
      if (IsolateNameServer.registerPortWithName(moi, nom)) return;
      if (echeance != null && DateTime.now().isAfter(echeance)) {
        throw TimeoutException('verrou E2EE non obtenu');
      }
      final detenteur = IsolateNameServer.lookupPortByName(nom);
      if (detenteur == null) continue; // libéré entre-temps : on réessaie aussitôt
      if (detenteur != detenteurObserve) {
        detenteurObserve = detenteur;
        depuis = DateTime.now();
      } else if (DateTime.now().difference(depuis) >= patience) {
        if (!await _repond(detenteur)) {
          // Ne retirer que le nom de CE détenteur : un autre a pu le reprendre
          // pendant le ping.
          if (IsolateNameServer.lookupPortByName(nom) == detenteur) {
            debugPrint('[E2EE] verrou repris à un isolate mort');
            IsolateNameServer.removePortNameMapping(nom);
          }
          continue;
        }
        depuis = DateTime.now();
      }
      await Future<void>.delayed(intervalle);
    }
  }

  void _rendre(SendPort moi) {
    if (IsolateNameServer.lookupPortByName(nom) == moi) {
      IsolateNameServer.removePortNameMapping(nom);
    }
  }

  Future<bool> _repond(SendPort detenteur) async {
    final reponse = ReceivePort();
    try {
      detenteur.send(reponse.sendPort);
      await reponse.first.timeout(delaiPing);
      return true;
    } on TimeoutException {
      return false;
    } finally {
      reponse.close();
    }
  }
}
