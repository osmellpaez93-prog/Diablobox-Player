import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../playback.dart';
import 'gamepad_service.dart';

/// Consume las acciones del GamepadService cuando el reproductor NO está expandido.
/// Navegación global con foco.
class GamepadNavigator {
  final BuildContext context;
  final void Function(int)? onSelectTab;
  StreamSubscription? _sub;

  GamepadNavigator({required this.context, this.onSelectTab});

  void init() {
    _sub = GamepadService.instance.actions.listen(_handleAction);
  }

  void _handleAction(GamepadAction action) {
    final pc = PlaybackController.instance;

    // Reproductor en MINI: Start lo devuelve a pantalla completa con mando.
    // El resto de acciones siguen navegando la UI normal.
    if (pc.hasMedia && pc.minimized) {
      if (action == GamepadAction.fullscreen) {
        pc.expand();
        return;
      }
    }

    // Reproductor expandido: lo maneja PlayerHost (_onGamepad).
    if (pc.hasMedia && !pc.minimized) return;

    switch (action) {
      case GamepadAction.up:
        _moveFocus(TraversalDirection.up);
      case GamepadAction.down:
        _moveFocus(TraversalDirection.down);
      case GamepadAction.left:
        _moveFocus(TraversalDirection.left);
      case GamepadAction.right:
        _moveFocus(TraversalDirection.right);
      case GamepadAction.select:
        _activate();
      case GamepadAction.back:
        _goBack();
      case GamepadAction.tabPrev:
        onSelectTab?.call(-1);
      case GamepadAction.tabNext:
        onSelectTab?.call(1);
      case GamepadAction.scrollUp:
        _scroll(-100);
      case GamepadAction.scrollDown:
        _scroll(100);
      default:
        break;
    }
  }

  void _moveFocus(TraversalDirection direction) {
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null) {
      focus.focusInDirection(direction);
    }
  }

  void _activate() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context != null) {
      Actions.maybeInvoke(focus!.context!, const ActivateIntent());
    }
  }

  void _goBack() {
    Navigator.maybePop(context);
  }

  void _scroll(double delta) {
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context != null) {
      final scrollable = Scrollable.maybeOf(focus!.context!);
      if (scrollable != null) {
        final position = scrollable.position;
        final newOffset = (position.pixels + delta).clamp(position.minScrollExtent, position.maxScrollExtent);
        position.jumpTo(newOffset);
      }
    }
  }

  void dispose() {
    _sub?.cancel();
  }
}