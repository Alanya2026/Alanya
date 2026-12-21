// Téléchargements du jour et du mois, et « Ma consommation » (21/12/2026).
import 'package:alanya_safebox/alanya_safebox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('vue d\'ensemble : jour et mois ; ancien serveur : rien', () {
    final o = SafeboxOverview.fromJson({
      'quota': {'quotaBytes': 1000, 'usedBytes': 10},
      'roots': const [],
      'limits': const {},
      'egress': {
        'day': {'usedBytes': 100, 'limitBytes': 3000, 'resetsAt': '2026-12-21T23:00:00.000Z'},
        'month': {'usedBytes': 2400, 'limitBytes': 3000, 'resetsAt': '2026-12-31T23:00:00.000Z'},
      },
    });
    expect(o.egressDay!.usedBytes, 100);
    expect(o.egressMonth!.nearLimit, isTrue, reason: '80 %');
    expect(o.egressMonth!.reached, isFalse);
    expect(o.egressMonth!.resetsAt!.toUtc(), DateTime.utc(2026, 12, 31, 23));
    final ancien = SafeboxOverview.fromJson({'quota': const {}, 'roots': const [], 'limits': const {}});
    expect(ancien.egressDay, isNull);
    expect(ancien.egressMonth, isNull);
  });

  test('fenêtre sans limite, et à 100 %', () {
    final sans = SafeboxEgressWindow.fromJson({'usedBytes': 5, 'limitBytes': null})!;
    expect(sans.ratio, isNull);
    expect(sans.nearLimit, isFalse);
    expect(sans.reached, isFalse);
    final plein = SafeboxEgressWindow.fromJson({'usedBytes': 4000, 'limitBytes': 3000})!;
    expect(plein.ratio, 1.0);
    expect(plein.reached, isTrue);
  });

  test('Ma consommation : détail et jours', () {
    final u = SafeboxUsage.fromJson({
      'period': '2026-12',
      'current': true,
      'factor': 3,
      'limitBytes': 3000,
      'usedBytes': 1700,
      'resetsAt': '2026-12-31T23:00:00.000Z',
      'ownBytes': 1200,
      'receivedBytes': 400,
      'keptBytes': 100,
      'uploadBytes': 340,
      'readByOthersBytes': 1100,
      'days': [
        {'day': '2026-12-05', 'ownBytes': 200, 'receivedBytes': 50, 'keptBytes': 0},
      ],
    });
    expect(u.yearMonth, (year: 2026, month: 12));
    expect(u.window.limitBytes, 3000);
    expect(u.days.single.dayOfMonth, 5);
    expect(u.days.single.totalBytes, 250);
    expect(u.readByOthersBytes, 1100);
    expect(SafeboxUsage.fromJson({'period': 'x'}).yearMonth, isNull);
  });
}
