import 'dart:convert';

import 'package:http/http.dart' as http;

class RadioStation {
  final String id;
  final String name;
  final String streamUrl;
  final String country;
  final String tags;
  final String? favicon;

  const RadioStation({
    required this.id,
    required this.name,
    required this.streamUrl,
    this.country = '',
    this.tags = '',
    this.favicon,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'streamUrl': streamUrl,
        'country': country,
        'tags': tags,
        'favicon': favicon,
      };

  factory RadioStation.fromJson(Map<String, dynamic> json) => RadioStation(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? 'Radyo').toString(),
        streamUrl: (json['streamUrl'] ?? '').toString(),
        country: (json['country'] ?? '').toString(),
        tags: (json['tags'] ?? '').toString(),
        favicon: json['favicon']?.toString(),
      );

  static String encodeList(List<RadioStation> list) =>
      jsonEncode(list.map((s) => s.toJson()).toList());

  static List<RadioStation> decodeList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((m) => RadioStation.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }
}

class MobileRadioService {
  static const _hosts = [
    'https://de1.api.radio-browser.info',
    'https://nl1.api.radio-browser.info',
    'https://at1.api.radio-browser.info',
  ];

  final http.Client _client;

  MobileRadioService({http.Client? client})
      : _client = client ?? http.Client();

  Future<List<RadioStation>> search({
    String query = '',
    String tag = '',
    String countryCode = '',
    int limit = 30,
  }) async {
    final params = <String, String>{
      'limit': '$limit',
      'hidebroken': 'true',
      'order': 'votes',
      'reverse': 'true',
    };
    if (query.trim().isNotEmpty) params['name'] = query.trim();
    if (tag.trim().isNotEmpty) params['tag'] = tag.trim();
    if (countryCode.trim().isNotEmpty) {
      params['countrycode'] = countryCode.trim().toUpperCase();
    }

    for (final host in _hosts) {
      try {
        final uri = Uri.parse('$host/json/stations/search')
            .replace(queryParameters: params);
        final resp = await _client.get(uri, headers: {
          'User-Agent': 'AudiflyMobile/1.0',
        }).timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) continue;
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        if (decoded is! List) continue;
        final out = <RadioStation>[];
        for (final item in decoded) {
          if (item is! Map) continue;
          final url = (item['url_resolved'] ?? item['url'] ?? '').toString().trim();
          final name = (item['name'] ?? '').toString().trim();
          if (url.isEmpty || name.isEmpty) continue;
          if (!url.startsWith('http://') && !url.startsWith('https://')) {
            continue;
          }
          final fav = (item['favicon'] ?? '').toString().trim();
          out.add(RadioStation(
            id: (item['stationuuid'] ?? url).toString(),
            name: name,
            streamUrl: url,
            country: (item['country'] ?? '').toString(),
            tags: (item['tags'] ?? '').toString(),
            favicon: fav.startsWith('http') ? fav : null,
          ));
        }
        return out;
      } catch (_) {
        continue;
      }
    }
    return const [];
  }

  void dispose() {
    _client.close();
  }
}
