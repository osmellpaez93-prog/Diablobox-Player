import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'library.dart';
import 'models.dart';
import 'stats.dart';

final GlobalKey<NavigatorState> rootNavKey = GlobalKey<NavigatorState>();

class PlayerItem {
  final String url;
  final String title;
  final bool isLive;
  final String? progressKey;
  final String poster;
  final String ext;
  final MediaRef? favRef;
  final Future<List<EpgEntry>> Function()? epg;
  const PlayerItem(this.url, this.title,
      {this.isLive = false, this.progressKey, this.poster = '', this.ext = '', this.favRef, this.epg});
}

enum BufferProfile { live, vod, unstable }

class PlaybackController extends ChangeNotifier {
  PlaybackController._();
  static final PlaybackController instance = PlaybackController._();

  Player? player;
  VideoController? controller;
  List<PlayerItem> items = [];
  int index = 0;
  bool minimized = false;
  List<EpgEntry> epg = const [];
  bool autoAdvance = true;

  bool _resumed = false;
  int _lastSave = 0;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<PlayerLog>? _logSub;
  StreamSubscription<Duration>? _resumeSub;
  Timer? _statsTimer;

  BufferProfile _profile = BufferProfile.vod;
  int _readaheadSecs = 8;
  int _cacheMB = 32;

  int _generation = 0;
  int _reconnectAttempts = 0;
  bool _reconnecting = false;
  bool get reconnecting => _reconnecting;
  int get reconnectAttempts => _reconnectAttempts;
  Timer? _reconnectTimer;
  Timer? _stallTimer;
  Timer? _recoverTimer;
  Duration _resumePos = Duration.zero;

  // Decode-error recovery (audio): keep video alive, silence if needed.
  int _decodeErrors = 0;
  bool _audioDisabled = false;
  bool get audioDisabled => _audioDisabled;

  // Video-health watchdog: audio playing but 0 video frames → auto fallback.
  Timer? _videoWatch;
  int _videoFallbackStep = 0;
  int _videoWatchTicks = 0;

  static const int _maxReconnectAttempts = 5;
  static const List<Duration> _backoff = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 6),
    Duration(seconds: 8),
  ];

  final List<String> _diagnostics = [];
  List<String> get diagnostics => List.unmodifiable(_diagnostics);
  void _diag(String event) {
    final line = '${DateTime.now().toIso8601String()} | $event';
    _diagnostics.add(line);
    if (_diagnostics.length > 200) _diagnostics.removeAt(0);
    debugPrint('[Playback] $event');
  }

  bool get hasMedia => player != null && items.isNotEmpty;
  PlayerItem get item => items[index];
  bool get isLive => hasMedia && item.isLive;
  bool get hasNext => index < items.length - 1;
  bool get hasPrev => index > 0;

  void setProfile(BufferProfile p) {
    _profile = p;
    _readaheadSecs = switch (p) {
      BufferProfile.live => 1,
      BufferProfile.vod => 4,
      BufferProfile.unstable => 8,
    };
    _diag('profile=${p.name} readahead=${_readaheadSecs}s cache=${_cacheMB}MB');
    _applyBuffering();
  }

  void tuneBuffering({int? readaheadSecs, int? cacheMB}) {
    if (readaheadSecs != null) _readaheadSecs = readaheadSecs.clamp(2, 60);
    if (cacheMB != null) _cacheMB = cacheMB.clamp(8, 256);
    _diag('tune readahead=${_readaheadSecs}s cache=${_cacheMB}MB');
    _applyBuffering();
  }

  void open(List<PlayerItem> newItems, int i) {
    if (newItems.isEmpty) return;
    _generation++;
    _cancelPendingReconnect();
    _reconnectAttempts = 0;
    _reconnecting = false;
    _decodeErrors = 0;
    _audioDisabled = false;
    if (player == null) {
      // logLevel warn: mpv informa aquí de errores HTTP (401/403/404), fallos de
      // apertura, etc. Si hace falta más detalle, cambia a MPVLogLevel.v.
      player = Player(configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
      controller = VideoController(player!);
      _posSub = player!.stream.position.listen(_onPosition);
      _completedSub = player!.stream.completed.listen(_onCompleted);
      _bufferingSub = player!.stream.buffering.listen(_onBuffering);
      _errorSub = player!.stream.error.listen(_onError);
      _logSub = player!.stream.log.listen(_onMpvLog);
      _statsTimer = Timer.periodic(const Duration(seconds: 15), (_) => _tickStats());
    }
    _profile = newItems[i].isLive ? BufferProfile.live : BufferProfile.vod;
    _readaheadSecs = _profile == BufferProfile.live ? 1 : 4;
    items = newItems;
    index = i.clamp(0, newItems.length - 1);
    minimized = false;
    _openCurrent();
    notifyListeners();
  }

  void go(int i) {
    if (i < 0 || i >= items.length) return;
    _generation++;
    _cancelPendingReconnect();
    _reconnectAttempts = 0;
    _reconnecting = false;
    _decodeErrors = 0;
    _audioDisabled = false;
    index = i;
    _openCurrent();
    notifyListeners();
  }

  void cancelAutoAdvance() {
    autoAdvance = false;
    notifyListeners();
  }

  void _openCurrent() {
    _resumed = false;
    autoAdvance = true;
    epg = const [];
    _diag('open ${item.isLive ? "LIVE" : "VOD"} "${item.title}" ext=${item.ext}');
    player!.open(Media(item.url, httpHeaders: const {'User-Agent': 'VLC/3.0.20 LibVLC/3.0.20'}));
    _applyBuffering();
    _armVideoWatch();
    if (item.favRef != null) Library.instance.addRecent(item.favRef!);
    _loadEpg();
  }

  Future<void> _setProp(String k, String v) async {
    final platform = player?.platform;
    if (platform == null) return;
    try {
      await (platform as dynamic).setProperty(k, v);
    } catch (_) {/* propiedad no soportada */}
  }

    void _applyBuffering() {
    if (player == null) return;
    final live = isLive;
    _setProp('cache', live ? 'no' : 'yes');
    _setProp('demuxer-readahead-secs', live ? '1' : '$_readaheadSecs');
    _setProp('demuxer-max-bytes', live ? '8MiB' : '${_cacheMB}MiB');
    _setProp('demuxer-max-back-bytes', live ? '0MiB' : '${(_cacheMB ~/ 2)}MiB');
    _setProp('demuxer-cache-wait', 'no');
    _setProp('cache-pause', live ? 'no' : 'yes');
    _setProp('cache-pause-wait', '1');
    _setProp('network-timeout', '15');
    _setProp('demuxer-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=4');
    _setProp('hwdec', 'auto-copy');
    _setProp('audio-fallback-to-null', 'yes');
  }

  // Mensajes de mpv (errores HTTP, fallos de apertura…). Se sanean las URLs
  // para no dejar credenciales en los logs.
  void _onMpvLog(PlayerLog l) {
    final text = l.text.trim().replaceAll(RegExp(r'https?://\S+'), '[url]');
    if (text.isEmpty) return;
    _diag('mpv[${l.level}/${l.prefix}] $text');
  }

  // ── Video-health watchdog (automatic) ────────────────────────────────────
  // IMPORTANTE: solo actúa cuando el stream YA entrega datos (hay posición o
  // pista de vídeo) y aun así no hay frames. Antes se disparaba a los 5 s aunque
  // el stream siguiera abriéndose: cambiaba hwdec y hacía seek en plena
  // apertura, lo que empeoraba el problema.
  void _armVideoWatch() {
    _videoWatch?.cancel();
    _videoFallbackStep = 0;
    _videoWatchTicks = 0;
    _videoWatch = Timer(const Duration(seconds: 8), _checkVideo);
  }

  void _checkVideo() {
    final p = player;
    if (p == null || !hasMedia) return;
    _videoWatchTicks++;

    // width/height son int? en media_kit 1.2.6 → null = aún sin frames.
    final w = p.state.width ?? 0;
    final h = p.state.height ?? 0;
    if (w > 0 && h > 0) return; // video healthy → stop watching

    final hasVideoTrack = p.state.tracks.video.any((t) => t.id != 'auto' && t.id != 'no');
    final flowing = p.state.position > const Duration(seconds: 2) || hasVideoTrack;

    // Todavía abriendo / bufferizando / sin datos: NO tocar el decodificador.
    if (p.state.buffering || !p.state.playing || !flowing) {
      if (_videoWatchTicks < 10) {
        _videoWatch = Timer(const Duration(seconds: 3), _checkVideo);
      } else {
        _diag('stream not delivering data (no tracks, no position) after ~35s');
      }
      return;
    }

    _videoFallbackStep++;
    if (_videoFallbackStep == 1) {
      _diag('no video frames → software decode (hwdec=no)');
      _setProp('hwdec', 'no');
      _reinitVideo();
    } else if (_videoFallbackStep == 2) {
      _diag('still no video → retry hwdec=auto-copy');
      _setProp('hwdec', 'auto-copy');
      _reinitVideo();
    } else {
      _diag('video absent after fallbacks; leaving as-is');
      return;
    }
    _videoWatch = Timer(const Duration(seconds: 4), _checkVideo);
  }

  /// Force the decoder to re-initialize at the current position.
  void _reinitVideo() {
    final p = player;
    if (p == null) return;
    if (p.state.position > Duration.zero) p.seek(p.state.position);
  }

  void _onBuffering(bool buffering) {
    if (player == null) return;
    if (buffering) {
      _stallTimer?.cancel();
      final limit = isLive ? const Duration(seconds: 12) : const Duration(seconds: 20);
      _stallTimer = Timer(limit, () {
        _diag('stall detected (${limit.inSeconds}s) gen=$_generation');
        _scheduleReconnect('stall');
      });
    } else {
      _stallTimer?.cancel();
      if (_reconnecting) _confirmRecovery();
    }
  }

  // "buffering=false" también llega nada más empezar a abrir un stream, sin que
  // haya datos. Antes eso se tomaba como "recuperado" y ponía los intentos a 0,
  // de modo que el bucle de reconexión (#1, #1, #1…) nunca llegaba al límite.
  // Ahora se comprueba pasados unos segundos que realmente hay datos.
  void _confirmRecovery() {
    _recoverTimer?.cancel();
    final gen = _generation;
    _recoverTimer = Timer(const Duration(seconds: 4), () {
      final p = player;
      if (p == null || gen != _generation || !_reconnecting) return;
      if (p.state.buffering) return; // el stall timer se encarga
      final alive = p.state.position > Duration.zero || (p.state.width ?? 0) > 0;
      if (alive) {
        _diag('recovered');
        _reconnecting = false;
        _reconnectAttempts = 0;
        _decodeErrors = 0;
        notifyListeners();
      } else {
        _diag('no data after reconnect');
        _reconnecting = false;
        _scheduleReconnect('no-data');
      }
    });
  }

  void _onError(String e) {
    final safe = e.replaceAll(RegExp(r'https?://\S+'), '[url]');
    final lower = safe.toLowerCase();
    final isDecode = lower.contains('decoding') || lower.contains('decode') || lower.contains('codec');

    if (isDecode) {
      _decodeErrors++;
      _diag('decode error #$_decodeErrors: $safe');
      _setProp('audio-fallback-to-null', 'yes');
      if (lower.contains('video')) {
        _setProp('hwdec', 'no');
        _diag('hwdec disabled (video decode failure)');
        _reinitVideo();
      } else if (_decodeErrors >= 2 && !_audioDisabled) {
        _audioDisabled = true;
        _diag('disabling audio track (persistent audio decode failure)');
        player?.setAudioTrack(AudioTrack.no());
        notifyListeners();
      }
      return; // never reconnect on decode errors
    }

    _diag('error: $safe');
    _scheduleReconnect('error');
  }

  void _onCompleted(bool done) {
    if (!done) return;
    if (!isLive && hasNext && autoAdvance) {
      go(index + 1);
    } else if (isLive) {
      _scheduleReconnect('live-ended');
    }
  }

  void _scheduleReconnect(String reason) {
    final gen = _generation;
    if (_reconnecting) return;
    if (_reconnectAttempts >= _maxReconnectAttempts) {
      _diag('give up after $_reconnectAttempts attempts ($reason)');
      return;
    }
    _reconnecting = true;
    _reconnectAttempts++;
    final delay = _backoff[(_reconnectAttempts - 1).clamp(0, _backoff.length - 1)];
    _diag('reconnect #$_reconnectAttempts in ${delay.inSeconds}s ($reason)');
    notifyListeners();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () {
      if (gen != _generation) return;
      _doReconnect();
    });
  }

  void _doReconnect() {
    final p = player;
    if (p == null || !hasMedia) return;
    _resumePos = isLive ? Duration.zero : p.state.position;
    p.open(Media(item.url, httpHeaders: const {'User-Agent': 'VLC/3.0.20 LibVLC/3.0.20'}));
    _applyBuffering();
    _armVideoWatch();
    if (!isLive) {
      _resumeSub?.cancel();
      _resumeSub = p.stream.duration.listen((d) {
        if (d > Duration.zero && _reconnecting) {
          p.seek(_resumePos);
          _resumeSub?.cancel();
          _resumeSub = null;
        }
      });
    }
  }

  void _cancelPendingReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _stallTimer?.cancel();
    _stallTimer = null;
    _recoverTimer?.cancel();
    _recoverTimer = null;
    _resumeSub?.cancel();
    _resumeSub = null;
    _videoWatch?.cancel();
    _videoWatch = null;
  }

  void _loadEpg() {
    final fetch = item.epg;
    if (fetch == null) return;
    final forItem = item;
    fetch().then((list) {
      if (player != null && items.isNotEmpty && item == forItem) {
        epg = list;
        notifyListeners();
      }
    }).catchError((_) {});
  }

  EpgEntry? get epgNow {
    for (final e in epg) {
      if (e.isNow) return e;
    }
    return epg.isNotEmpty ? epg.first : null;
  }

  EpgEntry? get epgNext {
    final now = epgNow;
    if (now == null) return null;
    final i = epg.indexOf(now);
    return (i >= 0 && i + 1 < epg.length) ? epg[i + 1] : null;
  }

  void _onPosition(Duration pos) {
    if (player == null || isLive || item.progressKey == null) return;
    final dur = player!.state.duration;
    if (dur.inSeconds <= 0) return;
    if (!_resumed) {
      _resumed = true;
      final saved = Library.instance.progress[item.progressKey];
      if (saved != null && saved.position > 10 && saved.position < dur.inSeconds * 0.95) {
        player!.seek(Duration(seconds: saved.position));
      }
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastSave > 5000) {
      _lastSave = now;
      persistProgress();
    }
  }

  void _tickStats() {
    if (player == null || items.isEmpty || !(player!.state.playing)) return;
    final kind = isLive ? 'live' : ((item.progressKey?.startsWith('ep:') ?? false) ? 'series' : 'movie');
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final day = '${now.year}-${two(now.month)}-${two(now.day)}';
    WatchStats.instance.add(
      seconds: 15,
      kind: kind,
      cat: item.favRef?.cat ?? '',
      titleKey: item.favRef?.key ?? item.progressKey ?? '',
      day: day,
    );
  }

  void persistProgress() {
    if (player == null || isLive || item.progressKey == null) return;
    final dur = player!.state.duration, pos = player!.state.position;
    if (dur.inSeconds <= 0) return;
    Library.instance.saveProgress(Progress(
      key: item.progressKey!,
      title: item.title,
      poster: item.poster,
      url: item.url,
      ext: item.ext,
      position: pos.inSeconds,
      duration: dur.inSeconds,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  void minimize() {
    if (!hasMedia) return;
    minimized = true;
    notifyListeners();
  }

  void expand() {
    minimized = false;
    notifyListeners();
  }

  void stop() {
    _generation++;
    _cancelPendingReconnect();
    persistProgress();
    _posSub?.cancel();
    _posSub = null;
    _completedSub?.cancel();
    _completedSub = null;
    _bufferingSub?.cancel();
    _bufferingSub = null;
    _errorSub?.cancel();
    _errorSub = null;
    _logSub?.cancel();
    _logSub = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _reconnecting = false;
    _reconnectAttempts = 0;
    _decodeErrors = 0;
    _audioDisabled = false;
    player?.dispose();
    player = null;
    controller = null;
    items = [];
    index = 0;
    epg = const [];
    minimized = false;
    notifyListeners();
  }
}