import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models.dart';
import '../store.dart';
import '../widgets.dart';
import '../theme.dart';
import '../xtream.dart';
import '../services/pairing_service.dart';

class LoginScreen extends StatefulWidget {
  final void Function(XtreamCredentials) onLogin;
  const LoginScreen({super.key, required this.onLogin});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;
  List<XtreamCredentials> _profiles = [];

  @override
  void initState() {
    super.initState();
    Store.savedProfiles().then((p) => setState(() => _profiles = p));
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _connect(XtreamCredentials c) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await XtreamClient(c).authenticate();
      await Store.setActive(c);
      if (mounted) widget.onLogin(c);
    } catch (e) {
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  Future<void> _pasteUrl() async {
    final urlCtrl = TextEditingController();
    final epgCtrl = TextEditingController();
    String? err;
    final creds = await showDialog<XtreamCredentials>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: surface,
          title: const Text('Add M3U / playlist'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: urlCtrl,
                autocorrect: false,
                enableSuggestions: false,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Playlist URL', hintText: 'https://…/playlist.m3u  or  get.php?username=…'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: epgCtrl,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(labelText: 'XMLTV EPG URL (optional)', hintText: 'https://…/epg.xml'),
              ),
              const SizedBox(height: 6),
              Text('Tip: Xtream links bring the full catalog. Plain .m3u links load live channels.',
                  style: TextStyle(color: subtle, fontSize: 11.5)),
              if (err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(err!, style: const TextStyle(color: Color(0xFFFFB4B4), fontSize: 13)),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: muted))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: bg),
              onPressed: () {
                final raw = urlCtrl.text.trim();
                if (raw.isEmpty) {
                  setLocal(() => err = 'Enter a playlist URL.');
                  return;
                }
                final x = credentialsFromUrl(raw);
                if (x != null) {
                  Navigator.pop(ctx, x);
                  return;
                }
                if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(raw)) {
                  setLocal(() => err = 'Enter a valid http(s) URL.');
                  return;
                }
                final epg = epgCtrl.text.trim();
                Navigator.pop(
                  ctx,
                  XtreamCredentials(
                    baseUrl: raw,
                    username: Uri.tryParse(raw)?.host ?? 'playlist',
                    password: '',
                    m3uUrl: raw,
                    epgUrl: epg.isEmpty ? null : epg,
                  ),
                );
              },
              child: const Text('Connect'),
            ),
          ],
        ),
      ),
    );
    if (creds != null) _connect(creds);
  }

  // ─── EMPAREJAMIENTO: Recibir (TV) ────────────────────────────────────────
  void _showReceiveDialog() {
    showDialog(context: context, builder: (_) => const _ReceivePairingDialog());
  }

  // ─── EMPAREJAMIENTO: Enviar (Teléfono) ───────────────────────────────────
  void _showSendDialog() {
    // Busca las credenciales del perfil más reciente para pre-rellenar
    XtreamCredentials? current;
    if (_profiles.isNotEmpty) {
      current = _profiles.first;
    }
    showDialog(context: context, builder: (_) => _SendPairingDialog(currentCreds: current));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Positioned(
            top: -120,
            left: -80,
            child: _blob(accent.withValues(alpha: 0.18), 320),
          ),
          Positioned(bottom: -100, right: -60, child: _blob(accent2.withValues(alpha: 0.12), 280)),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wordmark(size: 42),
                    const SizedBox(height: 14),
                    Text('Sign in with your Xtream / X3U codes — or paste an M3U URL.',
                        textAlign: TextAlign.center, style: TextStyle(color: muted)),
                    const SizedBox(height: 24),
                    if (_profiles.isNotEmpty) ...[
                      ..._profiles.map((p) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _ProfileTile(profile: p, busy: _busy, onTap: () => _connect(p)),
                          )),
                      Divider(height: 28, color: line),
                    ],
                    _field(_url, 'Server URL', hint: 'http://host:8080'),
                    const SizedBox(height: 12),
                    _field(_user, 'Username'),
                    const SizedBox(height: 12),
                    _field(_pass, 'Password', obscure: true),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12)),
                        child: Text(_error!, style: const TextStyle(color: Color(0xFFFFB4B4))),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: bg,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: _busy
                            ? null
                            : () => _connect(XtreamCredentials(
                                  baseUrl: normalizeBaseUrl(_url.text),
                                  username: _user.text.trim(),
                                  password: _pass.text.trim(),
                                )),
                        child: _busy
                            ? SizedBox(
                                width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: bg))
                            : const Text('Connect', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: _busy ? null : _pasteUrl,
                      icon: Icon(Icons.link_rounded, size: 18, color: accent),
                      label: Text('Have an M3U / playlist URL?',
                          style: TextStyle(color: accent, fontWeight: FontWeight.w600)),
                    ),
                    const SizedBox(height: 12),
                    // ─── Botones de emparejamiento ───────────────────────────
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _busy ? null : _showReceiveDialog,
                            icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                            label: const Text('Recibir', style: TextStyle(fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: accent,
                              side: BorderSide(color: accent.withValues(alpha: 0.5)),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _busy ? null : _showSendDialog,
                            icon: const Icon(Icons.send_rounded, size: 18),
                            label: const Text('Enviar', style: TextStyle(fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: accent,
                              side: BorderSide(color: accent.withValues(alpha: 0.5)),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text('Credentials are stored only on this device.',
                        style: TextStyle(color: subtle, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(TextEditingController c, String label, {String? hint, bool obscure = false}) {
    return TextField(
      controller: c,
      obscureText: obscure,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(labelText: label, hintText: hint),
    );
  }

  Widget _blob(Color color, double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
      );
}

// ─── Diálogo: Recibir credenciales (TV) ────────────────────────────────────
class _ReceivePairingDialog extends StatefulWidget {
  const _ReceivePairingDialog();
  @override
  State<_ReceivePairingDialog> createState() => _ReceivePairingDialogState();
}

class _ReceivePairingDialogState extends State<_ReceivePairingDialog> {
  bool _starting = true;
  String? _ip;
  int? _port;
  String? _pin;
  String? _error;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final info = await PairingService.instance.startServer();
      if (!mounted) return;
      setState(() {
        _ip = info.ip;
        _port = info.port;
        _pin = info.pin;
        _starting = false;
      });
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _check());
    } catch (e) {
      if (mounted) setState(() {
        _starting = false;
        _error = 'No se pudo iniciar: $e';
      });
    }
  }

  void _check() {
    final creds = PairingService.instance.getReceivedCredentials();
    if (creds != null && mounted) {
      _pollTimer?.cancel();
      PairingService.instance.stopServer();
      // Llama al onLogin del padre con las credenciales recibidas
      // Necesitamos acceder al widget padre, así que cerramos y el padre las procesa
      Navigator.pop(context, creds);
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    PairingService.instance.stopServer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: surface,
      title: const Text('Recibir credenciales'),
      content: _starting
          ? const SizedBox(height: 60, child: Center(child: CircularProgressIndicator()))
          : _error != null
              ? SizedBox(
                  width: 300,
                  child: Text(_error!, style: const TextStyle(color: Color(0xFFFF8FA3))),
                )
              : SizedBox(
                  width: 320,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('En tu teléfono, abre DiabloBox y pulsa "Enviar".',
                          style: TextStyle(fontSize: 13)),
                      const SizedBox(height: 16),
                      _infoRow('IP', _ip!),
                      _infoRow('Puerto', _port.toString()),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: surfaceHi.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: accent.withValues(alpha: 0.4)),
                        ),
                        child: Center(
                          child: Text(_pin!,
                              style: TextStyle(
                                  fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: 6, color: accent)),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text('Introduce este PIN en tu teléfono.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Colors.white54)),
                      const SizedBox(height: 8),
                      Text('Expira en 5 minutos.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, color: subtle)),
                    ],
                  ),
                ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancelar', style: TextStyle(color: muted))),
      ],
    );
  }

  Widget _infoRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Text('$label: ', style: const TextStyle(fontWeight: FontWeight.w700)),
          Expanded(child: SelectableText(value, style: const TextStyle(fontFamily: 'monospace', fontSize: 13))),
        ]),
      );
}

// ─── Diálogo: Enviar credenciales (Teléfono) ───────────────────────────────
class _SendPairingDialog extends StatefulWidget {
  final XtreamCredentials? currentCreds;
  const _SendPairingDialog({this.currentCreds});
  @override
  State<_SendPairingDialog> createState() => _SendPairingDialogState();
}

class _SendPairingDialogState extends State<_SendPairingDialog> {
  final _ipCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '8765');
  final _pinCtrl = TextEditingController();
  bool _sending = false;
  String? _error;
  bool _ok = false;

  Future<void> _send() async {
    setState(() { _sending = true; _error = null; _ok = false; });
    try {
      final ip = _ipCtrl.text.trim();
      final port = int.tryParse(_portCtrl.text.trim()) ?? 8765;
      final pin = _pinCtrl.text.trim();
      if (ip.isEmpty || pin.isEmpty) throw Exception('IP y PIN obligatorios');
      if (widget.currentCreds == null) throw Exception('No hay credenciales activas');

      await PairingService.sendCredentials(
        targetIp: ip,
        targetPort: port,
        pin: pin,
        baseUrl: widget.currentCreds!.baseUrl,
        username: widget.currentCreds!.username,
        password: widget.currentCreds!.password,
      );
      if (mounted) setState(() => _ok = true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: surface,
      title: const Text('Enviar credenciales'),
      content: _ok
          ? const Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.check_circle, color: Colors.greenAccent, size: 48),
              SizedBox(height: 12),
              Text('Credenciales enviadas ✓', style: TextStyle(fontWeight: FontWeight.w700)),
            ])
          : SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Introduce los datos que ves en el TV:', style: TextStyle(fontSize: 13)),
                  const SizedBox(height: 12),
                  TextField(controller: _ipCtrl, decoration: const InputDecoration(labelText: 'IP del TV', hintText: '192.168.1.50')),
                  const SizedBox(height: 8),
                  TextField(controller: _portCtrl, decoration: const InputDecoration(labelText: 'Puerto'), keyboardType: TextInputType.number),
                  const SizedBox(height: 8),
                  TextField(controller: _pinCtrl, decoration: const InputDecoration(labelText: 'PIN'), keyboardType: TextInputType.number, maxLength: 6),
                  if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Color(0xFFFF8FA3), fontSize: 12))),
                ],
              ),
            ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancelar', style: TextStyle(color: muted))),
        if (!_ok) FilledButton(
          style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: bg),
          onPressed: _sending ? null : _send,
          child: _sending
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Enviar'),
        ),
      ],
    );
  }
}

class _ProfileTile extends StatelessWidget {
  final XtreamCredentials profile;
  final bool busy;
  final VoidCallback onTap;
  const _ProfileTile({required this.profile, required this.busy, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        onTap: busy ? null : onTap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        leading: Icon(Icons.tv_rounded, color: accent),
        title: Text(profile.username, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(profile.baseUrl.replaceFirst(RegExp(r'^https?://'), ''),
            style: TextStyle(color: subtle)),
        trailing: Icon(Icons.arrow_forward_ios_rounded, size: 14, color: subtle),
      ),
    );
  }
}