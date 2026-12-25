import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tehran_transit/route_engine.dart';

void main() {
  final enabled = Platform.environment.containsKey('RAHA_TEST_STREETS');
  final n = TransitNetwork();
  for (var i = 0; i < 5; i++) {
    n.addStop(
      TransitStop('$i', 'stop $i', 'bus', LatLng(35.7, 51.4 + i * .001)),
    );
  }
  n.addLink('0', '1', 'bus:1');
  n.addLink('1', '2', 'walk');
  n.addLink('2', '3', 'bus:1');
  test('boarding again after walking counts as a transfer', () {
    expect(n.dartPlan('0', '3')!.transfers, 1);
    expect(n.plan('0', '3')!.transfers, 1);
    expect(n.plan('1', '3')!.transfers, 0);
  });
  test('Rust batch matches Dart, respects direction, excluded lines and unreachable stops', () {
    n.addLink('0', '4', 'metro:2');
    n.addLink('4', '3', 'metro:2');
    for (final mode in TripPreference.values) {
      for (final a in n.stops.keys) {
        for (final b in n.stops.keys) {
          for (final avoid in [null, 'metro:2']) {
            final paths = nativeTrips(n, a, b, mode, avoid: avoid)!;
            final expected = n.dartPlan(a, b, preference: mode, avoid: avoid);
            expect(
              paths.firstOrNull?.stops.map((s) => s.id),
              expected?.stops.map((s) => s.id),
            );
            expect(paths.firstOrNull?.transfers, expected?.transfers);
          }
        }
      }
    }
    expect(nativeTrips(n, '0', '3', TripPreference.balanced)!.length, 2);
  }, skip: !enabled);
}
