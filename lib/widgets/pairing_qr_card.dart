import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../theme.dart';

/// Tarjeta con el QR de emparejamiento (lib/widgets/pairing_qr_card.dart).
///
/// El QR contiene `http://IP:PUERTO/?pin=PIN` (mismo formato que
/// `PairingService.pairingUri`). Al escanearlo con la cámara del móvil se abre
/// la página del servidor con el PIN ya rellenado.
///
/// Uso:
///   final info = await PairingService.instance.startServer();
///   PairingQrCard(
///     ip: info.ip, port: info.port, pin: info.pin,
///     alternatives: PairingService.instance.candidateIps,
///   )
class PairingQrCard extends StatefulWidget {
  final String ip;
  final int port;
  final String pin;

  /// Otras IPs de esta máquina, por si la primera no es la de la red Wi-Fi.
  final List<String> alternatives;
  final double qrSize;

  const PairingQrCard({
    super.key,
    required this.ip,
    required this.port,
    required this.pin,
    this.alternatives = const [],
    this.qrSize = 220,
  });

  @override
  State<PairingQrCard> createState() => _PairingQrCardState();
}

class _PairingQrCardState extends State<PairingQrCard> {
  late String _ip = widget.ip;

  @override
  void didUpdateWidget(covariant PairingQrCard old) {
    super.didUpdateWidget(old);
    if (old.ip != widget.ip) _ip = widget.ip;
  }

  String get _url => 'http://$_ip:${widget.port}/?pin=${widget.pin}';

  @override
  Widget build(BuildContext context) {
    final ips = <String>{widget.ip, ...widget.alternatives}.toList();
    final isLoopback = _ip == '127.0.0.1';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surfaceHi.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Escanea con la cámara del móvil',
              style: TextStyle(color: textHi, fontSize: 15, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Se abrirá una página para enviar tus credenciales.',
              textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12.5)),
          const SizedBox(height: 14),
          if (isLoopback)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                'No se detectó ninguna red local.\nConecta este equipo a Wi-Fi o Ethernet.',
                textAlign: TextAlign.center,
                style: TextStyle(color: subtle, fontSize: 13),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              child: QrImageView(
                data: _url,
                version: QrVersions.auto,
                size: widget.qrSize,
                backgroundColor: Colors.white,
                padding: const EdgeInsets.all(12),
              ),
            ),
          const SizedBox(height: 14),
          Text('PIN', style: TextStyle(color: subtle, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
          const SizedBox(height: 2),
          Text(
            widget.pin,
            style: TextStyle(color: accent, fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: 8),
          ),
          const SizedBox(height: 10),
          // Alternativa manual: tocar para copiar la URL
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () {
                Clipboard.setData(ClipboardData(text: _url));
                ScaffoldMessenger.maybeOf(context)
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(const SnackBar(content: Text('URL copiada'), duration: Duration(seconds: 2)));
              },
              child: Text(
                'o abre  http://$_ip:${widget.port}',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted, fontSize: 12.5, decoration: TextDecoration.underline),
              ),
            ),
          ),
          if (ips.length > 1) ...[
            const SizedBox(height: 14),
            Text('¿No conecta? Prueba otra IP:', style: TextStyle(color: subtle, fontSize: 11.5)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final ip in ips)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => setState(() => _ip = ip),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: _ip == ip ? accent : surfaceHi,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(ip,
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _ip == ip ? Colors.white : muted)),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}