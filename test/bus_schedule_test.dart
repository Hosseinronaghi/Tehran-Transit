import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tehran_transit/bus_schedule.dart';

void main() {
  test('station keys and service directions are distinct', () {
    expect(BusQuery(4865, 245, 'inbound').key, '4865_245_B');
    expect(BusQuery(4865, 245, 'outbound').request, {
      'StationCode': 4865,
      'Route': {'RouteCode': 245, 'Direction': 'R'},
    });
    expect(() => BusQuery(1, 1, 'unknown'), throwsFormatException);
  });
  test('Tehran midnight, daily override, duplicate slots, expiry', () {
    final now = DateTime.utc(2026, 12, 23, 20, 29);
    final raw = <String, dynamic>{
      'ValidUntil': now.add(const Duration(days: 7)).millisecondsSinceEpoch,
      'CurrentDayType': 3,
      'Normal': [
        {'StaticTime': '10:00'},
      ],
      'HalfHoliday': [
        {'StaticTime': '08:10'},
        {'StaticTime': '07:05'},
        {'StaticTime': '07:05'},
      ],
      'Holiday': [
        {'StaticTime': '23:59'},
      ],
    };
    final d = BusSchedule.fromService(raw, now);
    expect(d.dayFor(now), 2);
    expect(d.next(2, now), 1439);
    final tomorrow = now.add(const Duration(minutes: 1));
    expect(d.dayFor(tomorrow), 1);
    expect(d.next(1, tomorrow), 425);
    expect(d.groups[1], [425, 490]);
    expect(d.next(0, tomorrow), isNull);
    expect(d.next(1, tomorrow.add(const Duration(days: 7))), isNull);
    expect(
      BusSchedule.parse(jsonDecode(jsonEncode(d.encoded))).groups,
      d.groups,
    );
    for (final bad in ['24:00', '12:70', 'garbage']) {
      raw['Normal'] = [
        {'StaticTime': bad},
      ];
      expect(() => BusSchedule.fromService(raw, now), throwsFormatException);
    }
    expect(
      () => BusSchedule.parse([100, 20, 3, [], [], []]),
      throwsFormatException,
    );
  });
  test('night services retain the previous service day after midnight', () {
    final start = DateTime.utc(2026, 12, 23, 20, 29);
    final schedule = BusSchedule.parse([
      start.add(const Duration(days: 4)).millisecondsSinceEpoch,
      start.millisecondsSinceEpoch,
      1,
      [1330, 1438, 0, 15, 300],
      [1350, 30, 340],
      [],
    ]);
    expect(schedule.next(0, start), 0);
    final after = start.add(const Duration(minutes: 4));
    expect(schedule.previousNight(after), isTrue);
    expect(schedule.dayFor(after), 0);
    expect(schedule.next(0, after), 15);
    final morning = after.add(const Duration(hours: 6));
    expect(schedule.dayFor(morning), 1);
    expect(schedule.next(1, morning), 1350);
  });
  test('every bundled schedule matches a real stop and direction', () {
    final rows = jsonDecode(
      File('assets/data/bus_schedule.json').readAsStringSync(),
    ) as Map;
    final stops = jsonDecode(
      File('assets/data/tehran_bus_stations.json').readAsStringSync(),
    ) as Map;
    final valid = <String>{};
    for (final stop in stops.entries) {
      for (final p in stop.value['positions']) {
        valid.add("${stop.key}_${p['line']}_${p['is_forward'] ? 'R' : 'B'}");
      }
    }
    expect(rows, isNotEmpty);
    for (final item in rows.entries) {
      expect(valid, contains(item.key));
      expect(BusSchedule.parse(item.value).encoded, item.value);
    }
  });
}
