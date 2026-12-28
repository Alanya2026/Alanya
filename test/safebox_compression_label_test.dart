// Le bouton de compression de la carte d'espace (refonte du 21/12/2026).
import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:talky_flutter/l10n/app_localizations.dart';
import 'package:talky_flutter/screens/safebox/safebox_compression_details.dart';

SafeboxQuota _q(int utilise, int? origine) => SafeboxQuota(
      quotaBytes: 1000,
      usedBytes: utilise,
      pendingBytes: 0,
      trashBytes: 0,
      byRoot: const {},
      originalBytes: origine,
    );

void main() {
  final fr = lookupAppLocalizations(const Locale('fr'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('dès 2 fois : « N fois moins lourd », arrondi vers le bas', () {
    expect(safeboxCompressionLabel(fr, _q(400, 1600)), '4 fois moins lourd grâce à la compression C8x');
    expect(safeboxCompressionLabel(fr, _q(400, 1000)), '2 fois moins lourd grâce à la compression C8x');
    expect(safeboxCompressionLabel(en, _q(400, 1600)), '4× lighter thanks to C8x compression');
  });

  test('sous 2 fois : en pour cent', () {
    expect(safeboxCompressionLabel(fr, _q(650, 1000)), '35 % plus léger grâce à la compression C8x');
  });

  test('rien de visible, ancien serveur ou coffre vide : pas de bouton', () {
    expect(safeboxCompressionLabel(fr, _q(400, 405)), isNull);
    expect(safeboxCompressionLabel(fr, _q(400, null)), isNull);
    expect(safeboxCompressionLabel(fr, _q(0, 0)), isNull);
  });
}
