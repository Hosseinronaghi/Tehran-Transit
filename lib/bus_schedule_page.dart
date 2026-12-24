import 'dart:async';

import 'package:flutter/material.dart';

import 'bus_schedule.dart';
import 'persian_digits.dart';
import 'timetable.dart';
import 'route_engine.dart';

class BusSchedulePage extends StatefulWidget {
  final TransitStop stop;
  final TransitNetwork network;
  final TransitService? line;
  final String? direction;
  const BusSchedulePage({
    super.key,
    required this.stop,
    required this.network,
    this.line,
    this.direction,
  });
  @override
  State<BusSchedulePage> createState() => _ScheduleState();
}

class _ScheduleState extends State<BusSchedulePage> {
  final choices = <(BusQuery, String)>[];
  final origins = <(TransitStop, TransitService)>[];
  int index = 0, request = 0;
  int? selected;
  BusSchedule? schedule;
  bool loading = true;
  String? error;
  late final Timer clock;
  @override
  void initState() {
    super.initState();
    final station = widget.stop;
    for (final id in station.lines) {
      final svc = widget.network.services[id];
      if (svc == null || svc.mode == 'metro' || svc.routeId == null) continue;
      for (final dir in widget.network.directionsAt(station.id, svc)) {
        final path = widget.network
            .paths(id, dir)
            .firstWhere((p) => p.contains(station.id));
        final end = widget.network.stops[path.last]!.name;
        final label = '${svc.label} · ${timetableDirection(dir)} · به $end';
        if (svc.id == widget.line?.id && dir == widget.direction)
          index = choices.length;
        origins.add((widget.network.stops[path.first]!, svc));
        choices.add((
          BusQuery(int.parse(station.code), int.parse(svc.code), dir),
          label,
        ));
      }
    }
    clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    if (choices.isNotEmpty) _load();
  }

  @override
  void dispose() {
    clock.cancel();
    super.dispose();
  }

  Future<void> _load({bool online = false}) async {
    final serial = ++request;
    final q = choices[index].$1;
    setState(() {
      loading = true;
      error = null;
      if (!online) {
        schedule = null;
        selected = null;
      }
    });
    try {
      final result = online
          ? await BusSchedules.refresh(q)
          : await BusSchedules.read(q);
      if (!mounted || serial != request) return;
      setState(() {
        schedule = result;
        loading = false;
      });
    } catch (e) {
      if (!mounted || serial != request) return;
      setState(() {
        loading = false;
        error = e is FormatException
            ? 'برنامهٔ معتبری برای این جهت دریافت نشد.'
            : 'دریافت یا ذخیره ممکن نشد. اتصال و فضای دستگاه را بررسی کنید.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), data = schedule;
    final day = selected ?? data?.dayFor(now) ?? standardDay(tehranClock(now));
    final next = data?.next(day, now);
    final times = data?.groups[day] ?? const <int>[];
    final theme = Theme.of(context);
    String date(int t) {
      final d = tehranClock(DateTime.fromMillisecondsSinceEpoch(t));
      return persianDigits('${d.year}/${d.month}/${d.day}');
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.stop.name),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 14),
            child: Icon(
              Icons.departure_board,
              color: theme.colorScheme.primary,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: choices.isEmpty
            ? const Center(child: Text('خطی با جهت مشخص ثبت نشده است.'))
            : ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
                children: [
                  Text(
                    'برنامهٔ حرکت اتوبوس',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  DropdownButton<int>(
                    isExpanded: true,
                    value: index,
                    items: [
                      for (final (i, pair) in choices.indexed)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                            pair.$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null && v != index) {
                        index = v;
                        _load();
                      }
                    },
                  ),
                  if (loading) const LinearProgressIndicator(),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (data == null && !loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'برنامهٔ این ایستگاه و جهت روی گوشی موجود نیست. برای ذخیرهٔ آفلاین یک‌بار آن را دریافت کنید.',
                      ),
                    ),
                  if (choices.isNotEmpty &&
                      origins[index].$1.id != widget.stop.id &&
                      widget.line == null)
                    TextButton.icon(
                      icon: const Icon(Icons.departure_board),
                      label: Text(
                        'ساعت حرکت از مبدأ · ${origins[index].$1.name}',
                      ),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => BusSchedulePage(
                            network: widget.network,
                            stop: origins[index].$1,
                            line: origins[index].$2,
                            direction: choices[index].$1.direction,
                          ),
                        ),
                      ),
                    ),
                  if (data != null) ...[
                    Row(
                      children: [
                        for (var i = 0; i < 3; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                              ),
                              child: Material(
                                color: day == i
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.surface,
                                borderRadius: BorderRadius.circular(15),
                                child: Semantics(
                                  selected: day == i,
                                  button: true,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(15),
                                    onTap: () => setState(() => selected = i),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 12,
                                      ),
                                      child: Text(
                                        dayTypes[i],
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: day == i
                                              ? theme.colorScheme.onPrimary
                                              : theme.colorScheme.onSurface,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (data.stale(now))
                      Text(
                        'اعتبار این جدول گذشته است. پیش از سفر آن را به‌روز کنید.',
                        style: TextStyle(color: theme.colorScheme.error),
                      )
                    else if (next != null)
                      Card(
                        color: theme.colorScheme.primaryContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            'نوبت بعدی طبق جدول · ${timetableTime(next)}${data.night(day) && next < 720 && !data.previousNight(now) ? ' فردا' : ''}',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      )
                    else if (day == data.dayFor(now) && times.isNotEmpty)
                      const Text('برای امروز نوبت دیگری در جدول نیست.'),
                    const SizedBox(height: 6),
                    Text(
                      data.previousNight(now)
                          ? 'ادامهٔ سرویس شب گذشته · ${dayTypes[data.dayFor(now)]}'
                          : data.hasDayFor(now)
                          ? 'امروز طبق منبع · ${dayTypes[data.dayFor(now)]}'
                          : 'روز هفته بر اساس ساعت تهران است. در تعطیلات رسمی جدول تعطیل را انتخاب کنید.',
                    ),
                    const Text(
                      'ساعت‌ها برنامهٔ ایستگاه به وقت تهران هستند. زمان رسیدن زنده ممکن است متفاوت باشد.',
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'دریافت ${date(data.received)} · اعتبار تا ${date(data.expires)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: loading ? null : () => _load(online: true),
                    icon: const Icon(Icons.sync),
                    label: Text(
                      error != null
                          ? 'تلاش دوباره'
                          : data == null
                          ? 'دریافت و ذخیرهٔ ساعت‌ها'
                          : 'به‌روزرسانی ساعت‌ها',
                    ),
                  ),
                  Text(
                    'منبع IranTracking · با لمس دکمه، فقط کد ایستگاه، شمارهٔ خط و جهت درخواست می‌شود.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Divider(height: 28),
                  if (times.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        persianDigits(
                          '${times.length} نوبت · ${timetableTime(times.first)} تا ${timetableTime(times.last)}',
                        ),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  if (data != null && data.night(day))
                    const Text(
                      'سرویس شبانه · ساعت‌های پس از نیمه‌شب مربوط به صبح روز بعد هستند.',
                    ),
                  if (data != null && times.isEmpty)
                    const Text('در این جدول ساعتی ثبت نشده است.'),
                  Wrap(
                    spacing: 7,
                    runSpacing: 8,
                    children: [
                      for (final t in times)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            color: t == next
                                ? theme.colorScheme.primary
                                : theme.colorScheme.surfaceContainerHighest,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 8,
                            ),
                            child: Text(
                              timetableTime(t),
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                color: t == next
                                    ? theme.colorScheme.onPrimary
                                    : theme.colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}
