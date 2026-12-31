import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../talky_api_client.dart';
import '../config/legal_urls.dart';

/// Contact du support, réglé dans le back-office (page « Site »).
///
/// L'adresse n'est écrite nulle part dans l'app : elle est lue dans le contenu
/// public du site (`GET /api/site/contenu`, `reglages.supportEmail`), la même
/// source que les pages d'alanyabox.com. Illisible (hors ligne, serveur
/// injoignable, réponse inattendue) : le centre d'aide du site, qui la donne.
abstract final class SupportContact {
  static final RegExp _email =
      RegExp(r'''^[^\s@<>()"',;:]+@[^\s@<>()"',;:]+\.[a-z]{2,}$''', caseSensitive: false);

  static const Duration _delai = Duration(seconds: 8);
  static const String _sujet = 'Support AlanyaBox';

  static String? _memoire;

  /// Adresse du support, ou `null` si elle n'a pas pu être lue. Gardée pour la
  /// session une fois lue ; un échec n'est pas gardé (nouvel essai au prochain
  /// appui).
  static Future<String?> adresse({http.Client? client}) async {
    final connue = _memoire;
    if (connue != null) return connue;
    final c = client ?? http.Client();
    try {
      final rep = await c
          .get(Uri.parse('${TalkyApiClient.baseUrl}/site/contenu'),
              headers: const {'Accept': 'application/json'})
          .timeout(_delai);
      if (rep.statusCode != 200) return null;
      final corps = jsonDecode(utf8.decode(rep.bodyBytes));
      if (corps is! Map) return null;
      final reglages = corps['reglages'];
      if (reglages is! Map) return null;
      final valeur = reglages['supportEmail'];
      if (valeur is! String) return null;
      final email = valeur.trim();
      if (email.length > 254 || !_email.hasMatch(email)) return null;
      return _memoire = email;
    } catch (_) {
      return null;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Ce qu'ouvre « Contacter le support » : un e-mail à l'adresse du
  /// back-office, sinon le centre d'aide du site.
  static Uri cible(String? email) => email == null
      ? Uri.parse(LegalUrls.helpCenter)
      : Uri(
          scheme: 'mailto',
          path: email,
          query: 'subject=${Uri.encodeComponent(_sujet)}',
        );

  /// Pour les tests : oublie l'adresse lue.
  static void oublier() => _memoire = null;
}
