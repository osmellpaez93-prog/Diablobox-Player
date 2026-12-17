import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/legacy.dart';
import 'catalog_cache.dart';
import 'downloads.dart';
import 'epg_cache.dart';
import 'home_config.dart';
import 'models.dart';
import 'playback.dart';
import 'recorder.dart';
import 'session.dart';
import 'stats.dart';
import 'store.dart';
import 'library.dart';
import 'theme.dart';
import 'widgets.dart';
import 'xtream.dart';
import 'screens/login_screen.dart';
import 'screens/player_host.dart';
import 'screens/shell.dart';
import 'gamepad/gamepad_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Bloquear orientación horizontal en todos los dispositivos (Android/Tablet/TV).
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Desktop: enable window control (used for real fullscreen in the player).
  if (!kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
    await windowManager.ensureInitialized();
  }
  MediaKit.ensureInitialized(); // libmpv — native TS/MKV/HLS playback

  // Never show a blank/white error screen — paint errors on the dark canvas.
  ErrorWidget.builder = (details) => Container(
        color: bg,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Text(
          details.exceptionAsString(),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFFFF8FA3), fontSize: 13),
        ),
      );

  runApp(const DiabloBoxApp());
}

class DiabloBoxApp extends StatelessWidget {
  const DiabloBoxApp({super.key});
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ThemeController.instance.listenable,
      builder: (context, _) {
        final mode = ThemeController.instance.mode.value;
        final accent = ThemeController.instance.accent.value;
        final platform = MediaQuery.maybePlatformBrightnessOf(context) ?? Brightness.dark;
        resolvePalette(mode, platform);
        final app = MaterialApp(
          title: 'DiabloBox Player',
          debugShowCheckedModeBanner: false,
          navigatorKey: rootNavKey,
          theme: buildTheme(lightPaletteFor(accent)),
          darkTheme: buildTheme(darkPaletteFor(accent)),
          themeMode: mode,
          themeAnimationDuration: Duration.zero,
          builder: (context, child) => Stack(
            children: [
              child ?? const SizedBox.shrink(),
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: Overlay(
                    initialEntries: [
                      OverlayEntry(maintainState: true, opaque: false, builder: (_) => const PlayerHost()),
                    ],
                  ),
                ),
              ),
            ],
          ),
          home: _Gate(),
        );
        // Workaround del bug del engine Windows (flutter/flutter#182444):
        // Tooltip + ListView corrompen el AXTree del puente de accesibilidad y
        // spamean "Failed to update ui::AXTree". En Windows no usamos lectores
        // de pantalla (app de TV/mando), así que excluimos semantics ahí.
        // Android/iOS conservan semantics (TalkBack/VoiceOver).
        if (!kIsWeb && Platform.isWindows) {
          return ExcludeSemantics(excluding: true, child: app);
        }
        return app;
      },
    );
  }
}

class _Gate extends StatefulWidget {
  const _Gate();
  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> with WidgetsBindingObserver {
  XtreamCredentials? _creds;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Library.instance.load();
    HomeConfig.instance.load();
    WatchStats.instance.load();
    ThemeController.instance.load();
    Downloads.instance.load();
    Recorder.instance.load();

    // Inicializar servicio de gamepad (solo en desktop)
    GamepadService.instance.init();

    Store.active().then((c) => setState(() {
          _creds = c;
          _loading = false;
        }));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GamepadService.instance.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Notificar al servicio de gamepad cuando la ventana pierde/recupera foco
    GamepadService.instance.setWindowFocused(state == AppLifecycleState.resumed);
  }

  XtreamClient? _client;

  void _activate(XtreamCredentials c) => setState(() {
        _creds = c;
        _client = null;
        PlaybackController.instance.stop();
        CatalogCache.instance.clear();
        EpgCache.instance.clear();
      });

  void _onLogin(XtreamCredentials c) => _activate(c);

  Future<void> _switchTo(XtreamCredentials c) async {
    await Store.setActive(c);
    if (mounted) _activate(c);
  }

  void _onLogout() => setState(() {
        _creds = null;
        _client = null;
        PlaybackController.instance.stop();
        CatalogCache.instance.clear();
        EpgCache.instance.clear();
      });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance.mode,
      builder: (context, mode, _) {
        resolvePalette(mode, MediaQuery.platformBrightnessOf(context));
        if (_loading) {
          return const Scaffold(body: BrandedLoading(background: true));
        }
        if (_creds == null) return LoginScreen(onLogin: _onLogin);
        _client ??= XtreamClient(_creds!);
        activeClient = _client;
        return HomeShell(
          key: ValueKey('${_creds!.baseUrl}|${_creds!.username}'),
          client: _client!,
          onLogout: _onLogout,
          onSwitch: _switchTo,
        );
      },
    );
  }
}