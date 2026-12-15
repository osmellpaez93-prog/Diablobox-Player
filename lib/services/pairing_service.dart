import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';

/// Servicio de emparejamiento local (TV/PC ↔ Teléfono).
///
/// - TV/PC: levanta un HttpServer que sirve una página web donde el móvil
///   introduce las credenciales. Para conectar sin teclear la IP, la pantalla
///   muestra un QR con la URL de emparejamiento ([pairingUri]); al escanearlo
///   con la cámara del móvil se abre la página con el PIN ya rellenado.
/// - Teléfono: puede usar la página web o, desde la app, escanear el QR con
///   [parsePairingUri] y llamar a [sendCredentials].
class PairingService {
  static final PairingService instance = PairingService._();
  PairingService._();

  // ─── Configuración ───────────────────────────────────────────────────────
  static const int _preferredPort = 8765;
  static const int _maxBodyBytes = 4 * 1024; // 4 KB
  static const Duration _readTimeout = Duration(seconds: 10);
  static const Duration _connectionTimeout = Duration(seconds: 10);
  static const Duration _autoStopDelay = Duration(seconds: 3);
  static const int _maxPinAttempts = 5;

  // ─── Estado ──────────────────────────────────────────────────────────────
  HttpServer? _server;
  String? _pin;
  String? _receivedCredentials;
  Timer? _autoStopTimer;
  Timer? _pinAttemptResetTimer;
  int _failedPinAttempts = 0;
  bool _locked = false;
  List<String> _candidates = const [];

  // ─── Interfaces filtradas ────────────────────────────────────────────────
  static const List<String> _virtualNamePatterns = [
    'vethernet', 'vmware', 'virtualbox', 'docker', 'wsl', 'hyper-v',
    'tun', 'tap', 'utun', 'rmnet', 'vpn', 'wg', 'br-', 'vbox',
  ];

  static const List<String> _preferredNamePatterns = [
    'wi-fi', 'wifi', 'wlan', 'ethernet', 'eth', 'en0', 'en1',
  ];

  // ─── API pública ─────────────────────────────────────────────────────────

  /// Inicia el servidor. Devuelve IP elegida, puerto y PIN.
  Future<({String ip, int port, String pin})> startServer() async {
    await stopServer();

    // PIN aleatorio seguro de 6 dígitos
    _pin = _generatePin();
    _failedPinAttempts = 0;
    _locked = false;
    _receivedCredentials = null;

    // Elegir IP local
    _candidates = await localAddresses();
    final ip = _candidates.isNotEmpty ? _candidates.first : '127.0.0.1';
    debugPrint('[Pairing] IPs candidatas: ${_candidates.join(", ")}');
    debugPrint('[Pairing] IP elegida: $ip');

    // Intentar puerto fijo, fallback aleatorio
    int port = _preferredPort;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } on SocketException {
      debugPrint('[Pairing] Puerto $port ocupado, usando aleatorio');
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      port = _server!.port;
    }

    debugPrint('[Pairing] ${pairingUri(ip, port, _pin!)}');

    // Auto-stop si nadie se conecta en 5 minutos
    _autoStopTimer = Timer(const Duration(minutes: 5), () {
      if (isRunning && _receivedCredentials == null) {
        debugPrint('[Pairing] Timeout 5 min sin credenciales');
        stopServer();
      }
    });

    // Reset de intentos de PIN cada 2 minutos
    _pinAttemptResetTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (_failedPinAttempts > 0) {
        debugPrint('[Pairing] Reset de intentos de PIN');
        _failedPinAttempts = 0;
        _locked = false;
      }
    });

    _server!.listen(
      _handleRequest,
      onError: (e) => debugPrint('[Pairing] Error en listen: $e'),
    );

    return (ip: ip, port: port, pin: _pin!);
  }

  /// Detiene el servidor. NO borra las credenciales recibidas: así la UI puede
  /// leerlas aunque el auto-stop se haya disparado antes de su siguiente
  /// consulta. Se limpian en el siguiente [startServer] o con [clearCredentials].
  Future<void> stopServer() async {
    _autoStopTimer?.cancel();
    _autoStopTimer = null;
    _pinAttemptResetTimer?.cancel();
    _pinAttemptResetTimer = null;
    await _server?.close(force: true);
    _server = null;
    _pin = null;
    _failedPinAttempts = 0;
    _locked = false;
  }

  void clearCredentials() => _receivedCredentials = null;

  Map<String, String>? getReceivedCredentials() {
    if (_receivedCredentials == null) return null;
    try {
      final d = jsonDecode(_receivedCredentials!) as Map<String, dynamic>;
      return {
        'baseUrl': d['baseUrl'].toString(),
        'username': d['username'].toString(),
        'password': d['password'].toString(),
      };
    } catch (_) {
      return null;
    }
  }

  bool get isRunning => _server != null;
  String? get currentPin => _pin;

  /// IPs candidatas de la última llamada a [startServer] (para que la UI
  /// permita cambiar de IP si la primera no conecta).
  List<String> get candidateIps => List.unmodifiable(_candidates);

  // ─── QR ──────────────────────────────────────────────────────────────────

  /// URL que va dentro del QR. Funciona con la cámara nativa del móvil (abre
  /// la página del servidor con el PIN ya rellenado) y con el escáner de la app.
  static Uri pairingUri(String ip, int port, String pin) =>
    Uri(scheme: 'http', host: ip, port: port, path: '/', queryParameters: {'pin': pin});

  /// Interpreta el texto leído de un QR. Devuelve null si no es un QR de
  /// emparejamiento válido (http, host privado o local, puerto y PIN de 6 dígitos).
  static ({String ip, int port, String pin})? parsePairingUri(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'http' || uri.host.isEmpty || !uri.hasPort) return null;
    final pin = uri.queryParameters['pin'] ?? '';
    if (!RegExp(r'^[0-9]{6}$').hasMatch(pin)) return null;
    if (!_isPrivateOrLocal(uri.host)) return null;
    return (ip: uri.host, port: uri.port, pin: pin);
  }

  static bool _isPrivateOrLocal(String host) {
    if (host == 'localhost') return true;
    final parts = host.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null)) return false;
    final a = parts[0]!, b = parts[1]!;
    return a == 10 || a == 127 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
  }

  /// Devuelve todas las IPs candidatas, primero las de interfaces con nombre
  /// típico de Wi-Fi/Ethernet. Excluye adaptadores virtuales y rangos públicos.
  Future<List<String>> localAddresses() async {
    final preferred = <String>[];
    final others = <String>[];
    try {
      final ifaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in ifaces) {
        final name = iface.name.toLowerCase();
        if (_virtualNamePatterns.any((p) => name.contains(p))) continue;
        final isPreferred = _preferredNamePatterns.any((p) => name.contains(p));
        for (final addr in iface.addresses) {
          if (addr.isLoopback || addr.type != InternetAddressType.IPv4) continue;
          if (!_isPrivateIp(addr.address)) continue;
          (isPreferred ? preferred : others).add(addr.address);
        }
      }
    } catch (e) {
      debugPrint('[Pairing] Error listando interfaces: $e');
    }
    return {...preferred, ...others}.toList();
  }

  /// Cliente: envía credenciales al TV/PC.
  static Future<void> sendCredentials({
    required String targetIp,
    required int targetPort,
    required String pin,
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    final client = HttpClient()..connectionTimeout = _connectionTimeout;
    try {
      final req = await client.postUrl(Uri.parse('http://$targetIp:$targetPort/pair'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'pin': pin,
        'baseUrl': baseUrl,
        'username': username,
        'password': password,
      }));
      final res = await req.close().timeout(_readTimeout);
      final body = await res.transform(utf8.decoder).join();

      if (res.statusCode == 403) {
        throw Exception('PIN incorrecto');
      }
      if (res.statusCode == 429) {
        throw Exception('Demasiados intentos. El servidor está bloqueado temporalmente.');
      }
      if (res.statusCode == 404) {
        throw Exception('Servidor no válido (no es DiabloBox).');
      }
      if (res.statusCode != 200) {
        String msg = 'Error del servidor (${res.statusCode})';
        try {
          final err = (jsonDecode(body) as Map)['error'];
          if (err != null) msg = err.toString();
        } catch (_) {}
        throw Exception(msg);
      }

      // Validar que sea JSON con ok:true
      Object? decoded;
      try {
        decoded = jsonDecode(body);
      } on FormatException {
        throw Exception('Respuesta no es JSON válido.');
      }
      if (decoded is! Map || decoded['ok'] != true) {
        throw Exception('Respuesta no válida del servidor.');
      }
    } on TimeoutException {
      throw Exception('Tiempo agotado. Verifica que el TV esté en la misma red.');
    } on SocketException {
      throw Exception('Sin conexión. Verifica IP y puerto.');
    } on HttpException {
      throw Exception('Error de conexión con el servidor.');
    } finally {
      client.close();
    }
  }

  // ─── Privados ────────────────────────────────────────────────────────────

  String _generatePin() {
    final rng = math.Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  static bool _isPrivateIp(String ip) {
    final parts = ip.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null)) return false;
    final a = parts[0]!, b = parts[1]!;
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final path = req.uri.path;

      if (req.method == 'GET' && path == '/') {
        await _servePage(req);
      } else if (req.method == 'POST' && path == '/pair') {
        await _handlePair(req);
      } else if (req.method == 'GET' && path == '/status') {
        await _handleStatus(req);
      } else if (req.method == 'GET' && path == '/favicon.ico') {
        req.response.statusCode = 204;
        await req.response.close();
      } else {
        req.response.statusCode = req.method == 'POST' ? 405 : 404;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'error': 'Not found'}));
        await req.response.close();
      }
    } catch (e) {
      debugPrint('[Pairing] Error manejando ${req.method} ${req.uri.path}: $e');
      try {
        req.response.statusCode = 500;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _servePage(HttpRequest req) async {
    req.response
      ..statusCode = 200
      ..headers.contentType = ContentType.html
      ..headers.set('Cache-Control', 'no-store')
      ..write(_webPage());
    await req.response.close();
  }

  Future<void> _handleStatus(HttpRequest req) async {
    req.response
      ..statusCode = 200
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'waiting': _receivedCredentials == null && !_locked}));
    await req.response.close();
  }

  Future<void> _handlePair(HttpRequest req) async {
    if (_locked) {
      req.response
        ..statusCode = 429
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'Servidor bloqueado por demasiados intentos.'}));
      await req.response.close();
      return;
    }

    // Leer cuerpo con límite
    final bodyBytes = <int>[];
    try {
      await for (final chunk in req.timeout(_readTimeout)) {
        bodyBytes.addAll(chunk);
        if (bodyBytes.length > _maxBodyBytes) {
          req.response
            ..statusCode = 413
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'Cuerpo demasiado grande'}));
          await req.response.close();
          return;
        }
      }
    } catch (_) {
      req.response
        ..statusCode = 408
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'Timeout de lectura'}));
      await req.response.close();
      return;
    }

    final body = utf8.decode(bodyBytes, allowMalformed: true);
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      req.response
        ..statusCode = 400
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'JSON inválido'}));
      await req.response.close();
      return;
    }

    // Validar PIN (exacto)
    final reqPin = data['pin']?.toString() ?? '';
    if (reqPin != _pin) {
      _failedPinAttempts++;
      debugPrint('[Pairing] PIN incorrecto ($_failedPinAttempts/$_maxPinAttempts)');
      if (_failedPinAttempts >= _maxPinAttempts) {
        _locked = true;
        req.response
          ..statusCode = 429
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'error': 'Demasiados intentos. Servidor bloqueado.'}));
        await req.response.close();
        return;
      }
      req.response
        ..statusCode = 403
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'PIN incorrecto'}));
      await req.response.close();
      return;
    }

    // Validar credenciales (NO trim a password)
    final baseUrl = (data['baseUrl']?.toString() ?? '').trim();
    final username = (data['username']?.toString() ?? '').trim();
    final password = data['password']?.toString() ?? '';

    if (baseUrl.isEmpty || username.isEmpty || password.isEmpty) {
      req.response
        ..statusCode = 400
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'Faltan credenciales'}));
      await req.response.close();
      return;
    }

    _receivedCredentials = jsonEncode({
      'baseUrl': baseUrl,
      'username': username,
      'password': password,
    });

    req.response
      ..statusCode = 200
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'ok': true}));
    await req.response.close();

    debugPrint('[Pairing] Credenciales recibidas ✓');

    // Auto-stop tras 3s para que /status refleje el cambio
    Timer(_autoStopDelay, () {
      if (isRunning) stopServer();
    });
  }

  String _webPage() => '''<!DOCTYPE html>
<html lang="es"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>DiabloBox — Enviar credenciales</title>
<style>
*{box-sizing:border-box;margin:0;padding:0}
body{font-family:-apple-system,Segoe UI,Roboto,sans-serif;background:#0a1410;color:#fff;padding:24px;min-height:100vh}
.card{max-width:420px;margin:0 auto;background:#12241c;border:1px solid #2a4a3a;border-radius:18px;padding:28px}
h1{font-size:22px;margin-bottom:6px}
.sub{color:#8fa89b;font-size:13px;margin-bottom:20px}
label{display:block;font-size:12px;font-weight:700;color:#8fa89b;margin:14px 0 6px;text-transform:uppercase;letter-spacing:.5px}
input{width:100%;padding:12px 14px;background:#0a1410;border:1px solid #2a4a3a;border-radius:10px;color:#fff;font-size:14px}
input:focus{outline:none;border-color:#3ddc97}
button{width:100%;margin-top:22px;padding:14px;background:#3ddc97;color:#0a1410;border:none;border-radius:12px;font-size:15px;font-weight:800;cursor:pointer}
button:disabled{opacity:.5}
.msg{margin-top:14px;padding:12px;border-radius:10px;font-size:13px;display:none}
.msg.ok{display:block;background:rgba(61,220,151,.15);color:#3ddc97}
.msg.err{display:block;background:rgba(255,100,120,.15);color:#ff6478}
</style></head><body>
<div class="card">
<h1>DiabloBox</h1>
<p class="sub" id="sub">Introduce el PIN que ves en la pantalla del TV y tus credenciales.</p>
<label>PIN del TV (6 dígitos)</label>
<input id="pin" placeholder="Ej: 482910" maxlength="6" inputmode="numeric" autocomplete="off">
<label>Server URL</label>
<input id="url" placeholder="http://host:8080" autocomplete="off">
<label>Username</label>
<input id="user" placeholder="usuario" autocomplete="off">
<label>Password</label>
<input id="pass" type="password" placeholder="contraseña" autocomplete="off">
<button id="btn" onclick="send()">Enviar al TV</button>
<div id="msg" class="msg"></div>
</div>
<script>
// Si se llegó escaneando el QR, el PIN viene en la URL (?pin=123456)
(function(){
 var qp=new URLSearchParams(location.search).get('pin');
 if(qp){
  document.getElementById('pin').value=qp.replace(/[^0-9]/g,'').slice(0,6);
  document.getElementById('sub').textContent='PIN detectado desde el QR. Introduce tus credenciales.';
 }
})();
async function send(){
 const b=document.getElementById('btn'),m=document.getElementById('msg');
 b.disabled=true;m.className='msg';
 try{
  const r=await fetch('/pair',{method:'POST',headers:{'Content-Type':'application/json'},
   body:JSON.stringify({
    pin:document.getElementById('pin').value,
    baseUrl:document.getElementById('url').value,
    username:document.getElementById('user').value,
    password:document.getElementById('pass').value
   })});
  const d=await r.json();
  if(r.ok){m.className='msg ok';m.textContent='✓ Enviado. Vuelve al TV.';b.textContent='Enviado';}
  else{m.className='msg err';m.textContent=d.error||'Error';b.disabled=false;}
 }catch(e){m.className='msg err';m.textContent=e.message;b.disabled=false;}
}
</script></body></html>''';
}