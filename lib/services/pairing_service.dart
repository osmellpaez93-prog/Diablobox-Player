import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

class PairingService {
  static final PairingService instance = PairingService._();
  PairingService._();

  HttpServer? _server;
  String? _pin;
  String? _receivedCredentials;
  Timer? _autoStopTimer;

  Future<({String ip, int port, String pin})> startServer() async {
    await stopServer();
    _pin = (100000 + (DateTime.now().millisecondsSinceEpoch % 900000)).toString();
    _receivedCredentials = null;

    _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    final port = _server!.port;

    String ip = '127.0.0.1';
    for (final iface in await NetworkInterface.list()) {
      for (final addr in iface.addresses) {
        if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
          ip = addr.address;
          break;
        }
      }
      if (ip != '127.0.0.1') break;
    }

    debugPrint('[Pairing] http://$ip:$port PIN=$_pin');

    _autoStopTimer = Timer(const Duration(minutes: 5), () {
      if (isRunning) stopServer();
    });

    _server!.listen((req) async {
      req.response.headers.set('Access-Control-Allow-Origin', '*');

      if (req.method == 'GET' && req.uri.path == '/') {
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.html
          ..write(_webPage(_pin!));
        await req.response.close();
      } else if (req.method == 'POST' && req.uri.path == '/pair') {
        final body = await utf8.decoder.bind(req).join();
        try {
          final data = jsonDecode(body) as Map<String, dynamic>;
          if (data['pin']?.toString() != _pin) {
            req.response
              ..statusCode = 403
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'error': 'PIN incorrecto'}));
            await req.response.close();
            return;
          }
          final baseUrl = data['baseUrl']?.toString().trim() ?? '';
          final username = data['username']?.toString().trim() ?? '';
          final password = data['password']?.toString().trim() ?? '';
          if (baseUrl.isEmpty || username.isEmpty || password.isEmpty) {
            req.response
              ..statusCode = 400
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'error': 'Faltan credenciales'}));
            await req.response.close();
            return;
          }
          _receivedCredentials = jsonEncode({
            'baseUrl': baseUrl, 'username': username, 'password': password,
          });
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'ok': true}));
          await req.response.close();
          debugPrint('[Pairing] Credenciales recibidas ✓');
        } catch (_) {
          req.response
            ..statusCode = 400
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'JSON inválido'}));
          await req.response.close();
        }
      } else if (req.method == 'GET' && req.uri.path == '/status') {
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'waiting': _receivedCredentials == null}));
        await req.response.close();
      } else {
        req.response.statusCode = 404;
        await req.response.close();
      }
    });

    return (ip: ip, port: port, pin: _pin!);
  }

  Future<void> stopServer() async {
    _autoStopTimer?.cancel();
    _autoStopTimer = null;
    await _server?.close(force: true);
    _server = null;
    _pin = null;
  }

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

  static Future<void> sendCredentials({
    required String targetIp,
    required int targetPort,
    required String pin,
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.postUrl(Uri.parse('http://$targetIp:$targetPort/pair'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'pin': pin, 'baseUrl': baseUrl, 'username': username, 'password': password,
      }));
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        final err = (jsonDecode(body) as Map)['error'] ?? 'Error desconocido';
        throw Exception(err.toString());
      }
    } finally {
      client.close();
    }
  }

  String _webPage(String pin) => '''<!DOCTYPE html>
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
.pin{font-size:28px;letter-spacing:8px;font-weight:900;color:#3ddc97;text-align:center;margin:10px 0}
</style></head><body>
<div class="card">
<h1>DiabloBox</h1>
<p class="sub">Envía tus credenciales al TV. Introduce el PIN que ves en la pantalla.</p>
<label>PIN del TV</label>
<div class="pin">$pin</div>
<input id="pin" placeholder="Confirma el PIN" maxlength="6" inputmode="numeric">
<label>Server URL</label>
<input id="url" placeholder="http://host:8080">
<label>Username</label>
<input id="user" placeholder="usuario">
<label>Password</label>
<input id="pass" type="password" placeholder="contraseña">
<button id="btn" onclick="send()">Enviar al TV</button>
<div id="msg" class="msg"></div>
</div>
<script>
async function send(){
 const b=document.getElementById('btn'),m=document.getElementById('msg');
 b.disabled=true;m.className='msg';
 try{
  const r=await fetch('/pair',{method:'POST',headers:{'Content-Type':'application/json'},
   body:JSON.stringify({
    pin:document.getElementById('pin').value.trim(),
    baseUrl:document.getElementById('url').value.trim(),
    username:document.getElementById('user').value.trim(),
    password:document.getElementById('pass').value.trim()
   })});
  const d=await r.json();
  if(r.ok){m.className='msg ok';m.textContent='✓ Enviado. Vuelve al TV.';}
  else{m.className='msg err';m.textContent=d.error||'Error';b.disabled=false;}
 }catch(e){m.className='msg err';m.textContent=e.message;b.disabled=false;}
}
</script></body></html>''';
}