import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/app_theme.dart';
import '../models/track.dart';
import 'firebase_sync_service.dart';
import 'lyrics_service.dart';
import 'radio_service.dart';
import 'telegram_service.dart';
import 'update_service.dart';
import 'youtube_search_service.dart';

enum AudiflyRepeatMode { off, all, one }

enum AudiflySpeedMode {
  normal('🎵 Normal', 1.0, 1.0),
  slowed('🌙 Slowed', 0.84, 0.90),
  speedUp('⚡ Speed Up', 1.18, 1.0),
  nightcore('✨ Nightcore', 1.25, 1.16);

  final String label;
  final double speed;
  final double pitch;
  const AudiflySpeedMode(this.label, this.speed, this.pitch);
}

class AudioController extends ChangeNotifier {
  static const _kToken = 'tg_bot_token';
  static const _kChatId = 'tg_chat_id';
  static const _kPlaylists = 'cached_playlists_v1';
  static const _kLiked = 'liked_track_ids_v1';
  static const _kRecent = 'recent_track_ids_v1';
  static const _kCustomPlaylists = 'custom_playlists_v1';
  static const _kPlayCounts = 'play_counts_v1';
  static const _kTotalListenSec = 'total_listen_sec_v1';
  static const _kThemeKey = 'theme_key_v1';
  static const _kLastTrackId = 'last_track_id_v1';
  static const _kLastPosMs = 'last_pos_ms_v1';
  static const _kAutoCache = 'auto_cache_on_play_v1';
  static const _kFavRadios = 'favorite_radios_v1';
  static const _kEqEnabled = 'eq_enabled_v1';
  static const _kEqPreset = 'eq_preset_v1';
  static const _kLoudnessDb = 'loudness_db_v1';
  static const _kFbEmail = 'firebase_email_v1';
  static const _kFbUid = 'firebase_uid_v1';
  static const _kFbUsername = 'firebase_username_v1';
  static const _kFbDisplayName = 'firebase_display_name_v1';
  static const _kFbBio = 'firebase_bio_v1';
  static const _kFbAvatarEmoji = 'firebase_avatar_emoji_v1';
  static const _kFbAvatarColor = 'firebase_avatar_color_v1';
  static const _kFbAvatarPhoto = 'firebase_avatar_photo_v1';
  static const _kFbRefreshToken = 'firebase_refresh_token_v1';
  static const _shareChannel = MethodChannel('com.mustiefly.audifly/share');

  static const Map<String, List<double>> eqPresets = {
    'Düz': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Bass Boost': [0.75, 0.45, 0.0, -0.1, 0.15],
    'Pop': [0.2, 0.35, 0.4, 0.25, 0.2],
    'Rock': [0.5, 0.2, -0.15, 0.35, 0.55],
    'Vokal': [-0.25, 0.15, 0.55, 0.45, 0.1],
    'Gece': [-0.55, -0.2, 0.3, 0.25, -0.15],
  };

  final TelegramService telegram;
  final MobileLyricsService lyrics;
  final MobileRadioService radio;
  final FirebaseSyncService firebase;
  final MobileYouTubeSearchService youtubeSearch;
  final MobileUpdateService updater;
  final FlutterSecureStorage _secureStorage;
  final AndroidEqualizer equalizer = AndroidEqualizer();
  final AndroidLoudnessEnhancer loudness = AndroidLoudnessEnhancer();
  late final AudioPlayer player;

  String botToken = '';
  String chatId = '';
  List<AudiflyPlaylist> _rawPlaylists = const [];
  String _activePlaylistName = '';

  List<AudiflyTrack> _queue = const [];
  final List<AudiflyTrack> upNextQueue = [];
  int _currentIndex = -1;
  int _playGeneration = 0;
  int _completedHandledGen = -1;
  DateTime? _lastRepeatOneAt;
  int _syncGeneration = 0;
  int _fadeGen = 0;
  AudiflyTrack? _currentTrackOverride;

  bool isLoadingTrack = false;
  bool isSyncing = false;
  bool shuffle = false;
  AudiflyRepeatMode repeatMode = AudiflyRepeatMode.off;
  AudiflySpeedMode speedMode = AudiflySpeedMode.normal;
  bool eqEnabled = false;
  String activeEqPreset = 'Düz';
  double loudnessBoostDb = 0.0; // 0.0 .. 10.0 dB AndroidLoudnessEnhancer
  bool autoCacheOnPlay = false; // varsayılan: indirmeden doğrudan akıt (0 MB yer)
  RadioStation? currentRadio;
  final List<RadioStation> favoriteRadios = [];
  String? statusBanner;

  final Set<String> cachedTrackIds = {};
  final Set<String> likedTrackIds = {};
  final List<String> recentTrackIds = [];
  final Map<String, List<String>> customPlaylists = {}; // name -> [trackIds]
  final Map<String, int> playCounts = {};               // trackId -> count
  int totalListenSeconds = 0;
  AudiflyTheme theme = AudiflyTheme.all.first;
  int _pendingResumeMs = 0;
  Timer? _sessionSaveTimer;
  Timer? _fbPushTimer;
  Timer? _fbPbTimer;
  Timer? _fbPollTimer;
  RemotePlaybackState? remotePlayback;
  bool isFirebaseSyncing = false;
  String firebaseUsername = '';
  String profileDisplayName = '';
  String profileBio = '';
  String profileAvatarEmoji = '🎧';
  String profileAvatarColor = '#FF7A3D';
  String profileAvatarPhoto = '';
  MobileUpdateInfo? availableUpdate;
  List<String> pendingInboxUrls = [];
  int _lastPcLibraryTs = 0;
  String _lastMobileCmdId = '';
  int _lastLocalLibraryEditMs = 0;
  final Set<String> _prefetching = {};

  // Toplu çevrimdışı indirme durumu
  bool isBatchDownloading = false;
  bool _batchCancelRequested = false;
  int batchDone = 0;
  int batchTotal = 0;

  // Uyku zamanlayıcısı
  DateTime? _sleepUntil;
  bool sleepAfterCurrentTrack = false;
  Timer? _sleepTimer;

  final Random _rng = Random();
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<PlaybackEvent>? _playerErrorSub;
  DateTime? _lastListenTick;

  AudioController({
    TelegramService? telegramService,
    MobileLyricsService? lyricsService,
    MobileRadioService? radioService,
    FirebaseSyncService? firebaseService,
    MobileYouTubeSearchService? youtubeSearchService,
    MobileUpdateService? updateService,
    FlutterSecureStorage? secureStorage,
    AudioPlayer? audioPlayer,
  })  : telegram = telegramService ?? TelegramService(),
        lyrics = lyricsService ?? MobileLyricsService(),
        radio = radioService ?? MobileRadioService(),
        firebase = firebaseService ?? FirebaseSyncService(),
        youtubeSearch = youtubeSearchService ?? MobileYouTubeSearchService(),
        updater = updateService ?? MobileUpdateService(),
        _secureStorage = secureStorage ?? const FlutterSecureStorage() {
    player = audioPlayer ??
        AudioPlayer(
          audioPipeline: AudioPipeline(androidAudioEffects: [equalizer, loudness]),
        );
    _stateSub = player.playerStateStream.listen((state) {
      if (state.playing) {
        _lastListenTick ??= DateTime.now();
        _scheduleMobilePlaybackPush(playing: true);
      } else {
        _flushListenDelta();
        if (state.processingState == ProcessingState.idle ||
            state.processingState == ProcessingState.ready) {
          _persistSessionState();
          _scheduleMobilePlaybackPush(playing: false);
        }
      }
      if (state.processingState == ProcessingState.completed) {
        _handleTrackCompleted();
      }
      _pushWidgetState();
      notifyListeners();
    });
    _playerErrorSub = player.playbackEventStream.listen(
      (_) {},
      onError: (Object e, StackTrace _) {
        statusBanner =
            'Oynatma hatası: ${TelegramService.redact(e.toString(), botToken)}';
        isLoadingTrack = false;
        notifyListeners();
      },
    );
  }

  void _flushListenDelta() {
    final prev = _lastListenTick;
    _lastListenTick = null;
    if (prev == null) return;
    final secs = DateTime.now().difference(prev).inSeconds;
    if (secs > 0 && secs < 3600) {
      totalListenSeconds += secs;
    }
  }

  bool get isConfigured =>
      botToken.trim().isNotEmpty && chatId.trim().isNotEmpty;

  /// Tüm listeler + beğenilenler + son çalınanlar otomatik listeleri.
  List<AudiflyPlaylist> get playlists {
    if (_rawPlaylists.isEmpty) return const [];
    final allTracks = _rawPlaylists.first.tracks;
    final byId = {for (final t in allTracks) t.trackId: t};
    final result = <AudiflyPlaylist>[_rawPlaylists.first];

    // Günlük Mix: tarihe göre deterministik günlük 20 şarkılık karışım
    if (allTracks.length >= 5) {
      final now = DateTime.now();
      final daySeed = now.year * 10000 + now.month * 100 + now.day;
      final daily = List<AudiflyTrack>.from(allTracks)..shuffle(Random(daySeed));
      result.add(AudiflyPlaylist(
        name: '✨ Günlük Mix',
        tracks: daily.take(20).toList(),
      ));
    }

    final likedTracks =
        allTracks.where((t) => likedTrackIds.contains(t.trackId)).toList();
    if (likedTracks.isNotEmpty) {
      result.add(AudiflyPlaylist(name: '❤️ Beğenilenler', tracks: likedTracks));
    }

    final recentTracks = recentTrackIds
        .map((id) => byId[id])
        .whereType<AudiflyTrack>()
        .toList();
    if (recentTracks.isNotEmpty) {
      result.add(AudiflyPlaylist(name: '🕒 Son Çalınanlar', tracks: recentTracks));
    }

    final topTracks = playCounts.entries
        .where((e) => e.value > 0 && byId.containsKey(e.key))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (topTracks.isNotEmpty) {
      result.add(AudiflyPlaylist(
        name: '🔥 En Çok Dinlenenler',
        tracks: topTracks.take(30).map((e) => byId[e.key]!).toList(),
      ));
    }

    for (final entry in customPlaylists.entries) {
      final tracks = entry.value
          .map((id) => byId[id])
          .whereType<AudiflyTrack>()
          .toList();
      result.add(AudiflyPlaylist(name: '📂 ${entry.key}', tracks: tracks));
    }

    result.addAll(_rawPlaylists.skip(1));
    return result;
  }

  List<AudiflyTrack> get allArchiveTracks =>
      _rawPlaylists.isNotEmpty ? _rawPlaylists.first.tracks : const [];

  int get activePlaylistIndex {
    final pls = playlists;
    if (pls.isEmpty) return 0;
    if (_activePlaylistName.isEmpty) return 0;
    final idx = pls.indexWhere((p) => p.name == _activePlaylistName);
    return idx >= 0 ? idx : 0;
  }

  AudiflyPlaylist? get activePlaylist {
    final pls = playlists;
    if (pls.isEmpty) return null;
    return pls[activePlaylistIndex];
  }

  AudiflyTrack? get currentTrack =>
      _currentTrackOverride ??
      (_currentIndex >= 0 && _currentIndex < _queue.length
          ? _queue[_currentIndex]
          : null);

  AudiflyTrack? get nextTrackPreview {
    if (upNextQueue.isNotEmpty) return upNextQueue.first;
    if (_queue.isEmpty) return null;
    if (_currentIndex + 1 < _queue.length) return _queue[_currentIndex + 1];
    if (repeatMode == AudiflyRepeatMode.all) return _queue.first;
    return null;
  }

  bool get isPlaying => player.playing;

  bool isLiked(String trackId) => likedTrackIds.contains(trackId);

  Duration? get sleepRemaining {
    if (_sleepUntil == null) return null;
    final diff = _sleepUntil!.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  bool get hasSleepTimer => _sleepUntil != null || sleepAfterCurrentTrack;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    String secureToken = '';
    try {
      secureToken = (await _secureStorage.read(key: _kToken)) ?? '';
    } catch (_) {}
    final legacyToken = prefs.getString(_kToken) ?? '';
    if (secureToken.isEmpty && legacyToken.isNotEmpty) {
      secureToken = legacyToken;
      try {
        await _secureStorage.write(key: _kToken, value: legacyToken);
        await prefs.remove(_kToken);
      } catch (_) {}
    }
    botToken = secureToken;
    chatId = prefs.getString(_kChatId) ?? '';
    final rawPl = prefs.getString(_kPlaylists);
    if (rawPl != null && rawPl.isNotEmpty) {
      try {
        _rawPlaylists = AudiflyPlaylist.decodeList(rawPl);
      } catch (_) {}
    }
    final savedLiked = prefs.getStringList(_kLiked);
    if (savedLiked != null) {
      likedTrackIds.addAll(savedLiked);
    }
    final savedRecent = prefs.getStringList(_kRecent);
    if (savedRecent != null) {
      recentTrackIds
        ..clear()
        ..addAll(savedRecent);
    }
    final savedCustom = prefs.getString(_kCustomPlaylists);
    if (savedCustom != null && savedCustom.isNotEmpty) {
      try {
        final m = jsonDecode(savedCustom);
        if (m is Map) {
          for (final e in m.entries) {
            if (e.value is List) {
              customPlaylists[e.key.toString()] =
                  (e.value as List).map((x) => x.toString()).toList();
            }
          }
        }
      } catch (_) {}
    }
    final savedCounts = prefs.getString(_kPlayCounts);
    if (savedCounts != null && savedCounts.isNotEmpty) {
      try {
        final m = jsonDecode(savedCounts);
        if (m is Map) {
          for (final e in m.entries) {
            final v = (e.value as num?)?.toInt() ?? 0;
            if (v > 0) playCounts[e.key.toString()] = v;
          }
        }
      } catch (_) {}
    }
    totalListenSeconds = prefs.getInt(_kTotalListenSec) ?? 0;
    theme = AudiflyTheme.byKey(prefs.getString(_kThemeKey) ?? 'audifly');
    autoCacheOnPlay = prefs.getBool(_kAutoCache) ?? false;
    eqEnabled = prefs.getBool(_kEqEnabled) ?? false;
    activeEqPreset = prefs.getString(_kEqPreset) ?? 'Düz';
    loudnessBoostDb = (prefs.getDouble(_kLoudnessDb) ?? 0.0).clamp(0.0, 10.0);
    if (loudnessBoostDb > 0.1) {
      setLoudnessBoost(loudnessBoostDb);
    }
    if (eqEnabled) {
      setEqEnabled(true);
    }
    final rawRadios = prefs.getString(_kFavRadios);
    if (rawRadios != null && rawRadios.isNotEmpty) {
      try {
        favoriteRadios
          ..clear()
          ..addAll(RadioStation.decodeList(rawRadios));
      } catch (_) {}
    }

    // Oturum geri yükleme: son çalınan şarkıyı mini oynatıcıda hazır tut
    final lastId = prefs.getString(_kLastTrackId);
    final lastPos = prefs.getInt(_kLastPosMs) ?? 0;
    if (lastId != null && allArchiveTracks.isNotEmpty) {
      final idx = allArchiveTracks.indexWhere((t) => t.trackId == lastId);
      if (idx >= 0) {
        _queue = List<AudiflyTrack>.from(allArchiveTracks);
        _currentIndex = idx;
        _pendingResumeMs = lastPos;
      }
    }

    _sessionSaveTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (player.playing) {
        _flushListenDelta();
        _lastListenTick = DateTime.now();
        _persistSessionState();
      }
    });

    await _refreshCachedIds();
    await _initShareChannel();

    // Firebase oturumunu geri yükle
    final fbEmail = prefs.getString(_kFbEmail) ?? '';
    final fbUid = prefs.getString(_kFbUid) ?? '';
    firebaseUsername = prefs.getString(_kFbUsername) ?? '';
    profileDisplayName = prefs.getString(_kFbDisplayName) ?? '';
    profileBio = prefs.getString(_kFbBio) ?? '';
    profileAvatarEmoji = prefs.getString(_kFbAvatarEmoji) ?? '🎧';
    profileAvatarColor = prefs.getString(_kFbAvatarColor) ?? '#FF7A3D';
    profileAvatarPhoto = prefs.getString(_kFbAvatarPhoto) ?? '';
    String fbRt = '';
    try {
      fbRt = (await _secureStorage.read(key: _kFbRefreshToken)) ?? '';
    } catch (_) {}
    if (fbUid.isNotEmpty && fbRt.isNotEmpty) {
      firebase.restoreSession(email: fbEmail, uid: fbUid, refreshToken: fbRt);
      _startFirebasePolling();
      unawaited(syncWithFirebase(silent: true));
    }

    notifyListeners();

    // Açılışta arka planda sessizce Telegram'dan yeni şarkıları çek
    if (isConfigured) {
      _silentStartupSync();
    }
    unawaited(checkForUpdates());
  }

  Future<void> checkForUpdates() async {
    final info = await updater.checkForUpdate();
    if (info != null) {
      availableUpdate = info;
      notifyListeners();
    }
  }

  Future<bool> openExternalUrl(String url) async {
    try {
      final ok = await _shareChannel.invokeMethod<bool>('openUrl', url);
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> pickAvatarPhotoFromGallery() async {
    try {
      return await _shareChannel.invokeMethod<String>('pickAvatarPhoto');
    } catch (_) {
      return null;
    }
  }

  void _pushWidgetState() {
    final cur = currentTrack;
    try {
      unawaited(
        _shareChannel.invokeMethod<void>('updateWidget', {
          'title': cur?.title ?? 'Audifly',
          'artist': (cur != null && cur.artist.isNotEmpty)
              ? cur.artist
              : 'Müzik Özgürlüktür',
          'playing': player.playing,
        }).catchError((_) {}),
      );
    } catch (_) {}
  }

  Map<String, String> _knownArtistsMap() => {
        for (final t in allArchiveTracks)
          if (t.artist.trim().isNotEmpty &&
              t.artist.trim() != 'Bilinmeyen Sanatçı')
            t.trackId: t.artist.trim(),
      };

  Future<void> _silentStartupSync() async {
    final gen = ++_syncGeneration;
    try {
      final before = allArchiveTracks.length;
      final res = await telegram.syncFromTelegram(
        botToken,
        chatId,
        knownArtists: _knownArtistsMap(),
      );
      if (gen != _syncGeneration) return; // Daha yeni bir manuel sync başladı
      if (res.ok) {
        _rawPlaylists = res.playlists;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
            _kPlaylists, AudiflyPlaylist.encodeList(_rawPlaylists));
        await _refreshCachedIds();
        if (gen != _syncGeneration) return;
        final after = allArchiveTracks.length;
        if (after > before) {
          statusBanner =
              '✈️ ${after - before} yeni şarkı Telegram\'dan otomatik senkronize edildi!';
        }
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _persistSessionState() async {
    final t = currentTrack;
    if (t == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kTotalListenSec, totalListenSeconds);
    if (currentRadio == null) {
      await prefs.setString(_kLastTrackId, t.trackId);
      await prefs.setInt(_kLastPosMs, player.position.inMilliseconds);
    }
  }

  Future<void> setTheme(String key) async {
    theme = AudiflyTheme.byKey(key);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemeKey, theme.key);
    notifyListeners();
  }

  Future<void> setAutoCacheOnPlay(bool enabled) async {
    autoCacheOnPlay = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoCache, enabled);
    notifyListeners();
  }

  // --- Yerel Özel Çalma Listeleri ---
  Future<bool> createCustomPlaylist(String name) async {
    final clean = name.trim();
    if (clean.isEmpty || customPlaylists.containsKey(clean)) return false;
    customPlaylists[clean] = [];
    await _saveCustomPlaylists();
    statusBanner = '📂 "$clean" listesi oluşturuldu.';
    notifyListeners();
    return true;
  }

  Future<void> deleteCustomPlaylist(String name) async {
    if (customPlaylists.remove(name) != null) {
      await _saveCustomPlaylists();
      if (_activePlaylistName == '📂 $name') _activePlaylistName = '';
      statusBanner = '🗑️ "$name" listesi silindi.';
      notifyListeners();
    }
  }

  Future<bool> renameCustomPlaylist(String oldName, String newName) async {
    final clean = newName.trim();
    if (clean.isEmpty || clean == oldName || customPlaylists.containsKey(clean)) {
      return false;
    }
    final tracks = customPlaylists.remove(oldName);
    if (tracks == null) return false;
    customPlaylists[clean] = tracks;
    if (_activePlaylistName == '📂 $oldName') {
      _activePlaylistName = '📂 $clean';
    }
    await _saveCustomPlaylists();
    statusBanner = '✏️ Liste "$clean" olarak yeniden adlandırıldı.';
    notifyListeners();
    return true;
  }

  Future<void> removeTrackFromCustomPlaylist(
      String name, AudiflyTrack track) async {
    final list = customPlaylists[name];
    if (list == null) return;
    if (list.remove(track.trackId)) {
      await _saveCustomPlaylists();
      statusBanner = '✖ "$name" listesinden çıkarıldı: ${track.title}';
      notifyListeners();
    }
  }

  /// Seçili şarkıdan yola çıkarak aynı sanatçı + arşiv karışımı akıllı radyo başlatır.
  Future<void> startSongRadio(AudiflyTrack seed) async {
    final all = allArchiveTracks;
    if (all.isEmpty) return;
    final sameArtist = seed.artist.trim().isNotEmpty
        ? all
            .where((t) =>
                t.trackId != seed.trackId &&
                t.artist.trim().toLowerCase() ==
                    seed.artist.trim().toLowerCase())
            .toList()
        : <AudiflyTrack>[];
    final others = all
        .where((t) =>
            t.trackId != seed.trackId &&
            !sameArtist.any((s) => s.trackId == t.trackId))
        .toList()
      ..shuffle(_rng);
    sameArtist.shuffle(_rng);
    final radioQueue = <AudiflyTrack>[
      seed,
      ...sameArtist.take(8),
      ...others.take(25),
    ];
    statusBanner = '📻 Şarkı Radyosu başlatıldı: ${seed.title}';
    await playFromPlaylist(radioQueue, 0);
  }

  List<({String artist, int count, String? thumb})> get allArtistsSummary {
    final Map<String, ({int count, String? thumb})> map = {};
    for (final t in allArchiveTracks) {
      final a = t.artist.trim();
      if (a.isEmpty) continue;
      final prev = map[a];
      map[a] = (
        count: (prev?.count ?? 0) + 1,
        thumb: prev?.thumb ?? t.thumbnailUrl,
      );
    }
    final list = map.entries
        .map((e) => (artist: e.key, count: e.value.count, thumb: e.value.thumb))
        .toList()
      ..sort((a, b) => b.count.compareTo(a.count));
    return list;
  }

  Future<void> addTrackToCustomPlaylist(String name, AudiflyTrack track) async {
    final list = customPlaylists[name];
    if (list == null) return;
    if (!list.contains(track.trackId)) {
      list.add(track.trackId);
      await _saveCustomPlaylists();
      statusBanner = '📂 "$name" listesine eklendi: ${track.title}';
    } else {
      statusBanner = 'Bu şarkı zaten "$name" listesinde var.';
    }
    notifyListeners();
  }

  Future<void> _saveCustomPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCustomPlaylists, jsonEncode(customPlaylists));
    _scheduleFirebasePush();
  }

  Future<void> _initShareChannel() async {
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText' && call.arguments is String) {
        await handleSharedText(call.arguments as String);
      } else if (call.method == 'onWidgetAction' && call.arguments is String) {
        final act = call.arguments as String;
        if (act == 'toggle') {
          await togglePlayPause();
        } else if (act == 'next') {
          await playNext();
        } else if (act == 'prev') {
          await playPrevious();
        }
      }
    });
    try {
      final initial =
          await _shareChannel.invokeMethod<String>('getInitialSharedText');
      if (initial != null && initial.trim().isNotEmpty) {
        await handleSharedText(initial);
      }
    } catch (_) {
      // Test ortamı veya desteklenmeyen platform
    }
  }

  /// YouTube şarkı/playlist linkini PC Audifly'a gönderir.
  /// Önce Firebase çevrimdışı inbox'a yazar (PC kapalıyken bile kaybolmaz ve
  /// Telegram'ın bot-kendi-mesajını-okuyamama kısıtına takılmaz).
  Future<bool> sendYouTubeLinkToPc(String url, {String? targetPlaylist}) async {
    final clean = url.trim();
    if (clean.isEmpty) return false;
    bool ok = false;
    if (firebase.isSignedIn) {
      ok = await firebase.enqueueInboxUrl(clean, targetPlaylist: targetPlaylist);
      if (ok) {
        final pl = (targetPlaylist ?? '').trim();
        final entry = pl.isNotEmpty ? 'playlist:$pl|$clean' : clean;
        if (!pendingInboxUrls.contains(entry)) {
          pendingInboxUrls = [...pendingInboxUrls, entry];
          notifyListeners();
        }
      }
    }
    if (isConfigured) {
      final tgOk = await telegram.sendLinkToGroup(botToken, chatId, clean);
      ok = ok || tgOk;
    }
    return ok;
  }

  Future<void> clearPendingInbox() async {
    if (!firebase.isSignedIn) return;
    if (await firebase.clearInboxUrls()) {
      pendingInboxUrls = [];
      statusBanner = '🧹 Bekleyen PC kuyruğu temizlendi.';
      notifyListeners();
    }
  }

  Future<void> handleSharedText(String sharedText) async {
    final text = sharedText.trim();
    if (text.isEmpty) return;
    if (!isConfigured && !firebase.isSignedIn) {
      statusBanner = 'Önce Ayarlar\'dan Google veya Telegram girişi yap.';
      notifyListeners();
      return;
    }
    final ok = await sendYouTubeLinkToPc(text);
    statusBanner = ok
        ? '📲 Link PC kuyruğuna eklendi — PC açılınca otomatik indirilecek!'
        : '🔴 Paylaşılan link gönderilemedi.';
    notifyListeners();
  }

  Future<void> _recordRecent(AudiflyTrack track) async {
    recentTrackIds.remove(track.trackId);
    recentTrackIds.insert(0, track.trackId);
    if (recentTrackIds.length > 30) {
      recentTrackIds.removeRange(30, recentTrackIds.length);
    }
    playCounts[track.trackId] = (playCounts[track.trackId] ?? 0) + 1;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kRecent, recentTrackIds);
    await prefs.setString(_kPlayCounts, jsonEncode(playCounts));
    await prefs.setString(_kLastTrackId, track.trackId);
    await prefs.setInt(_kLastPosMs, 0);
    _scheduleFirebasePush();
  }

  Future<void> setEqEnabled(bool enabled) async {
    eqEnabled = enabled;
    try {
      await equalizer.setEnabled(enabled);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEqEnabled, enabled);
    notifyListeners();
  }

  Future<void> applyEqPreset(String presetName) async {
    final ratios = eqPresets[presetName];
    if (ratios == null) return;
    activeEqPreset = presetName;
    try {
      final params = await equalizer.parameters;
      final bands = params.bands;
      final maxDb = params.maxDecibels;
      final minDb = params.minDecibels;
      for (int i = 0; i < bands.length; i++) {
        final r = i < ratios.length ? ratios[i] : 0.0;
        final gain = r >= 0 ? r * maxDb : r * minDb.abs();
        await bands[i].setGain(gain.clamp(minDb, maxDb));
      }
      if (!eqEnabled && presetName != 'Düz') {
        eqEnabled = true;
        await equalizer.setEnabled(true);
      }
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kEqPreset, activeEqPreset);
    await prefs.setBool(_kEqEnabled, eqEnabled);
    notifyListeners();
  }

  Future<void> setLoudnessBoost(double db) async {
    loudnessBoostDb = db.clamp(0.0, 10.0);
    try {
      await loudness.setEnabled(loudnessBoostDb > 0.1);
      await loudness.setTargetGain(loudnessBoostDb);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kLoudnessDb, loudnessBoostDb);
    notifyListeners();
  }

  bool isFavoriteRadio(String id) => favoriteRadios.any((r) => r.id == id);

  Future<void> toggleFavoriteRadio(RadioStation station) async {
    final idx = favoriteRadios.indexWhere((r) => r.id == station.id);
    if (idx >= 0) {
      favoriteRadios.removeAt(idx);
    } else {
      favoriteRadios.insert(0, station);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFavRadios, RadioStation.encodeList(favoriteRadios));
    notifyListeners();
  }

  Future<void> playRadioStation(RadioStation station) async {
    final gen = ++_playGeneration;
    _pendingResumeMs = 0;
    currentRadio = station;
    _currentTrackOverride = AudiflyTrack(
      trackId: 'radio_${station.id}',
      fileId: '',
      title: station.name,
      artist: station.country.isNotEmpty ? '📻 ${station.country}' : '📻 Canlı Radyo',
      thumbnailUrl: station.favicon,
    );
    isLoadingTrack = true;
    statusBanner = '📻 Bağlanıyor: ${station.name}';
    notifyListeners();
    try {
      final tag = MediaItem(
        id: 'radio_${station.id}',
        title: station.name,
        artist: '📻 Canlı Radyo',
        artUri: (station.favicon != null && station.favicon!.startsWith('http'))
            ? Uri.tryParse(station.favicon!)
            : null,
      );
      await player
          .setAudioSource(
            AudioSource.uri(Uri.parse(station.streamUrl), tag: tag),
          )
          .timeout(const Duration(seconds: 20));
      if (gen != _playGeneration) return;
      await player.setSpeed(1.0);
      await player.setPitch(1.0);
      _fadeGen++;
      await player.setVolume(1.0);
      unawaited(player.play());
      statusBanner = '📻 Canlı: ${station.name}';
    } catch (e) {
      if (gen == _playGeneration) {
        statusBanner = '🔴 Radyo açılamadı: ${station.name}';
      }
    } finally {
      if (gen == _playGeneration) {
        isLoadingTrack = false;
        notifyListeners();
      }
    }
  }

  /// Misafir cihazda Telegram arşivi olmadan doğrudan YouTube ID üzerinden ses akışı çalar
  /// (ör. farklı hesaptaki bir arkadaşla Birlikte Dinle odası).
  Future<bool> playYouTubeDirect(
    String videoId, {
    String title = '',
    String artist = '',
    int startPositionMs = 0,
    bool autoPlay = true,
  }) async {
    final cleanId = videoId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(cleanId)) return false;
    final gen = ++_playGeneration;
    _pendingResumeMs = 0;
    currentRadio = null;
    final displayTitle = title.trim().isNotEmpty ? title.trim() : 'Oda Şarkısı';
    final displayArtist = artist.trim().isNotEmpty ? artist.trim() : 'Audifly Oda';
    final thumb = 'https://i.ytimg.com/vi/$cleanId/hqdefault.jpg';
    _currentTrackOverride = AudiflyTrack(
      trackId: cleanId,
      fileId: '',
      title: displayTitle,
      artist: displayArtist,
      thumbnailUrl: thumb,
    );
    isLoadingTrack = true;
    statusBanner = '🎵 Oda şarkısı yükleniyor: $displayTitle';
    notifyListeners();
    final yt = YoutubeExplode();
    try {
      final manifest = await yt.videos.streamsClient
          .getManifest(cleanId)
          .timeout(const Duration(seconds: 20));
      if (gen != _playGeneration) return false;
      final audioStreams = manifest.audioOnly;
      Uri? streamUri;
      if (audioStreams.isNotEmpty) {
        streamUri = audioStreams.withHighestBitrate().url;
      } else if (manifest.muxed.isNotEmpty) {
        streamUri = manifest.muxed.withHighestBitrate().url;
      }
      if (streamUri == null) {
        statusBanner = '🔴 YouTube ses akışı bulunamadı.';
        return false;
      }
      final tag = MediaItem(
        id: cleanId,
        title: displayTitle,
        artist: displayArtist,
        artUri: Uri.tryParse(thumb),
      );
      await player
          .setAudioSource(AudioSource.uri(streamUri, tag: tag))
          .timeout(const Duration(seconds: 25));
      if (gen != _playGeneration) return false;
      await player.setSpeed(1.0);
      await player.setPitch(1.0);
      _fadeGen++;
      await player.setVolume(1.0);
      if (startPositionMs > 3000) {
        try {
          await player.seek(Duration(milliseconds: startPositionMs));
        } catch (_) {}
      }
      if (autoPlay) {
        unawaited(player.play());
      }
      statusBanner = '👥 Oda: $displayTitle';
      return true;
    } catch (_) {
      if (gen == _playGeneration) {
        statusBanner = '🔴 Oda şarkısı açılamadı: $displayTitle';
      }
      return false;
    } finally {
      yt.close();
      if (gen == _playGeneration) {
        isLoadingTrack = false;
        notifyListeners();
      }
    }
  }

  Future<void> deleteSingleOfflineCache(AudiflyTrack track) async {
    final ok = await telegram.deleteCachedFile(track.trackId);
    if (ok) {
      cachedTrackIds.remove(track.trackId);
      statusBanner = '🗑️ Telefondan temizlendi (Telegram\'da duruyor): ${track.title}';
      notifyListeners();
    }
  }

  Future<void> saveCredentials(String token, String cid) async {
    botToken = token.trim();
    chatId = cid.trim();
    final prefs = await SharedPreferences.getInstance();
    try {
      if (botToken.isNotEmpty) {
        await _secureStorage.write(key: _kToken, value: botToken);
      } else {
        await _secureStorage.delete(key: _kToken);
      }
      await prefs.remove(_kToken);
    } catch (_) {
      await prefs.setString(_kToken, botToken);
    }
    await prefs.setString(_kChatId, chatId);
    notifyListeners();
  }

  void selectPlaylist(int index) {
    final pls = playlists;
    if (index < 0 || index >= pls.length) return;
    _activePlaylistName = pls[index].name;
    notifyListeners();
  }

  Future<void> toggleLike(AudiflyTrack track) async {
    if (likedTrackIds.contains(track.trackId)) {
      likedTrackIds.remove(track.trackId);
    } else {
      likedTrackIds.add(track.trackId);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kLiked, likedTrackIds.toList());
    _scheduleFirebasePush();
    notifyListeners();
  }

  // --- Manuel Kuyruk ("Sıradaki") ---
  void addToQueue(AudiflyTrack track) {
    upNextQueue.add(track);
    statusBanner = '➕ Kuyruğa eklendi: ${track.title}';
    notifyListeners();
  }

  void playNextTrack(AudiflyTrack track) {
    upNextQueue.insert(0, track);
    statusBanner = '⏭ Sırada çalınacak: ${track.title}';
    notifyListeners();
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= upNextQueue.length) return;
    upNextQueue.removeAt(index);
    notifyListeners();
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= upNextQueue.length) return;
    if (newIndex < 0 || newIndex >= upNextQueue.length) return;
    final item = upNextQueue.removeAt(oldIndex);
    upNextQueue.insert(newIndex, item);
    notifyListeners();
  }

  Future<bool> saveQueueAsPlaylist(String name) async {
    final clean = name.trim();
    if (clean.isEmpty || upNextQueue.isEmpty) return false;
    final ids = <String>[];
    if (currentTrack != null) ids.add(currentTrack!.trackId);
    for (final t in upNextQueue) {
      if (!ids.contains(t.trackId)) ids.add(t.trackId);
    }
    customPlaylists[clean] = ids;
    await _saveCustomPlaylists();
    statusBanner = '📂 Kuyruk "$clean" listesi olarak kaydedildi (${ids.length} şarkı).';
    notifyListeners();
    return true;
  }

  Future<void> seekRelative(Duration offset) async {
    final dur = player.duration;
    var target = player.position + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (dur != null && target > dur) target = dur;
    await player.seek(target);
  }

  List<AudiflyTrack> tracksByArtist(String artist) {
    final target = artist.trim().toLowerCase();
    if (target.isEmpty) return const [];
    return allArchiveTracks
        .where((t) => t.artist.trim().toLowerCase() == target)
        .toList();
  }

  void clearQueue() {
    upNextQueue.clear();
    notifyListeners();
  }

  Future<void> playFromUpNext(int index) async {
    if (index < 0 || index >= upNextQueue.length) return;
    _pendingResumeMs = 0;
    final track = upNextQueue.removeAt(index);
    _currentTrackOverride = track;
    await _playTrack(track);
  }

  // --- Senkronizasyon ---
  Future<SyncResult> syncFromTelegram() async {
    final gen = ++_syncGeneration;
    isSyncing = true;
    statusBanner = 'Telegram\'dan senkronize ediliyor…';
    notifyListeners();
    try {
      final res = await telegram.syncFromTelegram(
        botToken,
        chatId,
        knownArtists: _knownArtistsMap(),
      );
      if (gen != _syncGeneration) return res;
      if (res.ok) {
        _rawPlaylists = res.playlists;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
            _kPlaylists, AudiflyPlaylist.encodeList(_rawPlaylists));
        await _refreshCachedIds();
      }
      statusBanner = res.message;
      return res;
    } finally {
      if (gen == _syncGeneration) {
        isSyncing = false;
        notifyListeners();
      }
    }
  }

  Future<void> _refreshCachedIds() async {
    cachedTrackIds.clear();
    for (final pl in _rawPlaylists) {
      for (final t in pl.tracks) {
        if (await telegram.findCachedFile(t.trackId) != null) {
          cachedTrackIds.add(t.trackId);
        }
      }
    }
  }

  // --- Oynatma + Arka Plan Ön Yükleme ---
  Future<void> playFromPlaylist(List<AudiflyTrack> tracks, int index) async {
    if (index < 0 || index >= tracks.length) return;
    _pendingResumeMs = 0;
    currentRadio = null;
    _currentTrackOverride = null;
    _queue = List<AudiflyTrack>.from(tracks);
    _currentIndex = index;
    await _playTrack(_queue[_currentIndex]);
  }

  Future<void> shuffleAndPlay(List<AudiflyTrack> tracks) async {
    if (tracks.isEmpty) return;
    shuffle = true;
    final startIdx = _rng.nextInt(tracks.length);
    await playFromPlaylist(tracks, startIdx);
  }

  Future<void> _playTrack(AudiflyTrack track) async {
    final gen = ++_playGeneration;
    currentRadio = null;
    isLoadingTrack = true;
    statusBanner = null;
    notifyListeners();
    try {
      final artUri = (track.thumbnailUrl != null &&
              track.thumbnailUrl!.startsWith('http'))
          ? Uri.tryParse(track.thumbnailUrl!)
          : null;
      final tag = MediaItem(
        id: track.trackId,
        title: track.title,
        artist: track.artist.isNotEmpty ? track.artist : 'Audifly',
        duration: track.durationSeconds > 0
            ? Duration(seconds: track.durationSeconds)
            : null,
        artUri: artUri,
      );

      AudioSource? source;
      // 1) Kullanıcı çevrimdışı indirdiyse doğrudan diskten çal
      final localFile = await telegram.findCachedFile(track.trackId);
      if (gen != _playGeneration) return;
      if (localFile != null) {
        cachedTrackIds.add(track.trackId);
        source = AudioSource.file(localFile.path, tag: tag);
      } else if (autoCacheOnPlay) {
        // 2) Otomatik önbellek açıksa indirip çal
        final downloaded = await telegram.resolveLocalAudioFile(botToken, track);
        if (gen != _playGeneration) return;
        if (downloaded != null) {
          cachedTrackIds.add(track.trackId);
          source = AudioSource.file(downloaded.path, tag: tag);
        }
      } else {
        // 3) Varsayılan: telefona HİÇ indirmeden doğrudan Telegram'dan akıt (0 MB)
        final streamUrl = await telegram.getFileUrl(botToken, track.fileId);
        if (gen != _playGeneration) return;
        if (streamUrl != null) {
          source = AudioSource.uri(Uri.parse(streamUrl), tag: tag);
        }
      }

      if (source == null) {
        statusBanner = 'Şarkı Telegram\'dan açılamadı: ${track.title}';
        isLoadingTrack = false;
        notifyListeners();
        return;
      }

      await player
          .setAudioSource(source)
          .timeout(const Duration(seconds: 25));
      if (gen != _playGeneration) return;
      await _applySpeedModeToPlayer();
      _fadeGen++;
      await player.setVolume(1.0);
      if (_pendingResumeMs > 0) {
        final seekMs = _pendingResumeMs;
        _pendingResumeMs = 0;
        await player.seek(Duration(milliseconds: seekMs));
      }
      // just_audio'da play() şarkı bitene kadar tamamlanmaz; asla await edilmemeli!
      unawaited(player.play());
      _recordRecent(track);
      if (autoCacheOnPlay) _prefetchNext();
    } catch (e) {
      if (gen == _playGeneration) {
        statusBanner =
            'Oynatma hatası: ${TelegramService.redact(e.toString(), botToken)}';
      }
    } finally {
      if (gen == _playGeneration) {
        isLoadingTrack = false;
        notifyListeners();
      }
    }
  }

  /// Sıradaki şarkıyı arka planda sessizce telefon önbelleğine indirir (0 ms geçiş).
  void _prefetchNext() {
    AudiflyTrack? nextTrack;
    if (upNextQueue.isNotEmpty) {
      nextTrack = upNextQueue.first;
    } else if (_queue.isNotEmpty && _currentIndex + 1 < _queue.length) {
      nextTrack = _queue[_currentIndex + 1];
    }
    if (nextTrack == null) return;
    if (cachedTrackIds.contains(nextTrack.trackId) ||
        _prefetching.contains(nextTrack.trackId)) {
      return;
    }
    final target = nextTrack;
    _prefetching.add(target.trackId);
    telegram.resolveLocalAudioFile(botToken, target).then((file) {
      _prefetching.remove(target.trackId);
      if (file != null) {
        cachedTrackIds.add(target.trackId);
        notifyListeners();
      }
    }).catchError((_) {
      _prefetching.remove(target.trackId);
    });
  }

  Future<void> togglePlayPause() async {
    if (isLoadingTrack) return;
    if (player.playing) {
      final fgen = ++_fadeGen;
      try {
        await _fadeVolume(1.0, 0.0, const Duration(milliseconds: 120), fgen);
        if (fgen != _fadeGen) return;
        await player.pause();
      } finally {
        try {
          await player.setVolume(1.0);
        } catch (_) {}
      }
      _flushListenDelta();
      _persistSessionState();
    } else if (currentTrack != null) {
      if (player.audioSource == null) {
        await _playTrack(currentTrack!);
        return;
      }
      final fgen = ++_fadeGen;
      try {
        await player.setVolume(0.0);
        unawaited(player.play());
        await _fadeVolume(0.0, 1.0, const Duration(milliseconds: 150), fgen);
      } finally {
        if (fgen == _fadeGen) {
          try {
            await player.setVolume(1.0);
          } catch (_) {}
        }
      }
    }
    notifyListeners();
  }

  Future<void> _fadeVolume(
      double from, double to, Duration duration, int gen) async {
    const steps = 6;
    final stepMs = duration.inMilliseconds ~/ steps;
    for (int i = 1; i <= steps; i++) {
      if (gen != _fadeGen) return;
      final v = from + (to - from) * (i / steps);
      try {
        await player.setVolume(v.clamp(0.0, 1.0));
      } catch (_) {
        return;
      }
      await Future<void>.delayed(Duration(milliseconds: stepMs));
    }
  }

  Future<void> playNext() async {
    _pendingResumeMs = 0;
    if (upNextQueue.isNotEmpty) {
      final next = upNextQueue.removeAt(0);
      _currentTrackOverride = next;
      await _playTrack(next);
      return;
    }
    if (_queue.isEmpty) return;
    _currentTrackOverride = null;
    if (shuffle && _queue.length > 1) {
      int next = _currentIndex;
      while (next == _currentIndex) {
        next = _rng.nextInt(_queue.length);
      }
      _currentIndex = next;
    } else if (_currentIndex + 1 < _queue.length) {
      _currentIndex++;
    } else if (repeatMode == AudiflyRepeatMode.all) {
      _currentIndex = 0;
    } else {
      return;
    }
    await _playTrack(_queue[_currentIndex]);
  }

  Future<void> playPrevious() async {
    _pendingResumeMs = 0;
    if (_queue.isEmpty && _currentTrackOverride == null) return;
    if (player.position.inSeconds > 3) {
      await player.seek(Duration.zero);
      return;
    }
    _currentTrackOverride = null;
    if (_currentIndex > 0) {
      _currentIndex--;
    } else if (repeatMode == AudiflyRepeatMode.all && _queue.isNotEmpty) {
      _currentIndex = _queue.length - 1;
    }
    if (_currentIndex >= 0 && _currentIndex < _queue.length) {
      await _playTrack(_queue[_currentIndex]);
    }
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    notifyListeners();
  }

  void cycleRepeat() {
    repeatMode = switch (repeatMode) {
      AudiflyRepeatMode.off => AudiflyRepeatMode.all,
      AudiflyRepeatMode.all => AudiflyRepeatMode.one,
      AudiflyRepeatMode.one => AudiflyRepeatMode.off,
    };
    notifyListeners();
  }

  // --- Ses Hızı / Modları (Normal / Slowed / Speed Up / Nightcore) ---
  Future<void> setSpeedMode(AudiflySpeedMode mode) async {
    speedMode = mode;
    await _applySpeedModeToPlayer();
    statusBanner = '${mode.label} (${mode.speed.toStringAsFixed(2)}x)';
    notifyListeners();
  }

  Future<void> _applySpeedModeToPlayer() async {
    try {
      await player.setSpeed(speedMode.speed);
      await player.setPitch(speedMode.pitch);
    } catch (_) {}
  }

  // --- Uyku Zamanlayıcısı ---
  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepAfterCurrentTrack = false;
    if (duration == null) {
      _sleepUntil = null;
      statusBanner = '🌙 Uyku zamanlayıcısı iptal edildi.';
      notifyListeners();
      return;
    }
    _sleepUntil = DateTime.now().add(duration);
    statusBanner = '🌙 Uyku zamanlayıcısı: ${duration.inMinutes} dk';
    _sleepTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (_sleepUntil == null) return;
      if (DateTime.now().isAfter(_sleepUntil!)) {
        _sleepTimer?.cancel();
        _sleepTimer = null;
        _sleepUntil = null;
        await player.pause();
        statusBanner = '🌙 Uyku zamanlayıcısı doldu, müzik duraklatıldı.';
        notifyListeners();
      } else {
        notifyListeners();
      }
    });
    notifyListeners();
  }

  void setSleepAfterTrack() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepUntil = null;
    sleepAfterCurrentTrack = true;
    statusBanner = '🌙 Bu şarkı bitince duraklatılacak.';
    notifyListeners();
  }

  Future<void> _handleTrackCompleted() async {
    if (isLoadingTrack) return;
    final now = DateTime.now();
    if (_lastRepeatOneAt != null &&
        now.difference(_lastRepeatOneAt!) < const Duration(milliseconds: 800)) {
      return;
    }
    _lastRepeatOneAt = now;
    if (currentRadio != null) {
      statusBanner = '📻 Radyo yayını kesildi: ${currentRadio!.name}';
      notifyListeners();
      return;
    }
    if (sleepAfterCurrentTrack) {
      sleepAfterCurrentTrack = false;
      await player.pause();
      statusBanner = '🌙 Şarkı bitti, müzik duraklatıldı.';
      notifyListeners();
      return;
    }
    if (repeatMode == AudiflyRepeatMode.one) {
      await player.seek(Duration.zero);
      unawaited(player.play());
      return;
    }
    if (_completedHandledGen == _playGeneration) return;
    _completedHandledGen = _playGeneration;
    await playNext();
  }

  // --- Tek Şarkı & Tüm Liste Çevrimdışı İndirme ---
  Future<bool> downloadSingleOffline(AudiflyTrack track) async {
    if (cachedTrackIds.contains(track.trackId)) return true;
    statusBanner = '⬇️ İndiriliyor: ${track.title}';
    notifyListeners();
    final file = await telegram.resolveLocalAudioFile(botToken, track);
    if (file != null) {
      cachedTrackIds.add(track.trackId);
      statusBanner = '✅ Çevrimdışı hazır: ${track.title}';
      notifyListeners();
      return true;
    }
    statusBanner = '🔴 İndirilemedi: ${track.title}';
    notifyListeners();
    return false;
  }

  Future<void> downloadPlaylistOffline(List<AudiflyTrack> tracks) async {
    if (isBatchDownloading) return;
    final missing =
        tracks.where((t) => !cachedTrackIds.contains(t.trackId)).toList();
    if (missing.isEmpty) {
      statusBanner = '✅ Bu listedeki tüm şarkılar zaten telefonda çevrimdışı hazır!';
      notifyListeners();
      return;
    }
    isBatchDownloading = true;
    _batchCancelRequested = false;
    batchDone = 0;
    batchTotal = missing.length;
    notifyListeners();

    int okCount = 0;
    for (final track in missing) {
      if (_batchCancelRequested) break;
      final file = await telegram.resolveLocalAudioFile(botToken, track);
      batchDone++;
      if (file != null) {
        cachedTrackIds.add(track.trackId);
        okCount++;
      }
      notifyListeners();
    }
    isBatchDownloading = false;
    statusBanner = _batchCancelRequested
        ? '⏹ İndirme iptal edildi ($okCount/$batchTotal indirildi).'
        : '✅ Çevrimdışı indirme tamamlandı ($okCount/$batchTotal şarkı hazır)!';
    notifyListeners();
  }

  void cancelBatchDownload() {
    _batchCancelRequested = true;
  }

  Future<({int count, int bytes})> clearOfflineCache() async {
    final res = await telegram.clearCache();
    cachedTrackIds.clear();
    notifyListeners();
    return res;
  }

  // --- Firebase Bulut Senkronizasyonu (PC ↔ Mobil) ---
  bool get isFirebaseSignedIn => firebase.isSignedIn;
  String get firebaseEmail => firebase.email;

  Future<FirebaseAuthResult> firebaseSignInWithGoogle() async {
    final res = await firebase.signInWithGoogle(
      launchUrl: (url) async {
        try {
          final ok = await _shareChannel.invokeMethod<bool>('openUrl', url);
          return ok == true;
        } catch (_) {
          return false;
        }
      },
    );
    if (res.ok) {
      await _persistFirebaseSession();
      _startFirebasePolling();
      await syncWithFirebase(silent: false);
    }
    notifyListeners();
    return res;
  }

  Future<FirebaseAuthResult> firebaseSignIn(String email, String password) async {
    final res = await firebase.signIn(email, password);
    if (res.ok) {
      await _persistFirebaseSession();
      _startFirebasePolling();
      await syncWithFirebase(silent: false);
    }
    notifyListeners();
    return res;
  }

  Future<FirebaseAuthResult> firebaseSignUp(String email, String password) async {
    final res = await firebase.signUp(email, password);
    if (res.ok) {
      await _persistFirebaseSession();
      _startFirebasePolling();
      await syncWithFirebase(silent: false);
    }
    notifyListeners();
    return res;
  }

  Future<void> firebaseSignOut() async {
    _fbPushTimer?.cancel();
    _fbPollTimer?.cancel();
    firebase.signOut();
    firebaseUsername = '';
    remotePlayback = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kFbEmail);
    await prefs.remove(_kFbUid);
    await prefs.remove(_kFbUsername);
    try {
      await _secureStorage.delete(key: _kFbRefreshToken);
    } catch (_) {}
    statusBanner = '🔥 Firebase oturumu kapatıldı.';
    notifyListeners();
  }

  Future<bool> setFirebaseUsername(String username) async {
    final clean = username.trim();
    if (!RegExp(r'^[A-Za-z0-9._-]{3,32}$').hasMatch(clean)) return false;
    final ok = await firebase.pushProfileUsername(clean);
    if (ok) {
      firebaseUsername = clean;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kFbUsername, clean);
      notifyListeners();
    }
    return ok;
  }

  Future<bool> updateProfile({
    required String displayName,
    required String bio,
    required String avatarEmoji,
    required String avatarColor,
    String? avatarPhoto,
  }) async {
    profileDisplayName = displayName.trim();
    profileBio = bio.trim();
    profileAvatarEmoji = avatarEmoji.trim().isEmpty ? '🎧' : avatarEmoji.trim();
    profileAvatarColor = avatarColor.trim().isEmpty ? '#FF7A3D' : avatarColor.trim();
    if (avatarPhoto != null) {
      profileAvatarPhoto = avatarPhoto.trim();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFbDisplayName, profileDisplayName);
    await prefs.setString(_kFbBio, profileBio);
    await prefs.setString(_kFbAvatarEmoji, profileAvatarEmoji);
    await prefs.setString(_kFbAvatarColor, profileAvatarColor);
    await prefs.setString(_kFbAvatarPhoto, profileAvatarPhoto);
    notifyListeners();
    if (firebase.isSignedIn && firebaseUsername.isNotEmpty) {
      return firebase.pushProfile(
        username: firebaseUsername,
        displayName: profileDisplayName,
        bio: profileBio,
        avatarEmoji: profileAvatarEmoji,
        avatarColor: profileAvatarColor,
        avatarPhoto: profileAvatarPhoto,
        telegramBotToken: botToken,
        telegramChatId: chatId,
      );
    }
    return true;
  }

  Future<void> refreshProfileFromCloud() async {
    if (!firebase.isSignedIn) return;
    final p = await firebase.pullProfile();
    if (p == null) return;
    firebaseUsername = p.username;
    if (p.displayName.isNotEmpty) profileDisplayName = p.displayName;
    if (p.bio.isNotEmpty) profileBio = p.bio;
    profileAvatarEmoji = p.avatarEmoji;
    profileAvatarColor = p.avatarColor;
    if (p.avatarPhoto.isNotEmpty) profileAvatarPhoto = p.avatarPhoto;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFbUsername, firebaseUsername);
    await prefs.setString(_kFbDisplayName, profileDisplayName);
    await prefs.setString(_kFbBio, profileBio);
    await prefs.setString(_kFbAvatarEmoji, profileAvatarEmoji);
    await prefs.setString(_kFbAvatarColor, profileAvatarColor);
    await prefs.setString(_kFbAvatarPhoto, profileAvatarPhoto);

    // Hesaba tanımlı Telegram köprü bilgileri bulutta varsa otomatik uygula ve şarkıları çek!
    if (p.telegramBotToken.isNotEmpty && p.telegramChatId.isNotEmpty) {
      final changed = p.telegramBotToken != botToken || p.telegramChatId != chatId;
      if (changed) {
        await saveCredentials(p.telegramBotToken, p.telegramChatId);
        unawaited(syncFromTelegram());
      } else if (allArchiveTracks.isEmpty) {
        unawaited(syncFromTelegram());
      }
    }
    notifyListeners();
  }

  Future<void> _persistFirebaseSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFbEmail, firebase.email);
    await prefs.setString(_kFbUid, firebase.uid);
    await refreshProfileFromCloud();
    try {
      await _secureStorage.write(
        key: _kFbRefreshToken,
        value: firebase.refreshToken,
      );
    } catch (_) {}
  }

  void _startFirebasePolling() {
    _fbPollTimer?.cancel();
    _fbPollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (firebase.isSignedIn) {
        unawaited(_pollFirebaseBackground());
      }
    });
  }

  void _scheduleFirebasePush() {
    _lastLocalLibraryEditMs = DateTime.now().millisecondsSinceEpoch;
    if (!firebase.isSignedIn) return;
    _fbPushTimer?.cancel();
    _fbPushTimer = Timer(const Duration(seconds: 4), () {
      if (firebase.isSignedIn) {
        unawaited(firebase.pushLibrary(
          playlists: customPlaylists,
          likedIds: likedTrackIds,
          recentIds: recentTrackIds,
          playCounts: playCounts,
        ));
      }
    });
  }

  void _scheduleMobilePlaybackPush({required bool playing}) {
    if (!firebase.isSignedIn || currentRadio != null) return;
    final cur = currentTrack;
    if (cur == null) return;
    _fbPbTimer?.cancel();
    _fbPbTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!firebase.isSignedIn || currentRadio != null) return;
      final t = currentTrack;
      if (t == null) return;
      if (activeRoom != null && isRoomHost) {
        unawaited(_pollRoomOnce());
      }
      unawaited(firebase.pushPlayback(
        title: t.title,
        artist: t.artist,
        trackKey: t.trackId,
        playing: playing,
        positionMs: player.position.inMilliseconds,
        durationMs: (player.duration ?? Duration.zero).inMilliseconds,
      ));
    });
  }

  Future<void> _pollFirebaseBackground() async {
    if (!firebase.isSignedIn) return;
    try {
      final remotePb = await firebase.pullPlayback();
      if (remotePb != null && remotePb.device == 'pc') {
        final ageMs = DateTime.now().millisecondsSinceEpoch - remotePb.updatedAt;
        remotePlayback = (remotePb.playing && ageMs < 90 * 1000) ? remotePb : null;
      } else {
        remotePlayback = null;
      }

      final cur = currentTrack;
      if (cur != null && currentRadio == null && player.playing) {
        await firebase.pushPlayback(
          title: cur.title,
          artist: cur.artist,
          trackKey: cur.trackId,
          playing: true,
          positionMs: player.position.inMilliseconds,
          durationMs: (player.duration ?? Duration.zero).inMilliseconds,
        );
      }

      // PC'den gelen mobil kumanda komutu (ör. PC devraldığında telefonu duraklat)
      final cmd = await firebase.pullCommand();
      if (cmd != null &&
          cmd['target'] == 'mobile' &&
          cmd['consumed'] != true) {
        final cid = (cmd['id'] ?? '').toString();
        final createdAt = (cmd['createdAt'] as num?)?.toInt() ?? 0;
        final ageMs = DateTime.now().millisecondsSinceEpoch - createdAt;
        if (cid.isNotEmpty && cid != _lastMobileCmdId && ageMs < 60 * 1000) {
          _lastMobileCmdId = cid;
          await firebase.markCommandConsumed(cmd);
          final act = (cmd['action'] ?? '').toString();
          if (act == 'toggle' && player.playing) {
            await player.pause();
            statusBanner = '🖥️ Şarkı PC\'ye devredildi.';
          } else if (act == 'next') {
            await playNext();
          } else if (act == 'prev') {
            await playPrevious();
          }
        }
      }

      final prevPendingCount = pendingInboxUrls.length;
      pendingInboxUrls = await firebase.pullInboxUrls();
      bool shouldRefreshTelegram =
          prevPendingCount > 0 && pendingInboxUrls.isEmpty;

      final remoteLib = await firebase.pullLibrary();
      if (remoteLib != null && remoteLib.updatedBy == 'pc') {
        await _mergeRemoteLibrary(remoteLib);
        if (_lastPcLibraryTs > 0 && remoteLib.updatedAt > _lastPcLibraryTs) {
          shouldRefreshTelegram = true;
        }
        _lastPcLibraryTs = remoteLib.updatedAt;
      }
      if (shouldRefreshTelegram && isConfigured) {
        unawaited(_silentStartupSync());
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<bool> syncWithFirebase({bool silent = false}) async {
    if (!firebase.isSignedIn || isFirebaseSyncing) return false;
    isFirebaseSyncing = true;
    if (!silent) {
      statusBanner = '🔥 Firebase ile senkronize ediliyor…';
      notifyListeners();
    }
    try {
      final remoteLib = await firebase.pullLibrary();
      if (remoteLib != null) {
        await _mergeRemoteLibrary(remoteLib);
      }
      final ok = await firebase.pushLibrary(
        playlists: customPlaylists,
        likedIds: likedTrackIds,
        recentIds: recentTrackIds,
        playCounts: playCounts,
      );
      final remotePb = await firebase.pullPlayback();
      if (remotePb != null && remotePb.device == 'pc') {
        final ageMs = DateTime.now().millisecondsSinceEpoch - remotePb.updatedAt;
        remotePlayback = (remotePb.playing && ageMs < 90 * 1000) ? remotePb : null;
      }
      if (!silent) {
        statusBanner = ok
            ? '🔥 Firebase senkronizasyonu tamamlandı!'
            : '🔴 Firebase senkronizasyonu başarısız.';
      }
      return ok;
    } finally {
      isFirebaseSyncing = false;
      notifyListeners();
    }
  }

  Future<void> _mergeRemoteLibrary(RemoteLibraryState remote) async {
    bool changed = false;
    final remoteIsNewer = remote.updatedAt > _lastLocalLibraryEditMs;
    if (remoteIsNewer && remote.updatedBy == 'pc') {
      final remoteSet = remote.likedIds.toSet();
      if (remoteSet.length != likedTrackIds.length ||
          !likedTrackIds.containsAll(remoteSet)) {
        likedTrackIds
          ..clear()
          ..addAll(remoteSet);
        changed = true;
      }
    } else {
      for (final id in remote.likedIds) {
        if (likedTrackIds.add(id)) changed = true;
      }
    }
    for (final entry in remote.playCounts.entries) {
      final cur = playCounts[entry.key] ?? 0;
      if (entry.value > cur) {
        playCounts[entry.key] = entry.value;
        changed = true;
      }
    }
    for (final id in remote.recentIds.reversed) {
      if (!recentTrackIds.contains(id)) {
        recentTrackIds.insert(0, id);
        changed = true;
      }
    }
    if (recentTrackIds.length > 50) {
      recentTrackIds.removeRange(50, recentTrackIds.length);
    }
    for (final entry in remote.playlists.entries) {
      final existing = customPlaylists[entry.key];
      if (existing == null) {
        if (entry.value.isNotEmpty) {
          customPlaylists[entry.key] = List<String>.from(entry.value);
          changed = true;
        }
      } else {
        for (final id in entry.value) {
          if (!existing.contains(id)) {
            existing.add(id);
            changed = true;
          }
        }
      }
    }
    if (changed) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kLiked, likedTrackIds.toList());
      await prefs.setStringList(_kRecent, recentTrackIds);
      await prefs.setString(_kCustomPlaylists, jsonEncode(customPlaylists));
      await prefs.setString(_kPlayCounts, jsonEncode(playCounts));
    }
  }

  Future<void> continueFromRemotePlayback() async {
    final pb = remotePlayback;
    if (pb == null || pb.trackKey.isEmpty) return;
    final all = allArchiveTracks;
    final idx = all.indexWhere((t) => t.trackId == pb.trackKey);
    if (idx < 0) {
      statusBanner = 'Bu şarkı henüz Telegram arşivinde yok: ${pb.title}';
      notifyListeners();
      return;
    }
    await playFromPlaylist(all, idx);
    if (pb.positionMs > 3000) {
      try {
        await player.seek(Duration(milliseconds: pb.positionMs));
      } catch (_) {}
    }
  }

  Future<bool> sendPcCommand(
    String action, {
    String? trackKey,
    int? positionMs,
    int? volume,
    String? label,
  }) async {
    if (!firebase.isSignedIn) {
      statusBanner = 'PC kumandası için Ayarlar\'dan Firebase\'e giriş yap.';
      notifyListeners();
      return false;
    }
    final ok = await firebase.sendCommand(
      action: action,
      target: 'pc',
      trackKey: trackKey,
      positionMs: positionMs,
      volume: volume,
    );
    statusBanner = ok
        ? '🖥️ PC\'ye gönderildi: ${label ?? action}'
        : '🔴 PC komutu gönderilemedi.';
    notifyListeners();
    if (ok) {
      Future.delayed(const Duration(seconds: 3), () {
        if (firebase.isSignedIn) unawaited(_pollFirebaseBackground());
      });
    }
    return ok;
  }

  Future<bool> playTrackOnPc(AudiflyTrack track) => sendPcCommand(
        'play_track',
        trackKey: track.trackId,
        label: '${track.title} (PC\'de çal)',
      );

  /// Telefonda çalan şarkıyı kaldığı saniyeden PC'ye devredip telefonu duraklatır.
  Future<bool> handoffCurrentTrackToPc() async {
    final cur = currentTrack;
    if (cur == null || currentRadio != null) return false;
    final posMs = player.position.inMilliseconds;
    final ok = await sendPcCommand(
      'play_track',
      trackKey: cur.trackId,
      positionMs: posMs,
      label: '${cur.title} PC\'ye aktarıldı',
    );
    if (ok && player.playing) {
      await player.pause();
    }
    return ok;
  }

  // --- Birlikte Dinle (Firebase Bulut Oda — arka planda kalıcı) ---
  ListenRoomState? activeRoom;
  bool isRoomHost = false;
  bool isRoomBusy = false;
  String roomStatus = '';
  Timer? _roomPollTimer;
  String _lastSyncedRoomTrackKey = '';

  String get _roomDisplayName {
    if (profileDisplayName.isNotEmpty) return profileDisplayName;
    if (firebaseUsername.isNotEmpty) return '@$firebaseUsername';
    return 'Dinleyici';
  }

  String _generateRoomCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(6, (_) => chars[_rng.nextInt(chars.length)]).join();
  }

  Future<bool> createListenRoom() async {
    if (!isFirebaseSignedIn) {
      roomStatus = 'Önce Ayarlar\'dan Google/Firebase girişi yap.';
      notifyListeners();
      return false;
    }
    isRoomBusy = true;
    roomStatus = '⏳ Oda oluşturuluyor…';
    notifyListeners();
    final code = _generateRoomCode();
    final cur = currentTrack;
    final me = _roomDisplayName;
    final room = ListenRoomState(
      code: code,
      hostUid: firebase.uid,
      hostName: me,
      trackKey: cur?.trackId ?? '',
      title: cur?.title ?? '',
      artist: cur?.artist ?? '',
      playing: isPlaying,
      positionMs: player.position.inMilliseconds,
      members: [me],
      messages: ['🎵 $me odayı kurdu!'],
    );
    final ok = await firebase.putRoom(room);
    isRoomBusy = false;
    if (ok) {
      activeRoom = room;
      isRoomHost = true;
      _lastSyncedRoomTrackKey = '';
      roomStatus = '🟢 Oda hazır: $code';
      _startRoomPolling();
    } else {
      roomStatus = '🔴 Oda oluşturulamadı.';
    }
    notifyListeners();
    return ok;
  }

  Future<bool> joinListenRoom(String rawCode) async {
    final code = rawCode.trim().toUpperCase();
    if (code.length != 6) {
      roomStatus = '6 haneli oda kodunu gir (ör. AF82K1).';
      notifyListeners();
      return false;
    }
    if (!isFirebaseSignedIn) {
      roomStatus = 'Önce Ayarlar\'dan Google/Firebase girişi yap.';
      notifyListeners();
      return false;
    }
    isRoomBusy = true;
    roomStatus = '⏳ Odaya katılınıyor…';
    notifyListeners();
    final existing = await firebase.getRoom(code);
    if (existing == null) {
      isRoomBusy = false;
      roomStatus = '🔴 "$code" kodlu oda bulunamadı.';
      notifyListeners();
      return false;
    }
    final me = _roomDisplayName;
    final updatedMembers = [...existing.members];
    if (!updatedMembers.contains(me)) updatedMembers.add(me);
    final updatedMsgs = [...existing.messages, '👋 $me odaya katıldı!'];
    final joined = ListenRoomState(
      code: existing.code,
      hostUid: existing.hostUid,
      hostName: existing.hostName,
      trackKey: existing.trackKey,
      title: existing.title,
      artist: existing.artist,
      playing: existing.playing,
      positionMs: existing.positionMs,
      members: updatedMembers,
      messages: updatedMsgs,
    );
    await firebase.putRoom(joined);
    isRoomBusy = false;
    activeRoom = joined;
    isRoomHost = false;
    _lastSyncedRoomTrackKey = '';
    roomStatus = '🟢 Odaya katıldın: $code';
    notifyListeners();
    _startRoomPolling();
    unawaited(_syncGuestRoomPlayback(joined));
    return true;
  }

  void _startRoomPolling() {
    _roomPollTimer?.cancel();
    _roomPollTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => unawaited(_pollRoomOnce()),
    );
  }

  Future<void> _pollRoomOnce() async {
    final r = activeRoom;
    if (r == null) return;
    if (isRoomHost) {
      final cur = currentTrack;
      final latest = await firebase.getRoom(r.code);
      if (activeRoom == null || activeRoom!.code != r.code) return;
      final updated = ListenRoomState(
        code: r.code,
        hostUid: r.hostUid,
        hostName: r.hostName,
        trackKey: cur?.trackId ?? '',
        title: cur?.title ?? '',
        artist: cur?.artist ?? '',
        playing: isPlaying,
        positionMs: player.position.inMilliseconds,
        members: latest?.members ?? r.members,
        messages: latest?.messages ?? r.messages,
      );
      await firebase.putRoom(updated);
      if (activeRoom != null && activeRoom!.code == r.code) {
        activeRoom = updated;
        notifyListeners();
      }
    } else {
      final latest = await firebase.getRoom(r.code);
      if (latest != null && activeRoom != null && activeRoom!.code == r.code) {
        activeRoom = latest;
        notifyListeners();
        await _syncGuestRoomPlayback(latest);
      }
    }
  }

  Future<void> _syncGuestRoomPlayback(ListenRoomState room) async {
    final tkey = room.trackKey.trim();
    final titleLow = room.title.trim().toLowerCase();
    if (tkey.isEmpty && titleLow.isEmpty) return;
    final syncId = tkey.isNotEmpty ? tkey : 'title:$titleLow';
    if (syncId != _lastSyncedRoomTrackKey) {
      final all = allArchiveTracks;
      var idx = tkey.isNotEmpty
          ? all.indexWhere((t) => t.trackId == tkey)
          : -1;
      if (idx < 0 && titleLow.isNotEmpty) {
        idx = all.indexWhere((t) => t.title.trim().toLowerCase() == titleLow);
      }
      if (idx >= 0) {
        _lastSyncedRoomTrackKey = syncId;
        await playFromPlaylist(all, idx);
        if (room.positionMs > 3000) {
          try {
            await player.seek(Duration(milliseconds: room.positionMs));
          } catch (_) {}
        }
        if (!room.playing && isPlaying) {
          await player.pause();
        }
        roomStatus = '🟢 Senkronize: ${all[idx].title}';
        notifyListeners();
        return;
      } else if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(tkey)) {
        _lastSyncedRoomTrackKey = syncId;
        roomStatus = '⏳ YouTube üzerinden bağlanılıyor: ${room.title}';
        notifyListeners();
        final ok = await playYouTubeDirect(
          tkey,
          title: room.title,
          artist: room.artist,
          startPositionMs: room.positionMs,
          autoPlay: room.playing,
        );
        roomStatus = ok
            ? '🟢 Canlı senkronize: ${room.title}'
            : '🔴 Şarkı çalınamadı: ${room.title}';
        if (!ok) {
          _lastSyncedRoomTrackKey = '';
        }
        notifyListeners();
        return;
      } else {
        roomStatus =
            '⚠️ "${room.title.isNotEmpty ? room.title : tkey}" bu cihazda çalınamadı.';
        notifyListeners();
        return;
      }
    }
    if (!room.playing && isPlaying) {
      await player.pause();
    } else if (room.playing && !isPlaying) {
      unawaited(player.play());
    }
  }

  Future<void> sendRoomMessage(String rawText) async {
    final r = activeRoom;
    final text = rawText.trim();
    if (r == null || text.isEmpty) return;
    final latest = await firebase.getRoom(r.code) ?? r;
    if (activeRoom == null || activeRoom!.code != r.code) return;
    final updated = ListenRoomState(
      code: latest.code,
      hostUid: latest.hostUid,
      hostName: latest.hostName,
      trackKey: latest.trackKey,
      title: latest.title,
      artist: latest.artist,
      playing: latest.playing,
      positionMs: latest.positionMs,
      members: latest.members,
      messages: [...latest.messages, '$_roomDisplayName: $text'],
    );
    activeRoom = updated;
    notifyListeners();
    await firebase.putRoom(updated);
  }

  void leaveListenRoom() {
    _roomPollTimer?.cancel();
    _roomPollTimer = null;
    activeRoom = null;
    isRoomHost = false;
    _lastSyncedRoomTrackKey = '';
    roomStatus = 'Odadan ayrıldın.';
    notifyListeners();
  }

  @override
  void dispose() {
    _roomPollTimer?.cancel();
    _sessionSaveTimer?.cancel();
    _sleepTimer?.cancel();
    _fbPushTimer?.cancel();
    _fbPbTimer?.cancel();
    _fbPollTimer?.cancel();
    _stateSub?.cancel();
    _playerErrorSub?.cancel();
    player.dispose();
    telegram.dispose();
    lyrics.dispose();
    radio.dispose();
    firebase.dispose();
    youtubeSearch.dispose();
    updater.dispose();
    super.dispose();
  }
}
