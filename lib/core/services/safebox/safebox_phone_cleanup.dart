//  Après un ajout au coffre depuis le téléphone (07/11/2026) : garder les
//  photos et vidéos sur le téléphone, demander à chaque fois, ou toujours les
//  retirer du téléphone une fois arrivées dans le coffre.
//
//  Jamais avant : l'envoi terminé, chaque original passe dans une liste
//  d'attente ([SafeboxPhoneTrash]) ; l'accueil du coffre la vide quand plus
//  rien de ce qui doit partir n'est en route, d'un seul coup (Android demande
//  une seule confirmation, puis place le lot dans sa corbeille, 30 jours).
//  La liste vit dans les préférences : la tâche de fond peut terminer un
//  envoi, seule l'application ouverte demande la confirmation.
//
//  Depuis le 14/12/2026, le même réglage vaut pour la sauvegarde automatique
//  (SafeboxController.setPhoneCleanup) : « Garder » n'y retire rien,
//  « Demander » pose la question à l'ouverture du coffre, « Toujours »
//  propose directement la fenêtre d'Android, après le délai choisi dans les
//  réglages de la sauvegarde.

import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/canal_app.dart';

/// L'accès spécial « Gestion des médias » d'Android 12 et plus
/// (MANAGE_MEDIA, 14/12/2026) : accordé, Android met les photos et vidéos à
/// sa corbeille sans afficher sa fenêtre de confirmation. Sans lui (ou
/// avant Android 12), la fenêtre s'affiche, une fois par lot.
class SafeboxSilentRemoval {
  /// L'accès peut-il être demandé sur ce téléphone (Android 12 et plus) ?
  static Future<bool> available() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return (await DeviceInfoPlugin().androidInfo).version.sdkInt >= 31;
    } catch (_) {
      return false;
    }
  }

  /// Accordé : Android ne demande plus de confirmer.
  static Future<bool> granted() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await PhotoManager.canManageMedia();
    } catch (e) {
      debugPrint('[Coffre] gestion des médias illisible : $e');
      return false;
    }
  }

  /// Ouvre la page des réglages d'Android où l'inscrit l'accorde ; à
  /// revérifier ([granted]) à son retour.
  static Future<void> request() async {
    try {
      await PhotoManager.requestManageMedia();
    } catch (e) {
      debugPrint('[Coffre] page « Gestion des médias » non ouverte : $e');
    }
  }
}

enum SafeboxPhoneCleanup {
  /// Les photos et vidéos ajoutées ou sauvegardées restent sur le téléphone
  /// (par défaut).
  keep,

  /// Avant chaque ajout, et avant de retirer ce que la sauvegarde a pris,
  /// l'application demande.
  ask,

  /// Chaque photo ou vidéo ajoutée quitte le téléphone une fois dans le
  /// coffre ; celles sauvegardées, après le délai de la sauvegarde.
  always;

  static const _cle = 'safebox_phone_cleanup_v1';

  static Future<SafeboxPhoneCleanup> load() async {
    // Retirer une photo du téléphone demande l'accès à la galerie, que la
    // version Play ne demande pas (CanalApp.sauvegardeAutoPermise).
    if (!CanalApp.sauvegardeAutoPermise) return keep;
    final prefs = await SharedPreferences.getInstance();
    final nom = prefs.getString(_cle);
    return values.firstWhere((v) => v.name == nom, orElse: () => keep);
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cle, name);
  }
}

/// Les originaux (numéros de la galerie d'Android) dont la copie est arrivée
/// dans le coffre, en attente de partir à la corbeille du téléphone.
class SafeboxPhoneTrash {
  static const _cle = 'safebox_phone_trash_v1';

  static Future<List<String>> pending() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getStringList(_cle) ?? const [];
  }

  static Future<void> add(String mediaId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final liste = prefs.getStringList(_cle) ?? <String>[];
    if (!liste.contains(mediaId)) await prefs.setStringList(_cle, [...liste, mediaId]);
  }

  /// Oublie ceux-là : partis, ou l'inscrit a refusé dans la confirmation
  /// d'Android (on ne redemande pas).
  static Future<void> forget(Iterable<String> mediaIds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final retires = mediaIds.toSet();
    await prefs.setStringList(_cle, [for (final id in prefs.getStringList(_cle) ?? const <String>[]) if (!retires.contains(id)) id]);
  }
}
