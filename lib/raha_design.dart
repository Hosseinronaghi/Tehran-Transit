import 'package:flutter/material.dart';

ThemeData rahaTheme(Color accent, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final surface = dark ? const Color(0xff112832) : Colors.white;
  final canvas = dark ? const Color(0xff071a23) : const Color(0xfff2f6f7);
  final ink = dark ? const Color(0xfff1fafa) : const Color(0xff0b303e);
  final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: brightness)
      .copyWith(
        surface: surface,
        onSurface: ink,
        surfaceContainerLow: canvas,
        surfaceContainerHighest: dark
            ? const Color(0xff223e47)
            : const Color(0xffe6eef0),
        outlineVariant: dark
            ? const Color(0xff35505a)
            : const Color(0xffdae5e9),
        onSurfaceVariant: dark
            ? const Color(0xffb9cdd3)
            : const Color(0xff4e6670),
      );
  final theme = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'Vazirmatn',
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(20));
  return theme.copyWith(
    textTheme: theme.textTheme.copyWith(
      titleLarge: TextStyle(
        fontFamily: 'Vazirmatn',
        color: ink,
        fontSize: 21,
        fontWeight: FontWeight.bold,
        height: 1.5,
      ),
      titleMedium: TextStyle(
        fontFamily: 'Vazirmatn',
        color: ink,
        fontSize: 16,
        fontWeight: FontWeight.bold,
        height: 1.5,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      foregroundColor: ink,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: shape,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.primary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      shape: shape,
      subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
        height: 1.65,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: .7,
      space: 16,
    ),
    chipTheme: theme.chipTheme.copyWith(
      showCheckmark: false,
      side: BorderSide.none,
      backgroundColor: scheme.surfaceContainerLow,
      selectedColor: scheme.primaryContainer,
      shape: const StadiumBorder(),
      labelStyle: theme.textTheme.labelLarge?.copyWith(color: ink),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

class RahaMark extends StatelessWidget {
  final double size;
  const RahaMark({super.key, this.size = 38});
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * .31),
    child: Image.asset(
      'assets/raha.png',
      width: size,
      height: size,
      excludeFromSemantics: true,
    ),
  );
}

class TransitDock extends StatelessWidget {
  final String active;
  final ValueChanged<String> select;
  const TransitDock({super.key, required this.active, required this.select});
  static const items = [
    (
      'stations',
      'ایستگاه‌ها',
      Icons.location_on_outlined,
      Icons.location_on_rounded,
    ),
    ('route', 'مسیریابی', Icons.directions_outlined, Icons.directions_rounded),
    ('lines', 'خطوط', Icons.alt_route_outlined, Icons.alt_route_rounded),
  ];
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Material(
      color: c.surface,
      child: SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.outlineVariant, width: .7)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            child: Row(
              children: [
                for (final (id, name, icon, on) in items)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: active == id,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => select(id),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 170),
                          constraints: const BoxConstraints(minHeight: 54),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            color: active == id
                                ? c.primaryContainer
                                : Colors.transparent,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                active == id ? on : icon,
                                size: 23,
                                color: active == id
                                    ? c.onPrimaryContainer
                                    : c.onSurfaceVariant,
                              ),
                              Text(
                                name,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: active == id
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                  color: active == id
                                      ? c.onPrimaryContainer
                                      : c.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TransitGlyph extends StatelessWidget {
  final IconData icon;
  final Color color;
  final bool round;
  const TransitGlyph(this.icon, this.color, {super.key, this.round = false});
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.25 : .11),
        borderRadius: BorderRadius.circular(round ? 24 : 14),
      ),
      child: Icon(
        icon,
        size: 23,
        color: Color.lerp(
          color,
          dark ? Colors.white : Colors.black,
          dark ? 0.45 : .18,
        ),
      ),
    );
  }
}
