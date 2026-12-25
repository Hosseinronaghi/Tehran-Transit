import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'timetable.dart';

const scheduleEndpoint =
    'https://application2.irantracking.com/modsapi/api/PublicTransport/BusStationStaticTimeTable';
const dayTypes = ['عادی', 'پنجشنبه', 'تعطیل'];
DateTime tehranClock(DateTime value) =>
    value.toUtc().add(const Duration(minutes: 210));
int standardDay(DateTime local) => switch (local.weekday) {
  4 => 1,
  5 => 2,
  _ => 0,
};

class BusQuery {
  final int station, line;
  final String direction;
  BusQuery(this.station, this.line, this.direction) {
    if (station <= 0 ||
        line <= 0 ||
        !['outbound', 'inbound'].contains(direction))
      throw const FormatException('invalid route');
  }
  String get key => '${station}_${line}_${direction == 'outbound' ? 'R' : 'B'}';
  Map<String, Object> get request => {
    'StationCode': station,
    'Route': {
      'RouteCode': line,
      'Direction': direction == 'outbound' ? 'R' : 'B',
    },
  };
}

class BusSchedule {
  final int expires, received, serverDay;
  final List<List<int>> groups;
  BusSchedule._(this.expires, this.received, this.serverDay, this.groups);
  factory BusSchedule.parse(Object? raw) {
    if (raw is! List ||
        raw.length != 6 ||
        raw[0] is! int ||
        raw[1] is! int ||
        raw[2] is! int ||
        raw[0] <= raw[1] ||
        raw[1] <= 0 ||
        raw[2] < 0 ||
        raw[2] > 3)
      throw const FormatException();
    final groups = <List<int>>[];
    for (final part in raw.skip(3)) {
      if (part is! List ||
          part.length > 1440 ||
          part.any((v) => v is! int || v < 0 || v >= 1440))
        throw const FormatException();
      final slots = part.cast<int>().toSet().toList();
      final wraps = slots.isNotEmpty && slots.first >= 1080 && slots.last < 720;
      int order(int minute) => wraps && minute < 720 ? minute + 1440 : minute;
      slots.sort((a, b) => order(a).compareTo(order(b)));
      groups.add(slots);
    }
    if (groups.every((g) => g.isEmpty)) throw const FormatException('empty');
    return BusSchedule._(raw[0], raw[1], raw[2], groups);
  }
  factory BusSchedule.fromService(Object? response, DateTime instant) {
    if (response is! Map) throw const FormatException();
    List<int> times(String field) {
      final list = response[field];
      if (list is! List || list.length > 2000) throw const FormatException();
      return list
          .map<int>((item) {
            if (item is! Map || item['StaticTime'] is! String)
              throw const FormatException();
            return timetableMinute(item['StaticTime']) ??
                (throw const FormatException());
          })
          .toSet()
          .toList();
    }

    return BusSchedule.parse([
      response['ValidUntil'],
      instant.millisecondsSinceEpoch,
      response['CurrentDayType'] ?? 0,
      times('Normal'),
      times('HalfHoliday'),
      times('Holiday'),
    ]);
  }
  List<Object> get encoded => [expires, received, serverDay, ...groups];
  bool stale(DateTime instant) => instant.millisecondsSinceEpoch >= expires;
  bool hasDayFor(DateTime instant) {
    final a = tehranClock(instant),
        b = tehranClock(DateTime.fromMillisecondsSinceEpoch(received));
    return serverDay > 0 &&
        !stale(instant) &&
        a.year == b.year &&
        a.month == b.month &&
        a.day == b.day;
  }

  bool night(int day) =>
      groups[day].isNotEmpty && groups[day].first > groups[day].last;
  int _type(DateTime instant) =>
      hasDayFor(instant) ? serverDay - 1 : standardDay(tehranClock(instant));
  bool previousNight(DateTime instant) {
    final last = _type(instant.subtract(const Duration(days: 1)));
    final now = tehranClock(instant);
    return night(last) && now.hour * 60 + now.minute <= groups[last].last;
  }

  int dayFor(DateTime instant) => _type(
    previousNight(instant)
        ? instant.subtract(const Duration(days: 1))
        : instant,
  );
  int? next(int day, DateTime instant) {
    if (stale(instant) || day != dayFor(instant)) return null;
    final now = tehranClock(instant);
    final minute =
        now.hour * 60 + now.minute + (previousNight(instant) ? 1440 : 0);
    return groups[day]
        .where((t) => (night(day) && t < 720 ? t + 1440 : t) >= minute)
        .firstOrNull;
  }
}

Map<String, dynamic> _decodeIndex(String json) =>
    jsonDecode(json) as Map<String, dynamic>;

class BusSchedules {
  static Future<Map<String, dynamic>>? _index;
  static Future<Map<String, dynamic>> _load() async => compute(
    _decodeIndex,
    await rootBundle.loadString('assets/data/bus_schedule.json'),
  );
  static Future<File> _file(BusQuery q) async => File(
    '${(await getApplicationSupportDirectory()).path}/bus_${q.key}.json',
  );
  static Future<BusSchedule?> read(BusQuery q) async {
    BusSchedule? local;
    try {
      final f = await _file(q);
      if (await f.exists())
        local = BusSchedule.parse(jsonDecode(await f.readAsString()));
    } catch (_) {
      /* Try the bundled copy. */
    }
    try {
      final value = (await (_index ??= _load()))[q.key];
      if (value != null) {
        final seed = BusSchedule.parse(value);
        if (local == null || seed.received > local.received) return seed;
      }
    } catch (_) {
      _index = null;
    }
    return local;
  }

  static Future<BusSchedule> refresh(BusQuery q) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    Future<BusSchedule> fetch() async {
      final req = await client.postUrl(Uri.parse(scheduleEndpoint));
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(q.request)));
      final response = await req.close();
      if (response.statusCode != 200) throw const HttpException('schedule');
      final bytes = BytesBuilder(copy: false);
      await for (final part in response) {
        if (bytes.length + part.length > 256 * 1024)
          throw const FormatException();
        bytes.add(part);
      }
      return BusSchedule.fromService(
        jsonDecode(utf8.decode(bytes.takeBytes())),
        DateTime.now(),
      );
    }

    try {
      final result = await fetch().timeout(const Duration(seconds: 18));
      final file = await _file(q);
      final temp = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      try {
        await temp.writeAsString(jsonEncode(result.encoded), flush: true);
        await temp.rename(file.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
      return result;
    } finally {
      client.close(force: true);
    }
  }
}
