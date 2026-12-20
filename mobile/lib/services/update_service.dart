import 'dart:convert';

import 'package:http/http.dart' as http;

class MobileUpdateInfo {
  final String latestVersion;
  final String downloadUrl;
  final String releaseNotes;

  const MobileUpdateInfo({
    required this.latestVersion,
    required this.downloadUrl,
    this.releaseNotes = '',
  });
}

/// GitHub Releases üzerinden yeni Audifly Mobile sürümünü denetler.
class MobileUpdateService {
  static const String currentVersion = '1.1.1';
  static const String _latestReleaseApi =
      'https://api.github.com/repos/mustie38/audifly/releases/latest';
  static const String fallbackReleasesPage =
      'https://github.com/mustie38/audifly/releases/latest';

  final http.Client _http;

  MobileUpdateService({http.Client? client}) : _http = client ?? http.Client();

  Future<MobileUpdateInfo?> checkForUpdate() async {
    try {
      final res = await _http.get(
        Uri.parse(_latestReleaseApi),
        headers: const {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      if (data is! Map<String, dynamic>) return null;

      final tag = (data['tag_name'] ?? '').toString().trim();
      final latest = tag.startsWith('v') ? tag.substring(1) : tag;
      if (latest.isEmpty) return null;

      String apkUrl = (data['html_url'] ?? fallbackReleasesPage).toString();
      final assets = data['assets'];
      if (assets is List) {
        for (final a in assets) {
          if (a is Map) {
            final name = (a['name'] ?? '').toString().toLowerCase();
            final url = (a['browser_download_url'] ?? '').toString();
            if (name.endsWith('.apk') && url.isNotEmpty) {
              apkUrl = url;
              break;
            }
          }
        }
      }

      if (!isNewerVersion(currentVersion, latest)) return null;
      return MobileUpdateInfo(
        latestVersion: latest,
        downloadUrl: apkUrl,
        releaseNotes: (data['body'] ?? '').toString().trim(),
      );
    } catch (_) {
      return null;
    }
  }

  /// SemVer karşılaştırması: `remote > local` ise true döner.
  static bool isNewerVersion(String local, String remote) {
    List<int> parse(String v) => v
        .split('+')
        .first
        .split('-')
        .first
        .split('.')
        .map((p) => int.tryParse(p.trim()) ?? 0)
        .toList();
    final a = parse(local);
    final b = parse(remote);
    final len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (bv > av) return true;
      if (bv < av) return false;
    }
    return false;
  }

  void dispose() => _http.close();
}
