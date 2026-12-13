import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../catalog_cache.dart';
import '../models.dart';
import '../playback.dart';
import '../recorder.dart';
import '../session.dart';
import '../theme.dart';

class RecordingsScreen extends StatefulWidget {
  const RecordingsScreen({super.key});
  @override
  State<RecordingsScreen> createState() => _RecordingsScreenState();
}

class _RecordingsScreenState extends State<RecordingsScreen> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    Recorder.instance.load();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return AnimatedBuilder(
      animation: Recorder.instance,
      builder: (context, _) {
        final items = Recorder.instance.items;
        final active = items.where((r) => r.status == RecStatus.recording).toList();
        final scheduled = items.where((r) => r.status == RecStatus.scheduled).toList();
        final completed = items.where((r) => r.status == RecStatus.completed).toList();
        final failed = items.where((r) => r.status == RecStatus.failed).toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              child: Row(
                children: [
                  const Text('Recordings', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                  const SizedBox(width: 12),
                  // Indicador de grabaciones activas (ahora sí significa "grabando")
                  if (active.isNotEmpty) _liveBadge(active.length),
                  const Spacer(),
                  // Botón de acción claro: "Nueva grabación"
                  _newRecordingButton(),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
                children: [
                  if (active.isNotEmpty) _section('Recording now', active, showStop: true),
                  if (scheduled.isNotEmpty) _section('Scheduled', scheduled, showCancel: true),
                  if (completed.isNotEmpty) _section('Completed', completed, showPlay: true, showDelete: true),
                  if (failed.isNotEmpty) _section('Failed', failed, showDelete: true),
                  if (items.isEmpty) _emptyState(),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  // Badge rojo pulsante SOLO cuando hay grabación real en curso
  Widget _liveBadge(int count) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.circle, color: Colors.redAccent, size: 8),
          const SizedBox(width: 6),
          Text('$count recording',
              style: const TextStyle(color: Colors.redAccent, fontSize: 11, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }

  // Botón de acción: "Nueva grabación" — claro, con icono de add
  Widget _newRecordingButton() {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          debugPrint('[REC] Botón "Nueva grabación" pulsado');
          _openChannelPicker();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [accent, accentDark],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.4),
                blurRadius: 16,
                spreadRadius: -3,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.add_rounded, color: Colors.white, size: 20),
              SizedBox(width: 8),
              Text('Nueva grabación',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.fiber_manual_record_rounded, size: 56, color: subtle.withValues(alpha: 0.4)),
            const SizedBox(height: 16),
            Text('No recordings yet',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: muted)),
            const SizedBox(height: 8),
            Text('Pulsa "Nueva grabación" para grabar un canal\nsin necesidad de estar viéndolo.',
                textAlign: TextAlign.center,
                style: TextStyle(color: subtle, fontSize: 13, height: 1.5)),
          ],
        ),
      ),
    );
  }

  Future<void> _openChannelPicker() async {
    final client = activeClient;
    if (client == null) {
      debugPrint('[REC] ERROR: activeClient es null');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No hay conexión con el servidor'), backgroundColor: Colors.redAccent),
        );
      }
      return;
    }

    // Mostrar diálogo inmediatamente con spinner mientras carga
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (_) => _ChannelPickerDialog(client: client),
    );
  }

  Widget _section(String title, List<RecordingItem> items,
      {bool showStop = false, bool showCancel = false, bool showPlay = false, bool showDelete = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text(title, style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1)),
        ),
        ...items.map((r) => _row(r, showStop: showStop, showCancel: showCancel, showPlay: showPlay, showDelete: showDelete)),
      ],
    );
  }

  Widget _row(RecordingItem r, {bool showStop = false, bool showCancel = false, bool showPlay = false, bool showDelete = false}) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: surfaceHi.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(14),
        border: r.status == RecStatus.recording ? Border.all(color: Colors.redAccent.withValues(alpha: 0.5)) : null,
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: 48, height: 48, color: surface, padding: const EdgeInsets.all(6),
              child: r.channelIcon.isNotEmpty
                  ? CachedNetworkImage(imageUrl: r.channelIcon, fit: BoxFit.contain,
                      errorWidget: (_, _, _) => Icon(Icons.live_tv_rounded, color: subtle, size: 20))
                  : Icon(Icons.live_tv_rounded, color: subtle, size: 20),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.channelName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                const SizedBox(height: 3),
                Text(r.programTitle.isNotEmpty ? r.programTitle : 'Live recording',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: muted, fontSize: 12)),
                const SizedBox(height: 4),
                Text('${_fmt(r.startAt)} – ${_fmt(r.endAt)}', style: TextStyle(color: subtle, fontSize: 11)),
                if (r.status == RecStatus.recording) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: r.progress, minHeight: 3, backgroundColor: surface,
                      valueColor: const AlwaysStoppedAnimation(Colors.redAccent),
                    ),
                  ),
                ],
                if (r.status == RecStatus.failed && r.error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('⚠ ${r.error}',
                        maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.redAccent, fontSize: 11)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (showStop)
            _iconBtn(Icons.stop_rounded, Colors.redAccent, () => Recorder.instance.stop(r.id)),
          if (showCancel)
            _iconBtn(Icons.cancel_rounded, muted, () {
              Recorder.instance.items.remove(r);
              Recorder.instance.notifyListeners();
            }),
          if (showPlay)
            _iconBtn(Icons.play_arrow_rounded, accent, () {
              final path = Recorder.instance.pathOf(r);
              PlaybackController.instance.open([
                PlayerItem(path, '${r.channelName} · ${r.programTitle}', poster: r.channelIcon),
              ], 0);
            }),
          if (showDelete)
            _iconBtn(Icons.delete_rounded, subtle, () => Recorder.instance.delete(r)),
        ],
      ),
    );
  }

  Widget _iconBtn(IconData icon, Color color, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 18, color: color),
      ),
    );
  }

  String _fmt(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
  }
}

/// Diálogo de selección de canal, aislado como widget propio para
/// gestionar su propio ciclo de vida (carga + filtro en memoria).
class _ChannelPickerDialog extends StatefulWidget {
  final dynamic client;
  const _ChannelPickerDialog({required this.client});
  @override
  State<_ChannelPickerDialog> createState() => _ChannelPickerDialogState();
}

class _ChannelPickerDialogState extends State<_ChannelPickerDialog> {
  List<LiveStream> allChannels = [];
  List<LiveStream> filtered = [];
  bool loading = true;
  String query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final cats = await CatalogCache.instance.live(widget.client).catchError((_) => <Category>[]);
      final list = <LiveStream>[];
      for (final cat in cats) {
        final streams = await widget.client.liveStreams(cat.id).catchError((_) => <LiveStream>[]);
        list.addAll(streams);
      }
      if (!mounted) return;
      setState(() {
        allChannels = list;
        filtered = list;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => loading = false);
    }
  }

  void _filter(String v) {
    setState(() {
      query = v;
      if (v.trim().isEmpty) {
        filtered = allChannels;
      } else {
        final q = v.toLowerCase();
        filtered = allChannels.where((s) => s.name.toLowerCase().contains(q)).toList();
      }
    });
  }

  void _pick(LiveStream ch) {
    Navigator.pop(context);
    Recorder.instance.startNow(
      channelStreamId: ch.streamId,
      channelName: ch.name,
      channelIcon: ch.icon,
      streamUrl: widget.client.streamUrl('live', ch.streamId, ext: 'ts'),
      programTitle: '',
      fallbackDuration: const Duration(hours: 2),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(children: [
            const Icon(Icons.fiber_manual_record_rounded, color: Colors.redAccent, size: 16),
            const SizedBox(width: 8),
            Expanded(child: Text('Grabando ${ch.name}')),
          ]),
          backgroundColor: surfaceHi,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: line)),
      child: SizedBox(
        width: 560,
        height: 600,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
              child: Row(
                children: [
                  Icon(Icons.fiber_manual_record_rounded, color: Colors.redAccent, size: 22),
                  const SizedBox(width: 10),
                  const Text('Nueva grabación',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: muted),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                onChanged: _filter,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Buscar canal… (ej: dazn, la liga)',
                  hintStyle: TextStyle(color: subtle, fontSize: 13),
                  prefixIcon: Icon(Icons.search_rounded, color: muted, size: 20),
                  filled: true,
                  fillColor: surfaceHi.withValues(alpha: 0.7),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: line)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: line)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: accent)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text(loading ? 'Cargando canales…' : '${filtered.length} canales',
                      style: TextStyle(color: subtle, fontSize: 11.5, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: loading
                  ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2))
                  : filtered.isEmpty
                      ? Center(child: Text('No se encontraron canales', style: TextStyle(color: subtle)))
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          itemCount: filtered.length,
                          itemBuilder: (_, i) {
                            final ch = filtered[i];
                            return ListTile(
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  width: 42,
                                  height: 42,
                                  color: surfaceHi,
                                  padding: const EdgeInsets.all(5),
                                  child: ch.icon.isNotEmpty
                                      ? CachedNetworkImage(imageUrl: ch.icon, fit: BoxFit.contain,
                                          errorWidget: (_, _, _) => Icon(Icons.live_tv_rounded, size: 18, color: subtle))
                                      : Icon(Icons.live_tv_rounded, size: 18, color: subtle),
                                ),
                              ),
                              title: Text(ch.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                              trailing: Icon(Icons.fiber_manual_record_rounded, color: Colors.redAccent, size: 16),
                              onTap: () => _pick(ch),
                              hoverColor: accent.withValues(alpha: 0.08),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}