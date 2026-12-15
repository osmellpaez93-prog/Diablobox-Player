import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class OpenSubtitlesService {
  static final OpenSubtitlesService instance = OpenSubtitlesService._();
  OpenSubtitlesService._();

  // ⚠️ CONFIGURA ESTO CON TUS DATOS
  final String apiKey = 'nVpbfcQBqCeCy0k2gmOBHMmzy9Hc2oP3';
  final String username = 'mell93';
  final String password = '1234546.os';

  final String baseUrl = 'https://api.opensubtitles.com/api/v1';
  static const String _userAgent = 'DiabloBox/1.0 (info@raellstudio.es)';

  String? _token;

  static const Map<String, List<String>> _langVariants = {
    'es': ['es', 'spa', 'es-ES', 'es-MX', 'es-419'],
    'en': ['en', 'eng', 'en-US', 'en-GB'],
    'it': ['it', 'ita'],
    'pt': ['pt', 'por', 'pt-BR', 'pt-PT'],
    'fr': ['fr', 'fre', 'fra'],
    'de': ['de', 'ger', 'deu'],
  };

  String _s(dynamic v) => v is String ? v : (v == null ? '' : v.toString());
  int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : int.tryParse(_s(v)) ?? 0);
  bool _b(dynamic v) => v is bool ? v : _s(v).toLowerCase() == 'true';

  Map<String, String> _headers({String? token, bool json = false}) => {
        'Api-Key': apiKey,
        'User-Agent': _userAgent,
        'Accept': 'application/json',
        if (json) 'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  String _brief(String body) {
    try {
      final d = jsonDecode(body);
      if (d is Map) {
        final m = d['message'] ?? d['errors'] ?? d['error'];
        if (m != null) return _s(m);
      }
    } catch (_) {}
    return body.length > 200 ? body.substring(0, 200) : body;
  }

  void _checkConfig() {
    if (apiKey.isEmpty || apiKey.startsWith('TU_')) {
      throw Exception('Falta configurar la API key de OpenSubtitles');
    }
  }

  Future<void> _clearToken() async {
    _token = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('os_token');
  }

  Future<String> _getToken() async {
    if (_token != null) return _token!;
    _checkConfig();
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('os_token');
    if (cached != null && cached.isNotEmpty) {
      _token = cached;
      return _token!;
    }
    final response = await http.post(
      Uri.parse('$baseUrl/login'),
      headers: _headers(json: true),
      body: jsonEncode({'username': username, 'password': password}),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final token = _s(data['token']);
      if (token.isEmpty) throw Exception('Login: token vacío');
      _token = token;
      await prefs.setString('os_token', _token!);
      return _token!;
    }
    debugPrint('[OpenSub] login ${response.statusCode} ${_brief(response.body)}');
    throw Exception('Error login: ${response.statusCode} ${_brief(response.body)}');
  }

  Future<http.Response> _authed(Future<http.Response> Function(String token) send) async {
    var token = await _getToken();
    var r = await send(token);
    if (r.statusCode == 401 || r.statusCode == 403) {
      debugPrint('[OpenSub] ${r.statusCode} con token cacheado, renovando login…');
      await _clearToken();
      token = await _getToken();
      r = await send(token);
    }
    return r;
  }

  /// Limpia un título IPTV → nombre de serie/película para la API.
  /// Quita S/E, códigos de idioma, año y tags de calidad.
  static String cleanTitle(String raw) {
    var t = raw;
    // sufijo de episodio al final: S01E02 / 1x02
    t = t.replaceAll(RegExp(r'[\s\-_.]*[Ss]\d{1,2}\s*[\-_.]?\s*[Ee]\d{1,3}[\s\-_.]*$'), '');
    t = t.replaceAll(RegExp(r'[\s\-_.]*\d{1,2}\s*[xX]\s*\d{1,3}[\s\-_.]*$'), '');
    // códigos de idioma / calidad pegados con _ o -
    t = t.replaceAll(
        RegExp(r'[\s\-_]+(eng|esp|es|spa|it|ita|pt|por|fr|fre|de|ger|multi|dual|md|vo|vos|vose|sub|subs|hd|sd|fhd|uhd|4k)\b',
            caseSensitive: false), '');
    // año en cualquier posición: (2023), [2023], - 2023
    t = t.replaceAll(RegExp(r'\s*[\(\[]\s*(19|20)\d{2}\s*[\)\]]\s*'), ' ');
    t = t.replaceAll(RegExp(r'\s*[-–—]\s*(19|20)\d{2}\b'), ' ');
    // tags de release
    t = t.replaceAll(
        RegExp(r'\b(720p|1080p|2160p|4K|HDR|WEB-?DL|WEBRip|BluRay|BRRip|DVDRip|HDRip|PROPER|REPACK)\b',
            caseSensitive: false), '');
    // separadores raros (punto medio, pipes, bullets, daggers, etc.)
    t = t.replaceAll(RegExp(r'[·|•†‡·]'), ' ');
    // separadores sobrantes
    t = t.replaceAll(RegExp(r'[_\-\s]{2,}'), ' ').trim();
    t = t.replaceAll(RegExp(r'[\s\-_]+$'), '').trim();
    return t.isEmpty ? raw.trim() : t;
  }

  /// Resuelve título → parent_feature_id vía /features (búsqueda exacta).
  Future<String?> _resolveFeature({
    required String title,
    int? year,
    bool isEpisode = false,
  }) async {
    final type = isEpisode ? 'series' : 'movie';
    final params = <String, String>{'query': title, 'type': type};
    if (year != null) params['year'] = year.toString();
    final uri = Uri.parse('$baseUrl/features').replace(queryParameters: params);
    try {
      final response = await _authed((t) => http.get(uri, headers: _headers(token: t)));
      debugPrint('[OpenSub] features → ${response.statusCode}');
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      final list = (data['data'] as List?) ?? const [];
      debugPrint('[OpenSub] features matches: ${list.length}');
      if (list.isEmpty) return null;
      final first = list.first;
      if (first is! Map) return null;
      final attrs = first['attributes'];
      if (attrs is! Map) return null;
      final pid = _s(attrs['parent_feature_id']);
      return pid.isNotEmpty ? pid : _s(first['id']);
    } catch (e) {
      debugPrint('[OpenSub] resolveFeature error: $e');
      return null;
    }
  }

  Future<List<SubtitleResult>> _runSearch(Map<String, String> params) async {
    final uri = Uri.parse('$baseUrl/subtitles').replace(queryParameters: params);
    debugPrint('[OpenSub] GET $uri');
    final response = await _authed((t) => http.get(uri, headers: _headers(token: t)));
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final List results = data['data'] ?? [];
      debugPrint('[OpenSub] resultados: ${results.length}');
      return results
          .whereType<Map<String, dynamic>>()
          .map((e) => SubtitleResult.fromJson(e, _s, _i, _b))
          .toList();
    }
    debugPrint('[OpenSub] search ${response.statusCode} ${_brief(response.body)}');
    return [];
  }

  /// Búsqueda en cascada: feature_id → imdb → título limpio.
  Future<List<SubtitleResult>> search({
    required String query,
    required String language,
    int? season,
    int? episode,
    int? year,
    bool isEpisode = false,
    String? imdbId,
  }) async {
    final clean = cleanTitle(query);
    final langCodes = _langVariants[language] ?? [language];

    final base = <String, String>{
      'languages': langCodes.join(','),
      'order_by': 'download_count',
      'order_direction': 'desc',
      'limit': '40',
    };
    if (isEpisode) {
      base['feature_type'] = 'episode';
      if (season != null) base['season_number'] = season.toString();
      if (episode != null) base['episode_number'] = episode.toString();
    }

    final featureId = await _resolveFeature(title: clean, year: year, isEpisode: isEpisode);

    if (featureId != null && featureId.isNotEmpty) {
      final r = await _runSearch({...base, 'parent_feature_id': featureId});
      if (r.isNotEmpty) return r;
    }
    if (imdbId != null && imdbId.isNotEmpty) {
      final r = await _runSearch({...base, 'imdb_id': imdbId});
      if (r.isNotEmpty) return r;
    }
    final p = {...base, 'query': clean};
    if (year != null) p['year'] = year.toString();
    return _runSearch(p);
  }

  Future<String> downloadSubtitle(String fileId, String subId, String fileName) async {
    final body = jsonEncode({'file_id': int.tryParse(fileId) ?? fileId});
    final response = await _authed((t) => http.post(
          Uri.parse('$baseUrl/download'),
          headers: _headers(token: t, json: true),
          body: body,
        ));
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final String downloadLink =
          _s(data['link'] ?? (data['data'] is Map ? data['data']['link'] : null));
      if (downloadLink.isEmpty) throw Exception('Download: link vacío');
      final dir = await getApplicationDocumentsDirectory();
      final subDir = Directory('${dir.path}/DiabloBox/Subtitles');
      if (!await subDir.exists()) await subDir.create(recursive: true);
      final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
      final filePath = '${subDir.path}/$safeName.srt';
      final fileResponse =
          await http.get(Uri.parse(downloadLink), headers: {'User-Agent': _userAgent});
      if (fileResponse.statusCode == 200) {
        await File(filePath).writeAsBytes(fileResponse.bodyBytes);
        return filePath;
      }
      debugPrint('[OpenSub] download-file ${fileResponse.statusCode}');
      throw Exception('Download failed: ${fileResponse.statusCode}');
    }
    debugPrint('[OpenSub] download ${response.statusCode} ${_brief(response.body)}');
    throw Exception('Error descarga: ${response.statusCode} ${_brief(response.body)}');
  }
}

class SubtitleResult {
  final String id;
  final String fileName;
  final String language;
  final int downloadCount;
  final bool machineTranslated;
  final String fileId;

  SubtitleResult({
    required this.id,
    required this.fileName,
    required this.language,
    required this.downloadCount,
    required this.machineTranslated,
    required this.fileId,
  });

  factory SubtitleResult.fromJson(
    Map<String, dynamic> json,
    String Function(dynamic) s,
    int Function(dynamic) i,
    bool Function(dynamic) b,
  ) {
    final attrs = json['attributes'] is Map<String, dynamic>
        ? json['attributes'] as Map<String, dynamic>
        : <String, dynamic>{};
    final fd = attrs['feature_details'] is Map<String, dynamic>
        ? attrs['feature_details'] as Map<String, dynamic>
        : <String, dynamic>{};
    final files = attrs['files'] is List ? attrs['files'] as List : const [];
    final firstFile = files.isNotEmpty && files.first is Map<String, dynamic>
        ? files.first as Map<String, dynamic>
        : <String, dynamic>{};
    final title = s(fd['title']).isNotEmpty ? s(fd['title']) : s(attrs['movie_name']);
    final season = fd['season_number'];
    final episode = fd['episode_number'];
    final sePart = (season != null && episode != null) ? ' S${i(season)}E${i(episode)}' : '';
    final year = s(fd['year']).isNotEmpty ? s(fd['year']) : s(attrs['movie_year']);
    final display = title.isNotEmpty
        ? '$title$sePart${year.isNotEmpty ? ' ($year)' : ''}'
        : s(firstFile['file_name']);
    return SubtitleResult(
      id: s(json['id']),
      fileName: display.isNotEmpty ? display : 'Subtitle',
      language: s(attrs['language']),
      downloadCount: i(attrs['download_count']),
      machineTranslated: b(attrs['machine_translated']),
      fileId: s(firstFile['file_id']),
    );
  }
}