import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme.dart';
import 'gamepad_service.dart';

/// Controlador global del teclado en pantalla (OSK).
/// Inserta texto en el TextField que tenga el foco, sin robarle ese foco.
class OnScreenKeyboardController extends ChangeNotifier {
  OnScreenKeyboardController._();
  static final OnScreenKeyboardController instance = OnScreenKeyboardController._();

  bool _visible = false;
  bool get visible => _visible;

  bool autoShow = true;

  /// FocusNode del campo de texto activo (capturado al mostrar el teclado).
  FocusNode? textFocus;

  static bool get enabled =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Future<void> loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    autoShow = p.getBool('osk_auto') ?? true;
    notifyListeners();
  }

  Future<void> setAutoShow(bool v) async {
    autoShow = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool('osk_auto', v);
    notifyListeners();
  }

  void show() {
    if (_visible) return;
    textFocus = FocusManager.instance.primaryFocus;
    _visible = true;
    notifyListeners();
  }

  void hide() {
    if (!_visible) return;
    _visible = false;
    notifyListeners();
  }

  void toggle() => _visible ? hide() : show();

  // ── Inserción de texto en el campo enfocado ──────────────────────────────
  EditableTextState? _state() {
    final ctx = textFocus?.context ?? FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return null;
    return ctx.findAncestorStateOfType<EditableTextState>();
  }

  TextEditingController? _ctrl() => _state()?.widget.controller;

    void insert(String s) {
    final st = _state();
    final ctrl = st?.widget.controller;
    if (st == null || ctrl == null) return;
    final v = ctrl.value;
    final sel = v.selection;
    final text = v.text;
    String newText;
    int newOffset;
    if (!sel.isValid) {
      newText = text + s;
      newOffset = newText.length;
    } else {
      newText = text.replaceRange(sel.start, sel.end, s);
      newOffset = sel.start + s.length;
    }
    ctrl.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newOffset),
    );
    // Disparar la búsqueda viva como si el usuario hubiera tecleado.
    st.widget.onChanged?.call(newText);
  }

  void backspace() {
    final st = _state();
    final ctrl = st?.widget.controller;
    if (st == null || ctrl == null) return;
    final v = ctrl.value;
    final sel = v.selection;
    final text = v.text;
    String newText;
    int newOffset;
    if (!sel.isValid) {
      if (text.isEmpty) return;
      newText = text.substring(0, text.length - 1);
      newOffset = newText.length;
    } else if (sel.isCollapsed) {
      if (sel.start == 0) return;
      newText = text.replaceRange(sel.start - 1, sel.start, '');
      newOffset = sel.start - 1;
    } else {
      newText = text.replaceRange(sel.start, sel.end, '');
      newOffset = sel.start;
    }
    ctrl.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newOffset),
    );
    st.widget.onChanged?.call(newText);
  }

  void submit() {
    final st = _state();
    final ctrl = _ctrl();
    if (st != null && ctrl != null) {
      st.widget.onSubmitted?.call(ctrl.text);
    }
    hide();
  }
}

// ── Modelo de teclas ────────────────────────────────────────────────────────
enum _KeyType { char, space, backspace, enter, shift, symbols, hide }

class _Key {
  final String label;
  final _KeyType type;
  final int flex;
  const _Key(this.label, this.type, [this.flex = 1]);
}

/// Host global: escucha el foco (auto-show), el mando, y pinta el teclado.
class OnScreenKeyboardHost extends StatefulWidget {
  const OnScreenKeyboardHost({super.key});
  @override
  State<OnScreenKeyboardHost> createState() => _OnScreenKeyboardHostState();
}

class _OnScreenKeyboardHostState extends State<OnScreenKeyboardHost> {
  StreamSubscription<GamepadAction>? _gpSub;
  int _row = 0;
  int _col = 0;
  bool _shift = false;
  bool _symbols = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocusChange);
    _gpSub = GamepadService.instance.actions.listen(_onGamepad);
    OnScreenKeyboardController.instance.loadPrefs();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChange);
    _gpSub?.cancel();
    super.dispose();
  }

  bool _inText() =>
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  void _onFocusChange() {
    if (!OnScreenKeyboardController.enabled) return;
    final c = OnScreenKeyboardController.instance;
    final inText = _inText();
    if (inText && c.autoShow) {
      c.show();
    } else if (!inText && c.visible) {
      c.hide();
    }
  }

    void _onGamepad(GamepadAction a) {
    final c = OnScreenKeyboardController.instance;
    if (!c.visible) {
      // Con el teclado oculto pero escribiendo: View lo muestra.
      if (a == GamepadAction.menu && _inText()) c.show();
      return;
    }

    // ── Atajos directos (sin mover el cursor del teclado) ──
    if (a == GamepadAction.search) {
      // X → borrar
      c.backspace();
      return;
    }
    if (a == GamepadAction.fullscreen) {
      // Start → Enter (submit)
      c.submit();
      return;
    }
    if (a == GamepadAction.volUp) {
      // RT → espacio
      c.insert(' ');
      return;
    }

    // ── Navegación normal por el teclado ──
    final rows = _layout();
    switch (a) {
      case GamepadAction.left:
        setState(() => _col = (_col - 1).clamp(0, rows[_row].length - 1));
      case GamepadAction.right:
        setState(() => _col = (_col + 1).clamp(0, rows[_row].length - 1));
      case GamepadAction.up:
        setState(() {
          _row = (_row - 1).clamp(0, rows.length - 1);
          _col = _col.clamp(0, rows[_row].length - 1);
        });
      case GamepadAction.down:
        setState(() {
          _row = (_row + 1).clamp(0, rows.length - 1);
          _col = _col.clamp(0, rows[_row].length - 1);
        });
      case GamepadAction.select:
        _press(rows[_row][_col]);
      case GamepadAction.back:
        c.hide();
      case GamepadAction.menu:
        setState(() => _shift = !_shift);
      case GamepadAction.tabPrev:
      case GamepadAction.tabNext:
        setState(() {
          _symbols = !_symbols;
          _row = 0;
          _col = 0;
        });
      default:
        break;
    }
  }

  // ── Layouts ──────────────────────────────────────────────────────────────
  List<List<_Key>> _layout() {
    if (_symbols) {
      return _shift
          ? const [
              [
                _Key('|', _KeyType.char), _Key('€', _KeyType.char), _Key('£', _KeyType.char),
                _Key('¥', _KeyType.char), _Key('§', _KeyType.char), _Key('¶', _KeyType.char),
                _Key('†', _KeyType.char), _Key('‡', _KeyType.char), _Key('©', _KeyType.char),
                _Key('®', _KeyType.char),
              ],
              [
                _Key('™', _KeyType.char), _Key('°', _KeyType.char), _Key('¿', _KeyType.char),
                _Key('¡', _KeyType.char), _Key('«', _KeyType.char), _Key('»', _KeyType.char),
                _Key('“', _KeyType.char), _Key('”', _KeyType.char), _Key('‘', _KeyType.char),
                _Key('’', _KeyType.char),
              ],
              [
                _Key('⇧', _KeyType.shift), _Key('µ', _KeyType.char), _Key('·', _KeyType.char),
                _Key('¬', _KeyType.char), _Key('¦', _KeyType.char), _Key('¨', _KeyType.char),
                _Key('´', _KeyType.char), _Key('`', _KeyType.char), _Key('^', _KeyType.char),
                _Key('⌫', _KeyType.backspace),
              ],
              [
                _Key('ABC', _KeyType.symbols, 2), _Key(',', _KeyType.char),
                _Key('␣', _KeyType.space, 4), _Key('.', _KeyType.char), _Key('⏎', _KeyType.enter, 2),
              ],
            ]
          : const [
              [
                _Key('1', _KeyType.char), _Key('2', _KeyType.char), _Key('3', _KeyType.char),
                _Key('4', _KeyType.char), _Key('5', _KeyType.char), _Key('6', _KeyType.char),
                _Key('7', _KeyType.char), _Key('8', _KeyType.char), _Key('9', _KeyType.char),
                _Key('0', _KeyType.char),
              ],
              [
                _Key('@', _KeyType.char), _Key('#', _KeyType.char), _Key('\$', _KeyType.char),
                _Key('%', _KeyType.char), _Key('&', _KeyType.char), _Key('*', _KeyType.char),
                _Key('-', _KeyType.char), _Key('+', _KeyType.char), _Key('(', _KeyType.char),
                _Key(')', _KeyType.char),
              ],
              [
                _Key('⇧', _KeyType.shift), _Key('!', _KeyType.char), _Key('?', _KeyType.char),
                _Key('"', _KeyType.char), _Key("'", _KeyType.char), _Key(':', _KeyType.char),
                _Key(';', _KeyType.char), _Key('/', _KeyType.char), _Key('=', _KeyType.char),
                _Key('⌫', _KeyType.backspace),
              ],
              [
                _Key('ABC', _KeyType.symbols, 2), _Key(',', _KeyType.char),
                _Key('␣', _KeyType.space, 4), _Key('.', _KeyType.char), _Key('⏎', _KeyType.enter, 2),
              ],
            ];
    }
    String c(String s) => _shift ? s.toUpperCase() : s;
    return [
      [
        _Key(c('q'), _KeyType.char), _Key(c('w'), _KeyType.char), _Key(c('e'), _KeyType.char),
        _Key(c('r'), _KeyType.char), _Key(c('t'), _KeyType.char), _Key(c('y'), _KeyType.char),
        _Key(c('u'), _KeyType.char), _Key(c('i'), _KeyType.char), _Key(c('o'), _KeyType.char),
        _Key(c('p'), _KeyType.char),
      ],
      [
        _Key(c('a'), _KeyType.char), _Key(c('s'), _KeyType.char), _Key(c('d'), _KeyType.char),
        _Key(c('f'), _KeyType.char), _Key(c('g'), _KeyType.char), _Key(c('h'), _KeyType.char),
        _Key(c('j'), _KeyType.char), _Key(c('k'), _KeyType.char), _Key(c('l'), _KeyType.char),
        _Key(c('ñ'), _KeyType.char),
      ],
      [
        const _Key('⇧', _KeyType.shift),
        _Key(c('z'), _KeyType.char), _Key(c('x'), _KeyType.char), _Key(c('v'), _KeyType.char),
        _Key(c('b'), _KeyType.char), _Key(c('n'), _KeyType.char), _Key(c('m'), _KeyType.char),
        _Key(',', _KeyType.char), _Key('.', _KeyType.char),
        const _Key('⌫', _KeyType.backspace),
      ],
      [
        const _Key('123', _KeyType.symbols, 2),
        const _Key(',', _KeyType.char),
        const _Key('␣', _KeyType.space, 4),
        const _Key('.', _KeyType.char),
        const _Key('⏎', _KeyType.enter, 2),
      ],
    ];
  }

  void _press(_Key k) {
    final c = OnScreenKeyboardController.instance;
    switch (k.type) {
      case _KeyType.char:
        c.insert(k.label);
      case _KeyType.space:
        c.insert(' ');
      case _KeyType.backspace:
        c.backspace();
      case _KeyType.enter:
        c.submit();
      case _KeyType.shift:
        setState(() => _shift = !_shift);
      case _KeyType.symbols:
        setState(() {
          _symbols = !_symbols;
          _row = 0;
          _col = 0;
        });
      case _KeyType.hide:
        c.hide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OnScreenKeyboardController.instance;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (!OnScreenKeyboardController.enabled || !c.visible) {
          return const SizedBox.shrink();
        }
        final rows = _layout();
        final w = MediaQuery.sizeOf(context).width;
        final kbW = w < 700 ? w - 24 : 680.0;
        return Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: kbW,
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              decoration: BoxDecoration(
                color: const Color(0xF00C1512),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white24),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: 30, offset: const Offset(0, -6))],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(Icons.keyboard_rounded, color: accent, size: 18),
                      const SizedBox(width: 8),
                      Text('Teclado en pantalla', style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w700)),
                      const Spacer(),
                                            // ✅ DESPUÉS: IconButton directo (el icono ya indica el estado)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => c.setAutoShow(!c.autoShow),
                        icon: Icon(
                          c.autoShow ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                          color: c.autoShow ? accent : muted,
                          size: 18,
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: c.hide,
                        icon: const Icon(Icons.keyboard_hide_rounded, color: Colors.white70, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  for (var r = 0; r < rows.length; r++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          for (var k = 0; k < rows[r].length; k++)
                            Expanded(
                              flex: rows[r][k].flex,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2.5),
                                child: _keyTile(rows[r][k], r == _row && k == _col, () {
                                  setState(() {
                                    _row = r;
                                    _col = k;
                                  });
                                  _press(rows[r][k]);
                                }),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _keyTile(_Key k, bool cursor, VoidCallback onTap) {
    final isAction = k.type != _KeyType.char && k.type != _KeyType.space;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        height: 44,
        decoration: BoxDecoration(
          color: cursor
              ? accent
              : isAction
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: cursor ? Colors.white : Colors.transparent, width: cursor ? 1.5 : 0),
          boxShadow: cursor ? [BoxShadow(color: accent.withValues(alpha: 0.6), blurRadius: 14)] : null,
        ),
        alignment: Alignment.center,
        child: k.type == _KeyType.backspace || k.type == _KeyType.enter || k.type == _KeyType.shift || k.type == _KeyType.symbols
            ? Icon(
                k.type == _KeyType.backspace
                    ? Icons.backspace_outlined
                    : k.type == _KeyType.enter
                        ? Icons.keyboard_return_rounded
                        : k.type == _KeyType.shift
                            ? Icons.arrow_upward_rounded
                            : Icons.tag_rounded,
                color: cursor ? Colors.white : Colors.white70,
                size: 18,
              )
            : Text(
                k.label,
                style: TextStyle(
                  color: cursor ? Colors.white : Colors.white70,
                  fontWeight: FontWeight.w700,
                  fontSize: k.type == _KeyType.space ? 12 : 15,
                ),
              ),
      ),
    );
  }
}