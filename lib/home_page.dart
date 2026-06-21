import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import 'app_settings.dart';
import 'app_theme.dart';
import 'audio_layer.dart';
import 'pack_format.dart';
import 'player_controller.dart';
import 'settings_page.dart';

// The whole UI lives in this file: the two-tab home screen (LAYERS / PREVIEW),
// the per-layer cards, the ambient visualizer, and the bottom control bars.
// All playback logic is delegated to [PlayerController] / [AudioLayer]; the
// widgets here only render state and forward user actions.

const _cardBg = Color(0xFF141414);
const _divider = Color(0xFF1C1C1C);
const _audioExts = {'mp3', 'wav', 'flac', 'm4a', 'aac', 'ogg', 'opus'};

String _fileName(String path) => path.replaceAll('\\', '/').split('/').last;
bool _isAudio(String path) =>
    _audioExts.contains(path.toLowerCase().split('.').last);

Color _hueShift(Color base, double shift) {
  if (shift == 0) return base;
  final hsv = HSVColor.fromColor(base);
  return hsv.withHue((hsv.hue + shift * 360) % 360).toColor();
}

String _formatTime(int totalSecs) {
  final h = totalSecs ~/ 3600;
  final m = (totalSecs % 3600) ~/ 60;
  final s = totalSecs % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '${h.toString().padLeft(2, '0')}:$mm:$ss' : '$mm:$ss';
}

// ── Home page ──────────────────────────────────────────────────────────────

class HomePage extends StatefulWidget {
  final AppSettings settings;

  /// Path of a `.prcdrlaudio` file the app was launched with (double-click
  /// or drag-onto-exe). Loaded automatically after the first frame.
  final String? initialPackPath;

  const HomePage({super.key, required this.settings, this.initialPackPath});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  late final PlayerController _ctrl;
  late final TabController _tabController;
  late final AppLifecycleListener _lifecycleListener;

  /// Handle to the optional external projectM visualizer, killed on exit.
  Process? _vizProcess;

  // "Listening" timer shown on the preview: the stopwatch tracks real elapsed
  // playing time (paused with playback); a 1 Hz timer pushes whole seconds into
  // [_timerNotifier] so only the timer text rebuilds, not the whole tree.
  final _stopwatch = Stopwatch();
  final _timerNotifier = ValueNotifier<int>(0);
  Timer? _clockTimer;

  AppSettings get _s => widget.settings;

  @override
  void initState() {
    super.initState();
    _ctrl = PlayerController(settings: _s);
    _ctrl.addListener(_onCtrlChange);
    _tabController = TabController(length: 2, vsync: this, initialIndex: 1);
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _timerNotifier.value = _stopwatch.elapsed.inSeconds;
    });
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: () async {
        _vizProcess?.kill();
        return AppExitResponse.exit;
      },
    );

    // Auto-open a pack the app was launched with (file association / drag).
    final launchPack = widget.initialPackPath;
    if (launchPack != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadPackFromPath(launchPack);
      });
    }
  }

  void _onCtrlChange() {
    final isPlaying = _ctrl.anyPlaying;
    if (isPlaying && !_stopwatch.isRunning) {
      _stopwatch.start();
    } else if (!isPlaying && _stopwatch.isRunning) {
      _stopwatch.stop();
      _timerNotifier.value = _stopwatch.elapsed.inSeconds;
    }
  }

  void _resetTimer() {
    _stopwatch.reset();
    if (_ctrl.anyPlaying) _stopwatch.start();
    _timerNotifier.value = 0;
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _vizProcess?.kill();
    _ctrl.removeListener(_onCtrlChange);
    _clockTimer?.cancel();
    _timerNotifier.dispose();
    _ctrl.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Color get _accent => accentFor(_s.theme);

  // ── Import folder ─────────────────────────────────────────────────────────

  Future<void> _importDirectory() async {
    final dirPath = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select folder — each subfolder becomes a layer',
    );
    if (dirPath == null || !mounted) return;

    final dir = Directory(dirPath);
    if (!await dir.exists()) return;

    final entries = await dir.list().toList();
    final subDirs = entries.whereType<Directory>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));

    int added = 0;
    for (final sub in subDirs) {
      final name = sub.path.replaceAll('\\', '/').split('/').last;
      final files = await sub.list().toList();
      final paths = files
          .whereType<File>()
          .map((f) => f.path)
          .where(_isAudio)
          .toList();
      if (paths.isEmpty) continue;
      final layer = _ctrl.addLayer(name: name);
      await layer.addFiles(paths);
      added++;
    }

    if (added > 0 && mounted) {
      _ctrl.clearCover();
      _resetTimer();
      _tabController.animateTo(1);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No subfolders with audio files found'),
        backgroundColor: Color(0xFF2A2A2A),
      ));
    }
  }

  // ── Import pack ───────────────────────────────────────────────────────────

  Future<void> _importPack() async {
    if (_ctrl.layers.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF181818),
          title: const Text('Import Pack'),
          content: const Text(
              'This will replace all current layers and settings. Continue?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Replace'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Open Pack',
      type: FileType.custom,
      allowedExtensions: ['prcdrlaudio'],
    );
    if (result == null || !mounted) return;
    final srcPath = result.paths.first;
    if (srcPath == null) return;

    await _loadPackFromPath(srcPath);
  }

  /// Extracts and loads a `.prcdrlaudio` pack from an absolute path. Shared by
  /// the in-app importer and the launch-by-file-association path.
  Future<void> _loadPackFromPath(String srcPath) async {
    final messenger = ScaffoldMessenger.of(context);

    messenger.showSnackBar(const SnackBar(
      content: Text('Importing pack…'),
      duration: Duration(minutes: 2),
      backgroundColor: Color(0xFF1E1E1E),
    ));

    try {
      final appSupport = await getApplicationSupportDirectory();
      final packName = p.basenameWithoutExtension(srcPath);
      final extractDir = p.join(appSupport.path, 'imports', packName);
      await Directory(extractDir).create(recursive: true);

      final packResult = await importPack(
        srcPath: srcPath,
        extractDir: extractDir,
      );

      if (!mounted) return;
      await _ctrl.loadFromPack(packResult);

      messenger.clearSnackBars();
      _resetTimer();
      _tabController.animateTo(1);
    } catch (e) {
      messenger.clearSnackBars();
      messenger.showSnackBar(SnackBar(
        content: Text('Import failed: $e'),
        backgroundColor: Colors.red.shade900,
      ));
    }
  }

  // ── Launch visualizer ─────────────────────────────────────────────────────

  Future<void> _launchVisualizer() async {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final vizPath = p.join(
        exeDir, 'projectM_visualizer', 'projectM_audio_visualizer.exe');

    if (!await File(vizPath).exists()) {
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF181818),
          title: const Text('Visualizer Not Found'),
          content: Text(
            'Could not find the visualizer at:\n\n$vizPath\n\nMake sure the projectM_visualizer folder is next to the app executable.',
            style: const TextStyle(fontSize: 12, color: Colors.white70),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    _vizProcess?.kill();
    _vizProcess = await Process.start(vizPath, []);
  }

  // ── Export pack ───────────────────────────────────────────────────────────

  Future<void> _exportPack() async {
    if (_ctrl.layers.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);

    final exportResult = await showDialog<_ExportResult>(
      context: context,
      builder: (_) => const _ExportDialog(),
    );
    if (exportResult == null || !mounted) return;

    var savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Export Pack',
      fileName: '${exportResult.name}.prcdrlaudio',
      type: FileType.custom,
      allowedExtensions: ['prcdrlaudio'],
    );
    if (savePath == null || !mounted) return;
    if (!savePath.endsWith('.prcdrlaudio')) {
      savePath = '$savePath.prcdrlaudio';
    }

    messenger.showSnackBar(const SnackBar(
      content: Text('Exporting pack…'),
      duration: Duration(minutes: 5),
      backgroundColor: Color(0xFF1E1E1E),
    ));

    try {
      await exportPack(
        destPath: savePath,
        layers: _ctrl.layers,
        settings: _s,
        coverImagePath: exportResult.coverImagePath,
      );
      if (!mounted) return;
      messenger.clearSnackBars();
      messenger.showSnackBar(const SnackBar(
        content: Text('Pack exported'),
        backgroundColor: Color(0xFF1A3A1A),
      ));
    } catch (e) {
      messenger.clearSnackBars();
      messenger.showSnackBar(SnackBar(
        content: Text('Export failed: $e'),
        backgroundColor: Colors.red.shade900,
      ));
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final layers = _ctrl.layers;
        final playing = _ctrl.anyPlaying;
        final randomize = _s.randomizeTime;
        final accent = _accent;

        return Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(title: const Text('Procedural Player')),
          body: Column(
            children: [
              Container(
                decoration: const BoxDecoration(
                  color: Color(0xFF0A0A0A),
                  border: Border(
                      bottom: BorderSide(color: Color(0xFF1A1A1A))),
                ),
                child: TabBar(
                  controller: _tabController,
                  indicatorColor: accent,
                  indicatorWeight: 2,
                  indicatorSize: TabBarIndicatorSize.label,
                  labelColor: Colors.white,
                  unselectedLabelColor: const Color(0xFF3A3A3A),
                  labelStyle: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 2.5,
                    fontWeight: FontWeight.w600,
                  ),
                  tabs: const [
                    Tab(text: 'LAYERS'),
                    Tab(text: 'PREVIEW'),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _LayersTab(
                      ctrl: _ctrl,
                      accent: accent,
                      onImport: _importDirectory,
                      onImportPack: _importPack,
                      onExportPack: _exportPack,
                    ),
                    _PreviewTab(
                      layers: layers,
                      baseAccent: accent,
                      playing: playing,
                      timerNotifier: _timerNotifier,
                      pulseSpeedMs: _s.pulseSpeedMs,
                      colorCycleEnabled: _s.colorCycleEnabled,
                      colorCycleSec: _s.colorCycleSec,
                      coverImagePath: _ctrl.coverImagePath,
                    ),
                  ],
                ),
              ),
              _MasterVolume(settings: _s, accent: accent),
              _BottomBar(
                playing: playing,
                randomize: randomize,
                accent: accent,
                hasLayers: layers.isNotEmpty,
                onSettings: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => SettingsPage(settings: _s)),
                ),
                onImport: _importDirectory,
                onImportPack: _importPack,
                onLaunchVisualizer: _launchVisualizer,
                onPlayPause: () =>
                    playing ? _ctrl.pauseAll() : _ctrl.playAll(),
                onRandomize: () =>
                    _s.update((s) => s.randomizeTime = !s.randomizeTime),
                onReshuffle: () {
                  _ctrl.reshuffleAll();
                  _resetTimer();
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── Export dialog ──────────────────────────────────────────────────────────

class _ExportResult {
  final String name;
  final String? coverImagePath;
  const _ExportResult(this.name, this.coverImagePath);
}

class _ExportDialog extends StatefulWidget {
  const _ExportDialog();
  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  String? _coverPath;
  final _nameCtrl = TextEditingController(text: 'collection');

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF181818),
      title: const Text('Export Pack', style: TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Pack name
            const Text('Pack name',
                style: TextStyle(fontSize: 12, color: Colors.white38)),
            const SizedBox(height: 8),
            TextField(
              controller: _nameCtrl,
              style: const TextStyle(fontSize: 13, color: Colors.white),
              decoration: InputDecoration(
                hintText: 'collection',
                hintStyle: const TextStyle(color: Color(0xFF444444)),
                suffixText: '.prcdrlaudio',
                suffixStyle: const TextStyle(
                    fontSize: 11, color: Color(0xFF333333)),
                enabledBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFF2A2A2A)),
                  borderRadius: BorderRadius.all(Radius.circular(6)),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFF555555)),
                  borderRadius: BorderRadius.all(Radius.circular(6)),
                ),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
                isDense: true,
              ),
            ),
            const SizedBox(height: 18),
            // Cover image
            const Text('Cover image (optional)',
                style: TextStyle(fontSize: 12, color: Colors.white38)),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: _pickCover,
              child: Container(
                width: double.infinity,
                height: 120,
                decoration: BoxDecoration(
                  color: const Color(0xFF111111),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF2A2A2A)),
                ),
                clipBehavior: Clip.antiAlias,
                child: _coverPath != null
                    ? Stack(fit: StackFit.expand, children: [
                        Image.file(File(_coverPath!), fit: BoxFit.cover),
                        Positioned(
                          right: 6, top: 6,
                          child: GestureDetector(
                            onTap: () => setState(() => _coverPath = null),
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Icon(Icons.close,
                                  size: 14, color: Colors.white70),
                            ),
                          ),
                        ),
                      ])
                    : const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_photo_alternate_outlined,
                              size: 28, color: Color(0xFF2E2E2E)),
                          SizedBox(height: 6),
                          Text('Click to add cover',
                              style: TextStyle(
                                  fontSize: 11, color: Color(0xFF3A3A3A))),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameCtrl.text.trim().isEmpty
                ? 'collection'
                : _nameCtrl.text.trim();
            Navigator.pop(context, _ExportResult(name, _coverPath));
          },
          child: const Text('Export'),
        ),
      ],
    );
  }

  Future<void> _pickCover() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );
    if (result != null && result.paths.first != null) {
      setState(() => _coverPath = result.paths.first);
    }
  }
}

// ── Layers tab ─────────────────────────────────────────────────────────────

class _LayersTab extends StatelessWidget {
  final PlayerController ctrl;
  final Color accent;
  final VoidCallback onImport;
  final VoidCallback onImportPack;
  final VoidCallback onExportPack;

  const _LayersTab({
    required this.ctrl,
    required this.accent,
    required this.onImport,
    required this.onImportPack,
    required this.onExportPack,
  });

  @override
  Widget build(BuildContext context) {
    final layers = ctrl.layers;
    if (layers.isEmpty) return _emptyState();

    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            itemCount: layers.length,
            itemBuilder: (ctx, i) => _LayerCard(
              key: ValueKey(layers[i].id),
              layer: layers[i],
              accent: accent,
              onRemove: () => ctrl.removeLayer(layers[i].id),
            ),
          ),
        ),
        _LayersFooter(
          accent: accent,
          hasLayers: layers.isNotEmpty,
          onImport: onImport,
          onAddLayer: ctrl.addLayer,
          onImportPack: onImportPack,
          onExportPack: onExportPack,
        ),
      ],
    );
  }

  Widget _emptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.layers_outlined,
              size: 52, color: Color(0xFF1E1E1E)),
          const SizedBox(height: 16),
          const Text('No layers yet',
              style: TextStyle(
                  color: Color(0xFF555555),
                  fontSize: 15,
                  letterSpacing: 0.4)),
          const SizedBox(height: 6),
          const Text('Import a pack, a folder, or add layers manually',
              style: TextStyle(color: Color(0xFF333333), fontSize: 12)),
          const SizedBox(height: 36),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.folder_open_rounded, size: 15),
                label: const Text('Import Folder'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white54,
                  side: const BorderSide(color: Color(0xFF2A2A2A)),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: onImport,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.unarchive_outlined, size: 15),
                label: const Text('Import Pack'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white54,
                  side: const BorderSide(color: Color(0xFF2A2A2A)),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: onImportPack,
              ),
              FilledButton.icon(
                icon: const Icon(Icons.add, size: 15),
                label: const Text('Add Layer'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                onPressed: ctrl.addLayer,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LayersFooter extends StatelessWidget {
  final Color accent;
  final bool hasLayers;
  final VoidCallback onImport;
  final VoidCallback onAddLayer;
  final VoidCallback onImportPack;
  final VoidCallback onExportPack;

  const _LayersFooter({
    required this.accent,
    required this.hasLayers,
    required this.onImport,
    required this.onAddLayer,
    required this.onImportPack,
    required this.onExportPack,
  });

  @override
  Widget build(BuildContext context) {
    final ghost = OutlinedButton.styleFrom(
      foregroundColor: Colors.white38,
      side: const BorderSide(color: Color(0xFF222222)),
      padding: const EdgeInsets.symmetric(vertical: 10),
      textStyle: const TextStyle(fontSize: 11),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: const BoxDecoration(
        color: Colors.black,
        border: Border(top: BorderSide(color: Color(0xFF1A1A1A))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.folder_open_rounded, size: 14),
                label: const Text('Import Folder'),
                style: ghost,
                onPressed: onImport,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.add, size: 14),
                label: const Text('Add Layer'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent.withAlpha(70)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  textStyle: const TextStyle(fontSize: 11),
                ),
                onPressed: onAddLayer,
              ),
            ),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.unarchive_outlined, size: 14),
                label: const Text('Import Pack'),
                style: ghost,
                onPressed: onImportPack,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.archive_outlined, size: 14),
                label: const Text('Export Pack'),
                style: ghost,
                onPressed: hasLayers ? onExportPack : null,
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

// ── Preview tab ────────────────────────────────────────────────────────────

class _PreviewTab extends StatefulWidget {
  final List<AudioLayer> layers;
  final Color baseAccent;
  final bool playing;
  final ValueNotifier<int> timerNotifier;
  final int pulseSpeedMs;
  final bool colorCycleEnabled;
  final int colorCycleSec;
  final String? coverImagePath;

  const _PreviewTab({
    required this.layers,
    required this.baseAccent,
    required this.playing,
    required this.timerNotifier,
    required this.pulseSpeedMs,
    required this.colorCycleEnabled,
    required this.colorCycleSec,
    this.coverImagePath,
  });

  @override
  State<_PreviewTab> createState() => _PreviewTabState();
}

class _PreviewTabState extends State<_PreviewTab>
    with TickerProviderStateMixin {
  late final AnimationController _orbitCtrl;
  late final AnimationController _pulseCtrl;
  late final AnimationController _colorCtrl;

  // Per-layer visualizer state, keyed by layer id. Each layer is a dot orbiting
  // its own ring; inner rings spin faster. We integrate angle ourselves (rather
  // than mapping the controller value directly) so each layer can have its own
  // speed and can reverse direction when its clip changes.
  final Map<String, double> _layerAngle = {};   // current orbit angle (radians)
  final Map<String, int> _layerDir = {};        // +1 / -1 spin direction
  final Map<String, String?> _layerLastPath = {}; // last clip seen, to detect changes
  final Map<String, VoidCallback> _layerListeners = {}; // so we can detach on dispose
  double _prevOrbit = 0.0;

  @override
  void initState() {
    super.initState();

    _orbitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 28),
    );
    _orbitCtrl.addListener(_onOrbitTick);
    _orbitCtrl.repeat();

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.pulseSpeedMs),
    )..repeat(reverse: true);

    _colorCtrl = AnimationController(
      vsync: this,
      duration: Duration(seconds: widget.colorCycleSec.clamp(1, 3600)),
    );
    if (widget.colorCycleEnabled) _colorCtrl.repeat();

    for (int i = 0; i < widget.layers.length; i++) {
      _trackLayer(widget.layers[i], i);
    }
  }

  void _onOrbitTick() {
    // Advance each layer's angle by this frame's delta. The controller loops
    // 0→1, so unwrap the wrap-around (e.g. 0.98 → 0.02) into a small +delta.
    final orbit = _orbitCtrl.value;
    var dOrbit = orbit - _prevOrbit;
    if (dOrbit < -0.5) dOrbit += 1.0;
    if (dOrbit > 0.5) dOrbit -= 1.0;

    final layers = widget.layers;
    final n = layers.length;
    for (int i = 0; i < n; i++) {
      final layer = layers[i];
      final frac = (i + 1) / (n + 1);
      final speed = 0.3 + (1.0 - frac) * 1.8;
      final dir = _layerDir[layer.id] ?? 1;
      final cur = _layerAngle[layer.id] ?? (i * pi * 0.45);
      _layerAngle[layer.id] = cur + dOrbit * 2 * pi * speed * dir;
    }
    _prevOrbit = orbit;
  }

  void _trackLayer(AudioLayer layer, int index) {
    _layerAngle.putIfAbsent(layer.id, () => index * pi * 0.45);
    _layerDir.putIfAbsent(layer.id, () => 1);
    _layerLastPath[layer.id] = layer.currentPath;

    void listener() => _onLayerUpdate(layer);
    _layerListeners[layer.id] = listener;
    layer.addListener(listener);
  }

  void _untrackLayer(AudioLayer layer) {
    final listener = _layerListeners.remove(layer.id);
    if (listener != null) layer.removeListener(listener);
    _layerAngle.remove(layer.id);
    _layerDir.remove(layer.id);
    _layerLastPath.remove(layer.id);
  }

  // Reverse a layer's spin direction whenever its clip changes, so the
  // visualizer visibly reacts to each transition (including manual skips).
  void _onLayerUpdate(AudioLayer layer) {
    final newPath = layer.currentPath;
    final oldPath = _layerLastPath[layer.id];
    if (newPath != null && oldPath != null && newPath != oldPath) {
      _layerDir[layer.id] = -(_layerDir[layer.id] ?? 1);
    }
    _layerLastPath[layer.id] = newPath;
  }

  @override
  void didUpdateWidget(_PreviewTab old) {
    super.didUpdateWidget(old);

    final newIds = widget.layers.map((l) => l.id).toSet();
    final oldIds = old.layers.map((l) => l.id).toSet();
    for (final layer in old.layers) {
      if (!newIds.contains(layer.id)) _untrackLayer(layer);
    }
    for (int i = 0; i < widget.layers.length; i++) {
      if (!oldIds.contains(widget.layers[i].id)) {
        _trackLayer(widget.layers[i], i);
      }
    }

    if (widget.pulseSpeedMs != old.pulseSpeedMs) {
      _pulseCtrl.stop();
      _pulseCtrl.duration = Duration(milliseconds: widget.pulseSpeedMs);
      _pulseCtrl.repeat(reverse: true);
    }

    if (widget.colorCycleEnabled != old.colorCycleEnabled ||
        widget.colorCycleSec != old.colorCycleSec) {
      _updateColorCtrl();
    }
  }

  void _updateColorCtrl() {
    _colorCtrl.stop();
    if (!widget.colorCycleEnabled) {
      _colorCtrl.value = 0;
    } else {
      _colorCtrl.duration =
          Duration(seconds: widget.colorCycleSec.clamp(1, 3600));
      _colorCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _orbitCtrl.dispose();
    _pulseCtrl.dispose();
    _colorCtrl.dispose();
    for (final layer in widget.layers) {
      final listener = _layerListeners[layer.id];
      if (listener != null) layer.removeListener(listener);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.layers.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq_rounded,
                size: 52, color: Colors.white.withAlpha(12)),
            const SizedBox(height: 14),
            Text('NO LAYERS',
                style: TextStyle(
                    color: Colors.white.withAlpha(25),
                    fontSize: 11,
                    letterSpacing: 3,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      );
    }

    return Stack(
      children: [
        // Background: cover image or visualizer
        Positioned.fill(
          child: widget.coverImagePath != null
              ? _CoverImageWidget(path: widget.coverImagePath!)
              : AnimatedBuilder(
                  animation: Listenable.merge(
                      [_orbitCtrl, _pulseCtrl, _colorCtrl]),
                  builder: (ctx, _) {
                    final shift = widget.colorCycleEnabled
                        ? _colorCtrl.value
                        : 0.0;
                    final color = _hueShift(widget.baseAccent, shift);
                    return CustomPaint(
                      painter: _VisualizerPainter(
                        layers: widget.layers,
                        layerAngles: _layerAngle,
                        layerDirs: _layerDir,
                        color: color,
                        pulse: _pulseCtrl.value,
                        anyPlaying: widget.playing,
                      ),
                    );
                  },
                ),
        ),

        // Timer — top center
        Positioned(
          top: 18,
          left: 0,
          right: 0,
          child: ValueListenableBuilder<int>(
            valueListenable: widget.timerNotifier,
            builder: (ctx, secs, _) => Column(
              children: [
                Text(
                  _formatTime(secs),
                  style: TextStyle(
                    color: widget.baseAccent.withAlpha(90),
                    fontSize: 22,
                    fontWeight: FontWeight.w200,
                    letterSpacing: 5,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'LISTENING',
                  style: TextStyle(
                    color: Colors.white.withAlpha(18),
                    fontSize: 9,
                    letterSpacing: 2.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),

        // Status dots — bottom
        Positioned(
          bottom: 20,
          left: 0,
          right: 0,
          child: _StatusOverlay(
              layers: widget.layers, accent: widget.baseAccent),
        ),
      ],
    );
  }
}

// ── Cover image widget ─────────────────────────────────────────────────────

class _CoverImageWidget extends StatelessWidget {
  final String path;
  const _CoverImageWidget({required this.path});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.file(
          File(path),
          fit: BoxFit.cover,
          errorBuilder: (ctx, err, _) => const SizedBox.shrink(),
        ),
        // Slight darken so timer text stays legible
        Container(color: Colors.black.withAlpha(80)),
      ],
    );
  }
}

// ── Status overlay ─────────────────────────────────────────────────────────

class _StatusOverlay extends StatelessWidget {
  final List<AudioLayer> layers;
  final Color accent;
  const _StatusOverlay({required this.layers, required this.accent});

  @override
  Widget build(BuildContext context) {
    final active = layers.where((l) => l.isPlaying).length;
    final total = layers.length;
    final hasActive = active > 0;

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: layers.map((l) {
            final on = l.isPlaying;
            return Container(
              width: 5,
              height: 5,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? accent : const Color(0xFF222222),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        Text(
          hasActive ? '$active / $total  ACTIVE' : 'PAUSED',
          style: TextStyle(
            color: hasActive
                ? accent.withAlpha(150)
                : const Color(0xFF2E2E2E),
            fontSize: 10,
            letterSpacing: 2.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

// ── Visualizer painter ─────────────────────────────────────────────────────

/// Draws the ambient preview: one concentric ring per layer with an orbiting
/// dot, a comet trail and glow on active layers, and a pulsing core. Purely a
/// function of the state passed in (angles, pulse value, which layers play);
/// it holds no state of its own, so it always repaints.
class _VisualizerPainter extends CustomPainter {
  final List<AudioLayer> layers;
  final Map<String, double> layerAngles;
  final Map<String, int> layerDirs;
  final Color color;
  final double pulse;
  final bool anyPlaying;

  _VisualizerPainter({
    required this.layers,
    required this.layerAngles,
    required this.layerDirs,
    required this.color,
    required this.pulse,
    required this.anyPlaying,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final center = Offset(cx, cy);
    final maxR = min(cx, cy) * 0.80;
    final n = layers.length;

    if (anyPlaying) {
      canvas.drawCircle(
        center,
        maxR * 0.65,
        Paint()
          ..color = color.withAlpha((6 + (pulse * 12).round()))
          ..maskFilter =
              const MaskFilter.blur(BlurStyle.normal, 90),
      );
    }

    for (int i = 0; i < n; i++) {
      final layer = layers[i];
      final isActive = layer.isPlaying;
      final frac = (i + 1) / (n + 1);
      final baseR = maxR * frac;
      final r = baseR + (isActive ? pulse * 5 - 2.5 : 0);
      final angle = layerAngles[layer.id] ?? (i * pi * 0.45);
      final dir = layerDirs[layer.id] ?? 1;

      final ringAlpha = isActive
          ? (60 + (pulse * 55).round()).clamp(0, 255)
          : 18;
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = color.withAlpha(ringAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isActive ? 0.8 : 0.4,
      );

      final dotX = cx + r * cos(angle);
      final dotY = cy + r * sin(angle);
      final dotPos = Offset(dotX, dotY);

      if (isActive) {
        canvas.drawCircle(
          dotPos,
          7.0 + pulse * 4,
          Paint()
            ..color = color.withAlpha(35)
            ..maskFilter =
                const MaskFilter.blur(BlurStyle.normal, 5),
        );

        for (int t = 1; t <= 7; t++) {
          final ta = angle - dir * t * 0.07;
          final tx = cx + r * cos(ta);
          final ty = cy + r * sin(ta);
          final alpha = ((1.0 - t / 7) * 110).round();
          final tr = 3.5 * (1.0 - t / 7);
          canvas.drawCircle(
            Offset(tx, ty),
            tr,
            Paint()..color = color.withAlpha(alpha),
          );
        }

        canvas.drawCircle(dotPos, 4, Paint()..color = color);
      } else {
        canvas.drawCircle(
          dotPos, 2.5, Paint()..color = const Color(0xFF252525));
      }
    }

    final coreR = anyPlaying ? 3.5 + pulse * 2.5 : 2.5;
    final coreAlpha =
        (anyPlaying ? 120 + (pulse * 110).round() : 45).clamp(0, 255);
    if (anyPlaying) {
      canvas.drawCircle(
        center,
        coreR + 6,
        Paint()
          ..color = color.withAlpha(45)
          ..maskFilter =
              const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }
    canvas.drawCircle(
        center, coreR, Paint()..color = color.withAlpha(coreAlpha));
  }

  @override
  bool shouldRepaint(_VisualizerPainter old) => true;
}

// ── Master volume ──────────────────────────────────────────────────────────

class _MasterVolume extends StatelessWidget {
  final AppSettings settings;
  final Color accent;
  const _MasterVolume(
      {required this.settings, required this.accent});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (ctx, _) {
        final pct = (settings.masterVolume * 100).round();
        return Container(
          color: const Color(0xFF080808),
          padding: const EdgeInsets.fromLTRB(22, 10, 22, 6),
          child: Row(
            children: [
              const Icon(Icons.volume_down_rounded,
                  size: 20, color: Color(0xFF333333)),
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    activeTrackColor: accent,
                    thumbColor: accent,
                    inactiveTrackColor: const Color(0xFF1E1E1E),
                    overlayShape: SliderComponentShape.noOverlay,
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 9),
                  ),
                  child: Slider(
                    value: settings.masterVolume,
                    min: 0,
                    max: 1,
                    onChanged: (v) =>
                        settings.update((s) => s.masterVolume = v),
                  ),
                ),
              ),
              const Icon(Icons.volume_up_rounded,
                  size: 20, color: Color(0xFF333333)),
              const SizedBox(width: 10),
              SizedBox(
                width: 38,
                child: Text(
                  '$pct%',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 13,
                    color: accent,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── Bottom bar ─────────────────────────────────────────────────────────────

class _BottomBar extends StatelessWidget {
  final bool playing;
  final bool randomize;
  final Color accent;
  final bool hasLayers;
  final VoidCallback onSettings;
  final VoidCallback onImport;
  final VoidCallback onImportPack;
  final VoidCallback onLaunchVisualizer;
  final VoidCallback onPlayPause;
  final VoidCallback onRandomize;
  final VoidCallback onReshuffle;

  const _BottomBar({
    required this.playing,
    required this.randomize,
    required this.accent,
    required this.hasLayers,
    required this.onSettings,
    required this.onImport,
    required this.onImportPack,
    required this.onLaunchVisualizer,
    required this.onPlayPause,
    required this.onRandomize,
    required this.onReshuffle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF0D0D0D),
        border: Border(top: BorderSide(color: Color(0xFF1A1A1A))),
      ),
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _NavBtn(
              icon: Icons.settings_rounded,
              tooltip: 'Settings',
              onTap: onSettings),
          const SizedBox(width: 14),
          _NavBtn(
              icon: Icons.folder_open_rounded,
              tooltip: 'Import folder',
              onTap: onImport),
          const SizedBox(width: 14),
          _NavBtn(
              icon: Icons.unarchive_outlined,
              tooltip: 'Import pack',
              onTap: onImportPack),
          const Spacer(),
          _PlayButton(
              playing: playing,
              enabled: hasLayers,
              accent: accent,
              onTap: onPlayPause),
          const Spacer(),
          _NavBtn(
            icon: Icons.casino_rounded,
            tooltip: randomize
                ? 'Random in/out: ON'
                : 'Random in/out: OFF',
            color: randomize ? accent : null,
            onTap: onRandomize,
          ),
          const SizedBox(width: 14),
          _NavBtn(
              icon: Icons.restart_alt_rounded,
              tooltip: 'Reshuffle all',
              enabled: hasLayers,
              onTap: onReshuffle),
          const SizedBox(width: 14),
          _NavBtn(
              icon: Icons.equalizer_rounded,
              tooltip: 'Open Visualizer',
              onTap: onLaunchVisualizer),
        ],
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  final bool playing;
  final bool enabled;
  final Color accent;
  final VoidCallback onTap;

  const _PlayButton({
    required this.playing,
    required this.enabled,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 70,
        height: 70,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: enabled ? accent : const Color(0xFF181818),
          boxShadow: enabled
              ? [
                  BoxShadow(
                      color: accent.withAlpha(55),
                      blurRadius: 20,
                      spreadRadius: 2)
                ]
              : null,
        ),
        child: Icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          color: enabled ? Colors.black : const Color(0xFF252525),
          size: 36,
        ),
      ),
    );
  }
}

class _NavBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color? color;
  final bool enabled;
  final VoidCallback? onTap;

  const _NavBtn({
    required this.icon,
    required this.tooltip,
    this.color,
    this.enabled = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = !enabled
        ? const Color(0xFF252525)
        : (color ?? const Color(0xFF5A5A5A));
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Center(child: Icon(icon, size: 22, color: c)),
        ),
      ),
    );
  }
}

// ── Layer card ─────────────────────────────────────────────────────────────

/// One layer in the LAYERS tab: play/pause, skip, volume, the clip list, and an
/// "add files" action. Rebuilds itself off the layer via [ListenableBuilder].
class _LayerCard extends StatelessWidget {
  final AudioLayer layer;
  final Color accent;
  final VoidCallback onRemove;

  const _LayerCard({
    super.key,
    required this.layer,
    required this.accent,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: layer,
      builder: (ctx, _) {
        final playing = layer.isPlaying;
        final current = layer.currentPath;
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: playing
                  ? accent.withAlpha(45)
                  : const Color(0xFF1C1C1C),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        playing
                            ? Icons.pause_circle_filled_rounded
                            : Icons.play_circle_filled_rounded,
                        color: playing
                            ? accent
                            : const Color(0xFF2E2E2E),
                        size: 32,
                      ),
                      onPressed: layer.hasFiles
                          ? () => playing
                              ? layer.pause()
                              : layer.play()
                          : null,
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.skip_next_rounded,
                        color: playing
                            ? accent.withAlpha(190)
                            : const Color(0xFF2A2A2A),
                        size: 24,
                      ),
                      tooltip: 'Skip — fade to a new random clip',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                          minWidth: 32, minHeight: 32),
                      onPressed: playing ? () => layer.skip() : null,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(layer.name,
                              style: TextStyle(
                                color: playing
                                    ? Colors.white
                                    : Colors.white60,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.3,
                              )),
                          const SizedBox(height: 2),
                          _nowPlayingWidget(playing, current),
                        ],
                      ),
                    ),
                    if (layer.filePaths.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E1E),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text('${layer.filePaths.length}',
                            style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFF505050),
                                letterSpacing: 0.5)),
                      ),
                      const SizedBox(width: 4),
                    ],
                    InkWell(
                      onTap: onRemove,
                      borderRadius: BorderRadius.circular(20),
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.close_rounded,
                            size: 16,
                            color: Color(0xFF2E2E2E)),
                      ),
                    ),
                  ],
                ),
              ),

              // Volume
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 2),
                child: Row(
                  children: [
                    const Icon(Icons.volume_down_rounded,
                        size: 14, color: Color(0xFF2A2A2A)),
                    Expanded(
                      child: SliderTheme(
                        data: SliderThemeData(
                          trackHeight: 2,
                          activeTrackColor: playing
                              ? accent
                              : const Color(0xFF2A2A2A),
                          inactiveTrackColor: const Color(0xFF1A1A1A),
                          thumbColor: playing
                              ? accent
                              : const Color(0xFF3A3A3A),
                          thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5),
                          overlayShape:
                              SliderComponentShape.noOverlay,
                        ),
                        child: Slider(
                          value: layer.volume,
                          min: 0,
                          max: 1,
                          onChanged: (v) => layer.setVolume(v),
                        ),
                      ),
                    ),
                    const Icon(Icons.volume_up_rounded,
                        size: 14, color: Color(0xFF2A2A2A)),
                  ],
                ),
              ),

              // File list
              if (layer.filePaths.isNotEmpty) ...[
                Divider(color: _divider, height: 1),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding:
                        const EdgeInsets.fromLTRB(10, 4, 4, 4),
                    itemCount: layer.filePaths.length,
                    itemBuilder: (ctx2, i) {
                      final path = layer.filePaths[i];
                      final active = current == path;
                      return SizedBox(
                        height: 28,
                        child: Row(
                          children: [
                            Icon(
                              active
                                  ? Icons.graphic_eq_rounded
                                  : Icons.music_note_rounded,
                              size: 11,
                              color: active
                                  ? accent
                                  : const Color(0xFF2E2E2E),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _fileName(path),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: active
                                      ? accent
                                      : const Color(0xFF555555),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            InkWell(
                              onTap: () => layer.removeFile(i),
                              borderRadius:
                                  BorderRadius.circular(12),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                child: Icon(Icons.close_rounded,
                                    size: 11,
                                    color: Color(0xFF2E2E2E)),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],

              // Add files
              InkWell(
                onTap: () => _pickFiles(context),
                child: const Padding(
                  padding: EdgeInsets.fromLTRB(14, 6, 14, 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded,
                          size: 14, color: Color(0xFF3A3A3A)),
                      SizedBox(width: 4),
                      Text('Add files',
                          style: TextStyle(
                              fontSize: 11,
                              color: Color(0xFF3A3A3A),
                              letterSpacing: 0.3)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _nowPlayingWidget(bool playing, String? path) {
    if (path == null) {
      return Text(layer.hasFiles ? 'ready' : 'no files',
          style: const TextStyle(
              color: Color(0xFF2E2E2E), fontSize: 11));
    }
    return Text(
      _fileName(path),
      style: TextStyle(
        fontSize: 11,
        color: playing
            ? accent.withAlpha(150)
            : const Color(0xFF3A3A3A),
        letterSpacing: 0.1,
      ),
      overflow: TextOverflow.ellipsis,
    );
  }

  Future<void> _pickFiles(BuildContext context) async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: _audioExts.toList(),
    );
    if (result != null) {
      final paths = result.paths.whereType<String>().toList();
      if (paths.isNotEmpty) await layer.addFiles(paths);
    }
  }
}
