import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class OpenSubtitlesService {
  static final OpenSubtitlesService instance = OpenSubtitlesService._();
  OpenSubtitlesService._();

  final String username = 'mell93';
  final String password = '123456.os';

  // ⚠️ PEGA AQUÍ TUS 5 API KEYS (plan free = 5 descargas/24h cada una)
  final List<String> apiKeys = [
    'nVpbfcQBqCeCy0k2gmOBHMmzy9Hc2oP3', // key 1 (la que ya tienes)
    's0jGvUZvOG2w1phVTda420PPV4dalo9Q',
    'TU_API_KEY_3',
    'TU_API_KEY_4',
    'TU_API_KEY_5',
  ];

  static const int _quotaPerKey = 5; // plan Free
  final String baseUrl = 'https://api.opensubtitles.com/api/v1';
  static const String _userAgent = 'DiabloBox/1.0 (info@raellstudio.es)';

  // Single-flight de login: solo 1 login en vuelo a la vez
  Future<String>? _loginFuture;
  String? _token;
  DateTime? _tokenDate;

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

  // ─────────── CUOTAS POR KEY (persistidas) ───────────
  // Formato guardado: { "YYYY-MM-DD": { "keyHash": count, ... } }
  Future<Map<String, Map<String, int>>> _loadQuotas() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('os_quotas');
    if (raw == null) return {};
    try {
      final d = jsonDecode(raw) as Map<String, dynamic>;
      return d.map((k, v) => MapEntry(
          k, (v as Map).map((kk, vv) => MapEntry(kk.toString(), vv as int))));
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveQuota(String day, String key, int count) async {
    final prefs = await SharedPreferences.getInstance();
    final quotas = await _loadQuotas();
    // limpiar días viejos
    quotas.removeWhere((d, _) => d != day);
    quotas.putIfAbsent(day, () => {})[key] = count;
    await prefs.setString('os_quotas', jsonEncode(quotas));
  }

  /// Elige la key con más cuota disponible hoy. Devuelve null si todas agotadas.
  Future<String?> _pickKey() async {
    final day = _today();
    final quotas = await _loadQuotas();
    final today = quotas[day] ?? {};
    String? best;
    int bestUsed = _quotaPerKey + 1;
    for (final k in apiKeys) {
      final used = today[k] ?? 0;
      if (used < _quotaPerKey && used < bestUsed) {
        best = k;
        bestUsed = used;
      }
    }
    return best;
  }

  String _today() {
    final n = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    return '${n.year}-${two(n.month)}-${two(n.day)}';
  }

  int _remaining() {
    // para mostrar en UI cuántas quedan hoy
    final day = _today();
    int total = 0;
    for (final k in apiKeys) total += _quotaPerKey;
    return total; // aproximado; el real lo calcula _pickKey
  }

  // ─────────── LOGIN (single-flight) ───────────
  Future<String> _getToken() async {
    // token válido si tiene < 20h
    if (_token != null &&
        _tokenDate != null &&
        DateTime.now().difference(_tokenDate!).inHours < 20) {
      return _token!;
    }
    // single-flight: si ya hay un login en vuelo, reutilízalo
    if (_loginFuture != null) return _loginFuture!;

    _loginFuture = _doLogin();
    try {
      final t = await _loginFuture!;
      return t;
    } finally {
      _loginFuture = null;
    }
  }

  Future<String> _doLogin() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('os_token');
    final cachedDate = prefs.getString('os_token_date');
    if (cached != null &&
        cached.isNotEmpty &&
        cachedDate != null &&
        DateTime.tryParse(cachedDate) != null &&
        DateTime.now().difference(DateTime.parse(cachedDate)).inHours < 20) {
      _token = cached;
      _tokenDate = DateTime.parse(cachedDate);
      return _token!;
    }

    final response = await http.post(
      Uri.parse('$baseUrl/login'),
      headers: {
        'Api-Key': apiKeys.first, // cualquier key sirve para login
        'User-Agent': _userAgent,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'username': username, 'password': password}),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final token = _s(data['token']);
      if (token.isEmpty) throw Exception('Login: token vacío');
      final now = DateTime.now();
      _token = token;
      _tokenDate = now;
      await prefs.setString('os_token', token);
      await prefs.setString('os_token_date', now.toIso8601String());
      return token;
    }
    if (response.statusCode == 429) {
      // rate limit: esperar 2s y reintentar UNA vez
      debugPrint('[OpenSub] login 429, esperando 2s…');
      await Future.delayed(const Duration(seconds: 2));
      return _doLogin();
    }
    throw Exception('Error login: ${response.statusCode} ${_brief(response.body)}');
  }

  Future<http.Response> _authed(
      Future<http.Response> Function(String token, String apiKey) send,
      {String? apiKey}) async {
    final token = await _getToken();
    final key = apiKey ?? apiKeys.first;
    var r = await send(token, key);
    // 401 = token caducado → re-login UNA vez
    if (r.statusCode == 401) {
      debugPrint('[OpenSub] 401, renovando token…');
      _token = null;
      _tokenDate = null;
      final t2 = await _getToken();
      r = await send(t2, key);
    }
    // 429 = rate limit → backoff 2s y reintentar UNA vez (NO re-login)
    if (r.statusCode == 429) {
      debugPrint('[OpenSub] 429, backoff 2s…');
      await Future.delayed(const Duration(seconds: 2));
      r = await send(token, key);
    }
    return r;
  }

  // ─────────── CLEAN TITLE ───────────
  static String cleanTitle(String raw) {
    var t = raw;
    t = t.replaceAll(RegExp(r'[\s\-_.]*[Ss]\d{1,2}\s*[\-_.]?\s*[Ee]\d{1,3}[\s\-_.]*$'), '');
    t = t.replaceAll(RegExp(r'[\s\-_.]*\d{1,2}\s*[xX]\s*\d{1,3}[\s\-_.]*$'), '');
    t = t.replaceAll(
        RegExp(r'[\s\-_]+(eng|esp|es|spa|it|ita|pt|por|fr|fre|de|ger|multi|dual|md|vo|vos|vose|sub|subs|hd|sd|fhd|uhd|4k)\b',
            caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'\s*[\(\[]\s*(19|20)\d{2}\s*[\)\]]\s*'), ' ');
    t = t.replaceAll(RegExp(r'\s*[-–—]\s*(19|20)\d{2}\b'), ' ');
    t = t.replaceAll(
        RegExp(r'\b(720p|1080p|2160p|4K|HDR|WEB-?DL|WEBRip|BluRay|BRRip|DVDRip|HDRip|PROPER|REPACK)\b',
            caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'[·|•†‡·]'), ' ');
    t = t.replaceAll(RegExp(r'[_\-\s]{2,}'), ' ').trim();
    t = t.replaceAll(RegExp(r'[\s\-_]+$'), '').trim();
    return t.isEmpty ? raw.trim() : t;
  }

  // ─────────── FEATURES ───────────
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
      final response = await _authed((t, k) => http.get(uri, headers: {
            'Api-Key': k,
            'User-Agent': _userAgent,
            'Accept': 'application/json',
            'Authorization': 'Bearer $t',
          }));
      debugPrint('[OpenSub] features → ${response.statusCode}');
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      final list = (data['data'] as List?) ?? const [];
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

  // ─────────── SEARCH ───────────
  Future<List<SubtitleResult>> _runSearch(Map<String, String> params, String key) async {
    final uri = Uri.parse('$baseUrl/subtitles').replace(queryParameters: params);
    final response = await _authed((t, k) => http.get(uri, headers: {
          'Api-Key': k,
          'User-Agent': _userAgent,
          'Accept': 'application/json',
          'Authorization': 'Bearer $t',
        }), apiKey: key);
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final List results = data['data'] ?? [];
      return results
          .whereType<Map<String, dynamic>>()
          .map((e) => SubtitleResult.fromJson(e, _s, _i, _b))
          .toList();
    }
    return [];
  }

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
    final key = await _pickKey() ?? apiKeys.first; // para buscar usa la primera disponible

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
      final r = await _runSearch({...base, 'parent_feature_id': featureId}, key);
      if (r.isNotEmpty) return r;
    }
    if (imdbId != null && imdbId.isNotEmpty) {
      final r = await _runSearch({...base, 'imdb_id': imdbId}, key);
      if (r.isNotEmpty) return r;
    }
    final p = {...base, 'query': clean};
    if (year != null) p['year'] = year.toString();
    return _runSearch(p, key);
  }

  // ─────────── DOWNLOAD (con rotación de key) ───────────
  Future<String> downloadSubtitle(String fileId, String subId, String fileName) async {
    final key = await _pickKey();
    if (key == null) {
      throw Exception('Cuota diaria agotada en todas las API keys (${apiKeys.length * _quotaPerKey} descargas/día)');
    }

    final body = jsonEncode({'file_id': int.tryParse(fileId) ?? fileId});
    final response = await _authed((t, k) => http.post(
          Uri.parse('$baseUrl/download'),
          headers: {
            'Api-Key': k,
            'User-Agent': _userAgent,
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $t',
          },
          body: body,
        ), apiKey: key);

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final String downloadLink =
          _s(data['link'] ?? (data['data'] is Map ? data['data']['link'] : null));
      if (downloadLink.isEmpty) throw Exception('Download: link vacío');

      // Incrementar contador de esta key
      final day = _today();
      final quotas = await _loadQuotas();
      final current = (quotas[day] ?? {})[key] ?? 0;
      await _saveQuota(day, key, current + 1);
      debugPrint('[OpenSub] key …${key.substring(key.length - 4)} → ${current + 1}/$_quotaPerKey hoy');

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
      throw Exception('Download failed: ${fileResponse.statusCode}');
    }
    // 429 en download = esa key agotó su cuota → marcarla llena y reintentar con otra
    if (response.statusCode == 429) {
      final day = _today();
      final quotas = await _loadQuotas();
      final current = (quotas[day] ?? {})[key] ?? 0;
      await _saveQuota(day, key, _quotaPerKey); // marcar agotada
      debugPrint('[OpenSub] key …${key.substring(key.length - 4)} agotada (429), reintentando con otra…');
      return downloadSubtitle(fileId, subId, fileName); // reintento con otra key
    }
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