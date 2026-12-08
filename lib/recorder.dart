import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

enum RecStatus { scheduled, recording, completed, failed }

class RecordingItem {
  final String id;
  final String channelName;
  final String channelIcon;
  final String streamUrl;
  final String programTitle;
  final DateTime startAt;
  final DateTime endAt;
  final String fileName;
  RecStatus status;
  int received;
  String error;

  RecordingItem({
    required this.id,
    required this.channelName,
    required this.channelIcon,
    required this.streamUrl,
    required this.programTitle,
    required this.startAt,
    required this.endAt,
    required this.fileName,
    this.status = RecStatus.scheduled,
    this.received = 0,
    this.error = '',
  });

  Duration get plannedDuration => endAt.difference(startAt);
  double get progress {
    if (status != RecStatus.recording) return status == RecStatus.completed ? 1.0 : 0.0;
    final total = plannedDuration.inMilliseconds;
    if (total <= 0) return 0;
    final elapsed = DateTime.now().difference(startAt).inMilliseconds;
    return (elapsed / total).clamp(0.0, 1.0);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'channelName': channelName,
        'channelIcon': channelIcon,
        'streamUrl': streamUrl,
        'programTitle': programTitle,
        'startAt': startAt.toIso8601String(),
        'endAt': endAt.toIso8601String(),
        'fileName': fileName,
        'status': status.name,
        'received': received,
        'error': error,
      };

  factory RecordingItem.fromJson(Map<String, dynamic> j) => RecordingItem(
        id: j['id'],
        channelName: j['channelName'] ?? '',
        channelIcon: j['channelIcon'] ?? '',
        streamUrl: j['streamUrl'] ?? '',
        programTitle: j['programTitle'] ?? '',
        startAt: DateTime.parse(j['startAt']),
        endAt: DateTime.parse(j['endAt']),
        fileName: j['fileName'] ?? '',
        status: RecStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => RecStatus.completed),
        received: j['received'] ?? 0,
        error: j['error'] ?? '',
      );
}

class Recorder extends ChangeNotifier {
  Recorder._();
  static final Recorder instance = Recorder._();

  final List<RecordingItem> items = [];
  Directory? _dir;
  final Map<String, _Active> _active = {};
  Timer? _tickTimer;

  String? get folderPath => _dir == null ? null : '${_dir!.path}/Recordings';

  Future<void> load() async {
    Directory? base;
    try {
      base = await getDownloadsDirectory();
    } catch (_) {}
    base ??= await getApplicationDocumentsDirectory();
    _dir = Directory('${base.path}/DiabloBox/Recordings');
    if (!await _dir!.exists()) await _dir!.create(recursive: true);
    try {
      final index = File('${_dir!.parent.path}/recordings.json');
      if (await index.exists()) {
        final list = (jsonDecode(await index.readAsString()) as List)
            .map((e) => RecordingItem.fromJson((e as Map).cast<String, dynamic>()))
            .toList();
        for (final r in list) {
          final f = File(pathOf(r));
          if (r.status == RecStatus.recording) {
            r.status = RecStatus.failed;
            r.error = 'App was closed mid-recording';
            items.add(r);
          } else if (r.status == RecStatus.scheduled && r.startAt.isBefore(DateTime.now())) {
            r.status = RecStatus.failed;
            r.error = 'Missed start while app was closed';
            items.add(r);
          } else if (r.status == RecStatus.completed && await f.exists()) {
            items.add(r);
          } else if (r.status == RecStatus.failed && await f.exists()) {
            items.add(r);
          }
        }
      }
    } catch (_) {}
    _tickTimer ??= Timer.periodic(const Duration(seconds: 30), (_) => _tick());
    _pump();
    notifyListeners();
  }

  String pathOf(RecordingItem r) => '${_dir!.path}/${r.fileName}';

  static String _sanitize(String s) {
    var t = s.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length > 80) t = t.substring(0, 80).trim();
    return t.isEmpty ? 'channel' : t;
  }

  Future<void> _persist() async {
    if (_dir == null) return;
    try {
      await File('${_dir!.parent.path}/recordings.json').writeAsString(
          jsonEncode(items.map((r) => r.toJson()).toList()));
    } catch (_) {}
  }

  RecordingItem? find(String id) {
    for (final r in items) {
      if (r.id == id) return r;
    }
    return null;
  }

  bool isRecording(int channelStreamId) =>
      items.any((r) => r.id.endsWith(':$channelStreamId') && r.status == RecStatus.recording);

  RecordingItem? activeFor(int channelStreamId) {
    for (final r in items) {
      if (r.id.endsWith(':$channelStreamId') && r.status == RecStatus.recording) return r;
    }
    return null;
  }

  void startNow({
    required int channelStreamId,
    required String channelName,
    required String channelIcon,
    required String streamUrl,
    String programTitle = '',
    DateTime? programEnd,
    Duration fallbackDuration = const Duration(hours: 2),
  }) {
    final now = DateTime.now();
    final end = (programEnd != null && programEnd.isAfter(now))
        ? programEnd
        : now.add(fallbackDuration);
    final id = 'rec:${DateTime.now().millisecondsSinceEpoch}:$channelStreamId';
    final stamp = '${now.year}${_pad(now.month)}${_pad(now.day)}_${_pad(now.hour)}${_pad(now.minute)}';
    final fileName = '${_sanitize(channelName)}/${_sanitize(channelName)}_$stamp.ts';
    final r = RecordingItem(
      id: id,
      channelName: channelName,
      channelIcon: channelIcon,
      streamUrl: streamUrl,
      programTitle: programTitle,
      startAt: now,
      endAt: end,
      fileName: fileName,
      status: RecStatus.recording,
    );
    for (final existing in items.where((x) =>
        x.id.endsWith(':$channelStreamId') && x.status == RecStatus.recording).toList()) {
      _stopActive(existing, markCompleted: false);
    }
    items.insert(0, r);
    notifyListeners();
    _run(r);
  }

  void schedule({
    required int channelStreamId,
    required String channelName,
    required String channelIcon,
    required String streamUrl,
    required DateTime startAt,
    required DateTime endAt,
    String programTitle = '',
  }) {
    if (!endAt.isAfter(startAt)) return;
    final stamp =
        '${startAt.year}${_pad(startAt.month)}${_pad(startAt.day)}_${_pad(startAt.hour)}${_pad(startAt.minute)}';
    final fileName = '${_sanitize(channelName)}/${_sanitize(channelName)}_$stamp.ts';
    final id = 'rec:${DateTime.now().millisecondsSinceEpoch}:$channelStreamId';
    final r = RecordingItem(
      id: id,
      channelName: channelName,
      channelIcon: channelIcon,
      streamUrl: streamUrl,
      programTitle: programTitle,
      startAt: startAt,
      endAt: endAt,
      fileName: fileName,
      status: RecStatus.scheduled,
    );
    items.insert(0, r);
    notifyListeners();
    _persist();
    _pump();
  }

  void stop(String id) {
    final r = find(id);
    if (r == null) return;
    if (r.status == RecStatus.recording) {
      _stopActive(r, markCompleted: true);
    } else if (r.status == RecStatus.scheduled) {
      items.remove(r);
    }
    notifyListeners();
    _persist();
  }

  void _stopActive(RecordingItem r, {required bool markCompleted}) {
    final a = _active.remove(r.id);
    if (a != null) {
      a.stopped = true;
      a.completeMark = markCompleted;
    }
  }

  Future<void> delete(RecordingItem r) async {
    _active.remove(r.id);
    try {
      final f = File(pathOf(r));
      if (await f.exists()) await f.delete();
    } catch (_) {}
    items.remove(r);
    notifyListeners();
    await _persist();
  }

  void _pump() {
    final now = DateTime.now();
    for (final r in items) {
      if (r.status == RecStatus.scheduled && !r.startAt.isAfter(now)) {
        r.status = RecStatus.recording;
        notifyListeners();
        _run(r);
      }
    }
  }

  void _tick() {
    final now = DateTime.now();
    var changed = false;
    for (final r in items) {
      if (r.status == RecStatus.scheduled && !r.startAt.isAfter(now)) {
        r.status = RecStatus.recording;
        changed = true;
        _run(r);
      } else if (r.status == RecStatus.recording && _active.containsKey(r.id) && now.isAfter(r.endAt)) {
        _stopActive(r, markCompleted: true);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  Future<void> _run(RecordingItem r) async {
    if (_active.containsKey(r.id)) return;
    final client = http.Client();
    final active = _Active(client: client);
    _active[r.id] = active;
    IOSink? sink;
    final file = File(pathOf(r));
    try {
      await file.parent.create(recursive: true);
      final req = http.Request('GET', Uri.parse(r.streamUrl))
        ..headers['User-Agent'] = 'VLC/3.0.20 LibVLC/3.0.20';
      final resp = await client.send(req);
      if (resp.statusCode >= 400) {
        throw Exception('HTTP ${resp.statusCode} en la URL del stream');
      }
      sink = file.openWrite();
      await for (final chunk in resp.stream) {
        if (active.stopped) {
          await sink?.flush();
          await sink?.close();
          sink = null;
          r.status = active.completeMark ? RecStatus.completed : RecStatus.failed;
          await _persist();
          notifyListeners();
          return;
        }
        if (DateTime.now().isAfter(r.endAt)) {
          await sink?.flush();
          await sink?.close();
          sink = null;
          r.status = RecStatus.completed;
          await _persist();
          notifyListeners();
          return;
        }
        sink?.add(chunk);
        r.received += chunk.length;
      }
      await sink?.flush();
      await sink?.close();
      sink = null;
      r.status = RecStatus.completed;
      await _persist();
    } catch (e) {
      try {
        await sink?.flush();
        await sink?.close();
      } catch (_) {}
      r.status = RecStatus.failed;
      r.error = e.toString();
      debugPrint('[REC ERROR] ${r.channelName}: $e');
    } finally {
      _active.remove(r.id);
      client.close();
      notifyListeners();
    }
  }

  static String _pad(int n) => n.toString().padLeft(2, '0');

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }
}

class _Active {
  final http.Client client;
  bool stopped = false;
  bool completeMark = true;
  _Active({required this.client});
}