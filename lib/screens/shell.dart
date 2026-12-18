import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../downloads.dart';
import '../models.dart';
import '../playback.dart';
import '../refresh.dart';
import '../updater.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import '../xtream.dart';
import '../gamepad/gamepad_navigator.dart';
import 'downloads_screen.dart';
import 'guide_screen.dart';
import 'home_screen.dart';
import 'recordings_screen.dart';
import 'update_dialog.dart';
import 'mylist_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';

class HomeShell extends StatefulWidget {
  final XtreamClient client;
  final VoidCallback onLogout;
  final void Function(XtreamCredentials) onSwitch;
  const HomeShell({super.key, required this.client, required this.onLogout, required this.onSwitch});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  DateTime _lastRefresh = DateTime.now();
  final Set<int> _visited = {0};
  GamepadNavigator? _gamepadNav;

  static const _pageCount = 10;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PlaybackController.instance.addListener(_onPlayback);
    if (kBuildNumber > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final info = await Updater.instance.check();
        if (info != null && mounted) showUpdateFlow(context, info);
      });
    }
    _gamepadNav = GamepadNavigator(
      context: context,
      onSelectTab: (delta) {
        final pages = _railRows.whereType<_Nav>().map((n) => n.page).toList();
        final currentPos = pages.indexOf(_index);
        if (currentPos < 0) return;
        final newPos = (currentPos + delta).clamp(0, pages.length - 1);
        _select(pages[newPos]);
      },
    );
    _gamepadNav!.init();
  }

  void _onPlayback() {
  final pc = PlaybackController.instance;
  if (!pc.hasMedia || !pc.minimized || !mounted) return;
  // Si es Live TV: nunca saltar (GuideScreen ya pinta el preview del canal).
  if (pc.isLive) return;
  // Si ya estamos en Home: nada que hacer.
  if (_index == 0) return;
  // Solo saltar a Home si es una peli/serie minimizada.
  _select(0);
}

  @override
  void dispose() {
    PlaybackController.instance.removeListener(_onPlayback);
    _gamepadNav?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final now = DateTime.now();
    if (now.difference(_lastRefresh) > const Duration(minutes: 3)) {
      _lastRefresh = now;
      refreshContent();
    }
  }

  Widget _pageFor(int i) => switch (i) {
        0 => HomeScreen(client: widget.client, onBrowse: () => _select(1)),
        1 => SearchScreen(client: widget.client),
        2 => MyListScreen(client: widget.client),
        3 => ProfileScreen(client: widget.client, onLogout: widget.onLogout, onSwitch: widget.onSwitch),
        4 => SearchScreen(client: widget.client, initialSection: 'movie'),
        5 => SearchScreen(client: widget.client, initialSection: 'series'),
        6 => GuideScreen(client: widget.client),
        8 => RecordingsScreen(),
        _ => DownloadsScreen(client: widget.client),
      };

  void _select(int i) {
    if (i != _index) HapticFeedback.selectionClick();
    setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    _visited.add(_index);
    final pages = [
      for (var i = 0; i < _pageCount; i++)
        _visited.contains(i) ? _pageFor(i) : const SizedBox.shrink(),
    ];
    return Scaffold(
      body: Stack(
        children: [
          Aurora(),
          _wideLayout(pages),
        ],
      ),
    );
  }

  Widget _wideLayout(List<Widget> pages) {
    return Row(
      children: [
        _Sidebar(index: _index, onSelect: _select),
        Expanded(child: IndexedStack(index: _index, children: pages)),
      ],
    );
  }
}

const double _railRefH = 800;
const double _railCollapsed = 76;
const double _railExpanded = 250;
const double _railItemH = 52;
const double _railGroupGap = 14;

const double _expandThreshold = 60;

class _Nav {
  final IconData icon;
  final String label;
  final int page;
  final bool trailingIsDownloads;
  const _Nav(this.icon, this.label, this.page, {this.trailingIsDownloads = false});
}

const List<_Nav?> _railRows = [
  _Nav(Icons.home_rounded, 'Home', 0),
  _Nav(Icons.search_rounded, 'Search', 1),
  _Nav(Icons.movie_rounded, 'Movies', 4),
  _Nav(Icons.video_library_rounded, 'Series', 5),
  _Nav(Icons.live_tv_rounded, 'Live TV', 6),
  _Nav(Icons.fiber_manual_record_rounded, 'Recordings', 8),
  null,
  _Nav(Icons.favorite_rounded, 'My List', 2),
  _Nav(Icons.download_rounded, 'Downloads', 9, trailingIsDownloads: true),
  null,
  _Nav(Icons.person_rounded, 'Profile', 3),
];

class _Sidebar extends StatefulWidget {
  final int index;
  final ValueChanged<int> onSelect;
  const _Sidebar({required this.index, required this.onSelect});
  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  bool _open = false;

  double get _h => MediaQuery.sizeOf(context).height;

  double get _collapsedW => (_h * _railCollapsed / _railRefH).clamp(44.0, 96.0).toDouble();
  double get _expandedW => (_h * _railExpanded / _railRefH).clamp(140.0, 320.0).toDouble();
  double get _itemH => (_h * _railItemH / _railRefH).clamp(36.0, 64.0).toDouble();

  double? _pillTop(int page) {
    double y = 0;
    for (final r in _railRows) {
      if (r == null) {
        y += _railGroupGap;
        continue;
      }
      if (r.page == page) return y;
      y += _itemH;
    }
    return null;
  }

  double get _contentHeight {
    double y = 0;
    for (final r in _railRows) {
      y += r == null ? _railGroupGap : _itemH;
    }
    return y;
  }

  @override
  Widget build(BuildContext context) {
    final w = _open ? _expandedW : _collapsedW;
    final pillTop = _pillTop(widget.index);

    return MouseRegion(
      onEnter: (_) => setState(() => _open = true),
      onExit: (_) => setState(() => _open = false),
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
            width: w,
            decoration: BoxDecoration(
              color: surface.withValues(alpha: isDark ? 0.44 : 0.74),
            ),
            foregroundDecoration: BoxDecoration(
              border: Border(right: BorderSide(color: line)),
            ),
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(context),
                  Expanded(
                    child: SingleChildScrollView(
                      child: SizedBox(
                        height: _contentHeight,
                        child: Stack(
                          children: [
                            if (pillTop != null)
                              AnimatedPositioned(
                                duration: const Duration(milliseconds: 340),
                                curve: Curves.easeOutCubic,
                                top: pillTop + 4,
                                left: 10,
                                right: 10,
                                height: _itemH - 8,
                                child: _pill(),
                              ),
                            Column(children: [for (final r in _railRows) _row(r)]),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pill() => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [accent, accentDark], begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.45), blurRadius: 20, spreadRadius: -2, offset: const Offset(0, 4))],
        ),
      );

  Widget _header(BuildContext context) => SizedBox(
        height: 74,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showExpanded = _open && constraints.maxWidth > _collapsedW + _expandThreshold;
            return Row(
              children: [
                SizedBox(width: _collapsedW, child: Center(child: DBMark(size: 40))),
                if (showExpanded)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text('DiabloBox',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: textHi, letterSpacing: -0.5)),
                          ),
                          IconButton(
                            tooltip: 'Refresh',
                            onPressed: () {
                              refreshContent();
                              ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(const SnackBar(content: Text('Refreshing content…'), duration: Duration(seconds: 2)));
                            },
                            icon: Icon(Icons.refresh_rounded, color: muted, size: 20),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      );

  Widget _row(_Nav? r) {
    if (r == null) {
      return SizedBox(
        height: _railGroupGap,
        child: Center(
          child: AnimatedOpacity(
            opacity: _open ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 22), child: Divider(height: 1, color: line)),
          ),
        ),
      );
    }
    final sel = r.page == widget.index;
    return _RailItem(
      nav: r,
      selected: sel,
      open: _open,
      collapsedW: _collapsedW,
      itemH: _itemH,
      onTap: () => widget.onSelect(r.page),
    );
  }
}

class _RailItem extends StatelessWidget {
  final _Nav nav;
  final bool selected;
  final bool open;
  final double collapsedW;
  final double itemH;
  final VoidCallback onTap;
  const _RailItem({
    required this.nav,
    required this.selected,
    required this.open,
    required this.collapsedW,
    required this.itemH,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    Widget? trailing;
    if (nav.trailingIsDownloads) {
      trailing = AnimatedBuilder(
        animation: Downloads.instance,
        builder: (_, __) {
          final active = Downloads.instance.items
              .where((d) => d.status == DlStatus.downloading || d.status == DlStatus.queued)
              .toList();
          if (active.isEmpty) return const SizedBox.shrink();
          final withSize = active.where((d) => d.total > 0).toList();
          final avg = withSize.isEmpty ? null : withSize.fold<double>(0, (s, d) => s + d.progress) / withSize.length;
          final onPill = selected;
          final c = onPill ? Colors.white : accent;
          return Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(value: avg, strokeWidth: 2, color: c)),
            const SizedBox(width: 6),
            Text('${active.length}', style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 12)),
          ]);
        },
      );
    }

    final fg = selected ? Colors.white : muted;
    return FocusableTap(
      onTap: onTap,
      builder: (context, active) => SizedBox(
        height: itemH,
        child: Stack(
          children: [
            if (active && !selected)
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                  child: DecoratedBox(decoration: BoxDecoration(color: surfaceHi.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(16))),
                ),
              ),
            LayoutBuilder(
              builder: (context, constraints) {
                final showLabel = constraints.maxWidth > collapsedW + _expandThreshold;
                return Row(
                  children: [
                    SizedBox(
                      width: collapsedW,
                      child: Center(child: Icon(nav.icon, size: 20, color: selected ? Colors.white : (active ? textHi : muted))),
                    ),
                    if (showLabel)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(nav.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontWeight: selected ? FontWeight.w800 : FontWeight.w600, fontSize: 14.5, color: fg)),
                              ),
                              if (trailing != null) ...[
                                const SizedBox(width: 4),
                                trailing,
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}