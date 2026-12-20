import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/track.dart';

class SyncResult {
  final bool ok;
  final String message;
  final List<AudiflyPlaylist> playlists;

  const SyncResult({
    required this.ok,
    required this.message,
    this.playlists = const [],
  });
}

class TelegramService {
  static const String _apiBase = 'https://api.telegram.org';
  static const String _libraryBackupKey = '__audifly_library_backup__';
  static const int maxPhoneCacheBytes = 1024 * 1024 * 1024; // 1 GB LRU sınır
  static final RegExp _botTokenRe = RegExp(r'bot[0-9]+:[A-Za-z0-9_-]+');

  /// Hata mesajlarında URL içindeki Telegram Bot Token'ını gizler.
  static String redact(String s, [String? rawToken]) {
    var out = s.replaceAll(_botTokenRe, 'bot***');
    if (rawToken != null && rawToken.trim().isNotEmpty) {
      out = out.replaceAll(rawToken.trim(), '***');
    }
    return out;
  }

  final http.Client _client;
  final Map<String, Future<File?>> _inFlight = {};

  TelegramService({http.Client? client}) : _client = client ?? http.Client();

  Future<({bool ok, String message})> testConnection(
      String botToken, String chatId) async {
    final token = botToken.trim();
    final cid = chatId.trim();
    if (token.isEmpty) return (ok: false, message: 'Bot Token boş.');
    if (cid.isEmpty) return (ok: false, message: 'Kanal / Chat ID boş.');

    try {
      final meResp = await _client
          .get(Uri.parse('$_apiBase/bot$token/getMe'))
          .timeout(const Duration(seconds: 10));
      final meJson = jsonDecode(meResp.body) as Map<String, dynamic>;
      if (meResp.statusCode != 200 || meJson['ok'] != true) {
        return (ok: false, message: 'Bot Token geçersiz.');
      }
      final botUser =
          ((meJson['result'] as Map?)?['username'] ?? 'bot').toString();

      final chatResp = await _client
          .get(Uri.parse('$_apiBase/bot$token/getChat')
              .replace(queryParameters: {'chat_id': cid}))
          .timeout(const Duration(seconds: 10));
      final chatJson = jsonDecode(chatResp.body) as Map<String, dynamic>;
      if (chatResp.statusCode != 200 || chatJson['ok'] != true) {
        return (
          ok: false,
          message:
              'Grup/kanal bulunamadı. @$botUser botunun grupta yönetici olduğundan ve Chat ID\'nin doğru olduğundan emin ol.'
        );
      }
      final title = ((chatJson['result'] as Map?)?['title'] ?? cid).toString();
      return (ok: true, message: 'Bağlantı başarılı! @$botUser → $title');
    } catch (e) {
      return (ok: false, message: 'Bağlantı hatası: ${redact(e.toString(), token)}');
    }
  }

  Future<String?> getFileUrl(String token, String fileId) async {
    final resp = await _client
        .get(Uri.parse('$_apiBase/bot$token/getFile')
            .replace(queryParameters: {'file_id': fileId}))
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (data['ok'] != true) return null;
    final path = ((data['result'] as Map?)?['file_path'] ?? '').toString();
    if (path.isEmpty) return null;
    return '$_apiBase/file/bot$token/${path.replaceFirst(RegExp(r'^/+'), '')}';
  }

  /// PC'deki Audifly'ın sabitlediği `audifly_telegram_index.json` (ve varsa
  /// `audifly_library_backup.json`) dosyasını çekip çalma listelerini kurar.
  Future<SyncResult> syncFromTelegram(
    String botToken,
    String chatId, {
    Map<String, String>? knownArtists,
  }) async {
    final token = botToken.trim();
    final cid = chatId.trim();
    if (token.isEmpty || cid.isEmpty) {
      return const SyncResult(
          ok: false, message: 'Önce Ayarlar\'dan Bot Token ve Chat ID gir.');
    }

    try {
      final chatResp = await _client
          .get(Uri.parse('$_apiBase/bot$token/getChat')
              .replace(queryParameters: {'chat_id': cid}))
          .timeout(const Duration(seconds: 12));
      if (chatResp.statusCode != 200) {
        return SyncResult(
            ok: false,
            message: 'Kanal okunamadı (HTTP ${chatResp.statusCode}).');
      }
      final chatData = jsonDecode(chatResp.body) as Map<String, dynamic>;
      if (chatData['ok'] != true) {
        return const SyncResult(
            ok: false, message: 'Kanal erişilemiyor, ayarları kontrol et.');
      }

      final pinned = (chatData['result'] as Map?)?['pinned_message'] as Map?;
      final doc = pinned?['document'] as Map?;
      final indexFileId = doc?['file_id']?.toString();
      if (indexFileId == null || indexFileId.isEmpty) {
        return const SyncResult(
          ok: false,
          message:
              'Grupta sabitlenmiş Audifly indeksi yok. Önce PC\'deki Audifly\'dan en az 1 şarkı yükle.',
        );
      }

      final indexUrl = await getFileUrl(token, indexFileId);
      if (indexUrl == null) {
        return const SyncResult(
            ok: false, message: 'İndeks dosyası Telegram\'dan alınamadı.');
      }

      final idxResp = await _client
          .get(Uri.parse(indexUrl))
          .timeout(const Duration(seconds: 20));
      if (idxResp.statusCode != 200) {
        return SyncResult(
            ok: false,
            message: 'İndeks indirilemedi (HTTP ${idxResp.statusCode}).');
      }
      final rawIndex = jsonDecode(utf8.decode(idxResp.bodyBytes));
      if (rawIndex is! Map<String, dynamic>) {
        return const SyncResult(ok: false, message: 'İndeks biçimi geçersiz.');
      }

      String? libBackupFileId;
      final Map<String, AudiflyTrack> trackById = {};

      for (final entry in rawIndex.entries) {
        if (entry.key == _libraryBackupKey && entry.value is Map) {
          libBackupFileId = (entry.value as Map)['file_id']?.toString();
          continue;
        }
        if (entry.key.startsWith('__') || entry.value is! Map) continue;
        final m = entry.value as Map;
        final fid = m['file_id']?.toString() ?? '';
        if (fid.isEmpty) continue;
        final tid = entry.key;
        final isYt = tid.length == 11 && !tid.startsWith('u_');
        final rawArtist = (m['artist'] ?? m['uploader'] ?? '').toString().trim();
        final cachedArtist = (knownArtists?[tid] ?? '').trim();
        final resolvedArtist =
            (rawArtist.isNotEmpty && rawArtist != 'Bilinmeyen Sanatçı')
                ? rawArtist
                : cachedArtist;
        trackById[tid] = AudiflyTrack(
          trackId: tid,
          fileId: fid,
          title: (m['title'] ?? tid).toString(),
          artist: resolvedArtist,
          durationSeconds: (m['duration'] as num?)?.toInt() ?? 0,
          thumbnailUrl: (m['thumbnail']?.toString().trim().isNotEmpty == true)
              ? m['thumbnail'].toString().trim()
              : (isYt ? 'https://i.ytimg.com/vi/$tid/hqdefault.jpg' : null),
          sizeBytes: (m['size'] as num?)?.toInt() ?? 0,
          webpageUrl: isYt ? 'https://www.youtube.com/watch?v=$tid' : null,
        );
      }

      final List<AudiflyPlaylist> playlists = [];

      // 1) PC'den yedeklenmiş çalma listeleri varsa onları yükle ve Telegram file_id ile eşleştir
      if (libBackupFileId != null && libBackupFileId.isNotEmpty) {
        try {
          final bkpUrl = await getFileUrl(token, libBackupFileId);
          if (bkpUrl != null) {
            final bkpResp = await _client
                .get(Uri.parse(bkpUrl))
                .timeout(const Duration(seconds: 30));
            if (bkpResp.statusCode == 200) {
              final bkp = jsonDecode(utf8.decode(bkpResp.bodyBytes));
              if (bkp is Map && bkp['playlists'] is Map) {
                final plMap = bkp['playlists'] as Map;
                for (final plEntry in plMap.entries) {
                  final plName = plEntry.key.toString();
                  final rawSongs = plEntry.value;
                  if (rawSongs is! List) continue;
                  final List<AudiflyTrack> matched = [];
                  for (final s in rawSongs) {
                    if (s is! Map) continue;
                    final url = s['webpage_url']?.toString();
                    final ytId = extractYouTubeId(url);
                    if (ytId == null) continue;
                    final tgEntry = trackById[ytId];
                    if (tgEntry == null) continue;
                    final rawArtist = (s['uploader'] ?? '').toString().trim();
                    final bestArtist = (rawArtist.isNotEmpty &&
                            rawArtist != 'Bilinmeyen Sanatçı')
                        ? rawArtist
                        : tgEntry.artist;
                    final enriched = AudiflyTrack(
                      trackId: ytId,
                      fileId: tgEntry.fileId,
                      title: (s['title'] ?? tgEntry.title).toString(),
                      artist: bestArtist,
                      durationSeconds: (s['duration'] as num?)?.toInt() ??
                          tgEntry.durationSeconds,
                      thumbnailUrl: (s['thumbnail']?.toString().trim().isNotEmpty == true)
                          ? s['thumbnail'].toString().trim()
                          : tgEntry.thumbnailUrl,
                      sizeBytes: tgEntry.sizeBytes,
                      webpageUrl: url ?? tgEntry.webpageUrl,
                    );
                    trackById[ytId] = enriched;
                    matched.add(enriched);
                  }
                  if (matched.isNotEmpty) {
                    playlists.add(AudiflyPlaylist(name: plName, tracks: matched));
                  }
                }
              }
            }
          }
        } catch (_) {
          // Kütüphane yedeği okunamasa da Telegram arşivi listesi yine çalışır
        }
      }

      // 2) Sanatçısı eksik YouTube şarkıları için oEmbed API ile gerçek sanatçı adını doldur
      await _enrichMissingArtists(trackById);
      for (int i = 0; i < playlists.length; i++) {
        final pl = playlists[i];
        playlists[i] = AudiflyPlaylist(
          name: pl.name,
          tracks: pl.tracks.map((t) => trackById[t.trackId] ?? t).toList(),
        );
      }

      // 3) Her zaman tüm Telegram şarkılarını içeren ana arşiv listesi en başta olsun
      final allTracks = trackById.values.toList();
      playlists.insert(
        0,
        AudiflyPlaylist(name: '✈️ Telegram Arşivi', tracks: allTracks),
      );

      return SyncResult(
        ok: true,
        message:
            'Senkronize edildi! ${allTracks.length} şarkı, ${playlists.length} liste hazır.',
        playlists: playlists,
      );
    } catch (e) {
      return SyncResult(
          ok: false,
          message: 'Senkronizasyon hatası: ${redact(e.toString(), token)}');
    }
  }

  Future<Directory> _audioCacheDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/audifly_audio');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File?> findCachedFile(String trackId) async {
    final dir = await _audioCacheDir();
    final entries = dir.listSync();
    final prefix = '$trackId.';
    for (final e in entries) {
      if (e is File) {
        final name = e.uri.pathSegments.last;
        if (name.startsWith(prefix) && !name.endsWith('.part')) {
          if (await e.length() > 8192) return e;
        }
      }
    }
    return null;
  }

  /// Şarkıyı önce telefon önbelleğinden, yoksa Telegram'dan indirip yerel dosya olarak döner.
  /// Aynı şarkı için eşzamanlı çağrılar tek bir indirme Future'ını paylaşır (yarış/bozulma önlenir).
  Future<File?> resolveLocalAudioFile(
      String botToken, AudiflyTrack track) async {
    final existing = await findCachedFile(track.trackId);
    if (existing != null) return existing;

    final inflight = _inFlight[track.trackId];
    if (inflight != null) return inflight;

    final future = _downloadAudioFile(botToken, track);
    _inFlight[track.trackId] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(track.trackId);
    }
  }

  Future<File?> _downloadAudioFile(String botToken, AudiflyTrack track) async {
    final token = botToken.trim();
    if (token.isEmpty) return null;
    final url = await getFileUrl(token, track.fileId);
    if (url == null) return null;

    final uriPath = Uri.parse(url).path;
    final dotIdx = uriPath.lastIndexOf('.');
    String ext = dotIdx >= 0 ? uriPath.substring(dotIdx).toLowerCase() : '.webm';
    if (!const ['.webm', '.m4a', '.mp3', '.ogg', '.opus', '.aac']
        .contains(ext)) {
      ext = '.webm';
    }

    final dir = await _audioCacheDir();
    final finalFile = File('${dir.path}/${track.trackId}$ext');
    final partFile = File('${finalFile.path}.part');
    IOSink? sink;

    try {
      final req = http.Request('GET', Uri.parse(url));
      final streamed =
          await _client.send(req).timeout(const Duration(seconds: 45));
      if (streamed.statusCode != 200) return null;
      sink = partFile.openWrite();
      int total = 0;
      await for (final chunk in streamed.stream) {
        total += chunk.length;
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (total < 8192) {
        if (await partFile.exists()) await partFile.delete();
        return null;
      }
      await partFile.rename(finalFile.path);
      await _trimCacheIfNeeded(keepPath: finalFile.path);
      return finalFile;
    } catch (_) {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
      return null;
    }
  }

  Future<({int count, int bytes})> cacheStats() async {
    final dir = await _audioCacheDir();
    int count = 0;
    int bytes = 0;
    for (final e in dir.listSync()) {
      if (e is File && !e.path.endsWith('.part')) {
        count++;
        bytes += await e.length();
      }
    }
    return (count: count, bytes: bytes);
  }

  Future<void> _trimCacheIfNeeded({String? keepPath}) async {
    try {
      final dir = await _audioCacheDir();
      final List<({File file, DateTime modified, int size})> items = [];
      int total = 0;
      for (final e in dir.listSync()) {
        if (e is File && !e.path.endsWith('.part')) {
          final st = await e.stat();
          total += st.size;
          items.add((file: e, modified: st.modified, size: st.size));
        }
      }
      if (total <= maxPhoneCacheBytes) return;
      items.sort((a, b) => a.modified.compareTo(b.modified));
      for (final item in items) {
        if (total <= maxPhoneCacheBytes) break;
        if (keepPath != null && item.file.path == keepPath) continue;
        try {
          await item.file.delete();
          total -= item.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<bool> deleteCachedFile(String trackId) async {
    final existing = await findCachedFile(trackId);
    if (existing == null) return false;
    try {
      await existing.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<({int count, int bytes})> clearCache() async {
    final dir = await _audioCacheDir();
    int count = 0;
    int bytes = 0;
    for (final e in dir.listSync()) {
      if (e is File) {
        final sz = await e.length();
        await e.delete();
        count++;
        bytes += sz;
      }
    }
    return (count: count, bytes: bytes);
  }

  /// Telefondan gruba YouTube şarkı/playlist linki gönderir (PC Audifly yakalayıp yükler).
  Future<bool> sendLinkToGroup(
      String botToken, String chatId, String link) async {
    final token = botToken.trim();
    final cid = chatId.trim();
    if (token.isEmpty || cid.isEmpty || link.trim().isEmpty) return false;
    try {
      final resp = await _client
          .post(
            Uri.parse('$_apiBase/bot$token/sendMessage'),
            body: {'chat_id': cid, 'text': link.trim()},
          )
          .timeout(const Duration(seconds: 10));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    _client.close();
  }

  /// Sanatçı adı boş veya "Bilinmeyen Sanatçı" olan YouTube şarkıları için
  /// ücretsiz YouTube oEmbed API üzerinden 8'li paralel gruplarla sanatçı adını çeker.
  Future<void> _enrichMissingArtists(Map<String, AudiflyTrack> trackById) async {
    final missing = trackById.values
        .where((t) =>
            (t.artist.trim().isEmpty || t.artist.trim() == 'Bilinmeyen Sanatçı') &&
            t.trackId.length == 11 &&
            !t.trackId.startsWith('u_'))
        .toList();
    if (missing.isEmpty) return;

    const batchSize = 8;
    for (int i = 0; i < missing.length; i += batchSize) {
      final slice = missing.skip(i).take(batchSize).toList();
      await Future.wait(slice.map((track) async {
        try {
          final uri = Uri.https('www.youtube.com', '/oembed', {
            'url': 'https://www.youtube.com/watch?v=${track.trackId}',
            'format': 'json',
          });
          final resp = await _client.get(uri).timeout(const Duration(seconds: 5));
          if (resp.statusCode == 200) {
            final data = jsonDecode(utf8.decode(resp.bodyBytes));
            if (data is Map) {
              var author = (data['author_name'] ?? '').toString().trim();
              if (author.endsWith(' - Topic')) {
                author = author.substring(0, author.length - 8).trim();
              }
              if (author.isNotEmpty) {
                trackById[track.trackId] = AudiflyTrack(
                  trackId: track.trackId,
                  fileId: track.fileId,
                  title: track.title,
                  artist: author,
                  durationSeconds: track.durationSeconds,
                  thumbnailUrl: track.thumbnailUrl ??
                      'https://i.ytimg.com/vi/${track.trackId}/hqdefault.jpg',
                  sizeBytes: track.sizeBytes,
                  webpageUrl: track.webpageUrl ??
                      'https://www.youtube.com/watch?v=${track.trackId}',
                );
              }
            }
          }
        } catch (_) {}
      }));
    }
  }
}
