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
    final q = _lire({
      'originalBytes': 1600,
      'savings': {'storedBytes': 300, 'originalBytes': 1500},
    });
    expect(q.originalBytesToShow, 1600);
    // 600 libres, rangés 5 fois plus serrés que l'original.
    expect(q.freeBytesAsOriginals, 3000);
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
    // 500 Go dont 3,76 Go occupés ; 688,8 Mo compressés qui pesaient 3,6 Go.
    const go = 1024 * 1024 * 1024;
    final q = SafeboxQuota.fromJson({
      'quotaBytes': 500 * go,
      'usedBytes': 4037269176,
      'originalBytes': 7196669542,
      'savings': {'storedBytes': 722256691, 'originalBytes': 3876683366},
    });
    final libre = 500 * go - 4037269176;
    final attendu = libre * (3876683366 / 722256691); // ≈ 2,6 To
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
