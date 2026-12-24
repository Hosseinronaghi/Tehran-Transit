part of 'route_engine.dart';

typedef _GraphPtr = ffi.Pointer<ffi.Uint32>;
typedef _Flags = ffi.Pointer<ffi.Uint8>;
typedef _InitC = ffi.Int32 Function(
  _GraphPtr,
  ffi.UintPtr,
  _Flags,
  ffi.UintPtr,
);
typedef _PathC = ffi.Int32 Function(
  _GraphPtr,
  ffi.UintPtr,
  _Flags,
  ffi.Uint32,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  _GraphPtr,
  ffi.UintPtr,
);
typedef _PathDart = int Function(
  _GraphPtr,
  int,
  _Flags,
  int,
  double,
  double,
  double,
  double,
  _GraphPtr,
  int,
);

/// One native working set per planning request. No native pointers escape this isolate.
class NativeStreets {
  static const capacity = 5001;
  final _GraphPtr words;
  final _Flags flags;
  final _GraphPtr result;
  final int length;
  final _PathDart _path;
  NativeStreets._(this.words, this.flags, this.result, this.length, this._path);
  static NativeStreets? open(Uint32List data) {
    final testLibrary = Platform.environment['RAHA_TEST_STREETS'];
    if (!Platform.isAndroid && testLibrary == null) return null;
    if (data.isEmpty ||
        data.first == 0 ||
        data.first > 5000000 ||
        data.length > 50000000)
      return null;
    _GraphPtr words = ffi.nullptr, result = ffi.nullptr;
    _Flags flags = ffi.nullptr;
    var ready = false;
    try {
      final lib = ffi.DynamicLibrary.open(
        Platform.isAndroid ? 'libraha_streets.so' : testLibrary!,
      );
      final init = lib
          .lookupFunction<_InitC, int Function(_GraphPtr, int, _Flags, int)>(
            'raha_init_v1',
          );
      final path = lib.lookupFunction<_PathC, _PathDart>('raha_path_v1');
      words = calloc<ffi.Uint32>(data.length);
      flags = calloc<ffi.Uint8>(data.first);
      result = calloc<ffi.Uint32>(capacity);
      words.asTypedList(data.length).setAll(0, data);
      if (init(words, data.length, flags, data.first) != 1) return null;
      ready = true;
      return NativeStreets._(words, flags, result, data.length, path);
    } catch (_) {
      return null;
    } finally {
      if (!ready) {
        if (words != ffi.nullptr) calloc.free(words);
        if (flags != ffi.nullptr) calloc.free(flags);
        if (result != ffi.nullptr) calloc.free(result);
      }
    }
  }

  List<LatLng>? route(StreetGraph graph, LatLng a, LatLng b, int mask) {
    final n = _path(
      words,
      length,
      flags,
      mask,
      a.latitude,
      a.longitude,
      b.latitude,
      b.longitude,
      result,
      capacity,
    );
    if (n == 0) return null;
    if (n < 0 || n > capacity) return graph.dartPath(a, b, mask);
    final ids = result.asTypedList(n);
    return [a, for (final i in ids) graph.point(i), b];
  }

  void dispose() {
    calloc.free(result);
    calloc.free(flags);
    calloc.free(words);
  }
}
