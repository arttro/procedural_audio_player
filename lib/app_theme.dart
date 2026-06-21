import 'package:flutter/material.dart';
import 'app_settings.dart';

// The selected [AppTheme] maps to a single accent color that drives the whole
// dark UI (and the preview visualizer). Everything else is a fixed near-black
// palette defined in [buildAppTheme].

const Map<AppTheme, Color> accentColors = {
  AppTheme.blue:    Color(0xFF448AFF),
  AppTheme.amber:   Color(0xFFFFAB40),
  AppTheme.cyan:    Color(0xFF00BCD4),
  AppTheme.emerald: Color(0xFF69F0AE),
  AppTheme.purple:  Color(0xFFCE93D8),
  AppTheme.rose:    Color(0xFFFF6B9D),
  AppTheme.indigo:  Color(0xFF7C4DFF),
  AppTheme.teal:    Color(0xFF1DE9B6),
  AppTheme.orange:  Color(0xFFFF9100),
  AppTheme.red:     Color(0xFFFF5252),
  AppTheme.gold:    Color(0xFFFFD740),
  AppTheme.mint:    Color(0xFF64FFDA),
};

Color accentFor(AppTheme theme) => accentColors[theme]!;

ThemeData buildAppTheme(AppTheme appTheme) {
  final accent = accentFor(appTheme);
  return ThemeData.dark().copyWith(
    scaffoldBackgroundColor: Colors.black,
    colorScheme: ColorScheme.dark(
      primary: accent,
      surface: const Color(0xFF141414),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFF0D0D0D),
      elevation: 0,
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 17,
        letterSpacing: 1.5,
        fontWeight: FontWeight.w300,
      ),
      iconTheme: IconThemeData(color: Colors.white54),
    ),
    dividerColor: const Color(0xFF222222),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      thumbColor: accent,
      inactiveTrackColor: const Color(0xFF2A2A2A),
      overlayShape: SliderComponentShape.noOverlay,
      trackHeight: 2,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStatePropertyAll(accent),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? accent.withAlpha(90)
              : const Color(0xFF2A2A2A)),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.zero,
    ),
  );
}
