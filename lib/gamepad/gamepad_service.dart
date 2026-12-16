import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:gamepads/gamepads.dart';

/// Acciones que emite el gamepad service.
enum GamepadAction {
  up, down, left, right,
  select, back,
  menu, tabPrev, tabNext,
  volUp, volDown,
  scrollUp, scrollDown,
  mute, fullscreen,
  subtitles, settings, search,
  prev, next,
}

/// Servicio de gamepad para desktop (Windows/Linux/macOS).
/// En Android no hace nada (el mando llega como teclas).
///
/// Sensibilidad: los sticks usan histéresis (entrar a 0.65, salir a 0.40)
/// y detección de borde: una acción por cambio de dirección, no por evento.
class GamepadService {
  static final GamepadService instance = GamepadService._();
  GamepadService._();

  StreamController<GamepadAction> _controller = StreamController<GamepadAction>.broadcast();
  Stream<GamepadAction> get actions => _controller.stream;

  StreamSubscription? _normalizedSub;

  // ── Ajustes de sensibilidad (sube stickEnter si sigue sensible) ──────────
  static const double stickEnter = 0.65;   // umbral para ACTIVAR dirección
  static const double stickExit = 0.40;    // umbral para SOLTAR dirección
  static const double triggerEnter = 0.85; // gatillo a fondo para volumen
  static const double triggerExit = 0.50;
  static const Duration firstRepeatDelay = Duration(milliseconds: 400);
  static const Duration repeatInterval = Duration(milliseconds: 140);
  static const Duration triggerRepeatInterval = Duration(milliseconds: 200);
  static const Duration scrollRepeatInterval = Duration(milliseconds: 120);

  // ── Estado ───────────────────────────────────────────────────────────────
  double _lx = 0, _ly = 0, _ry = 0, _lt = 0, _rt = 0;
  GamepadAction? _stickDir, _scrollDir, _dpadDir, _triggerDir;
  Timer? _repeatTimer;
  String? _repeatOwner;
  bool _windowFocused = true;

  bool get isSupported => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  Future<void> init() async {
    if (!isSupported) return;
    if (_controller.isClosed) {
      _controller = StreamController<GamepadAction>.broadcast();
    }
    _normalizedSub = Gamepads.normalizedEvents.listen(_handleEvent);
    debugPrint('[Gamepad] Servicio iniciado (enter=$stickEnter exit=$stickExit)');
  }

  void setWindowFocused(bool focused) {
    _windowFocused = focused;
    if (!focused) _resetAll();
  }

  void _resetAll() {
    _stopRepeat();
    _stickDir = _scrollDir = _dpadDir = _triggerDir = null;
    _lx = _ly = _ry = _lt = _rt = 0;
  }

  // ── Entrada ──────────────────────────────────────────────────────────────
  void _handleEvent(NormalizedGamepadEvent e) {
    if (!_windowFocused) return;

    final b = e.button;
    if (b != null) {
      final pressed = e.value >= 0.5;
      switch (b) {
        case GamepadButton.dpadUp:
          _dpad(pressed, GamepadAction.up);
        case GamepadButton.dpadDown:
          _dpad(pressed, GamepadAction.down);
        case GamepadButton.dpadLeft:
          _dpad(pressed, GamepadAction.left);
        case GamepadButton.dpadRight:
          _dpad(pressed, GamepadAction.right);
        case GamepadButton.a:
          if (pressed) _fire(GamepadAction.select);
        case GamepadButton.b:
          if (pressed) _fire(GamepadAction.back);
        case GamepadButton.x:
          if (pressed) _fire(GamepadAction.search);
        case GamepadButton.y:
          if (pressed) _fire(GamepadAction.subtitles);
        case GamepadButton.leftBumper:
          if (pressed) _fire(GamepadAction.tabPrev);
        case GamepadButton.rightBumper:
          if (pressed) _fire(GamepadAction.tabNext);
        case GamepadButton.start:
          if (pressed) _fire(GamepadAction.fullscreen);
        case GamepadButton.back:
          if (pressed) _fire(GamepadAction.menu);
        case GamepadButton.leftStick:
          if (pressed) _fire(GamepadAction.mute);
        default:
          break;
      }
      return;
    }

    final a = e.axis;
    if (a == null) return;
    switch (a) {
      case GamepadAxis.leftStickX:
        _lx = e.value;
        _updateStick();
      case GamepadAxis.leftStickY:
        _ly = e.value;
        _updateStick();
      case GamepadAxis.rightStickY:
        _ry = e.value;
        _updateScroll();
      case GamepadAxis.leftTrigger:
        _lt = e.value;
        _updateTriggers();
      case GamepadAxis.rightTrigger:
        _rt = e.value;
        _updateTriggers();
      default:
        break;
    }
  }

  // ── Cruceta: press = 1 acción + repeat; release = para ───────────────────
  void _dpad(bool pressed, GamepadAction dir) {
    if (pressed) {
      if (_dpadDir == dir) return;
      _dpadDir = dir;
      _emitEdge(dir, 'dpad', repeatInterval);
    } else if (_dpadDir == dir) {
      _dpadDir = null;
      _release('dpad');
    }
  }

  // ── Stick izquierdo: eje dominante + histéresis + borde ──────────────────
  void _updateStick() {
    final ax = _lx.abs(), ay = _ly.abs();
    GamepadAction? dir;
    if (ax >= stickEnter || ay >= stickEnter) {
      dir = ax >= ay
          ? (_lx > 0 ? GamepadAction.right : GamepadAction.left)
          : (_ly > 0 ? GamepadAction.up : GamepadAction.down);
    } else if (ax <= stickExit && ay <= stickExit) {
      dir = null;
    } else {
      dir = _stickDir; // zona intermedia: mantener estado actual
    }
    if (dir == _stickDir) return; // sin cambio → no disparar
    _stickDir = dir;
    if (dir == null) {
      _release('stick');
    } else {
      _emitEdge(dir, 'stick', repeatInterval);
    }
  }

  // ── Stick derecho: scroll vertical con borde ─────────────────────────────
  void _updateScroll() {
    final v = _ry.abs();
    GamepadAction? dir;
    if (v >= stickEnter) {
      dir = _ry > 0 ? GamepadAction.scrollUp : GamepadAction.scrollDown;
    } else if (v <= stickExit) {
      dir = null;
    } else {
      dir = _scrollDir;
    }
    if (dir == _scrollDir) return;
    _scrollDir = dir;
    if (dir == null) {
      _release('scroll');
    } else {
      _emitEdge(dir, 'scroll', scrollRepeatInterval);
    }
  }

  // ── Gatillos: volumen solo a fondo, con histéresis ───────────────────────
  void _updateTriggers() {
    GamepadAction? dir;
    if (_rt >= triggerEnter) {
      dir = GamepadAction.volUp;
    } else if (_lt >= triggerEnter) {
      dir = GamepadAction.volDown;
    } else if (_rt <= triggerExit && _lt <= triggerExit) {
      dir = null;
    } else {
      dir = _triggerDir;
    }
    if (dir == _triggerDir) return;
    _triggerDir = dir;
    if (dir == null) {
      _release('trigger');
    } else {
      _emitEdge(dir, 'trigger', triggerRepeatInterval);
    }
  }

  // ── Emisión y repetición ─────────────────────────────────────────────────
  void _fire(GamepadAction a) => _controller.add(a);

  void _emitEdge(GamepadAction a, String owner, Duration interval) {
    _controller.add(a); // una sola vez al cambiar de dirección
    _repeatTimer?.cancel();
    _repeatOwner = owner;
    _repeatTimer = Timer(firstRepeatDelay, () {
      _repeatTimer = Timer.periodic(interval, (_) {
        if (_windowFocused) _controller.add(a);
      });
    });
  }

  void _release(String owner) {
    if (_repeatOwner == owner) _stopRepeat();
  }

  void _stopRepeat() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
    _repeatOwner = null;
  }

  void dispose() {
    _normalizedSub?.cancel();
    _normalizedSub = null;
    _stopRepeat();
    _controller.close();
  }
}