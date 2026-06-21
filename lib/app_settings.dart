import 'package:flutter/foundation.dart';

enum AppTheme {
  blue, amber, cyan, emerald, purple, rose,
  indigo, teal, orange, red, gold, mint,
}

extension AppThemeLabel on AppTheme {
  String get label => switch (this) {
        AppTheme.blue => 'Blue',
        AppTheme.amber => 'Amber',
        AppTheme.cyan => 'Cyan',
        AppTheme.emerald => 'Emerald',
        AppTheme.purple => 'Purple',
        AppTheme.rose => 'Rose',
        AppTheme.indigo => 'Indigo',
        AppTheme.teal => 'Teal',
        AppTheme.orange => 'Orange',
        AppTheme.red => 'Red',
        AppTheme.gold => 'Gold',
        AppTheme.mint => 'Mint',
      };
}

/// All user-tunable parameters, shared app-wide.
///
/// A single instance is created in `main` and passed down. Layers read these
/// values live on each clip, so changes take effect from the next clip without
/// restarting playback. Mutate through [update] so listeners are notified.
class AppSettings extends ChangeNotifier {
  AppTheme theme = AppTheme.blue;

  // Master volume
  double masterVolume = 1.0;

  // Fades (ms)
  int fadeInMs = 1000;
  int fadeOutMs = 1000;

  // Randomize clip in/out (global toggle)
  bool randomizeTime = true;

  // Random clip time bounds (fraction of clip)
  double maxStartFraction = 0.7;
  double minPlayFraction = 0.3;
  double maxPlayFraction = 1.0;

  // Random pauses between clips
  bool randomPauses = true;
  int minPauseMs = 2000;
  int maxPauseMs = 10000;

  // Visualizer
  bool colorCycleEnabled = true;
  int colorCycleSec = 60;   // seconds per full hue rotation
  int pulseSpeedMs  = 2600; // ms per pulse cycle

  void update(void Function(AppSettings s) fn) {
    fn(this);
    notifyListeners();
  }

  /// Serialized into a pack's manifest. Theme and master volume are
  /// deliberately excluded — they are session/preference, not pack content.
  Map<String, dynamic> toJson() => {
    'fadeInMs': fadeInMs,
    'fadeOutMs': fadeOutMs,
    'randomizeTime': randomizeTime,
    'maxStartFraction': maxStartFraction,
    'minPlayFraction': minPlayFraction,
    'maxPlayFraction': maxPlayFraction,
    'randomPauses': randomPauses,
    'minPauseMs': minPauseMs,
    'maxPauseMs': maxPauseMs,
    'colorCycleEnabled': colorCycleEnabled,
    'colorCycleSec': colorCycleSec,
    'pulseSpeedMs': pulseSpeedMs,
  };

  void applyJson(Map<String, dynamic> json) {
    fadeInMs         = (json['fadeInMs']         as num?)?.toInt()    ?? fadeInMs;
    fadeOutMs        = (json['fadeOutMs']        as num?)?.toInt()    ?? fadeOutMs;
    randomizeTime    = (json['randomizeTime']    as bool?)            ?? randomizeTime;
    maxStartFraction = (json['maxStartFraction'] as num?)?.toDouble() ?? maxStartFraction;
    minPlayFraction  = (json['minPlayFraction']  as num?)?.toDouble() ?? minPlayFraction;
    maxPlayFraction  = (json['maxPlayFraction']  as num?)?.toDouble() ?? maxPlayFraction;
    randomPauses     = (json['randomPauses']     as bool?)            ?? randomPauses;
    minPauseMs       = (json['minPauseMs']       as num?)?.toInt()    ?? minPauseMs;
    maxPauseMs       = (json['maxPauseMs']       as num?)?.toInt()    ?? maxPauseMs;
    colorCycleEnabled = (json['colorCycleEnabled'] as bool?)          ?? colorCycleEnabled;
    colorCycleSec    = (json['colorCycleSec']    as num?)?.toInt()    ?? colorCycleSec;
    pulseSpeedMs     = (json['pulseSpeedMs']     as num?)?.toInt()    ?? pulseSpeedMs;
    notifyListeners();
  }
}
