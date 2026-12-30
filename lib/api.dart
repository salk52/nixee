import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;

import 'google.dart';

/// Credentials for one Immich server. Either [apiKey] or [token] is set.
class Credentials {
  const Credentials({required this.server, this.apiKey, this.token, this.userName = ''});

  final String server; // e.g. http://192.168.1.10:2283 (no trailing slash, no /api)
  final String? apiKey;
  final String? token;
  final String userName;

  Map<String, String> get headers => {
    if (apiKey != null && apiKey!.isNotEmpty) 'x-api-key': apiKey!,
    if (token != null && token!.isNotEmpty) 'Authorization': 'Bearer $token',
  };

  Map<String, dynamic> toJson() => {'server': server, 'apiKey': apiKey, 'token': token, 'userName': userName};

  static Credentials? fromJson(Map<String, dynamic>? j) {
    if (j == null || j['server'] == null) return null;
    return Credentials(
      server: j['server'] as String,
      apiKey: j['apiKey'] as String?,
      token: j['token'] as String?,
      userName: (j['userName'] as String?) ?? '',
    );
  }

  /// Turns "192.168.1.10:2283", "http://host:2283/", "http://host/api" into "http://host:2283".
  static String normalizeServer(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return s;
    if (!s.startsWith(RegExp(r'https?://'))) s = 'http://$s';
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('/api')) s = s.substring(0, s.length - 4);
    return s;
  }
}

class ApiException implements Exception {
  ApiException(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

enum AssetType { image, video, other }

class Asset {
  Asset(this.json);
  final Map<String, dynamic> json;

  String get id => json['id'] as String;
  AssetType get type => switch (json['type']) {
    'IMAGE' => AssetType.image,
    'VIDEO' => AssetType.video,
    _ => AssetType.other,
  };
  bool get isVideo => type == AssetType.video;

  /// A photo picked from Google Photos and stored on the frame.
  bool get isGoogle => id.startsWith('g:');
  bool get isFavorite => json['isFavorite'] == true;
  set isFavorite(bool v) => json['isFavorite'] = v;
  String get fileName => (json['originalFileName'] as String?) ?? '';
  Map<String, dynamic> get exif => (json['exifInfo'] as Map<String, dynamic>?) ?? const {};

  /// The local "wall clock" capture time, as Immich shows it.
  DateTime? get takenAt {
    final s = json['localDateTime'] as String? ?? json['fileCreatedAt'] as String?;
    if (s == null) return null;
    // localDateTime is stored as UTC but means local wall time: drop the zone.
    return DateTime.tryParse(s.replaceAll('Z', '').split('+').first);
  }

  String get city => (exif['city'] as String? ?? '').trim();
  String get country => (exif['country'] as String? ?? '').trim();

  String get place {
    final parts = [exif['city'], exif['country']].whereType<String>().where((e) => e.trim().isNotEmpty).toList();
    return parts.join(', ');
  }

  List<String> get peopleNames =>
      ((json['people'] as List?) ?? const []).map((p) => (p as Map)['name'] as String? ?? '').where((n) => n.isNotEmpty).toList();

  Duration? get duration {
    final d = json['duration'];
    if (d is! String) return null;
    final m = RegExp(r'^(\d+):(\d+):(\d+)').firstMatch(d);
    if (m == null) return null;
    return Duration(hours: int.parse(m[1]!), minutes: int.parse(m[2]!), seconds: int.parse(m[3]!));
  }

  /// width / height, if known (accounting for EXIF rotation).
  double? get aspect {
    num? w = json['width'] as num? ?? exif['exifImageWidth'] as num?;
    num? h = json['height'] as num? ?? exif['exifImageHeight'] as num?;
    if (w == null || h == null || w == 0 || h == 0) return null;
    final o = '${exif['orientation'] ?? ''}';
    if (json['width'] == null && (o == '5' || o == '6' || o == '7' || o == '8')) {
      final t = w;
      w = h;
      h = t;
    }
    return w / h;
  }
}

class Album {
  Album(this.json);
  final Map<String, dynamic> json;
  String get id => json['id'] as String;
  String get name => (json['albumName'] as String?)?.trim().isNotEmpty == true ? json['albumName'] as String : 'Untitled';
  int get count => (json['assetCount'] as num?)?.toInt() ?? 0;
  String? get coverId => json['albumThumbnailAssetId'] as String?;
  bool get shared => json['shared'] == true;
  DateTime? get start => DateTime.tryParse(json['startDate'] as String? ?? '');
  DateTime? get end => DateTime.tryParse(json['endDate'] as String? ?? '');
  DateTime? get updated => DateTime.tryParse(json['lastModifiedAssetTimestamp'] as String? ?? json['updatedAt'] as String? ?? '');
}

class Person {
  Person(this.json);
  final Map<String, dynamic> json;
  String get id => json['id'] as String;
  String get name => (json['name'] as String?) ?? '';
  bool get isFavorite => json['isFavorite'] == true;
}

class Memory {
  Memory(this.json) : assets = ((json['assets'] as List?) ?? const []).map((a) => Asset(a as Map<String, dynamic>)).toList();
  final Map<String, dynamic> json;
  final List<Asset> assets;
  String get id => json['id'] as String;
  int? get year => ((json['data'] as Map?)?['year'] as num?)?.toInt();
  String get title {
    final y = year;
    if (y == null) return 'Memories';
    final ago = DateTime.now().year - y;
    return ago <= 1 ? '1 year ago' : '$ago years ago';
  }
}

class AssetPage {
  AssetPage(this.items, this.nextPage);
  final List<Asset> items;
  final int? nextPage;
}

/// Thin client over the Immich REST API (v3).
class ImmichApi {
  ImmichApi(this.creds);
  final Credentials creds;
  final http.Client _client = http.Client();

  String get base => creds.server;
  Map<String, String> get headers => creds.headers;

  Uri _u(String path, [Map<String, String>? q]) => Uri.parse('$base/api$path').replace(queryParameters: q);

  Future<dynamic> _send(String method, String path, {Map<String, String>? query, Object? body}) async {
    final req = http.Request(method, _u(path, query))
      ..headers.addAll(headers)
      ..headers['Accept'] = 'application/json';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final res = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 20)));
    if (res.statusCode >= 400) {
      String msg = 'HTTP ${res.statusCode}';
      try {
        final j = jsonDecode(res.body);
        if (j is Map && j['message'] != null) msg = '${j['message']}';
      } catch (_) {}
      throw ApiException(msg, res.statusCode);
    }
    if (res.body.isEmpty) return null;
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  // ---------- auth ----------

  static Future<Credentials> pair({required String server, String? apiKey, String? email, String? password}) async {
    final s = Credentials.normalizeServer(server);
    if (s.isEmpty) throw ApiException('Enter your Immich server address');
    var creds = Credentials(server: s, apiKey: apiKey?.trim());
    if ((apiKey ?? '').trim().isEmpty) {
      if ((email ?? '').isEmpty || (password ?? '').isEmpty) {
        throw ApiException('Enter an API key, or email and password');
      }
      final res = await http
          .post(
            Uri.parse('$s/api/auth/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'email': email!.trim(), 'password': password}),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode >= 400) {
        throw ApiException(res.statusCode == 401 ? 'Wrong email or password' : 'Login failed (HTTP ${res.statusCode})');
      }
      final token = (jsonDecode(res.body) as Map)['accessToken'] as String;
      creds = Credentials(server: s, token: token);
    }
    final api = ImmichApi(creds);
    try {
      final me = await api.me();
      return Credentials(server: s, apiKey: creds.apiKey, token: creds.token, userName: me['name'] as String? ?? '');
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 403) {
        throw ApiException('Immich rejected the credentials (${e.status})');
      }
      rethrow;
    }
  }

  /// Library numbers for Settings → Storage & stats. Parts that fail are null.
  Future<Map<String, num?>> libraryStats() async {
    Future<Object?> safe(Future<Object?> f) async {
      try {
        return await f;
      } catch (_) {
        return null;
      }
    }

    final r = await Future.wait([
      safe(_send('GET', '/assets/statistics', query: {'visibility': 'timeline'})),
      safe(_send('GET', '/assets/statistics', query: {'isFavorite': 'true'})),
      safe(_send('GET', '/albums/statistics')),
      safe(_send('GET', '/people', query: {'size': '1', 'withHidden': 'false'})),
      safe(_send('GET', '/server/storage')),
      safe(_send('GET', '/users/me')),
    ]);
    num? n(Object? m, String k) => m is Map ? m[k] as num? : null;
    final albums = r[2];
    return {
      'photos': n(r[0], 'images'),
      'videos': n(r[0], 'videos'),
      'favorites': n(r[1], 'total'),
      'albums': albums is Map ? ((albums['owned'] as num? ?? 0) + (albums['shared'] as num? ?? 0)) : null,
      'people': n(r[3], 'total'),
      'diskSize': n(r[4], 'diskSizeRaw'),
      'diskUse': n(r[4], 'diskUseRaw'),
      'myUsage': n(r[5], 'quotaUsageInBytes'),
      'myQuota': n(r[5], 'quotaSizeInBytes'),
    };
  }

  Future<String> serverVersion() async {
    final j = await _send('GET', '/server/version') as Map;
    return '${j['major']}.${j['minor']}.${j['patch']}';
  }

  Future<Map<String, dynamic>> me() async => (await _send('GET', '/users/me')) as Map<String, dynamic>;

  // ---------- library ----------

  Future<List<Album>> albums({bool includeEmpty = false}) async {
    final results = await Future.wait([
      _send('GET', '/albums'),
      _send('GET', '/albums', query: {'shared': 'true'}),
    ]);
    final byId = <String, Album>{};
    for (final list in results) {
      for (final a in (list as List)) {
        final album = Album(a as Map<String, dynamic>);
        if (includeEmpty || album.count > 0) byId[album.id] = album;
      }
    }
    final out = byId.values.toList()..sort((a, b) => (b.updated ?? DateTime(0)).compareTo(a.updated ?? DateTime(0)));
    return out;
  }

  Future<List<Person>> people() async {
    final j = await _send('GET', '/people', query: {'size': '200', 'withHidden': 'false'});
    final list = ((j as Map)['people'] as List).map((p) => Person(p as Map<String, dynamic>)).where((p) => p.name.isNotEmpty).toList();
    list.sort((a, b) {
      if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
      return 0; // keep server order (by asset count)
    });
    return list;
  }

  Future<List<Memory>> memories() async {
    final now = DateTime.now();
    final j = await _send('GET', '/memories', query: {'for': DateTime.utc(now.year, now.month, now.day).toIso8601String()});
    return (j as List).map((m) => Memory(m as Map<String, dynamic>)).where((m) => m.assets.isNotEmpty).toList()
      ..sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
  }

  Future<AssetPage> search({
    String? albumId,
    String? personId,
    bool? favorites,
    bool imagesOnly = false,
    int page = 1,
    int size = 60,
  }) async {
    final body = <String, dynamic>{
      'page': page,
      'size': size,
      'order': 'desc',
      'withExif': true,
      'withPeople': true,
      if (albumId != null) 'albumIds': [albumId],
      if (personId != null) 'personIds': [personId],
      if (favorites == true) 'isFavorite': true,
      if (imagesOnly) 'type': 'IMAGE',
      if (albumId == null) 'visibility': 'timeline',
    };
    final j = await _send('POST', '/search/metadata', body: body) as Map;
    final assets = j['assets'] as Map;
    final items = (assets['items'] as List).map((a) => Asset(a as Map<String, dynamic>)).toList();
    final next = int.tryParse('${assets['nextPage'] ?? ''}');
    return AssetPage(items, next);
  }

  Future<List<Asset>> random({int size = 40, String? albumId, String? personId, bool favorites = false}) async {
    final j = await _send(
      'POST',
      '/search/random',
      body: {
        'size': size,
        'type': 'IMAGE',
        'withExif': true,
        'withPeople': true,
        if (albumId != null) 'albumIds': [albumId],
        if (personId != null) 'personIds': [personId],
        if (favorites) 'isFavorite': true,
        if (albumId == null) 'visibility': 'timeline',
      },
    );
    return (j as List).map((a) => Asset(a as Map<String, dynamic>)).toList();
  }

  /// Ids of every photo (no videos) in a source, for the slideshow's shuffle bag.
  Future<List<String>> imageIds({String? albumId, String? personId, bool favorites = false}) async {
    final ids = <String>[];
    int? page = 1;
    while (page != null) {
      final j = await _send(
        'POST',
        '/search/metadata',
        body: {
          'page': page,
          'size': 1000,
          'type': 'IMAGE',
          'withExif': false,
          'albumIds': ?(albumId == null ? null : [albumId]),
          'personIds': ?(personId == null ? null : [personId]),
          if (favorites) 'isFavorite': true,
          if (albumId == null) 'visibility': 'timeline',
        },
      ) as Map;
      final a = j['assets'] as Map;
      final items = a['items'] as List;
      ids.addAll(items.map((x) => (x as Map)['id'] as String));
      page = items.isEmpty ? null : int.tryParse('${a['nextPage'] ?? ''}');
    }
    return ids;
  }

  Future<Asset> asset(String id) async => Asset((await _send('GET', '/assets/$id')) as Map<String, dynamic>);

  Future<void> setFavorite(String id, bool value) => _send('PUT', '/assets/$id', body: {'isFavorite': value});

  /// Moves the asset to Immich's trash (recoverable there; not a permanent delete).
  Future<void> trash(String id) => _send(
    'DELETE',
    '/assets',
    body: {
      'ids': [id],
      'force': false,
    },
  );

  /// Archived assets leave the timeline, so the frame stops showing them.
  Future<void> archive(String id) => _send('PUT', '/assets/$id', body: {'visibility': 'archive'});

  /// Returns false if the asset was already in the album.
  Future<bool> addToAlbum(String albumId, String assetId) async {
    final r = await _send(
      'PUT',
      '/albums/$albumId/assets',
      body: {
        'ids': [assetId],
      },
    );
    final m = (r as List).first as Map;
    if (m['success'] == true) return true;
    if (m['error'] == 'duplicate') return false;
    if (m['error'] == 'no_permission') throw ApiException('You can\'t add photos to this album');
    throw ApiException('${m['errorMessage'] ?? m['error'] ?? 'Failed'}');
  }

  // ---------- media ----------

  String thumbUrl(String id) => '$base/api/assets/$id/thumbnail?size=thumbnail';
  String previewUrl(String id) => '$base/api/assets/$id/thumbnail?size=preview';
  String personThumbUrl(String id) => '$base/api/people/$id/thumbnail';
  Uri videoUri(String id) => _u('/assets/$id/video/playback');

  /// Small square-ish thumbnail (~250 px), decoded at [width] px.
  /// Google Photos items come from the frame's own copy.
  ImageProvider thumb(String id, {int width = 320}) => ResizeImage(
    GooglePhotos.isGoogle(id)
        ? FileImage(File(GooglePhotos.I.path(id)))
        : CachedNetworkImageProvider(thumbUrl(id), headers: headers, cacheKey: 'thumb/$id'),
    width: width,
    policy: ResizeImagePolicy.fit,
  );

  /// ~1440 px preview, decoded no larger than [width] px.
  ImageProvider preview(String id, {required int width}) => ResizeImage(
    GooglePhotos.isGoogle(id)
        ? FileImage(File(GooglePhotos.I.path(id)))
        : CachedNetworkImageProvider(previewUrl(id), headers: headers, cacheKey: 'preview/$id'),
    width: width,
    height: width,
    policy: ResizeImagePolicy.fit,
  );

  ImageProvider personThumb(String id, {int width = 240}) => ResizeImage(
    CachedNetworkImageProvider(personThumbUrl(id), headers: headers, cacheKey: 'person/$id'),
    width: width,
    policy: ResizeImagePolicy.fit,
  );
}
