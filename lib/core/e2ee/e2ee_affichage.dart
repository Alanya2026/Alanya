import '../../l10n/app_localizations.dart';

/// Préfixe du libellé rangé à la place d'un message chiffré que cet appareil
/// n'a pas (encore) déchiffré.
///
/// Un caractère invisible (U+2063, séparateur invisible) : il ne se tape pas,
/// et il permet de distinguer le libellé d'un vrai texte sans changer le
/// schéma de la base locale. Le libellé lui-même est lisible et localisé : la
/// bulle, l'aperçu de la liste et la recherche l'affichent tel quel.
const String kE2eePrefixeAttente = '⁣';

/// Libellé « en attente » à ranger dans `content`.
String e2eeLibelleAttente(AppLocalizations l10n) =>
    '$kE2eePrefixeAttente${l10n.e2eeMessageEnAttente}';

/// Texte que le serveur sert, à la place d'un message de groupe chiffré, aux
/// appareils d'une application trop ancienne pour le lire
/// (`utils/groupeRetardataires` côté serveur, à garder IDENTIQUE). Une ligne
/// rangée avec ce texte a été reçue avant la mise à jour : l'application la
/// redemande au serveur dès qu'elle a la clé du groupe
/// (`ChatRepository.rechargerMessagesRemplaces`).
const String kE2eeTexteRemplacement = 'Message chiffré : mettez à jour Alanya pour le lire.';

/// Ce contenu est-il un VRAI texte (et non vide, ni le libellé d'attente, ni
/// le texte de remplacement servi à une application trop ancienne) ?
///
/// C'est la question que se pose le dépôt avant d'écraser une ligne : un texte
/// déchiffré n'existe que sur cet appareil, il ne doit jamais être remplacé
/// par le `null` du serveur ni par le libellé (docs/e2ee, chapitre 17). Le
/// texte de remplacement, lui, doit céder la place au message déchiffré.
bool e2eeEstTexteReel(String? contenu) =>
    contenu != null &&
    contenu.isNotEmpty &&
    !contenu.startsWith(kE2eePrefixeAttente) &&
    contenu != kE2eeTexteRemplacement;

/// Ce contenu est-il le libellé « en attente » d'un message chiffré que cet
/// appareil n'a pas (encore) déchiffré ? Un tel message ne se transfère, ne
/// se copie ni ne se modifie : il n'a pas de texte ici.
bool estEnAttenteE2ee(String? contenu) =>
    contenu != null && contenu.startsWith(kE2eePrefixeAttente);

/// La ligne du serveur décrit-elle un message chiffré ?
bool e2eeEstChiffre(Map<String, dynamic> json) {
  final v = json['enc_version'] ?? json['encVersion'];
  return v == 1 || v == '1';
}

/// Aperçu générique posé par le serveur pour un message chiffré
/// (`messagePreview`, backend). Le serveur n'écrit que du français : on le
/// remplace par le libellé localisé.
const String kE2eeApercuServeur = '🔒 Message chiffré';

/// L'aperçu générique du serveur ([kE2eeApercuServeur]) décrit-il le message
/// daté [messageAt] ? Le serveur date l'aperçu de sa propre horloge (`NOW()`),
/// un instant après le message : sans cette tolérance, l'aperçu paraissait
/// « plus récent » que le dernier message local, et le vrai aperçu, calculé
/// ici depuis le texte déchiffré, n'était jamais rétabli.
bool e2eeApercuGeneriqueDuMeme(String? apercu, DateTime? apercuAt, DateTime? messageAt) =>
    apercu == kE2eeApercuServeur &&
    apercuAt != null &&
    messageAt != null &&
    apercuAt.difference(messageAt).abs() <= const Duration(seconds: 3);

/// Préfixe d'une réaction chiffrée telle que le serveur la stocke et la
/// diffuse : `e2r1:` + base64(nonce ‖ chiffré ‖ étiquette).
const String kE2eePrefixeReaction = 'e2r1:';

/// Réaction affichée quand celle reçue ne se déchiffre pas ici.
const String kE2eeReactionIllisible = '🔒';

bool estReactionChiffree(String? emoji) =>
    emoji != null && emoji.startsWith(kE2eePrefixeReaction);
