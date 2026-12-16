import 'package:flutter_test/flutter_test.dart';
import 'package:roonmatrix/ui/main/pending_zone_switch.dart';

void main() {
  final DateTime start = DateTime(2026);
  late PendingZoneSwitch zoneSwitch;

  bool apply(Map<String, dynamic> info, {bool ordered = true, int sec = 1}) =>
      zoneSwitch.apply(
        info: info,
        ordered: ordered,
        now: start.add(Duration(seconds: sec)),
      );

  setUp(() {
    zoneSwitch = PendingZoneSwitch(
      controlId: 'new',
      deviceControlId: 'old',
      now: start,
    );
  });

  test('outdated snapshots keep the requested zone', () {
    zoneSwitch.acknowledge(now: start);
    for (int i = 1; i <= 3; i++) {
      final info = <String, dynamic>{'control_id': 'old'};
      expect(apply(info, sec: i), isFalse);
      expect(info['control_id'], 'new');
    }
    expect(zoneSwitch.deviceControlId, 'old');
  });

  test('only acknowledged websocket data confirms the switch', () {
    expect(apply({'control_id': 'new'}), isFalse);
    zoneSwitch.acknowledge(now: start);
    expect(apply({'control_id': 'new'}, ordered: false), isFalse);
    expect(apply({'control_id': 'new'}), isTrue);
  });

  test('device state wins after the hold duration', () {
    final info = <String, dynamic>{'control_id': 'other'};
    expect(apply(info, sec: 15), isTrue);
    expect(info['control_id'], 'other');
  });
}
