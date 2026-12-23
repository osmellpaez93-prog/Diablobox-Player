import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

const int kBuildNumber = int.fromEnvironment('APP_BUILD', defaultValue: 0);

class UpdateInfo {
  final int build;
  final String name;
  final String notes;
  final String? apkUrl;
  final String releaseUrl;
  UpdateInfo({required this.build, required this.name, required this.notes, required this.apkUrl, required this.releaseUrl});
}

class Updater {
  Updater._();
  static final Updater instance = Updater._();

  static const _releaseApi =
      'https://api.github.com/repos/osmellpaez93-prog/Diablobox-Player/releases/latest';

  String get currentLabel => kBuildNumber == 0 ? 'dev build' : 'Build $kBuildNumber';
  bool get canSelfInstall => !kIsWeb && Platform.isAndroid;

  /// Build instalado: dart-define si existe; si no, el buildNumber del paquete
  /// (así los builds locales también comparan bien sin CI).
  Future<int> _currentBuild() async {
    if (kBuildNumber > 0) return kBuildNumber;
    try {
      final info = await PackageInfo.fromPlatform();
      return int.tryParse(info.buildNumber) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<UpdateInfo?> check() async {
    try {
      final res = await http.get(
        Uri.parse(_releaseApi),
        headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'DiabloBox'},
      ).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final name = (j['name'] ?? '').toString();
      final body = (j['body'] ?? '').toString();
      final tag = (j['tag_name'] ?? '').toString();
      final latest = _parseBuild(body) ?? _parseBuild(name) ?? _parseBuild(tag);
      final current = await _currentBuild();
      if (latest == null || latest <= current) return null;

      String? apk;
      for (final a in (j['assets'] as List? ?? const [])) {
        final n = (a['name'] ?? '').toString().toLowerCase();
        if (n == 'diablobox-android.apk') { apk = a['browser_download_url']; break; }
        if (apk == null && n.endsWith('.apk')) apk = a['browser_download_url'];
      }
      return UpdateInfo(
        build: latest,
        name: name.isEmpty ? 'Build $latest' : name,
        notes: body.replaceFirst(RegExp(r'build:\s*\d+\s*'), '').trim(),
        apkUrl: apk,
        releaseUrl: (j['html_url'] ??
                'https://github.com/osmellpaez93-prog/Diablobox-Player/releases/latest')
            .toString(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Acepta: "build: 114", "Build 114", "v1.1.36+114", "…-114"/"…_114".
  int? _parseBuild(String s) {
    if (s.isEmpty) return null;
    final m = RegExp(r'build[:\s]+(\d+)', caseSensitive: false).firstMatch(s) ??
        RegExp(r'Build\s+(\d+)').firstMatch(s) ??
        RegExp(r'\+(\d+)').firstMatch(s) ??
        RegExp(r'[-_](\d+)$').firstMatch(s);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  Future<void> downloadAndInstall(UpdateInfo info, {void Function(double)? onProgress}) async {
    if (info.apkUrl == null) throw Exception('No Android build available.');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/diablobox-update-${info.build}.apk');
    final client = http.Client();
    try {
      final resp = await client.send(http.Request('GET', Uri.parse(info.apkUrl!)));
      if (resp.statusCode >= 400) throw Exception('HTTP ${resp.statusCode}');
      final total = resp.contentLength ?? 0;
      var received = 0;
      final sink = file.openWrite();
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress?.call(received / total);
      }
      await sink.flush();
      await sink.close();
    } finally {
      client.close();
    }
    final uri = Uri.file(file.path);
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched) {
      throw Exception('No se pudo abrir el instalador. Instálalo manualmente: ${file.path}');
    }
  }

  Future<void> openReleasePage(UpdateInfo info) =>
      launchUrl(Uri.parse(info.releaseUrl), mode: LaunchMode.externalApplication);
}