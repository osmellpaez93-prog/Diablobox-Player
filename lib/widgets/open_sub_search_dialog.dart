import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import '../services/open_subtitles_service.dart';
import '../theme.dart';
import '../playback.dart'; // Para acceder al controller

class OpenSubSearchDialog extends StatefulWidget {
  final String currentTitle;
  final int? season;
  final int? episode;
  
  const OpenSubSearchDialog({
    super.key, 
    required this.currentTitle,
    this.season,
    this.episode,
  });

  @override
  State<OpenSubSearchDialog> createState() => _OpenSubSearchDialogState();
}

class _OpenSubSearchDialogState extends State<OpenSubSearchDialog> {
  final _service = OpenSubtitlesService.instance;
  String _selectedLang = 'es';
  List<SubtitleResult> _results = [];
  bool _loading = false;
  String _error = '';

  final Map<String, String> _languages = {
    'es': 'Español',
    'en': 'English',
    'it': 'Italiano',
    'pt': 'Português',
    'fr': 'Français',
    'de': 'Deutsch',
  };

  void _search() async {
    setState(() { _loading = true; _error = ''; _results = []; });
    try {
      final results = await _service.search(
        query: widget.currentTitle,
        language: _selectedLang,
        season: widget.season,
        episode: widget.episode,
      );
      if (mounted) setState(() { _results = results; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  void _downloadAndLoad(SubtitleResult sub) async {
    setState(() => _loading = true);
    try {
      // Nombre limpio para el archivo
      final cleanName = widget.currentTitle.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
      final path = await _service.downloadSubtitle(sub.fileId, sub.id, '${cleanName}_${sub.language}');
      
      // Cargar en MediaKit
      final player = PlaybackController.instance.player;
      if (player != null) {
        // MediaKit soporta cargar subtítulos externos vía URI
        player.setSubtitleTrack(SubtitleTrack.uri(Uri.file(path).toString()));
      }
      
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() { _error = 'Error al cargar: $e'; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: 600,
        height: 500,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  const Icon(Icons.subtitles_rounded, color: Colors.white, size: 24),
                  const SizedBox(width: 10),
                  const Text('OpenSubtitles', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
                  const Spacer(),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white70)),
                ],
              ),
            ),
            
            // Selector de Idioma y Búsqueda
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _selectedLang,
                      decoration: InputDecoration(
                        labelText: 'Idioma',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        filled: true,
                        fillColor: surfaceHi,
                      ),
                      items: _languages.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
                      onChanged: (v) => setState(() => _selectedLang = v!),
                    ),
                  ),
                  const SizedBox(width: 16),
                  ElevatedButton.icon(
                    onPressed: _loading ? null : _search,
                    icon: const Icon(Icons.search),
                    label: const Text('Buscar'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ],
              ),
            ),
            
            const SizedBox(height: 20),
            
            // Lista de Resultados
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error.isNotEmpty
                      ? Center(child: Text(_error, style: const TextStyle(color: Colors.redAccent)))
                      : _results.isEmpty
                          ? const Center(child: Text('Busca subtítulos para ver resultados', style: TextStyle(color: Colors.white54)))
                          : ListView.builder(
                              itemCount: _results.length,
                              itemBuilder: (_, i) {
                                final sub = _results[i];
                                return ListTile(
                                  title: Text(sub.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
                                  subtitle: Text('Descargas: ${sub.downloadCount} ${sub.machineTranslated == 'true' ? '(Traducido auto)' : ''}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
                                  trailing: Icon(Icons.download_rounded, color: accent),
                                  onTap: () => _downloadAndLoad(sub),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}