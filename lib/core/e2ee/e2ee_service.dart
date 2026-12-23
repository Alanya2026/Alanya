import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';
// Non exportées par la bibliothèque, et pourtant ce sont elles qui disent
// pourquoi un déchiffrement échoue (docs/e2ee, chapitre 11).
// ignore: implementation_imports
import 'package:libsignal_protocol_dart/src/invalid_message_exception.dart';

import '../../talky_api_client.dart';
import '../utils/backend_url.dart';
import 'e2ee_charge.dart';
import 'e2ee_code_securite.dart';
import 'e2ee_coffre.dart';
import 'e2ee_database.dart';
import 'e2ee_groupe.dart';
import 'e2ee_store.dart';
import 'e2ee_verrou_processus.dart';

part 'e2ee_service_groupe.dart';

/// Ce que cette version de l'application sait déchiffrer.
///
/// 1 : elle déchiffre le texte (et les légendes, fiches de contact et de
/// position, qui voyagent comme du texte). 2 : elle ouvre aussi les fichiers
/// chiffrés (format AEM1, `e2ee_fichier.dart`). 0 voulait dire « clés
/// seulement ». 3 : elle lit les groupes chiffrés (trousseau,
/// `e2ee_groupe.dart`). À chaque montée, l'appareil republie son bundle.
const int kE2eeCapacite = 3;

/// Capacité à partir de laquelle un appareil lit les groupes chiffrés.
const int kE2eeCapaciteGroupes = 3;

/// Capacité à partir de laquelle un appareil ouvre les fichiers chiffrés.
const int kE2eeCapaciteFichiers = 2;

/// Stock de clés à usage unique visé sur le serveur.
const int kE2eeStockCible = 100;

/// Âge au-delà duquel la pré-clé signée tourne.
const Duration kE2eeRotationSignedPreKey = Duration(days: 30);

/// Durée pendant laquelle la liste des appareils d'une conversation est
/// réutilisée sans être redemandée. Un appareil apparu entre-temps chez le
/// correspondant ne reçoit pas les messages de cette minute ; le renvoi
/// automatique de l'étape 3 rattrapera.
const Duration kE2eeCacheAppareils = Duration(seconds: 60);

/// Préfixe d'une réaction chiffrée (même valeur que `kE2eePrefixeReaction`).
const String kPrefixeReactionChiffree = 'e2r1:';

/// Après un `E2EE_INACTIF`, délai avant de redemander. Le chiffrement s'ouvre
/// par paliers, pas à la minute : redemander à chaque ouverture de session
/// coûterait une requête par démarrage pour tous les comptes hors cohorte.
const Duration kE2eeReessaiInactif = Duration(hours: 12);

/// Durée pendant laquelle une pré-clé signée retirée reste utilisable : un
/// correspondant a pu lire le bundle juste avant la rotation et n'écrire que
/// des jours après (migration serveur 091).
const Duration kE2eeConservationSignedPreKey = Duration(days: 60);

/// Durée de conservation des messages déjà déchiffrés (`e2ee_lus`). Au-delà,
/// l'app les a rangés depuis longtemps : la base locale fait foi.
const Duration kE2eeConservationLus = Duration(days: 30);

/// Ce que le serveur offre à `E2eeService`. Une interface pour que les tests
/// remplacent le réseau — mais attention : un faux serveur ne prouve rien sur
/// le contrat HTTP (docs/e2ee, chapitre 10). Les noms de champs sont donc
/// vérifiés à part, contre la validation du serveur.
abstract class E2eeApiPort {
  Future<Map<String, dynamic>> etat();
  Future<Map<String, dynamic>> publier(Map<String, dynamic> bundle);
  Future<Map<String, dynamic>> regarnir(List<Map<String, dynamic>> cles);
  Future<Map<String, dynamic>> tournerSignedPreKey(Map<String, dynamic> spk);
  Future<void> retirer();
  Future<Map<String, dynamic>> appareils(int conversationID);
  Future<Map<String, dynamic>> bundles(List<int> appareilIds);

  /// `e2ee:resceller` : remplace corps et enveloppes d'un message déjà
  /// envoyé. Rend la réponse du serveur (`{ ok, code, editedAt, appareils… }`).
  Future<Map<String, dynamic>> resceller(Map<String, dynamic> payload);

  /// `e2ee:renvoi` : cet appareil n'a pas pu ouvrir ces messages.
  void demanderRenvoi(List<int> msgIDs);

  /// `GET /e2ee/en-attente` : `{ messages, hasMore, cursor }`.
  Future<Map<String, dynamic>> enAttente({int apres = 0});
}

/// L'adaptateur vers le vrai client.
class E2eeApiClient implements E2eeApiPort {
  E2eeApiClient(this._api);
  final TalkyApiClient _api;

  @override
  Future<Map<String, dynamic>> etat() => _api.fetchE2eeState();
  @override
  Future<Map<String, dynamic>> publier(Map<String, dynamic> bundle) =>
      _api.publishE2eeBundle(bundle);
  @override
  Future<Map<String, dynamic>> regarnir(List<Map<String, dynamic>> cles) =>
      _api.publishE2eePreKeys(cles);
  @override
  Future<Map<String, dynamic>> tournerSignedPreKey(Map<String, dynamic> spk) =>
      _api.rotateE2eeSignedPreKey(spk);
  @override
  Future<void> retirer() => _api.deleteE2eeKeys();
  @override
  Future<Map<String, dynamic>> appareils(int conversationID) =>
      _api.fetchE2eeDevices(conversationID);
  @override
  Future<Map<String, dynamic>> bundles(List<int> appareilIds) =>
      _api.fetchE2eeBundles(appareilIds);
  @override
  Future<Map<String, dynamic>> resceller(Map<String, dynamic> payload) async {
    final r = await _api.sendSocketEventAvecReponse('e2ee:resceller', payload);
    return r ?? const {'ok': false, 'code': 'RESEAU'};
  }

  @override
  void demanderRenvoi(List<int> msgIDs) =>
      _api.sendSocketEvent('e2ee:renvoi', {'msgIDs': msgIDs});

  @override
  Future<Map<String, dynamic>> enAttente({int apres = 0}) => _api.fetchE2eeEnAttente(apres: apres);
}

/// Issue d'un rescellement (modification ou renvoi).
class ResultatRescellement {
  const ResultatRescellement({required this.ok, this.code, this.editedAt});
  final bool ok;

  /// Code de refus du serveur, `RESEAU` sans réponse.
  final String? code;

  /// Date de modification posée par le serveur (modification seulement).
  final DateTime? editedAt;
}

/// Un message déjà ouvert sur cet appareil, tel que rangé dans `e2ee_lus`.
class MessageDejaLu {
  const MessageDejaLu({
    required this.charge,
    required this.type,
    required this.vueUnique,
    this.nomFichier,
  });

  /// La charge en clair (`ChargeE2ee.encoder`), à relire par `ChargeE2ee.lire`.
  final String charge;

  /// Type du message (0 texte, 1 photo…), tel que le serveur le donne.
  final int type;
  final bool vueUnique;

  /// `mediaName` de la ligne du serveur (fichier joint en clair).
  final String? nomFichier;
}

/// Corps et enveloppes d'un message chiffré, prêts pour `message:send`.
class EnvoiChiffre {
  const EnvoiChiffre({required this.body, required this.envelopes});

  /// `{ ct, nonce }` en base64.
  final Map<String, String> body;

  /// `[{ appareilId, envType, wrappedKey }]`.
  final List<Map<String, Object>> envelopes;

  Map<String, Object> versJson() => {'body': body, 'envelopes': envelopes};
}

/// Un message chiffré qui ne s'ouvre pas sur cet appareil.
class E2eeIndechiffrable implements Exception {
  const E2eeIndechiffrable(this.raison, {this.dejaLu = false});

  final String raison;

  /// Ce message a déjà été déchiffré ici (enveloppe reçue deux fois) : rien de
  /// perdu, le texte est déjà rangé.
  final bool dejaLu;

  @override
  String toString() => 'E2eeIndechiffrable($raison${dejaLu ? ', déjà lu' : ''})';
}

/// Types de message Signal, tels que la bibliothèque les numérote — et tels
/// que le serveur les range (`env_type`, migration 104).
const int kSignalCliquet = CiphertextMessage.whisperType; // 2
const int kSignalAmorcage = CiphertextMessage.prekeyType; // 3

/// Issue d'une synchronisation, pour les journaux et les tests.
enum SynchroE2ee {
  /// Chiffrement fermé pour ce compte (`E2EE_INACTIF`). Rien n'est publié.
  inactif,

  /// Jeton sans appareil : il faut une reconnexion (`E2EE_APPAREIL_INCONNU`).
  appareilInconnu,

  /// Rien à faire : le serveur a déjà notre identité et assez de clés.
  aJour,

  /// Bundle publié (première fois, nouvelle identité, ou capacité montée).
  publie,

  /// Stock de clés à usage unique regarni.
  regarni,

  /// Échec réseau ou serveur. On réessaiera à la prochaine ouverture de
  /// session ; rien n'est cassé en attendant, la messagerie reste en clair.
  echec,
}

/// Fait passer les opérations une par une, dans l'ordre d'arrivée.
///
/// La bibliothèque Signal lit un état, le fait avancer, puis le réécrit. Deux
/// opérations entrelacées repartiraient du même état (docs/e2ee, chapitres 11
/// et 19). Ce verrou est le seul endroit où cette garantie se décide.
class VerrouSequentiel {
  Future<void> _fin = Future<void>.value();

  Future<T> executer<T>(Future<T> Function() action) {
    final resultat = _fin.then((_) => action());
    // La suite attend la fin de celle-ci, qu'elle réussisse ou non. Le corps
    // ne renvoie rien : un `=>` renverrait le Future attendu lui-même
    // (docs/e2ee, chapitre 26).
    _fin = resultat.then<void>((_) {}, onError: (Object _) {});
    return resultat;
  }
}

/// Le verrou de l'état Signal : d'abord l'ordre dans l'isolate
/// ([VerrouSequentiel]), puis l'exclusion entre isolates ([VerrouProcessus]).
///
/// Sur Android, l'isolate des notifications ouvre lui aussi des messages
/// (e2ee_notification.dart) : sans la seconde moitié, il repartirait du même
/// état de session que l'app.
class VerrouE2ee {
  VerrouE2ee({VerrouProcessus? processus, this.attenteMax})
      : _processus = processus ?? VerrouProcessus();

  final VerrouSequentiel _sequentiel = VerrouSequentiel();
  final VerrouProcessus _processus;

  /// Attente maximale du verrou de processus, par opération. `null` : sans
  /// limite (l'app). L'isolate des notifications, lui, abandonne.
  final Duration? attenteMax;

  Future<T> executer<T>(Future<T> Function() action) => _sequentiel.executer(
        () => _processus.tenir(
          action,
          echeance: attenteMax == null ? null : DateTime.now().add(attenteMax!),
        ),
      );
}

/// Le chiffrement de bout en bout de cet appareil, étape 1 : les clés.
///
/// Prépare l'identité Signal de l'appareil, la publie, garde le stock de clés
/// à usage unique garni et fait tourner la pré-clé signée. Ne chiffre encore
/// aucun message.
///
/// ── À qui appartient le coffre ──
///
/// Le coffre est lié au couple (compte, appareil) que le serveur annonce.
/// S'il a été écrit pour un autre — autre compte sur ce téléphone, ligne
/// d'appareil révoquée puis recréée —, il est vidé et une identité neuve est
/// créée. Publier l'identité d'un autre compte comme la sienne est
/// exactement ce qu'il faut empêcher (docs/e2ee, chapitre 22).
class E2eeService {
  E2eeService({
    required E2eeDatabase db,
    required CleDuCoffreStore cleDuCoffre,
    required E2eeApiPort api,
    E2eeGroupePort? groupes,
    DateTime Function()? horloge,
    VerrouProcessus? verrouProcessus,
  })  : _db = db,
        _coffre = CoffreE2ee(cleDuCoffre),
        _api = api,
        _groupes = groupes,
        _horloge = horloge ?? DateTime.now,
        _arrierePlan = false,
        _verrou = VerrouE2ee(processus: verrouProcessus) {
    _store = AlanyaSignalStore(_db, _coffre, horloge: _horloge, surAlerte: _noterAlerte);
  }

  /// Le service de l'isolate des notifications (Android, app en arrière-plan
  /// ou tuée) : il ne fait QUE lire.
  ///
  /// - Le coffre s'ouvre par [CoffreE2ee.ouvrirSansCreer] : une clé
  ///   introuvable fait abandonner, jamais créer une clé neuve puis effacer
  ///   l'état Signal comme le ferait [_ouvrirCoffre] dans l'app.
  /// - Rien n'est publié, regarni, tourné, effacé ni chiffré : il ne sert
  ///   qu'à [dechiffrer] et [chargeDejaLue]. [synchroniser] rend
  ///   [SynchroE2ee.echec] sans rien faire ; [chiffrer], [resceller] et
  ///   [oublier] lèvent [StateError] ; [demanderRenvoi] ne fait rien.
  /// - Groupes : [groupes] ne sert qu'à LIRE (boîtes de cet appareil, état
  ///   du groupe), pour ouvrir un message dont la clé n'est pas encore là.
  /// - Chaque opération renonce au verrou de processus après [attenteVerrou].
  E2eeService.arrierePlan({
    required E2eeDatabase db,
    required CleDuCoffreStore cleDuCoffre,
    required E2eeApiPort api,
    E2eeGroupePort? groupes,
    Duration attenteVerrou = const Duration(seconds: 15),
    VerrouProcessus? verrouProcessus,
  })  : _db = db,
        _coffre = CoffreE2ee(cleDuCoffre),
        _api = api,
        _groupes = groupes,
        _horloge = DateTime.now,
        _arrierePlan = true,
        _verrou = VerrouE2ee(processus: verrouProcessus, attenteMax: attenteVerrou) {
    _store = AlanyaSignalStore(_db, _coffre, horloge: _horloge, surAlerte: _noterAlerte);
  }

  static E2eeService? _instance;

  /// L'instance de l'application, ou `null` tant qu'elle n'est pas installée.
  static E2eeService? get maybeInstance => _instance;

  /// Remplace l'instance de l'application — tests seulement.
  @visibleForTesting
  static set instancePourTest(E2eeService? service) => _instance = service;

  /// Installe l'instance de l'application (une fois, au démarrage).
  static E2eeService installer(TalkyApiClient api) {
    final existant = _instance;
    if (existant != null) return existant;
    final service = E2eeService(
      db: E2eeDatabase.appareil(),
      cleDuCoffre: CleDuCoffreSecureStorage(),
      api: E2eeApiClient(api),
      groupes: E2eeGroupeClient(api),
    );
    unawaited(service.prechargerEtat());
    return _instance = service;
  }

  final E2eeDatabase _db;
  final CoffreE2ee _coffre;
  final E2eeApiPort _api;
  final E2eeGroupePort? _groupes;
  final DateTime Function() _horloge;

  /// Groupes chiffrés : version courante connue, état serveur en mémoire.
  final Map<int, int> _versionsGroupes = {};
  final Map<int, Map<String, dynamic>> _etatsGroupes = {};

  /// Dernier essai d'activation automatique de chaque groupe : un groupe qui
  /// n'est pas prêt (un membre sans la bonne version) n'est pas redemandé au
  /// serveur à chaque ouverture.
  final Map<int, DateTime> _essaisActivationGroupe = {};

  /// Monte d'un cran quand des clés de groupe arrivent : les écrans relisent
  /// les messages restés « en attente de la clé du groupe ».
  final ValueNotifier<int> groupesMisAJour = ValueNotifier(0);
  late final AlanyaSignalStore _store;
  final VerrouE2ee _verrou;

  /// Service de l'isolate des notifications : lecture seule.
  final bool _arrierePlan;

  void _interditEnArrierePlan(String operation) {
    if (_arrierePlan) {
      throw StateError('E2EE : « $operation » interdit dans l\'isolate des notifications');
    }
  }
  Future<SynchroE2ee>? _synchroEnCours;

  /// Réponses de `/api/e2ee/devices`, par conversation, pour
  /// [kE2eeCacheAppareils] : on ne redemande pas la liste à chaque message.
  final Map<int, ({DateTime le, Map<String, dynamic> reponse})> _appareilsEnCache = {};

  static const String _metaProprietaire = 'proprietaire';
  static const String _metaInactifJusqua = 'inactif_jusqua';
  static const String _metaProchainePreKey = 'prochaine_prekey';
  static const String _metaProchaineSpk = 'prochaine_spk';

  /// Le store, pour les étapes suivantes. Ne s'appelle que sous [executer].
  @visibleForTesting
  AlanyaSignalStore get store => _store;

  /// Fait passer [action] sous le verrou, coffre ouvert.
  Future<T> executer<T>(Future<T> Function() action) => _verrou.executer(() async {
        await _ouvrirCoffre();
        return action();
      });

  /// Synchronise les clés de cet appareil avec le serveur.
  ///
  /// À appeler à chaque ouverture de session. Une seule à la fois : un second
  /// appel pendant la première rend le même résultat. Ne lève jamais : un
  /// échec laisse la messagerie telle qu'elle est, en clair.
  Future<SynchroE2ee> synchroniser(int alanyaID) {
    if (_arrierePlan) return Future.value(SynchroE2ee.echec);
    return _synchroEnCours ??= _verrou
        .executer(() => _synchroniser(alanyaID))
        .catchError((Object e, StackTrace st) {
      debugPrint('[E2EE] synchronisation impossible : $e');
      return SynchroE2ee.echec;
    }).whenComplete(() {
      _synchroEnCours = null;
    });
  }

  /// Oublie tout : identité, sessions, pré-clés, clé du coffre.
  ///
  /// [retirerDuServeur] : retire aussi le bundle publié — à faire tant que la
  /// session est encore valide, donc AVANT d'effacer les jetons. Un échec du
  /// retrait n'empêche pas l'oubli local : la déconnexion est un geste de
  /// sécurité, elle ne doit pas attendre le réseau.
  Future<void> oublier({bool retirerDuServeur = false}) => _verrou.executer(() async {
        _interditEnArrierePlan('oublier');
        if (retirerDuServeur) {
          try {
            await _api.retirer().timeout(const Duration(seconds: 5));
          } catch (e) {
            debugPrint('[E2EE] retrait du bundle impossible : $e');
          }
        }
        await _db.toutEffacer();
        _urlsMediasChiffres.clear();
        await _coffre.detruire();
        _inscritEnMemoire = false;
        conversationsChiffrees.value = const {};
        comptesAvecAlerte.value = const {};
      });

  // ── Conversations chiffrées ────────────────────────────────────────────

  /// Date de passage en chiffré de chaque conversation que CET appareil sait
  /// chiffrée. L'écran de discussion s'y abonne pour poser la bannière
  /// « chiffré à partir d'ici » ; l'envoi la lit sans attendre de base.
  final ValueNotifier<Map<int, DateTime>> conversationsChiffrees = ValueNotifier(const {});

  /// Note qu'une conversation est chiffrée. À sens unique : rien ne la
  /// ramène en clair, et un « non » du serveur après un « oui » est ignoré
  /// (docs/e2ee, chapitre 21).
  ///
  /// [dateDuServeur] : [depuis] est `conversation.e2ee_since` lui-même
  /// (réponse de `/api/e2ee/devices`, événement `conversation:e2ee`). Elle
  /// remplace alors la date notée. Sinon — date d'un premier message chiffré
  /// reçu, heure d'un refus —, [depuis] est postérieure ou égale à la vraie,
  /// et seule la première notée est gardée.
  Future<void> noterConversationChiffree(
    int conversationID,
    DateTime depuis, {
    bool dateDuServeur = false,
  }) {
    final connue = conversationsChiffrees.value[conversationID];
    final aEcrire = connue == null ||
        (dateDuServeur && connue.millisecondsSinceEpoch != depuis.millisecondsSinceEpoch);
    if (!aEcrire) return Future<void>.value();
    conversationsChiffrees.value = {...conversationsChiffrees.value, conversationID: depuis};
    return _verrou.executer(() => _db.customStatement(
          dateDuServeur
              ? 'INSERT INTO e2ee_conversations (conv, depuis) VALUES (?, ?) '
                  'ON CONFLICT(conv) DO UPDATE SET depuis = excluded.depuis'
              : 'INSERT OR IGNORE INTO e2ee_conversations (conv, depuis) VALUES (?, ?)',
          [conversationID, depuis.millisecondsSinceEpoch],
        ));
  }

  /// Cet appareil est-il inscrit au chiffrement (identité publiée pour un
  /// compte) ? Lecture locale seule : c'est ce qui évite tout appel réseau
  /// pour les comptes hors cohorte.
  Future<bool> estInscrit() async {
    final inscrit = await _db.lireMeta(_metaProprietaire) != null;
    _inscritEnMemoire = inscrit;
    return inscrit;
  }

  // ── État en mémoire, pour l'envoi ──────────────────────────────────────
  //
  // L'envoi d'un message est un chemin critique : son émission ne doit pas
  // attendre une lecture de base quand le chiffrement ne le concerne pas. Ces
  // deux valeurs (`_inscritEnMemoire`, `conversationsChiffrees`), chargées au
  // démarrage et tenues à jour, permettent à l'envoi de décider SANS
  // attendre : compte non inscrit, ou conversation non chiffrée → émission
  // immédiate, comme avant le chiffrement.

  bool _inscritEnMemoire = false;

  /// Inscrit, d'après la dernière lecture ou synchronisation.
  bool get inscritEnMemoire => _inscritEnMemoire;

  /// Conversation connue chiffrée, sans lecture de base.
  bool estChiffreeEnMemoire(int conversationID) =>
      conversationsChiffrees.value.containsKey(conversationID);

  /// Charge l'état en mémoire. À appeler au démarrage ; sans effet si rien
  /// n'existe encore.
  ///
  /// La lecture passe sous le verrou : une conversation notée pendant le
  /// démarrage est écrite APRÈS elle, et ce qui a été noté en mémoire
  /// entre-temps l'emporte sur la base.
  Future<void> prechargerEtat() async {
    try {
      await estInscrit();
      final rows = await _verrou.executer(
        () => _db.customSelect('SELECT conv, depuis FROM e2ee_conversations').get(),
      );
      final alertes = await _verrou.executer(
        () => _db.customSelect('SELECT DISTINCT nom FROM e2ee_alertes_cles WHERE vue = 0').get(),
      );
      final medias = await _verrou.executer(
        () => _db.customSelect('SELECT url FROM e2ee_cles_medias').get(),
      );
      _urlsMediasChiffres.addAll(medias.map((r) => r.read<String>('url')));
      comptesAvecAlerte.value = {
        ...comptesAvecAlerte.value,
        for (final r in alertes) r.read<String>('nom'),
      };
      conversationsChiffrees.value = {
        for (final r in rows)
          r.read<int>('conv'): DateTime.fromMillisecondsSinceEpoch(r.read<int>('depuis')),
        ...conversationsChiffrees.value,
      };
    } catch (e) {
      debugPrint('[E2EE] préchargement de l\'état impossible : $e');
    }
  }

  /// Oublie la liste d'appareils d'une conversation : la prochaine écriture
  /// la redemande. À appeler quand le serveur signale un appareil disparu.
  void oublierAppareils(int conversationID) => _appareilsEnCache.remove(conversationID);

  /// Demandes de liste en cours, une par conversation : deux écritures
  /// rapprochées ne la demandent pas deux fois.
  final Map<int, Future<Map<String, dynamic>>> _appareilsEnVol = {};

  Future<Map<String, dynamic>> _rafraichirAppareils(int conversationID) {
    final enVol = _appareilsEnVol[conversationID];
    if (enVol != null) return enVol;
    final demande = _api.appareils(conversationID).then((reponse) {
      _appareilsEnCache[conversationID] = (le: _horloge(), reponse: reponse);
      return reponse;
    });
    _appareilsEnVol[conversationID] = demande;
    demande.then<void>(
      (_) => _appareilsEnVol.remove(conversationID),
      onError: (Object _) => _appareilsEnVol.remove(conversationID),
    );
    return demande;
  }

  /// Prépare la liste d'appareils dès l'ouverture d'une discussion, pour que
  /// le premier message n'attende pas le réseau. Sans effet si la liste en
  /// mémoire est récente ; jamais d'erreur.
  Future<void> prechargerAppareils(int conversationID) async {
    final enCache = _appareilsEnCache[conversationID];
    if (enCache != null && _horloge().difference(enCache.le) < kE2eeCacheAppareils) return;
    try {
      await _rafraichirAppareils(conversationID);
    } catch (e) {
      debugPrint('[E2EE] préchargement des appareils de $conversationID impossible : $e');
    }
  }

  /// Liste à jour jointe par le serveur à un refus de couverture
  /// (`E2EE_APPAREILS_CHANGES`) : elle remplace celle en mémoire, et le
  /// message repart chiffré pour les bons appareils sans autre aller-retour.
  void recevoirAppareils(int conversationID, Map<String, dynamic> reponse) {
    _appareilsEnCache[conversationID] = (le: _horloge(), reponse: reponse);
  }

  /// Tous les appareils qui liront ce message ouvrent-ils les fichiers
  /// chiffrés ? Un appareil resté sur une version antérieure afficherait un
  /// fichier illisible : on joint alors le fichier en clair, comme avant.
  ///
  /// Même liste que [chiffrer] (celle en mémoire, sinon demandée). Liste
  /// injoignable : oui — le message, lui, attendra la liste de toute façon,
  /// et dans le doute on ne dépose pas un fichier en clair.
  Future<bool> appareilsLisentLesFichiers(int conversationID) async {
    var reponse = _appareilsEnCache[conversationID]?.reponse;
    if (reponse == null || reponse['e2eeSince'] == null) {
      try {
        reponse = await _rafraichirAppareils(conversationID);
      } catch (e) {
        debugPrint('[E2EE] appareils de $conversationID injoignables : $e');
        return true;
      }
    }
    for (final c in (reponse['cibles'] as List? ?? const [])) {
      final capacite = c is Map ? (c['capacite'] as num?)?.toInt() : null;
      if (capacite == null || capacite < kE2eeCapaciteFichiers) return false;
    }
    return true;
  }

  /// La conversation est-elle chiffrée, d'après ce que CET appareil a vu ?
  Future<bool> estChiffree(int conversationID) async {
    final rows = await _db.customSelect(
      'SELECT 1 FROM e2ee_conversations WHERE conv = ?',
      variables: [Variable.withInt(conversationID)],
    ).get();
    return rows.isNotEmpty;
  }

  // ── Code de sécurité et alertes de clé ─────────────────────────────────

  /// Comptes (alanyaID en texte) dont une clé a changé, ou chez qui un
  /// appareil est apparu, sans que l'utilisateur l'ait encore vu. L'écran de
  /// discussion s'y abonne pour afficher l'avertissement.
  final ValueNotifier<Set<String>> comptesAvecAlerte = ValueNotifier(const {});

  void _noterAlerte(String nom) {
    if (comptesAvecAlerte.value.contains(nom)) return;
    comptesAvecAlerte.value = {...comptesAvecAlerte.value, nom};
  }

  /// L'utilisateur a vu l'avertissement pour [alanyaID] : il ne revient pas
  /// tant qu'aucune autre clé ne change.
  Future<void> marquerAlertesVues(int alanyaID) async {
    comptesAvecAlerte.value = {...comptesAvecAlerte.value}..remove('$alanyaID');
    await _verrou.executer(() => _db.customStatement(
          'UPDATE e2ee_alertes_cles SET vue = 1 WHERE nom = ? AND vue = 0',
          ['$alanyaID'],
        ));
  }

  /// Le code de sécurité de la conversation à deux [conversationID], ou
  /// `null` si elle n'est pas chiffrée ou compte plus de deux personnes.
  ///
  /// La liste d'appareils est redemandée (pas de cache) et les sessions
  /// manquantes sont ouvertes avant le calcul : les deux téléphones doivent
  /// voir les mêmes appareils pour obtenir le même code.
  Future<CodeSecurite?> codeSecurite({
    required int conversationID,
    required int moi,
  }) async {
    final reponse = await _api.appareils(conversationID);
    _appareilsEnCache[conversationID] = (le: _horloge(), reponse: reponse);
    final cibles = [
      for (final c in (reponse['cibles'] as List? ?? const []))
        Map<String, dynamic>.from(c as Map),
    ];
    final autres = {
      for (final c in cibles)
        if (c['estMoi'] != true && (c['alanyaID'] as num?)?.toInt() != moi)
          (c['alanyaID'] as num).toInt(),
    };
    if (autres.length != 1) return null;
    final lui = autres.single;

    return executer(() async {
      await _ouvrirSessions(cibles);
      final mesCles = <IdentityKey>[(await _store.getIdentityKeyPair()).getPublicKey()];
      final sesCles = <IdentityKey>[];
      var manquants = (reponse['autresSansCles'] as List? ?? const []).length +
          (reponse['mesAppareilsSansCles'] as List? ?? const []).length;
      for (final c in cibles) {
        final cle = await _store.getIdentity(_adresse(c));
        if (cle == null) {
          manquants += 1;
        } else if ((c['alanyaID'] as num).toInt() == lui) {
          sesCles.add(cle);
        } else {
          mesCles.add(cle);
        }
      }
      if (sesCles.isEmpty) return null;
      final calcul = calculerCodeSecurite(
        moi: moi,
        mesCles: mesCles,
        correspondant: lui,
        sesCles: sesCles,
      );
      final rows = await _db.customSelect(
        'SELECT empreinte FROM e2ee_verifications WHERE conv = ?',
        variables: [Variable.withInt(conversationID)],
      ).get();
      return CodeSecurite(
        chiffres: calcul.chiffres,
        empreinte: calcul.empreinte,
        verifie: rows.isNotEmpty && rows.first.read<String>('empreinte') == calcul.empreinte,
        appareilsManquants: manquants,
      );
    });
  }

  /// Retient que le code [empreinte] de [conversationID] a été comparé.
  Future<void> marquerVerifie(int conversationID, String empreinte) =>
      _verrou.executer(() => _db.customStatement(
            'INSERT INTO e2ee_verifications (conv, empreinte, le) VALUES (?, ?, ?) '
            'ON CONFLICT(conv) DO UPDATE SET empreinte = excluded.empreinte, le = excluded.le',
            [conversationID, empreinte, _horloge().millisecondsSinceEpoch],
          ));

  /// Retire la marque « vérifié » de [conversationID].
  Future<void> retirerVerification(int conversationID) =>
      _verrou.executer(() => _db.customStatement(
            'DELETE FROM e2ee_verifications WHERE conv = ?',
            [conversationID],
          ));

  // ── Chiffrer ───────────────────────────────────────────────────────────

  /// Chiffre [charge] pour tous les appareils de la conversation (ceux du
  /// correspondant et MES autres appareils), ou rend `null` si la
  /// conversation n'est pas chiffrée — on écrit alors en clair, comme avant.
  ///
  /// Le corps est chiffré UNE fois (AES-256-GCM, clé neuve) ; seule la clé de
  /// 32 octets est scellée par la session Signal de chaque appareil.
  ///
  /// Une session n'est ouverte — donc une clé à usage unique consommée chez le
  /// destinataire — que pour un appareil sans session, ou dont la clé
  /// d'identité a changé depuis (réinstallation). Jamais à chaque envoi
  /// (docs/e2ee, chapitre 13).
  ///
  /// Lève si la conversation est chiffrée mais que rien n'a pu être chiffré
  /// pour le correspondant : le message reste alors en file, jamais en clair.
  Future<EnvoiChiffre?> chiffrer({
    required int conversationID,
    required int moi,
    required ChargeE2ee charge,
  }) async {
    _interditEnArrierePlan('chiffrer');
    // La liste en mémoire sert, quel que soit son âge : la redemander avant
    // chaque message coûtait un aller-retour sur le chemin critique (2 à 3 s
    // mesurées entre le Cameroun et le serveur). Si elle a vieilli, le
    // serveur refuse l'envoi avec la liste à jour (`E2EE_APPAREILS_CHANGES`)
    // et le message repart aussitôt. Une liste ancienne est quand même
    // rafraîchie, en arrière-plan.
    //
    // Exception : une liste prise avant le passage en chiffré ne dit pas pour
    // qui chiffrer — on attend alors la nouvelle.
    final enCache = _appareilsEnCache[conversationID];
    final Map<String, dynamic> reponse;
    final perimeeAvantChiffrement = enCache != null &&
        enCache.reponse['e2eeSince'] == null &&
        await estChiffree(conversationID);
    if (enCache != null && !perimeeAvantChiffrement) {
      reponse = enCache.reponse;
      if (_horloge().difference(enCache.le) >= kE2eeCacheAppareils) {
        unawaited(_rafraichirAppareils(conversationID).then<void>(
          (_) {},
          onError: (Object e) => debugPrint('[E2EE] rafraîchissement des appareils : $e'),
        ));
      }
    } else {
      reponse = await _rafraichirAppareils(conversationID);
    }
    final depuis = _date(reponse['e2eeSince']);
    if (depuis == null && !await estChiffree(conversationID)) return null;
    if (depuis != null) {
      await noterConversationChiffree(conversationID, depuis, dateDuServeur: true);
    }

    // Groupe chiffré : un seul corps, à la version du trousseau.
    final versionAnnoncee = (reponse['cleVersion'] as num?)?.toInt() ?? 0;
    if (versionAnnoncee > 0 || await estGroupeChiffre(conversationID)) {
      final avecCleG = charge.cleReactions != null
          ? charge
          : charge.avecCleReactions(
              base64Encode(await executer(() => _cleReactionsPourEnvoi(charge.id))),
            );
      return executer(() => _chiffrerGroupe(conversationID, moi, avecCleG, versionAnnoncee));
    }

    final cibles = [
      for (final c in (reponse['cibles'] as List? ?? const []))
        Map<String, dynamic>.from(c as Map),
    ];
    // Clé des réactions : tirée à l'envoi, reprise à chaque rescellement.
    final avecCle = charge.cleReactions != null
        ? charge
        : charge.avecCleReactions(
            base64Encode(await executer(() => _cleReactionsPourEnvoi(charge.id))),
          );
    return executer(() => _chiffrerPour(cibles, moi, avecCle));
  }

  /// Ouvre une session avec chaque cible qui n'en a pas, ou dont la clé
  /// d'identité annoncée a changé (réinstallation). Un appareil dont le
  /// bundle est refusé reste sans session : on ne lui écrira pas.
  Future<void> _ouvrirSessions(List<Map<String, dynamic>> cibles) async {
    _store.debutLot = _horloge().millisecondsSinceEpoch;
    try {
      // Sessions à ouvrir : aucune session, ou identité changée.
      final aOuvrir = <int>[];
      for (final c in cibles) {
        final adresse = _adresse(c);
        final connue = await _store.getIdentity(adresse);
        final annoncee = c['identityKey'] as String?;
        final changee = connue != null &&
            annoncee != null &&
            base64Encode(connue.serialize()) != annoncee;
        final renouveler = _sessionsARenouveler.remove(_cleSession(adresse));
        if (renouveler || !await _store.containsSession(adresse) || changee) {
          aOuvrir.add((c['appareilId'] as num).toInt());
        }
      }
      if (aOuvrir.isNotEmpty) {
        final reponse = await _api.bundles(aOuvrir);
        for (final b in (reponse['bundles'] as List? ?? const [])) {
          final bundle = Map<String, dynamic>.from(b as Map);
          final adresse = SignalProtocolAddress(
            '${bundle['alanyaID']}',
            (bundle['appareilId'] as num).toInt(),
          );
          try {
            await SessionBuilder.fromSignalStore(_store, adresse)
                .processPreKeyBundle(_preKeyBundle(bundle));
          } catch (e) {
            // Signature invalide, clé mal formée : on n'écrit pas à cet
            // appareil plutôt que de lui envoyer ce qu'il ne lira pas.
            debugPrint('[E2EE] session impossible avec $adresse : $e');
          }
        }
      }
    } finally {
      _store.debutLot = null;
    }
  }

  Future<EnvoiChiffre> _chiffrerPour(
    List<Map<String, dynamic>> cibles,
    int moi,
    ChargeE2ee charge,
  ) async {
    await _ouvrirSessions(cibles);

    // Le corps, une fois.
    final cle = _aleatoire(32);
    final aes = AesGcm.with256bits();
    final boite = await aes.encrypt(
      utf8.encode(charge.encoder()),
      secretKey: SecretKey(cle),
      nonce: _aleatoire(12),
    );

    // La clé, scellée pour chaque appareil qui a une session.
    final enveloppes = <Map<String, Object>>[];
    var pourLeCorrespondant = 0;
    for (final c in cibles) {
      final adresse = _adresse(c);
      if (!await _store.containsSession(adresse)) continue;
      final message = await SessionCipher.fromStore(_store, adresse).encrypt(cle);
      enveloppes.add({
        'appareilId': adresse.getDeviceId(),
        'envType': message.getType(),
        'wrappedKey': base64Encode(message.serialize()),
      });
      if (c['estMoi'] != true && (c['alanyaID'] as num?)?.toInt() != moi) {
        pourLeCorrespondant += 1;
      }
    }
    if (pourLeCorrespondant == 0) {
      throw const E2eeIndechiffrable('aucun appareil du correspondant n\'a pu être atteint');
    }

    return EnvoiChiffre(
      body: {
        'ct': base64Encode([...boite.cipherText, ...boite.mac.bytes]),
        'nonce': base64Encode(boite.nonce),
      },
      envelopes: enveloppes,
    );
  }

  // ── Rescellement : modifier, renvoyer ──────────────────────────────────

  /// Chiffre à nouveau un message déjà envoyé, pour TOUS les appareils
  /// actuels, et le fait remplacer sur le serveur (`e2ee:resceller`).
  ///
  /// [edition] : le texte a changé (modification) ; sinon c'est un renvoi,
  /// même texte, pour un appareil qui n'a pas pu ouvrir le premier envoi.
  /// [pourAppareil] : cet appareil a demandé le renvoi — sa session est
  /// rouverte de zéro, l'ancienne étant justement celle qui ne marche pas.
  ///
  /// La charge est liée au numéro du message (`m:<msgID>`), que le
  /// destinataire vérifie : cet appareil n'a plus forcément le `clientId`
  /// d'origine (la ligne locale est réécrite en `srv_<msgID>` à l'accusé).
  Future<ResultatRescellement> resceller({
    required int conversationID,
    required int msgID,
    required int moi,
    required String? texte,
    String? reponseA,
    String? citation,
    required bool edition,
    int? pourAppareil,
    MediaE2ee? media,
  }) async {
    _interditEnArrierePlan('resceller');
    if (pourAppareil != null) await _repartirSession(conversationID, pourAppareil);
    for (var essai = 0; essai < 3; essai++) {
      final envoi = await chiffrer(
        conversationID: conversationID,
        moi: moi,
        charge: ChargeE2ee(
          id: ChargeE2ee.idRescellement(msgID),
          conv: conversationID,
          texte: texte,
          reponseA: reponseA,
          citation: citation,
          media: media,
        ),
      );
      if (envoi == null) return const ResultatRescellement(ok: false, code: 'E2EE_FIL_CLAIR');
      final r = await _api.resceller({
        'msgID': msgID,
        'edition': edition,
        ...envoi.versJson(),
      });
      if (r['ok'] != false) {
        return ResultatRescellement(ok: true, editedAt: _date(r['editedAt']));
      }
      // Groupe : la clé a changé entre-temps ; on relève la boîte et on
      // rescelle avec la nouvelle.
      if (r['code'] == 'E2EE_CLE_VERSION') {
        final courante = (r['courante'] as num?)?.toInt() ?? 0;
        if (courante > 0) await noterVersionGroupe(conversationID, courante);
        await releverBoites(conversationID: conversationID);
        continue;
      }
      final appareils = r['appareils'];
      if (r['code'] == 'E2EE_APPAREILS_CHANGES' && appareils is Map) {
        recevoirAppareils(conversationID, Map<String, dynamic>.from(appareils));
        continue;
      }
      return ResultatRescellement(ok: false, code: r['code']?.toString());
    }
    return const ResultatRescellement(ok: false, code: 'E2EE_APPAREILS_CHANGES');
  }

  /// Sessions à rouvrir au prochain chiffrement, même si elles existent
  /// (`nom.appareil`).
  final Set<String> _sessionsARenouveler = {};

  static String _cleSession(SignalProtocolAddress a) => '${a.getName()}.${a.getDeviceId()}';

  /// Fait rouvrir la session avec [appareilId] au prochain chiffrement, à
  /// partir de son bundle publié. La liste d'appareils est redemandée
  /// d'abord — l'appareil a pu être réinstallé, avec une autre identité.
  ///
  /// La session n'est PAS supprimée : libsignal archive l'état courant en
  /// traitant le nouveau bundle, et le garde pour déchiffrer. Les messages
  /// que l'appareil nous a déjà envoyés avec l'ancienne session restent ainsi
  /// lisibles (constaté sur téléphones le 26/11 : la suppression rendait
  /// illisible le message en route au même moment).
  Future<void> _repartirSession(int conversationID, int appareilId) async {
    final reponse = await _rafraichirAppareils(conversationID);
    for (final c in (reponse['cibles'] as List? ?? const [])) {
      final cible = Map<String, dynamic>.from(c as Map);
      if ((cible['appareilId'] as num?)?.toInt() != appareilId) continue;
      _sessionsARenouveler.add(_cleSession(_adresse(cible)));
    }
  }

  /// Une page des messages chiffrés dont l'enveloppe de cet appareil n'est
  /// pas remise. Rien pour un appareil que le chiffrement n'a pas inscrit.
  Future<Map<String, dynamic>> enveloppesEnAttente({int apres = 0}) async {
    if (!_inscritEnMemoire) return const {'messages': [], 'hasMore': false};
    return _api.enAttente(apres: apres);
  }

  /// Demande aux appareils des auteurs de resceller ces messages.
  void demanderRenvoi(List<int> msgIDs) {
    if (msgIDs.isEmpty || _arrierePlan) return;
    _api.demanderRenvoi(msgIDs);
  }

  // ── Déchiffrer ─────────────────────────────────────────────────────────

  /// Ouvre un message chiffré reçu du serveur (temps réel, historique ou
  /// copie pour mes autres appareils).
  ///
  /// [message] est la ligne telle que le serveur la rend : `senderID`,
  /// `conversationID`, `clientId`, `body { ct, nonce, senderAppareilId }`,
  /// `envelope { envType, wrappedKey }`.
  ///
  /// Lève [E2eeIndechiffrable] ; `dejaLu` dit si le message avait déjà été
  /// ouvert ici (enveloppe reçue deux fois) — dans ce cas rien n'est perdu.
  ///
  /// Une seule transaction : la session avancée par libsignal et la charge
  /// rangée dans `e2ee_lus` s'écrivent ensemble ou pas du tout. Sinon, un
  /// processus tué entre les deux laisserait une enveloppe consommée sans
  /// texte rangé — et le message illisible pour l'autre isolate.
  Future<ChargeE2ee> dechiffrer(Map<String, dynamic> message) =>
      executer(() => _db.transaction(() => _dechiffrer(message)));

  Future<ChargeE2ee> _dechiffrer(Map<String, dynamic> message) async {
    final body = message['body'];
    final enveloppe = message['envelope'];
    if (body is Map && body['cleVersion'] != null) {
      final clientIdG = (message['clientId'] ?? message['clientID'])?.toString();
      final convG = (message['conversationID'] as num?)?.toInt();
      if (clientIdG == null || convG == null) throw const E2eeIndechiffrable('ligne incomplète');
      // Pas de cliquet ici : rouvrir est toujours possible. La charge est
      // quand même rangée, pour que la notification la trouve sans réseau.
      final empreinteG = sha256.convert(utf8.encode('g:${body['ct']}')).toString();
      return _finirCharge(message, utf8.encode(await _ouvrirGroupe(message, body)), clientIdG, convG,
          empreinte: empreinteG);
    }
    if (body is! Map || enveloppe is! Map) {
      throw const E2eeIndechiffrable('aucune enveloppe pour cet appareil');
    }
    final emetteur = (message['senderID'] as num?)?.toInt();
    final appareilEmetteur = (body['senderAppareilId'] as num?)?.toInt();
    final clientId = (message['clientId'] ?? message['clientID'])?.toString();
    final conv = (message['conversationID'] as num?)?.toInt();
    if (emetteur == null || appareilEmetteur == null || clientId == null || conv == null) {
      throw const E2eeIndechiffrable('ligne incomplète');
    }
    final msgIdLu = (message['msgID'] as num?)?.toInt() ?? int.tryParse('${message['msgID']}');
    final wrappedKey = enveloppe['wrappedKey']?.toString() ?? '';
    final empreinte = sha256.convert(utf8.encode(wrappedKey)).toString();

    // Déjà ouvert ici (par l'autre isolate, ou par celui-ci) : on relit la
    // charge rangée. Rouvrir l'enveloppe échouerait — la clé de message a
    // servi — et ferait croire le message illisible.
    if (msgIdLu != null && msgIdLu > 0) {
      final rangee = await _lireLu(msgIdLu, empreinte: empreinte);
      if (rangee != null) {
        final ChargeE2ee charge;
        try {
          charge = ChargeE2ee.lire(
            rangee.charge,
            clientIdAttendu: clientId,
            convAttendue: conv,
            msgIdAttendu: msgIdLu,
          );
        } on ChargeRefusee catch (e) {
          throw E2eeIndechiffrable('charge refusée : ${e.raison}');
        }
        await _apresLecture(charge, message, msgIdLu);
        // Ouvert ailleurs : l'alerte de clé éventuelle a été notée en base
        // par l'autre isolate, pas dans la mémoire de celui-ci.
        await _rechargerAlertes();
        return charge;
      }
    }

    final adresse = SignalProtocolAddress('$emetteur', appareilEmetteur);
    final scellee = base64Decode(wrappedKey);
    final type = (enveloppe['envType'] as num?)?.toInt();

    final Uint8List cle;
    try {
      final cipher = SessionCipher.fromStore(_store, adresse);
      if (type == kSignalAmorcage) {
        cle = await cipher.decrypt(PreKeySignalMessage(Uint8List.fromList(scellee)));
      } else if (type == kSignalCliquet) {
        cle = await cipher.decryptFromSignal(SignalMessage.fromSerialized(Uint8List.fromList(scellee)));
      } else {
        throw E2eeIndechiffrable('type d\'enveloppe inconnu : $type');
      }
    } on DuplicateMessageException {
      throw const E2eeIndechiffrable('message déjà déchiffré', dejaLu: true);
    } on E2eeIndechiffrable {
      rethrow;
    } on InvalidMessageException catch (e) {
      throw E2eeIndechiffrable('message invalide : ${e.detailMessage}');
    } on NoSessionException {
      throw const E2eeIndechiffrable('aucune session avec cet appareil');
    } catch (e) {
      throw E2eeIndechiffrable('$e');
    }

    final ct = base64Decode(body['ct']?.toString() ?? '');
    if (ct.length < 16) throw const E2eeIndechiffrable('corps tronqué');
    final aes = AesGcm.with256bits();
    final List<int> clair;
    try {
      clair = await aes.decrypt(
        SecretBox(
          ct.sublist(0, ct.length - 16),
          nonce: base64Decode(body['nonce']?.toString() ?? ''),
          mac: Mac(ct.sublist(ct.length - 16)),
        ),
        secretKey: SecretKey(cle),
      );
    } on SecretBoxAuthenticationError {
      throw const E2eeIndechiffrable('corps altéré');
    }
    return _finirCharge(message, clair, clientId, conv, empreinte: empreinte);
  }

  /// La charge déchiffrée : vérifiée (message, conversation), rangée dans
  /// `e2ee_lus` si [empreinte] est donnée, puis ses clés de réactions et de
  /// fichier rangées. Commune aux deux formats.
  Future<ChargeE2ee> _finirCharge(
    Map<String, dynamic> message,
    List<int> clair,
    String clientId,
    int conv, {
    String? empreinte,
  }) async {
    final msgIdLu = (message['msgID'] as num?)?.toInt() ?? int.tryParse('${message['msgID']}');
    final brut = utf8.decode(clair);
    final ChargeE2ee charge;
    try {
      charge = ChargeE2ee.lire(
        brut,
        clientIdAttendu: clientId,
        convAttendue: conv,
        msgIdAttendu: msgIdLu,
      );
    } on ChargeRefusee catch (e) {
      throw E2eeIndechiffrable('charge refusée : ${e.raison}');
    }
    if (empreinte != null && msgIdLu != null && msgIdLu > 0) {
      await _ecrireLu(msgIdLu, empreinte, brut, message);
    }
    await _apresLecture(charge, message, msgIdLu);
    return charge;
  }

  /// Ce que la lecture d'un message laisse derrière elle : sa clé de
  /// réactions, la clé de son fichier. Rejoué à chaque relecture depuis
  /// `e2ee_lus` : sans effet si c'est déjà fait, et c'est ce qui remplit la
  /// mémoire de CET isolate (`_urlsMediasChiffres`) quand l'autre a ouvert.
  Future<void> _apresLecture(ChargeE2ee charge, Map<String, dynamic> message, int? msgID) async {
    final cr = charge.cleReactions;
    if (cr != null && msgID != null && msgID > 0) {
      try {
        final octets = base64Decode(cr);
        if (octets.length == 32) await _ecrireCleReactions('m:$msgID', Uint8List.fromList(octets));
      } on FormatException {
        // Clé mal formée : les réactions à ce message resteront illisibles.
      }
    }
    final media = charge.media;
    final url = message['mediaUrl']?.toString();
    if (media != null && url != null && url.isNotEmpty) {
      await _ecrireCleMedia(url, base64Decode(media.cle));
    }
  }

  Future<void> _rechargerAlertes() async {
    final alertes = await _db
        .customSelect('SELECT DISTINCT nom FROM e2ee_alertes_cles WHERE vue = 0')
        .get();
    for (final r in alertes) {
      _noterAlerte(r.read<String>('nom'));
    }
  }

  // ── Messages déjà lus (`e2ee_lus`) ─────────────────────────────────────

  static String _adresseLu(int msgID) => 'lu/$msgID';

  /// Range la charge [brut] d'un message ouvert, scellée par le coffre, avec
  /// ce qu'il faut pour en faire un aperçu de notification sans la ligne du
  /// serveur (type, vue unique, nom du fichier).
  Future<void> _ecrireLu(int msgID, String empreinte, String brut, Map<String, dynamic> message) async {
    final vueUnique = message['isViewOnce'] == true || message['isViewOnce'] == 1 || '${message['isViewOnce']}' == '1';
    final contenu = jsonEncode({
      'c': brut,
      't': (message['type'] as num?)?.toInt() ?? int.tryParse('${message['type']}') ?? 0,
      if (vueUnique) 'vu': 1,
      if (message['mediaName'] != null) 'n': message['mediaName'].toString(),
    });
    final scelle = await _coffre.sceller(Uint8List.fromList(utf8.encode(contenu)), _adresseLu(msgID));
    await _db.customStatement(
      'INSERT OR REPLACE INTO e2ee_lus (msg_id, empreinte, charge, le) VALUES (?, ?, ?, ?)',
      [msgID, empreinte, scelle, _horloge().millisecondsSinceEpoch],
    );
  }

  /// La charge rangée pour [msgID] : celle de cette enveloppe si
  /// [empreinte] est donnée, sinon la plus récente. `null` si rien, ou si
  /// elle ne s'ouvre plus (coffre changé).
  Future<MessageDejaLu?> _lireLu(int msgID, {String? empreinte}) async {
    final rows = await _db.customSelect(
      empreinte == null
          ? 'SELECT charge FROM e2ee_lus WHERE msg_id = ? ORDER BY le DESC LIMIT 1'
          : 'SELECT charge FROM e2ee_lus WHERE msg_id = ? AND empreinte = ?',
      variables: [
        Variable.withInt(msgID),
        if (empreinte != null) Variable.withString(empreinte),
      ],
    ).get();
    if (rows.isEmpty) return null;
    try {
      final clair = await _coffre.ouvrirEnregistrement(rows.first.read<Uint8List>('charge'), _adresseLu(msgID));
      final objet = jsonDecode(utf8.decode(clair));
      if (objet is! Map || objet['c'] is! String) return null;
      return MessageDejaLu(
        charge: objet['c'] as String,
        type: objet['t'] is int ? objet['t'] as int : 0,
        vueUnique: objet['vu'] == 1,
        nomFichier: objet['n'] is String ? objet['n'] as String : null,
      );
    } on CoffreIllisible {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Le message [msgID] a-t-il déjà été ouvert ici ? Sa charge et de quoi
  /// composer un aperçu, ou `null`. Pour l'isolate des notifications : l'app
  /// a pu ouvrir le message avant lui.
  Future<({ChargeE2ee charge, MessageDejaLu lu})?> chargeDejaLue({
    required int msgID,
    required int conversationID,
    String? clientId,
  }) =>
      executer(() async {
        final lu = await _lireLu(msgID);
        if (lu == null) return null;
        try {
          final charge = ChargeE2ee.lire(
            lu.charge,
            // L'identifiant de charge est vérifié à l'écriture ; ici, on ne
            // relit que ce que ce même appareil a rangé sous ce numéro.
            clientIdAttendu: clientId ?? _idDeCharge(lu.charge),
            convAttendue: conversationID,
            msgIdAttendu: msgID,
          );
          return (charge: charge, lu: lu);
        } on ChargeRefusee {
          return null;
        }
      });

  static String _idDeCharge(String brut) {
    try {
      final objet = jsonDecode(brut.substring(ChargeE2ee.prefixe.length));
      if (objet is Map && objet['id'] is String) return objet['id'] as String;
    } catch (_) {}
    return '';
  }

  // ── Réactions ──────────────────────────────────────────────────────────
  //
  // Une réaction est chiffrée par la clé de réactions du message, transmise
  // dans sa charge : quiconque lit le message lit ses réactions, le serveur
  // non. Pas d'enveloppe par appareil — une réaction n'est qu'un emoji, et
  // la clé est déjà là où le message a été lu.

  Future<Uint8List?> _lireCleReactions(String cle) async {
    final rows = await _db.customSelect(
      'SELECT valeur FROM e2ee_cles_reactions WHERE cle = ?',
      variables: [Variable.withString(cle)],
    ).get();
    if (rows.isEmpty) return null;
    try {
      return await _coffre.ouvrirEnregistrement(rows.first.read<Uint8List>('valeur'), 'reactions/$cle');
    } on CoffreIllisible {
      return null;
    }
  }

  Future<void> _ecrireCleReactions(String cle, Uint8List valeur) async {
    final scelle = await _coffre.sceller(valeur, 'reactions/$cle');
    await _db.customStatement(
      'INSERT OR REPLACE INTO e2ee_cles_reactions (cle, valeur) VALUES (?, ?)',
      [cle, scelle],
    );
  }

  /// Sous le verrou. `m:<msgID>` (rescellement) : la clé existante ; sinon
  /// une clé neuve, rangée sous `c:<clientId>` jusqu'à l'accusé d'envoi.
  Future<Uint8List> _cleReactionsPourEnvoi(String id) async {
    final cle = id.startsWith('m:') ? id : 'c:$id';
    final existante = await _lireCleReactions(cle);
    if (existante != null) return existante;
    final neuve = _aleatoire(32);
    await _ecrireCleReactions(cle, neuve);
    return neuve;
  }

  /// L'accusé d'envoi donne son numéro au message : sa clé de réactions est
  /// rangée sous `m:<msgID>`.
  Future<void> rattacherCleReactions(String clientId, int msgID) => executer(() async {
        final cle = await _lireCleReactions('c:$clientId');
        if (cle == null) return;
        await _ecrireCleReactions('m:$msgID', cle);
        await _db.customStatement('DELETE FROM e2ee_cles_reactions WHERE cle = ?', ['c:$clientId']);
      });

  // ── Fichiers chiffrés ──────────────────────────────────────────────────
  //
  // La clé de chaque fichier chiffré (`e2ee_fichier.dart`) est rangée ici,
  // scellée par le coffre, sous l'adresse du fichier : c'est par elle que le
  // cache des médias la retrouve au téléchargement. Les adresses seules sont
  // gardées en mémoire, pour que l'interface sache SANS attendre qu'un
  // fichier ne se lit pas directement depuis le réseau.

  final Set<String> _urlsMediasChiffres = {};

  static String _cleUrl(String url) => normalizeBackendUrl(url.trim()) ?? url.trim();

  /// Ce fichier est-il chiffré (clé connue ici) ? Sans lecture de base.
  bool estMediaChiffre(String? url) =>
      url != null && url.isNotEmpty && _urlsMediasChiffres.contains(_cleUrl(url));

  /// Range la clé du fichier publié à [url].
  Future<void> noterCleMedia(String url, Uint8List cle) =>
      executer(() => _ecrireCleMedia(url, cle));

  /// La clé du fichier publié à [url], ou `null` s'il n'est pas chiffré (ou
  /// que sa clé n'est pas arrivée ici).
  Future<Uint8List?> cleMedia(String url) => executer(() async {
        final u = _cleUrl(url);
        final rows = await _db.customSelect(
          'SELECT valeur FROM e2ee_cles_medias WHERE url = ?',
          variables: [Variable.withString(u)],
        ).get();
        if (rows.isEmpty) return null;
        try {
          return await _coffre.ouvrirEnregistrement(rows.first.read<Uint8List>('valeur'), 'medias/$u');
        } on CoffreIllisible {
          return null;
        }
      });

  /// Ce que la charge doit dire du fichier publié à [url] : sa clé, son nom,
  /// sa vignette. `null` si le fichier n'est pas chiffré.
  Future<MediaE2ee?> mediaPourCharge(String? url, {String? nom, String? vignette}) async {
    if (url == null || url.isEmpty) return null;
    final cle = await cleMedia(url);
    if (cle == null) return null;
    return MediaE2ee(cle: base64Encode(cle), nom: nom, vignette: vignette);
  }

  Future<void> _ecrireCleMedia(String url, List<int> cle) async {
    if (cle.length != 32) return;
    final u = _cleUrl(url);
    final scelle = await _coffre.sceller(Uint8List.fromList(cle), 'medias/$u');
    await _db.customStatement(
      'INSERT OR REPLACE INTO e2ee_cles_medias (url, valeur) VALUES (?, ?)',
      [u, scelle],
    );
    _urlsMediasChiffres.add(u);
  }

  static List<int> _aadReaction(int conv, int msgID, int userID) =>
      utf8.encode('reaction|$conv|$msgID|$userID');

  /// La réaction de [userID] à [msgID], chiffrée pour le serveur ; `null` si
  /// cet appareil n'a pas la clé de réactions de ce message (message antérieur
  /// à cette version, ou jamais ouvert ici).
  Future<String?> chiffrerReaction({
    required int conversationID,
    required int msgID,
    required int userID,
    required String emoji,
  }) async {
    final cle = await executer(() => _lireCleReactions('m:$msgID'));
    if (cle == null) return null;
    final aes = AesGcm.with256bits();
    final boite = await aes.encrypt(
      utf8.encode(emoji),
      secretKey: SecretKey(cle),
      nonce: _aleatoire(12),
      aad: _aadReaction(conversationID, msgID, userID),
    );
    return '$kPrefixeReactionChiffree${base64Encode([...boite.nonce, ...boite.cipherText, ...boite.mac.bytes])}';
  }

  /// L'emoji d'une réaction chiffrée, ou `null` si elle ne s'ouvre pas ici.
  Future<String?> dechiffrerReaction({
    required int conversationID,
    required int msgID,
    required int userID,
    required String valeur,
  }) async {
    if (!valeur.startsWith(kPrefixeReactionChiffree)) return valeur;
    final cle = await executer(() => _lireCleReactions('m:$msgID'));
    if (cle == null) return null;
    try {
      final octets = base64Decode(valeur.substring(kPrefixeReactionChiffree.length));
      if (octets.length < 12 + 16 + 1) return null;
      final clair = await AesGcm.with256bits().decrypt(
        SecretBox(
          octets.sublist(12, octets.length - 16),
          nonce: octets.sublist(0, 12),
          mac: Mac(octets.sublist(octets.length - 16)),
        ),
        secretKey: SecretKey(cle),
        aad: _aadReaction(conversationID, msgID, userID),
      );
      return utf8.decode(clair);
    } catch (_) {
      return null;
    }
  }

  static SignalProtocolAddress _adresse(Map<String, dynamic> cible) => SignalProtocolAddress(
        '${cible['alanyaID']}',
        (cible['appareilId'] as num).toInt(),
      );

  static PreKeyBundle _preKeyBundle(Map<String, dynamic> b) {
    ECPublicKey cle(String b64) => Curve.decodePoint(base64Decode(b64), 0);
    final spk = Map<String, dynamic>.from(b['signedPreKey'] as Map);
    final otpk = b['oneTimePreKey'] == null ? null : Map<String, dynamic>.from(b['oneTimePreKey'] as Map);
    return PreKeyBundle(
      (b['registrationId'] as num).toInt(),
      (b['appareilId'] as num).toInt(),
      otpk == null ? null : (otpk['keyId'] as num).toInt(),
      otpk == null ? null : cle(otpk['publicKey'] as String),
      (spk['keyId'] as num).toInt(),
      cle(spk['publicKey'] as String),
      base64Decode(spk['signature'] as String),
      IdentityKey.fromBytes(base64Decode(b['identityKey'] as String), 0),
    );
  }

  static Uint8List _aleatoire(int n) {
    final r = Random.secure();
    return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
  }

  static DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse(v.toString());

  // ── Internes, toujours sous le verrou ──────────────────────────────────

  Future<void> _ouvrirCoffre() async {
    if (_arrierePlan) {
      // Jamais de clé neuve ni d'effacement ici : voir [E2eeService.arrierePlan].
      await _coffre.ouvrirSansCreer();
      return;
    }
    final cleNeuve = await _coffre.ouvrir();
    // Une clé neuve devant un coffre plein : le contenu est scellé sous une
    // clé perdue (Keystore invalidé, restauration sur un autre appareil). Il
    // est illisible pour toujours ; le garder, ce serait buter dessus à chaque
    // opération.
    if (cleNeuve && await _store.aUneIdentite()) {
      debugPrint('[E2EE] clé du coffre perdue : état Signal remis à zéro');
      await _db.toutEffacer();
      _urlsMediasChiffres.clear();
    }
  }

  Future<SynchroE2ee> _synchroniser(int alanyaID) async {
    final inactifJusqua = int.tryParse(await _db.lireMeta(_metaInactifJusqua) ?? '');
    if (inactifJusqua != null &&
        _horloge().millisecondsSinceEpoch < inactifJusqua &&
        await _db.lireMeta(_metaProprietaire) == null) {
      return SynchroE2ee.inactif;
    }

    final Map<String, dynamic> etat;
    try {
      etat = await _api.etat();
    } on TalkyException catch (e) {
      if (e.code == 'E2EE_INACTIF') {
        await _db.ecrireMeta(
          _metaInactifJusqua,
          '${_horloge().add(kE2eeReessaiInactif).millisecondsSinceEpoch}',
        );
        return SynchroE2ee.inactif;
      }
      if (e.code == 'E2EE_APPAREIL_INCONNU') return SynchroE2ee.appareilInconnu;
      rethrow;
    }

    // Ouvert seulement maintenant : un compte hors cohorte ne doit pas se
    // retrouver avec une clé de coffre dans son Keystore pour rien.
    await _ouvrirCoffre();

    final appareilId = (etat['appareilId'] as num).toInt();
    await _lierAuProprietaire(alanyaID, appareilId);
    await _db.customStatement(
      'DELETE FROM e2ee_lus WHERE le < ?',
      [_horloge().subtract(kE2eeConservationLus).millisecondsSinceEpoch],
    );
    await _assurerIdentite();
    final servie = (etat['signedPreKeyId'] as num?)?.toInt();
    await _tournerSignedPreKeySiAgee(servieParLeServeur: servie);

    final identite = await _store.getIdentityKeyPair();
    final registrationId = await _store.getLocalRegistrationId();
    final maCle = base64Encode(identite.getPublicKey().serialize());

    final publie = etat['publie'] == true;
    final memeIdentite = publie &&
        etat['identityKey'] == maCle &&
        (etat['registrationId'] as num?)?.toInt() == registrationId;
    final libres = memeIdentite ? (etat['otpkLibres'] as num?)?.toInt() ?? 0 : 0;

    if (!memeIdentite || (etat['capacite'] as num?)?.toInt() != kE2eeCapacite) {
      // Le bundle complet porte déjà la pré-clé signée la plus récente.
      final aGarnir = memeIdentite ? (kE2eeStockCible - libres).clamp(0, kE2eeStockCible) : kE2eeStockCible;
      await _api.publier(await _bundle(await _nouvellesPreKeys(aGarnir)));
      return SynchroE2ee.publie;
    }

    // Le serveur détient NOTRE identité : la rotation peut s'y poser. Plus
    // tôt, elle aurait pu atterrir sur le bundle d'une installation
    // précédente, signée par une autre identité.
    //
    // On compare à ce que le serveur SERT, pas à « vient-on de tourner ? » :
    // une rotation dont l'envoi a échoué (réseau coupé) n'est plus récente à
    // la synchronisation suivante, et ne repartirait jamais.
    final courante = (await _store.pagesSignedPreKeys()).first.id;
    if (servie != courante) {
      await _api.tournerSignedPreKey(_signedPreKeyJson(await _store.loadSignedPreKey(courante)));
    }

    if (etat['regarnissageNecessaire'] == true) {
      final cles = await _nouvellesPreKeys(kE2eeStockCible - libres);
      if (cles.isNotEmpty) {
        await _api.regarnir([for (final c in cles) _preKeyJson(c)]);
        return SynchroE2ee.regarni;
      }
    }
    return SynchroE2ee.aJour;
  }

  /// Vide le coffre s'il a été écrit pour un autre (compte, appareil).
  Future<void> _lierAuProprietaire(int alanyaID, int appareilId) async {
    final attendu = '$alanyaID:$appareilId';
    final actuel = await _db.lireMeta(_metaProprietaire);
    if (actuel != null && actuel != attendu) {
      debugPrint('[E2EE] coffre écrit pour $actuel, session $attendu : remis à zéro');
      await _db.toutEffacer();
      _urlsMediasChiffres.clear();
    }
    if (actuel != null && actuel != attendu) conversationsChiffrees.value = const {};
    if (actuel != attendu) {
      await _db.ecrireMeta(_metaProprietaire, attendu);
    }
    _inscritEnMemoire = true;
  }

  Future<void> _assurerIdentite() async {
    if (await _store.aUneIdentite()) return;
    await _store.poserIdentite(generateIdentityKeyPair(), generateRegistrationId(false));
    await _nouvelleSignedPreKey();
  }

  Future<SignedPreKeyRecord> _nouvelleSignedPreKey() async {
    final id = await _prochainIdentifiant(_metaProchaineSpk, 1);
    final spk = generateSignedPreKey(await _store.getIdentityKeyPair(), id);
    await _store.storeSignedPreKey(spk.id, spk);
    return spk;
  }

  /// Crée une nouvelle pré-clé signée si la plus récente a plus de 30 jours,
  /// et retire celles dont le délai de conservation est passé.
  ///
  /// La publication n'a pas lieu ici : elle dépend de ce que le serveur
  /// détient. [servieParLeServeur] n'est jamais retirée, quel que soit son âge :
  /// tant que le serveur la sert, un correspondant peut amorcer dessus.
  Future<void> _tournerSignedPreKeySiAgee({int? servieParLeServeur}) async {
    final maintenant = _horloge();
    final avant = await _store.pagesSignedPreKeys();
    if (avant.isEmpty || maintenant.difference(avant.first.creeLe) >= kE2eeRotationSignedPreKey) {
      await _nouvelleSignedPreKey();
    }

    // Du plus récent au plus ancien. Une pré-clé cesse de servir le jour où
    // la suivante est créée : c'est de CE jour que court la conservation, pas
    // de sa propre création — sinon une pré-clé retirée hier, créée il y a
    // deux mois, partirait aussitôt.
    final pages = await _store.pagesSignedPreKeys();
    for (var i = 1; i < pages.length; i++) {
      if (pages[i].id == servieParLeServeur) continue;
      final retireeLe = pages[i - 1].creeLe;
      if (maintenant.difference(retireeLe) > kE2eeConservationSignedPreKey) {
        await _store.removeSignedPreKey(pages[i].id);
      }
    }
  }

  /// Tire [nombre] pré-clés à usage unique, d'identifiants CONSÉCUTIFS
  /// réservés par un compteur — jamais au hasard : deux lots tirés au hasard
  /// peuvent se chevaucher, et le doublon écraserait une clé encore publiée
  /// (docs/e2ee, chapitre 13).
  Future<List<PreKeyRecord>> _nouvellesPreKeys(int nombre) async {
    if (nombre <= 0) return const [];
    final debut = await _prochainIdentifiant(_metaProchainePreKey, nombre);
    final cles = generatePreKeys(debut, nombre);
    for (final c in cles) {
      await _store.storePreKey(c.id, c);
    }
    return cles;
  }

  /// Réserve [nombre] identifiants consécutifs et rend le premier.
  ///
  /// Le compteur démarre au-dessus de tout identifiant déjà rangé : une base
  /// dont la méta aurait été perdue ne doit pas réémettre un numéro existant.
  /// Les identifiants vivent dans [1, 0xFFFFFE] et bouclent, comme ceux de
  /// `generatePreKeys`.
  Future<int> _prochainIdentifiant(String meta, int nombre) async {
    const borne = maxValue - 1;
    var debut = int.tryParse(await _db.lireMeta(meta) ?? '') ?? 0;
    if (debut < 1) {
      final plancher = meta == _metaProchainePreKey
          ? await _store.plusGrandePreKey()
          : (await _store.pagesSignedPreKeys()).fold<int>(0, (m, p) => p.id > m ? p.id : m);
      debut = (plancher % borne) + 1;
    }
    final suivant = ((debut - 1 + nombre) % borne) + 1;
    await _db.ecrireMeta(meta, '$suivant');
    return debut;
  }

  Future<Map<String, dynamic>> _bundle(List<PreKeyRecord> preKeys) async {
    final identite = await _store.getIdentityKeyPair();
    final pages = await _store.pagesSignedPreKeys();
    final spk = await _store.loadSignedPreKey(pages.first.id);
    return {
      'registrationId': await _store.getLocalRegistrationId(),
      'identityKey': base64Encode(identite.getPublicKey().serialize()),
      'capacite': kE2eeCapacite,
      'signedPreKey': _signedPreKeyJson(spk),
      'oneTimePreKeys': [for (final c in preKeys) _preKeyJson(c)],
    };
  }

  static Map<String, dynamic> _signedPreKeyJson(SignedPreKeyRecord spk) => {
        'keyId': spk.id,
        'publicKey': base64Encode(spk.getKeyPair().publicKey.serialize()),
        'signature': base64Encode(spk.signature),
      };

  static Map<String, dynamic> _preKeyJson(PreKeyRecord c) => {
        'keyId': c.id,
        'publicKey': base64Encode(c.getKeyPair().publicKey.serialize()),
      };
}
