import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:linked_scroll_controller/linked_scroll_controller.dart';
import '../catalog_cache.dart';
import '../epg_cache.dart';
import '../library.dart';
import '../models.dart';
import '../playback.dart';
import '../theme.dart';
import '../widgets.dart';
import '../xtream.dart';
import 'category_sheet.dart';

/// A classic TV-guide grid: a sticky channel column on the left, a time axis
/// across the top, and program blocks laid out by start/duration. Horizontal
/// and vertical scrolling are synchronised (channel column ↔ body, time axis ↔
/// body) via [LinkedScrollControllerGroup]. EPG for each channel loads lazily
/// as its row scrolls into view. A red line marks "now".
class EpgGuideScreen extends StatefulWidget {
  final XtreamClient client;
  const EpgGuideScreen({super.key, required this.client});
  @override
  State<EpgGuideScreen> createState() => _EpgGuideScreenState();
}

class _EpgGuideScreenState extends State<EpgGuideScreen> with AutomaticKeepAliveClientMixin {
  static const double _pxPerMin = 3.0;
  static const double _rowH = 66;
  static const double _headerH = 44;
  static const int _windowMinutes = 24 * 60;
  double get _totalW => _windowMinutes * _pxPerMin;

  final _hGroup = LinkedScrollControllerGroup();
  late final ScrollController _hHead = _hGroup.addAndGet();
  late final ScrollController _hBody = _hGroup.addAndGet();
  final _vGroup = LinkedScrollControllerGroup();
  late final ScrollController _vCol = _vGroup.addAndGet();
  late final ScrollController _vBody = _vGroup.addAndGet();

  late final DateTime _windowStart; // today 00:00 local
  List<Category> _cats = [];
  String? _cat;
  List<LiveStream> _channels = [];
  bool _ready = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    _windowStart = DateTime(n.year, n.month, n.day);
    _init();
  }

  @override
  void dispose() {
    _hHead.dispose();
    _hBody.dispose();
    _vCol.dispose();
    _vBody.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final cats = await CatalogCache.instance.live(widget.client);
      _cat = cats.isNotEmpty ? cats.first.id : null;
      final chans = await widget.client.liveStreams(_cat).catchError((_) => <LiveStream>[]);
      if (!mounted) return;
      setState(() {
        _cats = cats;
        _channels = chans;
        _ready = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToNow());
    } catch (_) {
      if (mounted) setState(() => _ready = true);
    }
  }

  Future<void> _pickCategory() async {
    final r = await showCategorySheet(context, categories: _cats, selected: _cat);
    if (r == null || !mounted || r == _cat) return;
    setState(() {
      _cat = r;
      _ready = false;
    });
    final chans = await widget.client.liveStreams(_cat).catchError((_) => <LiveStream>[]);
    if (mounted) setState(() {
      _channels = chans;
      _ready = true;
    });
  }

  String get _catName =>
      _cats.firstWhere((c) => c.id == _cat, orElse: () => Category(_cat ?? 'all', 'All channels')).name;

  double get _nowX {
    final mins = DateTime.now().difference(_windowStart).inMinutes.clamp(0, _windowMinutes);
    return mins * _pxPerMin;
  }

  void _jumpToNow() {
    if (!_hBody.hasClients) return;
    final target = (_nowX - 140).clamp(0.0, _hBody.position.maxScrollExtent);
    _hBody.jumpTo(target);
  }

  PlayerItem _liveItem(LiveStream s) {
    final url = widget.client.streamUrl('live', s.streamId, ext: 'ts');
    return PlayerItem(url, s.name,
        isLive: true,
        poster: s.icon,
        favRef: MediaRef(kind: 'live', id: s.streamId, name: s.name, image: s.icon, url: url),
        epg: () => EpgCache.instance.nowNext(widget.client, s.streamId));
  }

  void _playLive(int index) {
    PlaybackController.instance.open(_channels.map(_liveItem).toList(), index);
  }

  bool _canCatchUp(LiveStream c, EpgEntry e) {
    if (!c.hasArchive || !e.isPast) return false;
    final daysAgo = DateTime.now().difference(e.start).inDays;
    return daysAgo <= (c.tvArchiveDuration <= 0 ? 7 : c.tvArchiveDuration);
  }

  String _hhmm(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.hour)}:${two(d.minute)}';
  }

  void _onTapProgram(LiveStream c, int chIndex, EpgEntry e) {
    if (e.isNow) {
      _playLive(chIndex);
      return;
    }
    if (e.isPast) {
      if (_canCatchUp(c, e)) {
        final url = widget.client.timeshiftUrl(c.streamId, e.timeshiftStart, e.durationMinutes);
        PlaybackController.instance.open([PlayerItem(url, '${c.name} · ${e.title}', ext: 'ts', poster: c.icon)], 0);
      } else {
        _toast('Not available for catch-up');
      }
      return;
    }
    _toast('"${e.title}" starts at ${_hhmm(e.start)}');
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!_ready) return BrandedLoading();
    final colW = MediaQuery.sizeOf(context).width >= 900 ? 156.0 : 110.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heroBanner(),
        _topBar(),
        Expanded(
          child: _channels.isEmpty
              ? Center(child: Text('No channels here.', style: TextStyle(color: subtle)))
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // sticky channel column
                    SizedBox(
                      width: colW,
                      child: Column(
                        children: [
                          Container(
                            height: _headerH,
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.only(left: 16),
                            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: line), right: BorderSide(color: line))),
                            child: Text('CHANNELS', style: kSection()),
                          ),
                          Expanded(
                            child: ListView.builder(
                              controller: _vCol,
                              itemCount: _channels.length,
                              itemBuilder: (_, i) => _channelTile(_channels[i], i),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // time axis + program grid
                    Expanded(
                      child: Column(
                        children: [
                          SizedBox(
                            height: _headerH,
                            child: SingleChildScrollView(
                              controller: _hHead,
                              scrollDirection: Axis.horizontal,
                              physics: const NeverScrollableScrollPhysics(),
                              child: _timeAxis(),
                            ),
                          ),
                          Expanded(
                            child: SingleChildScrollView(
                              controller: _hBody,
                              scrollDirection: Axis.horizontal,
                              child: SizedBox(
                                width: _totalW,
                                child: Stack(
                                  children: [
                                    ListView.builder(
                                      controller: _vBody,
                                      itemCount: _channels.length,
                                      itemBuilder: (_, i) => _row(_channels[i], i),
                                    ),
                                    // "now" marker
                                    Positioned(
                                      left: _nowX,
                                      top: 0,
                                      bottom: 0,
                                      child: Container(width: 2, color: const Color(0xFFFF3B5C)),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
          ),
        ),
      ],
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 12, 10),
      child: Row(
        children: [
          const Text('TV Guide', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
          const SizedBox(width: 12),
          Icon(Icons.grid_view_rounded, color: accent, size: 22),
          const Spacer(),
          if (_cats.isNotEmpty)
            GestureDetector(
              onTap: _pickCategory,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(color: surfaceHi.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12), border: Border.all(color: line)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.category_rounded, size: 16, color: accent),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Text(_catName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                  Icon(Icons.expand_more_rounded, color: muted, size: 18),
                ]),
              ),
            ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: _jumpToNow,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(12)),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.schedule_rounded, size: 16, color: Colors.white),
                SizedBox(width: 6),
                Text('Now', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroBanner() {
    if (_channels.isEmpty) return const SizedBox.shrink();
    final first = _channels.first;
    final nowEpg = EpgCache.instance.nowNext(widget.client, first.streamId);
    final isNow = nowEpg.isNow;
    final progTitle = isNow ? nowEpg.title : (_channelNextProgram(first) ?? '');
    final progStart = isNow ? '' : _hhmm(nowEpg.start);
    final progEnd = isNow ? '' : _hhmm(nowEpg.end);
    final durationStr = isNow ? '' : _duration(nowEpg.durationMinutes);
    final logoWidget = first.icon.isNotEmpty
        ? CachedNetworkImage(imageUrl: first.icon, fit: BoxFit.contain, errorWidget: (_, _, _) => Icon(Icons.live_tv_rounded, color: subtle, size: 24))
        : Icon(Icons.live_tv_rounded, color: subtle, size: 24);
    final hdBadge = first.hd ? _hdBadge('HD') : const SizedBox.shrink();
    final fhdBadge = first.fhd ? _hdBadge('FHD') : const SizedBox.shrink();
    final fourKBadge = first.fourK ? _hdBadge('4K') : const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(18, 0, 18, 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surfaceHi.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: line, width: 1),
        boxShadow: glow(surface, blur: 12, y: 6),
      ),
      child: Row(
        children: [
          logoWidget,
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(first.name, style: kDisplay(color: textHi)),
                const SizedBox(height: 4),
                Text(progTitle.isNotEmpty ? progTitle : 'Live now', style: kBody(color: isNow ? accent : textHi)),
                if (progStart.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(progStart, style: TextStyle(color: subtle, fontSize: 11)),
                      const SizedBox(width: 6),
                      Text(progEnd, style: TextStyle(color: subtle, fontSize: 11)),
                      const SizedBox(width: 6),
                      Text(durationStr, style: TextStyle(color: subtle, fontSize: 11)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [hdBadge, fhdBadge, fourKBadge],
                  ),
                ],
              ],
            ),
          ),
          const VerticalDivider(color: line, width: 1, thickness: 1),
          _ActionButtons(channel: first, isNow: isNow, onVerify: () => _playLive(0), onRecord: _onRecordToggle, onFavorite: _onFavoriteToggle),
        ],
      ),
    );
  }

  String _channelNextProgram(LiveStream c) {
    final all = EpgCache.instance.fullDay(widget.client, c.streamId);
    final clean = _clean(all);
    final now = DateTime.now().difference(_windowStart).inMinutes;
    final future = clean.where((e) => e.start.isAfter(now)).toList()..sort((a, b) => a.start.compareTo(b.start));
    return future.isNotEmpty ? future.first.title : '';
  }

  String _duration(int minutes) {
    if (minutes <= 0) return '';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h > 0) return '$h $m';
    return '$m';
  }

  Widget _hdBadge(String label) => Container(
    margin: const EdgeInsets.only(right: 6),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(10)),
    child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w600)),
  );

  /// Filters out null / invalid entries and sorts by start time.
  List<EpgEntry> _clean(List<EpgEntry> entries) {
    final valid = <EpgEntry>[];
    for (final e in entries) {
      if (e == null) continue;
      if (e.start.isAfter(e.end)) continue; // invalid
      valid.add(e);
    }
    valid.sort((a, b) => a.start.compareTo(b.start));
    return valid;
  }

  Widget _buildHeroBanner() {
    if (_channels.isEmpty) return const SizedBox.shrink();
    final first = _channels.first;
    final nowEpg = EpgCache.instance.nowNext(widget.client, first.streamId);
    final isNow = nowEpg.isNow;
    final progTitle = isNow ? nowEpg.title : _channelNextProgram(first) ?? '';
    final progStart = isNow ? '' : _hhmm(nowEpg.start);
    final progEnd = isNow ? '' : _hhmm(nowEpg.end);
    final durationStr = isNow ? '' : _duration(nowEpg.durationMinutes);
    final logoWidget = first.icon.isNotEmpty
        ? CachedNetworkImage(imageUrl: first.icon, fit: BoxFit.contain, errorWidget: (_, _, _) => Icon(Icons.live_tv_rounded, color: subtle, size: 24))
        : Icon(Icons.live_tv_rounded, color: subtle, size: 24);
    final badges = <Widget>[
      if (first.hd) ...[_hdBadge('HD')],
      if (first.fhd) ...[_hdBadge('FHD')],
      if (first.fourK) ...[_hdBadge('4K')],
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(18, 0, 18, 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surfaceHi.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: line, width: 1),
        boxShadow: glow(surface, blur: 12, y: 6),
      ),
      child: Row(
        children: [
          logoWidget,
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(first.name, style: kDisplay(color: textHi)),
                const SizedBox(height: 4),
                Text(progTitle.isNotEmpty ? progTitle : 'Live now', style: kBody(color: isNow ? accent : textHi)),
                if (progStart.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(progStart, style: TextStyle(color: subtle, fontSize: 11)),
                      const SizedBox(width: 6),
                      Text(progEnd, style: TextStyle(color: subtle, fontSize: 11)),
                      const SizedBox(width: 6),
                      Text(durationStr, style: TextStyle(color: subtle, fontSize: 11)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(children: badges),
                ],
              ],
            ),
          ),
          const VerticalDivider(color: line, width: 1, thickness: 1),
          _ActionButtons(channel: first, isNow: isNow),
        ],
      ),
    );
  }

  Widget _channelTile(LiveStream c, int i) {
    final nowEpgList = EpgCache.instance.nowNext(widget.client, c.streamId);
    final nowEpg = nowEpgList.isNotEmpty ? nowEpgList.first : EpgEntry('', '', DateTime.now(), DateTime.now());
    final isNow = nowEpg.isNow;
    final next = nowEpgList.where((e) => !e.isNow && !e.isPast).isNotEmpty
        ? nowEpgList.where((e) => !e.isNow && !e.isPast).first
        : null;
    return _LiveCard(
      channel: c,
      index: i,
      onTap: () => _playLive(i),
      nowEpg: nowEpg,
      nextEpg: next,
    );
  }

  Widget _row(LiveStream c, int chIndex) {
    return FutureBuilder<List<EpgEntry>>(
      future: EpgCache.instance.fullDay(widget.client, c.streamId),
      builder: (_, snap) {
        final list = _clean(snap.data ?? const <EpgEntry>[]);
        if (list.isEmpty) return const SizedBox.shrink();

        // Build hour blocks - group programs by their start hour
        final grouped = <int, List<EpgEntry>>{};
        for (final e in list) {
          final hour = e.start.hour;
          grouped[hour] = grouped[hour] ?? <EpgEntry>[];
          grouped[hour]!.add(e);
        }

        final hours = grouped.keys.toList()..sort();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: hours.map((hour) {
            final entries = grouped[hour]!;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Hour row label
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Text(
                    _hhmm(_windowStart.add(Duration(hours: hour))),
                    style: TextStyle(color: muted, fontSize: 10, fontWeight: FontWeight.w600),
                  ),
                ),
                // Programs in this hour as horizontal blocks
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: entries.map((e) {
                    final startMin = e.start.difference(_windowStart).inMinutes;
                    final duration = e.end.difference(e.start).inMinutes;
                    final pxStart = startMin * _pxPerMin;
                    final pxDur = duration * _pxPerMin;
                    final pxWidth = pxDur.clamp(40.0, _totalW);

                    final isNow = e.isNow;
                    final isPast = e.isPast && !e.isNow;

                    return GestureDetector(
                      onTap: () => _onTapProgram(c, chIndex, e),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: pxWidth,
                        height: 36,
                        decoration: BoxDecoration(
                          color: isNow
                              ? accent.withValues(alpha: 0.25)
                              : isPast
                                  ? line.withValues(alpha: 0.3)
                                  : surfaceHi.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isNow ? accent.withValues(alpha: 0.7) : line,
                            width: isNow ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Start time
                            Padding(
                              padding: const EdgeInsets.only(left: 6, top: 2),
                              child: Text(
                                _hhmm(e.start),
                                style: TextStyle(
                                  color: isNow ? accent : subtle,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            // Program title (ellipsis if too long)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 6, top: 2, bottom: 2),
                                child: Text(
                                  e.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isNow ? accent : textHi,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            );
          }).toList(),
        );
      },
    );
  }

  void _onRecordToggle() {
    _toast('Grabación iniciada');
  }

  void _onFavoriteToggle() {
    _toast('Favorito actualizado');
  }