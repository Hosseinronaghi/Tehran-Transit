part of 'route_engine.dart';

typedef _Rows = ffi.Pointer<ffi.Double>;
typedef _TripsC = ffi.Int32 Function(
  _Rows,
  ffi.UintPtr,
  ffi.UintPtr,
  ffi.UintPtr,
  ffi.UintPtr,
  ffi.UintPtr,
  _GraphPtr,
  ffi.UintPtr,
);
typedef _TripsD = int Function(_Rows, int, int, int, int, int, _GraphPtr, int);

/// Null indicates a missing/invalid native engine. An empty list means
/// the search succeeded but no directed path connects these stations.
List<TransitPlan>? nativeTrips(
  TransitNetwork graph,
  String from,
  String to,
  TripPreference preference, {
  String? avoid,
}) {
  final test = Platform.environment['RAHA_TEST_STREETS'];
  if (!Platform.isAndroid && test == null) return null;
  final ids = <String, int>{};
  for (final id in graph.stops.keys) {
    ids[id] = ids.length;
  }
  final a = ids[from], b = ids[to];
  if (a == null || b == null) return [];
  if (a == b)
    return [
      TransitPlan([graph.stops[from]!], [], 0, 0, 0),
    ];
  _Rows rows = ffi.nullptr;
  _GraphPtr output = ffi.nullptr;
  try {
    final lib = ffi.DynamicLibrary.open(
      Platform.isAndroid ? 'libraha_streets.so' : test!,
    );
    final run = lib.lookupFunction<_TripsC, _TripsD>('raha_transit_v1');
    final count = graph.edges.values.fold<int>(0, (n, list) => n + list.length);
    if (count == 0) return [];
    if (count > 2000000) return null;
    final capacity = 3 * (count + 1);
    rows = calloc<ffi.Double>(6 * count);
    output = calloc<ffi.Uint32>(capacity);
    final data = rows.asTypedList(6 * count);
    final links = <TransitLink>[];
    final rides = <String, int>{}, lines = <String, int>{};
    for (final entry in graph.edges.entries) {
      final src = ids[entry.key]!;
      for (final e in entry.value) {
        if (e.service == avoid) continue;
        final walk = e.service == 'walk';
        final i = 6 * links.length;
        data[i] = src.toDouble();
        data[i + 1] = ids[e.to]!.toDouble();
        data[i + 2] = walk
            ? 0
            : rides.putIfAbsent(e.ride, () => rides.length + 2).toDouble();
        data[i + 3] = walk
            ? 0
            : lines.putIfAbsent(e.service, () => lines.length + 1).toDouble();
        data[i + 4] = e.score;
        data[i + 5] = e.meters;
        links.add(e);
      }
    }
    final n = run(
      rows,
      links.length,
      ids.length,
      a,
      b,
      preference.index,
      output,
      capacity,
    );
    if (n < 0 || n > capacity) return null;
    final words = output.asTypedList(n);
    final plans = <TransitPlan>[];
    var pos = 0;
    while (pos < n) {
      final size = words[pos++];
      if (size == 0 || size > n - pos) return null;
      final path = <TransitLink>[];
      var previous = a;
      for (var j = 0; j < size; j++) {
        final index = words[pos++];
        if (index >= links.length || data[index * 6] != previous) return null;
        path.add(links[index]);
        previous = ids[links[index].to]!;
      }
      if (previous != b) return null;
      plans.add(graph._assemble(from, path));
    }
    return plans;
  } catch (_) {
    return null;
  } finally {
    if (output != ffi.nullptr) calloc.free(output);
    if (rows != ffi.nullptr) calloc.free(rows);
  }
}
