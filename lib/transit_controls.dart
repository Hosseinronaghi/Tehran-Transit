import 'package:flutter/material.dart';

import 'persian_digits.dart';
import 'route_engine.dart';

Color readableInk(Color fill) =>
    fill.computeLuminance() > .179 ? const Color(0xff101519) : Colors.white;

class LineBadge extends StatelessWidget {
  final TransitService line;
  final Color color;
  const LineBadge(this.line, this.color, {super.key});

  @override
  Widget build(BuildContext context) {
    final ink = readableInk(color);
    return Semantics(
      label: line.label,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(line.mode == 'metro' ? 24 : 10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                line.mode == 'metro'
                    ? Icons.subway_rounded
                    : line.mode == 'brt'
                    ? Icons.directions_bus_filled_rounded
                    : Icons.directions_bus_outlined,
                color: ink,
                size: 17,
              ),
              const SizedBox(width: 5),
              Text(
                persianDigits(line.code),
                style: TextStyle(color: ink, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class JourneyFields extends StatelessWidget {
  final TransitStop? origin, destination;
  final String active;
  final ValueChanged<String> onPick;
  final VoidCallback? swap;
  final VoidCallback clear;
  const JourneyFields({
    super.key,
    required this.origin,
    required this.destination,
    required this.active,
    required this.onPick,
    required this.swap,
    required this.clear,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget field(bool from) {
      final key = from ? 'origin' : 'destination';
      final stop = from ? origin : destination;
      final title = from ? 'مبدأ' : 'مقصد';
      return Material(
        color: active == key
            ? scheme.primaryContainer.withValues(alpha: .45)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => onPick(key),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                const SizedBox(width: 10),
                Icon(
                  from ? Icons.trip_origin : Icons.place_rounded,
                  color: from ? scheme.primary : scheme.error,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    stop == null ? 'انتخاب $title' : '$title · ${stop.name}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: active == key ? scheme.primary : scheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                children: [
                  field(true),
                  Divider(indent: 38, height: 1, color: scheme.outlineVariant),
                  field(false),
                ],
              ),
            ),
            Column(
              children: [
                IconButton(
                  tooltip: 'پاک کردن مسیر',
                  onPressed: origin == null && destination == null
                      ? null
                      : clear,
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
                IconButton(
                  tooltip: 'جابه‌جایی مبدأ و مقصد',
                  onPressed: swap,
                  icon: const Icon(Icons.swap_vert_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class StopSequence extends StatelessWidget {
  final List<TransitStop> stops;
  final Color color;
  final ValueChanged<TransitStop> onTap;
  const StopSequence({
    super.key,
    required this.stops,
    required this.color,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        for (final (i, stop) in stops.indexed)
          InkWell(
            onTap: () => onTap(stop),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [
                  PositionedDirectional(
                    start: 11,
                    top: 0,
                    bottom: 0,
                    width: 4,
                    child: Column(
                      children: [
                        Expanded(
                          child: ColoredBox(
                            color: i == 0 ? Colors.transparent : color,
                            child: const SizedBox.expand(),
                          ),
                        ),
                        Expanded(
                          child: ColoredBox(
                            color: i == stops.length - 1
                                ? Colors.transparent
                                : color,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 6),
                    child: Container(
                      height: 14,
                      width: 14,
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        shape: BoxShape.circle,
                        border: Border.all(color: color, width: 3),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      36,
                      10,
                      4,
                      10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            stop.name,
                            style: TextStyle(
                              fontWeight: i == 0 || i == stops.length - 1
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                        if (stop.lines.length > 1)
                          Icon(
                            Icons.compare_arrows_rounded,
                            semanticLabel: 'چند خط',
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        const SizedBox(width: 8),
                        Text(
                          persianDigits(i + 1),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
