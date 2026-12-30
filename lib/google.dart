import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'api.dart';

/// A Google Photos Picker session: the user picks photos on their phone.
class PickerSession {
  PickerSession(Map<String, dynamic> j)
    : id = j['id'] as String,
      uri = j['pickerUri'] as String? ?? '',
      done = j['mediaItemsSet'] == true,
      pollEvery = _dur((j['pollingConfig'] as Map?)?['pollInterval'], const Duration(seconds: 5)),
      timeout = _dur((j['pollingConfig'] as Map?)?['timeoutIn'], const Duration(minutes: 30));

  final String id;
  final String uri;
  final bool done;
  final Duration pollEvery;
  final Duration timeout;

  /// "5s" / "3.5s" → Duration.
  static Duration _dur(Object? v, Duration fallback) {
    final s = '$v';
    final n = double.tryParse(s.endsWith('s') ? s.substring(0, s.length - 1) : s);
    return n == null ? fallback : Duration(milliseconds: (n * 1000).round());
  }
}

class ImportResult {
  const ImportResult(this.added, this.skippedVideos, this.failed);
  final int added;
  final int skippedVideos;
  final int failed;
}

/// Photos picked from Google Photos, downloaded to the frame.
///
/// Google's Picker API only gives access to what the user picks, through
/// URLs that expire after an hour, so the frame keeps its own copies.
/// Items are exposed as [Asset]s with ids starting with "g:", so the rest
/// of Nixee (grid, viewer, slideshow) shows them like Immich photos.
class GooglePhotos {
  GooglePhotos._();
  static final GooglePhotos I = GooglePhotos._();

  static const scope = 'https://www.googleapis.com/auth/photospicker.mediaitems.readonly';
  static const _api = 'https://photospicker.googleapis.com/v1';

  /// Long side of the downloaded copies (the screen is 1280 px).
  static const _maxSide = 1600;

  late Directory _dir;
  Map<String, dynamic>? _account; // clientId, clientSecret, refreshToken
  String? _token;
  DateTime _tokenExpiry = DateTime(0);

  final List<Asset> items = [];

  /// Bumped whenever [items] or the connection changes (UI listens).
  final ValueNotifier<int> revision = ValueNotifier(0);

  bool get connected => _account != null;
  static bool isGoogle(String id) => id.startsWith('g:');

  File get _indexFile => File('${_dir.path}/index.json');
  File get _accountFile => File('${_dir.path}/account.json');

  String path(String id) => '${_dir.path}/${id.substring(2).replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.jpg';

  Future<void> load() async {
    final base = await getApplicationSupportDirectory();
    _dir = Directory('${base.path}/google');
    await _dir.create(recursive: true);
    try {
      _account = jsonDecode(await _accountFile.readAsString()) as Map<String, dynamic>;
    } catch (_) {}
    try {
      final list = jsonDecode(await _indexFile.readAsString()) as List;
      items
        ..clear()
        ..addAll(list.map((j) => Asset(Map<String, dynamic>.from(j as Map))));
    } catch (_) {}
    _sort();
  }

  void _sort() => items.sort((a, b) => (b.takenAt ?? DateTime(0)).compareTo(a.takenAt ?? DateTime(0)));

  Future<void> _saveIndex() async {
    await _indexFile.writeAsString(jsonEncode(items.map((a) => a.json).toList()));
    revision.value++;
  }

  // ---------- account ----------

  /// Stores the account sent by the PC setup script, after checking it works.
  Future<void> connect({required String clientId, required String clientSecret, required String refreshToken}) async {
    final previous = _account;
    _account = {'clientId': clientId, 'clientSecret': clientSecret, 'refreshToken': refreshToken};
    _token = null;
    try {
      await _accessToken();
    } catch (e) {
      _account = previous;
      rethrow;
    }
    await _accountFile.writeAsString(jsonEncode(_account));
    revision.value++;
  }

  Future<void> disconnect() async {
    _account = null;
    _token = null;
    try {
      await _accountFile.delete();
    } catch (_) {}
    revision.value++;
  }

  Future<String> _accessToken() async {
    final t = _token;
    if (t != null && DateTime.now().isBefore(_tokenExpiry)) return t;
    final a = _account;
    if (a == null) throw ApiException('Google Photos isn\'t connected');
    final res = await http
        .post(
          Uri.parse('https://oauth2.googleapis.com/token'),
          body: {
            'client_id': a['clientId'],
            'client_secret': a['clientSecret'],
            'refresh_token': a['refreshToken'],
            'grant_type': 'refresh_token',
          },
        )
        .timeout(const Duration(seconds: 20));
    Map j = const {};
    try {
      j = jsonDecode(res.body) as Map;
    } catch (_) {}
    if (res.statusCode != 200 || j['access_token'] == null) {
      if (j['error'] == 'invalid_grant') throw ApiException('Google sign-in has expired. Connect Google Photos again.', 401);
      throw ApiException('Google sign-in failed (${j['error'] ?? res.statusCode})', res.statusCode);
    }
    _token = j['access_token'] as String;
    final secs = (j['expires_in'] as num?)?.toInt() ?? 3600;
    _tokenExpiry = DateTime.now().add(Duration(seconds: secs - 120));
    return _token!;
  }

  Future<Map<String, dynamic>> _call(String method, String path, {Map<String, String>? query}) async {
    final token = await _accessToken();
    final req = http.Request(method, Uri.parse('$_api/$path').replace(queryParameters: query))..headers['Authorization'] = 'Bearer $token';
    if (method == 'POST') {
      req.headers['Content-Type'] = 'application/json';
      req.body = '{}';
    }
    final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 20)));
    if (res.statusCode >= 400) {
      var msg = 'Google Photos error (HTTP ${res.statusCode})';
      try {
        final e = (jsonDecode(res.body) as Map)['error'] as Map;
        if (e['message'] != null) msg = '${e['message']}';
      } catch (_) {}
      throw ApiException(msg, res.statusCode);
    }
    return res.body.isEmpty ? {} : jsonDecode(res.body) as Map<String, dynamic>;
  }

  // ---------- picking ----------

  Future<PickerSession> createSession() async => PickerSession(await _call('POST', 'sessions'));

  Future<PickerSession> getSession(String id) async => PickerSession(await _call('GET', 'sessions/$id'));

  Future<void> deleteSession(String id) async {
    try {
      await _call('DELETE', 'sessions/$id');
    } catch (_) {}
  }

  /// Downloads the photos picked in [sessionId]. Videos are skipped.
  Future<ImportResult> importSession(String sessionId, void Function(int done, int total) progress) async {
    final picked = <Map<String, dynamic>>[];
    String? page;
    do {
      final j = await _call('GET', 'mediaItems', query: {'sessionId': sessionId, 'pageSize': '100', 'pageToken': ?page});
      picked.addAll(((j['mediaItems'] as List?) ?? const []).cast<Map<String, dynamic>>());
      page = j['nextPageToken'] as String?;
    } while (page != null && page.isNotEmpty);

    final photos = picked.where((m) => m['type'] == 'PHOTO').toList();
    final videos = picked.length - photos.length;
    final have = items.map((a) => a.id).toSet();
    var added = 0, failed = 0;

    for (var i = 0; i < photos.length; i++) {
      progress(i, photos.length);
      final m = photos[i];
      final id = 'g:${m['id']}';
      if (have.contains(id)) continue;
      final file = (m['mediaFile'] as Map?) ?? const {};
      final meta = (file['mediaFileMetadata'] as Map?) ?? const {};
      try {
        final token = await _accessToken();
        final res = await http
            .get(Uri.parse('${file['baseUrl']}=w$_maxSide-h$_maxSide'), headers: {'Authorization': 'Bearer $token'})
            .timeout(const Duration(seconds: 60));
        if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
          failed++;
          continue;
        }
        await File(path(id)).writeAsBytes(res.bodyBytes, flush: true);
      } catch (_) {
        failed++;
        continue;
      }
      final created = DateTime.tryParse('${m['createTime']}')?.toLocal();
      items.add(
        Asset({
          'id': id,
          'type': 'IMAGE',
          'source': 'google',
          'originalFileName': file['filename'] ?? '',
          // Asset.takenAt reads this as local wall-clock time.
          if (created != null) 'localDateTime': created.toIso8601String(),
          'width': _num(meta['width']),
          'height': _num(meta['height']),
          'isFavorite': false,
          'exifInfo': {'make': meta['cameraMake'], 'model': meta['cameraModel']},
        }),
      );
      have.add(id);
      added++;
      if (added % 5 == 0) await _saveIndex(); // photos show up on Home as they arrive
    }
    progress(photos.length, photos.length);
    _sort();
    await _saveIndex();
    return ImportResult(added, videos, failed);
  }

  static num? _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

  // ---------- background import ----------

  /// (done, total) while a background import runs; null when idle.
  final ValueNotifier<(int, int)?> importing = ValueNotifier(null);

  /// Set when a background import finishes (or fails), for a toast.
  final ValueNotifier<({ImportResult? result, String? error})?> lastImport = ValueNotifier(null);

  final List<String> _queue = [];

  /// Downloads the picks of [sessionId] without blocking the UI. Several
  /// pick sessions in a row are queued and handled one after another.
  void importInBackground(String sessionId) {
    _queue.add(sessionId);
    if (importing.value == null) unawaited(_drain());
  }

  Future<void> _drain() async {
    while (_queue.isNotEmpty) {
      final id = _queue.removeAt(0);
      importing.value = (0, 0);
      try {
        final r = await importSession(id, (d, t) => importing.value = (d, t));
        lastImport.value = (result: r, error: null);
      } catch (e) {
        lastImport.value = (result: null, error: e is ApiException ? e.message : 'Couldn\'t download from Google Photos');
      } finally {
        await deleteSession(id);
      }
    }
    importing.value = null;
  }

  // ---------- local copies ----------

  Future<void> remove(String id) async {
    items.removeWhere((a) => a.id == id);
    try {
      await File(path(id)).delete();
    } catch (_) {}
    await _saveIndex();
  }

  Future<void> removeAll() async {
    for (final a in List.of(items)) {
      try {
        await File(path(a.id)).delete();
      } catch (_) {}
    }
    items.clear();
    await _saveIndex();
  }

  /// Approximate space used on the frame, in MB.
  Future<double> sizeMb() async {
    var total = 0;
    await for (final f in _dir.list()) {
      if (f is File && f.path.endsWith('.jpg')) total += await f.length();
    }
    return total / (1 << 20);
  }
}
