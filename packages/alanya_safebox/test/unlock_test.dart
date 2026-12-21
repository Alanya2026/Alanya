// Code PIN (21/12/2026) : le jeton de déverrouillage de l'appareil.
import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('jeton : joint tant qu\'il vaut, prolongé par la réponse, perdu au refus', () {
    var t = DateTime(2026, 12, 21, 10);
    final u = SafeboxUnlock(clock: () => t);
    expect(u.headers, isEmpty);
    u.store('abc', DateTime(2026, 12, 21, 10, 5).toUtc().toIso8601String());
    expect(u.headers, {kSafeboxUnlockHeader: 'abc'});
    t = DateTime(2026, 12, 21, 10, 4);
    u.onResponse(200, {'x-safebox-unlock': 'def', 'x-safebox-unlock-expires': DateTime(2026, 12, 21, 10, 9).toUtc().toIso8601String()}, '{}');
    t = DateTime(2026, 12, 21, 10, 7);
    expect(u.token, 'def', reason: 'prolongé');
    t = DateTime(2026, 12, 21, 10, 10);
    expect(u.valid, isFalse, reason: 'périmé');
    var avertie = 0;
    u.addListener(() => avertie += 1);
    u.store('ghi', null);
    u.onResponse(423, const {}, '{"error":"verrouillé","code":"SAFEBOX_LOCKED"}');
    expect(u.locked, isTrue);
    expect(u.token, isNull);
    expect(avertie, 1);
    u.onResponse(423, const {}, '{"code":"SAFEBOX_PIN_BLOCKED"}');
    expect(avertie, 1, reason: 'un autre 423 ne dit rien de plus');
    u.store('jkl', null);
    expect(u.locked, isFalse);
    u.clear();
    expect(u.token, isNull);
  });

  test('vue d\'ensemble : pin.enabled', () {
    expect(SafeboxOverview.fromJson({'pin': {'enabled': true}}).pinEnabled, isTrue);
    expect(SafeboxOverview.fromJson(const {}).pinEnabled, isFalse);
  });
}
