import 'dart:async';

import 'package:flutter/foundation.dart' show compute;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'offline_map.dart';
import 'raha_colors.dart';
import 'raha_design.dart';
import 'persian_digits.dart';
import 'raha_settings.dart';

import 'route_engine.dart';
import 'timetable.dart';
import 'timetable_page.dart';
import 'bus_schedule_page.dart';
import 'trip_steps.dart';
import 'transit_controls.dart';

List<List> parsePlaces(String text) => [
  for (final row in jsonDecode(text))
    [...row as List, normalizeTransitSearch(row[0])],
];

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TehranTransit());
}

class TehranTransit extends StatefulWidget {
  const TehranTransit({super.key});
  @override
  State<TehranTransit> createState() => _TehranTransitState();
}

class _TehranTransitState extends State<TehranTransit> {
  ThemeMode mode = ThemeMode.system;
  final RahaColors colors = RahaColors();

  @override
  void initState() {
    super.initState();
    colors.addListener(_paletteChanged);
    colors.load();
    _restoreTheme();
  }

  void _paletteChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    colors.removeListener(_paletteChanged);
    colors.dispose();
    super.dispose();
  }

  Future<void> _restoreTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString('raha_theme_mode');
    if (!mounted) return;
    setState(() {
      mode = value == 'dark'
          ? ThemeMode.dark
          : value == 'light'
          ? ThemeMode.light
          : ThemeMode.system;
    });
  }

  void _changeTheme(ThemeMode next) {
    setState(() => mode = next);
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setString('raha_theme_mode', next.name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final light = rahaTheme(colors.forPart('accent'), Brightness.light);
    final dark = rahaTheme(colors.forPart('accent'), Brightness.dark);
    return MaterialApp(
      title: 'رها تهران',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fa', 'IR'),
      supportedLocales: const [Locale('fa', 'IR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: light,
      darkTheme: dark,
      themeMode: mode,
      home: TransitHome(
        themeMode: mode,
        onThemeModeChanged: _changeTheme,
        colors: colors,
      ),
    );
  }
}

class _MapFeature {
  final String mode, kind, name, line, color, id;
  final List<LatLng> points;
  const _MapFeature(
    this.mode,
    this.kind,
    this.name,
    this.line,
    this.color,
    this.id,
    this.points,
  );
}

class TransitHome extends StatefulWidget {
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final RahaColors colors;
  const TransitHome({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.colors,
  });
  @override
  State<TransitHome> createState() => _TransitHomeState();
}

class _TransitHomeState extends State<TransitHome> with WidgetsBindingObserver {
  final MapController map = MapController();
  final TextEditingController query = TextEditingController();
  final Distance distance = const Distance();
  final OfflineMapController offlineMap = OfflineMapController();
  final TimetableStore timetable = TimetableStore();
  bool mapReady = false, planning = false, planFailed = false, locating = false;
  int requestPlan = 0, resultLimit = 50;
  (String?, bool, int, int)? mapPackState;
  LatLng? mapCenter;
  (String, String)? stationSearchKey, lineSearchKey;
  List<TransitStop> stationSearchResults = const [];
  List<TransitService> lineSearchResults = const [];
  Timer? moveDelay;
  int locationSession = 0;
  bool centerOnMapReady = false;
  double sheetExtent = .42;
  final sheet = DraggableScrollableController();
  ScrollController? resultsScroll;
  Set<String> saved = {};
  bool savedOnly = false, nearbyOnly = false, editingEndpoint = false;
  static const savedKey = 'raha_saved_stops_v1';

  List<TransitPlan> choices = [];
  List<List> places = [];
  final metroEntries = <TransitStop>[];
  final entrances = <String, String>{};
  final shortcuts = <String, TransitStop>{};
  final recent = <TransitStop>[];
  final guide = RideGuide();
  bool guiding = false;

  TransitStop _pin(LatLng p, [String title = 'نقطه روی نقشه']) =>
      TransitStop('pin:${p.latitude},${p.longitude}', title, 'pin', p);

  TransitStop read(List v) => _pin(
    LatLng((v[1] as num).toDouble(), (v[2] as num).toDouble()),
    v[0] as String,
  );
  Future<void> _startMap() async {
    await offlineMap.initialize();
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    const key = 'map_pack_imported_2026_Q4_r3';
    if (mounted && !offlineMap.installed && prefs.getBool(key) != true) {
      try {
        final data = await rootBundle.load('assets/data/map.pack');
        if (mounted &&
            data.lengthInBytes == MapRelease.bundled.bytes &&
            !offlineMap.installed &&
            !offlineMap.busy) {
          await offlineMap.importMap(
            Stream.value(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            ),
          );
          if (offlineMap.installed) await prefs.setBool(key, true);
        }
      } on FlutterError {
        /* Lite package. */
      }
    }
    if (mounted) await offlineMap.checkWhenDue();
  }

  Future<void> _loadPlaces() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    try {
      final saved = jsonDecode(prefs.getString('my_places_v1') ?? '{}') as Map;
      for (final e in saved.entries) {
        if (e.key == 'recent') {
          for (final v in e.value) {
            recent.add(
              v.length > 3
                  ? TransitStop(v[3], v[0], v[4], read(v).point)
                  : read(v),
            );
          }
        } else {
          shortcuts[e.key] = read(e.value);
        }
      }
    } catch (_) {
      shortcuts.clear();
      recent.clear();
    }
    setState(() {});
    try {
      final rows = await compute(
        parsePlaces,
        await rootBundle.loadString('assets/data/streets.gz.json'),
      );
      if (!mounted) return;
      places = rows;
      for (final row in rows) {
        if (row.length == 5) {
          final pin = read(row);
          entrances[pin.id] = row[3];
          metroEntries.add(pin);
        }
      }
      setState(() {
        stationSearchKey = null;
      });
    } catch (_) {
      /* A missing optional index must not block station search. */
    }
  }

  Future<void> _savePlaces() async {
    List encode(TransitStop p) => [
      p.name,
      p.point.latitude,
      p.point.longitude,
      p.id,
      p.mode,
    ];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'my_places_v1',
      jsonEncode({
        for (final e in shortcuts.entries) e.key: encode(e.value),
        'recent': recent.map(encode).toList(),
      }),
    );
  }

  void _pointMenu(TransitStop pin) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(pin.name),
                subtitle: Text(
                  '${pin.point.latitude.toStringAsFixed(5)}, ${pin.point.longitude.toStringAsFixed(5)}',
                  textDirection: TextDirection.ltr,
                ),
              ),
              for (final t in ['origin', 'destination'])
                ListTile(
                  leading: Icon(
                    t == 'origin' ? Icons.trip_origin : Icons.flag_outlined,
                  ),
                  title: Text(
                    t == 'origin' ? 'حرکت از اینجا' : 'مسیریابی به اینجا',
                  ),
                  onTap: () => _fromSheet(ctx, pin, t),
                ),
              for (final label in ['خانه', 'محل کار', 'علاقه‌مندی'])
                ListTile(
                  leading: Icon(
                    label == 'خانه'
                        ? Icons.home_outlined
                        : label == 'محل کار'
                        ? Icons.work_outline
                        : Icons.star_outline,
                  ),
                  title: Text('ذخیره به عنوان $label'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final key = label == 'علاقه‌مندی'
                        ? '★ ${pin.name} · ${shortcuts.length + 1}'
                        : label;
                    if (shortcuts.containsKey(key)) {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: Text('جایگزینی $key؟'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(c, false),
                              child: const Text('لغو'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('جایگزین'),
                            ),
                          ],
                        ),
                      );
                      if (ok != true || !mounted) return;
                    }
                    setState(() {
                      shortcuts[key] = _pin(pin.point, key);
                    });
                    await _savePlaces();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _quickPlaces() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      spacing: 8,
      children: [
        ActionChip(
          avatar: const Icon(Icons.my_location),
          label: const Text('موقعیت من'),
          onPressed: locating
              ? null
              : () async {
                  final target = routeTarget;
                  await _locate();
                  if (!mounted ||
                      panel != 'route' ||
                      routeTarget != target ||
                      myPosition == null ||
                      !locationEnabled)
                    return;
                  if (DateTime.now()
                              .difference(myPosition!.timestamp)
                              .inSeconds
                              .abs() >
                          60 ||
                      myPosition!.accuracy > 100) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'دقت موقعیت کافی نیست. روی نقشه نگه دارید.',
                        ),
                      ),
                    );
                    return;
                  }
                  await _pickStop(_pin(myLocation!, 'موقعیت من'));
                },
        ),
        ActionChip(
          avatar: const Icon(Icons.pin_drop_outlined),
          label: const Text('مرکز نقشه'),
          onPressed: () => _pointMenu(_pin(map.camera.center)),
        ),
        for (final e in shortcuts.entries)
          InputChip(
            label: Text(e.key),
            onPressed: () => _pickStop(e.value),
            onDeleted: () {
              setState(() {
                shortcuts.remove(e.key);
              });
              _savePlaces();
            },
          ),
        if (recent.isNotEmpty)
          ActionChip(
            label: const Text('اخیر'),
            avatar: const Icon(Icons.history),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (ctx) => SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final item in recent)
                      ListTile(
                        title: Text(item.name),
                        subtitle: Text(
                          '${item.point.latitude}, ${item.point.longitude}',
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          _pickStop(network!.stops[item.id] ?? item);
                        },
                      ),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        setState(recent.clear);
                        _savePlaces();
                      },
                      child: const Text('پاک کردن تاریخچه'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
  Widget _access(TransitStop station) {
    final near =
        metroEntries
            .where((p) => distance(station.point, p.point) < 350)
            .toList()
          ..sort(
            (a, b) => distance(
              station.point,
              a.point,
            ).compareTo(distance(station.point, b.point)),
          );
    return ExpansionTile(
      title: const Text('ورودی‌های نزدیک و دسترسی'),
      subtitle: const Text(
        'نزدیکی مکانی به‌تنهایی اتصال به ایستگاه را تأیید نمی‌کند.',
      ),
      children: [
        if (near.isEmpty) const Text('اطلاعات ورودی ثبت نشده است.'),
        for (final p in near.take(6))
          ListTile(
            leading: const Icon(Icons.accessible),
            title: Text(
              '${p.name} · ${persianDigits(distance(station.point, p.point).round())} متر هوایی',
            ),
            subtitle: Text(
              'دسترسی با ویلچر · ${switch (entrances[p.id]) {
                'yes' => 'دارد',
                'no' => 'ندارد',
                'limited' => 'محدود',
                _ => 'نامشخص',
              }}',
            ),
            onTap: () {
              Navigator.pop(context);
              _fit([p.point]);
              _pointMenu(p);
            },
          ),
      ],
    );
  }

  void _advance(Position fix) {
    final plan = currentPlan;
    if (!guiding || plan == null) return;
    final alert = guide.update(
      plan,
      LatLng(fix.latitude, fix.longitude),
      fix.accuracy,
      DateTime.now().difference(fix.timestamp),
    );
    if (alert == null) return;
    if (guide.done) guiding = false;
    HapticFeedback.heavyImpact();
    SystemSound.play(SystemSoundType.alert);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(alert)));
  }

  Widget _options(TransitPlan plan) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (choices.length > 1)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              for (final (i, p) in choices.indexed)
                ChoiceChip(
                  selected: p == plan,
                  label: Text(
                    'مسیر ${persianDigits(i + 1)} · ${persianDigits(p.transfers)} تعویض · ${persianDigits(p.walkingMeters.round())} متر پیاده',
                  ),
                  onSelected: (_) {
                    setState(() {
                      currentPlan = p;
                      guiding = false;
                    });
                    _fit(p.stops.map((s) => s.point).toList());
                  },
                ),
            ],
          ),
        ),
      if (plan.stops.length > 1)
        OutlinedButton.icon(
          icon: Icon(
            guiding ? Icons.stop_circle_outlined : Icons.navigation_outlined,
          ),
          label: Text(
            guiding
                ? 'بعدی · ${plan.stops[guide.next].name}  —  توقف'
                : 'سفر همراه · فقط با صفحهٔ باز',
          ),
          onPressed: () async {
            if (guiding) {
              setState(() => guiding = false);
              return;
            }
            await _locate();
            if (!mounted ||
                plan != currentPlan ||
                myPosition == null ||
                locationSubscription == null ||
                panel != 'route')
              return;
            setState(() {
              guide.reset();
              guiding = true;
              followingLocation = true;
              _advance(myPosition!);
            });
          },
        ),
    ],
  );
  void _reveal(double extent) {
    if (resultsScroll?.hasClients == true) resultsScroll!.jumpTo(0);
    if (sheet.isAttached) {
      sheet.jumpTo(extent);
      sheetExtent = sheet.size;
    }
  }

  Future<void> _bookmark(TransitStop stop) async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final next = {...saved};
    if (!next.add(stop.id)) next.remove(stop.id);
    final ok = await prefs.setStringList(savedKey, next.toList());
    if (!mounted) return;
    if (ok) {
      setState(() => saved = next);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ذخیرهٔ ایستگاه انجام نشد.')),
      );
    }
  }

  void _fit(List<LatLng> points) {
    if (!mapReady || points.isEmpty) return;
    final height = map.camera.nonRotatedSize.y;
    if (points.length == 1 || height * (1 - sheetExtent) < 158) {
      map.move(
        points.first,
        15,
        offset: Offset(
          0,
          (height * (1 - sheetExtent) > 160 ? 40 : 0) -
              height * sheetExtent / 2,
        ),
      );
      return;
    }
    map.fitCamera(
      CameraFit.coordinates(
        coordinates: points,
        maxZoom: 15,
        padding: EdgeInsets.fromLTRB(72, 102, 32, height * sheetExtent + 30),
      ),
    );
  }

  StreamSubscription<Position>? locationSubscription;
  Position? myPosition;
  LatLng? get myLocation {
    final position = myPosition;
    return position == null
        ? null
        : LatLng(position.latitude, position.longitude);
  }

  bool settingsFollowLocation = true;
  bool showingSettings = false;
  bool locationEnabled = true, followingLocation = true;
  Database? db;
  TransitNetwork? network;
  String? error;
  TripPreference preference = TripPreference.balanced;
  final lineColors = <String, Color>{};
  List<List<TransitStop>> selectedPaths = [];
  Set<String> selectedIds = {};
  final stations = <_MapFeature>[], routes = <_MapFeature>[];
  List<TransitService> lines = [];
  List<TransitStop> allStops = [];

  TransitStop? selectedStop, origin, destination;
  TransitService? selectedService;
  TransitPlan? currentPlan;

  String panel = 'stations';
  String category = 'all';
  String routeTarget = 'origin';
  String direction = 'outbound';
  bool metro = true, brt = true, bus = true, showLines = false;
  double mapZoom = 11;
  LatLngBounds? mapBounds;

  @override
  void initState() {
    super.initState();
    offlineMap.addListener(_packChanged);
    widget.colors.addListener(_mapChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_startMap());
    _load();
    unawaited(_loadPlaces());
    unawaited(_loadLocationPreferences());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      locationSession++;
      locating = false;
      unawaited(_stopLocationStream());
    } else if (state == AppLifecycleState.resumed) {
      unawaited(offlineMap.checkWhenDue());
      if (!showingSettings) unawaited(_loadLocationPreferences(initial: false));
    }
  }

  Future<void> _loadLocationPreferences({bool initial = true}) async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted ||
        showingSettings ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused)
      return;
    final enabled = prefs.getBool('raha_location_enabled') ?? true;
    final follow = prefs.getBool('raha_follow_location') ?? true;
    final applyFollowSetting =
        initial || !locationEnabled || settingsFollowLocation != follow;
    if (applyFollowSetting) {
      followingLocation = follow;
    }
    settingsFollowLocation = follow;
    setState(() {
      locationEnabled = enabled;
      if (!enabled) {
        nearbyOnly = false;
        myPosition = null;
        guiding = false;
      }
    });
    if (!enabled) return;
    await _locate(freshFix: false, allowPrompt: false, showError: false);
  }

  void _centerOnLocation() {
    final point = myLocation;
    if (!mapReady || point == null) return;
    final camera = map.camera;
    // The station panel covers the lower map. Center in the exposed area.
    final offset = Offset(0, 38 - camera.nonRotatedSize.y * sheetExtent / 2);
    map.move(point, camera.zoom < 15 ? 15 : camera.zoom, offset: offset);
  }

  Future<void> _stopLocationStream() async {
    final subscription = locationSubscription;
    locationSubscription = null;
    await subscription?.cancel();
  }

  void _startLocationStream() {
    if (locationSubscription != null) return;
    locationSubscription =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 18,
          ),
        ).listen(
          (position) {
            if (!mounted || showingSettings) return;
            if (myPosition?.timestamp.isAfter(position.timestamp) ?? false)
              return;
            setState(() {
              myPosition = position;
              _advance(position);
            });
            if (followingLocation) {
              if (mapReady) {
                _centerOnLocation();
              } else {
                centerOnMapReady = true;
              }
            }
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() {
              myPosition = null;
              guiding = false;
              nearbyOnly = false;
            });
            if (followingLocation) {
              setState(() => followingLocation = false);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('دریافت موقعیت زنده قطع شد.')),
              );
            }
            unawaited(_stopLocationStream());
          },
          onDone: () => locationSubscription = null,
        );
  }

  Future<void> _locate({
    bool freshFix = true,
    bool allowPrompt = true,
    bool showError = true,
  }) async {
    if (!mounted || locating || showingSettings) return;
    if (!locationEnabled) {
      if (showError)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('مکان‌یابی را در تنظیمات برنامه روشن کنید.'),
          ),
        );
      return;
    }
    final session = locationSession;
    bool isCurrent() => mounted && session == locationSession;
    setState(() => locating = true);
    String? failure;
    Future<bool> canLocate() async {
      if (!await Geolocator.isLocationServiceEnabled()) {
        failure = 'مکان‌یابی دستگاه خاموش است.';
        return false;
      }
      var permission = await Geolocator.checkPermission();
      if (isCurrent() &&
          allowPrompt &&
          permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse)
        return true;
      failure = permission == LocationPermission.deniedForever
          ? 'مجوز مکان‌یابی را در تنظیمات اندروید فعال کنید.'
          : 'برای نمایش موقعیت، مجوز مکان‌یابی را بدهید.';
      return false;
    }

    try {
      final allowed = await canLocate();
      if (!isCurrent()) return;
      if (!allowed) {
        setState(() {
          myPosition = null;
          guiding = false;
          nearbyOnly = false;
        });
        await _stopLocationStream();
        return;
      }
      if (!freshFix) {
        _startLocationStream();
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!isCurrent()) return;
      if (!(myPosition?.timestamp.isAfter(position.timestamp) ?? false)) {
        setState(() {
          myPosition = position;
          _advance(position);
        });
      }
      if (mapReady) {
        if (sheetExtent > .65) _reveal(.42);
        _centerOnLocation();
      } else {
        centerOnMapReady = true;
      }
      _startLocationStream();
    } on TimeoutException {
      failure = 'موقعیت تازه پیدا نشد. دوباره تلاش کنید.';
    } catch (_) {
      failure = 'موقعیت فعلاً در دسترس نیست.';
    } finally {
      if (isCurrent()) {
        setState(() => locating = false);
        final message = failure;
        if (message != null && showError) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  Future<void> _toggleFollowLocation() async {
    if (!locationEnabled) {
      await _locate();
      return;
    }
    setState(
      () => followingLocation =
          locationSubscription == null || !followingLocation,
    );
    if (!followingLocation) return;
    if (myPosition != null && locationSubscription != null) {
      _centerOnLocation();
      return;
    }
    await _locate();
    if (mounted &&
        !locating &&
        locationSubscription == null &&
        followingLocation) {
      setState(() => followingLocation = false);
    }
  }

  void _packChanged() {
    final next = (
      offlineMap.installedFile?.path,
      offlineMap.preferOffline,
      offlineMap.minZoom,
      offlineMap.maxZoom,
    );
    if (next != mapPackState) {
      mapPackState = next;
      _mapChanged();
    }
  }

  void _mapChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    Database? opened;
    try {
      // Refresh bundled transit data after an in-place APK update without
      // deleting user settings or previously downloaded offline map packs.
      final dir = await getApplicationSupportDirectory();
      final file = File(p.join(dir.path, 'tehran_transit.sqlite'));
      final checksumFile = File(file.path + '.sha256');
      final asset = await rootBundle.load('assets/data/transit.sqlite');
      final bytes = asset.buffer.asUint8List(
        asset.offsetInBytes,
        asset.lengthInBytes,
      );
      final currentChecksum = sha256.convert(bytes).toString();
      final cachedChecksum = await checksumFile.exists()
          ? await checksumFile.readAsString()
          : '';
      if (!await file.exists() || cachedChecksum != currentChecksum) {
        final pending = File(file.path + '.new');
        await pending.writeAsBytes(bytes, flush: true);
        await pending.rename(file.path);
        await checksumFile.writeAsString(currentChecksum, flush: true);
      }
      final database = opened = await openDatabase(file.path, readOnly: true);
      final text = await rootBundle.loadString('assets/data/rail_brt.geojson');
      final collection = jsonDecode(text) as Map<String, dynamic>;
      final parsed = <_MapFeature>[];
      for (final f in collection['features'] as List) {
        try {
          final props = f['properties'] as Map;
          final geom = f['geometry'] as Map;
          final coordinates = geom['coordinates'] as List;
          final points = <LatLng>[];
          if (geom['type'] == 'Point') {
            points.add(
              LatLng(
                (coordinates[1] as num).toDouble(),
                (coordinates[0] as num).toDouble(),
              ),
            );
          } else if (geom['type'] == 'LineString') {
            for (final pair in coordinates) {
              points.add(
                LatLng(
                  (pair[1] as num).toDouble(),
                  (pair[0] as num).toDouble(),
                ),
              );
            }
          }
          if (points.isNotEmpty) {
            parsed.add(
              _MapFeature(
                props['mode'].toString(),
                props['kind'].toString(),
                props['name'].toString(),
                props['ref']?.toString() ?? '',
                props['colour']?.toString() ?? '',
                props['id']?.toString() ?? '',
                points,
              ),
            );
          }
        } catch (_) {
          // A malformed feature must not crash the whole map.
        }
      }
      final graph = await TransitNetwork.load(database, collection);
      final prefs = await SharedPreferences.getInstance();
      saved = (prefs.getStringList(savedKey) ?? []).toSet();
      final services = graph.services.values.toList()
        ..sort((a, b) {
          const priority = {'metro': 0, 'brt': 1, 'bus': 2};
          final mode = (priority[a.mode] ?? 9).compareTo(priority[b.mode] ?? 9);
          if (mode != 0) return mode;
          return (int.tryParse(a.code) ?? 0).compareTo(
            int.tryParse(b.code) ?? 0,
          );
        });
      if (!mounted) {
        await database.close();
        return;
      }
      setState(() {
        db = database;
        error = null;

        stations.addAll(parsed.where((f) => f.kind == 'station'));
        routes.addAll(
          parsed.where((f) => f.kind == 'route' && f.points.length > 1),
        );
        network = graph;
        lines = services;
        allStops = graph.stops.values.toList()
          ..sort((a, b) {
            const priority = {'metro': 0, 'brt': 1, 'bus': 2};
            final comparison = (priority[a.mode] ?? 9).compareTo(
              priority[b.mode] ?? 9,
            );
            if (comparison != 0) return comparison;
            return a.name.compareTo(b.name);
          });
        for (final f in routes.where((f) => f.mode == 'metro')) {
          final value = int.tryParse(f.color.replaceAll('#', ''), radix: 16);
          if (value != null)
            lineColors['metro:${f.line}'] = Color(0xff000000 | value);
        }
      });
    } catch (_) {
      await opened?.close();
      if (mounted) setState(() => error = 'خواندن دادهٔ حمل‌ونقل ممکن نشد.');
    }
  }

  String _modeName(String mode) {
    switch (mode) {
      case 'pin':
        return 'نشانی';
      case 'metro':
        return 'مترو';
      case 'brt':
        return 'تندرو';
      default:
        return 'اتوبوس';
    }
  }

  IconData _modeIcon(String mode) {
    switch (mode) {
      case 'pin':
        return Icons.place_outlined;
      case 'metro':
        return Icons.subway_rounded;
      case 'brt':
        return Icons.directions_bus_filled_rounded;
      default:
        return Icons.directions_bus_outlined;
    }
  }

  Color _modeColor(String mode) => widget.colors.forPart(mode);

  Color _lineColor(TransitService service) => widget.colors.useSourceLineColors
      ? lineColors[service.id] ?? _modeColor(service.mode)
      : _modeColor(service.mode);

  Color _featureColor(_MapFeature f) {
    if (!widget.colors.useSourceLineColors || f.mode != 'metro')
      return _modeColor(f.mode);
    final hex = f.color.replaceAll('#', '');
    if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)) {
      return Color(int.parse('FF' + hex, radix: 16));
    }
    return _modeColor(f.mode);
  }

  bool _mapMode(String mode) => mode == 'metro'
      ? metro
      : mode == 'brt'
      ? brt
      : bus;

  void _changePanel(String value) {
    FocusManager.instance.primaryFocus?.unfocus();
    _reveal(value == 'route' ? .66 : .48);
    setState(() {
      panel = value;
      if (value != 'route') guiding = false;
      editingEndpoint = false;
      if (value != 'lines') {
        selectedService = null;
        selectedPaths = [];
        selectedIds = {};
      }
      selectedStop = null;
      savedOnly = false;
      nearbyOnly = false;
      query.clear();
      category = 'all';
      resultLimit = 50;
    });
  }

  int _searchRank(String text, String term) {
    if (text == term) return 0;
    if (text.startsWith(term)) return 1;
    return text.contains(term) ? 2 : 3;
  }

  List<TransitStop> _matchingStops() {
    final graph = network!;
    final term = normalizeTransitSearch(query.text);
    final key = (panel + category, term);
    if (stationSearchKey == key) return stationSearchResults;
    final numeric = int.tryParse(term) != null;
    final ranked = <(TransitStop, int)>[];
    for (final stop in allStops) {
      if (category != 'all' && !stop.inMode(category)) continue;
      var rank = term.isEmpty
          ? 0
          : _searchRank(graph.stopSearch[stop.id] ?? '', term);
      if (term.isNotEmpty && stop.matchesCode(term)) rank = 0;
      if (numeric &&
          rank == 3 &&
          stop.lines.any((line) => line.split(':').last == term))
        rank = 2;
      if (rank < 3) ranked.add((stop, rank));
    }
    if (panel == 'route' && category == 'all' && term.length >= 2) {
      var found = 0;
      for (final row in places) {
        final name = row.last as String;
        final rank = _searchRank(name, term);
        if (rank < 3) {
          ranked.add((read(row), rank));
          if (++found == 150) break;
        }
      }
    }
    if (term.isNotEmpty)
      ranked.sort((a, b) {
        final byRank = a.$2.compareTo(b.$2);
        return byRank != 0 ? byRank : a.$1.name.compareTo(b.$1.name);
      });
    stationSearchKey = key;
    return stationSearchResults = ranked.map((item) => item.$1).toList();
  }

  List<TransitService> _matchingServices() {
    final term = normalizeTransitSearch(query.text);
    final key = (category, term);
    if (lineSearchKey == key) return lineSearchResults;
    final matches = lines
        .where(
          (line) =>
              (category == 'all' || category == line.mode) &&
              (term.isEmpty ||
                  (network!.serviceSearch[line.id] ?? '').contains(term)),
        )
        .toList();
    if (term.isNotEmpty)
      matches.sort(
        (a, b) =>
            _searchRank(a.code, term).compareTo(_searchRank(b.code, term)),
      );
    lineSearchKey = key;
    return lineSearchResults = matches;
  }

  void _mapMoved(MapCamera camera, bool hasGesture) {
    if (hasGesture && followingLocation) {
      setState(() => followingLocation = false);
    }
    moveDelay?.cancel();
    moveDelay = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      setState(() {
        mapBounds = camera.visibleBounds;
        mapZoom = camera.zoom;
        mapCenter = camera.center;
      });
    });
  }

  void _chooseLine(TransitService service, {String? selectedDirection}) {
    FocusManager.instance.primaryFocus?.unfocus();
    _reveal(.41);
    final graph = network!;
    final options = graph.directions[service.routeId] ?? const <String>{};
    final dir =
        selectedDirection ??
        (options.contains('outbound')
            ? 'outbound'
            : options.firstOrNull ?? 'outbound');
    final paths = graph
        .paths(service.id, dir)
        .map((ids) => ids.map((id) => graph.stops[id]!).toList())
        .toList();
    setState(() {
      panel = 'lines';
      query.clear();
      selectedStop = null;
      nearbyOnly = savedOnly = editingEndpoint = false;
      selectedService = service;
      direction = dir;
      if (service.mode == 'metro') metro = true;
      if (service.mode == 'bus') bus = true;
      if (service.mode == 'brt') brt = true;
      followingLocation = false;
      centerOnMapReady = false;
      selectedPaths = paths;
      selectedIds = paths.expand((path) => path.map((stop) => stop.id)).toSet();
    });
    _fit(paths.expand((path) => path.map((stop) => stop.point)).toList());
  }

  void _clearLine() {
    _reveal(.60);
    setState(() {
      selectedService = null;
      selectedPaths = [];
      selectedIds = {};
      selectedStop = null;
    });
  }

  Future<void> _pickStop(TransitStop stop) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final routing = panel == 'route';
    if (routing &&
        stop.id == (routeTarget == 'origin' ? destination : origin)?.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('مبدأ و مقصد باید متفاوت باشند.')),
      );
      return;
    }

    setState(() {
      followingLocation = false;
      centerOnMapReady = false;
      if (stop.mode == 'metro') metro = true;
      if (stop.inMode('brt')) brt = true;
      if (stop.inMode('bus')) bus = true;
      selectedStop = stop;
      if (routing) {
        selectedService = null;
        editingEndpoint = false;
        if (routeTarget == 'origin') {
          origin = stop;
          routeTarget = 'destination';
        } else {
          destination = stop;
          if (origin == null) routeTarget = 'origin';
        }
        category = 'all';
        nearbyOnly = false;
        savedOnly = false;
        query.clear();
        resultLimit = 50;
        currentPlan = null;
        planFailed = false;
        planning = origin != null && destination != null;
      }
    });
    if (!routing || !planning) {
      _reveal(routing ? .64 : .32);
      _fit([stop.point]);
      if (!routing) await _stationDetails(stop);
      return;
    }
    await _plan();
  }

  Future<void> _plan() async {
    if (origin == null || destination == null) return;
    final ticket = ++requestPlan;
    setState(() {
      followingLocation = false;
      planning = true;
      choices = [];
      planFailed = false;
      currentPlan = null;
    });
    guiding = false;
    List<TransitPlan> routesFound = [];
    TransitPlan? result;
    var failed = false;
    try {
      routesFound = await alternatives(
        network!,
        origin!,
        destination!,
        preference,
      );
      result = routesFound.firstOrNull;
    } catch (_) {
      failed = true;
    }
    if (!mounted || ticket != requestPlan) return;
    setState(() {
      choices = routesFound;
      currentPlan = result;
      if (result != null && destination!.name != 'موقعیت من') {
        recent.removeWhere((e) => e.point == destination!.point);
        recent.insert(0, destination!);
        if (recent.length > 10) recent.removeLast();
        unawaited(_savePlaces());
      }
      planFailed = failed;
      planning = false;
    });
    if (panel != 'route' || editingEndpoint) return;
    _reveal(mapReady && map.camera.nonRotatedSize.y < 400 ? .31 : .51);
    _fit(
      result?.stops.map((s) => s.point).toList() ??
          [origin!.point, destination!.point],
    );
  }

  void _fromSheet(BuildContext ctx, TransitStop stop, String target) {
    Navigator.pop(ctx);
    _changePanel('route');
    setState(() {
      routeTarget = target;
    });
    unawaited(_pickStop(stop));
  }

  Future<int> _importTimetable(String json) async {
    final rows = parseTimetable(json);
    final graph = network!;
    for (final row in rows) {
      final stop = graph.stops[row.stop];
      final line = graph.services[row.service];
      if (stop == null ||
          line == null ||
          line.mode == 'metro' ||
          !stop.lines.contains(row.service) ||
          (row.direction != 'unknown' &&
              !graph.directionsAt(row.stop, line).contains(row.direction))) {
        throw const FormatException(
          'شناسهٔ ایستگاه، خط یا جهت در دادهٔ فعلی معتبر نیست.',
        );
      }
    }
    return timetable.importRows(rows);
  }

  Future<void> _stationDetails(TransitStop stop) async {
    if (stop.mode == 'pin') {
      _pointMenu(stop);
      return;
    }
    final nearby = network?.nearby(stop, radius: 400).take(6).toList() ?? [];
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TransitGlyph(
                      _modeIcon(stop.mode),
                      _modeColor(stop.mode),
                      round: stop.mode == 'metro',
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        stop.name,
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'ایستگاه ' +
                      _modeName(stop.mode) +
                      ' · ' +
                      persianDigits(stop.code),
                ),
                if (stop.mode == 'metro' &&
                    !(network!.edges[stop.id]?.any(
                          (e) => e.service.startsWith('metro:'),
                        ) ??
                        false))
                  const Text(
                    'اتصال ریلی این ایستگاه در دادهٔ آفلاین ثبت نشده است.',
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _fromSheet(ctx, stop, 'destination'),
                      icon: const Icon(Icons.directions_rounded),
                      label: const Text('به اینجا'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => _fromSheet(ctx, stop, 'origin'),
                      icon: const Icon(Icons.trip_origin),
                      label: const Text('از اینجا'),
                    ),
                    IconButton(
                      tooltip: saved.contains(stop.id)
                          ? 'حذف از ذخیره‌شده‌ها'
                          : 'ذخیرهٔ ایستگاه',
                      icon: Icon(
                        saved.contains(stop.id)
                            ? Icons.bookmark
                            : Icons.bookmark_outline,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        unawaited(_bookmark(stop));
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text('خطوط عبوری', style: Theme.of(ctx).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (stop.lines.isEmpty)
                  const Text('اطلاعات خط عبوری برای این ایستگاه موجود نیست.'),
                if (stop.lines.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: stop.lines.map((line) {
                      final svc = network?.services[line];
                      return ActionChip(
                        avatar: Icon(
                          _modeIcon(svc?.mode ?? stop.mode),
                          color: svc == null ? null : _lineColor(svc),
                          size: 18,
                        ),
                        label: Text(persianDigits(svc?.label ?? line)),
                        onPressed: svc == null
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                final dir =
                                    network!
                                        .paths(svc.id)
                                        .any((path) => path.contains(stop.id))
                                    ? 'outbound'
                                    : network!
                                          .paths(svc.id, 'inbound')
                                          .any((path) => path.contains(stop.id))
                                    ? 'inbound'
                                    : null;
                                _chooseLine(svc, selectedDirection: dir);
                              },
                      );
                    }).toList(),
                  ),
                if (stop.mode == 'metro') _access(stop),
                if (stop.mode != 'metro') ...[
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.schedule_outlined),
                    label: const Text('برنامهٔ حرکت اتوبوس'),
                    onPressed: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            BusSchedulePage(stop: stop, network: network!),
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.edit_calendar_outlined),
                    label: const Text('زمان‌های شخصی و ورود دستی'),
                    onPressed: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) => TimetablePage(
                          store: timetable,
                          stop: stop,
                          directions: {
                            for (final svc
                                in stop.lines
                                    .map((id) => network!.services[id])
                                    .whereType<TransitService>())
                              if (svc.routeId != null)
                                svc.routeId!: network!.directionsAt(
                                  stop.id,
                                  svc,
                                ),
                          },
                          lines: stop.lines
                              .map((line) => network!.services[line])
                              .whereType<TransitService>()
                              .toList(),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Text(
                  'ایستگاه‌های نزدیک',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (nearby.isEmpty)
                  const Text('در شعاع ۴۰۰ متری ایستگاه دیگری ثبت نشده است.'),
                ...nearby.map((near) {
                  final meters = distance
                      .as(LengthUnit.Meter, stop.point, near.point)
                      .round();
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      _modeIcon(near.mode),
                      color: _modeColor(near.mode),
                    ),
                    title: Text(near.name),
                    subtitle: Text(
                      _modeName(near.mode) +
                          ' · ' +
                          persianDigits(meters) +
                          ' متر هوایی',
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      if (panel == 'route') {
                        _stationDetails(near);
                      } else {
                        if (selectedService != null &&
                            !selectedIds.contains(near.id))
                          _clearLine();
                        _pickStop(near);
                      }
                    },
                  );
                }),
                const SizedBox(height: 8),
                Text(
                  'فاصله‌ها هوایی و تقریبی هستند. وضعیت بهره‌برداری و مسیر '
                  'واقعی پیاده‌روی تأیید نشده‌اند.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _stationTile(TransitStop stop) {
    if (stop.mode == 'pin')
      return ListTile(
        leading: const Icon(Icons.place_outlined),
        title: Text(stop.name),
        subtitle: Text(
          'نشانی · ${stop.point.latitude}, ${stop.point.longitude}',
        ),
        onTap: () => _pickStop(stop),
        onLongPress: () => _pointMenu(stop),
      );
    final color = _modeColor(stop.mode);
    final point = myLocation;
    final meterLabel = point == null
        ? ''
        : ' · ${persianDigits(distance.as(LengthUnit.Meter, point, stop.point).round())} متر هوایی';
    return ListTile(
      minVerticalPadding: 10,
      leading: TransitGlyph(
        _modeIcon(stop.mode),
        color,
        round: stop.mode == 'metro',
      ),
      title: Text(
        stop.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _modeName(stop.mode) +
                (stop.mode == 'metro'
                    ? ''
                    : ' · کد ${persianDigits(stop.code)}') +
                meterLabel,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (stop.lines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  for (final code in stop.lines.take(4))
                    if (network!.services[code] case final svc?)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          color: _lineColor(svc),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 1,
                          ),
                          child: Text(
                            persianDigits(svc.code),
                            semanticsLabel: svc.label,
                            style: TextStyle(
                              color: readableInk(_lineColor(svc)),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  if (stop.lines.length > 4)
                    Text(
                      persianDigits('+${stop.lines.length - 4}'),
                      textDirection: TextDirection.ltr,
                    ),
                ],
              ),
            ),
        ],
      ),
      trailing: Icon(
        panel == 'route'
            ? Icons.add_circle_outline
            : saved.contains(stop.id)
            ? Icons.bookmark
            : Icons.chevron_right,
        textDirection: TextDirection.rtl,
      ),
      onTap: () => _pickStop(stop),
    );
  }

  Widget _serviceTile(TransitService service) {
    final paths = network!.paths(service.id);
    final summary = paths.isEmpty
        ? 'ترتیب توقف‌ها در دسترس نیست'
        : paths.length == 1
        ? '${paths.first.first == paths.first.last ? 'مسیر حلقه‌ای از ' : ''}${network!.stops[paths.first.first]!.name} تا ${network!.stops[paths.first.last]!.name}'
        : '${persianDigits(paths.length)} بخش · مشاهدهٔ ترتیب ایستگاه‌ها';
    return ListTile(
      leading: LineBadge(service, _lineColor(service)),
      title: Text(
        service.label,
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      subtitle: Text(summary, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
      onTap: () => _chooseLine(service),
    );
  }

  List<Widget> _lineDetails(TransitService line) {
    final dirs = network!.directions[line.routeId] ?? const <String>{};
    final color = _lineColor(line);
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: LineBadge(line, color),
        title: Text(
          line.label,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '${persianDigits(selectedIds.length)} ایستگاه · مسیر شماتیک',
        ),
        trailing: IconButton(
          onPressed: _clearLine,
          tooltip: 'بازگشت به خطوط',
          icon: const Icon(Icons.close),
        ),
      ),
      if (dirs.length > 1)
        Wrap(
          spacing: 8,
          children: [
            for (final dir in ['outbound', 'inbound'])
              if (dirs.contains(dir))
                ChoiceChip(
                  label: Text(timetableDirection(dir)),
                  selected: direction == dir,
                  onSelected: (_) => _chooseLine(line, selectedDirection: dir),
                ),
          ],
        )
      else if (dirs.length == 1)
        Text('جهت ثبت‌شده · ${timetableDirection(direction)}'),
      if (selectedPaths.isEmpty) const Text('توقف‌های این خط ثبت نشده‌اند.'),
      for (final (i, path) in selectedPaths.indexed) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            '${selectedPaths.length > 1 ? 'بخش ${persianDigits(i + 1)} · ' : ''}${path.first.name} تا ${path.last.name}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        if (line.mode != 'metro' && path.isNotEmpty)
          TextButton.icon(
            icon: const Icon(Icons.schedule_rounded),
            label: const Text('ساعت حرکت از مبدأ'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BusSchedulePage(
                  stop: path.first,
                  network: network!,
                  line: line,
                  direction: direction,
                ),
              ),
            ),
          ),
        StopSequence(stops: path, color: color, onTap: _pickStop),
      ],
    ];
  }

  Widget _routeSummary(TransitPlan route) => TripSteps(
    plan: route,
    services: network!.services,
    colorFor: _modeColor,
    lineColor: _lineColor,
    onFocus: (leg) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => followingLocation = false);
      _reveal(.32);
      _fit(
        leg.geometry.isEmpty
            ? leg.stops.map((s) => s.point).toList()
            : leg.geometry,
      );
    },
  );

  List<Marker> _markers(
    TransitNetwork graph,
    Iterable<_MapFeature> rail,
    Iterable<TransitStop> local,
  ) {
    if (!mapReady || mapBounds == null) return [];
    final groups = <(int, int), List<(TransitStop, Color)>>{};
    final plotted = <String>{};
    final camera = map.camera;
    var serial = 0;
    void add(TransitStop stop, Color color) {
      if (!plotted.add(stop.id)) return;
      final pixel = camera.project(stop.point, mapZoom);
      final key = selectedStop?.id == stop.id
          ? (-1, serial++)
          : (
              (pixel.x /
                      (mapZoom < 12
                          ? 60
                          : mapZoom < 16
                          ? 40
                          : 26))
                  .floor(),
              (pixel.y /
                      (mapZoom < 12
                          ? 60
                          : mapZoom < 16
                          ? 40
                          : 26))
                  .floor(),
            );
      (groups[key] ??= []).add((stop, color));
    }

    if (selectedService == null)
      for (final f in rail) {
        final stop =
            graph.stops[(f.mode == 'metro' ? 'metro:' : 'bus:') + f.id];
        if (stop != null) add(stop, _featureColor(f));
      }
    if (selectedService == null)
      for (final stop in local) {
        add(stop, _modeColor('bus'));
      }
    if (selectedService != null && _mapMode(selectedService!.mode)) {
      for (final id in selectedIds) {
        final stop = graph.stops[id]!;
        if (mapBounds!.contains(stop.point))
          add(stop, _lineColor(selectedService!));
      }
    }
    if (selectedService == null &&
        selectedStop != null &&
        _mapMode(selectedStop!.mode) &&
        selectedStop!.mode == 'bus' &&
        mapZoom < 13)
      add(selectedStop!, _modeColor('bus'));
    final scheme = Theme.of(context).colorScheme;
    return groups.values.map((items) {
      final (stop, color) = items.first;
      final grouped = items.length > 1;
      final selected = selectedStop?.id == stop.id;
      final label = grouped
          ? '${persianDigits(items.length)} ایستگاه، بزرگ‌نمایی'
          : '${_modeName(stop.mode)} ${stop.name}';
      return Marker(
        point: stop.point,
        width: 42,
        height: 42,
        child: Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (!grouped) {
                _pickStop(stop);
                return;
              }
              if (mapZoom >= 16) {
                showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  builder: (ctx) => SafeArea(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final (item, _) in items)
                          ListTile(
                            leading: Icon(_modeIcon(item.mode)),
                            title: Text(item.name),
                            subtitle: Text(
                              '${_modeName(item.mode)} · ${persianDigits(item.code)}',
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              _pickStop(item);
                            },
                          ),
                      ],
                    ),
                  ),
                );
                return;
              }
              setState(() => followingLocation = false);
              _reveal(.28);
              final h = map.camera.nonRotatedSize.y;
              map.move(stop.point, mapZoom + 2, offset: Offset(0, -h * .14));
            },
            child: Center(
              child: Container(
                alignment: Alignment.center,
                width: selected
                    ? 36
                    : grouped
                    ? 30
                    : mapZoom < 13
                    ? 18
                    : 25,
                height: selected
                    ? 36
                    : grouped
                    ? 30
                    : mapZoom < 13
                    ? 18
                    : 25,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    grouped || stop.mode == 'metro' ? 22 : 8,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x26000000),
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ],
                  color: grouped
                      ? scheme.surface
                      : selected
                      ? color
                      : Colors.white,
                  border: Border.all(
                    color: grouped ? scheme.outlineVariant : color,
                    width: 1.6,
                  ),
                ),
                child: grouped
                    ? FittedBox(
                        child: Text(
                          persianDigits(items.length),
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      )
                    : Icon(
                        _modeIcon(stop.mode),
                        size: selected
                            ? 22
                            : mapZoom < 13
                            ? 12
                            : 17,
                        color: selected
                            ? readableInk(color)
                            : Color.lerp(color, Colors.black, .18),
                      ),
              ),
            ),
          ),
        ),
      );
    }).toList();
  }

  Widget _journey() => JourneyFields(
    origin: origin,
    destination: destination,
    active: origin != null && destination != null && !editingEndpoint
        ? ''
        : routeTarget,
    onPick: (kind) {
      _reveal(.86);
      setState(() {
        routeTarget = kind;
        query.clear();
        editingEndpoint = true;
        savedOnly = nearbyOnly = false;
        category = 'all';
      });
    },
    swap: origin == null || destination == null || planning
        ? null
        : () {
            FocusManager.instance.primaryFocus?.unfocus();
            setState(() {
              final temp = origin;
              origin = destination;
              destination = temp;
              editingEndpoint = false;
              query.clear();
              followingLocation = false;
            });
            _plan();
          },
    clear: () {
      requestPlan++;
      _reveal(.65);
      setState(() {
        guiding = false;
        choices = [];
        origin = destination = selectedStop = null;
        currentPlan = null;
        planning = planFailed = editingEndpoint = false;
        routeTarget = 'origin';
        query.clear();
        savedOnly = nearbyOnly = false;
        category = 'all';
      });
    },
  );

  Widget _bottomPanel(ScrollController scrolling) {
    resultsScroll = scrolling;
    final point = myLocation;
    final hasTrip =
        panel == 'route' &&
        origin != null &&
        destination != null &&
        !editingEndpoint;
    final showResults = selectedService == null && !hasTrip;
    final List<TransitStop> stationResults;
    if (panel == 'lines' || !showResults) {
      stationResults = [];
    } else if (nearbyOnly && point != null) {
      stationResults = network!
          .nearPoint(point, radius: 1500)
          .where((s) => category == 'all' || s.inMode(category))
          .toList();
    } else if (savedOnly) {
      stationResults = _matchingStops()
          .where((s) => saved.contains(s.id))
          .toList();
    } else {
      stationResults = _matchingStops();
    }
    final serviceResults = showResults && panel == 'lines'
        ? _matchingServices()
        : <TransitService>[];
    final activeSelection = query.text.isEmpty && !nearbyOnly && !savedOnly
        ? selectedStop
        : null;
    final total = panel == 'lines'
        ? serviceResults.length
        : stationResults.length;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            blurRadius: 24,
            color: Colors.black.withValues(alpha: 0.10),
          ),
        ],
      ),
      child: CustomScrollView(
        controller: scrolling,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            sliver: SliverList.list(
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(100),
                    ),
                  ),
                ),
                if (selectedService == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            panel == 'route'
                                ? 'برنامهٔ سفر'
                                : panel == 'lines'
                                ? 'خطوط تهران'
                                : savedOnly
                                ? 'ذخیره‌شده‌ها'
                                : nearbyOnly
                                ? 'اطراف من'
                                : 'ایستگاه‌ها',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (showResults && panel != 'route')
                          Text(
                            persianDigits('$total مورد'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        if (panel == 'route' && !hasTrip)
                          Flexible(
                            child: Text(
                              'برای انتخاب روی نقشه نگه دارید',
                              style: Theme.of(context).textTheme.bodySmall,
                              textAlign: TextAlign.end,
                            ),
                          ),
                      ],
                    ),
                  ),
                if (panel == 'route') ...[
                  const SizedBox(height: 10),
                  _journey(),
                  if (!hasTrip) _quickPlaces(),
                  if (hasTrip && currentPlan != null) _options(currentPlan!),
                  if (editingEndpoint && origin != null && destination != null)
                    TextButton(
                      onPressed: () => setState(() {
                        editingEndpoint = false;
                        query.clear();
                      }),
                      child: const Text('بازگشت به مسیر'),
                    ),
                  if (hasTrip)
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<TripPreference>(
                              isExpanded: true,
                              value: preference,
                              items: const [
                                DropdownMenuItem(
                                  value: TripPreference.balanced,
                                  child: Text('مسیر متعادل'),
                                ),
                                DropdownMenuItem(
                                  value: TripPreference.fewerTransfers,
                                  child: Text('تعویض کمتر'),
                                ),
                                DropdownMenuItem(
                                  value: TripPreference.lessWalking,
                                  child: Text('پیاده‌روی کمتر'),
                                ),
                              ],
                              onChanged: planning
                                  ? null
                                  : (value) {
                                      if (value != null &&
                                          value != preference) {
                                        preference = value;
                                        _plan();
                                      }
                                    },
                            ),
                          ),
                        ),
                        if (currentPlan != null)
                          IconButton(
                            tooltip: 'نمایش کل مسیر',
                            icon: const Icon(Icons.zoom_out_map),
                            onPressed: () {
                              setState(() => followingLocation = false);
                              _reveal(.3);
                              _fit(
                                currentPlan!.stops.map((s) => s.point).toList(),
                              );
                            },
                          ),
                      ],
                    ),
                ],
                if (selectedService != null) ..._lineDetails(selectedService!),
                if (!editingEndpoint && query.text.isEmpty) ...[
                  if (panel == 'route' && origin != null && destination != null)
                    planning
                        ? const LinearProgressIndicator()
                        : planFailed
                        ? const Text(
                            'محاسبهٔ مسیر ممکن نشد. ایستگاه مقصد را دوباره انتخاب کنید.',
                          )
                        : currentPlan == null
                        ? const Padding(
                            padding: EdgeInsets.all(14),
                            child: Text(
                              'بین این دو ایستگاه، مسیر متصل در داده فعلی پیدا نشد. '
                              'ایستگاه نزدیک دیگری را امتحان کنید. ممکن است دادهٔ مسیر ناقص باشد.',
                            ),
                          )
                        : _routeSummary(currentPlan!),
                ],
                if (showResults) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: query,
                    onTap: () => _reveal(.94),
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => setState(() {
                      resultLimit = 50;
                      nearbyOnly = false;
                      savedOnly = false;
                    }),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: Theme.of(context)
                          .colorScheme
                          .surfaceContainerLow,
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: panel == 'route'
                          ? (routeTarget == 'origin'
                                ? 'مبدأ، ایستگاه یا خیابان'
                                : 'مقصد، ایستگاه یا خیابان')
                          : panel == 'lines'
                          ? 'شمارهٔ خط یا نام پایانه'
                          : 'نام ایستگاه، شناسه یا شمارهٔ خط',
                      suffixIcon: query.text.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () => setState(() {
                                query.clear();
                                resultLimit = 50;
                              }),
                              icon: const Icon(Icons.close),
                            ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(17),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height:
                        MediaQuery.textScalerOf(context)
                            .scale(16)
                            .clamp(16, 48)
                            .toDouble() +
                        34.0,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        if (panel != 'lines') ...[
                          FilterChip(
                            label: const Text('نزدیک من'),
                            avatar: const Icon(
                              Icons.near_me_outlined,
                              size: 18,
                            ),
                            selected: nearbyOnly,
                            onSelected: (value) async {
                              if (value && !locationEnabled) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'مکان‌یابی را در تنظیمات برنامه روشن کنید.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              final active = panel;
                              if (value &&
                                  (myPosition == null ||
                                      DateTime.now()
                                              .difference(myPosition!.timestamp)
                                              .abs() >
                                          const Duration(minutes: 2))) {
                                await _locate();
                                if (!mounted ||
                                    myPosition == null ||
                                    DateTime.now()
                                            .difference(myPosition!.timestamp)
                                            .abs() >
                                        const Duration(minutes: 2))
                                  return;
                              }
                              if (!mounted ||
                                  active != panel ||
                                  (value && myLocation == null))
                                return;
                              _reveal(.72);
                              setState(() {
                                query.clear();
                                resultLimit = 50;
                                nearbyOnly = value;
                                savedOnly = false;
                              });
                            },
                          ),
                          const SizedBox(width: 6),
                          FilterChip(
                            label: const Text('ذخیره‌شده'),
                            avatar: const Icon(
                              Icons.bookmark_outline,
                              size: 18,
                            ),
                            selected: savedOnly,
                            onSelected: (value) {
                              _reveal(.72);
                              setState(() {
                                query.clear();
                                resultLimit = 50;
                                savedOnly = value;
                                nearbyOnly = false;
                              });
                            },
                          ),
                          const VerticalDivider(indent: 12, endIndent: 12),
                        ],
                        for (final pair in const [
                          ('all', 'همه'),
                          ('metro', 'مترو'),
                          ('brt', 'تندرو'),
                          ('bus', 'اتوبوس'),
                        ]) ...[
                          ChoiceChip(
                            avatar: pair.$1 == 'all'
                                ? null
                                : Icon(
                                    _modeIcon(pair.$1),
                                    size: 17,
                                    color: _modeColor(pair.$1),
                                  ),
                            label: Text(pair.$2),
                            selected: category == pair.$1,
                            onSelected: (_) => setState(() {
                              category = pair.$1;
                              resultLimit = 50;
                            }),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (panel != 'route' && activeSelection != null) ...[
                    const SizedBox(height: 5),
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(activeSelection.name),
                      subtitle: Text(
                        _modeName(activeSelection.mode) + ' · اطلاعات ایستگاه',
                      ),
                      trailing: TextButton(
                        onPressed: () => _stationDetails(activeSelection),
                        child: const Text('جزئیات'),
                      ),
                    ),
                  ],
                  if (total == 0)
                    ListTile(
                      title: Text(
                        nearbyOnly
                            ? 'تا شعاع ۱٬۵۰۰ متر ایستگاهی با این فیلتر پیدا نشد.'
                            : savedOnly
                            ? 'از جزئیات ایستگاه، نشان ذخیره را بزنید یا فیلتر را تغییر دهید.'
                            : 'نتیجه‌ای پیدا نشد.',
                      ),
                    ),
                  if (nearbyOnly && total > 0)
                    const Text('تا شعاع ۱٬۵۰۰ متر · به ترتیب فاصلهٔ هوایی'),
                ],
              ],
            ),
          ),
          if (showResults && panel == 'lines')
            SliverList.builder(
              itemCount: serviceResults.length > resultLimit
                  ? resultLimit
                  : serviceResults.length,
              itemBuilder: (_, index) => _serviceTile(serviceResults[index]),
            ),
          if (showResults && panel != 'lines')
            SliverList.builder(
              itemCount: stationResults.length > resultLimit
                  ? resultLimit
                  : stationResults.length,
              itemBuilder: (context, index) =>
                  _stationTile(stationResults[index]),
            ),
          if (total > resultLimit)
            SliverToBoxAdapter(
              child: TextButton(
                onPressed: () => setState(() => resultLimit += 50),
                child: Text(
                  'نتایج بیشتر · ${persianDigits(total - resultLimit)} مورد دیگر',
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final graph = network;
    if (graph == null) {
      return Scaffold(
        body: Center(
          child: error == null
              ? const SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RahaMark(size: 86),
                      SizedBox(height: 18),
                      Text(
                        'رها تهران',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 20),
                      SizedBox(width: 124, child: LinearProgressIndicator()),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(error!),
                      TextButton(
                        onPressed: () {
                          setState(() => error = null);
                          _load();
                        },
                        child: const Text('تلاش دوباره'),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }

    final trip = panel == 'route' && !editingEndpoint ? currentPlan : null;
    final linesOnMap = showLines && selectedService == null && trip == null
        ? routes.where((f) => _mapMode(f.mode))
        : <_MapFeature>[];
    final bounds = mapBounds;
    final stationFeatures = stations.where(
      (f) =>
          _mapMode(f.mode) && bounds != null && bounds.contains(f.points.first),
    );
    final busStops = bus && mapZoom >= 13 && bounds != null
        ? graph
              .inBounds(bounds.south, bounds.west, bounds.north, bounds.east)
              .where(
                (stop) => stop.inMode('bus') && (!brt || stop.mode != 'brt'),
              )
        : const <TransitStop>[];
    final useOffline = offlineMap.installed && offlineMap.preferOffline;
    final center = mapCenter;
    final outsideOffline =
        useOffline &&
        center != null &&
        (center.latitude < offlineMap.bounds.$2 ||
            center.latitude > offlineMap.bounds.$4 ||
            center.longitude < offlineMap.bounds.$1 ||
            center.longitude > offlineMap.bounds.$3);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : TransitDock(active: panel, select: _changePanel),
        body: SafeArea(
          child: Stack(
            children: [
              FlutterMap(
                mapController: map,
                options: MapOptions(
                  initialCenter: const LatLng(35.6892, 51.3890),
                  initialZoom: 12,
                  minZoom: 8,
                  maxZoom: 19,
                  onLongPress: (_, p) => _pointMenu(_pin(p)),
                  onTap: (_, point) {
                    FocusManager.instance.primaryFocus?.unfocus();
                    _reveal(sheetExtent > .28 ? .18 : .42);
                  },
                  onMapReady: () {
                    mapReady = true;
                    // flutter_map attaches its listeners after onMapReady.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      if (centerOnMapReady) {
                        centerOnMapReady = false;
                        _centerOnLocation();
                      }
                      _mapMoved(map.camera, false);
                    });
                    WidgetsBinding.instance.ensureVisualUpdate();
                  },
                  onPositionChanged: _mapMoved,
                ),
                children: [
                  ColorFiltered(
                    colorFilter: Theme.of(context).brightness == Brightness.dark
                        ? const ColorFilter.matrix([
                            -0.53,
                            -0.15,
                            -0.07,
                            0,
                            224,
                            -0.10,
                            -0.56,
                            -0.08,
                            0,
                            233,
                            -0.07,
                            -0.16,
                            -0.49,
                            0,
                            239,
                            0,
                            0,
                            0,
                            1,
                            0,
                          ])
                        : const ColorFilter.matrix([
                            .7,
                            .21,
                            .04,
                            0,
                            12,
                            .08,
                            .84,
                            .03,
                            0,
                            12,
                            .08,
                            .23,
                            .64,
                            0,
                            12,
                            0,
                            0,
                            0,
                            1,
                            0,
                          ]),
                    child: useOffline
                        ? _OfflineTiles(
                            key: ValueKey(offlineMap.installedFile!.path),
                            offlineMap: offlineMap,
                          )
                        : const _OnlineTiles(),
                  ),
                  PolylineLayer(
                    polylines: [
                      for (final f in linesOnMap)
                        Polyline(
                          points: f.points,
                          color: _featureColor(f).withValues(alpha: .72),
                          strokeWidth: 3,
                        ),
                      if (selectedService != null &&
                          _mapMode(selectedService!.mode))
                        for (final path in selectedPaths)
                          if (path.length > 1)
                            Polyline(
                              points: path.map((s) => s.point).toList(),
                              color: _lineColor(selectedService!),
                              strokeWidth: 5,
                              borderStrokeWidth: 1.5,
                              borderColor: Colors.white,
                            ),
                      if (trip != null)
                        for (final leg in trip.legs)
                          Polyline(
                            points: leg.geometry.isNotEmpty
                                ? leg.geometry
                                : leg.stops.map((s) => s.point).toList(),
                            color: leg.service == 'walk'
                                ? widget.colors.forPart('route')
                                : _lineColor(graph.services[leg.service]!),
                            strokeWidth: leg.service == 'walk' ? 4 : 6,
                            borderStrokeWidth: 1.6,
                            borderColor: Colors.white,
                            pattern:
                                leg.service == 'walk' ||
                                    (leg.hasGap &&
                                        !leg.service.startsWith('metro:'))
                                ? const StrokePattern.dotted()
                                : const StrokePattern.solid(),
                          ),
                    ],
                  ),
                  if (locationEnabled &&
                      myLocation != null &&
                      myPosition!.accuracy.isFinite &&
                      myPosition!.accuracy > 0)
                    CircleLayer(
                      circles: [
                        CircleMarker(
                          point: myLocation!,
                          radius: myPosition!.accuracy,
                          useRadiusInMeter: true,
                          color: const Color(0x30007cda),
                          borderColor: const Color(0x70007cda),
                          borderStrokeWidth: 1,
                        ),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      if (trip == null)
                        ..._markers(graph, stationFeatures, busStops)
                      else
                        for (final stop
                            in trip.legs.skip(1).map((l) => l.stops.first))
                          Marker(
                            point: stop.point,
                            width: 36,
                            height: 36,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              tooltip: stop.name,
                              onPressed: () => _stationDetails(stop),
                              icon: const DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.change_circle_rounded,
                                  color: Color(0xff172f43),
                                  size: 24,
                                ),
                              ),
                            ),
                          ),

                      if (panel == 'route' && origin != null)
                        Marker(
                          point: origin!.point,
                          width: 38,
                          height: 38,
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            tooltip: 'مبدأ · ${origin!.name}',
                            onPressed: () => _stationDetails(origin!),
                            icon: const Icon(
                              Icons.trip_origin,
                              size: 30,
                              color: Color(0xff145acc),
                            ),
                          ),
                        ),
                      if (panel == 'route' && destination != null)
                        Marker(
                          point: destination!.point,
                          width: 38,
                          height: 38,
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            tooltip: 'مقصد · ${destination!.name}',
                            onPressed: () => _stationDetails(destination!),
                            icon: const Icon(
                              Icons.location_on,
                              size: 32,
                              color: Color(0xffd53b6b),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (locationEnabled && myLocation != null)
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: myLocation!,
                          width: 20,
                          height: 20,
                          child: IgnorePointer(
                            child: Semantics(
                              label: 'موقعیت من',
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xff007cda),
                                  border: Border.fromBorderSide(
                                    BorderSide(color: Colors.white, width: 2.5),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              Positioned(
                top: 12,
                left: 12,
                right: 12,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 236),
                        child: Material(
                          color: Theme.of(context).colorScheme.surface,
                          elevation: 2,
                          shadowColor: Colors.black38,
                          borderRadius: BorderRadius.circular(18),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(width: 6),
                              const RahaMark(size: 37),
                              const SizedBox(width: 9),
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'رها تهران',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                      ),
                                    ),
                                    Text(
                                      useOffline
                                          ? 'نقشهٔ آفلاین'
                                          : 'نقشهٔ آنلاین',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'تنظیمات و نقشهٔ آفلاین',
                                onPressed: () async {
                                  showingSettings = true;
                                  locationSession++;
                                  centerOnMapReady = false;
                                  setState(() => locating = false);
                                  await _stopLocationStream();
                                  if (!context.mounted) return;
                                  await Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => RahaSettingsPage(
                                        offlineMap: offlineMap,
                                        colors: widget.colors,
                                        themeMode: widget.themeMode,
                                        onThemeChanged:
                                            widget.onThemeModeChanged,
                                        importTimetable: _importTimetable,
                                      ),
                                    ),
                                  );
                                  if (!mounted) return;
                                  showingSettings = false;
                                  await _loadLocationPreferences(
                                    initial: false,
                                  );
                                },

                                icon: const Icon(
                                  Icons.settings_outlined,
                                  size: 21,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Material(
                      color: Theme.of(context).colorScheme.surface,
                      elevation: 2,
                      shape: const CircleBorder(),
                      child: (trip != null || selectedService != null)
                          ? IconButton(
                              tooltip: 'نمایش کل مسیر',
                              icon: const Icon(Icons.zoom_out_map_rounded),
                              onPressed: () {
                                setState(() => followingLocation = false);
                                _reveal(.28);
                                _fit(
                                  (trip?.stops ??
                                          selectedPaths
                                              .expand((path) => path)
                                              .toList())
                                      .map((s) => s.point)
                                      .toList(),
                                );
                              },
                            )
                          : PopupMenuButton<String>(
                              tooltip: 'لایه‌های نقشه',
                              icon: const Icon(Icons.layers_outlined),
                              onSelected: (key) => setState(() {
                                switch (key) {
                                  case 'metro':
                                    metro = !metro;
                                  case 'brt':
                                    brt = !brt;
                                  case 'bus':
                                    bus = !bus;
                                  case 'lines':
                                    showLines = !showLines;
                                }
                              }),
                              itemBuilder: (_) => [
                                CheckedPopupMenuItem(
                                  value: 'metro',
                                  checked: metro,
                                  child: const Text('مترو'),
                                ),
                                CheckedPopupMenuItem(
                                  value: 'brt',
                                  checked: brt,
                                  child: const Text('تندرو'),
                                ),
                                CheckedPopupMenuItem(
                                  value: 'bus',
                                  checked: bus,
                                  child: const Text('اتوبوس'),
                                ),
                                CheckedPopupMenuItem(
                                  value: 'lines',
                                  checked: showLines,
                                  child: const Text('خطوط مترو و تندرو'),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 78,
                left: 12,
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  elevation: 2,
                  borderRadius: BorderRadius.circular(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: locating
                            ? 'در حال دریافت موقعیت…'
                            : 'موقعیت من',
                        onPressed: !locating ? _locate : null,
                        icon: locating
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.my_location_rounded),
                      ),
                      const SizedBox(width: 24, child: Divider(height: 1)),
                      IconButton(
                        tooltip:
                            followingLocation && locationSubscription != null
                            ? 'توقف دنبال‌کردن موقعیت'
                            : 'دنبال‌کردن موقعیت',
                        onPressed: locating ? null : _toggleFollowLocation,
                        icon: Icon(
                          followingLocation && locationSubscription != null
                              ? Icons.navigation_rounded
                              : Icons.navigation_outlined,
                          color:
                              followingLocation && locationSubscription != null
                              ? Theme.of(context).colorScheme.primary
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 79,
                right: 12,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface
                          .withValues(alpha: .91),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      child: Text(
                        '© OpenStreetMap contributors',
                        textDirection: TextDirection.ltr,
                        style: TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                ),
              ),
              if (outsideOffline)
                const Positioned(
                  top: 102,
                  right: 12,
                  child: Chip(label: Text('خارج از نقشهٔ آفلاین')),
                ),
              NotificationListener<DraggableScrollableNotification>(
                onNotification: (notification) {
                  sheetExtent = notification.extent;
                  return false;
                },
                child: DraggableScrollableSheet(
                  controller: sheet,
                  initialChildSize: .42,
                  minChildSize: .18,
                  maxChildSize: .94,
                  snap: true,
                  snapSizes: const [.42, .7],
                  builder: (context, scrollController) =>
                      _bottomPanel(scrollController),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    sheet.dispose();
    WidgetsBinding.instance.removeObserver(this);
    moveDelay?.cancel();
    unawaited(_stopLocationStream());
    unawaited(timetable.dispose());
    query.dispose();
    map.dispose();
    offlineMap.removeListener(_packChanged);
    offlineMap.dispose();
    widget.colors.removeListener(_mapChanged);
    db?.close();
    super.dispose();
  }
}

class _OfflineTiles extends StatefulWidget {
  final OfflineMapController offlineMap;
  const _OfflineTiles({super.key, required this.offlineMap});

  @override
  State<_OfflineTiles> createState() => _OfflineTilesState();
}

class _OfflineTilesState extends State<_OfflineTiles> {
  late final provider = widget.offlineMap.openProvider();
  @override
  Widget build(BuildContext context) => TileLayer(
    tileProvider: provider,
    minNativeZoom: widget.offlineMap.minZoom,
    maxNativeZoom: widget.offlineMap.maxZoom,
  );
}

class _OnlineTiles extends StatelessWidget {
  const _OnlineTiles();

  @override
  Widget build(BuildContext context) => TileLayer(
    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    userAgentPackageName: 'org.tehrantransit.tehran_transit',
  );
}
