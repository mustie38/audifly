import 'package:flutter_test/flutter_test.dart';
import 'package:audifly_mobile/models/track.dart';
import 'package:audifly_mobile/services/lyrics_service.dart';

void main() {
  test('extractYouTubeId handles watch, youtu.be, shorts, and music URLs', () {
    expect(
      extractYouTubeId('https://www.youtube.com/watch?v=5NV6Rdv1a3I'),
      '5NV6Rdv1a3I',
    );
    expect(
      extractYouTubeId('https://youtu.be/qgSVE71wNec?si=194WWe7js4juPXmo'),
      'qgSVE71wNec',
    );
    expect(
      extractYouTubeId('https://www.youtube.com/shorts/mw0_NiA2tx4'),
      'mw0_NiA2tx4',
    );
    expect(extractYouTubeId('https://example.com/nope'), isNull);
  });

  test('AudiflyPlaylist JSON roundtrip preserves tracks', () {
    const playlists = [
      AudiflyPlaylist(
        name: '✈️ Telegram Arşivi',
        tracks: [
          AudiflyTrack(
            trackId: 'mw0_NiA2tx4',
            fileId: 'CQAC_TEST',
            title: 'Olur Mu',
            artist: 'Sanatçı',
            durationSeconds: 217,
            sizeBytes: 3819914,
          ),
        ],
      ),
    ];
    final encoded = AudiflyPlaylist.encodeList(playlists);
    final decoded = AudiflyPlaylist.decodeList(encoded);
    expect(decoded.length, 1);
    expect(decoded.first.name, '✈️ Telegram Arşivi');
    expect(decoded.first.tracks.first.title, 'Olur Mu');
    expect(decoded.first.tracks.first.fileId, 'CQAC_TEST');
  });

  test('formatDuration and formatBytes format cleanly', () {
    expect(formatDuration(const Duration(seconds: 217)), '03:37');
    expect(formatDuration(Duration.zero), '00:00');
    expect(formatBytes(512), '512 B');
    expect(formatBytes(3 * 1024 * 1024), '3.0 MB');
  });

  test('MobileLyricsService.parseLrc parses synced timestamps in order', () {
    final lines = MobileLyricsService.parseLrc(
      '[00:12.50]İkinci satır\n[00:05.10]İlk satır\n[01:02.000]Üçüncü satır',
    );
    expect(lines.length, 3);
    expect(lines[0].text, 'İlk satır');
    expect(lines[0].time, const Duration(seconds: 5, milliseconds: 100));
    expect(lines[1].text, 'İkinci satır');
    expect(lines[2].time, const Duration(minutes: 1, seconds: 2));
  });
}
