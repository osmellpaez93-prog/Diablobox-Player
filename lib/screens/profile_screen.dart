import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../downloads.dart';
import '../home_config.dart';
import '../library.dart';
import '../models.dart';
import '../refresh.dart';
import '../store.dart';
import '../theme.dart';
import '../updater.dart';
import '../widgets.dart';
import '../xtream.dart';
import 'customize_home_screen.dart';
import 'downloads_screen.dart';
import 'login_screen.dart';
import 'gamepad_test.dart';

class ProfileScreen extends StatefulWidget {
  final XtreamClient client;
  final VoidCallback onLogout;
  final void Function(XtreamCredentials) onSwitch;
  const ProfileScreen({super.key, required this.client, required this.onLogout, required this.onSwitch});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Map<String, dynamic>? _info;
  List<XtreamCredentials> _profiles = [];

  @override
  void initState() {
    super.initState();
    widget.client.authenticate().then((i) {
      if (mounted) setState(() => _info = i);
    }).catchError((_) {});
    Store.savedProfiles().then((p) => mounted ? setState(() => _profiles = p) : null);
  }

  bool _isActive(XtreamCredentials p) =>
      p.baseUrl == widget.client.creds.baseUrl && p.username == widget.client.creds.username;

  Future<void> _addProfile() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => LoginScreen(onLogin: (c) {
        Navigator.of(context).pop();
        widget.onSwitch(c);
      }),
    ));
    final p = await Store.savedProfiles();
    if (mounted) setState(() => _profiles = p);
  }

  void _switch(XtreamCredentials p) {
    if (_isActive(p)) return;
    HapticFeedback.selectionClick();
    widget.onSwitch(p);
  }

  Future<void> _delete(XtreamCredentials p) async {
    final left = await Store.removeProfile(p);
    if (mounted) setState(() => _profiles = left);
  }

  Future<void> _clearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: surface,
        title: const Text('Clear watch history?'),
        content: const Text('This removes Continue watching and Recently watched. Your favourites and downloads are kept.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: muted))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: bg),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      Library.instance.clearHistory();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Watch history cleared'), duration: Duration(seconds: 2)));
    }
  }

  bool _checkingUpdate = false;

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final info = await Updater.instance.check();
    if (!mounted) return;
    setState(() => _checkingUpdate = false);

    if (info == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text("You're on the latest (${Updater.instance.currentLabel})."),
            duration: const Duration(seconds: 2)));
      return;
    }

    final canAndroid = Updater.instance.canSelfInstall;
    final canWin = Updater.instance.canSelfInstallWindows && info.windowsZipUrl != null;
    final msg = canAndroid
        ? 'A new Android build is ready to install.'
        : canWin
            ? 'Se descargará, instalará y relanzará automáticamente.'
            : 'This opens the release page to download the new build.';

    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: surface,
        title: Row(children: [
          Icon(Icons.system_update_rounded, color: accent),
          const SizedBox(width: 10),
          const Text('Update available'),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(info.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            if (info.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(info.notes, style: TextStyle(color: muted, fontSize: 13)),
            ],
            const SizedBox(height: 10),
            Text(msg, style: TextStyle(color: subtle, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Later', style: TextStyle(color: muted))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: bg),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Get update'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;

    if (canAndroid) {
      await _androidUpdate(info);
    } else if (canWin) {
      // Descarga, pisa los archivos y relanza solo (la app se cierra).
      await Updater.instance.installWindows(info);
    } else {
      await Updater.instance.openReleasePage(info);
    }
  }

  Future<void> _androidUpdate(UpdateInfo info) async {
    double progress = 0;
    String? error;
    bool done = false;
    StateSetter? setDialog;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          setDialog = set;
          return AlertDialog(
            backgroundColor: surface,
            title: const Text('Downloading update'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error == null && !done) ...[
                  LinearProgressIndicator(value: progress == 0 ? null : progress, color: accent),
                  const SizedBox(height: 12),
                  Text('${(progress * 100).round()}%', style: TextStyle(color: muted)),
                ] else if (done) ...[
                  Icon(Icons.check_circle_rounded, color: accent, size: 40),
                  const SizedBox(height: 10),
                  const Text('Installer launched. Follow the system prompts.'),
                ] else ...[
                  const Icon(Icons.error_outline_rounded, color: Color(0xFFFF7A9A), size: 36),
                  const SizedBox(height: 10),
                  Text(error!, style: const TextStyle(color: Color(0xFFFFB4B4), fontSize: 13)),
                ],
              ],
            ),
            actions: [
              if (done || error != null)
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            ],
          );
        },
      ),
    );
    try {
      await Updater.instance.downloadAndInstall(info, onProgress: (p) {
        setDialog?.call(() => progress = p);
      });
      setDialog?.call(() => done = true);
    } catch (e) {
      setDialog?.call(() => error = '$e');
    }
  }

  String _expiry() {
    final e = _info?['exp_date'];
    if (e == null || '$e' == 'null') return 'Unlimited';
    final secs = int.tryParse('$e');
    if (secs == null) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
    return '${d.day}/${d.month}/${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.client.creds;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
      children: [
        const SizedBox(height: 8),
        Center(
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle, boxShadow: glow(accent)),
            child: const Icon(Icons.person_rounded, size: 46, color: Colors.white),
          ),
        ),
        const SizedBox(height: 14),
        Center(child: Text(c.username, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
        Center(
          child: Text(c.baseUrl.replaceFirst(RegExp(r'^https?://'), ''), style: TextStyle(color: subtle)),
        ),
        const SizedBox(height: 24),
        Glass(
          radius: 20,
          padding: const EdgeInsets.all(6),
          child: Column(
            children: [
              _row(Icons.workspace_premium_rounded, 'Status', '${_info?['status'] ?? '—'}'),
              _divider(),
              _row(Icons.event_rounded, 'Expires', _expiry()),
              _divider(),
              _row(Icons.devices_rounded, 'Connections',
                  _info == null ? '—' : '${_info!['active_cons'] ?? 0} / ${_info!['max_connections'] ?? 1}'),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Row(
            children: [
              const Text('Profiles', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              const Spacer(),
              FocusableTap(
                radius: 10,
                onTap: _addProfile,
                builder: (context, active) => Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.add_rounded, size: 18, color: accent),
                  const SizedBox(width: 4),
                  Text('Add', style: TextStyle(color: accent, fontWeight: FontWeight.w700, fontSize: 13)),
                ]),
              ),
            ],
          ),
        ),
        Glass(
          radius: 20,
          padding: const EdgeInsets.all(6),
          child: Column(
            children: [
              for (var i = 0; i < _profiles.length; i++) ...[
                if (i > 0) _divider(),
                _profileRow(_profiles[i]),
              ],
              if (_profiles.isEmpty) _profileRow(widget.client.creds),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text('Appearance', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
        const _ThemeSelector(),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 12),
          child: Text('ACCENT COLOUR', style: kSection()),
        ),
        const _AccentPicker(),
        const SizedBox(height: 24),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text('Home', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
        FocusableTap(
          radius: 18,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => CustomizeHomeScreen(client: widget.client))),
          builder: (context, active) => Glass(
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: Row(children: [
              Icon(Icons.dashboard_customize_rounded, color: accent, size: 20),
              const SizedBox(width: 14),
              const Expanded(child: Text('Customize Home', style: TextStyle(fontWeight: FontWeight.w700))),
              AnimatedBuilder(
                animation: HomeConfig.instance,
                builder: (_, __) => Text(
                  HomeConfig.instance.isCustom ? '${HomeConfig.instance.shelves.length} shelves' : 'Default',
                  style: TextStyle(color: subtle, fontSize: 13),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, color: subtle),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        FocusableTap(
          radius: 18,
          onTap: () =>
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => DownloadsScreen(client: widget.client))),
          builder: (context, active) => Glass(
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: Row(children: [
              Icon(Icons.download_rounded, color: accent, size: 20),
              const SizedBox(width: 14),
              const Expanded(child: Text('Downloads', style: TextStyle(fontWeight: FontWeight.w700))),
              AnimatedBuilder(
                animation: Downloads.instance,
                builder: (_, __) {
                  final n = Downloads.instance.completedCount;
                  return Text(n == 0 ? 'Offline' : '$n offline', style: TextStyle(color: subtle, fontSize: 13));
                },
              ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        FocusableTap(
          radius: 18,
          onTap: () {
            refreshContent();
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(const SnackBar(content: Text('Refreshing content…'), duration: Duration(seconds: 2)));
          },
          builder: (context, active) => Glass(
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: Row(children: [
              Icon(Icons.refresh_rounded, color: accent, size: 20),
              const SizedBox(width: 14),
              const Expanded(child: Text('Refresh content', style: TextStyle(fontWeight: FontWeight.w700))),
              Text('Reload catalog', style: TextStyle(color: subtle, fontSize: 13)),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        FocusableTap(
          radius: 18,
          onTap: _checkForUpdates,
          builder: (context, active) => Glass(
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: Row(children: [
              Icon(Icons.system_update_rounded, color: accent, size: 20),
              const SizedBox(width: 14),
              const Expanded(child: Text('Check for updates', style: TextStyle(fontWeight: FontWeight.w700))),
              if (_checkingUpdate)
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: accent))
              else
                Text(Updater.instance.currentLabel, style: TextStyle(color: subtle, fontSize: 13)),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        FocusableTap(
          radius: 18,
          onTap: _clearHistory,
          builder: (context, active) => Glass(
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: Row(children: [
              Icon(Icons.history_rounded, color: accent, size: 20),
              const SizedBox(width: 14),
              const Expanded(child: Text('Clear watch history', style: TextStyle(fontWeight: FontWeight.w700))),
              Text('Continue & Recent', style: TextStyle(color: subtle, fontSize: 13)),
            ]),
          ),
        ),
        if (kDebugMode) ...[
          const SizedBox(height: 10),
          FocusableTap(
            radius: 18,
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const GamepadTestScreen())),
            builder: (context, active) => Glass(
              radius: 18,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
              child: Row(children: [
                Icon(Icons.gamepad_rounded, color: accent, size: 20),
                const SizedBox(width: 14),
                const Expanded(child: Text('Gamepad Test (debug)', style: TextStyle(fontWeight: FontWeight.w700))),
                Icon(Icons.chevron_right_rounded, color: subtle),
              ]),
            ),
          ),
        ],
        const SizedBox(height: 28),
        FocusableTap(
          radius: 16,
          onTap: widget.onLogout,
          builder: (context, active) => Container(
            padding: const EdgeInsets.symmetric(vertical: 16),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0x1AFF5277),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: active ? accent : const Color(0x33FF5277), width: active ? 2 : 1),
            ),
            child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.logout_rounded, color: Color(0xFFFF7A9A), size: 20),
              SizedBox(width: 8),
              Text('Sign out', style: TextStyle(color: Color(0xFFFF7A9A), fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _row(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Row(children: [
          Icon(icon, color: accent, size: 20),
          const SizedBox(width: 14),
          Text(label, style: TextStyle(color: muted)),
          const Spacer(),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
      );
  Widget _divider() => Divider(height: 1, color: line, indent: 12, endIndent: 12);

  Widget _profileRow(XtreamCredentials p) {
    final active = _isActive(p);
    final host = p.baseUrl.replaceFirst(RegExp(r'^https?://'), '');
    return FocusableTap(
      radius: 12,
      onTap: () => _switch(p),
      builder: (context, focused) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? accent : surfaceHi,
                shape: BoxShape.circle,
              ),
              child: Text(
                p.username.isNotEmpty ? p.username[0].toUpperCase() : '?',
                style: TextStyle(fontWeight: FontWeight.w800, color: active ? Colors.white : muted),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.username, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(host, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: subtle, fontSize: 12)),
                ],
              ),
            ),
            if (active)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(color: accent.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(8)),
                child: Text('Active', style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w700)),
              )
            else ...[
              Icon(Icons.swap_horiz_rounded, color: muted, size: 20),
              const SizedBox(width: 4),
              IconButton(
                onPressed: () => _delete(p),
                icon: Icon(Icons.delete_outline_rounded, color: subtle, size: 20),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Dark / Light / System segmented selector wired to ThemeController.
class _ThemeSelector extends StatelessWidget {
  const _ThemeSelector();

  static const _opts = [
    (mode: ThemeMode.dark, icon: Icons.dark_mode_rounded, label: 'Dark'),
    (mode: ThemeMode.light, icon: Icons.light_mode_rounded, label: 'Light'),
    (mode: ThemeMode.system, icon: Icons.brightness_auto_rounded, label: 'System'),
  ];

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance.mode,
      builder: (context, current, _) {
        return Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(color: surfaceHi.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(18)),
          child: Row(
            children: [
              for (final o in _opts)
                Expanded(
                  child: FocusableTap(
                    radius: 14,
                    onTap: () => ThemeController.instance.set(o.mode),
                    builder: (context, active) => AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: current == o.mode ? accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: active && current != o.mode ? accent : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: Column(
                        children: [
                          Icon(o.icon, size: 20, color: current == o.mode ? Colors.white : muted),
                          const SizedBox(height: 5),
                          Text(o.label,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: current == o.mode ? Colors.white : muted)),
                        ],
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

/// Accent-colour picker: preset swatches + a custom RGB picker (no external deps).
class _AccentPicker extends StatelessWidget {
  const _AccentPicker();

  Future<void> _pickCustom(BuildContext context, Color initial) async {
    int r = initial.red;
    int g = initial.green;
    int b = initial.blue;
    Color current = initial;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: surface,
          title: const Text('Custom accent'),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  height: 80,
                  decoration: BoxDecoration(
                    color: current,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: line),
                  ),
                  margin: const EdgeInsets.only(bottom: 16),
                ),
                _slider('Red', r, 255, (v) {
                  r = v;
                  current = Color.fromARGB(255, r, g, b);
                  setLocal(() {});
                }),
                _slider('Green', g, 255, (v) {
                  g = v;
                  current = Color.fromARGB(255, r, g, b);
                  setLocal(() {});
                }),
                _slider('Blue', b, 255, (v) {
                  b = v;
                  current = Color.fromARGB(255, r, g, b);
                  setLocal(() {});
                }),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: muted))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: current, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) ThemeController.instance.setAccent(current);
  }

  Widget _slider(String label, int value, int max, ValueChanged<int> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 60, child: Text(label, style: TextStyle(color: muted, fontSize: 13))),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 4,
                thumbColor: accent,
                activeTrackColor: accent,
                inactiveTrackColor: surfaceHi,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              ),
              child: Slider(
                value: value.toDouble(),
                min: 0,
                max: max.toDouble(),
                divisions: 255,
                onChanged: (v) => onChanged(v.round()),
              ),
            ),
          ),
          SizedBox(width: 36, child: Text('$value', textAlign: TextAlign.end, style: TextStyle(color: muted, fontSize: 12))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color>(
      valueListenable: ThemeController.instance.accent,
      builder: (context, current, _) {
        final cur = current.toARGB32();
        final isCustom = !accentPresets.any((c) => c.toARGB32() == cur);
        return Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final c in accentPresets)
              _swatch(color: c, selected: c.toARGB32() == cur, onTap: () => ThemeController.instance.setAccent(c)),
            FocusableTap(
              radius: 20,
              onTap: () => _pickCustom(context, current),
              builder: (context, active) => Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const SweepGradient(colors: [
                    Color(0xFFFF0000), Color(0xFFFFFF00), Color(0xFF00FF00),
                    Color(0xFF00FFFF), Color(0xFF0000FF), Color(0xFFFF00FF), Color(0xFFFF0000),
                  ]),
                  border: Border.all(color: isCustom ? Colors.white : (active ? accent : Colors.transparent), width: active || isCustom ? 3 : 2),
                ),
                child: Icon(isCustom ? Icons.check_rounded : Icons.colorize_rounded, color: Colors.white, size: 18),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _swatch({required Color color, required bool selected, required VoidCallback onTap}) {
    return FocusableTap(
      radius: 20,
      onTap: onTap,
      builder: (context, active) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: selected ? Colors.white : (active ? accent : Colors.transparent), width: selected ? 3 : 2),
          boxShadow: selected ? [BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 12, offset: const Offset(0, 4))] : null,
        ),
        child: selected ? const Icon(Icons.check_rounded, color: Colors.white, size: 18) : null,
      ),
    );
  }
}