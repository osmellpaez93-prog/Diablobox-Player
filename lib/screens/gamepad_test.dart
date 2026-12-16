import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gamepads/gamepads.dart';
import 'package:path_provider/path_provider.dart';
import '../theme.dart';

/// Pantalla de diagnóstico del mando. Muestra mandos conectados, eventos
/// normalizados (nombres consistentes) y eventos crudos (plataforma-specific).
/// Solo accesible en modo debug.
class GamepadTestScreen extends StatefulWidget {
  const GamepadTestScreen({super.key});
  @override
  State<GamepadTestScreen> createState() => _GamepadTestScreenState();
}

class _GamepadTestScreenState extends State<GamepadTestScreen> {
  List<GamepadController> _gamepads = [];
  final List<String> _normalizedLog = [];
  final List<String> _rawLog = [];
  StreamSubscription? _onConnectedSub;
  StreamSubscription? _onDisconnectedSub;
  StreamSubscription? _normalizedSub;
  StreamSubscription? _rawSub;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // Lista inicial de mandos
    final pads = await Gamepads.list();
    if (mounted) setState(() => _gamepads = pads);

    // Conexión/desconexión
    _onConnectedSub = Gamepads.onConnected.listen((event) {
      _addLog(_normalizedLog, '🔌 Conectado: ${event.name} (${event.gamepadId})');
      Gamepads.list().then((pads) {
        if (mounted) setState(() => _gamepads = pads);
      });
    });

    _onDisconnectedSub = Gamepads.onDisconnected.listen((event) {
      _addLog(_normalizedLog, '🔌 Desconectado: ${event.name} (${event.gamepadId})');
      Gamepads.list().then((pads) {
        if (mounted) setState(() => _gamepads = pads);
      });
    });

    // Eventos normalizados
    _normalizedSub = Gamepads.normalizedEvents.listen((event) {
      final btn = event.button?.name ?? '—';
      final axis = event.axis?.name ?? '—';
      final value = event.value.toStringAsFixed(3);
      _addLog(_normalizedLog, '$btn | $axis | $value');
    });

    // Eventos crudos
    _rawSub = Gamepads.events.listen((event) {
      _addLog(_rawLog, '${event.key} | ${event.value.toStringAsFixed(3)} | ${event.type.name}');
    });
  }

  void _addLog(List<String> log, String msg) {
    log.insert(0, '[${DateTime.now().toIso8601String().substring(11, 19)}] $msg');
    if (log.length > 50) log.removeLast();
    if (mounted) setState(() {});
  }

  Future<void> _testRumble() async {
    if (_gamepads.isEmpty) return;
    final pad = _gamepads.first;
    if (await pad.hasRumble()) {
      await pad.rumble(
        lowFrequency: 0.6,
        highFrequency: 0.3,
        duration: const Duration(milliseconds: 500),
      );
      _addLog(_normalizedLog, '📳 Vibración probada en ${pad.name}');
    } else {
      _addLog(_normalizedLog, '⚠ ${pad.name} no soporta vibración');
    }
  }

  Future<void> _copyLogs() async {
    final text = '''=== NORMALIZADOS ===
${_normalizedLog.join('\n')}

=== CRUDOS ===
${_rawLog.join('\n')}''';
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Logs copiados al portapapeles'), duration: Duration(seconds: 2)),
      );
    }
  }

  Future<void> _exportLogs() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/gamepad_log_${DateTime.now().millisecondsSinceEpoch}.txt');
    final text = '''=== MANDOS CONECTADOS ===
${_gamepads.map((p) => '${p.name} (ID: ${p.id})').join('\n')}

=== NORMALIZADOS ===
${_normalizedLog.join('\n')}

=== CRUDOS ===
${_rawLog.join('\n')}''';
    await file.writeAsString(text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exportado: ${file.path}'), duration: const Duration(seconds: 3)),
      );
    }
  }

  @override
  void dispose() {
    _onConnectedSub?.cancel();
    _onDisconnectedSub?.cancel();
    _normalizedSub?.cancel();
    _rawSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: const Text('Gamepad Test'),
        backgroundColor: surface,
        actions: [
          IconButton(
            tooltip: 'Copiar logs',
            onPressed: _copyLogs,
            icon: const Icon(Icons.copy_rounded),
          ),
          IconButton(
            tooltip: 'Exportar a archivo',
            onPressed: _exportLogs,
            icon: const Icon(Icons.save_alt_rounded),
          ),
          if (_gamepads.isNotEmpty)
            IconButton(
              tooltip: 'Probar vibración',
              onPressed: _testRumble,
              icon: const Icon(Icons.vibration_rounded),
            ),
        ],
      ),
      body: Row(
        children: [
          // Panel izquierdo: mandos conectados
          SizedBox(
            width: 300,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Mandos conectados: ${_gamepads.length}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                Expanded(
                  child: _gamepads.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'No hay mandos conectados.\nConecta un Xbox controller por USB o Bluetooth.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white54),
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: _gamepads.length,
                          itemBuilder: (_, i) {
                            final pad = _gamepads[i];
                            return Card(
                              color: surfaceHi,
                              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                              child: ListTile(
                                leading: Icon(Icons.gamepad_rounded, color: accent),
                                title: Text(pad.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('ID: ${pad.id}', style: TextStyle(fontSize: 11, color: muted)),
                                    if (pad.vendorId != null) Text('Vendor: 0x${pad.vendorId!.toRadixString(16)}', style: TextStyle(fontSize: 11, color: muted)),
                                    if (pad.productId != null) Text('Product: 0x${pad.productId!.toRadixString(16)}', style: TextStyle(fontSize: 11, color: muted)),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          // Panel central: eventos normalizados
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Eventos normalizados',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                Expanded(
                  child: Container(
                    color: surfaceHi.withValues(alpha: 0.3),
                    child: ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: _normalizedLog.length,
                      itemBuilder: (_, i) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          _normalizedLog[i],
                          style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Panel derecho: eventos crudos
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Eventos crudos (plataforma)',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                Expanded(
                  child: Container(
                    color: surfaceHi.withValues(alpha: 0.3),
                    child: ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: _rawLog.length,
                      itemBuilder: (_, i) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          _rawLog[i],
                          style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}