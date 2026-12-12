import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tehran_transit/trip_steps.dart';
import 'package:tehran_transit/route_engine.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('RTL itinerary at large text in $brightness', (tester) async {
      final a = TransitStop(
        'a',
        'میدان راه‌آهن',
        'bus',
        const LatLng(35.65, 51.4),
      );
      final b = TransitStop(
        'b',
        'میدان انقلاب اسلامی',
        'bus',
        const LatLng(35.7, 51.4),
      );
      final c = TransitStop(
        'c',
        'ورودی مترو',
        'metro',
        const LatLng(35.701, 51.4),
      );
      final ride = TransitLeg('bus:12', [a, b], 5500, direction: 'outbound');
      final walk = TransitLeg('walk', [b, c], 110);
      TransitLeg? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.7)),
                child: SizedBox(
                  width: 280,
                  child: SingleChildScrollView(
                    child: TripSteps(
                      plan: TransitPlan([a, b, c], [ride, walk], 0, 110, 5610),
                      services: const {
                        'bus:12': TransitService('bus:12', 'bus', '12'),
                      },
                      onFocus: (leg) => selected = leg,
                      colorFor: (_) => Colors.green,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('پیاده حدود ۱۱۰ متر هوایی'), findsOneWidget);
      expect(find.text('پیاده · حدود ۱۱۰ متر'), findsOneWidget);
      final title = find.textContaining('اتوبوس خط ۱۲');
      await tester.ensureVisible(title);
      await tester.tap(title);
      expect(selected, same(ride));
    });
  }
}
