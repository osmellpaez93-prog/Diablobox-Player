import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../playback.dart';
import '../recorder.dart';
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
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 6, 20, 10),
              child: Text('Recordings', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
                children: [
                  if (active.isNotEmpty) _section('Recording now', active, showStop: true),
                  if (scheduled.isNotEmpty) _section('Scheduled', scheduled, showCancel: true),
                  if (completed.isNotEmpty) _section('Completed', completed, showPlay: true, showDelete: true),
                  if (failed.isNotEmpty) _section('Failed', failed, showDelete: true),
                  if (items.isEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(40),
                        child: Text('No recordings yet.\nUse the REC button in Live TV to start one.',
                            textAlign: TextAlign.center, style: TextStyle(color: subtle, fontSize: 13)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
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
                      valueColor: AlwaysStoppedAnimation(Colors.redAccent),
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
            _actionBtn(Icons.stop_rounded, Colors.redAccent, 'Stop', () => Recorder.instance.stop(r.id)),
          if (showCancel)
            _actionBtn(Icons.cancel_rounded, muted, 'Cancel', () {
              Recorder.instance.items.remove(r);
              Recorder.instance.notifyListeners();
            }),
          if (showPlay)
            _actionBtn(Icons.play_arrow_rounded, accent, 'Play', () {
              final path = Recorder.instance.pathOf(r);
              PlaybackController.instance.open([
                PlayerItem(path, '${r.channelName} · ${r.programTitle}', poster: r.channelIcon),
              ], 0);
            }),
          if (showDelete)
            _actionBtn(Icons.delete_rounded, subtle, 'Delete', () => Recorder.instance.delete(r)),
        ],
      ),
    );
  }

  Widget _actionBtn(IconData icon, Color color, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(9),
            border: Border.all(color: color.withValues(alpha: 0.5))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800)),
        ]),
      ),
    );
  }

  String _fmt(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
  }
}