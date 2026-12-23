  /// Android: descarga el APK y lanza el instalador vía FileProvider
  /// (content://), que es lo único aceptado desde Android 7+.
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
      // Si el sistema bloquea el instalador, fallback a la página del release.
      await openReleasePage(info);
    }
  }