import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tehran_transit/raha_design.dart';

void main() {
  for (final tone in Brightness.values) {
    testWidgets('navigation and typography on narrow RTL screens $tone', (
      t,
    ) async {
      String? selected;
      await t.pumpWidget(
        MaterialApp(
          theme: rahaTheme(const Color(0xff087d86), tone),
          home: Scaffold(
            body: Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.7)),
                child: SizedBox(
                  width: 288,
                  child: TransitDock(
                    active: 'stations',
                    select: (x) => selected = x,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (final (key, name, _, _) in TransitDock.items) {
        await t.tap(find.text(name));
        expect(selected, key);
      }
      expect(t.takeException(), isNull);
    });
  }
}
