import 'dart:convert';

import 'package:http/http.dart' as http;

class YouTubeSearchResult {
  final String videoId;
  final String title;
  final String artist;
  final String durationText;
  final String? thumbnailUrl;

  const YouTubeSearchResult({
    required this.videoId,
    required this.title,
    required this.artist,
    this.durationText = '',
    this.thumbnailUrl,
  });

  String get webpageUrl => 'https://www.youtube.com/watch?v=$videoId';
}

/// API anahtarı gerektirmeyen hafif YouTube arama servisi.
class MobileYouTubeSearchService {
  final http.Client _http;

  MobileYouTubeSearchService({http.Client? client})
      : _http = client ?? http.Client();

  Future<List<YouTubeSearchResult>> search(String query, {int limit = 15}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    try {
      final uri = Uri.https('www.youtube.com', '/results', {'search_query': q});
      final res = await _http.get(
        uri,
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36',
          'Accept-Language': 'tr-TR,tr;q=0.9,en;q=0.8',
        },
      ).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return const [];
      return parseSearchHtml(res.body, limit: limit);
    } catch (_) {
      return const [];
    }
  }

  /// YouTube HTML içindeki `ytInitialData` JSON'ından video sonuçlarını çıkarır.
  static List<YouTubeSearchResult> parseSearchHtml(
    String html, {
    int limit = 15,
  }) {
    final match = RegExp(r'var ytInitialData\s*=\s*(\{.*?\});</script>', dotAll: true)
            .firstMatch(html) ??
        RegExp(r'ytInitialData"\s*\]\s*=\s*(\{.*?\});', dotAll: true)
            .firstMatch(html);
    if (match == null) return const [];
    try {
      final root = jsonDecode(match.group(1)!) as Map<String, dynamic>;
      final results = <YouTubeSearchResult>[];
      final seen = <String>{};
      _walkForVideos(root, results, seen, limit);
      return results;
    } catch (_) {
      return const [];
    }
  }

  static void _walkForVideos(
    dynamic node,
    List<YouTubeSearchResult> out,
    Set<String> seen,
    int limit,
  ) {
    if (out.length >= limit) return;
    if (node is Map) {
      final vr = node['videoRenderer'];
      if (vr is Map) {
        final vid = (vr['videoId'] ?? '').toString();
        if (vid.length == 11 && seen.add(vid)) {
          final title = _extractText(vr['title']);
          final artist = _extractText(vr['ownerText']) ??
              _extractText(vr['longBylineText']) ??
              '';
          final dur = _extractText(vr['lengthText']) ?? '';
          String? thumb;
          final thumbs = (vr['thumbnail'] as Map?)?['thumbnails'];
          if (thumbs is List && thumbs.isNotEmpty) {
            thumb = (thumbs.last as Map?)?['url']?.toString();
          }
          thumb ??= 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
          if (title != null && title.isNotEmpty) {
            out.add(YouTubeSearchResult(
              videoId: vid,
              title: title,
              artist: artist,
              durationText: dur,
              thumbnailUrl: thumb,
            ));
          }
        }
        return;
      }
      for (final v in node.values) {
        _walkForVideos(v, out, seen, limit);
        if (out.length >= limit) return;
      }
    } else if (node is List) {
      for (final item in node) {
        _walkForVideos(item, out, seen, limit);
        if (out.length >= limit) return;
      }
    }
  }

  static String? _extractText(dynamic obj) {
    if (obj is! Map) return null;
    if (obj['simpleText'] is String) return obj['simpleText'] as String;
    final runs = obj['runs'];
    if (runs is List) {
      return runs
          .whereType<Map>()
          .map((r) => (r['text'] ?? '').toString())
          .join()
          .trim();
    }
    return null;
  }

  void dispose() => _http.close();
}
