import 'package:flutter/material.dart';
import 'app_settings.dart';
import 'app_theme.dart';

/// Editor for [AppSettings]. Every control writes straight back through
/// `settings.update(...)`, so changes apply live to playback and the visualizer
/// (the `_ms`/`_sec`/`_pct`/`_csec` helpers only format the value labels).
class SettingsPage extends StatelessWidget {
  final AppSettings settings;
  const SettingsPage({super.key, required this.settings});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: settings,
        builder: (ctx, _) {
          final accent = accentFor(settings.theme);
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
            children: [
              // ── Theme ────────────────────────────────────────────
              _Section(
                title: 'Theme',
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: AppTheme.values.map((t) {
                    final color = accentColors[t]!;
                    final selected = settings.theme == t;
                    return GestureDetector(
                      onTap: () => settings.update((s) => s.theme = t),
                      child: Tooltip(
                        message: t.label,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: selected
                                ? Border.all(
                                    color: Colors.white, width: 2.5)
                                : null,
                          ),
                          child: selected
                              ? const Icon(Icons.check,
                                  color: Colors.black, size: 18)
                              : null,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),

              // ── Fades ────────────────────────────────────────────
              _Section(
                title: 'Fades',
                child: Column(
                  children: [
                    _Row(
                      label: 'Fade in',
                      display: _ms(settings.fadeInMs),
                      accent: accent,
                      child: Slider(
                        value: settings.fadeInMs.toDouble(),
                        min: 0, max: 3000, divisions: 60,
                        onChanged: (v) =>
                            settings.update((s) => s.fadeInMs = v.round()),
                      ),
                    ),
                    _Row(
                      label: 'Fade out',
                      display: _ms(settings.fadeOutMs),
                      accent: accent,
                      child: Slider(
                        value: settings.fadeOutMs.toDouble(),
                        min: 0, max: 3000, divisions: 60,
                        onChanged: (v) =>
                            settings.update((s) => s.fadeOutMs = v.round()),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Random clip times ─────────────────────────────────
              _Section(
                title: 'Random Clip Times',
                subtitle:
                    'Applied when the 🎲 button is active on the main screen.',
                child: Column(
                  children: [
                    _Row(
                      label: 'Max start point',
                      display: _pct(settings.maxStartFraction),
                      accent: accent,
                      child: Slider(
                        value: settings.maxStartFraction,
                        min: 0, max: 0.9, divisions: 18,
                        onChanged: (v) =>
                            settings.update((s) => s.maxStartFraction = v),
                      ),
                    ),
                    _Row(
                      label: 'Min play length',
                      display: _pct(settings.minPlayFraction),
                      accent: accent,
                      child: Slider(
                        value: settings.minPlayFraction,
                        min: 0, max: 1, divisions: 20,
                        onChanged: (v) => settings.update((s) {
                          s.minPlayFraction = v;
                          if (v > s.maxPlayFraction) {
                            s.maxPlayFraction = v;
                          }
                        }),
                      ),
                    ),
                    _Row(
                      label: 'Max play length',
                      display: _pct(settings.maxPlayFraction),
                      accent: accent,
                      child: Slider(
                        value: settings.maxPlayFraction,
                        min: 0, max: 1, divisions: 20,
                        onChanged: (v) => settings.update((s) {
                          s.maxPlayFraction = v;
                          if (v < s.minPlayFraction) {
                            s.minPlayFraction = v;
                          }
                        }),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Random pauses ─────────────────────────────────────
              _Section(
                title: 'Random Pauses',
                subtitle: 'Insert silence between clips.',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      title: const Text('Enable random pauses',
                          style: TextStyle(fontSize: 14)),
                      value: settings.randomPauses,
                      onChanged: (v) =>
                          settings.update((s) => s.randomPauses = v),
                    ),
                    if (settings.randomPauses) ...[
                      const SizedBox(height: 8),
                      _Row(
                        label: 'Min pause',
                        display: _sec(settings.minPauseMs),
                        accent: accent,
                        child: Slider(
                          value: settings.minPauseMs.toDouble(),
                          min: 0, max: 30000, divisions: 60,
                          onChanged: (v) => settings.update((s) {
                            s.minPauseMs = v.round();
                            if (s.minPauseMs > s.maxPauseMs) {
                              s.maxPauseMs = s.minPauseMs;
                            }
                          }),
                        ),
                      ),
                      _Row(
                        label: 'Max pause',
                        display: _sec(settings.maxPauseMs),
                        accent: accent,
                        child: Slider(
                          value: settings.maxPauseMs.toDouble(),
                          min: 0, max: 30000, divisions: 60,
                          onChanged: (v) => settings.update((s) {
                            s.maxPauseMs = v.round();
                            if (s.maxPauseMs < s.minPauseMs) {
                              s.minPauseMs = s.maxPauseMs;
                            }
                          }),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // ── Visualizer ────────────────────────────────────────
              _Section(
                title: 'Visualizer',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      title: const Text('Color cycling',
                          style: TextStyle(fontSize: 14)),
                      subtitle: const Text(
                          'Gradually shift hue in the preview',
                          style: TextStyle(
                              fontSize: 12, color: Color(0xFF555555))),
                      value: settings.colorCycleEnabled,
                      onChanged: (v) =>
                          settings.update((s) => s.colorCycleEnabled = v),
                    ),
                    if (settings.colorCycleEnabled) ...[
                      const SizedBox(height: 4),
                      _Row(
                        label: 'Cycle speed',
                        display: _csec(settings.colorCycleSec),
                        accent: accent,
                        child: Slider(
                          value: settings.colorCycleSec.toDouble(),
                          min: 5, max: 180, divisions: 35,
                          onChanged: (v) => settings.update(
                              (s) => s.colorCycleSec = v.round()),
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    _Row(
                      label: 'Pulse speed',
                      display: _sec(settings.pulseSpeedMs),
                      accent: accent,
                      child: Slider(
                        value: settings.pulseSpeedMs.toDouble(),
                        min: 400, max: 8000, divisions: 38,
                        onChanged: (v) => settings.update(
                            (s) => s.pulseSpeedMs = v.round()),
                      ),
                    ),
                  ],
                ),
              ),

            ],
          );
        },
      ),
    );
  }

  static String _ms(int ms) =>
      ms == 0 ? 'off' : ms < 1000 ? '${ms}ms' : '${(ms / 1000).toStringAsFixed(1)}s';
  static String _sec(int ms) =>
      ms < 1000 ? '${ms}ms' : '${(ms / 1000).toStringAsFixed(1)}s';
  static String _pct(double v) => '${(v * 100).round()}%';
  static String _csec(int s) => s < 60 ? '${s}s' : '${(s / 60).round()}m';
}

// ── Shared widgets ─────────────────────────────────────────────────────────

class _Section extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;
  const _Section({required this.title, this.subtitle, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: const TextStyle(
              color: Color(0xFF555555),
              fontSize: 11,
              letterSpacing: 1.6,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle!,
                style: const TextStyle(
                    color: Color(0xFF444444), fontSize: 12)),
          ],
          const SizedBox(height: 12),
          child,
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String display;
  final Color accent;
  final Widget child;
  const _Row({
    required this.label,
    required this.display,
    required this.accent,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 118,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 13, color: Colors.white60)),
          ),
          Expanded(child: child),
          SizedBox(
            width: 46,
            child: Text(display,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 12, color: accent)),
          ),
        ],
      ),
    );
  }
}
