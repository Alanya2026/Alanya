# Menu des pièces jointes : refonte du 05/12/2026

Le menu qui s'ouvre au trombone d'une discussion
(`_showAttachSheet`, `lib/screens/chats/chat/chat_actions.dart`).

## Ce qui n'allait pas

Constaté sur les deux téléphones d'essai (Redmi 14C et TECNO Spark 20) :

- **Grille bancale.** Trois rangées de 5, 4 et 1 entrées. La dernière ne tenait
  qu'avec trois entrées invisibles. L'œil ne trouve pas de colonnes.
- **Libellés obscurs.** « Confiance » désignait un trajet. « Sensible » et
  « Coffre-fort », seuls sous une icône, ne disaient ni ce qu'ils font ni
  quand s'en servir.
- **Galerie trompeuse.** « Galerie » n'ouvrait que les photos. Pour une vidéo
  de la galerie, il fallait aller sur « Vidéo », juste à côté de
  « Caméra », qui filme aussi.
- **Arc-en-ciel.** Dix pastilles rondes de dix couleurs différentes, sans
  logique de groupe.

## Ce qui a été retenu (proposition A)

Deux étages.

1. **Une grille régulière de quatre colonnes** pour les envois de tous les
   jours :

   | Galerie | Caméra | Document | Musique |
   |---|---|---|---|
   | Position | Contact | Trajet | *(vide)* |

   - **Galerie** ouvre photos ET vidéos dans le même sélecteur
     (`pickMultipleMedia`). L'écran d'envoi acceptait déjà un album mixte.
     L'entrée « Vidéo » disparaît. Le bouton galerie de l'écran caméra ouvre
     maintenant le même sélecteur mixte.
   - Quatre colonnes laissent 82 dp par entrée sur un écran de 360 dp,
     contre 64 avant : les libellés ne sont plus tronqués.
   - La dernière rangée est alignée à gauche, avec une case vide, comme un
     écran d'accueil de téléphone. Il n'y a plus d'entrées invisibles.
   - Les pastilles sont des carrés arrondis teintés (rayon 20) plutôt que
     des ronds.
   - « Confiance » devient « Trajet ».
2. **Une section « Envois protégés »** de deux cartes côte à côte. Chacune
   donne un titre et une ligne qui dit ce qu'elle garantit :
   - *Document sensible* : lecture seule, sans transfert ;
   - *Coffre-fort* : gros fichiers, jusqu'à 1 Go.

Retouche après l'essai sur téléphone (06/12) : dans les cartes, l'icône
passe au-dessus du titre. À côté de l'icône, « Document sensible » était
tronqué en « Document sen… » sur un écran de 360 dp. Les deux cartes
gardent la même hauteur, et le menu défile si l'écran est trop bas
(téléphone couché).

Pourquoi A : c'est la seule proposition qui règle les quatre défauts sans
toucher au parcours d'envoi. Le sélecteur, l'écran d'envoi, la compression et
le chiffrement restent les mêmes. Le menu est à peine plus haut qu'avant :
deux rangées et une bande de cartes, au lieu de trois rangées.

## Les autres propositions, gardées pour plus tard

**B. Liste verticale.** Une ligne par envoi : icône, titre et sous-titre.
- Pour : tout est expliqué, accessible et facile à traduire.
- Contre : la liste dépasse la moitié de l'écran et demande de défiler.
  L'envoi le plus courant, la photo, perd sa place évidente en haut à gauche.

**C. Galerie intégrée.** Une bande des dernières photos en haut du menu (un
geste pour envoyer), puis les actions dessous.
- Pour : le plus rapide pour le cas le plus fréquent.
- Contre : il faut la permission de lire toute la galerie. Le sélecteur
  système Android, utilisé aujourd'hui, l'évite. C'est une question de vie
  privée et un écran de permission en plus. À reconsidérer si les mesures
  montrent que la photo domine très largement.

**D. Quatre actions et « Plus ».** Galerie, Caméra, Document et Position
visibles. Le reste derrière un bouton « Plus ».
- Pour : le menu le plus court.
- Contre : les envois propres à Alanya (trajet, document sensible,
  coffre-fort) deviennent invisibles. Or c'est ce qui la distingue.

**E. Menu en onglets.** « Médias », « Fichiers » et « Lieux et personnes »,
avec une grille par onglet.
- Pour : il passe à l'échelle si on ajoute des envois.
- Contre : un geste de plus pour la moitié des envois. C'est inutile à dix
  entrées.

**F. Garder deux entrées Photos et Vidéos.** Plutôt qu'une galerie mixte.
- Pour : aucun changement de sélecteur.
- Contre : le défaut « Galerie trompeuse » demeure, seulement renommé.

## Pistes notées en passant

- Dans une discussion chiffrée, signaler sur chaque entrée ce qui part
  chiffré. Aujourd'hui, le coffre-fort et les autocollants partent en clair :
  leur contenu est réécrit par le serveur. Un pied de menu « tout est
  chiffré » serait donc faux.
- Mesurer l'usage de chaque entrée avant d'en réordonner la grille.
