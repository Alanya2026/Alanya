// Taille d'origine du coffre et estimation de l'espace libre en originaux
// (21/12/2026).
import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter_test/flutter_test.dart';

SafeboxQuota _lire(Map<String, dynamic> extra) => SafeboxQuota.fromJson({
      'quotaBytes': 1000,
      'usedBytes': 400,
      'pendingBytes': 0,
      'trashBytes': 0,
      'byRoot': const {},
      ...extra,
    });

void main() {
  test('ancien serveur : rien à afficher', () {
    final q = _lire(const {});
    expect(q.originalBytes, isNull);
    expect(q.originalBytesToShow, isNull);
    expect(q.freeBytesAsOriginals, isNull);
  });

  test('compression : taille d\'origine et contenance de l\'espace libre', () {
    const go = 1024 * 1024 * 1024;
    final q = SafeboxQuota.fromJson({
      'quotaBytes': 10 * go,
      'usedBytes': 4 * go,
      'pendingBytes': 0,
      'trashBytes': 0,
      'byRoot': const {},
      'originalBytes': 16 * go,
      'savings': {'storedBytes': 3 * go, 'originalBytes': 15 * go},
    });
    expect(q.originalBytesToShow, 16 * go);
    // 6 Go libres, rangés 5 fois plus serrés que l'original.
    expect(q.freeBytesAsOriginals, 30 * go);
  });

  test('moins de 1 Go compressé : pas d\'estimation (décision du 24/12/2026)', () {
    final q = _lire({
      'originalBytes': 1600,
      'savings': {'storedBytes': 300, 'originalBytes': 1500},
    });
    expect(q.originalBytesToShow, 1600, reason: 'la taille d\'origine reste affichée');
    expect(q.freeBytesAsOriginals, isNull);
    // Juste sous le seuil, puis au seuil.
    const go = 1024 * 1024 * 1024;
    SafeboxQuota avec(int stocke) => SafeboxQuota.fromJson({
          'quotaBytes': 10 * go, 'usedBytes': 2 * go, 'pendingBytes': 0, 'trashBytes': 0, 'byRoot': const {},
          'savings': {'storedBytes': stocke, 'originalBytes': stocke * 4},
        });
    expect(avec(go - 1).freeBytesAsOriginals, isNull);
    expect(avec(go).freeBytesAsOriginals, 32 * go);
  });

  test('rien de compressé : pas d\'estimation, ni de taille d\'origine', () {
    final q = _lire({
      'originalBytes': 400,
      'savings': {'storedBytes': 0, 'originalBytes': 0},
    });
    expect(q.originalBytesToShow, isNull);
    expect(q.freeBytesAsOriginals, isNull);
  });

  test('gain trop faible : caché', () {
    final q = _lire({
      'originalBytes': 405, // moins de 2 %
      'savings': {'storedBytes': 100, 'originalBytes': 105}, // moins de 10 %
    });
    expect(q.originalBytesToShow, isNull);
    expect(q.freeBytesAsOriginals, isNull);
  });

  test('grand espace libre : pas de dépassement (capture du 23/12/2026)', () {
    // 500 Go dont 3,76 Go occupés. Avec les 688,8 Mo compressés de la capture,
    // la ligne est désormais cachée (moins de 1 Go, décision du 24/12/2026) ;
    // le calcul est vérifié avec 1,5 Go compressés qui pesaient 8 Go.
    const go = 1024 * 1024 * 1024;
    SafeboxQuota lire(int stocke, int origine) => SafeboxQuota.fromJson({
          'quotaBytes': 500 * go,
          'usedBytes': 4037269176,
          'originalBytes': 7196669542,
          'savings': {'storedBytes': stocke, 'originalBytes': origine},
        });
    expect(lire(722256691, 3876683366).freeBytesAsOriginals, isNull);
    final q = lire(1610612736, 8 * go);
    final libre = 500 * go - 4037269176;
    final attendu = libre * (8 * go / 1610612736); // ≈ 2,6 To
    expect(q.freeBytesAsOriginals, greaterThan(0));
    expect(q.freeBytesAsOriginals!.toDouble(), closeTo(attendu, 1));
  });

  test('coffre plein : pas d\'estimation', () {
    final q = SafeboxQuota.fromJson({
      'quotaBytes': 1000,
      'usedBytes': 1000,
      'originalBytes': 3000,
      'savings': {'storedBytes': 1000, 'originalBytes': 3000},
    });
    expect(q.originalBytesToShow, 3000);
    expect(q.freeBytesAsOriginals, isNull);
  });
}
