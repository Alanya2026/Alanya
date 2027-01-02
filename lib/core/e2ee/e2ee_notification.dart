import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:pont_notifications/pont_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_niveau.dart';
import '../config/canal_app.dart';
import '../services/call/pending_call_reject_store.dart';
import '../services/chat/conversation_merge.dart';
import '../theme/locale_controller.dart';
import '../utils/media_album.dart';
import 'e2ee_charge.dart';
import 'e2ee_coffre.dart';
import 'e2ee_database.dart';
import 'e2ee_service.dart';

/// Le vrai texte d'un message chiffré dans sa notification (Android).
///
/// Le serveur ne lit pas un message chiffré : la poussée porte le libellé
/// neutre « 🔒 Message chiffré » et `enc: '1'`, jamais affiché sur Android.
/// Le service natif retient
/// son affichage au plus 3 s (AttenteTexteE2ee.kt). Pendant ce temps,
/// l'isolate des notifications (`firebaseMessagingBackgroundHandler`) passe
/// ici : il récupère l'enveloppe de cet appareil, l'ouvre, et passe le texte
/// au natif, qui affiche alors la notification d'emblée avec lui. Trop tard,
/// le libellé déjà affiché est remplacé — sans second son.
///
/// ── Ce que cet isolate ne fait JAMAIS ──
///
/// Il n'accuse rien (`e2ee:ack`), ne demande aucun renvoi, ne publie ni ne
/// regarnit de clés, n'efface rien : c'est le rôle de l'app. Il ouvre au plus
/// le message notifié, sous le verrou de processus, et range sa charge
/// (`e2ee_lus`) pour que l'app la relise au lieu de rouvrir l'enveloppe.
///
/// Tout échec — réseau, verrou trop long, coffre introuvable — est signalé
/// au natif (`texteIndisponible`), qui affiche alors « Nouveau message ». Le
/// message, lui, n'est pas perdu : l'app l'ouvrira.

const String _tag = '[NotifE2ee]';

/// Délai total accordé au traitement d'une poussée.
const Duration kNotifE2eeEcheance = Duration(seconds: 20);

/// Longueur maximale du texte affiché (en caractères Unicode).
const int kNotifE2eeLongueurMax = 100;

/// Point d'entrée de l'isolate des notifications : `data` est la charge FCM
/// (`type: 'message'`, `enc: '1'`). Ne lève jamais.
Future<void> traiterNotificationChiffree(Map<String, dynamic> data) async {
  if (kIsWeb || !Platform.isAndroid) return;
  E2eeDatabase? db;
  var textePose = false;
  final travail = Future<void>(() async {
    final api = await E2eeApiArrierePlan.depuisPreferences();
    if (api == null) {
      debugPrint('$_tag pas de jeton : « Nouveau message »');
      return;
    }
    if (LocaleController.maybeInstance == null) {
      await (LocaleController()).load();
    }
    // Une base et un coffre neufs à chaque poussée : l'isolate survit d'une
    // poussée à l'autre, et l'app a pu entre-temps se déconnecter, effacer
    // l'état Signal ou changer la clé du coffre.
    final base = db = E2eeDatabase.appareil();
    final service = E2eeService.arrierePlan(
      db: base,
      cleDuCoffre: CleDuCoffreLectureSeule(),
      api: api,
      groupes: E2eeGroupeArrierePlan(api),
    );
    final texte = await NotificationChiffree(
      service: service,
      api: api,
      ligneHistorique: api.ligneHistorique,
      remplacer: (conv, msgID, texte) =>
          AlanyaNotifBridge.remplacerTexte(conversationId: conv, msgID: msgID, texte: texte),
    ).traiter(data);
    textePose = texte != null;
  });
  try {
    await travail.timeout(kNotifE2eeEcheance);
  } on TimeoutException {
    debugPrint('$_tag délai dépassé : « Nouveau message »');
  } catch (e) {
    debugPrint('$_tag échec : $e');
  } finally {
    // Pas de texte : le natif, qui retenait la notification, l'affiche
    // maintenant avec « Nouveau message » au lieu d'attendre son délai.
    if (!textePose) {
      final msgID = int.tryParse('${data['msgID'] ?? ''}') ?? 0;
      final conv = int.tryParse('${data['conversationId'] ?? ''}') ?? 0;
      if (msgID > 0 && conv > 0) {
        await AlanyaNotifBridge.texteIndisponible(conversationId: conv, msgID: msgID);
      }
    }
    // Jamais fermée sous une opération en cours : la base attend la fin du
    // travail, même après l'échéance.
    unawaited(travail.then<void>((_) {}, onError: (Object _) {}).whenComplete(() async {
      try {
        await db?.close();
      } catch (_) {}
    }));
  }
}

/// Le traitement d'une poussée, sans plateforme : testable.
class NotificationChiffree {
  NotificationChiffree({
    required this.service,
    required this.api,
    required this.remplacer,
    this.ligneHistorique,
    this.relectures = 3,
    this.intervalleRelecture = const Duration(seconds: 1),
  });

  final E2eeService service;
  final E2eeApiPort api;
  final Future<bool> Function(int conversationId, int msgID, String texte) remplacer;

  /// La ligne d'un message lue dans l'historique de sa conversation. Un
  /// message de GROUPE n'a pas d'enveloppe, donc rien « en attente » : son
  /// corps chiffré se lit là, et se rouvre autant de fois qu'il faut.
  final Future<Map<String, dynamic>?> Function(int conversationId, int msgID)? ligneHistorique;

  /// Le message n'est plus en attente pour cet appareil : l'app l'a ouvert
  /// et accusé. On relit alors `e2ee_lus`, le temps qu'elle ait fini.
  final int relectures;
  final Duration intervalleRelecture;

  /// Rend le texte posé dans la notification, ou `null` (libellé neutre).
  Future<String?> traiter(Map<String, dynamic> data) async {
    final msgID = int.tryParse('${data['msgID'] ?? ''}') ?? 0;
    final conv = int.tryParse('${data['conversationId'] ?? ''}') ?? 0;
    if (msgID <= 0 || conv <= 0) return null;
    if (!await service.estInscrit()) {
      debugPrint('$_tag appareil non inscrit au chiffrement');
      return null;
    }
    final clientId = data['clientId']?.toString();

    String? texte;
    final deja = await service.chargeDejaLue(
      msgID: msgID,
      conversationID: conv,
      clientId: (clientId?.isNotEmpty ?? false) ? clientId : null,
    );
    if (deja != null) {
      texte = _apercuRange(deja);
    } else {
      final ligne = await _ligneEnAttente(msgID) ?? await _ligneDeGroupe(conv, msgID);
      if (ligne != null) {
        final charge = await service.dechiffrer(ligne);
        final vueUnique = ligne['isViewOnce'] == true || '${ligne['isViewOnce']}' == '1';
        texte = apercuNotificationE2ee(
          charge,
          type: (ligne['type'] as num?)?.toInt() ?? int.tryParse('${ligne['type']}') ?? 0,
          vueUnique: vueUnique,
          nomFichier: ligne['mediaName']?.toString(),
        );
      } else {
        // Plus en attente : l'app l'a déjà rangé (ou va le faire).
        for (var i = 0; i < relectures && texte == null; i++) {
          await Future<void>.delayed(intervalleRelecture);
          final lu = await service.chargeDejaLue(msgID: msgID, conversationID: conv);
          if (lu != null) {
            texte = _apercuRange(lu);
            break;
          }
        }
      }
    }
    if (texte == null || texte.isEmpty) return null;
    await remplacer(conv, msgID, texte);
    debugPrint('$_tag texte posé pour $msgID');
    return texte;
  }

  static String? _apercuRange(({ChargeE2ee charge, MessageDejaLu lu}) r) => apercuNotificationE2ee(
        r.charge,
        type: r.lu.type,
        vueUnique: r.lu.vueUnique,
        nomFichier: r.lu.nomFichier,
      );

  /// La ligne d'historique, seulement si c'est un message de groupe : une
  /// ligne à deux déjà livrée porte une enveloppe consommée, à ne pas rouvrir.
  Future<Map<String, dynamic>?> _ligneDeGroupe(int conv, int msgID) async {
    final lire = ligneHistorique;
    if (lire == null) return null;
    final ligne = await lire(conv, msgID);
    final body = ligne?['body'];
    return body is Map && body['cleVersion'] != null ? ligne : null;
  }

  Future<Map<String, dynamic>?> _ligneEnAttente(int msgID) async {
    final page = await api.enAttente(apres: msgID - 1);
    for (final m in (page['messages'] as List? ?? const [])) {
      if (m is! Map) continue;
      final ligne = Map<String, dynamic>.from(m);
      final id = (ligne['msgID'] as num?)?.toInt() ?? int.tryParse('${ligne['msgID']}');
      if (id == msgID) return ligne;
    }
    return null;
  }
}

/// Le texte de notification d'un message chiffré ouvert, ou `null` pour
/// garder le libellé neutre.
///
/// Mêmes règles que l'aperçu serveur d'un message en clair
/// (`src/utils/messagePreview.js`) et que `ConversationMerge.previewForMedia` :
/// jamais le JSON d'une position, d'un contact ou d'un sticker, jamais le
/// marqueur brut d'un album. Deux écarts voulus :
/// - un média avec légende montre le libellé ET la légende ;
/// - une vue unique garde le libellé neutre : son contenu ne doit pas
///   survivre dans le volet des notifications.
String? apercuNotificationE2ee(
  ChargeE2ee charge, {
  required int type,
  required bool vueUnique,
  String? nomFichier,
}) {
  if (vueUnique) return null;
  final texte = charge.texte?.trim() ?? '';
  final nom = charge.media?.nom ?? nomFichier;
  final String apercu;
  if (type >= 1 && type <= 4) {
    final album = parseAlbumMarker(texte);
    final libelle = album != null
        ? previewLabelForAlbumMarker(album)
        : ConversationMerge.previewForMedia(type, null, nom);
    final legende = (album != null ? albumCaptionFromContent(texte) : texte)?.trim() ?? '';
    apercu = legende.isEmpty ? libelle : '$libelle · $legende';
  } else if (type == 0) {
    if (texte.isEmpty) return null;
    apercu = ConversationMerge.previewForMedia(0, texte, nom);
  } else {
    apercu = ConversationMerge.previewForMedia(type, texte.isEmpty ? null : texte, nom);
  }
  final net = apercu.trim();
  if (net.isEmpty) return null;
  final runes = net.runes;
  if (runes.length <= kNotifE2eeLongueurMax) return net;
  return '${String.fromCharCodes(runes.take(kNotifE2eeLongueurMax))}…';
}

/// Le serveur, vu de l'isolate des notifications : seulement
/// `GET /e2ee/en-attente`.
///
/// Jetons lus dans le trio `call_reject_*` (SharedPreferences), le même que
/// celui des aides natives (NativeAuth.kt) : écrit par l'app à la connexion,
/// à chaque rafraîchissement et à chaque démarrage. Sur une 401, un seul
/// `POST /auth/refresh` (sans rotation côté serveur : l'app n'en est pas
/// gênée) ; le nouveau jeton reste en mémoire, jamais écrit.
class E2eeApiArrierePlan implements E2eeApiPort {
  E2eeApiArrierePlan({
    required this.apiBase,
    required String jeton,
    this.jetonRafraichissement,
    http.Client? client,
    this.delai = const Duration(seconds: 8),
  })  : _jeton = jeton,
        _client = client ?? http.Client();

  /// Lit le trio de jetons ; `null` s'il manque (déconnecté).
  static Future<E2eeApiArrierePlan?> depuisPreferences({http.Client? client}) async {
    final prefs = await SharedPreferences.getInstance();
    // L'isolate survit d'une poussée à l'autre : relire ce que l'app a écrit.
    await prefs.reload();
    final jeton = prefs.getString(PendingCallRejectStore.tokenKey);
    final base = prefs.getString(PendingCallRejectStore.apiBaseKey);
    if (jeton == null || jeton.isEmpty || base == null || base.isEmpty) return null;
    return E2eeApiArrierePlan(
      apiBase: base,
      jeton: jeton,
      jetonRafraichissement: prefs.getString(PendingCallRejectStore.refreshTokenKey),
      client: client,
    );
  }

  final String apiBase;
  final String? jetonRafraichissement;
  final http.Client _client;
  final Duration delai;
  String _jeton;
  bool _rafraichi = false;

  String get _base => apiBase.endsWith('/') ? apiBase.substring(0, apiBase.length - 1) : apiBase;

  /// Un GET authentifié (une seule reprise après rafraîchissement du jeton).
  Future<Object?> _lire(String chemin) async {
    Future<http.Response> demander() => _client.get(
          Uri.parse('$_base$chemin'),
          headers: {
            'Authorization': 'Bearer $_jeton',
            kEnTeteNiveauApp: '$kNiveauApp',
            kEnTeteCanalApp: CanalApp.valeur,
          },
        ).timeout(delai);

    var reponse = await demander();
    if (reponse.statusCode == 401 && !_rafraichi && await _rafraichir()) {
      reponse = await demander();
    }
    if (reponse.statusCode != 200) {
      throw http.ClientException('${chemin.split('?').first} → HTTP ${reponse.statusCode}');
    }
    return jsonDecode(reponse.body);
  }

  Future<Map<String, dynamic>> _lireObjet(String chemin) async {
    final corps = await _lire(chemin);
    if (corps is! Map) throw FormatException('${chemin.split('?').first} : réponse inattendue');
    return Map<String, dynamic>.from(corps);
  }

  @override
  Future<Map<String, dynamic>> enAttente({int apres = 0}) => _lireObjet('/e2ee/en-attente?apres=$apres');

  /// La ligne [msgID] de l'historique de [conv] (`GET /conversations/:id/
  /// messages`, le plus récent avant msgID + 1), corps chiffré compris ;
  /// `null` si elle n'y est pas (supprimée, historique masqué…).
  Future<Map<String, dynamic>?> ligneHistorique(int conv, int msgID) async {
    final page = await _lire('/conversations/$conv/messages?limit=1&before=${msgID + 1}');
    for (final m in (page is List ? page : const [])) {
      if (m is! Map) continue;
      final ligne = Map<String, dynamic>.from(m);
      final id = (ligne['msgID'] as num?)?.toInt() ?? int.tryParse('${ligne['msgID']}');
      if (id == msgID) return ligne;
    }
    return null;
  }

  /// Boîtes de cet appareil (`GET /e2ee/boites`).
  Future<Map<String, dynamic>> boitesGroupe({int? conversationID}) =>
      _lireObjet('/e2ee/boites${conversationID == null ? '' : '?conversationID=$conversationID'}');

  /// État d'un groupe chiffré (`GET /e2ee/groupes/:id`).
  Future<Map<String, dynamic>> etatGroupe(int conversationID) => _lireObjet('/e2ee/groupes/$conversationID');

  Future<bool> _rafraichir() async {
    _rafraichi = true;
    final refresh = jetonRafraichissement;
    if (refresh == null || refresh.isEmpty) return false;
    final r = await _client
        .post(
          Uri.parse('$_base/auth/refresh'),
          headers: {
            'Content-Type': 'application/json',
            kEnTeteNiveauApp: '$kNiveauApp',
            kEnTeteCanalApp: CanalApp.valeur,
          },
          body: jsonEncode({'refreshToken': refresh, 'niveauApp': kNiveauApp}),
        )
        .timeout(delai);
    if (r.statusCode < 200 || r.statusCode > 299) return false;
    final corps = jsonDecode(r.body);
    final neuf = corps is Map ? corps['accessToken']?.toString() : null;
    if (neuf == null || neuf.isEmpty) return false;
    _jeton = neuf;
    return true;
  }

  Never _nonPermis() => throw UnsupportedError('E2EE : non disponible dans l\'isolate des notifications');

  @override
  Future<Map<String, dynamic>> etat() async => _nonPermis();
  @override
  Future<Map<String, dynamic>> publier(Map<String, dynamic> bundle) async => _nonPermis();
  @override
  Future<Map<String, dynamic>> regarnir(List<Map<String, dynamic>> cles) async => _nonPermis();
  @override
  Future<Map<String, dynamic>> tournerSignedPreKey(Map<String, dynamic> spk) async => _nonPermis();
  @override
  Future<void> retirer() async => _nonPermis();
  @override
  Future<Map<String, dynamic>> appareils(int conversationID) async => _nonPermis();
  @override
  Future<Map<String, dynamic>> bundles(List<int> appareilIds) async => _nonPermis();
  @override
  Future<Map<String, dynamic>> resceller(Map<String, dynamic> payload) async => _nonPermis();
  @override
  void demanderRenvoi(List<int> msgIDs) => _nonPermis();
}

/// Les groupes, vus de l'isolate des notifications : LIRE seulement (boîtes
/// de cet appareil, état du groupe) ; activer, tourner ou déposer y est
/// interdit.
class E2eeGroupeArrierePlan implements E2eeGroupePort {
  E2eeGroupeArrierePlan(this._api);
  final E2eeApiArrierePlan _api;

  Never _nonPermis() => throw UnsupportedError('E2EE : non disponible dans l\'isolate des notifications');

  @override
  Future<Map<String, dynamic>> etat(int conversationID) => _api.etatGroupe(conversationID);
  @override
  Future<Map<String, dynamic>> boites({int? conversationID}) => _api.boitesGroupe(conversationID: conversationID);
  @override
  Future<Map<String, dynamic>> activer(int conversationID) async => _nonPermis();
  @override
  Future<Map<String, dynamic>> nouvelleVersion(int conversationID, {required int attendue, required String motif}) async =>
      _nonPermis();
  @override
  Future<Map<String, dynamic>> deposer(int conversationID, List<Map<String, Object>> boites) async => _nonPermis();
}
