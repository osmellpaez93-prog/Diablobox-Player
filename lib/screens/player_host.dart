import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:window_manager/legacy.dart';
import '../library.dart';
import '../pip.dart';
import '../playback.dart';
import '../session.dart';
import '../split.dart';
import '../services/open_subtitles_service.dart';
import '../gamepad/gamepad_service.dart';
import '../gamepad/on_screen_keyboard.dart';
import '../widgets.dart';
import 'split_picker.dart';
import '../theme.dart';

/// The one and only player view — a persistent app-level overlay. A single
/// [Video] (never recreated) animates between full-screen and a docked mini, so
/// playback is continuous and there's never a second video surface (which races
/// / crashes libmpv on desktop).
class PlayerHost extends StatefulWidget {
  const PlayerHost({super.key});
  @override
  State<PlayerHost> createState() => _PlayerHostState();
}

class _PlayerHostState extends State<PlayerHost> {
  final pc = PlaybackController.instance;
  final FocusNode _focus = FocusNode();
  final FocusScopeNode _barScope = FocusScopeNode(debugLabel: 'player-bottom-bar');
  final FocusNode _skipFocus = FocusNode(debugLabel: 'skip-intro');
  final FocusNode _nextFocus = FocusNode(debugLabel: 'up-next');

  bool _controls = true;
  bool _fullscreen = false;
  bool _muted = false;
  Timer? _hideTimer;
  BoxFit _fit = BoxFit.contain;
  double _rate = 1.0;
  double _zoomScale = 1.0, _zoomStart = 1.0;
  bool _hadMedia = false;
  bool _introDismissed = false;

  bool _splitMainIsPc = true;
  SplitController get sc => SplitController.instance;

  String? _gMode;
  double _curVol = 100, _curBri = 0.5, _gAccum = 0;
  Duration _gStartPos = Duration.zero, _gSeekTarget = Duration.zero;
  double _doubleTapX = 0;

  String? _hud;
  IconData? _hudIcon;
  double? _hudValue;
  Timer? _hudTimer;

  Timer? _sleepTimer;
  int _sleepMin = 0;

  String? _panelKind;

  String? _osTitle;
  int? _osSeason;
  int? _osEpisode;

  double _subScale = 1.0;
  bool _subBg = false;
  double _subDelay = 0;

  double _savedRate = 1.0;
  bool _holding = false;

  StreamSubscription<GamepadAction>? _gpSub;

  static final bool _isDesktop =
      !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);
  static final bool _isAndroid = !kIsWeb && Platform.isAndroid;

  PlayerItem get _item => pc.item;
  bool get _isLive => pc.isLive;
  bool get _hasNext => pc.hasNext;
  bool get _hasPrev => pc.hasPrev;

  @override
  void initState() {
    super.initState();
    pc.addListener(_onPc);
    sc.addListener(_onSplit);
    Pip.instance.init();
    Pip.instance.active.addListener(_onPip);
    ScreenBrightness.instance.current.then((b) => _curBri = b).catchError((_) => _curBri = 0.5);
    _gpSub = GamepadService.instance.actions.listen(_onGamepad);
  }

  @override
  void dispose() {
    pc.removeListener(_onPc);
    sc.removeListener(_onSplit);
    _pcPlaySub?.cancel();
    _scPlaySub?.cancel();
    _gpSub?.cancel();
    Pip.instance.active.removeListener(_onPip);
    _hideTimer?.cancel();
    _hudTimer?.cancel();
    _sleepTimer?.cancel();
    _barScope.dispose();
    _skipFocus.dispose();
    _nextFocus.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onPip() {
    if (mounted) setState(() {});
  }

  void _onSplit() {
    if (mounted) setState(() {});
  }

  Player get _mainPlayer => _splitMainIsPc ? pc.player! : sc.player!;
  StreamSubscription<bool>? _pcPlaySub, _scPlaySub;

  void _applySplitAudio() {
    if (!sc.active) return;
    (_splitMainIsPc ? pc.player! : sc.player!).setVolume(_muted ? 0 : _curVol);
    (_splitMainIsPc ? sc.player! : pc.player!).setVolume(0);
  }

  void _watchSplitPlay() {
    _pcPlaySub?.cancel();
    _scPlaySub?.cancel();
    _pcPlaySub = pc.player?.stream.playing.listen((_) => _autoPromote());
    _scPlaySub = sc.player?.stream.playing.listen((_) => _autoPromote());
  }

  void _autoPromote() {
    if (!sc.active || !mounted) return;
    final mainPlaying = (_splitMainIsPc ? pc.player! : sc.player!).state.playing;
    final otherPlaying = (_splitMainIsPc ? sc.player! : pc.player!).state.playing;
    if (!mainPlaying && otherPlaying) {
      setState(() => _splitMainIsPc = !_splitMainIsPc);
      _applySplitAudio();
    }
  }

  void _swapSplit() {
    setState(() => _splitMainIsPc = !_splitMainIsPc);
    _applySplitAudio();
    _scheduleHide();
  }

  void _focusSmall() {
    final small = _splitMainIsPc ? sc.player! : pc.player!;
    setState(() => _splitMainIsPc = !_splitMainIsPc);
    _applySplitAudio();
    if (!small.state.playing) small.play();
    _scheduleHide();
  }

  Future<void> _openSplitWith(PlayerItem it) async {
    _splitMainIsPc = true;
    await sc.open(it);
    _applySplitAudio();
    _watchSplitPlay();
    setState(() {});
  }

  Future<void> _exitSplit() async {
    _pcPlaySub?.cancel();
    _scPlaySub?.cancel();
    _pcPlaySub = _scPlaySub = null;
    await sc.close();
    _splitMainIsPc = true;
    pc.player?.setVolume(_muted ? 0 : _curVol);
    if (mounted) setState(() {});
  }

  void _openSplitPicker() {
    _hideTimer?.cancel();
    _barScope.unfocus();
    setState(() {
      _controls = true;
      _panelKind = 'split';
    });
  }

  Widget _splitSmallBtn(IconData icon, VoidCallback onTap) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), shape: BoxShape.circle, border: Border.all(color: Colors.white24)),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ),
      );

  Widget _splitVideo(VideoController ctrl, Player p) => Stack(
        fit: StackFit.expand,
        children: [
          Video(
            controller: ctrl,
            controls: NoVideoControls,
            fit: BoxFit.contain,
            subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
          ),
          _bufferingDot(p),
        ],
      );

  Widget _splitStack(double w, double h) {
    final bigW = w * 0.64;
    final smallW = w - bigW;
    const dur = Duration(milliseconds: 340);
    const curve = Curves.easeOutCubic;
    final pcBig = _splitMainIsPc;
    final mainTitle = _splitMainIsPc ? _item.title : (sc.item?.title ?? '');
    final smallTitle = _splitMainIsPc ? (sc.item?.title ?? '') : _item.title;
    return MouseRegion(
      cursor: (_isDesktop && !_controls) ? SystemMouseCursors.none : MouseCursor.defer,
      onHover: _onHover,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          AnimatedPositioned(
            duration: dur,
            curve: curve,
            left: pcBig ? 0 : bigW,
            top: 0,
            width: pcBig ? bigW : smallW,
            height: h,
            child: _splitVideo(pc.controller!, pc.player!),
          ),
          AnimatedPositioned(
            duration: dur,
            curve: curve,
            left: pcBig ? bigW : 0,
            top: 0,
            width: pcBig ? smallW : bigW,
            height: h,
            child: _splitVideo(sc.controller!, sc.player!),
          ),
          Positioned(left: bigW - 1, top: 0, bottom: 0, width: 2, child: const ColoredBox(color: Colors.white24)),
          Positioned(
            left: 0,
            top: 0,
            width: bigW,
            height: h,
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _tap, child: const SizedBox.expand()),
          ),
          Positioned(left: bigW, top: 0, width: smallW, height: h, child: _smallChrome(smallTitle)),
          Positioned(
            left: 0,
            top: 0,
            width: bigW,
            height: h,
            child: AnimatedOpacity(
              opacity: _controls ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(ignoring: !_controls, child: _splitOverlay(mainTitle)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _smallChrome(String title) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focusSmall,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const Center(
              child: DecoratedBox(
                decoration: BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                child: Padding(padding: EdgeInsets.all(11), child: Icon(Icons.open_in_full_rounded, color: Colors.white, size: 22)),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 6, 4, 8),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xCC000000), Colors.transparent]),
                ),
                child: Row(children: [
                  Expanded(
                    child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
                  ),
                  const Icon(Icons.volume_off_rounded, color: Colors.white54, size: 16),
                  const SizedBox(width: 4),
                  _splitSmallBtn(Icons.close_rounded, _exitSplit),
                ]),
              ),
            ),
          ],
        ),
      );

  Widget _bufferingDot(Player p) => StreamBuilder<bool>(
        stream: p.stream.buffering,
        initialData: p.state.buffering,
        builder: (_, s) => (s.data ?? false)
            ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2.4))
            : const SizedBox.shrink(),
      );

  Widget _splitOverlay(String title) {
    return DefaultTextStyle.merge(
      style: const TextStyle(color: Colors.white),
      child: IconTheme.merge(
        data: const IconThemeData(color: Colors.white),
        child: Column(
          children: [
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xCC000000), Colors.transparent]),
              ),
              child: SafeArea(
                bottom: false,
                minimum: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                child: Row(children: [
                  IconButton(onPressed: _minimize, icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 30)),
                  Expanded(
                    child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  IconButton(onPressed: _close, icon: const Icon(Icons.close_rounded, color: Colors.white)),
                ]),
              ),
            ),
            const Spacer(),
            StreamBuilder<bool>(
              stream: _mainPlayer.stream.playing,
              initialData: _mainPlayer.state.playing,
              builder: (_, s) {
                final playing = s.data ?? false;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () {
                      _mainPlayer.playOrPause();
                      _scheduleHide();
                    },
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(color: accent, shape: BoxShape.circle, boxShadow: glow(accent, a: 0.5)),
                      child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 40),
                    ),
                  ),
                );
              },
            ),
            const Spacer(),
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xCC000000), Colors.transparent]),
              ),
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(12, 30, 12, 12),
                child: Row(children: [
                  IconButton(
                    onPressed: () {
                      setState(() => _muted = !_muted);
                      _applySplitAudio();
                    },
                    icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white),
                  ),
                  TextButton.icon(
                    onPressed: _swapSplit,
                    icon: const Icon(Icons.swap_horiz_rounded, color: Colors.white),
                    label: const Text('Swap audio', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 4),
                  TextButton.icon(
                    onPressed: _exitSplit,
                    icon: Icon(Icons.close_fullscreen_rounded, color: accent, size: 18),
                    label: Text('Exit split', style: TextStyle(color: accent, fontWeight: FontWeight.w700)),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: _toggleFullscreen,
                    icon: Icon(_fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, color: Colors.white),
                  ),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onPc() {
    final has = pc.hasMedia;
    Pip.instance.setAllowed(has);
    if (has && !_hadMedia) {
      _controls = true;
      _zoomScale = 1.0;
      _fit = BoxFit.contain;
      _rate = 1.0;
      _panelKind = null;
      _introDismissed = false;
      _scheduleHide();
    } else if (!has && _hadMedia) {
      _exitFullscreen();
      if (sc.active) sc.close();
    }
    _hadMedia = has;
    if (mounted) setState(() {});
  }

  void _exitFullscreen() {
    if (_isDesktop) {
      if (_fullscreen) windowManager.setFullScreen(false);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _fullscreen = false;
  }

  void _minimize() {
    if (sc.active) _exitSplit();
    if (_isDesktop && _fullscreen) windowManager.setFullScreen(false);
    _fullscreen = false;
    _panelKind = null;
    pc.minimize();
  }

  void _close() {
    if (sc.active) sc.close();
    _exitFullscreen();
    pc.stop();
  }

  void _expand() {
    pc.expand();
    _controls = true;
    _scheduleHide();
    _focus.requestFocus();
  }

  void _go(int i) {
    pc.go(i);
    setState(() => _controls = true);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && !pc.minimized && (pc.player?.state.playing ?? false)) setState(() => _controls = false);
    });
  }

  void _tap() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  void _seekBy(int secs) {
    final p = pc.player!.state.position + Duration(seconds: secs);
    pc.player!.seek(p < Duration.zero ? Duration.zero : p);
    _scheduleHide();
  }

  Future<void> _toggleFullscreen() async {
    _fullscreen = !_fullscreen;
    if (_isDesktop) {
      await windowManager.setFullScreen(_fullscreen);
    } else if (_fullscreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (mounted) setState(() {});
  }

  void _toggleMute() {
    _muted = !_muted;
    if (!_muted && _curVol == 0) _curVol = 100;
    pc.player!.setVolume(_muted ? 0 : _curVol);
    setState(() {});
  }

  // Lanza VLC externo con la URL actual (Windows). Si VLC reproduce lo que
  // MediaKit no puede, lo usamos como motor alternativo.
  Future<void> _openInVlc() async {
    final url = _item.url;
    if (!Platform.isWindows) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('VLC externo disponible por ahora en Windows')),
        );
      }
      return;
    }
    const candidates = [
      r'C:\Program Files\VideoLAN\VLC\vlc.exe',
      r'C:\Program Files (x86)\VideoLAN\VLC\vlc.exe',
    ];
    String exe = 'vlc';
    for (final c in candidates) {
      if (File(c).existsSync()) { exe = c; break; }
    }
    try {
      await Process.start(exe, ['--no-one-instance', url]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se encontró VLC: $e')),
        );
      }
    }
  }

  // ---- gamepad ----
  void _gpMoveFocus(TraversalDirection d) {
    final f = FocusManager.instance.primaryFocus;
    if (f != null) f.focusInDirection(d);
  }

  void _gpActivate() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx != null) Actions.maybeInvoke(ctx, const ActivateIntent());
  }

  void _gpVolume(double delta) {
    _setVolume((_muted ? 0 : _curVol) + delta);
    _flashHud('${_curVol.round()}%', _curVol == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        value: _curVol / 100);
  }

  bool _barHasFocus() => _barScope.hasFocus;

  bool get _skipVisible {
    if (_isLive || _introDismissed) return false;
    final isEpisode = pc.item.progressKey?.startsWith('ep:') ?? false;
    if (!isEpisode) return false;
    final secs = pc.player?.state.position.inSeconds ?? 0;
    return secs >= 5 && secs < 80;
  }

  bool get _nextVisible {
    if (_isLive || !_hasNext || !pc.autoAdvance) return false;
    final total = pc.player?.state.duration.inSeconds ?? 0;
    final secs = pc.player?.state.position.inSeconds ?? 0;
    final remaining = total - secs;
    return total > 0 && remaining >= 0 && remaining <= 20;
  }

  bool get _overlayFocus => _skipFocus.hasFocus || _nextFocus.hasFocus;

  void _onGamepad(GamepadAction a) {
    if (!mounted || !pc.hasMedia || pc.minimized) return;
    if (Pip.instance.active.value) return;
    final primary = FocusManager.instance.primaryFocus;
    final inText = primary?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

    // TextField enfocado: las direcciones sacan el foco del campo; si el
    // teclado en pantalla está visible, él consume el mando.
    if (inText) {
      if (OnScreenKeyboardController.instance.visible) return;
      switch (a) {
        case GamepadAction.up:
          _gpMoveFocus(TraversalDirection.up);
        case GamepadAction.down:
          _gpMoveFocus(TraversalDirection.down);
        case GamepadAction.left:
          _gpMoveFocus(TraversalDirection.left);
        case GamepadAction.right:
          _gpMoveFocus(TraversalDirection.right);
        case GamepadAction.back:
          _closePanel();
        case GamepadAction.volUp:
          _gpVolume(5);
        case GamepadAction.volDown:
          _gpVolume(-5);
        default:
          break;
      }
      return;
    }

    // Panel abierto: cruceta mueve foco, A activa, B cierra.
    if (_panelKind != null) {
      switch (a) {
        case GamepadAction.up:
          _gpMoveFocus(TraversalDirection.up);
        case GamepadAction.down:
          _gpMoveFocus(TraversalDirection.down);
        case GamepadAction.left:
          _gpMoveFocus(TraversalDirection.left);
        case GamepadAction.right:
          _gpMoveFocus(TraversalDirection.right);
        case GamepadAction.select:
          _gpActivate();
        case GamepadAction.back:
          _closePanel();
        case GamepadAction.volUp:
          _gpVolume(5);
        case GamepadAction.volDown:
          _gpVolume(-5);
        default:
          break;
      }
      return;
    }

    // Foco en skip-intro / up-next: A activa, B/↓ vuelve al vídeo.
    if (_overlayFocus) {
      switch (a) {
        case GamepadAction.select:
          _gpActivate();
        case GamepadAction.back:
        case GamepadAction.down:
          _focus.requestFocus();
        case GamepadAction.up:
        case GamepadAction.left:
        case GamepadAction.right:
          _gpMoveFocus(a == GamepadAction.up
              ? TraversalDirection.up
              : a == GamepadAction.left
                  ? TraversalDirection.left
                  : TraversalDirection.right);
        default:
          break;
      }
      return;
    }

    // Barra inferior con foco: A activa botón, B/↑ vuelve al vídeo.
    if (_barHasFocus()) {
      switch (a) {
        case GamepadAction.select:
          _gpActivate();
        case GamepadAction.back:
        case GamepadAction.up:
          _focus.requestFocus();
        case GamepadAction.left:
          _gpMoveFocus(TraversalDirection.left);
        case GamepadAction.right:
          _gpMoveFocus(TraversalDirection.right);
        case GamepadAction.volUp:
          _gpVolume(5);
        case GamepadAction.volDown:
          _gpVolume(-5);
        default:
          break;
      }
      return;
    }

    // Foco en el vídeo (comportamiento normal).
    switch (a) {
      case GamepadAction.select:
        if (!_controls) {
          setState(() => _controls = true);
        } else {
          pc.player!.playOrPause();
        }
        _scheduleHide();
      case GamepadAction.back:
        _minimize();
      case GamepadAction.fullscreen:
        _toggleFullscreen();
      case GamepadAction.subtitles:
        _pickSubtitles();
      case GamepadAction.settings:
      case GamepadAction.search:
        _openSettings();
      case GamepadAction.menu:
        _tap();
      case GamepadAction.left:
        if (!_isLive) {
          _seekBy(-10);
          _flashHud('−10s', Icons.replay_10_rounded);
        } else if (_hasPrev) {
          _go(pc.index - 1);
        }
      case GamepadAction.right:
        if (!_isLive) {
          _seekBy(10);
          _flashHud('+10s', Icons.forward_10_rounded);
        } else if (_hasNext) {
          _go(pc.index + 1);
        }
      case GamepadAction.up:
        if (_skipVisible) {
          setState(() => _controls = true);
          _skipFocus.requestFocus();
        } else if (_nextVisible) {
          setState(() => _controls = true);
          _nextFocus.requestFocus();
        } else {
          setState(() => _controls = true);
        }
        _scheduleHide();
      case GamepadAction.down:
        setState(() => _controls = true);
        _hideTimer?.cancel();
        _barScope.requestFocus();
      case GamepadAction.tabPrev:
      case GamepadAction.prev:
        if (_hasPrev) _go(pc.index - 1);
      case GamepadAction.tabNext:
      case GamepadAction.next:
        if (_hasNext) _go(pc.index + 1);
      case GamepadAction.volUp:
        _gpVolume(5);
      case GamepadAction.volDown:
        _gpVolume(-5);
      case GamepadAction.mute:
        _toggleMute();
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!pc.hasMedia || pc.controller == null) {
      return const IgnorePointer(child: SizedBox.expand());
    }
    final pip = Pip.instance.active.value;
    final mini = pc.minimized && !pip;

    if (mini && pc.isLive) {
      return const IgnorePointer(child: SizedBox.shrink());
    }

    // MINI: el vídeo lo pinta HomeScreen en su hero featured.
    if (mini) {
      return const IgnorePointer(child: SizedBox.shrink());
    }

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, con) {
          final w = con.maxWidth, h = con.maxHeight;

          if (sc.active && !pip) return _splitStack(w, h);

          return Stack(
            children: [
              const Positioned.fill(child: ColoredBox(color: Colors.black)),
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  decoration: const BoxDecoration(color: Colors.black),
                  clipBehavior: Clip.antiAlias,
                  child: Transform.scale(
                    scale: _zoomScale,
                    child: Video(
                      controller: pc.controller!,
                      controls: NoVideoControls,
                      fit: _fit,
                      subtitleViewConfiguration: SubtitleViewConfiguration(
                        visible: true,
                        style: TextStyle(
                          height: 1.4,
                          fontSize: 32.0 * _subScale,
                          color: Colors.white,
                          backgroundColor: _subBg ? Colors.black54 : Colors.transparent,
                          fontWeight: FontWeight.w600,
                          shadows: const [Shadow(color: Colors.black, blurRadius: 6)],
                        ),
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      ),
                    ),
                  ),
                ),
              ),
              if (!pip) _fullLayer(),
            ],
          );
        },
      ),
    );
  }

  void _onHover(PointerHoverEvent e) {
    if (!_isDesktop) return;
    if (!_controls && mounted) setState(() => _controls = true);
    _scheduleHide();
  }

  Widget _fullLayer() {
    return Positioned.fill(
      child: MouseRegion(
        opaque: false,
        cursor: (_isDesktop && !_controls) ? SystemMouseCursors.none : MouseCursor.defer,
        onHover: _onHover,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _tap,
          onDoubleTapDown: (d) => _doubleTapX = d.localPosition.dx,
          onDoubleTap: _onDoubleTap,
          onLongPressStart: _isLive ? null : (_) => _holdSpeedStart(),
          onLongPressEnd: _isLive ? null : (_) => _holdSpeedEnd(),
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _hudOverlay(),
              StreamBuilder<bool>(
                stream: pc.player!.stream.buffering,
                builder: (_, s) => (s.data ?? false)
                    ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2.6))
                    : const SizedBox.shrink(),
              ),
              AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 220),
                child: IgnorePointer(ignoring: !_controls, child: _overlay()),
              ),
              _autoOverlays(),
              if (_panelKind != null) _panel(),
            ],
          ),
        ),
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final primary = FocusManager.instance.primaryFocus;
    if (primary?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    if (pc.minimized || (e is! KeyDownEvent && e is! KeyRepeatEvent)) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final isSelect = k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.gameButtonA;
    if (isSelect) {
      if (!_controls) {
        setState(() => _controls = true);
      } else {
        pc.player!.playOrPause();
      }
      _scheduleHide();
    } else if (k == LogicalKeyboardKey.mediaPlayPause) {
      pc.player!.playOrPause();
      setState(() => _controls = true);
      _scheduleHide();
    } else if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaTrackNext) {
      if (!_isLive) {
        _seekBy(10);
        _flashHud('+10s', Icons.forward_10_rounded);
      } else if (_hasNext) {
        _go(pc.index + 1);
      }
    } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaTrackPrevious) {
      if (!_isLive) {
        _seekBy(-10);
        _flashHud('−10s', Icons.replay_10_rounded);
      } else if (_hasPrev) {
        _go(pc.index - 1);
      }
    } else if (k == LogicalKeyboardKey.arrowUp) {
      setState(() => _controls = true);
      _scheduleHide();
    } else if (k == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
    } else if (k == LogicalKeyboardKey.keyM) {
      _toggleMute();
    } else if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.goBack ||
        k == LogicalKeyboardKey.browserBack ||
        k == LogicalKeyboardKey.arrowDown) {
      _minimize();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _onDoubleTap() {
    final w = MediaQuery.of(context).size.width;
    if (_zoomScale > 1.05) {
      setState(() => _zoomScale = 1.0);
      _scheduleHide();
      return;
    }
    if (!_isLive && _doubleTapX < w * 0.35) {
      _seekBy(-10);
      _flashHud('−10s', Icons.replay_10_rounded);
    } else if (!_isLive && _doubleTapX > w * 0.65) {
      _seekBy(10);
      _flashHud('+10s', Icons.forward_10_rounded);
    } else {
      pc.player!.playOrPause();
      _scheduleHide();
    }
  }

  void _onScaleStart(ScaleStartDetails d) {
    _gMode = null;
    _gAccum = 0;
    _zoomStart = _zoomScale;
    _gStartPos = pc.player!.state.position;
    _curVol = pc.player!.state.volume;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2) {
      setState(() => _zoomScale = (_zoomStart * d.scale).clamp(1.0, 4.0));
      return;
    }
    final w = MediaQuery.of(context).size.width;
    final dx = d.focalPointDelta.dx, dy = d.focalPointDelta.dy;
    _gMode ??= dx.abs() > dy.abs()
        ? (_isLive ? 'none' : 'seek')
        : (d.localFocalPoint.dx < w / 2 ? 'bri' : 'vol');

    switch (_gMode) {
      case 'seek':
        _gAccum += dx;
        final dur = pc.player!.state.duration.inSeconds;
        var target = (_gStartPos.inSeconds + (_gAccum * 0.25)).round();
        if (dur > 0) target = target.clamp(0, dur);
        if (target < 0) target = 0;
        _gSeekTarget = Duration(seconds: target);
        final delta = target - _gStartPos.inSeconds;
        _flashHud('${delta >= 0 ? '+' : '−'}${_fmt(Duration(seconds: delta.abs()))}   ${_fmt(_gSeekTarget)}',
            delta >= 0 ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
            persist: true);
      case 'vol':
        _curVol = (_curVol - dy * 0.4).clamp(0.0, 100.0);
        pc.player!.setVolume(_curVol);
        _muted = _curVol == 0;
        _flashHud('${_curVol.round()}%', _curVol == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            value: _curVol / 100, persist: true);
      case 'bri':
        _curBri = (_curBri - dy * 0.003).clamp(0.0, 1.0);
        ScreenBrightness.instance.setApplicationScreenBrightness(_curBri).catchError((_) {});
        _flashHud('${(_curBri * 100).round()}%', Icons.brightness_6_rounded, value: _curBri, persist: true);
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (_gMode == 'seek') pc.player!.seek(_gSeekTarget);
    _gMode = null;
    _hideHud();
    _scheduleHide();
  }

  void _holdSpeedStart() {
    _holding = true;
    _savedRate = _rate;
    pc.player!.setRate(2.0);
    _flashHud('2× speed', Icons.fast_forward_rounded, persist: true);
  }

  void _holdSpeedEnd() {
    if (!_holding) return;
    _holding = false;
    pc.player!.setRate(_savedRate);
    _hideHud();
  }

  Future<void> _setSubDelay(double v) async {
    _subDelay = double.parse(v.toStringAsFixed(1));
    try {
      await (pc.player!.platform as dynamic)?.setProperty('sub-delay', '$_subDelay');
    } catch (_) {}
    setState(() {});
  }

  void _flashHud(String text, IconData icon, {double? value, bool persist = false}) {
    _hudTimer?.cancel();
    setState(() {
      _hud = text;
      _hudIcon = icon;
      _hudValue = value;
    });
    if (!persist) _hudTimer = Timer(const Duration(milliseconds: 650), () => mounted ? setState(() => _hud = null) : null);
  }

  void _hideHud() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 450), () => mounted ? setState(() => _hud = null) : null);
  }

  Widget _hudOverlay() {
    if (_hud == null) return const SizedBox.shrink();
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(16)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_hudIcon, color: Colors.white, size: 30),
            const SizedBox(height: 8),
            Text(_hud!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            if (_hudValue != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: 120,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: _hudValue,
                    minHeight: 4,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation(Colors.white),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _setSleep(int minutes) {
    _sleepMin = minutes;
    _sleepTimer?.cancel();
    if (minutes > 0) {
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        pc.player?.pause();
        if (mounted) setState(() => _sleepMin = 0);
      });
    }
    setState(() {});
  }

  Widget _autoOverlays() {
    if (_isLive) return const SizedBox.shrink();
    final isEpisode = pc.item.progressKey?.startsWith('ep:') ?? false;
    return StreamBuilder<Duration>(
      stream: pc.player!.stream.position,
      builder: (_, snap) {
        final secs = (snap.data ?? Duration.zero).inSeconds;
        final total = pc.player!.state.duration.inSeconds;
        final remaining = total - secs;
        if (_hasNext && pc.autoAdvance && total > 0 && remaining >= 0 && remaining <= 20) {
          return _nextEpisodeCard(remaining);
        }
        if (isEpisode && !_introDismissed && secs >= 5 && secs < 80) {
          return _skipIntroPill();
        }
        return const SizedBox.shrink();
      },
    );
  }

  Widget _skipIntroPill() {
    return Positioned(
      right: 24,
      bottom: 100,
      child: FocusableTap(
        focusNode: _skipFocus,
        radius: 12,
        onTap: () {
          final pos = pc.player!.state.position.inSeconds;
          final target = pos < 80 ? 90 : pos + 80;
          pc.player!.seek(Duration(seconds: target));
          setState(() => _introDismissed = true);
          _focus.requestFocus();
          _scheduleHide();
        },
        builder: (context, active) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: active ? accent : Colors.white24, width: active ? 2 : 1),
          ),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Skip intro', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            SizedBox(width: 6),
            Icon(Icons.fast_forward_rounded, color: Colors.white, size: 18),
          ]),
        ),
      ),
    );
  }

  Widget _nextEpisodeCard(int remaining) {
    final next = pc.items[pc.index + 1];
    return Positioned(
      right: 24,
      bottom: 100,
      child: Container(
        width: 300,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.82),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Up next in ${remaining}s', style: TextStyle(color: accent, fontWeight: FontWeight.w800, fontSize: 12.5)),
            const SizedBox(height: 6),
            Text(next.title,
                maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Row(
              children: [
                FocusableTap(
                  focusNode: _nextFocus,
                  radius: 20,
                  onTap: () {
                    pc.go(pc.index + 1);
                    _focus.requestFocus();
                  },
                  builder: (context, active) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: active ? Colors.white : Colors.transparent, width: active ? 2 : 0),
                    ),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.play_arrow_rounded, color: Colors.white, size: 18),
                      SizedBox(width: 4),
                      Text('Play now', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                    ]),
                  ),
                ),
                const SizedBox(width: 12),
                FocusableTap(
                  radius: 8,
                  onTap: () {
                    pc.cancelAutoAdvance();
                    _focus.requestFocus();
                  },
                  builder: (context, active) => Text('Dismiss',
                      style: TextStyle(
                          color: active ? Colors.white : Colors.white70,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          decoration: active ? TextDecoration.underline : TextDecoration.none)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _overlay() {
    return DefaultTextStyle.merge(
      style: const TextStyle(color: Colors.white),
      child: IconTheme.merge(
        data: const IconThemeData(color: Colors.white),
        child: Column(children: [_topBar(), const Spacer(), _centerControls(), const Spacer(), _bottomBar()]),
      ),
    );
  }

  Widget _topBar() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xCC000000), Colors.transparent]),
      ),
      child: SafeArea(
        bottom: false,
        minimum: const EdgeInsets.only(left: 8, right: 16, top: 8, bottom: 8),
        child: Row(
          children: [
            IconButton(onPressed: _minimize, icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 30)),
            if (_isLive)
              Container(
                margin: const EdgeInsets.only(right: 10),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(color: const Color(0xFFFF3B5C), borderRadius: BorderRadius.circular(8)),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.circle, color: Colors.white, size: 7),
                  SizedBox(width: 5),
                  Text('LIVE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
                ]),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, shadows: [Shadow(color: Colors.black, blurRadius: 8)])),
                  if (_isLive && pc.epgNow != null) ...[
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Flexible(
                          child: Text('Now · ${pc.epgNow!.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5, color: Colors.white70, fontWeight: FontWeight.w600)),
                        ),
                        if (pc.epgNext != null) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text('Next · ${pc.epgNext!.title}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5, color: Colors.white38)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: pc.epgNow!.progress.toDouble(),
                        minHeight: 2.5,
                        backgroundColor: Colors.white24,
                        valueColor: AlwaysStoppedAnimation(accent),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (_item.favRef != null)
              AnimatedBuilder(
                animation: Library.instance,
                builder: (_, __) {
                  final fav = Library.instance.isFav(_item.favRef!.key);
                  return IconButton(
                    onPressed: () => Library.instance.toggleFav(_item.favRef!),
                    icon: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: fav ? accent2 : Colors.white),
                  );
                },
              ),
            IconButton(onPressed: _close, icon: const Icon(Icons.close_rounded, color: Colors.white)),
          ],
        ),
      ),
    );
  }

  Widget _centerControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _smallBtn(Icons.skip_previous_rounded, _hasPrev ? () => _go(pc.index - 1) : null),
        const SizedBox(width: 18),
        if (!_isLive) _roundBtn(Icons.replay_10_rounded, () => _seekBy(-10)),
        const SizedBox(width: 22),
        StreamBuilder<bool>(
          stream: pc.player!.stream.playing,
          initialData: pc.player!.state.playing,
          builder: (_, s) {
            final playing = s.data ?? false;
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () {
                  pc.player!.playOrPause();
                  _scheduleHide();
                },
                child: Container(
                  width: 74,
                  height: 74,
                  decoration: BoxDecoration(color: accent, shape: BoxShape.circle, boxShadow: glow(accent, a: 0.5)),
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 42),
                ),
              ),
            );
          },
        ),
        const SizedBox(width: 22),
        if (!_isLive) _roundBtn(Icons.forward_10_rounded, () => _seekBy(10)),
        const SizedBox(width: 18),
        _smallBtn(Icons.skip_next_rounded, _hasNext ? () => _go(pc.index + 1) : null),
      ],
    );
  }

  Widget _roundBtn(IconData icon, VoidCallback onTap) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.13), shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 30),
          ),
        ),
      );

  Widget _smallBtn(IconData icon, VoidCallback? onTap) => MouseRegion(
        cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Icon(icon, color: onTap == null ? Colors.white24 : Colors.white, size: 34),
        ),
      );

  Widget _bottomBar() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xCC000000), Colors.transparent]),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(12, 30, 12, 12),
        child: Column(
          children: [
            if (!_isLive) _seekBar(),
            FocusScope(
              node: _barScope,
              child: Row(
                children: [
                  IconButton(onPressed: _toggleMute, icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white)),
                  IconButton(onPressed: _pickSubtitles, icon: const Icon(Icons.closed_caption_rounded, color: Colors.white)),
                  if (activeClient != null)
                    IconButton(
                      onPressed: _openSplitPicker,
                      tooltip: 'Split view',
                      icon: const Icon(Icons.splitscreen_rounded, color: Colors.white),
                    ),
                  IconButton(
                    onPressed: _openInVlc,
                    tooltip: 'Abrir con VLC',
                    icon: const Icon(Icons.open_in_new_rounded, color: Colors.white),
                  ),
                  IconButton(onPressed: _openSettings, icon: const Icon(Icons.tune_rounded, color: Colors.white)),
                  if (_isAndroid)
                    IconButton(
                      tooltip: 'Picture-in-picture',
                      onPressed: () => Pip.instance.enter(),
                      icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white),
                    ),
                  const Spacer(),
                  if (_isLive)
                    const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.circle, color: Color(0xFFFF3B5C), size: 9),
                        SizedBox(width: 6),
                        Text('LIVE', style: TextStyle(fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  IconButton(
                    onPressed: _toggleFullscreen,
                    icon: Icon(_fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _seekBar() {
    return StreamBuilder<Duration>(
      stream: pc.player!.stream.position,
      builder: (_, posSnap) {
        final pos = posSnap.data ?? Duration.zero;
        final dur = pc.player!.state.duration;
        final max = dur.inMilliseconds.toDouble();
        final val = max <= 0 ? 0.0 : pos.inMilliseconds.toDouble().clamp(0, max);
        return Row(
          children: [
            const SizedBox(width: 4),
            Text(_fmt(pos), style: const TextStyle(fontSize: 12, color: Colors.white)),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3,
                  thumbColor: accent,
                  activeTrackColor: accent,
                  inactiveTrackColor: Colors.white24,
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                ),
                child: Slider(
                  value: val.toDouble(),
                  max: max <= 0 ? 1 : max,
                  onChanged: max <= 0 ? null : (v) => pc.player!.seek(Duration(milliseconds: v.round())),
                  onChangeEnd: (_) => _scheduleHide(),
                ),
              ),
            ),
            Text(_fmt(dur), style: const TextStyle(fontSize: 12, color: Colors.white)),
            const SizedBox(width: 4),
          ],
        );
      },
    );
  }

  String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    final mm = m.toString().padLeft(2, '0'), ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }

  void _pickSubtitles() {
    _hideTimer?.cancel();
    _barScope.unfocus();
    setState(() {
      _controls = true;
      _panelKind = 'subs';
    });
  }

  void _openSettings() {
    _hideTimer?.cancel();
    _barScope.unfocus();
    setState(() {
      _controls = true;
      _panelKind = 'settings';
    });
  }

  void _openOpenSub() {
    debugPrint('[OpenSub] button pressed');
    final (s, e) = _extractSeasonEpisode();
    _osTitle = _item.title;
    _osSeason = s;
    _osEpisode = e;
    _hideTimer?.cancel();
    _barScope.unfocus();
    setState(() {
      _controls = true;
      _panelKind = 'opensub';
    });
  }

  (int?, int?) _extractSeasonEpisode() {
    final sources = <String>[_item.progressKey ?? '', _item.title];
    final se = RegExp(r'S(\d{1,2})\s*E(\d{1,3})', caseSensitive: false);
    for (final src in sources) {
      final m = se.firstMatch(src);
      if (m != null) return (int.tryParse(m.group(1)!), int.tryParse(m.group(2)!));
    }
    final nx = RegExp(r'(\d{1,2})\s*x\s*(\d{1,3})', caseSensitive: false).firstMatch(_item.title);
    if (nx != null) return (int.tryParse(nx.group(1)!), int.tryParse(nx.group(2)!));
    return (null, null);
  }

  void _applyOpenSub(String path) {
    try {
      pc.player?.setSubtitleTrack(SubtitleTrack.uri(Uri.file(path).toString(), title: 'OpenSubtitles'));
      _flashHud('Subtitle applied', Icons.subtitles_rounded);
    } catch (e) {
      _flashHud('Subtitle failed', Icons.error_outline_rounded);
      debugPrint('[OpenSub] apply error: $e');
    }
    setState(() => _panelKind = null);
    _focus.requestFocus();
    _scheduleHide();
  }

  void _closePanel() {
    setState(() => _panelKind = null);
    _focus.requestFocus();
    _scheduleHide();
  }

  Widget _panel() {
    final w = MediaQuery.sizeOf(context).width;
    final panelW = w < 640 ? w * 0.88 : 380.0;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _closePanel,
            child: const ColoredBox(color: Colors.black54),
          ),
        ),
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          width: panelW,
          child: ClipRRect(
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(22)),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: Container(
                decoration: const BoxDecoration(
                  color: Color(0xF00C1512),
                  border: Border(left: BorderSide(color: Colors.white24)),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: SafeArea(
                    child: FocusScope(
                      autofocus: true,
                      child: DefaultTextStyle.merge(
                        style: const TextStyle(color: Colors.white),
                        child: IconTheme.merge(
                          data: const IconThemeData(color: Colors.white),
                          child: ListTileTheme(
                            data: const ListTileThemeData(textColor: Colors.white, iconColor: Colors.white),
                            child: _panelKind == 'split'
                                ? (activeClient == null
                                    ? const Center(child: Text('Not available.', style: TextStyle(color: Colors.white54)))
                                    : FocusScope(
                                        autofocus: true,
                                        child: SplitPicker(
                                          client: activeClient!,
                                          onPick: (it) {
                                            _closePanel();
                                            _openSplitWith(it);
                                          },
                                        ),
                                      ))
                                : ScrollConfiguration(
                                    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                                    child: SingleChildScrollView(
                                      child: _panelKind == 'subs'
                                          ? _subsContent()
                                          : _panelKind == 'opensub'
                                              ? _openSubContent()
                                              : _settingsContent(),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _openSubContent() {
    return _OpenSubPanel(
      key: ValueKey('${_osTitle}|${_osSeason}|${_osEpisode}'),
      title: _osTitle ?? _item.title,
      season: _osSeason,
      episode: _osEpisode,
      onApplied: _applyOpenSub,
      onClose: _closePanel,
    );
  }

  Widget _subsContent() {
    final current = pc.player!.state.track.subtitle;
    final real = pc.player!.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 10),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
          child: Align(alignment: Alignment.centerLeft, child: Text('Subtitles', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        ),
        _subRow('Off', current.id == 'no', () {
          pc.player!.setSubtitleTrack(SubtitleTrack.no());
          _closePanel();
        }, autofocus: true),
        ...real.map((t) {
          final label = [t.title, t.language].whereType<String>().where((e) => e.isNotEmpty).join(' · ');
          return _subRow(label.isEmpty ? 'Track ${t.id}' : label, current.id == t.id, () {
            pc.player!.setSubtitleTrack(t);
            _closePanel();
          });
        }),
        if (real.isEmpty)
          const Padding(padding: EdgeInsets.all(20), child: Text('No subtitles available in this stream.', style: TextStyle(color: Colors.white54))),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _subRow(String label, bool sel, VoidCallback onTap, {bool autofocus = false}) => ListTile(
        autofocus: autofocus,
        onTap: onTap,
        leading: Icon(sel ? Icons.check_circle_rounded : Icons.subtitles_outlined, color: sel ? accent : Colors.white54),
        title: Text(label, style: TextStyle(fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
      );

  void _setVolume(double v) {
    _curVol = v.clamp(0.0, 100.0);
    _muted = _curVol == 0;
    pc.player!.setVolume(_curVol);
    setState(() {});
  }

  Widget _settingsContent() {
    final audio = pc.player!.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    final curAudio = pc.player!.state.track.audio;
    final subs = pc.player!.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
    final curSub = pc.player!.state.track.subtitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
          child: Row(children: [
            const Text('Playback', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const Spacer(),
            IconButton(autofocus: true, onPressed: _closePanel, icon: const Icon(Icons.close_rounded, color: Colors.white70)),
          ]),
        ),
        _settingLabel('Volume'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: _toggleMute,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(_muted || _curVol == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white70),
                ),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3,
                  thumbColor: accent,
                  activeTrackColor: accent,
                  inactiveTrackColor: Colors.white24,
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                ),
                child: Slider(value: _muted ? 0 : _curVol, max: 100, onChanged: _setVolume),
              ),
            ),
            SizedBox(width: 40, child: Text('${(_muted ? 0 : _curVol).round()}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 12))),
          ]),
        ),
        _settingLabel('Video fit'),
        _chipRow([
          ('Fit', _fit == BoxFit.contain, () => setState(() => _fit = BoxFit.contain)),
          ('Fill', _fit == BoxFit.cover, () => setState(() => _fit = BoxFit.cover)),
          ('Stretch', _fit == BoxFit.fill, () => setState(() => _fit = BoxFit.fill)),
        ]),
        if (!_isLive) ...[
          _settingLabel('Speed'),
          _chipRow([
            for (final r in const [0.5, 1.0, 1.25, 1.5, 2.0])
              ('${r}x', _rate == r, () {
                pc.player!.setRate(r);
                setState(() => _rate = r);
              }),
          ]),
        ],
        _settingLabel('Sleep timer'),
        _chipRow([
          for (final mn in const [0, 15, 30, 45, 60]) (mn == 0 ? 'Off' : '${mn}m', _sleepMin == mn, () => _setSleep(mn)),
        ]),
        _settingLabel('Audio'),
        if (audio.isEmpty)
          const Padding(padding: EdgeInsets.fromLTRB(20, 2, 20, 4), child: Text('Only one audio track.', style: TextStyle(color: Colors.white54)))
        else
          ...audio.map((t) {
            final label = [t.title, t.language].whereType<String>().where((e) => e.isNotEmpty).join(' · ');
            return _trackRow(label.isEmpty ? 'Track ${t.id}' : label, curAudio.id == t.id, () {
              pc.player!.setAudioTrack(t);
              setState(() {});
            });
          }),
        _settingLabel('Subtitles'),
        _trackRow('Off', curSub.id == 'no', () {
          pc.player!.setSubtitleTrack(SubtitleTrack.no());
          setState(() {});
        }),
        ...subs.map((t) {
          final label = [t.title, t.language].whereType<String>().where((e) => e.isNotEmpty).join(' · ');
          return _trackRow(label.isEmpty ? 'Track ${t.id}' : label, curSub.id == t.id, () {
            pc.player!.setSubtitleTrack(t);
            setState(() {});
          });
        }),
        _settingLabel('Subtitle size'),
        _chipRow([
          ('S', _subScale == 0.8, () => setState(() => _subScale = 0.8)),
          ('M', _subScale == 1.0, () => setState(() => _subScale = 1.0)),
          ('L', _subScale == 1.25, () => setState(() => _subScale = 1.25)),
          ('XL', _subScale == 1.6, () => setState(() => _subScale = 1.6)),
          ('Box ${_subBg ? 'on' : 'off'}', _subBg, () => setState(() => _subBg = !_subBg)),
        ]),
        _settingLabel('Subtitle sync'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              _stepBtn(Icons.remove_rounded, () => _setSubDelay(_subDelay - 0.5)),
              Expanded(
                child: Text(
                  _subDelay == 0 ? 'In sync' : '${_subDelay > 0 ? '+' : ''}${_subDelay.toStringAsFixed(1)}s',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              _stepBtn(Icons.add_rounded, () => _setSubDelay(_subDelay + 0.5)),
            ],
          ),
        ),
        _settingLabel('OpenSubtitles'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FocusableTap(
            onTap: _openOpenSub,
            builder: (context, focused) => Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 13),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: focused ? Colors.white : accent.withValues(alpha: 0.5), width: focused ? 2 : 1),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  Icon(Icons.language_rounded, size: 18, color: Colors.white),
                  SizedBox(width: 8),
                  Text('Search subtitles online', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _settingLabel(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Text(s, style: const TextStyle(color: Colors.white54, fontWeight: FontWeight.w700, fontSize: 13)),
      );

  Widget _chipRow(List<(String, bool, VoidCallback)> chips) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, sel, onTap) in chips)
              FocusableTap(
                onTap: onTap,
                builder: (context, focused) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(
                    color: sel ? accent : Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2),
                  ),
                  child: Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: sel ? Colors.white : Colors.white70)),
                ),
              ),
          ],
        ),
      );

  Widget _stepBtn(IconData icon, VoidCallback onTap) => FocusableTap(
        onTap: onTap,
        builder: (context, focused) => Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.14),
            shape: BoxShape.circle,
            border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2),
          ),
          child: Icon(icon, color: accent, size: 22),
        ),
      );

  Widget _trackRow(String label, bool sel, VoidCallback onTap) => ListTile(
        onTap: onTap,
        dense: true,
        leading: Icon(sel ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: sel ? accent : Colors.white54),
        title: Text(label, style: TextStyle(fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
      );
}

class _OpenSubPanel extends StatefulWidget {
  final String title;
  final int? season;
  final int? episode;
  final void Function(String path) onApplied;
  final VoidCallback onClose;
  const _OpenSubPanel({
    super.key,
    required this.title,
    this.season,
    this.episode,
    required this.onApplied,
    required this.onClose,
  });
  @override
  State<_OpenSubPanel> createState() => _OpenSubPanelState();
}

class _OpenSubPanelState extends State<_OpenSubPanel> {
  final _svc = OpenSubtitlesService.instance;
  late final TextEditingController _q;
  String _lang = 'es';
  List<SubtitleResult> _results = [];
  bool _loading = false;
  bool _searched = false;
  String _error = '';

  static const _langs = <(String, String)>[
    ('es', 'Español'),
    ('en', 'English'),
    ('it', 'Italiano'),
    ('pt', 'Português'),
    ('fr', 'Français'),
    ('de', 'Deutsch'),
  ];

  @override
  void initState() {
    super.initState();
    _q = TextEditingController(text: OpenSubtitlesService.cleanTitle(widget.title));
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _searched = true;
      _error = '';
      _results = [];
    });
    try {
      final r = await _svc.search(
        query: _q.text.trim(),
        language: _lang,
        season: widget.season,
        episode: widget.episode,
        year: null,
        isEpisode: widget.season != null,
      );
      if (mounted) setState(() => _results = r);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pick(SubtitleResult sub) async {
    setState(() => _loading = true);
    try {
      final clean = widget.title.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
      final path = await _svc.downloadSubtitle(sub.fileId, sub.id, '${clean}_${sub.language}');
      if (!mounted) return;
      widget.onApplied(path);
    } catch (e) {
      if (mounted) setState(() => _error = 'Load failed: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
          child: Row(children: [
            const Text('OpenSubtitles', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const Spacer(),
            IconButton(onPressed: widget.onClose, icon: const Icon(Icons.close_rounded, color: Colors.white70)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 12)),
        ),
        if (widget.season != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
            child: Text('S${widget.season!} · E${widget.episode ?? '?'}',
                style: TextStyle(color: subtle, fontSize: 11.5)),
          ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            autofocus: true,
            controller: _q,
            onSubmitted: (_) => _search(),
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search title…',
              hintStyle: TextStyle(color: subtle, fontSize: 13),
              prefixIcon: Icon(Icons.search_rounded, size: 18, color: muted),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.08),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Colors.white24)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Colors.white24)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: accent)),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (code, name) in _langs)
                FocusableTap(
                  onTap: () => setState(() => _lang = code),
                  builder: (context, focused) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: _lang == code ? accent : Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2),
                    ),
                    child: Text(name,
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                            color: _lang == code ? Colors.white : Colors.white70)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FocusableTap(
            onTap: _loading ? () {} : _search,
            builder: (context, focused) => Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 13),
              decoration: BoxDecoration(
                color: _loading ? Colors.white.withValues(alpha: 0.08) : accent,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2),
              ),
              child: Center(
                child: _loading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: accent),
                      )
                    : const Text('Search', style: TextStyle(fontWeight: FontWeight.w800, color: Colors.white, fontSize: 13.5)),
              ),
            ),
          ),
        ),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Text(_error, style: const TextStyle(color: Color(0xFFFF8FA3), fontSize: 12)),
          ),
        const SizedBox(height: 8),
        if (_searched && !_loading && _results.isEmpty && _error.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Text('No subtitles found.', style: TextStyle(color: subtle, fontSize: 12.5)),
          ),
        if (_results.isNotEmpty)
          ListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
            itemCount: _results.length,
            itemBuilder: (_, i) {
              final sub = _results[i];
              return ListTile(
                dense: true,
                onTap: _loading ? null : () => _pick(sub),
                leading: Icon(Icons.subtitles_rounded, color: accent),
                title: Text(sub.fileName, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                subtitle: Text('${sub.downloadCount} downloads · ${sub.language}',
                    style: TextStyle(color: subtle, fontSize: 11)),
                trailing: const Icon(Icons.download_rounded, size: 18, color: Colors.white54),
              );
            },
          ),
      ],
    );
  }
}
