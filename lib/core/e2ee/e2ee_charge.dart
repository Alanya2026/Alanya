import 'dart:convert';

/// Ce que porte un message chiffré : la « charge v2 » (docs/e2ee, chapitres
/// 23, 26, 28 et 29).
///
/// Format : le préfixe `"\u0000A2"` puis un objet JSON.
///
/// ```
/// "\u0000A2" + {"v":2,"id":"<clientId>","conv":12,"texte":"…","genre":5,"reponseA":"…"}
/// ```
///
/// ── Pourquoi un préfixe qui commence par un caractère nul ──
///
/// Il ne se tape pas. Quelqu'un qui écrirait littéralement `{"v":2,…}` envoie
/// un texte, jamais une charge : la reconnaissance ne peut pas être trompée par
/// ce qu'on écrit.
///
/// ── Pourquoi `id` et `conv` sont DANS le chiffré ──
///
/// Le serveur rattache chaque corps chiffré à une ligne de message. Hors du
/// chiffré, il pourrait recoller le texte de Bob sur un autre message de Bob,
/// ou dans un autre fil. Dedans, il ne le peut plus : il ne réécrit pas ce
/// qu'il ne lit pas, et le destinataire refuse une charge dont `id` ou `conv`
/// ne correspond pas à la ligne. `id` est le `clientId` — connu AVANT l'envoi,
/// contrairement au `msgID` : l'envoi reste un seul `message:send`.
///
/// ── Faire grandir le format sans casser ──
///
/// Champs facultatifs, ABSENTS quand ils sont vides, IGNORÉS quand ils sont
/// inconnus. Une valeur inattendue d'un champ connu est écartée, pas refusée :
/// perdre tout le message pour un détail serait pire. Seuls `id` et `conv` sont
/// vérifiés strictement.
class ChargeE2ee {
  const ChargeE2ee({
    required this.id,
    required this.conv,
    this.texte,
    this.genre,
    this.reponseA,
    this.citation,
    this.cleReactions,
    this.media,
  });

  static const String prefixe = '\u0000A2';
  static const int version = 2;

  /// `clientId` du message.
  final String id;

  /// `conversationID`.
  final int conv;

  /// Le texte, la légende d'un média, ou la fiche JSON d'un contact ou d'une
  /// position (selon [genre]).
  final String? texte;

  /// Type du message quand [texte] n'est pas un texte simple (5 position,
  /// 7 contact…). Absent pour un texte ou une légende.
  final int? genre;

  /// `msgID` du message cité, en texte. Le texte cité, lui, ne voyage pas :
  /// chaque appareil l'a déjà dans son cache (chapitre 28).
  final String? reponseA;

  /// Le texte cité, quand le destinataire ne peut PAS le retrouver chez lui :
  /// réponse à un statut (aucun message cité), ou message cité qui n'avait
  /// pas encore son numéro à l'envoi. Absent sinon — le cas ordinaire reste
  /// [reponseA] seul.
  final String? citation;

  /// Clé des réactions à ce message (32 octets, base64), tirée au hasard par
  /// l'auteur à l'envoi et reprise telle quelle à chaque rescellement. Qui
  /// lit le message lit ses réactions ; le serveur, non.
  final String? cleReactions;

  /// Le fichier joint, chiffré à part (voir `e2ee_fichier.dart`) : sa clé,
  /// son vrai nom et sa vignette. Absent pour un message sans fichier, ou
  /// dont le fichier est resté en clair.
  final MediaE2ee? media;

  ChargeE2ee avecCleReactions(String cle) => ChargeE2ee(
        id: id,
        conv: conv,
        texte: texte,
        genre: genre,
        reponseA: reponseA,
        citation: citation,
        cleReactions: cle,
        media: media,
      );

  String encoder() {
    final objet = <String, Object>{'v': version, 'id': id, 'conv': conv};
    if (texte != null && texte!.isNotEmpty) objet['texte'] = texte!;
    if (genre != null) objet['genre'] = genre!;
    if (reponseA != null && reponseA!.isNotEmpty) objet['reponseA'] = reponseA!;
    if (citation != null && citation!.isNotEmpty) objet['cit'] = citation!;
    if (cleReactions != null && cleReactions!.isNotEmpty) objet['cr'] = cleReactions!;
    if (media != null) objet['media'] = media!.versJson();
    return '$prefixe${jsonEncode(objet)}';
  }

  /// Identifiant de charge d'un rescellement : lié au numéro serveur.
  static String idRescellement(int msgID) => 'm:$msgID';

  /// Lit une charge et vérifie qu'elle appartient bien à CETTE ligne.
  ///
  /// Lève [ChargeRefusee] si le préfixe, la version, `id` ou `conv` ne
  /// correspondent pas.
  static ChargeE2ee lire(
    String brut, {
    required String clientIdAttendu,
    required int convAttendue,
    int? msgIdAttendu,
  }) {
    if (!brut.startsWith(prefixe)) {
      throw const ChargeRefusee('préfixe absent');
    }
    final Object? objet;
    try {
      objet = jsonDecode(brut.substring(prefixe.length));
    } on FormatException {
      throw const ChargeRefusee('JSON illisible');
    }
    if (objet is! Map) throw const ChargeRefusee('pas un objet');
    if (objet['v'] != version) throw const ChargeRefusee('version inconnue');
    final id = objet['id'];
    final conv = objet['conv'];
    // `m:<msgID>` : charge d'un rescellement (modification, renvoi), écrite
    // quand le message avait déjà son numéro serveur. L'appareil qui
    // rescelle ne connaît plus forcément le `clientId` d'origine ; le numéro
    // lie le texte à la ligne tout aussi strictement.
    final parNumero = msgIdAttendu != null && msgIdAttendu > 0 && id == idRescellement(msgIdAttendu);
    if (id is! String || (id != clientIdAttendu && !parNumero)) {
      throw const ChargeRefusee('rattachée à un autre message');
    }
    if (conv is! int || conv != convAttendue) {
      throw const ChargeRefusee('rattachée à une autre conversation');
    }
    final texte = objet['texte'];
    final genre = objet['genre'];
    final reponseA = objet['reponseA'];
    final citation = objet['cit'];
    final cr = objet['cr'];
    final media = MediaE2ee.lire(objet['media']);
    return ChargeE2ee(
      id: id,
      conv: conv,
      texte: texte is String ? texte : null,
      genre: genre is int ? genre : null,
      reponseA: reponseA is String ? reponseA : null,
      citation: citation is String && citation.isNotEmpty ? citation : null,
      cleReactions: cr is String && cr.isNotEmpty ? cr : null,
      media: media,
    );
  }
}

/// La charge ne s'applique pas à cette ligne.
class ChargeRefusee implements Exception {
  const ChargeRefusee(this.raison);
  final String raison;
  @override
  String toString() => 'ChargeRefusee($raison)';
}

/// Ce que la charge dit du fichier joint.
///
/// `k` : clé AES-256 du fichier (32 octets, base64). `n` : nom d'origine —
/// un nom de document en dit souvent long, il ne part pas en clair. `t` :
/// vignette (base64), une image réduite du média, qui n'a pas sa place sur
/// le serveur non plus.
class MediaE2ee {
  const MediaE2ee({required this.cle, this.nom, this.vignette});

  /// Clé du fichier, base64 de 32 octets.
  final String cle;
  final String? nom;
  final String? vignette;

  Map<String, Object> versJson() => {
        'k': cle,
        if (nom != null && nom!.isNotEmpty) 'n': nom!,
        if (vignette != null && vignette!.isNotEmpty) 't': vignette!,
      };

  /// `null` si absent ou si la clé n'a pas la bonne forme : le message reste
  /// lisible, seul le fichier ne le sera pas.
  static MediaE2ee? lire(Object? brut) {
    if (brut is! Map) return null;
    final k = brut['k'];
    if (k is! String) return null;
    try {
      if (base64Decode(k).length != 32) return null;
    } on FormatException {
      return null;
    }
    final n = brut['n'];
    final t = brut['t'];
    return MediaE2ee(
      cle: k,
      nom: n is String && n.isNotEmpty ? n : null,
      vignette: t is String && t.isNotEmpty ? t : null,
    );
  }
}
