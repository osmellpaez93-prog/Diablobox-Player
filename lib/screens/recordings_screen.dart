import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../catalog_cache.dart';
import '../models.dart';
import '../playback.dart';
import '../recorder.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import '../xtream.dart';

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
                  if (active.isNotEmpty) _liveBadge(active.length),
                  const Spacer(),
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

  Widget _newRecordingButton() {
    return FocusableTap(
      radius: 14,
      onTap: () {
        debugPrint('[REC] Botón pulsado');
        debugPrint('[REC] activeClient es null: ${activeClient == null}');
        _openChannelPicker();
      },
      builder: (context, active) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [accent, accentDark],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: active ? Colors.white : Colors.transparent, width: active ? 2 : 0),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: active ? 0.6 : 0.4),
              blurRadius: active ? 20 : 16,
              spreadRadius: active ? -1 : -3,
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

  void _openChannelPicker() {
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
    debugPrint('[REC] Cliente OK, abriendo diálogo');
    if (!mounted) return;
    showDialog(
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
    return FocusableTap(
      radius: 8,
      onTap: onTap,
      builder: (context, active) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: active ? 0.25 : 0.1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? color : Colors.transparent, width: active ? 1.5 : 0),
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

/// Diálogo de selección de canal agrupado por categorías (igual que Live TV).
/// Sidebar izquierdo con categorías + panel derecho con canales de la
/// categoría activa, cargados bajo demanda.
class _ChannelPickerDialog extends StatefulWidget {
  final XtreamClient client;
  const _ChannelPickerDialog({required this.client});
  @override
  State<_ChannelPickerDialog> createState() => _ChannelPickerDialogState();
}

class _ChannelPickerDialogState extends State<_ChannelPickerDialog> {
  List<Category> _cats = [];
  String? _activeCat;
  bool _loadingCats = true;

  // Caché de canales por categoría (carga bajo demanda)
  final Map<String, List<LiveStream>> _channelsByCat = {};
  final Set<String> _loadingCat = {};
  final Set<String> _failedCat = {};

  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadCats();
  }

  Future<void> _loadCats() async {
    try {
      final cats = await CatalogCache.instance.live(widget.client);
      if (!mounted) return;
      setState(() {
        _cats = cats;
        _loadingCats = false;
        if (cats.isNotEmpty) {
          _activeCat = cats.first.id;
          _loadCatChannels(cats.first.id);
        }
      });
    } catch (e) {
      debugPrint('[REC] Error cargando categorías: $e');
      if (!mounted) return;
      setState(() => _loadingCats = false);
    }
  }

  Future<void> _loadCatChannels(String catId) async {
    if (_channelsByCat.containsKey(catId) || _loadingCat.contains(catId)) return;
    setState(() => _loadingCat.add(catId));
    try {
      final list = await widget.client.liveStreams(catId);
      if (!mounted) return;
      setState(() {
        _channelsByCat[catId] = list;
        _loadingCat.remove(catId);
      });
    } catch (e) {
      debugPrint('[REC] Error cargando canales de $catId: $e');
      if (!mounted) return;
      setState(() {
        _failedCat.add(catId);
        _loadingCat.remove(catId);
      });
    }
  }

  void _selectCat(String id) {
    if (_activeCat == id) return;
    setState(() => _activeCat = id);
    _loadCatChannels(id);
  }

  List<LiveStream> get _currentChannels {
    final list = _channelsByCat[_activeCat] ?? const <LiveStream>[];
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list.where((s) => s.name.toLowerCase().contains(q)).toList();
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
        width: 820,
        height: 600,
        child: Column(
          children: [
            // Header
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
            // Cuerpo: sidebar categorías + lista canales
            Expanded(
              child: _loadingCats
                  ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2))
                  : _cats.isEmpty
                      ? Center(child: Text('No hay categorías disponibles', style: TextStyle(color: subtle)))
                      : Row(
                          children: [
                            _catSidebar(),
                            Container(width: 1, color: line),
                            Expanded(child: _channelPanel()),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _catSidebar() {
    return SizedBox(
      width: 240,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: Row(
              children: [
                const Text('Categorías', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                const Spacer(),
                Text('${_cats.length}', style: TextStyle(color: subtle, fontSize: 12, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              itemCount: _cats.length,
              itemBuilder: (_, i) {
                final c = _cats[i];
                final sel = _activeCat == c.id;
                return FocusableTap(
                  radius: 10,
                  onTap: () => _selectCat(c.id),
                  builder: (context, active) => Container(
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    decoration: BoxDecoration(
                      color: sel ? accent.withValues(alpha: 0.16) : (active ? surfaceHi.withValues(alpha: 0.7) : Colors.transparent),
                      borderRadius: BorderRadius.circular(10),
                      border: sel
                          ? Border.all(color: accent.withValues(alpha: 0.5))
                          : (active ? Border.all(color: accent, width: 1.5) : null),
                    ),
                    child: Text(c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                            color: sel ? accent : null)),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _channelPanel() {
    final cat = _cats.firstWhere((c) => c.id == _activeCat,
        orElse: () => Category(_activeCat ?? '', 'Categoría'));
    final isLoading = _loadingCat.contains(_activeCat);
    final failed = _failedCat.contains(_activeCat);
    final channels = _currentChannels;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(cat.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
              ),
              Text('${channels.length} canales',
                  style: TextStyle(color: subtle, fontSize: 11.5, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: TextField(
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Buscar en ${cat.name}…',
              hintStyle: TextStyle(color: subtle, fontSize: 12.5),
              prefixIcon: Icon(Icons.search_rounded, color: muted, size: 18),
              filled: true,
              fillColor: surfaceHi.withValues(alpha: 0.7),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: line)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: line)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: accent)),
            ),
          ),
        ),
        Expanded(
          child: isLoading
              ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2))
              : failed
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 32),
                          const SizedBox(height: 8),
                          Text('Error cargando canales', style: TextStyle(color: muted)),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () {
                              setState(() => _failedCat.remove(_activeCat));
                              _loadCatChannels(_activeCat!);
                            },
                            child: Text('Reintentar', style: TextStyle(color: accent, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                    )
                  : channels.isEmpty
                      ? Center(child: Text('No se encontraron canales', style: TextStyle(color: subtle)))
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          itemCount: channels.length,
                          itemBuilder: (_, i) {
                            final ch = channels[i];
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
    );
  }
}