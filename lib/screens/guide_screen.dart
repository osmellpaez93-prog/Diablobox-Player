import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../catalog_cache.dart';
import '../epg_cache.dart';
import '../library.dart';
import '../models.dart';
import '../recorder.dart';
import '../theme.dart';
import '../widgets.dart';
import '../xtream.dart';
import '../playback.dart';

class GuideScreen extends StatefulWidget {
  final XtreamClient client;
  const GuideScreen({super.key, required this.client});
  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen> with AutomaticKeepAliveClientMixin {
  // ─── Tamaños proporcionales ────────────────────────────────────────────
  double get _scale => (MediaQuery.sizeOf(context).height / 800).clamp(0.50, 1.25).toDouble();
  bool get _compact => _scale < 0.72;

  double get _rowH => (64 * _scale).clamp(38.0, 64.0).toDouble();
  double get _headH => (40 * _scale).clamp(24.0, 40.0).toDouble();
  double get _sideW => (232 * _scale).clamp(120.0, 232.0).toDouble();
  double get _chanW => (200 * _scale).clamp(110.0, 200.0).toDouble();
  double get _pxMin => (2.2 * _scale).clamp(1.0, 2.2).toDouble();
  double get _topZoneH => (232 * _scale).clamp(112.0, 232.0).toDouble();
  double get _logoSize => (120 * _scale).clamp(44.0, 120.0).toDouble();

  double get _fontSize => (12.5 * _scale).clamp(10.0, 15.0).toDouble();
  double get _titleFontSize => (15 * _scale).clamp(11.0, 18.0).toDouble();
  double get _smallFont => (_fontSize * 0.92).clamp(8.5, 11.5).toDouble();
  double get _tinyFont => (_fontSize * 0.8).clamp(8.0, 10.0).toDouble();

  List<Category> _cats = [];
  String? _cat;
  Future<List<LiveStream>> _channels = Future.value(<LiveStream>[]);
  bool _ready = false;

  String _catQuery = '';
  String _chanQuery = '';
  int _hours = 8;
  LiveStream? _selected;
  bool _scrolledOnce = false;

  final ScrollController _hCtrl = ScrollController();
  final ScrollController _vLeft = ScrollController();
  final ScrollController _vRight = ScrollController();
  bool _syncing = false;
  Timer? _tick;
  Timer? _recPulse;

  final Map<dynamic, Future<List<EpgEntry>>> _nowNext = {};
  final Map<dynamic, Future<List<EpgEntry>>> _fullDay = {};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _vLeft.addListener(_onLeft);
    _vRight.addListener(_onRight);
    _hCtrl.addListener(_onH);
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _recPulse = Timer.periodic(const Duration(milliseconds: 600), (_) {
      if (mounted) setState(() {});
    });
    _init();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _recPulse?.cancel();
    _vLeft.removeListener(_onLeft);
    _vRight.removeListener(_onRight);
    _hCtrl.removeListener(_onH);
    _hCtrl.dispose();
    _vLeft.dispose();
    _vRight.dispose();
    super.dispose();
  }

  void _onLeft() {
    if (_syncing || !_vRight.hasClients) return;
    _syncing = true;
    _vRight.jumpTo(_vLeft.offset.clamp(0.0, _vRight.position.maxScrollExtent).toDouble());
    _syncing = false;
  }

  void _onRight() {
    if (_syncing || !_vLeft.hasClients) return;
    _syncing = true;
    _vLeft.jumpTo(_vRight.offset.clamp(0.0, _vLeft.position.maxScrollExtent).toDouble());
    _syncing = false;
  }

  void _onH() => setState(() {});

  Future<void> _init() async {
    try {
      final cats = await CatalogCache.instance.live(widget.client);
      if (!mounted) return;
      setState(() {
        _cats = cats;
        _cat = cats.isNotEmpty ? cats.first.id : null;
        _ready = true;
        _channels = _load();
      });
    } catch (_) {
      if (mounted) setState(() => _ready = true);
    }
  }

  Future<List<LiveStream>> _load() => widget.client.liveStreams(_cat).catchError((_) => <LiveStream>[]);

  String get _catName =>
      _cats.firstWhere((c) => c.id == _cat, orElse: () => Category(_cat ?? 'all', 'All channels')).name;

  Future<List<EpgEntry>> _nowNextFor(LiveStream s) =>
      _nowNext.putIfAbsent(s.streamId, () => EpgCache.instance.nowNext(widget.client, s.streamId));

  Future<List<EpgEntry>> _fullDayFor(LiveStream s) =>
      _fullDay.putIfAbsent(s.streamId, () => EpgCache.instance.fullDay(widget.client, s.streamId));

  PlayerItem _liveItem(LiveStream s) {
    final url = widget.client.streamUrl('live', s.streamId, ext: 'ts');
    return PlayerItem(url, s.name,
        isLive: true,
        poster: s.icon,
        favRef: MediaRef(kind: 'live', id: s.streamId, name: s.name, image: s.icon, url: url),
        epg: () => EpgCache.instance.nowNext(widget.client, s.streamId));
  }

  void _play(List<LiveStream> all, int index) {
    final pc = PlaybackController.instance;
    final alreadyPlaying = pc.hasMedia &&
        pc.isLive &&
        pc.minimized &&
        pc.item.favRef?.id == all[index].streamId;
    if (alreadyPlaying) {
      pc.expand();
      return;
    }
    final pl = all.map(_liveItem).toList();
    pc.open(pl, index);
    pc.minimize();
  }

  void _catchUp(LiveStream channel, EpgEntry entry) {
    final url = widget.client.timeshiftUrl(channel.streamId, entry.timeshiftStart, entry.durationMinutes);
    PlaybackController.instance.open([
      PlayerItem(url, '${channel.name} · ${entry.title}', ext: 'ts', poster: channel.icon),
    ], 0);
    PlaybackController.instance.minimize();
  }

  bool _canCatchUp(LiveStream ch, EpgEntry e) {
    if (!ch.hasArchive || !e.isPast) return false;
    final daysAgo = DateTime.now().difference(e.start).inDays;
    return daysAgo <= (ch.tvArchiveDuration <= 0 ? 7 : ch.tvArchiveDuration);
  }

  String _time(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.hour)}:${two(d.minute)}';
  }

  DateTime _windowStart() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day, n.hour - 1);
  }

  void _jumpNow() {
    if (!_hCtrl.hasClients) return;
    final x = DateTime.now().difference(_windowStart()).inMinutes * _pxMin;
    _hCtrl.jumpTo((x - 120).clamp(0.0, _hCtrl.position.maxScrollExtent).toDouble());
  }

  Widget _recButton(LiveStream s) {
    final active = Recorder.instance.activeFor(s.streamId);
    final isRec = active != null;
    final hasError = active != null && active.error.isNotEmpty;
    final pulse = isRec && (DateTime.now().millisecondsSinceEpoch ~/ 600).isOdd;
    final sc = _scale;

    return FocusableTap(
      onTap: () {
        if (isRec) {
          Recorder.instance.stop(active.id);
        } else {
          Recorder.instance.startNow(
            channelStreamId: s.streamId,
            channelName: s.name,
            channelIcon: s.icon,
            streamUrl: widget.client.streamUrl('live', s.streamId, ext: 'ts'),
            programTitle: '',
            fallbackDuration: const Duration(hours: 2),
          );
        }
      },
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        padding: EdgeInsets.symmetric(horizontal: 12 * sc, vertical: 7 * sc),
        decoration: BoxDecoration(
          color: hasError
              ? Colors.redAccent.withValues(alpha: 0.25)
              : isRec
                  ? Colors.redAccent.withValues(alpha: pulse ? 0.35 : 0.15)
                  : accent.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(10 * sc),
          border: Border.all(
            color: focused
                ? accent
                : hasError
                    ? Colors.redAccent
                    : isRec
                        ? Colors.redAccent
                        : accent.withValues(alpha: 0.5),
            width: focused ? 2 : (isRec ? 1.5 : 1),
          ),
          boxShadow: isRec
              ? [BoxShadow(color: Colors.redAccent.withValues(alpha: 0.4), blurRadius: 8 * sc, spreadRadius: -2)]
              : null,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(
            hasError ? Icons.error_outline_rounded : Icons.fiber_manual_record_rounded,
            size: 13 * sc,
            color: hasError ? Colors.redAccent : isRec ? Colors.redAccent : accent,
          ),
          SizedBox(width: 6 * sc),
          Text(
            hasError ? 'ERROR' : isRec ? 'GRABANDO...' : 'REC',
            style: TextStyle(
              color: hasError ? Colors.redAccent : isRec ? Colors.redAccent : accent,
              fontSize: (_fontSize * 0.88).clamp(8.0, 11.0),
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
        ]),
      ),
    );
  }

  void _scheduleFromBlock(LiveStream s, EpgEntry e) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: surface,
        title: Text('Program recording', style: TextStyle(color: textHi, fontWeight: FontWeight.w800)),
        content: Text('Record "${e.title}" on ${s.name} from ${_time(e.start)} to ${_time(e.end)}?',
            style: TextStyle(color: muted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: subtle))),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Recorder.instance.schedule(
                channelStreamId: s.streamId,
                channelName: s.name,
                channelIcon: s.icon,
                streamUrl: widget.client.streamUrl('live', s.streamId, ext: 'ts'),
                startAt: e.start,
                endAt: e.end,
                programTitle: e.title,
              );
            },
            child: const Text('Record'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!_ready) return BrandedLoading();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sidebar(),
        Container(width: 1, color: line),
        Expanded(
          child: Column(
            children: [
              _topZone(),
              Container(height: 1, color: line),
              _toolbar(),
              Container(height: 1, color: line),
              Expanded(child: _grid()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sidebar() {
    final sc = _scale;
    final q = _catQuery.trim().toLowerCase();
    final cats = q.isEmpty ? _cats : _cats.where((c) => c.name.toLowerCase().contains(q)).toList();
    return SizedBox(
      width: _sideW,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14 * sc, 12 * sc, 14 * sc, 8 * sc),
            child: Row(children: [
              Text('Categories', style: TextStyle(fontSize: _titleFontSize, fontWeight: FontWeight.w800)),
              const Spacer(),
              Text('${_cats.length}', style: TextStyle(color: subtle, fontSize: _smallFont, fontWeight: FontWeight.w700)),
            ]),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(12 * sc, 0, 12 * sc, 8 * sc),
            child: TextField(
              onChanged: (v) => setState(() => _catQuery = v),
              style: TextStyle(fontSize: _fontSize),
              decoration: _searchDec('Search categories'),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(8 * sc, 0, 8 * sc, 16 * sc),
              children: [
                _catTile(null, 'All channels'),
                ...cats.map((c) => _catTile(c.id, c.name)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _catTile(String? id, String name) {
    final sc = _scale;
    final sel = _cat == id;
    return FocusableTap(
      onTap: () {
        if (_cat == id) return;
        setState(() {
          _cat = id;
          _selected = null;
          _channels = _load();
        });
      },
      builder: (context, focused) => Container(
        margin: EdgeInsets.symmetric(vertical: 2 * sc),
        padding: EdgeInsets.symmetric(horizontal: 10 * sc, vertical: 9 * sc),
        decoration: BoxDecoration(
          color: sel ? accent.withValues(alpha: 0.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(10 * sc),
          border: Border.all(
            color: sel
                ? accent.withValues(alpha: 0.5)
                : focused
                    ? accent
                    : Colors.transparent,
            width: focused && !sel ? 2 : 1,
          ),
        ),
        child: Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: _fontSize, fontWeight: sel ? FontWeight.w800 : FontWeight.w600, color: sel ? accent : null)),
      ),
    );
  }

  InputDecoration _searchDec(String hint) {
    final sc = _scale;
    return InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: TextStyle(color: subtle, fontSize: _fontSize),
      prefixIcon: Icon(Icons.search_rounded, size: 16 * sc, color: muted),
      filled: true,
      fillColor: surfaceHi.withValues(alpha: 0.7),
      contentPadding: EdgeInsets.symmetric(horizontal: 10 * sc, vertical: 9 * sc),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12 * sc), borderSide: BorderSide(color: line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12 * sc), borderSide: BorderSide(color: line)),
      focusedBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(12 * sc), borderSide: BorderSide(color: accent.withValues(alpha: 0.6))),
    );
  }

  Widget _topZone() => SizedBox(
        height: _topZoneH,
        child: Row(
          children: [
            Expanded(flex: _compact ? 5 : 3, child: _preview()),
            Container(width: 1, color: line),
            Expanded(flex: _compact ? 4 : 2, child: _infoPanel()),
          ],
        ),
      );

  Widget _preview() {
    final s = _selected;
    final sc = _scale;
    return Container(
      color: surfaceHi.withValues(alpha: 0.35),
      child: AnimatedBuilder(
        animation: PlaybackController.instance,
        builder: (context, _) {
          final pc = PlaybackController.instance;
          if (pc.hasMedia && pc.controller != null && pc.minimized) {
            return Stack(
              fit: StackFit.expand,
              children: [
                Video(
                  controller: pc.controller!,
                  controls: NoVideoControls,
                  fit: BoxFit.contain,
                  subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: EdgeInsets.all(12 * sc),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black.withValues(alpha: 0.8)],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          pc.item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white, fontSize: _fontSize, fontWeight: FontWeight.w700),
                        ),
                        if (pc.isLive) ...[
                          SizedBox(height: 4 * sc),
                          Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(color: Color(0xFFFF3B5C), shape: BoxShape.circle),
                              ),
                              SizedBox(width: 6 * sc),
                              Text('LIVE',
                                  style: TextStyle(color: Colors.white, fontSize: _tinyFont, fontWeight: FontWeight.w800, letterSpacing: 1)),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          }
          return s == null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('Nothing is playing', style: TextStyle(fontWeight: FontWeight.w800, fontSize: _titleFontSize)),
                    SizedBox(height: 6 * sc),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 24 * sc),
                      child: Text(
                        _compact ? 'Select a channel below.' : 'Select a channel by clicking on it in the channel list.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: subtle, fontSize: _fontSize),
                      ),
                    ),
                  ]),
                )
              : Center(
                  child: s.icon.isNotEmpty
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(16 * sc),
                          child: CachedNetworkImage(
                              imageUrl: s.icon,
                              width: _logoSize,
                              height: _logoSize,
                              fit: BoxFit.contain,
                              errorWidget: (_, _, _) => Icon(Icons.live_tv_rounded, size: _logoSize * 0.53, color: subtle)),
                        )
                      : Icon(Icons.live_tv_rounded, size: _logoSize * 0.53, color: subtle),
                );
        },
      ),
    );
  }

  Widget _infoPanel() {
    final s = _selected;
    final sc = _scale;
    if (s == null) {
      return Padding(
        padding: EdgeInsets.all(18 * sc),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('PROGRAM',
              style: TextStyle(
                  color: accent, fontSize: (_fontSize * 0.88).clamp(8.0, 11.0), fontWeight: FontWeight.w800, letterSpacing: 1.2)),
          SizedBox(height: 8 * sc),
          Text('No channel selected', style: TextStyle(color: subtle, fontSize: (_titleFontSize * 0.87).clamp(9.0, 13.0))),
        ]),
      );
    }
    final logoBox = 44 * sc;
    return Padding(
      padding: EdgeInsets.fromLTRB(16 * sc, 12 * sc, 16 * sc, 12 * sc),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10 * sc),
              child: Container(
                width: logoBox,
                height: logoBox,
                color: surfaceHi,
                padding: EdgeInsets.all(5 * sc),
                child: s.icon.isNotEmpty
                    ? CachedNetworkImage(imageUrl: s.icon, fit: BoxFit.contain,
                        errorWidget: (_, _, _) => Icon(Icons.live_tv_rounded, size: 20 * sc, color: subtle))
                    : Icon(Icons.live_tv_rounded, size: 20 * sc, color: subtle),
              ),
            ),
            SizedBox(width: 10 * sc),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: _titleFontSize)),
                SizedBox(height: 2 * sc),
                Text(_catName, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: subtle, fontSize: _smallFont)),
              ]),
            ),
            if (s.hasArchive) Icon(Icons.history_rounded, size: 15 * sc, color: subtle),
            SizedBox(width: 8 * sc),
            _recButton(s),
          ]),
          SizedBox(height: 10 * sc),
          Text('PROGRAM',
              style: TextStyle(
                  color: accent, fontSize: (_fontSize * 0.84).clamp(8.0, 10.5), fontWeight: FontWeight.w800, letterSpacing: 1.2)),
          SizedBox(height: 6 * sc),
          Expanded(
            child: FutureBuilder<List<EpgEntry>>(
              future: _nowNextFor(s),
              builder: (_, snap) {
                final list = snap.data ?? const <EpgEntry>[];
                final now = list.isEmpty ? null : list.firstWhere((e) => e.isNow, orElse: () => list.first);
                final ni = now == null ? -1 : list.indexOf(now);
                final next = ni >= 0 && ni + 1 < list.length ? list[ni + 1] : null;
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('LIVE: ${now?.title ?? 'No program details available'}',
                      maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: (_titleFontSize * 0.97).clamp(10.0, 14.5), fontWeight: FontWeight.w700)),
                  SizedBox(height: 8 * sc),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                        value: now?.progress.toDouble() ?? 0,
                        minHeight: 4,
                        backgroundColor: surfaceHi,
                        valueColor: AlwaysStoppedAnimation(accent)),
                  ),
                  SizedBox(height: 10 * sc),
                  Text('COMING UP TODAY',
                      style: TextStyle(
                          color: subtle,
                          fontSize: (_fontSize * 0.84).clamp(8.0, 10.5),
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2)),
                  SizedBox(height: 6 * sc),
                  Expanded(
                    child: Text(next?.title ?? 'No upcoming program',
                        maxLines: 3, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: muted, fontSize: _fontSize)),
                  ),
                ]);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolbar() {
    final n = DateTime.now();
    final sc = _scale;
    String two(int x) => x.toString().padLeft(2, '0');
    return Padding(
      padding: EdgeInsets.fromLTRB(12 * sc, 8 * sc, 12 * sc, 8 * sc),
      child: Row(children: [
        Expanded(
          child: SizedBox(height: 34 * sc, child: TextField(
            onChanged: (v) => setState(() => _chanQuery = v),
            style: TextStyle(fontSize: _fontSize),
            decoration: _searchDec('Search channels'),
          )),
        ),
        SizedBox(width: 10 * sc),
        _toolBtn('Now', Icons.schedule_rounded, _jumpNow),
        SizedBox(width: 8 * sc),
        Container(
          padding: EdgeInsets.symmetric(horizontal: 10 * sc, vertical: 8 * sc),
          decoration: BoxDecoration(
              color: surfaceHi.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(10 * sc),
              border: Border.all(color: line)),
          child: Text('${two(n.hour)}:${two(n.minute)} · ${two(n.day)}/${two(n.month)}/${n.year}',
              style: TextStyle(fontSize: _smallFont, fontWeight: FontWeight.w700, color: muted)),
        ),
        SizedBox(width: 8 * sc),
        DropdownButton<int>(
          value: _hours,
          dropdownColor: surface,
          underline: const SizedBox.shrink(),
          style: TextStyle(color: muted, fontSize: _fontSize, fontWeight: FontWeight.w700),
          items: const [4, 8, 12].map((h) => DropdownMenuItem(value: h, child: Text('${h}h'))).toList(),
          onChanged: (v) {
            setState(() => _hours = v ?? 8);
            WidgetsBinding.instance.addPostFrameCallback((_) => _jumpNow());
          },
        ),
      ]),
    );
  }

  Widget _toolBtn(String label, IconData ic, VoidCallback onTap) {
    final sc = _scale;
    return FocusableTap(
      onTap: onTap,
      builder: (context, focused) => Container(
        padding: EdgeInsets.symmetric(horizontal: 12 * sc, vertical: 8 * sc),
        decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10 * sc),
            border: Border.all(color: focused ? accent : accent.withValues(alpha: 0.5), width: focused ? 2 : 1)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(ic, size: 15 * sc, color: accent),
          SizedBox(width: 6 * sc),
          Text(label, style: TextStyle(color: accent, fontSize: _smallFont, fontWeight: FontWeight.w800)),
        ]),
      ),
    );
  }

  Widget _grid() {
    return FutureBuilder<List<LiveStream>>(
      future: _channels,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2));
        }
        final all = snap.data ?? const <LiveStream>[];
        final q = _chanQuery.trim().toLowerCase();
        final chans = q.isEmpty ? all : all.where((s) => s.name.toLowerCase().contains(q)).toList();
        if (chans.isEmpty) return Center(child: Text('No channels here.', style: TextStyle(color: subtle)));
        if (!_scrolledOnce) {
          _scrolledOnce = true;
          WidgetsBinding.instance.addPostFrameCallback((_) => _jumpNow());
        }
        final start = _windowStart();
        final totalMin = _hours * 60;
        final width = totalMin * _pxMin;
        return LayoutBuilder(
          builder: (context, cons) {
            final nowX =
                DateTime.now().difference(start).inMinutes * _pxMin - (_hCtrl.hasClients ? _hCtrl.offset : 0.0);
            final showNow = nowX >= 0 && nowX <= cons.maxWidth;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: _chanW,
                  child: Column(children: [
                    SizedBox(
                        height: _headH,
                        child: Center(
                            child: Text('Channels · ${chans.length}',
                                style: TextStyle(color: subtle, fontSize: _smallFont, fontWeight: FontWeight.w800)))),
                    Container(height: 1, color: line),
                    Expanded(
                      child: ListView.builder(
                        controller: _vLeft,
                        itemExtent: _rowH,
                        itemCount: chans.length,
                        itemBuilder: (_, i) => _chanCell(chans[i], () {
                          setState(() => _selected = chans[i]);
                          _play(chans, i);
                        }),
                      ),
                    ),
                  ]),
                ),
                Container(width: 1, color: line),
                Expanded(
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      SingleChildScrollView(
                        controller: _hCtrl,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: width,
                          child: Column(children: [
                            SizedBox(height: _headH, child: _timeHeader(start, totalMin)),
                            Container(height: 1, color: line),
                            Expanded(
                              child: ListView.builder(
                                controller: _vRight,
                                itemExtent: _rowH,
                                itemCount: chans.length,
                                itemBuilder: (_, i) => _progRow(chans[i], start, totalMin, width),
                              ),
                            ),
                          ]),
                        ),
                      ),
                      if (showNow) Positioned(left: nowX, top: 0, bottom: 0, child: Container(width: 2, color: accent)),
                      if (showNow) Positioned(left: nowX - 26 * _scale, top: 4 * _scale, child: _nowChip()),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _timeHeader(DateTime start, int totalMin) {
    final ticks = <Widget>[];
    for (int m = 0; m < totalMin; m += 60) {
      final t = start.add(Duration(minutes: m));
      String two(int x) => x.toString().padLeft(2, '0');
      ticks.add(Positioned(
          left: m * _pxMin + 6,
          top: 0,
          bottom: 0,
          child: Center(
              child: Text('${two(t.hour)}:00',
                  style: TextStyle(color: muted, fontSize: (_fontSize * 0.88).clamp(8.0, 11.0), fontWeight: FontWeight.w700)))));
    }
    return Stack(children: [
      Positioned.fill(child: Container(color: surfaceHi.withValues(alpha: 0.35))),
      ...ticks,
    ]);
  }

  Widget _nowChip() {
    final n = DateTime.now();
    final sc = _scale;
    String two(int x) => x.toString().padLeft(2, '0');
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8 * sc, vertical: 4 * sc),
      decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(9 * sc)),
      child: Text('${two(n.hour)}:${two(n.minute)}',
          style: TextStyle(color: Colors.white, fontSize: (_fontSize * 0.84).clamp(8.0, 10.5), fontWeight: FontWeight.w800)),
    );
  }

  Widget _chanCell(LiveStream s, VoidCallback onTap) {
    final sc = _scale;
    final sel = _selected?.streamId == s.streamId;
    final logo = 40 * sc;
    return FocusableTap(
      onTap: onTap,
      builder: (context, focused) => Container(
        color: sel ? accent.withValues(alpha: 0.12) : null,
        padding: EdgeInsets.symmetric(horizontal: 8 * sc, vertical: 4 * sc),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8 * sc),
            child: Container(
              width: logo,
              height: logo,
              color: surfaceHi,
              padding: EdgeInsets.all(4 * sc),
              child: s.icon.isNotEmpty
                  ? CachedNetworkImage(imageUrl: s.icon, fit: BoxFit.contain,
                      errorWidget: (_, _, _) => Icon(Icons.live_tv_rounded, size: 18 * sc, color: subtle))
                  : Icon(Icons.live_tv_rounded, size: 18 * sc, color: subtle),
            ),
          ),
          SizedBox(width: 8 * sc),
          Expanded(
            child: Text(s.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: _smallFont, fontWeight: sel ? FontWeight.w800 : FontWeight.w600)),
          ),
          if (s.hasArchive) Icon(Icons.history_rounded, size: 13 * sc, color: subtle),
          if (focused && !sel)
            Container(
              width: 3,
              height: logo,
              decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
            ),
        ]),
      ),
    );
  }

  Widget _progRow(LiveStream s, DateTime start, int totalMin, double width) {
    return SizedBox(
      width: width,
      height: _rowH,
      child: FutureBuilder<List<EpgEntry>>(
        future: _fullDayFor(s),
        builder: (_, snap) {
          final list = snap.data ?? const <EpgEntry>[];
          final blocks = <Widget>[
            Positioned.fill(child: Container(color: surfaceHi.withValues(alpha: 0.25))),
          ];
          for (final e in list) {
            final sMin = e.start.difference(start).inMinutes;
            final eMin = e.end.difference(start).inMinutes;
            if (eMin <= 0 || sMin >= totalMin) continue;
            final l = (sMin < 0 ? 0 : sMin) * _pxMin;
            final r = (eMin > totalMin ? totalMin : eMin) * _pxMin;
            if (r - l < 2) continue;
            final w = (r - l - 6).clamp(0.0, double.infinity).toDouble();
            blocks.add(Positioned(left: l + 2, top: 5 * _scale, bottom: 5 * _scale, width: w, child: _block(s, e)));
          }
          return Stack(clipBehavior: Clip.hardEdge, children: blocks);
        },
      ),
    );
  }

  Widget _block(LiveStream s, EpgEntry e) {
    final sc = _scale;
    final canWatch = _canCatchUp(s, e);
    return FocusableTap(
      onTap: () {
        if (e.isNow) {
          setState(() => _selected = s);
          PlaybackController.instance.open([_liveItem(s)], 0);
          PlaybackController.instance.minimize();
        } else if (canWatch) {
          _catchUp(s, e);
        } else {
          _showSchedule(s);
        }
      },
      builder: (context, focused) => Container(
        padding: EdgeInsets.symmetric(horizontal: 8 * sc),
        decoration: BoxDecoration(
          color: e.isNow ? accent.withValues(alpha: 0.22) : surfaceHi.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(8 * sc),
          border: Border.all(
            color: focused ? accent : (e.isNow ? accent.withValues(alpha: 0.7) : line),
            width: focused ? 2 : 1,
          ),
        ),
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(8 * sc, 0, 24 * sc, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: _smallFont, fontWeight: e.isNow ? FontWeight.w800 : FontWeight.w600)),
                Text('${_time(e.start)} – ${_time(e.end)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: _tinyFont, color: e.isNow ? accent : subtle)),
              ],
            ),
          ),
          if (!e.isNow && !e.isPast) Positioned(
            right: 4 * sc, top: 4 * sc,
            child: GestureDetector(
              onTap: () => _scheduleFromBlock(s, e),
              child: Icon(Icons.fiber_manual_record_rounded, size: 12 * sc, color: Colors.redAccent),
            ),
          ),
        ]),
      ),
    );
  }

  void _showSchedule(LiveStream channel) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _ScheduleSheet(
        client: widget.client,
        channel: channel,
        onWatch: (entry) {
          Navigator.pop(context);
          _catchUp(channel, entry);
        },
      ),
    );
  }
}

class _ScheduleSheet extends StatelessWidget {
  final XtreamClient client;
  final LiveStream channel;
  final void Function(EpgEntry) onWatch;
  const _ScheduleSheet({required this.client, required this.channel, required this.onWatch});

  bool _canCatchUp(EpgEntry e) {
    if (!channel.hasArchive || !e.isPast) return false;
    final daysAgo = DateTime.now().difference(e.start).inDays;
    return daysAgo <= (channel.tvArchiveDuration <= 0 ? 7 : channel.tvArchiveDuration);
  }

  String _time(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.8,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, scroll) {
        return Container(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border(top: BorderSide(color: line)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(width: 40, height: 4, decoration: BoxDecoration(color: subtle, borderRadius: BorderRadius.circular(2))),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(channel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                    ),
                    if (channel.hasArchive)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.history_rounded, size: 15, color: accent),
                        const SizedBox(width: 4),
                        Text('Catch-up', style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w700)),
                      ]),
                  ],
                ),
              ),
              Expanded(
                child: FutureBuilder<List<EpgEntry>>(
                  future: EpgCache.instance.fullDay(client, channel.streamId),
                  builder: (_, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2));
                    }
                    final list = snap.data ?? const [];
                    if (list.isEmpty) {
                      return Center(child: Text('No schedule available.', style: TextStyle(color: subtle)));
                    }
                    return ListView.builder(
                      controller: scroll,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final e = list[i];
                        final canWatch = _canCatchUp(e);
                        return Container(
                          margin: const EdgeInsets.symmetric(vertical: 3),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: e.isNow ? accent.withValues(alpha: 0.14) : surfaceHi.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(14),
                            border: e.isNow ? Border.all(color: accent.withValues(alpha: 0.5)) : null,
                          ),
                          child: Row(
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${_time(e.start)}–${_time(e.end)}',
                                      style: TextStyle(color: e.isNow ? accent : subtle, fontSize: 11.5, fontWeight: FontWeight.w700)),
                                ],
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Text(e.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontWeight: e.isNow ? FontWeight.w700 : FontWeight.w500,
                                        fontSize: 13.5,
                                        color: e.isPast && !e.isNow ? muted : null)),
                              ),
                              if (e.isNow)
                                Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: Icon(Icons.circle, size: 9, color: accent),
                                )
                              else if (canWatch)
                                FocusableTap(
                                  onTap: () => onWatch(e),
                                  builder: (context, focused) => Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: accent,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2),
                                    ),
                                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                                      Icon(Icons.play_arrow_rounded, color: Colors.white, size: 16),
                                      SizedBox(width: 3),
                                      Text('Watch', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                                    ]),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}