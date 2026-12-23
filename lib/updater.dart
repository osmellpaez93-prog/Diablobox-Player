import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

const int kBuildNumber = int.fromEnvironment('APP_BUILD', defaultValue: 0);

class UpdateInfo {
  final int build;
  final String name;
  final String notes;
  final String? apkUrl;
  final String? windowsZipUrl;
  final String releaseUrl;
  UpdateInfo({
    required this.build,
    required this.name,
    required this.notes,
    required this.apkUrl,
    required this.windowsZipUrl,
    required this.releaseUrl,
  });
}

class Updater {
  Updater._();
  static final Updater instance = Updater._();

  static const _releaseApi =
      'https://api.github.com/repos/osmellpaez93-prog/Diablobox-Player/releases/latest';

  String get currentLabel => kBuildNumber == 0 ? 'dev build' : 'Build $kBuildNumber';
  bool get canSelfInstall => !kIsWeb && Platform.isAndroid;
  bool get canSelfInstallWindows => !kIsWeb && Platform.isWindows;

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
      String? winZip;
      for (final a in (j['assets'] as List? ?? const [])) {
        final n = (a['name'] ?? '').toString().toLowerCase();
        final url = (a['browser_download_url'] ?? '').toString();
        if (n == 'diablobox-android.apk' || (apk == null && n.endsWith('.apk'))) apk = url;
        if (n == 'diablobox-windows.zip' || (winZip == null && n.endsWith('.zip'))) winZip = url;
      }
      return UpdateInfo(
        build: latest,
        name: name.isEmpty ? 'Build $latest' : name,
        notes: body.replaceFirst(RegExp(r'build:\s*\d+\s*'), '').trim(),
        apkUrl: apk,
        windowsZipUrl: winZip,
        releaseUrl: (j['html_url'] ??
                'https://github.com/osmellpaez93-prog/Diablobox-Player/releases/latest')
            .toString(),
      );
    } catch (_) {
      return null;
    }
  }

  int? _parseBuild(String s) {
    if (s.isEmpty) return null;
    final m = RegExp(r'build[:\s]+(\d+)', caseSensitive: false).firstMatch(s) ??
        RegExp(r'Build\s+(\d+)').firstMatch(s) ??
        RegExp(r'\+(\d+)').firstMatch(s) ??
        RegExp(r'[-_](\d+)$').firstMatch(s);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Android: descarga el APK y lanza el instalador vía FileProvider
  /// (content://), lo único aceptado desde Android 7+. Si el sistema lo
  /// bloquea, abre la página del release como fallback.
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
    final res = await OpenFilex.open(file.path);
    if (res.type != ResultType.done) {
      await openReleasePage(info);
    }
  }

  /// Windows: lanza un script autónomo que espera a que la app cierre,
  /// descarga el ZIP, pisa los archivos y relanza el exe. Luego la app sale.
  Future<void> installWindows(UpdateInfo info) async {
    if (info.windowsZipUrl == null) throw Exception('No Windows build available.');
    final exe = Platform.resolvedExecutable;
    final dir = File(exe).parent.path;
    final tmp = Directory.systemTemp.path;
    final zip = '$tmp\\diablobox-update-${info.build}.zip';
    final stage = '$tmp\\diablobox-update-${info.build}';
    final script = '''
\$ErrorActionPreference = 'Stop'
Wait-Process -Id $pid -ErrorAction SilentlyContinue
Invoke-WebRequest -Uri '${info.windowsZipUrl}' -OutFile '$zip'
if (Test-Path '$stage') { Remove-Item '$stage' -Recurse -Force }
Expand-Archive -Path '$zip' -DestinationPath '$stage' -Force
Copy-Item -Path (Join-Path '$stage' '*') -Destination '$dir' -Recurse -Force
Start-Process -FilePath '$exe'
''';
    await Process.start(
      'powershell.exe',
      ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }

  Future<void> openReleasePage(UpdateInfo info) =>
      launchUrl(Uri.parse(info.releaseUrl), mode: LaunchMode.externalApplication);
}