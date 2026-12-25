part of 'route_engine.dart';

// Sorted latitude pairs and adjacency offsets share a single buffer.
class StreetGraph {
  final Uint32List data;
  final NativeStreets? native;
  StreetGraph(this.data, {this.native});
  int get count => data[0];
  int lat(int i) => data[1 + 2 * i];
  int lon(int i) => data[2 + 2 * i];
  int offset(int i) => 3 * count + 2 + data[1 + 2 * count + i];
  LatLng point(int i) => LatLng(lat(i) / 1e5, lon(i) / 1e5);
  double meters(int i, int j) {
    final x = (lon(i) - lon(j)) * .903, y = (lat(i) - lat(j)) * 1.111;
    return math.sqrt(x * x + y * y);
  }

  // Boarding requires an outgoing edge. Alighting needs an incoming one,
  // including on one-way streets ending at an otherwise pedestrian node.
  late final Uint8List incoming = _indexDestinations();
  Uint8List _indexDestinations() {
    final flags = Uint8List(count);
    for (var k = offset(0); k < offset(count); k++) {
      final edge = data[k];
      flags[edge >> 2] |= edge & 3;
    }
    return flags;
  }

  int snap(LatLng p, int mask, {bool destination = false}) {
    final y = p.latitude * 1e5, x = p.longitude * 1e5;
    var low = 0, high = count;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (lat(mid) < y - 85) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    var best = 85.0 * 85, found = -1;
    for (var i = low; i < count && lat(i) < y + 85; i++) {
      final dx = (lon(i) - x) * .903, dy = (lat(i) - y) * 1.111;
      final d = dx * dx + dy * dy;
      if (d >= best) continue;
      if (destination) {
        if (incoming[i] & mask != 0) {
          found = i;
          best = d;
        }
        continue;
      }
      for (var k = offset(i); k < offset(i + 1); k++) {
        if (data[k] & mask != 0) {
          found = i;
          best = d;
          break;
        }
      }
    }
    return found;
  }

  // Scoped to this request. Alternatives often share several legs.
  final _segments = <(LatLng, LatLng, int), List<LatLng>?>{};
  List<LatLng>? path(LatLng a, LatLng b, int mask) =>
      _segments.putIfAbsent((a, b, mask), () {
        final engine = native;
        return engine == null
            ? dartPath(a, b, mask)
            : engine.route(this, a, b, mask);
      });

  List<LatLng>? dartPath(LatLng a, LatLng b, int mask) {
    final start = snap(a, mask), end = snap(b, mask, destination: true);
    if (start < 0 || end < 0 || start == end) return null;
    final limit = meters(start, end) * (mask == 1 ? 2.8 : 4) + 250;
    final costs = {start: 0.0}, prev = <int, int>{};
    final queue = _MinHeap()..add(_HeapEntry('$start', meters(start, end)));
    var remaining = 5000;
    while (queue.isNotEmpty && remaining-- > 0) {
      final item = queue.removeFirst();
      final i = int.parse(item.key);
      if (item.score > costs[i]! + meters(i, end)) continue;
      if (i == end) {
        final result = [b, point(i)];
        for (var j = end; j != start;) {
          j = prev[j]!;
          result.add(point(j));
        }
        return [a, ...result.reversed];
      }
      for (var k = offset(i); k < offset(i + 1); k++) {
        final edge = data[k];
        if (edge & mask == 0) continue;
        final j = edge >> 2;
        final g = costs[i]! + meters(i, j);
        if (g >= (costs[j] ?? double.infinity)) continue;
        final score = g + meters(j, end);
        if (score > limit) continue;
        costs[j] = g;
        prev[j] = i;
        queue.add(_HeapEntry('$j', score));
      }
    }
    return null;
  }

  TransitPlan shape(TransitPlan plan) {
    final legs = <TransitLeg>[];
    var walk = 0.0, total = 0.0;
    for (final leg in plan.legs) {
      if (leg.service.startsWith('metro:')) {
        legs.add(leg);
        total += leg.meters;
        continue;
      }
      final walking = leg.service == 'walk';
      final points = [leg.stops.first.point];
      var gap = false;
      for (var i = 1; i < leg.stops.length; i++) {
        final dest = leg.stops[i].point;
        final section = path(points.last, dest, walking ? 1 : 2);
        if (section == null) {
          gap = true;
          points.add(dest);
        } else {
          points.addAll(section.skip(1));
        }
      }
      var length = 0.0;
      for (var i = 1; i < points.length; i++) {
        length += const Distance()(points[i - 1], points[i]);
      }
      if (walking) walk += length;
      total += length;
      legs.add(
        TransitLeg(
          leg.service,
          leg.stops,
          length,
          direction: leg.direction,
          terminus: leg.terminus,
          geometry: points,
          hasGap: gap,
        ),
      );
    }
    return TransitPlan(plan.stops, legs, plan.transfers, walk, total);
  }
}

Future<List<TransitPlan>> alternatives(
  TransitNetwork graph,
  TransitStop from,
  TransitStop to,
  TripPreference preference,
) async {
  Uint8List? bytes;
  try {
    bytes = Uint8List.sublistView(
      await rootBundle.load('assets/data/streets.gz'),
    );
  } catch (_) {
    /* Schematic fallback. */
  }
  return compute(_calculate, (graph, from, to, preference, bytes));
}

List<TransitPlan> _calculate(
  (TransitNetwork, TransitStop, TransitStop, TripPreference, Uint8List?) input,
) {
  final (graph, from, to, preference, bytes) = input;
  for (final pin in [from, to]) {
    if (graph.stops.containsKey(pin.id)) continue;
    final near = graph
        .nearPoint(pin.point, radius: 1200)
        .where((s) => s.mode != 'pin')
        .take(10)
        .toList();
    graph.addStop(pin);
    for (final s in near) {
      graph.addLink(
        pin == from ? pin.id : s.id,
        pin == from ? s.id : pin.id,
        'walk',
        maxWalk: 1200,
      );
    }
  }
  if (from.mode == 'pin' || to.mode == 'pin')
    graph.addLink(from.id, to.id, 'walk', maxWalk: 1200);
  final plans = <TransitPlan>[];
  final seen = <String>{};
  void collect(TransitPlan? p) {
    if (p != null &&
        seen.add(
          p.legs
              .map((l) => '${l.service}:${l.stops.first.id}:${l.stops.last.id}')
              .join('|'),
        ))
      plans.add(p);
  }

  final native = nativeTrips(graph, from.id, to.id, preference);
  if (native != null) {
    for (final p in native) {
      collect(p);
    }
  } else {
    void add(TripPreference pref, [String? avoid]) {
      collect(graph.dartPlan(from.id, to.id, preference: pref, avoid: avoid));
    }

    for (final pref in {preference, ...TripPreference.values}) {
      add(pref);
      if (plans.isEmpty) break;
    }
    if (plans.length == 1) {
      for (final leg in plans.first.legs) {
        if (leg.service != 'walk') {
          add(preference, leg.service);
          break;
        }
      }
    }
  }
  if (bytes == null || plans.isEmpty) return plans;
  try {
    final raw = gzip.decode(bytes);
    final buffer = raw is Uint8List ? raw : Uint8List.fromList(raw);
    final words = Uint32List.sublistView(buffer);
    final engine = NativeStreets.open(words);
    try {
      return plans.map(StreetGraph(words, native: engine).shape).toList();
    } finally {
      engine?.dispose();
    }
  } on FormatException {
    return plans;
  } on ArgumentError {
    return plans;
  }
}

class RideGuide {
  int next = 0;
  bool done = false, warned = false;
  void reset() {
    next = 0;
    done = false;
    warned = false;
  }

  String? update(TransitPlan p, LatLng at, double accuracy, Duration age) {
    if (done ||
        age.inSeconds.abs() > 45 ||
        !accuracy.isFinite ||
        accuracy <= 0 ||
        accuracy > 60 ||
        p.stops.isEmpty)
      return null;
    const distance = Distance();
    final dest = distance(at, p.stops.last.point);
    if (dest < 65) {
      done = true;
      return 'به محدودهٔ مقصد رسیدید.';
    }
    if (dest < 220 && !warned) {
      warned = true;
      return 'به مقصد نزدیک می‌شوید.';
    }
    for (int i = math.min(next + 3, p.stops.length - 2); i >= next; i--) {
      if (distance(at, p.stops[i].point) < 80) {
        next = i + 1;
        if (p.legs.skip(1).any((l) => l.stops.first.id == p.stops[i].id))
          return 'تغییر مسیر در ${p.stops[i].name}';
        break;
      }
    }
    return null;
  }
}
