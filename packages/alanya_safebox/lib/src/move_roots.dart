//  Où ranger ce que l'on déplace dans le coffre (28/12/2026) : la même règle
//  sur le téléphone et sur le PC. Le serveur la vérifie de son côté.

import 'models.dart';

/// Où peuvent aller des fichiers de types [families], depuis [current].
/// [freeFolders] faux : un serveur d'avant la migration 133 ne déplace un
/// dossier que dans son dossier de l'accueil, ou d'Audios à Musique.
({SafeboxRoot? advised, List<SafeboxRoot> possible, List<SafeboxRoot> unsuitable}) safeboxMoveRoots({
  required SafeboxRoot current,
  required Set<SafeboxFamily> families,
  required Set<SafeboxRoot> available,
  bool withFolders = false,
  bool freeFolders = true,
}) {
  const ordre = [
    SafeboxRoot.recus, SafeboxRoot.photos, SafeboxRoot.videos, SafeboxRoot.musique, SafeboxRoot.audios,
    SafeboxRoot.documents, SafeboxRoot.albums, SafeboxRoot.partager,
  ];
  const audio = {SafeboxRoot.audios, SafeboxRoot.musique};
  bool convient(SafeboxRoot r) => withFolders && !freeFolders
      ? r == current || (audio.contains(r) && audio.contains(current))
      : families.every(r.accepts);
  // Reçus se remplit tout seul : proposé seulement à ce qui y est déjà.
  final racines = [for (final r in ordre) if (available.contains(r) && (r != SafeboxRoot.recus || r == current)) r];
  final possibles = [for (final r in racines) if (convient(r)) r];
  final seul = families.length == 1 ? families.single : null;
  final ideal = switch (seul) {
    SafeboxFamily.audios => SafeboxRoot.musique,
    null => families.isEmpty ? null : SafeboxRoot.albums,
    final f => f.root,
  };
  final conseille = ideal != current && possibles.contains(ideal) ? ideal : null;
  return (
    advised: conseille,
    possible: [?conseille, for (final r in possibles) if (r != conseille) r],
    unsuitable: [for (final r in racines) if (!convient(r)) r],
  );
}
