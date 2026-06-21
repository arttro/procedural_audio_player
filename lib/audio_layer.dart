import 'dart:async';
import 'dart:math';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'app_settings.dart';

/// One independent voice in the mix.
///
/// A layer owns a single [AudioPlayer] and a pool of audio files. While playing
/// it walks a shuffled queue of that pool, fading each clip in and out, and —
/// when randomization is enabled in [AppSettings] — playing a random slice of
/// each clip with random pauses in between. The result never repeats the same
/// way twice. Layers are fully independent: pausing or skipping one does not
/// touch any other.
class AudioLayer extends ChangeNotifier {
  final String id;
  final String name;
  final AppSettings _s;
  final AudioPlayer _player;

  /// The full pool of clips for this layer.
  final List<String> _filePaths = [];

  /// A "shuffle bag": [_filePaths] shuffled into a play order. Every clip plays
  /// once per cycle before any repeats; the bag is reshuffled when exhausted.
  List<String> _shuffledQueue = [];
  int _queueIndex = 0;

  double _volume = 0.8;
  bool _isPlaying = false;

  /// True while we are deliberately ending a clip early (random cut or skip), so
  /// the natural `onPlayerComplete` handler doesn't also try to advance.
  bool _manuallyEnding = false;
  String? _currentPath;

  StreamSubscription? _completeSub;
  StreamSubscription<Duration>? _durationSub;
  Timer? _fadeInTimer;
  Timer? _fadeOutTimer;
  Timer? _clipEndTimer;
  Timer? _pauseTimer;

  /// Monotonic id for the "current clip attempt". Every async callback (fade,
  /// clip-end, pause, duration) captures the token live at scheduling time and
  /// bails if it no longer matches — so a state change (skip/pause/reshuffle/
  /// remove) instantly invalidates all stale callbacks. This is what keeps the
  /// overlapping timers race-free.
  int _playToken = 0;

  AudioLayer({required this.id, required this.name, required AppSettings settings})
      : _s = settings,
        _player = AudioPlayer() {
    _player.setVolume(_effectiveVol);
    _completeSub = _player.onPlayerComplete.listen((_) {
      if (_isPlaying && !_manuallyEnding) _advanceAndPlay();
    });
  }

  double get _effectiveVol => (_volume * _s.masterVolume).clamp(0.0, 1.0);

  List<String> get filePaths => List.unmodifiable(_filePaths);
  double get volume => _volume;
  bool get hasFiles => _filePaths.isNotEmpty;
  bool get isPlaying => _isPlaying;
  String? get currentPath => _currentPath;

  void _buildShuffledQueue() {
    _shuffledQueue = List.from(_filePaths)..shuffle();
    _queueIndex = 0;
  }

  void _cancelAll() {
    _durationSub?.cancel(); _durationSub = null;
    _fadeInTimer?.cancel(); _fadeInTimer = null;
    _fadeOutTimer?.cancel(); _fadeOutTimer = null;
    _clipEndTimer?.cancel(); _clipEndTimer = null;
    _pauseTimer?.cancel(); _pauseTimer = null;
  }

  // ── Fade helpers ──────────────────────────────────────────────────────────

  void _fadeIn() {
    final dms = _s.fadeInMs;
    if (dms <= 0) { _player.setVolume(_effectiveVol); return; }
    _fadeInTimer?.cancel();
    _player.setVolume(0);
    const steps = 20;
    final stepMs = max(16, dms ~/ steps);
    int step = 0;
    _fadeInTimer = Timer.periodic(Duration(milliseconds: stepMs), (t) {
      step++;
      _player.setVolume((_effectiveVol * step / steps).clamp(0.0, _effectiveVol));
      if (step >= steps) t.cancel();
    });
  }

  void _fadeOut(VoidCallback onDone) {
    final dms = _s.fadeOutMs;
    if (dms <= 0) { _player.setVolume(0); onDone(); return; }
    _fadeInTimer?.cancel(); _fadeInTimer = null;
    _fadeOutTimer?.cancel();
    const steps = 20;
    final stepMs = max(16, dms ~/ steps);
    final fromVol = _effectiveVol;
    int step = 0;
    _fadeOutTimer = Timer.periodic(Duration(milliseconds: stepMs), (t) {
      step++;
      final frac = 1.0 - (step / steps);
      _player.setVolume((fromVol * frac).clamp(0.0, fromVol));
      if (step >= steps) { t.cancel(); onDone(); }
    });
  }

  // ── Playback core ─────────────────────────────────────────────────────────

  Future<void> _playCurrentClip() async {
    _cancelAll();
    _manuallyEnding = false;
    if (!_isPlaying || _shuffledQueue.isEmpty) return;

    _currentPath = _shuffledQueue[_queueIndex];
    final token = ++_playToken;

    // Listen for duration before play so we never miss the event
    _durationSub = _player.onDurationChanged.listen((dur) {
      _durationSub?.cancel(); _durationSub = null;
      if (_playToken == token && _isPlaying) _scheduleEnd(dur, token);
    });

    await _player.play(DeviceFileSource(_currentPath!));
    _fadeIn();
    notifyListeners();
  }

  void _scheduleEnd(Duration total, int token) {
    final totalMs = total.inMilliseconds;
    if (totalMs < 500) return;

    final rng = Random();
    int inMs = 0;
    int playMs;

    if (_s.randomizeTime) {
      final maxIn = (totalMs * _s.maxStartFraction).toInt();
      inMs = maxIn > 0 ? rng.nextInt(maxIn) : 0;
      final remaining = totalMs - inMs;
      final minPlay = (remaining * _s.minPlayFraction).toInt().clamp(300, remaining);
      final maxPlay = (remaining * _s.maxPlayFraction).toInt().clamp(minPlay, remaining);
      playMs = minPlay + (maxPlay > minPlay ? rng.nextInt(maxPlay - minPlay) : 0);
      _player.seek(Duration(milliseconds: inMs));
    } else {
      playMs = totalMs;
    }

    final fadeMs = _s.fadeOutMs;
    final fadeStart = playMs - fadeMs;

    if (fadeMs > 0 && fadeStart > 0) {
      // Schedule fade-out before clip end
      _clipEndTimer = Timer(Duration(milliseconds: fadeStart), () {
        if (_playToken != token || !_isPlaying) return;
        _manuallyEnding = true;
        _fadeOut(() {
          if (_playToken != token || !_isPlaying) return;
          _player.stop();
          _advanceAndPlay();
        });
      });
    } else if (_s.randomizeTime && playMs < totalMs) {
      // No fade but still need to cut at random end point
      _clipEndTimer = Timer(Duration(milliseconds: playMs), () {
        if (_playToken != token || !_isPlaying) return;
        _manuallyEnding = true;
        _player.stop();
        _advanceAndPlay();
      });
    }
    // else: natural clip end → onPlayerComplete handles it
  }

  void _advanceQueue() {
    _queueIndex++;
    if (_queueIndex >= _shuffledQueue.length) _buildShuffledQueue();
  }

  Future<void> _advanceAndPlay() async {
    _cancelAll();
    _manuallyEnding = false;
    if (!_isPlaying) return;
    _advanceQueue();

    if (_s.randomPauses) {
      final min = _s.minPauseMs;
      final max_ = _s.maxPauseMs;
      final pauseMs = min + (max_ > min ? Random().nextInt(max_ - min) : 0);
      _pauseTimer = Timer(Duration(milliseconds: pauseMs), () {
        if (_isPlaying) _playCurrentClip();
      });
      return;
    }

    await _playCurrentClip();
  }

  // ── Public API ────────────────────────────────────────────────────────────

  Future<void> addFiles(List<String> paths) async {
    if (paths.isEmpty) return;
    _filePaths.addAll(paths);
    notifyListeners();
  }

  Future<void> removeFile(int index) async {
    if (index < 0 || index >= _filePaths.length) return;
    final removed = _filePaths.removeAt(index);
    _shuffledQueue.remove(removed);
    if (_currentPath == removed && _isPlaying) {
      await _advanceAndPlay();
    } else if (_filePaths.isEmpty) {
      _cancelAll();
      await _player.stop();
      _isPlaying = false;
      _currentPath = null;
      _shuffledQueue.clear();
      _queueIndex = 0;
    }
    notifyListeners();
  }

  Future<void> reshuffle() async {
    if (!hasFiles) return;
    _cancelAll();
    _manuallyEnding = false;
    _buildShuffledQueue();
    if (_isPlaying) {
      await _player.stop();
      await _playCurrentClip();
    } else {
      _currentPath = null;
      notifyListeners();
    }
  }

  /// Fade out the current clip and immediately switch to a new random clip
  /// from this layer. Bypasses any pending random pause so the change feels
  /// instant. No-op unless the layer is currently playing.
  Future<void> skip() async {
    if (!hasFiles || !_isPlaying) return;
    final oldPath = _currentPath;
    // Invalidate any scheduled clip-end / fade callbacks tied to the old clip.
    final token = ++_playToken;
    _cancelAll();
    _manuallyEnding = true;
    _fadeOut(() {
      if (_playToken != token || !_isPlaying) return;
      _player.stop();
      _advanceQueue();
      // Avoid landing on the same clip we just skipped when alternatives exist.
      if (_shuffledQueue.length > 1 && _shuffledQueue[_queueIndex] == oldPath) {
        _advanceQueue();
      }
      _playCurrentClip();
    });
  }

  Future<void> play() async {
    if (!hasFiles) return;
    _isPlaying = true;
    // Only resume if we have an actual clip loaded — a reshuffle while paused
    // sets _currentPath to null, which means we must start fresh.
    if (_player.state == PlayerState.paused && _currentPath != null) {
      await _player.resume();
      notifyListeners();
      return;
    }
    _buildShuffledQueue();
    await _playCurrentClip();
  }

  Future<void> pause() async {
    _cancelAll();
    _manuallyEnding = false;
    _isPlaying = false;
    await _player.pause();
    notifyListeners();
  }

  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    await _player.setVolume(_effectiveVol);
    notifyListeners();
  }

  void applyMasterVolume() {
    _player.setVolume(_effectiveVol);
  }

  @override
  void dispose() {
    _cancelAll();
    _completeSub?.cancel();
    _player.dispose();
    super.dispose();
  }
}
