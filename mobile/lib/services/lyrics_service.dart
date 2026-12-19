import 'dart:convert';

import 'package:http/http.dart' as http;

class LyricLine {
  final Duration time;
  final String text;

  const LyricLine({required this.time, required this.text});
}

class LyricsData {
  final List<LyricLine> synced;
  final String plain;

  const LyricsData({this.synced = const [], this.plain = ''});

  bool get hasSynced => synced.isNotEmpty;
  bool get isEmpty => synced.isEmpty && plain.trim().isEmpty;
}

class MobileLyricsService {
  static final RegExp _lrcTag = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');
  static final RegExp _noiseRe = RegExp(
    r'\s*[\(\[](?:official\s*(?:music\s*)?video|official\s*audio|lyrics?|klip|video\s*klip|hd|4k|audio)[\)\]]',
    caseSensitive: false,
  );

  final http.Client _client;
  final Map<String, LyricsData?> _memCache = {};

  MobileLyricsService({http.Client? client})
      : _client = client ?? http.Client();

  static List<LyricLine> parseLrc(String raw) {
    final List<LyricLine> out = [];
    for (final line in raw.split('\n')) {
      final matches = _lrcTag.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final text = line.replaceAll(_lrcTag, '').trim();
      if (text.isEmpty) continue;
      for (final m in matches) {
        final mins = int.tryParse(m.group(1) ?? '0') ?? 0;
        final secs = int.tryParse(m.group(2) ?? '0') ?? 0;
        final fracStr = (m.group(3) ?? '0').padRight(3, '0').substring(0, 3);
        final ms = int.tryParse(fracStr) ?? 0;
        out.add(LyricLine(
          time: Duration(minutes: mins, seconds: secs, milliseconds: ms),
          text: text,
        ));
      }
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return out;
  }

  static String _cleanQuery(String title, String artist) {
    final t = title.replaceAll(_noiseRe, '').trim();
    if (artist.trim().isNotEmpty &&
        !t.toLowerCase().contains(artist.trim().toLowerCase())) {
      return '${artist.trim()} $t';
    }
    return t;
  }

  Future<LyricsData?> fetch(String trackId, String title, String artist) async {
    if (_memCache.containsKey(trackId)) return _memCache[trackId];
    final q = _cleanQuery(title, artist);
    if (q.isEmpty) return null;

    try {
      final uri = Uri.parse('https://lrclib.net/api/search')
          .replace(queryParameters: {'q': q});
      final resp = await _client.get(uri, headers: {
        'User-Agent': 'AudiflyMobile/1.0 (https://github.com/mustie38/audifly)',
      }).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final list = jsonDecode(utf8.decode(resp.bodyBytes));
      if (list is! List || list.isEmpty) {
        _memCache[trackId] = null;
        return null;
      }

      // Senkron sözü olan ilk adayı tercih et
      Map? best;
      for (final item in list) {
        if (item is Map &&
            (item['syncedLyrics']?.toString().trim().isNotEmpty ?? false)) {
          best = item;
          break;
        }
      }
      best ??= list.first is Map ? list.first as Map : null;
      if (best == null) return null;

      final syncedRaw = (best['syncedLyrics'] ?? '').toString().trim();
      final plainRaw = (best['plainLyrics'] ?? '').toString().trim();
      final data = LyricsData(
        synced: syncedRaw.isNotEmpty ? parseLrc(syncedRaw) : const [],
        plain: plainRaw,
      );
      _memCache[trackId] = data.isEmpty ? null : data;
      return _memCache[trackId];
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    _client.close();
  }
}
