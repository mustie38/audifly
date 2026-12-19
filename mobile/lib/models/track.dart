import 'dart:convert';

class AudiflyTrack {
  final String trackId;
  final String fileId;
  final String title;
  final String artist;
  final int durationSeconds;
  final String? thumbnailUrl;
  final int sizeBytes;
  final String? webpageUrl;

  const AudiflyTrack({
    required this.trackId,
    required this.fileId,
    required this.title,
    this.artist = '',
    this.durationSeconds = 0,
    this.thumbnailUrl,
    this.sizeBytes = 0,
    this.webpageUrl,
  });

  Map<String, dynamic> toJson() => {
        'trackId': trackId,
        'fileId': fileId,
        'title': title,
        'artist': artist,
        'durationSeconds': durationSeconds,
        'thumbnailUrl': thumbnailUrl,
        'sizeBytes': sizeBytes,
        'webpageUrl': webpageUrl,
      };

  factory AudiflyTrack.fromJson(Map<String, dynamic> json) {
    return AudiflyTrack(
      trackId: (json['trackId'] ?? '').toString(),
      fileId: (json['fileId'] ?? '').toString(),
      title: (json['title'] ?? 'Bilinmeyen Şarkı').toString(),
      artist: (json['artist'] ?? '').toString(),
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      thumbnailUrl: json['thumbnailUrl']?.toString(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      webpageUrl: json['webpageUrl']?.toString(),
    );
  }
}

class AudiflyPlaylist {
  final String name;
  final List<AudiflyTrack> tracks;

  const AudiflyPlaylist({required this.name, required this.tracks});

  Map<String, dynamic> toJson() => {
        'name': name,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  factory AudiflyPlaylist.fromJson(Map<String, dynamic> json) {
    final raw = (json['tracks'] as List?) ?? const [];
    return AudiflyPlaylist(
      name: (json['name'] ?? 'Liste').toString(),
      tracks: raw
          .whereType<Map>()
          .map((m) => AudiflyTrack.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
    );
  }

  static String encodeList(List<AudiflyPlaylist> playlists) =>
      jsonEncode(playlists.map((p) => p.toJson()).toList());

  static List<AudiflyPlaylist> decodeList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((m) => AudiflyPlaylist.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }
}

final List<RegExp> _ytIdPatterns = [
  RegExp(r'[?&]v=([A-Za-z0-9_-]{11})(?:[&#]|$)'),
  RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})(?:[?&#/]|$)'),
  RegExp(r'youtube\.com/(?:shorts|embed|live)/([A-Za-z0-9_-]{11})(?:[?&#/]|$)'),
];

String? extractYouTubeId(String? url) {
  if (url == null || url.trim().isEmpty) return null;
  for (final re in _ytIdPatterns) {
    final m = re.firstMatch(url);
    if (m != null) return m.group(1);
  }
  return null;
}

String formatDuration(Duration d) {
  final totalSeconds = d.inSeconds;
  if (totalSeconds <= 0) return '00:00';
  final m = totalSeconds ~/ 60;
  final s = totalSeconds % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

String formatBytes(int bytes) {
  double v = bytes.toDouble();
  for (final unit in const ['B', 'KB', 'MB', 'GB']) {
    if (v < 1024) {
      return unit == 'B' || unit == 'KB'
          ? '${v.toStringAsFixed(0)} $unit'
          : '${v.toStringAsFixed(1)} $unit';
    }
    v /= 1024;
  }
  return '${v.toStringAsFixed(1)} TB';
}
