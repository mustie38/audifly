import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:audifly_mobile/models/track.dart';
import 'package:audifly_mobile/services/audio_controller.dart';
import 'package:audifly_mobile/services/firebase_sync_service.dart';
import 'package:audifly_mobile/services/lyrics_service.dart';
import 'package:audifly_mobile/services/youtube_search_service.dart';
import 'package:audifly_mobile/services/radio_service.dart';
import 'package:audifly_mobile/services/telegram_service.dart';
import 'package:audifly_mobile/services/update_service.dart';

/// Testlerde gerçek ExoPlayer olmadan AudioController durumunu doğrulayan sahte player.
class _FakeAudioPlayer implements AudioPlayer {
  final StreamController<PlayerState> stateCtrl =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackEvent> eventCtrl =
      StreamController<PlaybackEvent>.broadcast();
  bool _playing = false;
  AudioSource? lastSource;
  int playCalls = 0;
  int pauseCalls = 0;
  double lastVolume = 1.0;
  final bool blockingPlay;
  Completer<void>? _playCompleter;

  _FakeAudioPlayer({this.blockingPlay = false});

  @override
  Stream<PlayerState> get playerStateStream => stateCtrl.stream;

  @override
  Stream<PlaybackEvent> get playbackEventStream => eventCtrl.stream;

  @override
  bool get playing => _playing;

  @override
  Duration get position => Duration.zero;

  @override
  Duration? get duration => const Duration(seconds: 200);

  @override
  AudioSource? get audioSource => lastSource;

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    lastSource = source;
    return const Duration(seconds: 200);
  }

  @override
  Future<void> play() {
    _playing = true;
    playCalls++;
    if (blockingPlay) {
      _playCompleter = Completer<void>();
      return _playCompleter!.future;
    }
    return Future<void>.value();
  }

  @override
  Future<void> pause() async {
    _playing = false;
    pauseCalls++;
    if (_playCompleter != null && !_playCompleter!.isCompleted) {
      _playCompleter!.complete();
    }
  }

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> setPitch(double pitch) async {}

  @override
  Future<void> setVolume(double volume) async {
    lastVolume = volume;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {}

  @override
  Future<void> dispose() async {
    await stateCtrl.close();
    await eventCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTelegramService extends TelegramService {
  @override
  Future<File?> findCachedFile(String trackId) async => null;

  @override
  Future<String?> getFileUrl(String token, String fileId) async =>
      'https://api.telegram.org/file/bot$token/music/$fileId.webm';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  test('TelegramService.redact masks bot tokens in URLs and raw strings', () {
    const raw = 'Failed GET https://api.telegram.org/bot123456:AAH_SecretToken-99/getMe';
    final masked = TelegramService.redact(raw, '123456:AAH_SecretToken-99');
    expect(masked, isNot(contains('AAH_SecretToken-99')));
    expect(masked, contains('bot***'));
  });

  test('AudioController resets radio override when playing normal playlist track', () async {
    SharedPreferences.setMockInitialValues({});
    final fakePlayer = _FakeAudioPlayer();
    final ctrl = AudioController(
      telegramService: _FakeTelegramService(),
      audioPlayer: fakePlayer,
    );
    ctrl.botToken = '123456:TEST_TOK';
    ctrl.chatId = '-100123';

    const station = RadioStation(
      id: 'st1',
      name: 'PowerTürk',
      streamUrl: 'https://listen.powerapp.com.tr/powerturk/mpeg/icecast.audio',
      country: 'Turkey',
    );
    await ctrl.playRadioStation(station);
    expect(ctrl.currentRadio?.id, 'st1');
    expect(ctrl.currentTrack?.trackId, 'radio_st1');

    const song = AudiflyTrack(
      trackId: 'mw0_NiA2tx4',
      fileId: 'FILE_1',
      title: 'Olur Mu',
      artist: 'Sanatçı',
    );
    await ctrl.playFromPlaylist(const [song], 0);
    expect(ctrl.currentRadio, isNull);
    expect(ctrl.currentTrack?.trackId, 'mw0_NiA2tx4');
    expect(ctrl.currentTrack?.title, 'Olur Mu');

    ctrl.dispose();
  });

  test('AudioController handles playbackEventStream error and guards togglePlayPause while loading', () async {
    SharedPreferences.setMockInitialValues({});
    final fakePlayer = _FakeAudioPlayer();
    final ctrl = AudioController(
      telegramService: _FakeTelegramService(),
      audioPlayer: fakePlayer,
    );
    ctrl.botToken = '123456:SECRET_TOK';
    ctrl.isLoadingTrack = true;

    // togglePlayPause yükleme sırasında no-op olmalı
    await ctrl.togglePlayPause();
    expect(fakePlayer.playCalls, 0);
    expect(fakePlayer.pauseCalls, 0);

    // playbackEventStream hatası statusBanner'ı güncelleyip token'ı maskelemeli
    fakePlayer.eventCtrl.addError(
      Exception('HTTP 500 on https://api.telegram.org/file/bot123456:SECRET_TOK/a.webm'),
    );
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.isLoadingTrack, isFalse);
    expect(ctrl.statusBanner, contains('Oynatma hatası'));
    expect(ctrl.statusBanner, isNot(contains('SECRET_TOK')));

    ctrl.dispose();
  });

  test('FirebaseSyncService encodes/decodes Firestore documents accurately', () {
    final original = <String, dynamic>{
      'playlists': {
        'Gece': ['dQw4w9WgXcQ', 'qgSVE71wNec'],
      },
      'likedIds': ['dQw4w9WgXcQ'],
      'recentIds': ['qgSVE71wNec'],
      'playCounts': {'dQw4w9WgXcQ': 12},
      'updatedAt': 1760000000000,
      'updatedBy': 'mobile',
      'schemaVersion': 1,
      'playing': true,
    };
    final encoded = FirebaseSyncService.encodeFirestoreDoc(original);
    final decoded = FirebaseSyncService.decodeFirestoreDoc(encoded);
    expect(decoded, equals(original));

    final lib = RemoteLibraryState.fromMap(decoded);
    expect(lib.playlists['Gece'], ['dQw4w9WgXcQ', 'qgSVE71wNec']);
    expect(lib.likedIds, ['dQw4w9WgXcQ']);
    expect(lib.playCounts['dQw4w9WgXcQ'], 12);
    expect(lib.updatedBy, 'mobile');
  });

  test('MobileYouTubeSearchService.parseSearchHtml extracts videoRenderer items', () {
    const fakeHtml = '''
      <script>var ytInitialData = {"contents":{"twoColumnSearchResultsRenderer":{"primaryContents":{"sectionListRenderer":{"contents":[{"itemSectionRenderer":{"contents":[{"videoRenderer":{"videoId":"qgSVE71wNec","title":{"runs":[{"text":"Deneme Şarkı"}]},"ownerText":{"runs":[{"text":"Deneme Sanatçı"}]},"lengthText":{"simpleText":"3:45"},"thumbnail":{"thumbnails":[{"url":"https://i.ytimg.com/vi/qgSVE71wNec/hqdefault.jpg"}]}}}]}}]}}}}};</script>
    ''';
    final items = MobileYouTubeSearchService.parseSearchHtml(fakeHtml);
    expect(items.length, 1);
    expect(items.first.videoId, 'qgSVE71wNec');
    expect(items.first.title, 'Deneme Şarkı');
    expect(items.first.artist, 'Deneme Sanatçı');
    expect(items.first.durationText, '3:45');
  });

  test('togglePlayPause works cleanly with real blocking just_audio play() behavior', () async {
    SharedPreferences.setMockInitialValues({});
    final fakePlayer = _FakeAudioPlayer(blockingPlay: true);
    final ctrl = AudioController(
      telegramService: _FakeTelegramService(),
      audioPlayer: fakePlayer,
    );
    ctrl.botToken = '123456:TEST_TOK';
    ctrl.chatId = '-100123';

    const song = AudiflyTrack(
      trackId: 'mw0_NiA2tx4',
      fileId: 'FILE_1',
      title: 'Olur Mu',
      artist: 'Sanatçı',
    );
    await ctrl.playFromPlaylist(const [song], 0);
    // play() bloklasa bile isLoadingTrack false olmalı!
    expect(ctrl.isLoadingTrack, isFalse);
    expect(ctrl.isPlaying, isTrue);

    // Duraklatma çalışmalı ve ses 1.0'a dönmeli
    await ctrl.togglePlayPause();
    expect(ctrl.isPlaying, isFalse);
    expect(fakePlayer.pauseCalls, 1);
    expect(fakePlayer.lastVolume, 1.0);

    // Devam ettirme çalışmalı ve ses 1.0'a çıkmalı
    await ctrl.togglePlayPause();
    expect(ctrl.isPlaying, isTrue);
    expect(fakePlayer.playCalls, 2);
    expect(fakePlayer.lastVolume, 1.0);

    ctrl.dispose();
  });

  test('Duplicate ProcessingState.completed events only advance one track', () async {
    SharedPreferences.setMockInitialValues({});
    final fakePlayer = _FakeAudioPlayer(blockingPlay: true);
    final ctrl = AudioController(
      telegramService: _FakeTelegramService(),
      audioPlayer: fakePlayer,
    );
    ctrl.botToken = '123456:TEST_TOK';
    ctrl.chatId = '-100123';

    const tracks = [
      AudiflyTrack(trackId: 't1', fileId: 'F1', title: 'Birinci'),
      AudiflyTrack(trackId: 't2', fileId: 'F2', title: 'İkinci'),
      AudiflyTrack(trackId: 't3', fileId: 'F3', title: 'Üçüncü'),
    ];
    await ctrl.playFromPlaylist(tracks, 0);
    expect(ctrl.currentTrack?.trackId, 't1');

    // Aynı şarkı bitiminde arka arkaya 2 completed olayı gelirse sadece t2'ye geçmeli (t3'e atlamamalı)
    fakePlayer.stateCtrl.add(PlayerState(true, ProcessingState.completed));
    fakePlayer.stateCtrl.add(PlayerState(false, ProcessingState.completed));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ctrl.currentTrack?.trackId, 't2');

    ctrl.dispose();
  });

  test('MobileUpdateService.isNewerVersion compares semver cleanly', () {
    expect(MobileUpdateService.isNewerVersion('1.1.1', '1.1.2'), isTrue);
    expect(MobileUpdateService.isNewerVersion('1.1.1', '1.2.0'), isTrue);
    expect(MobileUpdateService.isNewerVersion('1.1.1', '1.1.1'), isFalse);
    expect(MobileUpdateService.isNewerVersion('1.2.0', '1.1.9'), isFalse);
  });
}
