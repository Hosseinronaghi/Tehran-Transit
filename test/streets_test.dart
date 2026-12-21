import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tehran_transit/route_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('street graph respects one-way and pedestrian paths', () {
    final graph = StreetGraph(
      Uint32List.fromList([
        3,
        3570000,
        5140000,
        3570100,
        5140000,
        3570200,
        5140000,
        0,
        1,
        3,
        4,
        7,
        1,
        11,
        5,
      ]),
    );
    final a = graph.point(0), b = graph.point(2);
    expect(graph.path(a, b, 2), contains(graph.point(1)));
    expect(graph.path(b, a, 1), contains(graph.point(1)));
    expect(graph.path(b, a, 2), isNull);
    expect(graph.path(a, const LatLng(36, 52), 1), isNull);
  });
  final a = TransitStop('pin:1', 'a', 'pin', const LatLng(35.7, 51.4));
  final b = TransitStop('pin:2', 'b', 'pin', const LatLng(35.706, 51.4));
  test(
    'offline pins use the packaged graph without mutating transit',
    () async {
      final graph = TransitNetwork();
      final plans = await alternatives(graph, a, b, TripPreference.balanced);
      expect(plans.single.legs.single.geometry.length, greaterThanOrEqualTo(2));
      expect(graph.stops, isEmpty);
    },
  );
  test('guide ignores inaccurate and stale fixes, alerts only once', () {
    final p = TransitPlan([a, b], [], 0, 0, 600);
    final g = RideGuide();
    expect(g.update(p, b.point, 90, Duration.zero), isNull);
    expect(g.update(p, b.point, 8, const Duration(minutes: 2)), isNull);
    g.update(p, a.point, 8, Duration.zero);
    expect(g.next, 1);
    expect(
      g.update(p, const LatLng(35.705, 51.4), 9, Duration.zero),
      isNotNull,
    );
    expect(g.update(p, const LatLng(35.705, 51.4), 9, Duration.zero), isNull);
    expect(g.update(p, b.point, 9, Duration.zero), isNotNull);
    expect(g.update(p, b.point, 9, Duration.zero), isNull);
  });
}
