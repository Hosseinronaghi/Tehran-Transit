import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tehran_transit/route_engine.dart';

void main() {
  test('FFI round trip and Dart parity on real street data', () {
    final raw = Uint8List.fromList(
      gzip.decode(File('assets/data/streets.gz').readAsBytesSync()),
    );
    final words = Uint32List.sublistView(raw);
    final engine = NativeStreets.open(words);
    expect(engine, isNotNull);
    try {
      final graph = StreetGraph(words, native: engine);
      var successes = 0;
      for (final mode in [1, 2]) {
        for (var i = 10; i < graph.count; i += 15001) {
          final k = graph.offset(i);
          if (k == graph.offset(i + 1)) continue;
          final a = graph.point(i), b = graph.point(graph.data[k] >> 2);
          final expected = graph.dartPath(a, b, mode),
              actual = graph.path(a, b, mode);
          expect(actual == null, expected == null);
          if (actual != null) {
            successes++;
            expect(actual.first, a);
            expect(actual.last, b);
          }
        }
      }
      expect(successes, greaterThan(30));
    } finally {
      engine?.dispose();
    }
  }, skip: !Platform.environment.containsKey('RAHA_TEST_STREETS'));
}
