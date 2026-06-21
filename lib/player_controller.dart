import 'package:flutter/foundation.dart';
import 'app_settings.dart';
import 'audio_layer.dart';
import 'pack_format.dart';

/// Owns the set of [AudioLayer]s and coordinates whole-mix actions.
///
/// It subscribes to every layer (and to [AppSettings]) and re-broadcasts their
/// changes as its own, so the UI can rebuild off a single listenable. The
/// per-clip procedural logic lives in [AudioLayer]; this class only fans
/// commands out across layers and manages the session as a whole.
class PlayerController extends ChangeNotifier {
  final AppSettings settings;
  final List<AudioLayer> _layers = [];

  /// Ever-increasing suffix for default layer names / ids; never reset so ids
  /// stay unique across removals within a session.
  int _counter = 0;

  /// Cover image shown behind the preview, set when a pack is loaded.
  String? coverImagePath;

  PlayerController({required this.settings}) {
    settings.addListener(_onSettings);
  }

  List<AudioLayer> get layers => List.unmodifiable(_layers);
  bool get anyPlaying => _layers.any((l) => l.isPlaying);

  void _onSettings() {
    for (final l in _layers) {
      l.applyMasterVolume();
    }
    notifyListeners();
  }

  AudioLayer addLayer({String? name}) {
    _counter++;
    final layer = AudioLayer(
      id: 'layer_$_counter',
      name: name ?? 'Layer $_counter',
      settings: settings,
    );
    layer.addListener(_onLayer);
    _layers.add(layer);
    notifyListeners();
    return layer;
  }

  void _onLayer() => notifyListeners();

  void removeLayer(String id) {
    final i = _layers.indexWhere((l) => l.id == id);
    if (i < 0) return;
    final layer = _layers.removeAt(i);
    layer.removeListener(_onLayer);
    layer.dispose();
    notifyListeners();
  }

  void clearCover() {
    coverImagePath = null;
    notifyListeners();
  }

  void clearAll() {
    for (final l in _layers) {
      l.removeListener(_onLayer);
      l.dispose();
    }
    _layers.clear();
    coverImagePath = null;
    notifyListeners();
  }

  Future<void> loadFromPack(PackImportResult result) async {
    clearAll();
    if (result.settings != null) {
      settings.applyJson(result.settings!);
    }
    coverImagePath = result.coverImagePath;
    for (final packed in result.layers) {
      _counter++;
      final layer = AudioLayer(
        id: 'layer_$_counter',
        name: packed.name,
        settings: settings,
      );
      await layer.setVolume(packed.volume);
      await layer.addFiles(packed.filePaths);
      layer.addListener(_onLayer);
      _layers.add(layer);
    }
    notifyListeners();
  }

  Future<void> reshuffleAll() async {
    for (final l in _layers) { await l.reshuffle(); }
  }

  Future<void> playAll() async {
    for (final l in _layers) { await l.play(); }
  }

  Future<void> pauseAll() async {
    for (final l in _layers) { await l.pause(); }
  }

  @override
  void dispose() {
    settings.removeListener(_onSettings);
    for (final l in _layers) {
      l.removeListener(_onLayer);
      l.dispose();
    }
    super.dispose();
  }
}
