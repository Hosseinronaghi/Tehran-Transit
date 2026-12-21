import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tehran_transit/route_engine.dart';
import 'package:tehran_transit/transit_controls.dart';

void main() {
  test(
    'trace branches, cycles and disconnected sections without fictional edges',
    () {
      final links = [
        ('a', 'b'),
        ('b', 'c'),
        ('d', 'b'),
        ('e', 'f'),
        ('g', 'h'),
        ('h', 'i'),
        ('i', 'g'),
      ];
      final result = railSections([...links, ('b', 'a')]);
      expect(result.length, 5);
      final actual = <String>[];
      for (final path in result) {
        for (var i = 1; i < path.length; i++) {
          actual.add(([path[i - 1], path[i]]..sort()).join());
        }
      }
      expect(
        actual,
        unorderedEquals(['ab', 'bc', 'bd', 'ef', 'gh', 'hi', 'gi']),
      );
    },
  );

  test(
    'a lower transfer preference changes routing without reversing links',
    () {
      final network = TransitNetwork();
      for (final (id, lat, lon) in [
        ('a', 35.70, 51.40),
        ('b', 35.70, 51.41),
        ('c', 35.70, 51.42),
        ('d', 35.711, 51.41),
      ]) {
        network.addStop(TransitStop(id, id, 'bus', LatLng(lat, lon)));
      }
      network.addLink('a', 'b', 'bus:1');
      network.addLink('b', 'c', 'bus:2');
      network.addLink('a', 'd', 'bus:3');
      network.addLink('d', 'c', 'bus:3');
      expect(network.plan('a', 'c')!.transfers, 1);
      expect(
        network
            .plan('a', 'c', preference: TripPreference.fewerTransfers)!
            .transfers,
        0,
      );
      expect(
        network.plan('c', 'a', preference: TripPreference.fewerTransfers),
        isNull,
      );
    },
  );
  test('avoid walking when a longer ride exists', () {
    final n = TransitNetwork();
    n.addStop(TransitStop('a', 'a', 'bus', const LatLng(35.7, 51.4)));
    n.addStop(TransitStop('b', 'b', 'bus', const LatLng(35.702, 51.4)));
    n.addStop(TransitStop('c', 'c', 'bus', const LatLng(35.7, 51.407)));
    n.addLink('a', 'b', 'walk');
    n.addLink('a', 'c', 'bus:1');
    n.addLink('c', 'b', 'bus:1');
    expect(n.plan('a', 'b')!.walkingMeters, greaterThan(0));
    expect(
      n.plan('a', 'b', preference: TripPreference.lessWalking)!.walkingMeters,
      0,
    );
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      'compact RTL journey and ordered line controls in $brightness',
      (tester) async {
        final a = TransitStop(
          'a',
          'میدان انقلاب اسلامی',
          'metro',
          const LatLng(35.7, 51.4),
        );
        final b = TransitStop(
          'b',
          'پایانهٔ مسافربری جنوب',
          'bus',
          const LatLng(35.6, 51.4),
        );
        String? action;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: Directionality(
                textDirection: TextDirection.rtl,
                child: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.6),
                  ),
                  child: SizedBox(
                    width: 296,
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          JourneyFields(
                            origin: a,
                            destination: b,
                            active: 'origin',
                            onPick: (key) => action = key,
                            swap: () => action = 'swap',
                            clear: () => action = 'clear',
                          ),
                          StopSequence(
                            stops: [a, b],
                            color: Colors.blue,
                            onTap: (stop) => action = stop.id,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.byIcon(Icons.swap_vert_rounded));
        expect(action, 'swap');
        await tester.tap(find.textContaining('مقصد'));
        expect(action, 'destination');
        await tester.tap(find.text(a.name));
        expect(action, 'a');
      },
    );
  }
}
