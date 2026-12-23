import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'dart:async';
import 'dart:math' as math;
import '../catalog_cache.dart';
import '../home_config.dart';
import '../library.dart';
import '../models.dart';
import '../playback.dart';
import '../refresh.dart';
import '../responsive.dart';
import '../theme.dart';
import '../tmdb.dart';
import '../widgets.dart';
import '../xtream.dart';
import 'movie_detail_screen.dart';
import 'search_screen.dart';
import 'series_detail_screen.dart';

String _year(String s) => RegExp(r'(19|20)\d{2}').firstMatch(s)?.group(0) ?? '';

String _clean(String s) {
  var t = s;
  t = t.replaceAll(RegExp(r'\((?:19|20)\d{2}\)'), '');
  t = t.replaceAll(RegExp(r'\b(?:4K|UHD|FHD|HD|SD|HQ|1080p|720p|2160p|HEVC|x26[45]|DV|HDR)\b', caseSensitive: false), '');
  t = t.replaceAll(RegExp(r'[._]+'), ' ');
  t = t.replaceAll(RegExp(r'\(\s*\)|\[\s*\]'), '');
  t = t.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  t = t.replaceAll(RegExp(r'[-|·•:]\s*$'), '').trim();
  return t.isEmpty ? s : t;
}

class HItem {
  final String name;
  final String image;
  final double rating;
  final String subtitle;
  final VoidCallback onTap;
  HItem(this.name, this.image, this.rating, this.subtitle, this.onTap);
}

class HomeScreen extends StatefulWidget {
  final XtreamClient client;
  final VoidCallback onBrowse;
  const HomeScreen({super.key, required this.client, required this.onBrowse});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with AutomaticKeepAliveClientMixin {
  late Future<_HomeData> _future;
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _future = _loadHome();
    contentRefresh.addListener(_onRefresh);
  }

  @override
  void dispose() {
    contentRefresh.removeListener(_onRefresh);
    super.dispose();
  }

  void _onRefresh() {
    if (mounted) setState(() { _future = _loadHome(); });
  }

  Future<void> _pullRefresh() async {
    refreshContent();
    await _future;
  }

  Future<_HomeData> _loadHome() async {
    final c = widget.client;
    final catsF = Future.wait([
      CatalogCache.instance.vod(c),
      CatalogCache.instance.series(c),
      CatalogCache.instance.live(c),
    ]);
    final allVodF = c
        .vodStreams(null)
        .then((l) => l.where((m) => m.icon.isNotEmpty).toList())
        .catchError((_) => <VodStream>[]);
    final results = await catsF;
    final allVod = await allVodF;
    final newest = [...allVod]..sort((a, b) => (int.tryParse(b.added) ?? 0).compareTo(int.tryParse(a.added) ?? 0));
    final topRated = [...allVod.where((m) => m.rating > 0)]..sort((a, b) => b.rating.compareTo(a.rating));
    return _HomeData(results[0], results[1], results[2], newest, topRated);
  }

  HItem _movie(VodStream m) => HItem(m.name, m.icon, m.rating, _year(m.name),
      () => _push(MovieDetailScreen(client: widget.client, movie: m)));
  HItem _series(Series s) => HItem(s.name, s.cover, s.rating, _year(s.releaseDate.isEmpty ? s.name : s.releaseDate),
      () => _push(SeriesDetailScreen(client: widget.client, seriesId: s.seriesId, title: s.name)));

  List<HItem> _liveShelf(List<LiveStream> chans) {
    final pl = chans
        .map((s) => PlayerItem(
              widget.client.streamUrl('live', s.streamId, ext: 'ts'),
              s.name,
              isLive: true,
              poster: s.icon,
              favRef: MediaRef(
                kind: 'live',
                id: s.streamId,
                name: s.name,
                image: s.icon,
                url: widget.client.streamUrl('live', s.streamId, ext: 'ts'),
              ),
              epg: () => widget.client.shortEpg(s.streamId),
            ))
        .toList();
    return chans
        .asMap()
        .entries
        .map((e) => HItem(e.value.name, e.value.icon, 0, 'Live', () => PlaybackController.instance.open(pl, e.key)))
        .toList();
  }

  Future<List<VodStream>> _heroPool(XtreamClient c, List<Category> cats) async {
    if (cats.isEmpty) return const <VodStream>[];
    final chosen = cats.length > 1 ? cats.skip(1).take(5).toList() : cats.take(1).toList();
    final lists = await Future.wait(chosen.map((cat) => c
        .vodStreams(cat.id)
        .then((l) => l.where((m) => m.icon.isNotEmpty).take(3).toList())
        .catchError((_) => <VodStream>[])));
    final seen = <String>{};
    final out = <VodStream>[];
    for (var round = 0; round < 3 && out.length < 8; round++) {
      for (final l in lists) {
        if (round < l.length && seen.add('${l[round].streamId}')) {
          out.add(l[round]);
          if (out.length >= 8) break;
        }
      }
    }
    return out;
  }

  void _push(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

  void _resume(Progress pr) {
    PlaybackController.instance.open([
      PlayerItem(pr.url, pr.title, progressKey: pr.key, poster: pr.poster, ext: pr.ext),
    ], 0);
  }

  void _openRecent(MediaRef r) {
    switch (r.kind) {
      case 'movie':
        _push(MovieDetailScreen(
            client: widget.client,
            movie: VodStream(r.id, r.name, r.image, '', 'mp4', 0, '')));
      case 'series':
        _push(SeriesDetailScreen(client: widget.client, seriesId: r.id, title: r.name));
      case 'live':
        PlaybackController.instance.open([
          PlayerItem(r.url, r.name, isLive: true, poster: r.image, favRef: r, epg: () => widget.client.shortEpg(r.id)),
        ], 0);
    }
  }

  Widget _libraryRows({bool continueRow = true}) {
    final s = uiScale(context);
    final cont = continueRow ? Library.instance.continueWatching() : const <Progress>[];
    final recent = Library.instance.recent;
    if (cont.isEmpty && recent.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (cont.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.only(top: 24 * s),
            child: const SectionHeader(title: 'Continue watching'),
          ),
          SizedBox(
            height: 168 * s,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: 16 * s),
              itemCount: cont.length,
              separatorBuilder: (_, _) => SizedBox(width: 14 * s),
              itemBuilder: (_, i) => _ContinueCard(progress: cont[i], onTap: () => _resume(cont[i])),
            ),
          ),
        ],
        if (recent.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.only(top: 24 * s),
            child: const SectionHeader(title: 'Jump back in'),
          ),
          SizedBox(
            height: kPosterW * s * 1.5 + 4 * s,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: 16 * s),
              itemCount: recent.length,
              separatorBuilder: (_, _) => SizedBox(width: 14 * s),
              itemBuilder: (_, i) => _RecentCard(item: recent[i], index: i, onTap: () => _openRecent(recent[i])),
            ),
          ),
        ],
      ],
    );
  }

  void _openMovie(VodStream m) => _push(MovieDetailScreen(client: widget.client, movie: m));

  Widget _bentoRow(XtreamClient c, _HomeData d, Future<List<VodStream>> pool) {
    final s = uiScale(context);
    final pad = isWide(context) ? 20.0 * s : 16.0 * s;
    if (isWide(context)) {
      return Padding(
        padding: EdgeInsets.fromLTRB(pad, 26 * s, pad, 0),
        child: SizedBox(
          height: 194 * s,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 5, child: AnimatedBuilder(animation: Library.instance, builder: (_, __) => _continueTile())),
              SizedBox(width: 16 * s),
              Expanded(flex: 3, child: _liveTile(c, d)),
              SizedBox(width: 16 * s),
              Expanded(flex: 3, child: _surpriseTile(pool)),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, 24 * s, pad, 0),
      child: Column(
        children: [
          SizedBox(height: 150 * s, child: AnimatedBuilder(animation: Library.instance, builder: (_, __) => _continueTile())),
          SizedBox(height: 14 * s),
          SizedBox(
            height: 120 * s,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _liveTile(c, d)),
                SizedBox(width: 14 * s),
                Expanded(child: _surpriseTile(pool)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bentoTile({
    required String? image,
    required IconData icon,
    required String eyebrow,
    required String title,
    String? subtitle,
    double? progress,
    Color? tint,
    IconData? fallbackIcon,
    required VoidCallback onTap,
  }) {
    final s = uiScale(context);
    final baseColor = tint ?? accent;
    return HoverScale(
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20 * s),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: surfaceHi),
              if (image != null && image.isNotEmpty)
                CachedNetworkImage(imageUrl: image, fit: BoxFit.cover, errorWidget: (_, _, _) => _bentoFallback(fallbackIcon ?? icon, tint))
              else
                _bentoFallback(fallbackIcon ?? icon, tint),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: [
                      Colors.transparent,
                      (tint ?? Colors.black).withValues(alpha: 0.35),
                      Colors.black.withValues(alpha: 0.88),
                    ],
                    stops: const [0.2, 0.55, 1],
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        baseColor.withValues(alpha: 0.03),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.5, 1.0],
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20 * s),
                    border: Border.all(color: baseColor.withValues(alpha: 0.35), width: 1.2),
                    boxShadow: [
                      BoxShadow(color: baseColor.withValues(alpha: 0.15), blurRadius: 20 * s, spreadRadius: -4),
                    ],
                  ),
                ),
              ),
              _hudCorners(baseColor),
              Positioned(
                left: 16 * s,
                right: 16 * s,
                bottom: 14 * s,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(children: [
                      Icon(icon, size: 13 * s, color: tint ?? accent),
                      SizedBox(width: 6 * s),
                      Text(eyebrow.toUpperCase(),
                          style: TextStyle(
                            color: tint ?? accent,
                            fontSize: 10 * s,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.8,
                            shadows: [Shadow(color: (tint ?? accent).withValues(alpha: 0.6), blurRadius: 8)],
                          )),
                    ]),
                    SizedBox(height: 6 * s),
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18 * s,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                          letterSpacing: -0.3,
                        )),
                    if (subtitle != null && subtitle.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(top: 2 * s),
                        child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white70, fontSize: 12 * s)),
                      ),
                    if (progress != null) ...[
                      SizedBox(height: 10 * s),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          backgroundColor: Colors.white24,
                          valueColor: AlwaysStoppedAnimation(accent),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                top: 12 * s,
                right: 12 * s,
                child: Container(
                  padding: EdgeInsets.all(9 * s),
                  decoration: BoxDecoration(
                    color: baseColor.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                    border: Border.all(color: baseColor.withValues(alpha: 0.6)),
                    boxShadow: [BoxShadow(color: baseColor.withValues(alpha: 0.4), blurRadius: 12 * s, spreadRadius: -2)],
                  ),
                  child: Icon(
                    icon == Icons.shuffle_rounded ? Icons.shuffle_rounded : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 18 * s,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hudCorners(Color color) {
    final s = uiScale(context);
    return Positioned.fill(
      child: Stack(
        children: [
          Positioned(top: 6 * s, left: 6 * s, child: _cornerLine(color, true, true)),
          Positioned(top: 6 * s, right: 6 * s, child: _cornerLine(color, true, false)),
          Positioned(bottom: 6 * s, left: 6 * s, child: _cornerLine(color, false, true)),
          Positioned(bottom: 6 * s, right: 6 * s, child: _cornerLine(color, false, false)),
        ],
      ),
    );
  }

  Widget _cornerLine(Color color, bool top, bool left) {
    final s = uiScale(context);
    return Container(
      width: 12.0 * s,
      height: 12.0 * s,
      decoration: BoxDecoration(
        border: Border(
          top: top ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          left: left ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          right: !left ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          bottom: !top ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
        ),
      ),
    );
  }

  Widget _bentoFallback(IconData icon, [Color? tint]) {
    final s = uiScale(context);
    final base = tint ?? accent;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Color.alphaBlend(base.withValues(alpha: 0.55), surfaceHi),
            Color.alphaBlend(base.withValues(alpha: 0.18), surface),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(child: Icon(icon, color: Colors.white.withValues(alpha: 0.85), size: 42 * s)),
    );
  }

  Widget _continueTile() {
    final cont = Library.instance.continueWatching();
    if (cont.isEmpty) {
      return _bentoTile(
        image: null,
        icon: Icons.explore_rounded,
        fallbackIcon: Icons.explore_rounded,
        eyebrow: 'Start here',
        title: 'Explore the catalog',
        subtitle: 'Movies · Series · Live TV',
        onTap: widget.onBrowse,
      );
    }
    final pr = cont.first;
    return _bentoTile(
      image: pr.poster,
      icon: Icons.play_arrow_rounded,
      eyebrow: 'Continue watching',
      title: pr.title,
      subtitle: 'Pick up where you left off',
      progress: pr.fraction.toDouble().clamp(0.0, 1.0),
      onTap: () => _resume(pr),
    );
  }

  Widget _liveTile(XtreamClient c, _HomeData d) {
    if (d.liveCats.isEmpty) return const SizedBox.shrink();
    return FutureBuilder<List<LiveStream>>(
      future: c.liveStreams(d.liveCats.first.id).then((l) => l.take(1).toList()).catchError((_) => <LiveStream>[]),
      builder: (_, snap) {
        final chan = (snap.data ?? const <LiveStream>[]).isNotEmpty ? snap.data!.first : null;
        return _bentoTile(
          image: null,
          icon: Icons.sensors_rounded,
          fallbackIcon: Icons.live_tv_rounded,
          eyebrow: '● Live now',
          title: chan?.name ?? 'Live TV',
          subtitle: 'Jump into a channel',
          tint: const Color(0xFFFF5A5F),
          onTap: () {
            if (chan == null) return widget.onBrowse();
            final items = _liveShelf([chan]);
            items.first.onTap();
          },
        );
      },
    );
  }

  Widget _surpriseTile(Future<List<VodStream>> pool) {
    return FutureBuilder<List<VodStream>>(
      future: pool,
      builder: (_, snap) {
        final list = snap.data ?? const <VodStream>[];
        VodStream? pick;
        if (list.isNotEmpty) {
          pick = list[DateTime.now().millisecondsSinceEpoch % list.length];
        }
        return _bentoTile(
          image: pick?.icon,
          icon: Icons.shuffle_rounded,
          fallbackIcon: Icons.casino_rounded,
          eyebrow: 'Surprise me',
          title: pick?.name ?? 'Feeling lucky?',
          subtitle: 'A random pick for you',
          tint: gold,
          onTap: () => pick != null ? _openMovie(pick) : widget.onBrowse(),
        );
      },
    );
  }

  // ── El hero decide según el estado del player: si hay algo minimizado,
  //    se muestra el mini-player en vivo; si no, el spotlight habitual. ──
  Widget _heroFor(Future<List<VodStream>> heroFuture) {
    return AnimatedBuilder(
      animation: PlaybackController.instance,
      builder: (context, _) {
        final pc = PlaybackController.instance;
        if (pc.hasMedia && pc.minimized && pc.controller != null) {
          return _MiniNowPlaying(
            client: widget.client,
            onExpand: () => pc.expand(),
          );
        }
        return _SpotlightHero(
          client: widget.client,
          future: heroFuture,
          onOpen: (m) => _push(MovieDetailScreen(client: widget.client, movie: m)),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<_HomeData>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return BrandedLoading();
        }
        if (snap.hasError || snap.data == null) {
          return Center(
              child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('${snap.error ?? "Couldn\'t load."}',
                textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF8FA3))),
          ));
        }
        final d = snap.data!;
        final c = widget.client;
        return AnimatedBuilder(
          animation: HomeConfig.instance,
          builder: (context, _) {
            final custom = HomeConfig.instance.isCustom;

            String? heroCat;
            if (custom) {
              final mv = HomeConfig.instance.shelves.where((s) => s.type == 'movie');
              if (mv.isNotEmpty) heroCat = mv.first.id;
            } else if (d.vodCats.isNotEmpty) {
              heroCat = d.vodCats.first.id;
            }

            final shelves = <Widget>[];
            if (custom) {
              for (final s in HomeConfig.instance.shelves) {
                shelves.add(_shelfFor(c, s));
              }
            } else {
              final movieCats = d.vodCats.take(4).toList();
              final seriesCats = d.seriesCats.take(3).toList();
              for (var i = 0; i < movieCats.length; i++) {
                shelves.add(_shelfFor(c, ShelfRef('movie', movieCats[i].id, movieCats[i].name)));
                if (i < seriesCats.length) {
                  shelves.add(_shelfFor(c, ShelfRef('series', seriesCats[i].id, seriesCats[i].name)));
                }
              }
              if (d.liveCats.isNotEmpty) {
                shelves.add(_shelfFor(c, ShelfRef('live', d.liveCats.first.id, d.liveCats.first.name)));
              }
            }

            final newest = d.newest;
            final topRated = d.topRated;
            final heroFuture = newest.isNotEmpty
                ? Future.value(newest.take(8).toList())
                : (custom && heroCat != null
                    ? c.vodStreams(heroCat!).then((l) => l.where((m) => m.icon.isNotEmpty).take(8).toList()).catchError((_) => <VodStream>[])
                    : _heroPool(c, d.vodCats));
            final trendFuture = topRated.isNotEmpty
                ? Future.value(topRated.take(10).toList())
                : (d.vodCats.isNotEmpty
                    ? c.vodStreams(d.vodCats.first.id).then((l) => l.where((m) => m.icon.isNotEmpty).take(10).toList()).catchError((_) => <VodStream>[])
                    : Future.value(const <VodStream>[]));

            final content = <Widget>[
              AnimatedBuilder(animation: Library.instance, builder: (_, __) => _libraryRows(continueRow: false)),
              _bentoRow(c, d, trendFuture),
              if (newest.length > 8)
                _Shelf(
                  title: 'New releases',
                  future: Future.value(newest.skip(8).take(20).map(_movie).toList()),
                  onMore: d.vodCats.isNotEmpty ? () => _openCategory(c, 'movie', d.vodCats.first.id, d.vodCats.first.name) : null,
                ),
              _TopTenShelf(future: trendFuture, onTap: (m) => _push(MovieDetailScreen(client: c, movie: m))),
              AnimatedBuilder(animation: Library.instance, builder: (_, __) => _recommendationRows(c, d.vodCats)),
              ...shelves,
            ];

            final hero = _heroFor(heroFuture);

            if (isWide(context)) {
              return RefreshIndicator(
                onRefresh: _pullRefresh,
                color: accent,
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: hero),
                    SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.only(top: 4), child: Column(children: content))),
                    const SliverToBoxAdapter(child: SizedBox(height: 80)),
                  ],
                ),
              );
            }

            return RefreshIndicator(
              onRefresh: _pullRefresh,
              color: accent,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 120),
                children: [
                  _searchBar(),
                  const SizedBox(height: 10),
                  hero,
                  ...content,
                ],
              ),
            );
          },
        );
      },
    );
  }

  List<Category> _tasteCats(List<Category> all) {
    final freq = <String, int>{};
    for (final m in [...Library.instance.favourites, ...Library.instance.recent]) {
      if (m.kind == 'movie' && m.cat.isNotEmpty) freq[m.cat] = (freq[m.cat] ?? 0) + 1;
    }
    final sorted = freq.keys.toList()..sort((a, b) => freq[b]!.compareTo(freq[a]!));
    final out = <Category>[];
    for (final id in sorted) {
      final match = all.where((c) => c.id == id);
      if (match.isNotEmpty) {
        out.add(match.first);
        if (out.length >= 2) break;
      }
    }
    return out;
  }

  Widget _recommendationRows(XtreamClient c, List<Category> vodCats) {
    final cats = _tasteCats(vodCats);
    if (cats.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (final cat in cats)
          _Shelf(
            title: 'Because you like ${cat.name}',
            future: c
                .vodStreams(cat.id)
                .then((l) => l.where((m) => m.icon.isNotEmpty).take(16).map(_movie).toList())
                .catchError((_) => <HItem>[]),
            onMore: () => _openCategory(c, 'movie', cat.id, cat.name),
          ),
      ],
    );
  }

  void _openCategory(XtreamClient c, String section, String id, String name) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SearchScreen(client: c, initialSection: section, initialCategory: id, initialCategoryName: name),
    ));
  }

  Widget _shelfFor(XtreamClient c, ShelfRef s) {
    switch (s.type) {
      case 'movie':
        return _Shelf(
          title: s.name,
          future: c.vodStreams(s.id).then((l) => l.take(16).map(_movie).toList()).catchError((_) => <HItem>[]),
          onMore: () => _openCategory(c, 'movie', s.id, s.name),
        );
      case 'series':
        return _Shelf(
          title: s.name,
          future: c.series(s.id).then((l) => l.take(16).map(_series).toList()).catchError((_) => <HItem>[]),
          onMore: () => _openCategory(c, 'series', s.id, s.name),
        );
      default:
        return _Shelf(
          title: 'Live · ${s.name}',
          future: c.liveStreams(s.id).then((l) => _liveShelf(l.take(40).toList())).catchError((_) => <HItem>[]),
          live: true,
          onMore: () => _openCategory(c, 'live', s.id, s.name),
        );
    }
  }

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: SearchField(
        hint: 'Movies, series, channels…',
        readOnly: true,
        onTap: widget.onBrowse,
        trailing: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(11)),
          child: Icon(Icons.tune_rounded, color: muted, size: 18),
        ),
      ),
    );
  }
}

class _HomeData {
  final List<Category> vodCats, seriesCats, liveCats;
  final List<VodStream> newest, topRated;
  _HomeData(this.vodCats, this.seriesCats, this.liveCats, this.newest, this.topRated);
}

// ── MINI PLAYER EN EL HUECO DEL HERO ──────────────────────────────────────
// Sustituye al SpotlightHero cuando el reproductor está minimizado: muestra
// el vídeo en vivo con título, badge LIVE, botón de expandir y progreso.
class _MiniNowPlaying extends StatelessWidget {
  final XtreamClient client;
  final VoidCallback onExpand;
  const _MiniNowPlaying({required this.client, required this.onExpand});

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    final pc = PlaybackController.instance;
    final item = pc.item;
    final wide = isWide(context);
    final h = wide
        ? (MediaQuery.sizeOf(context).height * 0.62).clamp(260.0, 660.0)
        : 380.0 * s;

    return SizedBox(
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Vídeo de fondo (se reutiliza el mismo VideoController del overlay).
          Positioned.fill(
            child: ClipRect(
              child: Video(
                controller: pc.controller!,
                controls: NoVideoControls,
                fit: BoxFit.cover,
                subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
              ),
            ),
          ),
          // Scrim para leer la UI
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.55),
                    Colors.black.withValues(alpha: 0.25),
                    Colors.black.withValues(alpha: 0.85),
                  ],
                  stops: const [0.0, 0.55, 1.0],
                ),
              ),
            ),
          ),
          // Esquinas HUD (mismo estilo que SpotlightHero)
          Positioned.fill(child: _MiniHudCorners(color: accent, scale: s)),
          // Contenido
          Positioned.fill(
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(24 * s, 18 * s, 24 * s, 18 * s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Container(
                        width: 8 * s,
                        height: 8 * s,
                        decoration: BoxDecoration(
                          color: accent,
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.8), blurRadius: 8)],
                        ),
                      ),
                      SizedBox(width: 8 * s),
                      Text('NOW PLAYING',
                          style: TextStyle(
                            color: accent,
                            fontSize: 12 * s,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 3,
                            shadows: [Shadow(color: accent.withValues(alpha: 0.6), blurRadius: 12)],
                          )),
                      const Spacer(),
                      if (item.isLive)
                        Container(
                          padding: EdgeInsets.symmetric(horizontal: 9 * s, vertical: 4 * s),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFF3B5C),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.circle, color: Colors.white, size: 7),
                            SizedBox(width: 5 * s),
                            Text('LIVE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Colors.white)),
                          ]),
                        ),
                    ]),
                    const Spacer(),
                    // Título grande
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: wide ? 720 * s : double.infinity),
                      child: Text(
                        _clean(item.title),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: wide ? 48 * s : 28 * s,
                          fontWeight: FontWeight.w300,
                          letterSpacing: -0.8,
                          height: 1.05,
                          color: Colors.white,
                          shadows: const [Shadow(color: Colors.black54, blurRadius: 18)],
                        ),
                      ),
                    ),
                    SizedBox(height: 18 * s),
                    // Barra de progreso (VOD)
                    if (!item.isLive)
                      StreamBuilder<Duration>(
                        stream: pc.player!.stream.position,
                        builder: (_, posSnap) {
                          final pos = posSnap.data ?? Duration.zero;
                          final dur = pc.player!.state.duration;
                          final max = dur.inMilliseconds.toDouble();
                          final val = max <= 0 ? 0.0 : pos.inMilliseconds.toDouble().clamp(0, max);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                height: 3,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(2),
                                  child: LinearProgressIndicator(
                                    value: max <= 0 ? null : val / max,
                                    minHeight: 3,
                                    backgroundColor: Colors.white24,
                                    valueColor: AlwaysStoppedAnimation(accent),
                                  ),
                                ),
                              ),
                              SizedBox(height: 6 * s),
                              Row(children: [
                                Text(_fmtDur(pos), style: TextStyle(color: Colors.white70, fontSize: 11 * s, fontWeight: FontWeight.w700)),
                                const Spacer(),
                                Text(_fmtDur(dur), style: TextStyle(color: Colors.white70, fontSize: 11 * s, fontWeight: FontWeight.w700)),
                              ]),
                            ],
                          );
                        },
                      ),
                    SizedBox(height: 18 * s),
                    Row(children: [
                      // Botón principal: expandir a pantalla completa
                      FocusableTap(
                        onTap: onExpand,
                        radius: 30 * s,
                        builder: (context, active) => Container(
                          padding: EdgeInsets.symmetric(horizontal: 22 * s, vertical: 13 * s),
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(30 * s),
                            boxShadow: glow(accent, a: 0.5),
                            border: Border.all(color: active ? Colors.white : Colors.transparent, width: 2),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.open_in_full_rounded, color: Colors.white, size: 20 * s),
                            SizedBox(width: 8 * s),
                            Text('Open player', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14 * s)),
                          ]),
                        ),
                      ),
                      SizedBox(width: 12 * s),
                      // Play/pause inline
                      StreamBuilder<bool>(
                        stream: pc.player!.stream.playing,
                        initialData: pc.player!.state.playing,
                        builder: (_, playSnap) {
                          final playing = playSnap.data ?? false;
                          return FocusableTap(
                            onTap: () => pc.player!.playOrPause(),
                            builder: (context, active) => Container(
                              width: 48 * s,
                              height: 48 * s,
                              decoration: BoxDecoration(
                                color: surfaceHi.withValues(alpha: 0.7),
                                shape: BoxShape.circle,
                                border: Border.all(color: active ? accent : Colors.white24, width: active ? 2 : 1),
                              ),
                              child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 22 * s),
                            ),
                          );
                        },
                      ),
                      SizedBox(width: 12 * s),
                      // Stop (cierra reproducción)
                      FocusableTap(
                        onTap: () => pc.stop(),
                        builder: (context, active) => Container(
                          width: 48 * s,
                          height: 48 * s,
                          decoration: BoxDecoration(
                            color: surfaceHi.withValues(alpha: 0.7),
                            shape: BoxShape.circle,
                            border: Border.all(color: active ? accent : Colors.white24, width: active ? 2 : 1),
                          ),
                          child: const Icon(Icons.stop_rounded, color: Colors.white, size: 22),
                        ),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ).animate().fadeIn(duration: 300.ms).slideY(begin: 0.04, end: 0);
  }

  String _fmtDur(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    final mm = m.toString().padLeft(2, '0'), ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }
}

class _MiniHudCorners extends StatelessWidget {
  final Color color;
  final double scale;
  const _MiniHudCorners({required this.color, required this.scale});

  @override
  Widget build(BuildContext context) {
    // Stack con fit: expand ocupa todo el espacio del Positioned padre.
    // NO usamos Positioned.fill aquí para evitar el doble anidamiento.
    return Stack(
      fit: StackFit.expand,
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: EdgeInsets.all(6 * scale),
            child: _corner(color, true, true),
          ),
        ),
        Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: EdgeInsets.all(6 * scale),
            child: _corner(color, true, false),
          ),
        ),
        Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: EdgeInsets.all(6 * scale),
            child: _corner(color, false, true),
          ),
        ),
        Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: EdgeInsets.all(6 * scale),
            child: _corner(color, false, false),
          ),
        ),
      ],
    );
  }

  Widget _corner(Color color, bool top, bool left) {
    return Container(
      width: 12.0 * scale,
      height: 12.0 * scale,
      decoration: BoxDecoration(
        border: Border(
          top: top ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          left: left ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          right: !left ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          bottom: !top ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
        ),
      ),
    );
  }
}

// ── SPOTLIGHT HERO ─────────────────────────────────────────────────────────
class _SpotlightHero extends StatefulWidget {
  final XtreamClient client;
  final Future<List<VodStream>> future;
  final void Function(VodStream) onOpen;
  const _SpotlightHero({required this.client, required this.future, required this.onOpen});
  @override
  State<_SpotlightHero> createState() => _SpotlightHeroState();
}

class _SpotlightHeroState extends State<_SpotlightHero> {
  List<VodStream> _items = [];
  int _index = 0;
  bool _loaded = false;
  Timer? _timer;
  final Map<int, TmdbInfo?> _meta = {};
  final PageController _pageCtrl = PageController();

  @override
  void initState() {
    super.initState();
    widget.future.then((l) {
      if (!mounted) return;
      setState(() {
        _items = l;
        _loaded = true;
      });
      if (l.isNotEmpty) {
        for (final m in l) {
          _fetchMeta(m);
        }
        _timer = Timer.periodic(const Duration(seconds: 8), (_) => _advance());
      }
    }).catchError((_) {
      if (mounted) setState(() => _loaded = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pageCtrl.dispose();
    super.dispose();
  }

  void _advance() {
    if (_items.length < 2) return;
    _select((_index + 1) % _items.length);
  }

  void _select(int i) {
    setState(() => _index = i);
    _fetchMeta(_items[i]);
    if (_pageCtrl.hasClients) {
      _pageCtrl.animateToPage(i, duration: const Duration(milliseconds: 600), curve: Curves.easeInOut);
    }
  }

  void _fetchMeta(VodStream m) {
    if (_meta.containsKey(m.streamId)) return;
    _meta[m.streamId] = null;
    Tmdb.movie(m.name).then((t) {
      if (mounted) setState(() => _meta[m.streamId] = t);
    });
  }

  MediaRef _ref(VodStream m) => MediaRef(kind: 'movie', id: m.streamId, name: m.name, image: m.icon, cat: m.categoryId);

  void _play(VodStream m) {
    final ext = m.containerExtension.isEmpty ? 'mp4' : m.containerExtension;
    final url = widget.client.streamUrl('movie', m.streamId, ext: ext);
    PlaybackController.instance.open([
      PlayerItem(url, m.name, progressKey: 'movie:${m.streamId}', poster: m.icon, ext: ext, favRef: _ref(m)),
    ], 0);
  }

  Widget _chip(Widget child) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: surfaceHi.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.3)),
        ),
        child: child,
      );

  Widget _hudCorners(Color color) {
    final s = uiScale(context);
    return Positioned.fill(
      child: Stack(
        children: [
          Positioned(top: 6 * s, left: 6 * s, child: _cornerLine(color, true, true)),
          Positioned(top: 6 * s, right: 6 * s, child: _cornerLine(color, true, false)),
          Positioned(bottom: 6 * s, left: 6 * s, child: _cornerLine(color, false, true)),
          Positioned(bottom: 6 * s, right: 6 * s, child: _cornerLine(color, false, false)),
        ],
      ),
    );
  }

  Widget _cornerLine(Color color, bool top, bool left) {
    final s = uiScale(context);
    return Container(
      width: 12.0 * s,
      height: 12.0 * s,
      decoration: BoxDecoration(
        border: Border(
          top: top ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          left: left ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          right: !left ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
          bottom: !top ? BorderSide(color: color.withValues(alpha: 0.5), width: 1.5) : BorderSide.none,
        ),
      ),
    );
  }

  Widget _narrowHero(VodStream m, String poster, double rating, String year, String genre, String overview) {
    final s = uiScale(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20 * s, 6, 20 * s, 4),
      child: Column(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 450),
            transitionBuilder: (c, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: c)),
            child: Container(
              key: ValueKey('ncard$poster'),
              width: 152 * s,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18 * s),
                boxShadow: [
                  BoxShadow(color: accent.withValues(alpha: 0.3), blurRadius: 30 * s, offset: Offset(0, 12 * s)),
                  BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 34 * s, offset: Offset(0, 16 * s)),
                ],
              ),
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18 * s),
                  child: Stack(fit: StackFit.expand, children: [
                    ColoredBox(color: surfaceHi),
                    if (poster.isNotEmpty)
                      CachedNetworkImage(imageUrl: poster, fit: BoxFit.cover, filterQuality: FilterQuality.high, errorWidget: (_, _, _) => const SizedBox.shrink()),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, accent.withValues(alpha: 0.1), Colors.black.withValues(alpha: 0.6)],
                          stops: const [0.0, 0.6, 1.0],
                        ),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18 * s),
                        border: Border.all(color: accent.withValues(alpha: 0.4), width: 1.2),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          SizedBox(height: 16 * s),
          Text('FEATURED',
              style: TextStyle(
                color: accent,
                fontSize: 11 * s,
                fontWeight: FontWeight.w800,
                letterSpacing: 2.5,
                shadows: [Shadow(color: accent.withValues(alpha: 0.6), blurRadius: 10)],
              )),
          SizedBox(height: 8 * s),
          Text(_clean(m.name), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: kTitle()),
          SizedBox(height: 12 * s),
          Wrap(alignment: WrapAlignment.center, spacing: 8 * s, runSpacing: 8 * s, children: [
            if (rating > 0)
              _chip(Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.star_rounded, color: gold, size: 14 * s),
                SizedBox(width: 4 * s),
                Text(rating.toStringAsFixed(1), style: TextStyle(color: gold, fontWeight: FontWeight.w800, fontSize: 12.5 * s)),
              ])),
            if (year.isNotEmpty) _chip(Text(year, style: TextStyle(color: textHi, fontWeight: FontWeight.w700, fontSize: 12.5 * s))),
            if (genre.isNotEmpty) _chip(Text(genre, style: TextStyle(color: muted, fontSize: 12.5 * s))),
          ]),
          if (overview.isNotEmpty) ...[
            SizedBox(height: 12 * s),
            Text(overview, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: kBody()),
          ],
          SizedBox(height: 16 * s),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            PillButton(icon: Icons.play_arrow_rounded, label: 'Play', onTap: () => _play(m)),
            SizedBox(width: 10 * s),
            HoverScale(
              child: GestureDetector(
                onTap: () => widget.onOpen(m),
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: 20 * s, vertical: 14 * s),
                  decoration: BoxDecoration(
                    color: surfaceHi.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(30 * s),
                    border: Border.all(color: accent.withValues(alpha: 0.3)),
                  ),
                  child: Icon(Icons.info_outline_rounded, color: textHi, size: 22 * s),
                ),
              ),
            ),
            SizedBox(width: 10 * s),
            AnimatedBuilder(
              animation: Library.instance,
              builder: (_, __) {
                final fav = Library.instance.isFav(_ref(m).key);
                return GestureDetector(
                  onTap: () => Library.instance.toggleFav(_ref(m)),
                  child: Container(
                    padding: EdgeInsets.all(14 * s),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: surfaceHi.withValues(alpha: 0.6),
                      border: Border.all(color: accent.withValues(alpha: 0.3)),
                    ),
                    child: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: fav ? accent : textHi, size: 22 * s),
                  ),
                );
              },
            ),
          ]),
          SizedBox(height: 18 * s),
          SizedBox(
            height: 96 * s,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: _items.length,
              separatorBuilder: (_, _) => SizedBox(width: 12 * s),
              itemBuilder: (_, i) {
                final it = _items[i];
                final p = _meta[it.streamId]?.poster;
                final img = (p != null && p.isNotEmpty) ? p : it.icon;
                return _RailThumb(image: img, selected: i == _index, onTap: () => _select(i));
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    if (_loaded && _items.isEmpty) return const SizedBox.shrink();
    if (_items.isEmpty) {
      return SizedBox(height: 360 * s, child: Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2)));
    }
    final m = _items[_index];
    final t = _meta[m.streamId];
    final poster = (t?.poster.isNotEmpty == true) ? t!.poster : m.icon;
    final rating = (t?.rating ?? 0) > 0 ? t!.rating : m.rating;
    final year = _year(m.name);
    final genre = t?.genres ?? '';
    final overview = t?.overview ?? '';

    if (!isWide(context)) return _narrowHero(m, poster, rating, year, genre, overview);

    final h = (MediaQuery.sizeOf(context).height * 0.62).clamp(260.0, 660.0);
    return SizedBox(
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _AuroraBackground(accent: accent),
          _HudGridLines(color: accent),
          Positioned(
            left: 64 * s,
            right: 40 * s,
            top: 44 * s,
            child: Align(
              alignment: Alignment.topLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 450),
                    transitionBuilder: (c, a) => FadeTransition(
                      opacity: a,
                      child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: c),
                    ),
                    child: Container(
                      key: ValueKey('card$poster'),
                      width: 208 * s,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20 * s),
                        boxShadow: [
                          BoxShadow(color: accent.withValues(alpha: 0.4), blurRadius: 40 * s, offset: Offset(0, 20 * s)),
                          BoxShadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: 50 * s, offset: Offset(0, 24 * s)),
                        ],
                      ),
                      child: AspectRatio(
                        aspectRatio: 2 / 3,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20 * s),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(color: surfaceHi),
                              if (poster.isNotEmpty)
                                CachedNetworkImage(imageUrl: poster, fit: BoxFit.cover, filterQuality: FilterQuality.high, errorWidget: (_, _, _) => const SizedBox.shrink()),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [Colors.transparent, accent.withValues(alpha: 0.08), Colors.transparent],
                                    stops: const [0.0, 0.5, 1.0],
                                  ),
                                ),
                              ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20 * s),
                                  border: Border.all(color: accent.withValues(alpha: 0.5), width: 1.5),
                                ),
                              ),
                              _hudCorners(accent),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: 44 * s),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 580 * s),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Container(
                              width: 8 * s,
                              height: 8 * s,
                              decoration: BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                                boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.8), blurRadius: 8)],
                              ),
                            ),
                            SizedBox(width: 8 * s),
                            Text('FEATURED',
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 12 * s,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 3,
                                  shadows: [Shadow(color: accent.withValues(alpha: 0.6), blurRadius: 12)],
                                )),
                          ]),
                          SizedBox(height: 12 * s),
                          Text(_clean(m.name),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 56 * s,
                                fontWeight: FontWeight.w300,
                                letterSpacing: -1.0,
                                height: 1.05,
                                color: textHi,
                                shadows: [Shadow(color: accent.withValues(alpha: 0.3), blurRadius: 20)],
                              ))
                              .animate(key: ValueKey('t${m.streamId}'))
                              .fadeIn(duration: 400.ms)
                              .slideY(begin: 0.12, end: 0),
                          SizedBox(height: 16 * s),
                          Wrap(spacing: 10 * s, runSpacing: 8 * s, children: [
                            if (rating > 0)
                              _chip(Row(mainAxisSize: MainAxisSize.min, children: [
                                Icon(Icons.star_rounded, color: gold, size: 15 * s),
                                SizedBox(width: 4 * s),
                                Text(rating.toStringAsFixed(1), style: TextStyle(color: gold, fontWeight: FontWeight.w800, fontSize: 13 * s)),
                              ])),
                            if (year.isNotEmpty) _chip(Text(year, style: TextStyle(color: textHi, fontWeight: FontWeight.w700, fontSize: 13 * s))),
                            if (genre.isNotEmpty) _chip(Text(genre, style: TextStyle(color: muted, fontSize: 13 * s))),
                          ]),
                          if (overview.isNotEmpty) ...[
                            SizedBox(height: 16 * s),
                            Text(overview, maxLines: 2, overflow: TextOverflow.ellipsis, style: kBody()),
                          ],
                          SizedBox(height: 26 * s),
                          Row(children: [
                            PillButton(icon: Icons.play_arrow_rounded, label: 'Play', onTap: () => _play(m)),
                            SizedBox(width: 12 * s),
                            HoverScale(
                              child: GestureDetector(
                                onTap: () => widget.onOpen(m),
                                child: Container(
                                  padding: EdgeInsets.symmetric(horizontal: 24 * s, vertical: 14 * s),
                                  decoration: BoxDecoration(
                                    color: surfaceHi.withValues(alpha: 0.6),
                                    borderRadius: BorderRadius.circular(30 * s),
                                    border: Border.all(color: accent.withValues(alpha: 0.3)),
                                  ),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    Icon(Icons.info_outline_rounded, color: textHi, size: 20 * s),
                                    SizedBox(width: 8 * s),
                                    Text('Details', style: TextStyle(color: textHi, fontWeight: FontWeight.w800, fontSize: 15 * s)),
                                  ]),
                                ),
                              ),
                            ),
                            SizedBox(width: 12 * s),
                            AnimatedBuilder(
                              animation: Library.instance,
                              builder: (_, __) {
                                final fav = Library.instance.isFav(_ref(m).key);
                                return HoverScale(
                                  child: GestureDetector(
                                    onTap: () => Library.instance.toggleFav(_ref(m)),
                                    child: Container(
                                      padding: EdgeInsets.all(14 * s),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: surfaceHi.withValues(alpha: 0.6),
                                        border: Border.all(color: accent.withValues(alpha: 0.3)),
                                      ),
                                      child: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: fav ? accent : textHi, size: 22 * s),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ]),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 64 * s,
            right: 24 * s,
            bottom: 28 * s,
            height: 116 * s,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: _items.length,
              separatorBuilder: (_, _) => SizedBox(width: 16 * s),
              itemBuilder: (_, i) {
                final it = _items[i];
                final p = _meta[it.streamId]?.poster;
                final img = (p != null && p.isNotEmpty) ? p : it.icon;
                return _RailThumb(image: img, selected: i == _index, onTap: () => _select(i));
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ── AURORA ANIMADA ─────────────────────────────────────────────────────────
class _AuroraBackground extends StatefulWidget {
  final Color accent;
  const _AuroraBackground({required this.accent});
  @override
  State<_AuroraBackground> createState() => _AuroraBackgroundState();
}

class _AuroraBackgroundState extends State<_AuroraBackground> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        return Positioned.fill(
          child: Stack(
            children: [
              Positioned(
                left: -100 * s + 200 * s * math.sin(t * 2 * math.pi),
                top: -100 * s + 150 * s * math.cos(t * 2 * math.pi * 0.7),
                child: Container(
                  width: 500 * s,
                  height: 500 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        widget.accent.withValues(alpha: 0.15),
                        widget.accent.withValues(alpha: 0.05),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                right: -150 * s + 180 * s * math.cos(t * 2 * math.pi * 1.3),
                bottom: -150 * s + 120 * s * math.sin(t * 2 * math.pi * 0.9),
                child: Container(
                  width: 450 * s,
                  height: 450 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [widget.accent.withValues(alpha: 0.1), Colors.transparent],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 200 * s + 100 * s * math.sin(t * 2 * math.pi * 0.5),
                top: 100 * s + 80 * s * math.cos(t * 2 * math.pi * 0.6),
                child: Container(
                  width: 350 * s,
                  height: 350 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [widget.accent.withValues(alpha: 0.08), Colors.transparent],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── GRID LINES HUD ─────────────────────────────────────────────────────────
class _HudGridLines extends StatelessWidget {
  final Color color;
  const _HudGridLines({required this.color});

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    return Positioned.fill(
      child: CustomPaint(
        painter: _GridPainter(color: color.withValues(alpha: 0.04), scale: s),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  final Color color;
  final double scale;
  _GridPainter({required this.color, required this.scale});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final stepH = 60 * scale;
    final stepV = 80 * scale;
    for (double y = 0; y < size.height; y += stepH) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    for (double x = 0; x < size.width; x += stepV) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ── RAIL THUMB ─────────────────────────────────────────────────────────────
class _RailThumb extends StatelessWidget {
  final String image;
  final bool selected;
  final VoidCallback onTap;
  const _RailThumb({required this.image, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    return FocusableTap(
      onTap: onTap,
      builder: (context, active) {
        return AnimatedScale(
          scale: selected ? 1.06 : (active ? 1.03 : 1.0),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.bottomCenter,
          child: AnimatedOpacity(
            opacity: selected ? 1 : (active ? 0.92 : 0.5),
            duration: const Duration(milliseconds: 200),
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14 * s),
                  border: Border.all(
                    color: selected ? accent : Colors.white.withValues(alpha: 0.22),
                    width: selected ? 2 : 1,
                  ),
                  boxShadow: selected
                      ? [BoxShadow(color: accent.withValues(alpha: 0.5), blurRadius: 24 * s, spreadRadius: -2, offset: Offset(0, 8 * s))]
                      : [BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 12 * s, offset: Offset(0, 5 * s))],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (image.isNotEmpty)
                      CachedNetworkImage(imageUrl: image, fit: BoxFit.cover, filterQuality: FilterQuality.high, errorWidget: (_, _, _) => ColoredBox(color: surfaceHi))
                    else
                      ColoredBox(color: surfaceHi),
                    if (selected)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Colors.transparent, accent.withValues(alpha: 0.1)],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── CONTINUE CARD ──────────────────────────────────────────────────────────
class _ContinueCard extends StatelessWidget {
  final Progress progress;
  final VoidCallback onTap;
  const _ContinueCard({required this.progress, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 240 * s,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14 * s),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    progress.poster.isNotEmpty
                        ? CachedNetworkImage(imageUrl: progress.poster, fit: BoxFit.cover, errorWidget: (_, _, _) => ColoredBox(color: surfaceHi))
                        : ColoredBox(color: surfaceHi),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black54],
                          stops: [0.55, 1],
                        ),
                      ),
                    ),
                    Center(
                      child: Container(
                        width: 46 * s,
                        height: 46 * s,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.5),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 26 * s),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progress.fraction.toDouble(),
                        minHeight: 4,
                        backgroundColor: Colors.white24,
                        valueColor: AlwaysStoppedAnimation(accent),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: 8 * s),
            Text(
              progress.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13 * s),
            ),
          ],
        ),
      ),
    );
  }
}

// ── SHELF ──────────────────────────────────────────────────────────────────
class _Shelf extends StatelessWidget {
  final String title;
  final Future<List<HItem>> future;
  final bool live;
  final VoidCallback? onMore;
  const _Shelf({required this.title, required this.future, this.live = false, this.onMore});

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    return FutureBuilder<List<HItem>>(
      future: future,
      builder: (context, snap) {
        final items = snap.data ?? [];
        if (snap.connectionState == ConnectionState.done && items.isEmpty) return const SizedBox.shrink();
        final h = posterShelfHeight(live: live) * s;
        final pw = kPosterW * s;
        return Padding(
          padding: EdgeInsets.only(top: 24 * s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 3 * s,
                    height: 20 * s,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(2),
                      boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.5), blurRadius: 6)],
                    ),
                  ),
                  SizedBox(width: 10 * s),
                  Flexible(
                    child: Text(title.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5 * s,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.6,
                          color: muted,
                          shadows: [Shadow(color: accent.withValues(alpha: 0.2), blurRadius: 4)],
                        )),
                  ),
                  const Spacer(),
                  if (onMore != null)
                    GestureDetector(
                      onTap: onMore,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('SEE ALL', style: TextStyle(color: accent, fontSize: 11 * s, fontWeight: FontWeight.w700, letterSpacing: 1)),
                          SizedBox(width: 4 * s),
                          Icon(Icons.arrow_forward_rounded, color: accent, size: 14 * s),
                        ],
                      ),
                    ),
                ],
              ),
              SizedBox(height: 12 * s),
              SizedBox(
                height: h,
                child: items.isEmpty
                    ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2))
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.symmetric(horizontal: 16 * s),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => SizedBox(width: 14 * s),
                        itemBuilder: (_, i) => SizedBox(
                          width: pw,
                          child: live
                              ? ChannelCard(name: items[i].name, logo: items[i].image, index: i, onTap: items[i].onTap)
                              : PosterCard(
                                  name: items[i].name,
                                  image: items[i].image,
                                  rating: items[i].rating,
                                  subtitle: items[i].subtitle.isEmpty ? null : items[i].subtitle,
                                  index: i,
                                  onTap: items[i].onTap,
                                ),
                        ),
                      ),
              ),
            ],
          ),
        ).animate().fadeIn(duration: 400.ms, delay: 100.ms).slideY(begin: 0.1, end: 0);
      },
    );
  }
}

// ── RECENT CARD ────────────────────────────────────────────────────────────
class _RecentCard extends StatelessWidget {
  final MediaRef item;
  final int index;
  final VoidCallback onTap;
  const _RecentCard({required this.item, required this.index, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    final live = item.isLive;
    return SizedBox(
      width: kPosterW * s,
      child: FocusableTap(
        onTap: onTap,
        builder: (context, active) => AspectRatio(
          aspectRatio: 2 / 3,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16 * s),
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(colors: [surfaceHi, surface], begin: Alignment.topLeft, end: Alignment.bottomRight)),
                ),
                if (item.image.isNotEmpty)
                  live
                      ? Padding(
                          padding: EdgeInsets.fromLTRB(18 * s, 20 * s, 18 * s, 46 * s),
                          child: CachedNetworkImage(imageUrl: item.image, fit: BoxFit.contain, errorWidget: (_, _, _) => const SizedBox.shrink()),
                        )
                      : CachedNetworkImage(imageUrl: item.image, fit: BoxFit.cover, errorWidget: (_, _, _) => const SizedBox.shrink()),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black, Colors.transparent],
                      stops: [0.0, 0.55],
                    ),
                  ),
                ),
                if (live)
                  Positioned(
                    top: 8 * s,
                    left: 8 * s,
                    child: Container(
                      padding: EdgeInsets.symmetric(horizontal: 7 * s, vertical: 3 * s),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF3B41),
                        borderRadius: BorderRadius.circular(6),
                        boxShadow: [BoxShadow(color: const Color(0xFFFF3B41).withValues(alpha: 0.5), blurRadius: 8)],
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.circle, color: Colors.white, size: 6),
                        SizedBox(width: 4 * s),
                        Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 9.5 * s, fontWeight: FontWeight.w900, letterSpacing: 0.5)),
                      ]),
                    ),
                  ),
                Positioned(
                  left: 11 * s,
                  right: 11 * s,
                  bottom: 10 * s,
                  child: Text(item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white, fontSize: 13 * s, fontWeight: FontWeight.w700, height: 1.15)),
                ),
                AnimatedOpacity(
                  opacity: active ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.32),
                    child: Center(
                      child: Container(
                        padding: EdgeInsets.all(11 * s),
                        decoration: BoxDecoration(
                          color: accent,
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.6), blurRadius: 16 * s)],
                        ),
                        child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 26 * s),
                      ),
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16 * s),
                    border: Border.all(color: accent.withValues(alpha: 0.2), width: 1),
                  ),
                ),
              ],
            ),
          ),
        ),
      )
          .animate()
          .fadeIn(duration: 320.ms, delay: (index.clamp(0, 12) * 30).ms)
          .slideY(begin: 0.1, end: 0, curve: Curves.easeOutCubic),
    );
  }
}

// ── TOP 10 SHELF ───────────────────────────────────────────────────────────
class _TopTenShelf extends StatelessWidget {
  final Future<List<VodStream>> future;
  final void Function(VodStream) onTap;
  const _TopTenShelf({required this.future, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    return FutureBuilder<List<VodStream>>(
      future: future,
      builder: (context, snap) {
        final items = snap.data ?? const <VodStream>[];
        if (snap.connectionState == ConnectionState.done && items.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.only(top: 26 * s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 3 * s,
                    height: 20 * s,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(2),
                      boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.5), blurRadius: 6)],
                    ),
                  ),
                  SizedBox(width: 10 * s),
                  Text('TOP 10 THIS WEEK',
                      style: TextStyle(
                        fontSize: 12.5 * s,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.6,
                        color: muted,
                        shadows: [Shadow(color: accent.withValues(alpha: 0.2), blurRadius: 4)],
                      )),
                ],
              ),
              SizedBox(height: 12 * s),
              SizedBox(
                height: 196 * s,
                child: items.isEmpty
                    ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2))
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.fromLTRB(20 * s, 0, 20 * s, 0),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => SizedBox(width: 8 * s),
                        itemBuilder: (_, i) => _TopTenCard(rank: i + 1, movie: items[i], onTap: () => onTap(items[i])),
                      ),
              ),
            ],
          ),
        ).animate().fadeIn(duration: 400.ms, delay: 150.ms).slideY(begin: 0.1, end: 0);
      },
    );
  }
}

class _TopTenCard extends StatelessWidget {
  final int rank;
  final VodStream movie;
  final VoidCallback onTap;
  const _TopTenCard({required this.rank, required this.movie, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = uiScale(context);
    final posterW = 118.0 * s;
    final wide = rank == 10;
    final numberStyle = TextStyle(
      fontSize: 150 * s,
      height: 0.86,
      fontWeight: FontWeight.w900,
      letterSpacing: (wide ? -14 : -4) * s,
    );
    return HoverScale(
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: (wide ? 178 : 158) * s,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: -6 * s,
                bottom: 2 * s,
                child: Stack(
                  children: [
                    Text('$rank', style: numberStyle.copyWith(color: textHi.withValues(alpha: 0.06))),
                    Text('$rank',
                        style: numberStyle.copyWith(
                          foreground: Paint()
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = 3
                            ..color = accent.withValues(alpha: 0.9),
                        )),
                  ],
                ),
              ),
              Positioned(
                right: 0,
                top: 8 * s,
                width: posterW,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14 * s),
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: surfaceHi),
                        if (movie.icon.isNotEmpty)
                          CachedNetworkImage(imageUrl: movie.icon, fit: BoxFit.cover, errorWidget: (_, _, _) => ColoredBox(color: surfaceHi)),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14 * s),
                            border: Border.all(color: accent.withValues(alpha: 0.3), width: 1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}