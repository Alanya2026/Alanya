// Code PIN (21/12/2026) : l'appareil se souvient qu'un code existait, et la
// demande d'aide à l'administrateur.
import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('code disparu sans retrait ici : dit une fois', () async {
    expect(await SafeboxPinWatch.removedSinceLastSeen(false), isFalse, reason: 'jamais vu de code');
    expect(await SafeboxPinWatch.removedSinceLastSeen(true), isFalse);
    expect(await SafeboxPinWatch.removedSinceLastSeen(true), isFalse);
    expect(await SafeboxPinWatch.removedSinceLastSeen(false), isTrue, reason: 'disparu');
    expect(await SafeboxPinWatch.removedSinceLastSeen(false), isFalse, reason: 'déjà dit');
  });

  test('retiré depuis cet appareil, ou déconnexion : rien à dire', () async {
    await SafeboxPinWatch.removedSinceLastSeen(true);
    await SafeboxPinWatch.forget();
    expect(await SafeboxPinWatch.removedSinceLastSeen(false), isFalse);
  });

  test('état du PIN avec une demande d\'aide', () {
    final e = SafeboxPinStatus.fromJson({
      'enabled': true,
      'hasEmail': false,
      'help': {
        'id': 4,
        'createdAt': '2026-12-21T09:00:00.000Z',
        'availableAt': '2026-12-22T09:00:00.000Z',
        'expiresAt': '2026-12-28T09:00:00.000Z',
      },
    });
    expect(e.help!.id, 4);
    expect(e.help!.availableAt!.toUtc(), DateTime.utc(2026, 12, 22, 9));
    expect(SafeboxPinStatus.fromJson(const {'enabled': true, 'help': null}).help, isNull);
  });
}
