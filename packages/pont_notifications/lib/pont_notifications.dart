import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Pont vers les notifications de messages natives (Android).
///
/// Un plugin, et non un canal déclaré dans `MainActivity` : les canaux de
/// l'activité n'existent que dans le moteur de l'app. Celui des notifications
/// en arrière-plan (`firebase_messaging`) est un autre moteur, qui n'a que
/// les plugins — et `GeneratedPluginRegistrant` enregistre celui-ci dans
/// TOUS les moteurs.
class AlanyaNotifBridge {
  AlanyaNotifBridge._();

  static const MethodChannel _canal = MethodChannel('alanya/notif_messages');

  /// Remplace le texte du message [msgID] dans la notification de la
  /// conversation [conversationId], sans la faire sonner une seconde fois.
  ///
  /// Sans effet si la notification n'est plus là (conversation lue, carte
  /// balayée). Si elle n'est pas encore postée, le texte attend quelques
  /// minutes en mémoire et sert à la poster. Ne lève jamais : `false` en cas
  /// d'échec.
  static Future<bool> remplacerTexte({
    required int conversationId,
    required int msgID,
    required String texte,
  }) async {
    try {
      final ok = await _canal.invokeMethod<bool>('remplacerTexte', {
        'conversationId': conversationId,
        'msgID': msgID,
        'texte': texte,
      });
      return ok ?? false;
    } catch (e) {
      debugPrint('[NotifE2ee] remplacement du texte impossible : $e');
      return false;
    }
  }

  /// Aucun texte ne viendra pour le message [msgID] (échec du déchiffrement,
  /// vue unique) : le service natif, qui retient sa notification en
  /// attendant le texte, l'affiche aussitôt avec « Nouveau message ». Ne
  /// lève jamais.
  static Future<void> texteIndisponible({
    required int conversationId,
    required int msgID,
  }) async {
    try {
      await _canal.invokeMethod<void>('texteIndisponible', {
        'conversationId': conversationId,
        'msgID': msgID,
      });
    } catch (e) {
      debugPrint('[NotifE2ee] signal « texte indisponible » impossible : $e');
    }
  }
}
