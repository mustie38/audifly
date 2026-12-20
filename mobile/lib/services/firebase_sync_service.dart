import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class FirebaseAuthResult {
  final bool ok;
  final String message;
  final String email;
  final String uid;
  final String refreshToken;

  const FirebaseAuthResult({
    required this.ok,
    required this.message,
    this.email = '',
    this.uid = '',
    this.refreshToken = '',
  });
}

class RemoteProfile {
  final String username;
  final String displayName;
  final String bio;
  final String avatarEmoji;
  final String avatarColor;
  final String avatarPhoto;
  final String email;
  final String telegramBotToken;
  final String telegramChatId;

  const RemoteProfile({
    required this.username,
    this.displayName = '',
    this.bio = '',
    this.avatarEmoji = '🎧',
    this.avatarColor = '#FF7A3D',
    this.avatarPhoto = '',
    this.email = '',
    this.telegramBotToken = '',
    this.telegramChatId = '',
  });

  factory RemoteProfile.fromMap(Map<String, dynamic> map) {
    return RemoteProfile(
      username: (map['username'] ?? '').toString().trim(),
      displayName: (map['displayName'] ?? '').toString().trim(),
      bio: (map['bio'] ?? '').toString().trim(),
      avatarEmoji: (map['avatarEmoji'] ?? '').toString().trim().isEmpty
          ? '🎧'
          : (map['avatarEmoji'] ?? '').toString().trim(),
      avatarColor: (map['avatarColor'] ?? '').toString().trim().isEmpty
          ? '#FF7A3D'
          : (map['avatarColor'] ?? '').toString().trim(),
      avatarPhoto: (map['avatarPhoto'] ?? '').toString().trim(),
      email: (map['email'] ?? '').toString().trim(),
      telegramBotToken: (map['telegramBotToken'] ?? '').toString().trim(),
      telegramChatId: (map['telegramChatId'] ?? '').toString().trim(),
    );
  }
}

class ListenRoomState {
  final String code;
  final String hostUid;
  final String hostName;
  final String trackKey;
  final String title;
  final String artist;
  final bool playing;
  final int positionMs;
  final List<String> members;
  final List<String> messages;
  final int updatedAt;

  const ListenRoomState({
    required this.code,
    required this.hostUid,
    required this.hostName,
    this.trackKey = '',
    this.title = '',
    this.artist = '',
    this.playing = false,
    this.positionMs = 0,
    this.members = const [],
    this.messages = const [],
    this.updatedAt = 0,
  });

  factory ListenRoomState.fromMap(Map<String, dynamic> map) {
    return ListenRoomState(
      code: (map['code'] ?? '').toString().toUpperCase(),
      hostUid: (map['hostUid'] ?? '').toString(),
      hostName: (map['hostName'] ?? 'Ev Sahibi').toString(),
      trackKey: (map['trackKey'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      artist: (map['artist'] ?? '').toString(),
      playing: map['playing'] == true,
      positionMs: (map['positionMs'] as num?)?.toInt() ?? 0,
      members: (map['members'] is List)
          ? (map['members'] as List).map((e) => e.toString()).toList()
          : const [],
      messages: (map['messages'] is List)
          ? (map['messages'] as List).map((e) => e.toString()).toList()
          : const [],
      updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class RemotePlaybackState {
  final String device; // 'pc' | 'mobile'
  final String title;
  final String artist;
  final String trackKey;
  final bool playing;
  final int positionMs;
  final int durationMs;
  final int updatedAt;

  const RemotePlaybackState({
    required this.device,
    required this.title,
    required this.artist,
    required this.trackKey,
    required this.playing,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
  });

  factory RemotePlaybackState.fromMap(Map<String, dynamic> map) {
    return RemotePlaybackState(
      device: (map['device'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      artist: (map['artist'] ?? '').toString(),
      trackKey: (map['trackKey'] ?? '').toString(),
      playing: map['playing'] == true,
      positionMs: (map['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class RemoteLibraryState {
  final Map<String, List<String>> playlists;
  final List<String> likedIds;
  final List<String> recentIds;
  final Map<String, int> playCounts;
  final int updatedAt;
  final String updatedBy;

  const RemoteLibraryState({
    required this.playlists,
    required this.likedIds,
    required this.recentIds,
    required this.playCounts,
    required this.updatedAt,
    required this.updatedBy,
  });

  factory RemoteLibraryState.fromMap(Map<String, dynamic> map) {
    final playlists = <String, List<String>>{};
    final rawPl = map['playlists'];
    if (rawPl is Map) {
      for (final entry in rawPl.entries) {
        final name = entry.key.toString().trim();
        if (name.isEmpty) continue;
        if (entry.value is List) {
          playlists[name] = (entry.value as List)
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      }
    }

    final likedIds = (map['likedIds'] is List)
        ? (map['likedIds'] as List)
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];

    final recentIds = (map['recentIds'] is List)
        ? (map['recentIds'] as List)
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];

    final playCounts = <String, int>{};
    final rawCounts = map['playCounts'];
    if (rawCounts is Map) {
      for (final entry in rawCounts.entries) {
        final v = (entry.value is num)
            ? (entry.value as num).toInt()
            : int.tryParse(entry.value.toString()) ?? 0;
        if (v > 0) playCounts[entry.key.toString()] = v;
      }
    }

    return RemoteLibraryState(
      playlists: playlists,
      likedIds: likedIds,
      recentIds: recentIds,
      playCounts: playCounts,
      updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
      updatedBy: (map['updatedBy'] ?? '').toString(),
    );
  }
}

/// Audifly Firebase Firestore senkronizasyon servisi (Android).
///
/// Ağır native SDK gerektirmez; standart Firebase Auth + Firestore REST API
/// üzerinden PC Audifly ile birebir aynı şemayı kullanarak senkronize olur.
class FirebaseSyncService {
  static const String defaultProjectId = 'audifly-sync-3838';
  static const String defaultApiKey = 'AIzaSyDnjI8RW6rvB8ggY5dkWd0VPahS_o9hwro';

  static const _identityBase = 'https://identitytoolkit.googleapis.com/v1';
  static const _tokenUrl = 'https://securetoken.googleapis.com/v1/token';
  static const _firestoreBase = 'https://firestore.googleapis.com/v1';
  static const _googleRedirectPort = 43821;
  static const _googleRedirectUri = 'http://localhost:$_googleRedirectPort/callback';
  static const _timeout = Duration(seconds: 12);

  static const _oauthBridgeHtml = '''<!doctype html>
<html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Audifly Google Giriş</title>
<style>body{background:#0e0d16;color:#f0ecf8;font-family:system-ui,sans-serif;
display:flex;align-items:center;justify-content:center;height:100vh;margin:0;text-align:center;padding:20px}
.card{background:#16141f;padding:28px 24px;border-radius:16px;border:1px solid #2b2640;max-width:380px}
h2{margin:0 0 8px;color:#FF7A3D}p{margin:0;color:#b8b0cc;font-size:14px}</style></head>
<body><div class="card"><h2 id="t">⏳ Giriş tamamlanıyor…</h2>
<p id="m">Lütfen birkaç saniye bekle.</p></div>
<script>
(async function(){
  try {
    const r = await fetch('/finish', {
      method: 'POST',
      headers: {'Content-Type': 'text/plain'},
      body: window.location.href
    });
    if (r.ok) {
      document.getElementById('t').textContent = '✅ Giriş Başarılı!';
      document.getElementById('m').textContent = 'Audifly uygulamasına dönebilirsin.';
    } else {
      document.getElementById('t').textContent = '⚠️ Giriş Tamamlanamadı';
      document.getElementById('m').textContent = 'Audifly üzerinden tekrar dene.';
    }
  } catch (e) {
    document.getElementById('t').textContent = '⚠️ Bağlantı Hatası';
    document.getElementById('m').textContent = String(e);
  }
})();
</script></body></html>''';

  final http.Client _http;
  final String projectId;
  final String apiKey;

  String email = '';
  String uid = '';
  String refreshToken = '';
  String _idToken = '';
  DateTime _idTokenExpiry = DateTime.fromMillisecondsSinceEpoch(0);

  FirebaseSyncService({
    http.Client? client,
    this.projectId = defaultProjectId,
    this.apiKey = defaultApiKey,
  }) : _http = client ?? http.Client();

  bool get isSignedIn => uid.isNotEmpty && refreshToken.isNotEmpty;

  void restoreSession({
    required String email,
    required String uid,
    required String refreshToken,
  }) {
    this.email = email.trim();
    this.uid = uid.trim();
    final rt = refreshToken.trim();
    if (rt != this.refreshToken) {
      this.refreshToken = rt;
      _idToken = '';
      _idTokenExpiry = DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  void signOut() {
    email = '';
    uid = '';
    refreshToken = '';
    _idToken = '';
    _idTokenExpiry = DateTime.fromMillisecondsSinceEpoch(0);
  }

  Future<FirebaseAuthResult> signIn(String email, String password) =>
      _authRequest('accounts:signInWithPassword', email, password);

  Future<FirebaseAuthResult> signUp(String email, String password) =>
      _authRequest('accounts:signUp', email, password);

  /// Chrome/tarayıcı üzerinden tek tık Google ile Giriş (SHA-1 gerektirmez).
  Future<FirebaseAuthResult> signInWithGoogle({
    required Future<bool> Function(String url) launchUrl,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    String authUri = '';
    String sessionId = '';
    try {
      final res = await _http
          .post(
            Uri.parse('$_identityBase/accounts:createAuthUri?key=$apiKey'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'continueUri': _googleRedirectUri,
              'providerId': 'google.com',
            }),
          )
          .timeout(_timeout);
      final data = res.body.isNotEmpty
          ? (jsonDecode(res.body) as Map<String, dynamic>)
          : <String, dynamic>{};
      authUri = (data['authUri'] ?? '').toString();
      sessionId = (data['sessionId'] ?? '').toString();
      if (res.statusCode != 200 || authUri.isEmpty || sessionId.isEmpty) {
        final code = ((data['error'] as Map?)?['message'] ?? 'HTTP ${res.statusCode}')
            .toString();
        return FirebaseAuthResult(
          ok: false,
          message: 'Google girişi başlatılamadı: $code',
        );
      }
    } catch (e) {
      return FirebaseAuthResult(
        ok: false,
        message: 'Bağlantı hatası: ${e.runtimeType}',
      );
    }

    HttpServer? server;
    final completer = Completer<String>();
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        _googleRedirectPort,
        shared: true,
      );
      server.listen((HttpRequest req) async {
        try {
          if (req.method == 'GET' && req.uri.path.startsWith('/callback')) {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.html
              ..write(_oauthBridgeHtml);
            await req.response.close();
          } else if (req.method == 'POST' && req.uri.path == '/finish') {
            final body = await utf8.decoder.bind(req).join();
            req.response
              ..statusCode = HttpStatus.ok
              ..write('OK');
            await req.response.close();
            if (!completer.isCompleted) {
              completer.complete(body.trim());
            }
          } else {
            req.response.statusCode = HttpStatus.notFound;
            await req.response.close();
          }
        } catch (_) {}
      });

      final sep = authUri.contains('?') ? '&' : '?';
      final opened = await launchUrl('$authUri${sep}prompt=select_account');
      if (!opened) {
        return const FirebaseAuthResult(
          ok: false,
          message: 'Tarayıcı açılamadı.',
        );
      }

      final callbackUrl = await completer.future.timeout(
        timeout,
        onTimeout: () => '',
      );
      if (callbackUrl.isEmpty || !callbackUrl.contains('id_token=')) {
        return const FirebaseAuthResult(
          ok: false,
          message: 'Google girişi iptal edildi veya zaman aşımına uğradı.',
        );
      }

      final idpRes = await _http
          .post(
            Uri.parse('$_identityBase/accounts:signInWithIdp?key=$apiKey'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'requestUri': callbackUrl,
              'sessionId': sessionId,
              'returnIdpCredential': true,
              'returnSecureToken': true,
            }),
          )
          .timeout(_timeout);
      final data = idpRes.body.isNotEmpty
          ? (jsonDecode(idpRes.body) as Map<String, dynamic>)
          : <String, dynamic>{};
      if (idpRes.statusCode != 200) {
        final code = ((data['error'] as Map?)?['message'] ?? 'HTTP ${idpRes.statusCode}')
            .toString();
        return FirebaseAuthResult(ok: false, message: _friendlyError(code));
      }
      final newUid = (data['localId'] ?? '').toString();
      final newEmail = (data['email'] ?? '').toString();
      final newIdToken = (data['idToken'] ?? '').toString();
      final newRt = (data['refreshToken'] ?? '').toString();
      final expiresSec = int.tryParse((data['expiresIn'] ?? '3600').toString()) ?? 3600;
      if (newUid.isEmpty || newRt.isEmpty) {
        return const FirebaseAuthResult(
          ok: false,
          message: 'Firebase Google oturumu eksik bilgi döndürdü.',
        );
      }

      email = newEmail;
      uid = newUid;
      refreshToken = newRt;
      _idToken = newIdToken;
      _idTokenExpiry =
          DateTime.now().add(Duration(seconds: (expiresSec - 60).clamp(60, 3500)));

      return FirebaseAuthResult(
        ok: true,
        message: 'Google ile giriş yapıldı: $newEmail',
        email: newEmail,
        uid: newUid,
        refreshToken: newRt,
      );
    } catch (e) {
      return FirebaseAuthResult(
        ok: false,
        message: 'Google giriş hatası: ${e.runtimeType}',
      );
    } finally {
      await server?.close(force: true);
    }
  }

  Future<FirebaseAuthResult> _authRequest(
    String endpoint,
    String rawEmail,
    String password,
  ) async {
    final em = rawEmail.trim();
    if (em.isEmpty || password.isEmpty) {
      return const FirebaseAuthResult(
        ok: false,
        message: 'E-posta ve şifre gerekli.',
      );
    }
    try {
      final uri = Uri.parse('$_identityBase/$endpoint?key=$apiKey');
      final res = await _http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': em,
              'password': password,
              'returnSecureToken': true,
            }),
          )
          .timeout(_timeout);

      final Map<String, dynamic> data =
          res.body.isNotEmpty ? (jsonDecode(res.body) as Map<String, dynamic>) : {};
      if (res.statusCode != 200) {
        final code = ((data['error'] as Map?)?['message'] ?? 'HTTP ${res.statusCode}')
            .toString();
        return FirebaseAuthResult(ok: false, message: _friendlyError(code));
      }
      final newUid = (data['localId'] ?? '').toString();
      final newIdToken = (data['idToken'] ?? '').toString();
      final newRt = (data['refreshToken'] ?? '').toString();
      final expiresSec = int.tryParse((data['expiresIn'] ?? '3600').toString()) ?? 3600;
      if (newUid.isEmpty || newRt.isEmpty) {
        return const FirebaseAuthResult(
          ok: false,
          message: 'Firebase eksik oturum bilgisi döndürdü.',
        );
      }

      email = em;
      uid = newUid;
      refreshToken = newRt;
      _idToken = newIdToken;
      _idTokenExpiry = DateTime.now().add(Duration(seconds: (expiresSec - 60).clamp(60, 3500)));

      return FirebaseAuthResult(
        ok: true,
        message: 'Giriş yapıldı: $em',
        email: em,
        uid: newUid,
        refreshToken: newRt,
      );
    } catch (e) {
      return FirebaseAuthResult(
        ok: false,
        message: 'Bağlantı hatası: ${e.runtimeType}',
      );
    }
  }

  Future<String?> _ensureIdToken() async {
    if (_idToken.isNotEmpty && DateTime.now().isBefore(_idTokenExpiry)) {
      return _idToken;
    }
    if (refreshToken.isEmpty) return null;
    try {
      final uri = Uri.parse('$_tokenUrl?key=$apiKey');
      final res = await _http
          .post(
            uri,
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {
              'grant_type': 'refresh_token',
              'refresh_token': refreshToken,
            },
          )
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final token = (data['id_token'] ?? '').toString();
      final newRt = (data['refresh_token'] ?? refreshToken).toString();
      final newUid = (data['user_id'] ?? '').toString();
      final expiresSec = int.tryParse((data['expires_in'] ?? '3600').toString()) ?? 3600;
      if (token.isEmpty) return null;
      _idToken = token;
      refreshToken = newRt;
      if (newUid.isNotEmpty) uid = newUid;
      _idTokenExpiry = DateTime.now().add(Duration(seconds: (expiresSec - 60).clamp(60, 3500)));
      return _idToken;
    } catch (_) {
      return null;
    }
  }

  Uri _docUri(String docId) => Uri.parse(
        '$_firestoreBase/projects/$projectId/databases/(default)/documents/users/$uid/sync/$docId',
      );

  Future<Map<String, dynamic>?> _getDoc(String docId) async {
    if (!isSignedIn) return null;
    var token = await _ensureIdToken();
    if (token == null) return null;
    try {
      var res = await _http
          .get(_docUri(docId), headers: {'Authorization': 'Bearer $token'})
          .timeout(_timeout);
      if (res.statusCode == 404) return null;
      if (res.statusCode == 401) {
        _idToken = '';
        token = await _ensureIdToken();
        if (token == null) return null;
        res = await _http
            .get(_docUri(docId), headers: {'Authorization': 'Bearer $token'})
            .timeout(_timeout);
      }
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      return decodeFirestoreDoc(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _putDoc(String docId, Map<String, dynamic> payload) async {
    if (!isSignedIn) return false;
    var token = await _ensureIdToken();
    if (token == null) return false;
    final body = jsonEncode(encodeFirestoreDoc(payload));
    try {
      var res = await _http
          .patch(
            _docUri(docId),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: body,
          )
          .timeout(_timeout);
      if (res.statusCode == 401) {
        _idToken = '';
        token = await _ensureIdToken();
        if (token == null) return false;
        res = await _http
            .patch(
              _docUri(docId),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: body,
            )
            .timeout(_timeout);
      }
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<RemoteLibraryState?> pullLibrary() async {
    final map = await _getDoc('library');
    if (map == null) return null;
    return RemoteLibraryState.fromMap(map);
  }

  Future<bool> pushLibrary({
    required Map<String, List<String>> playlists,
    required Iterable<String> likedIds,
    required List<String> recentIds,
    required Map<String, int> playCounts,
  }) async {
    final trimmedPl = <String, List<String>>{};
    for (final entry in playlists.entries.take(200)) {
      final k = entry.key.trim();
      if (k.isEmpty) continue;
      trimmedPl[k] = entry.value.where((e) => e.isNotEmpty).toList();
    }
    final trimmedLikes = likedIds.where((e) => e.isNotEmpty).take(5000).toList();
    final trimmedRecent = recentIds.where((e) => e.isNotEmpty).take(200).toList();
    final trimmedCounts = <String, int>{};
    for (final entry in playCounts.entries.take(10000)) {
      if (entry.value > 0) trimmedCounts[entry.key] = entry.value;
    }

    return _putDoc('library', {
      'playlists': trimmedPl,
      'likedIds': trimmedLikes,
      'recentIds': trimmedRecent,
      'playCounts': trimmedCounts,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'updatedBy': 'mobile',
      'schemaVersion': 1,
    });
  }

  Future<RemotePlaybackState?> pullPlayback() async {
    final map = await _getDoc('playback');
    if (map == null) return null;
    return RemotePlaybackState.fromMap(map);
  }

  Future<RemoteProfile?> pullProfile() async {
    final map = await _getDoc('profile');
    if (map == null) return null;
    final p = RemoteProfile.fromMap(map);
    return p.username.isEmpty ? null : p;
  }

  Future<String?> pullProfileUsername() async {
    final p = await pullProfile();
    return p?.username;
  }

  Future<bool> pushProfile({
    required String username,
    String displayName = '',
    String bio = '',
    String avatarEmoji = '',
    String avatarColor = '',
    String avatarPhoto = '',
    String telegramBotToken = '',
    String telegramChatId = '',
  }) async {
    final clean = username.trim();
    if (clean.length < 3 || clean.length > 32) return false;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final payload = <String, dynamic>{
      'username': clean,
      'updatedAt': nowMs,
      'createdAt': nowMs,
    };
    if (email.isNotEmpty) payload['email'] = _clampStr(email, 200);
    if (displayName.trim().isNotEmpty) {
      payload['displayName'] = _clampStr(displayName, 60);
    }
    if (bio.trim().isNotEmpty) {
      payload['bio'] = _clampStr(bio, 200);
    }
    if (avatarEmoji.trim().isNotEmpty) {
      payload['avatarEmoji'] = _clampStr(avatarEmoji, 16);
    }
    if (avatarColor.trim().isNotEmpty) {
      payload['avatarColor'] = _clampStr(avatarColor, 16);
    }
    if (avatarPhoto.trim().isNotEmpty && avatarPhoto.trim().length <= 35000) {
      payload['avatarPhoto'] = avatarPhoto.trim();
    }
    if (telegramBotToken.trim().isNotEmpty) {
      payload['telegramBotToken'] = _clampStr(telegramBotToken, 200);
    }
    if (telegramChatId.trim().isNotEmpty) {
      payload['telegramChatId'] = _clampStr(telegramChatId, 64);
    }
    return _putDoc('profile', payload);
  }

  Future<bool> pushProfileUsername(String username) =>
      pushProfile(username: username);

  Future<bool> pushPlayback({
    required String title,
    required String artist,
    required String trackKey,
    required bool playing,
    required int positionMs,
    required int durationMs,
  }) async {
    return _putDoc('playback', {
      'device': 'mobile',
      'title': _clampStr(title, 300),
      'artist': _clampStr(artist, 300),
      'trackKey': _clampStr(trackKey, 500),
      'playing': playing,
      'positionMs': positionMs.clamp(0, 86400000),
      'durationMs': durationMs.clamp(0, 86400000),
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// Firebase üzerinden PC Audifly'a uzaktan kumanda komutu gönderir (Wi-Fi şart değil).
  Future<bool> sendCommand({
    required String action,
    String target = 'pc',
    String? trackKey,
    int? positionMs,
    int? volume,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final payload = <String, dynamic>{
      'id': '${target}_$nowMs',
      'target': target == 'mobile' ? 'mobile' : 'pc',
      'action': action,
      'createdAt': nowMs,
      'consumed': false,
    };
    if (trackKey != null && trackKey.isNotEmpty) {
      payload['trackKey'] = _clampStr(trackKey, 500);
    }
    if (positionMs != null) {
      payload['positionMs'] = positionMs.clamp(0, 86400000);
    }
    if (volume != null) {
      payload['volume'] = volume.clamp(0, 100);
    }
    return _putDoc('command', payload);
  }

  Future<Map<String, dynamic>?> pullCommand() async {
    if (!isSignedIn) return null;
    return _getDoc('command');
  }

  Future<bool> markCommandConsumed(Map<String, dynamic> cmd) async {
    if (!isSignedIn) return false;
    final payload = <String, dynamic>{
      'id': _clampStr((cmd['id'] ?? 'cmd').toString(), 100),
      'target': cmd['target'] == 'pc' ? 'pc' : 'mobile',
      'action': (cmd['action'] ?? 'toggle').toString(),
      'createdAt': (cmd['createdAt'] as num?)?.toInt() ?? 0,
      'consumed': true,
    };
    if (cmd['trackKey'] is String && (cmd['trackKey'] as String).isNotEmpty) {
      payload['trackKey'] = _clampStr(cmd['trackKey'] as String, 500);
    }
    if (cmd['positionMs'] is num) {
      payload['positionMs'] = (cmd['positionMs'] as num).toInt().clamp(0, 86400000);
    }
    if (cmd['volume'] is num) {
      payload['volume'] = (cmd['volume'] as num).toInt().clamp(0, 100);
    }
    return _putDoc('command', payload);
  }

  /// PC kapalıyken bile kaybolmayan çevrimdışı YouTube link kutusuna ekler.
  Future<bool> enqueueInboxUrl(String url, {String? targetPlaylist}) async {
    final clean = url.trim();
    if (!isSignedIn || clean.isEmpty) return false;
    final pl = (targetPlaylist ?? '').trim();
    final entry = pl.isNotEmpty ? 'playlist:$pl|$clean' : clean;
    final existing = await pullInboxUrls();
    if (!existing.contains(entry)) {
      existing.add(entry);
    }
    final trimmed = existing.length > 100
        ? existing.sublist(existing.length - 100)
        : existing;
    return _putDoc('inbox', {
      'urls': trimmed,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<List<String>> pullInboxUrls() async {
    if (!isSignedIn) return <String>[];
    final doc = await _getDoc('inbox');
    final out = <String>[];
    if (doc != null && doc['urls'] is List) {
      for (final item in doc['urls'] as List) {
        final s = item.toString().trim();
        if (s.isNotEmpty && !out.contains(s)) out.add(s);
      }
    }
    return out;
  }

  Future<bool> clearInboxUrls() async {
    if (!isSignedIn) return false;
    return _putDoc('inbox', {
      'urls': <String>[],
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ------------------------------------------------------------------
  // Firebase Birlikte Dinle Odaları (/rooms/{roomCode})
  // ------------------------------------------------------------------
  Uri _roomUri(String code) => Uri.parse(
        '$_firestoreBase/projects/$projectId/databases/(default)/documents/rooms/${code.trim().toUpperCase()}',
      );

  Future<ListenRoomState?> getRoom(String code) async {
    if (!isSignedIn) return null;
    final clean = code.trim().toUpperCase();
    if (clean.length != 6) return null;
    final token = await _ensureIdToken();
    if (token == null) return null;
    try {
      final res = await _http
          .get(_roomUri(clean), headers: {'Authorization': 'Bearer $token'})
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      return ListenRoomState.fromMap(
        decodeFirestoreDoc(jsonDecode(res.body) as Map<String, dynamic>),
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> putRoom(ListenRoomState room) async {
    if (!isSignedIn || room.code.length != 6) return false;
    final token = await _ensureIdToken();
    if (token == null) return false;
    final payload = <String, dynamic>{
      'code': room.code.toUpperCase(),
      'hostUid': room.hostUid,
      'hostName': _clampStr(room.hostName, 60),
      'trackKey': _clampStr(room.trackKey, 500),
      'title': _clampStr(room.title, 300),
      'artist': _clampStr(room.artist, 300),
      'playing': room.playing,
      'positionMs': room.positionMs.clamp(0, 86400000),
      'members': room.members.take(50).toList(),
      'messages': room.messages.length > 50
          ? room.messages.sublist(room.messages.length - 50)
          : room.messages,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    try {
      final res = await _http
          .patch(
            _roomUri(room.code),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(encodeFirestoreDoc(payload)),
          )
          .timeout(_timeout);
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  void dispose() => _http.close();

  static String _clampStr(String s, int maxLen) {
    final t = s.trim();
    return t.length > maxLen ? t.substring(0, maxLen) : t;
  }

  static String _friendlyError(String code) {
    final c = code.toUpperCase();
    if (c.contains('EMAIL_NOT_FOUND') ||
        c.contains('INVALID_LOGIN_CREDENTIALS') ||
        c.contains('INVALID_PASSWORD')) {
      return 'E-posta veya şifre hatalı.';
    }
    if (c.contains('EMAIL_EXISTS')) {
      return 'Bu e-posta zaten kayıtlı. Giriş Yap\'ı kullan.';
    }
    if (c.contains('WEAK_PASSWORD')) {
      return 'Şifre en az 6 karakter olmalı.';
    }
    if (c.contains('INVALID_EMAIL')) {
      return 'Geçerli bir e-posta adresi gir.';
    }
    if (c.contains('TOO_MANY_ATTEMPTS')) {
      return 'Çok fazla deneme yapıldı, biraz bekle.';
    }
    return 'Giriş hatası: $code';
  }

  // ------------------------------------------------------------------
  // Firestore REST Value Codec (unit-test edilebilir statik yardımcılar)
  // ------------------------------------------------------------------
  static Map<String, dynamic> encodeFirestoreDoc(Map<String, dynamic> data) {
    return {
      'fields': {
        for (final entry in data.entries) entry.key: encodeFirestoreValue(entry.value),
      },
    };
  }

  static Map<String, dynamic> encodeFirestoreValue(dynamic val) {
    if (val == null) return {'nullValue': null};
    if (val is bool) return {'booleanValue': val};
    if (val is int) return {'integerValue': val.toString()};
    if (val is double) return {'integerValue': val.toInt().toString()};
    if (val is String) return {'stringValue': val};
    if (val is List) {
      return {
        'arrayValue': {
          'values': val.map(encodeFirestoreValue).toList(),
        },
      };
    }
    if (val is Map) {
      return {
        'mapValue': {
          'fields': {
            for (final entry in val.entries)
              entry.key.toString(): encodeFirestoreValue(entry.value),
          },
        },
      };
    }
    return {'stringValue': val.toString()};
  }

  static Map<String, dynamic> decodeFirestoreDoc(Map<String, dynamic> doc) {
    final fields = doc['fields'];
    if (fields is! Map) return {};
    return {
      for (final entry in fields.entries)
        entry.key.toString(): decodeFirestoreValue(entry.value),
    };
  }

  static dynamic decodeFirestoreValue(dynamic node) {
    if (node is! Map) return null;
    if (node.containsKey('nullValue')) return null;
    if (node.containsKey('booleanValue')) return node['booleanValue'] == true;
    if (node.containsKey('integerValue')) {
      return int.tryParse(node['integerValue'].toString()) ?? 0;
    }
    if (node.containsKey('doubleValue')) {
      return double.tryParse(node['doubleValue'].toString()) ?? 0.0;
    }
    if (node.containsKey('stringValue')) return node['stringValue'].toString();
    if (node.containsKey('arrayValue')) {
      final arr = node['arrayValue'];
      if (arr is Map && arr['values'] is List) {
        return (arr['values'] as List).map(decodeFirestoreValue).toList();
      }
      return <dynamic>[];
    }
    if (node.containsKey('mapValue')) {
      final mp = node['mapValue'];
      if (mp is Map && mp['fields'] is Map) {
        return {
          for (final entry in (mp['fields'] as Map).entries)
            entry.key.toString(): decodeFirestoreValue(entry.value),
        };
      }
      return <String, dynamic>{};
    }
    return null;
  }
}
