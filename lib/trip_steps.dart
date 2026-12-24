import 'package:flutter/material.dart';

import 'persian_digits.dart';
import 'route_engine.dart';
import 'timetable.dart';
import 'transit_controls.dart';

/// A leg is a single ride or a schematic walking transfer.
class TripSteps extends StatelessWidget {
  const TripSteps({
    super.key,
    required this.plan,
    required this.services,
    required this.onFocus,
    required this.colorFor,
    this.lineColor,
  });
  final TransitPlan plan;
  final Map<String, TransitService> services;
  final ValueChanged<TransitLeg> onFocus;
  final Color Function(String) colorFor;
  final Color Function(TransitService)? lineColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'مسیر پیشنهادی',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (i, step) in plan.legs.indexed) ...[
                  if (i > 0)
                    const Icon(
                      Icons.chevron_left_rounded,
                      size: 16,
                      textDirection: TextDirection.ltr,
                    ),
                  if (services[step.service] case final service?)
                    LineBadge(
                      service,
                      lineColor?.call(service) ?? colorFor(service.mode),
                    )
                  else
                    const Icon(
                      Icons.directions_walk_rounded,
                      semanticLabel: 'پیاده‌روی',
                    ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (plan.legs.any((l) => l.service != 'walk'))
                  Text(
                    plan.transfers == 0
                        ? 'بدون تعویض خط'
                        : '${persianDigits(plan.transfers)} تعویض خط',
                  ),
                if (plan.walkingMeters > 0)
                  Text(
                    'پیاده حدود ${persianDigits(plan.walkingMeters.round())} متر${plan.legs.where((l) => l.service == 'walk').every((l) => l.geometry.isEmpty) ? ' هوایی' : ''}',
                  ),
              ],
            ),
            const Divider(height: 24),
            for (final (index, leg) in plan.legs.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: _step(context, index, leg),
                  ),
                ),
              ),
            Text(
              'هندسهٔ خیابان‌ها تخمینی است. نقطه‌چین برای پیاده‌روی یا بخش فاقد مسیر کامل است. مسیر مترو شماتیک است. © OpenStreetMap contributors',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _step(BuildContext context, int index, TransitLeg leg) {
    final walking = leg.service == 'walk';
    final service = services[leg.service];
    final color = walking
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : service != null && lineColor != null
        ? lineColor!(service)
        : colorFor(service?.mode ?? 'route');
    final name = walking
        ? 'پیاده · حدود ${persianDigits(leg.meters.round())} متر'
        : [
            service?.label ?? persianDigits(leg.service),
            if (leg.direction != null) timetableDirection(leg.direction!),
          ].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => onFocus(leg),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 17,
              backgroundColor: color,
              foregroundColor:
                  ThemeData.estimateBrightnessForColor(color) == Brightness.dark
                  ? Colors.white
                  : Colors.black,
              child: walking
                  ? const Icon(Icons.directions_walk, size: 20)
                  : Text(persianDigits(index + 1)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (!walking && leg.terminus != null)
                    Text(
                      'به سمت ${leg.terminus}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  Text('از ${leg.stops.first.name} تا ${leg.stops.last.name}'),
                  if (!walking && leg.stops.length > 2)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        'توقف‌های بین راه',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      children: [
                        for (final stop
                            in leg.stops.skip(1).take(leg.stops.length - 2))
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Text('•  ${stop.name}'),
                          ),
                      ],
                    ),
                  if (!walking)
                    Text(
                      '${persianDigits(leg.stops.length - 1)} ایستگاه تا پیاده شدن',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            const Icon(
              Icons.map_outlined,
              semanticLabel: 'نمایش این بخش روی نقشه',
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}
