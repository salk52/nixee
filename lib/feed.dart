import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'app_state.dart';
import 'google.dart';

/// A paginated list of assets (timeline, album, person, favorites).
class AssetFeed extends ChangeNotifier {
  AssetFeed({this.albumId, this.personId, this.favorites = false, List<Asset>? seed, int? nextPage = 1})
    : items = seed ?? [],
      _next = nextPage;

  /// A fixed list with no paging (e.g. a memory).
  AssetFeed.fixed(List<Asset> assets) : items = List.of(assets), albumId = null, personId = null, favorites = false, _next = null;

  final String? albumId;
  final String? personId;
  final bool favorites;
  final List<Asset> items;
  int? _next;
  bool _loading = false;
  Object? error;

  bool get hasMore => _next != null;
  bool get loading => _loading;

  /// Drops an asset that was deleted or hidden, so grids and viewers update.
  void remove(String id) {
    final before = items.length;
    items.removeWhere((a) => a.id == id);
    if (items.length != before) notifyListeners();
  }

  Future<void> loadMore() async {
    if (_loading || _next == null) return;
    _loading = true;
    error = null;
    notifyListeners();
    try {
      final page = await AppState.I.api.search(albumId: albumId, personId: personId, favorites: favorites, page: _next!);
      final seen = items.map((a) => a.id).toSet();
      items.addAll(page.items.where((a) => !seen.contains(a.id)));
      _next = page.items.isEmpty ? null : page.nextPage;
    } catch (e) {
      error = e;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }
}

/// Where a slideshow gets its photos.
abstract class SlideSource {
  /// Returns the next batch of image assets (empty = nothing more).
  Future<List<Asset>> nextBatch();
  bool get loops => true;

  /// The slideshow actually displayed [a] (for no-repeat bookkeeping).
  void shown(Asset a) {}

  /// [id] was deleted or hidden from the frame.
  void forget(String id) {}
}

/// Shuffle bag: every photo of a source is shown once, in random order,
/// before any photo repeats. Then the bag is reshuffled for the next round.
///
/// Keys: `all`, `favorites`, `album:ID`, `person:ID`, `google`, `mixed`.
/// The order and how far the slideshow got are saved on the frame, so a
/// restart (or an app update) continues the round instead of starting over.
class BagSource extends SlideSource {
  BagSource(this.key);

  /// The slideshow source chosen in Settings → Photos from.
  factory BagSource.fromSetting(String s) => BagSource(s.isEmpty ? 'all' : s);

  final String key;

  static const _batch = 6;
  static const _refreshEvery = Duration(hours: 3);

  List<String> _order = [];
  int _shown = 0; // saved: _order[0 until _shown] were shown this round
  int _handed = 0; // given to the slideshow (shown or waiting in its queue)
  DateTime? _fetched;
  bool _loaded = false;
  Directory? _dir;

  String get _safe => key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  File get _orderFile => File('${_dir!.path}/$_safe.order.json');
  File get _posFile => File('${_dir!.path}/$_safe.pos');

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    _dir = Directory('${(await getApplicationSupportDirectory()).path}/bags');
    await _dir!.create(recursive: true);
    try {
      _order = (jsonDecode(await _orderFile.readAsString()) as List).cast<String>();
    } catch (_) {}
    try {
      _shown = int.parse((await _posFile.readAsString()).trim());
    } catch (_) {}
    _shown = _shown.clamp(0, _order.length);
    _handed = _shown;
  }

  Future<void> _saveOrder() async {
    try {
      await _orderFile.writeAsString(jsonEncode(_order));
    } catch (_) {}
  }

  Future<void> _savePos() async {
    try {
      await _posFile.writeAsString('$_shown');
    } catch (_) {}
  }

  List<String> get _googleIds => GooglePhotos.I.items.map((a) => a.id).toList();

  /// Every photo id currently in this source.
  Future<List<String>> _universe() async {
    final api = AppState.I.api;
    if (key == 'google') return _googleIds;
    if (key == 'mixed') {
      List<String> immich = const [];
      try {
        immich = await api.imageIds();
      } catch (_) {
        if (_order.isEmpty) rethrow; // keep the old bag if the server is down
        return _order.where((id) => !GooglePhotos.isGoogle(id)).toList() + _googleIds;
      }
      return [...immich, ..._googleIds];
    }
    if (key == 'favorites') return api.imageIds(favorites: true);
    if (key.startsWith('album:')) return api.imageIds(albumId: key.substring(6));
    if (key.startsWith('person:')) return api.imageIds(personId: key.substring(7));
    return api.imageIds();
  }

  /// Syncs the bag with the source: drops removed photos and slots new ones
  /// at random places in the part of this round that hasn't been shown yet.
  Future<void> _refresh() async {
    final List<String> all;
    try {
      all = await _universe();
    } catch (_) {
      if (_order.isEmpty) rethrow;
      return; // server unreachable: carry on with the bag we have
    }
    _fetched = DateTime.now();
    final exists = all.toSet();
    final known = _order.toSet();
    final done = _order.sublist(0, _shown).where(exists.contains).toList();
    final pending = _order.sublist(_shown, _handed).where(exists.contains).toList();
    final rest = _order.sublist(_handed).where(exists.contains).toList();
    final rnd = math.Random();
    for (final id in all.where((id) => !known.contains(id)).toList()..shuffle()) {
      rest.insert(rnd.nextInt(rest.length + 1), id);
    }
    _order = [...done, ...pending, ...rest];
    _shown = done.length;
    _handed = _shown + pending.length;
    await _saveOrder();
    await _savePos();
  }

  /// Everything was handed out: reshuffle for the next round. Photos still
  /// waiting in the slideshow's queue go last, and the round never starts
  /// with the photo that ended the previous one.
  Future<void> _newRound() async {
    final lastShown = _shown > 0 ? _order[_shown - 1] : null;
    final waiting = _order.sublist(_shown, _handed).toSet();
    final fresh = _order.where((id) => !waiting.contains(id)).toList()..shuffle();
    if (fresh.length > 1 && fresh.first == lastShown) {
      final j = 1 + math.Random().nextInt(fresh.length - 1);
      fresh[0] = fresh[j];
      fresh[j] = lastShown!;
    }
    _order = [...fresh, ...waiting];
    _shown = 0;
    _handed = 0;
    await _saveOrder();
    await _savePos();
  }

  @override
  Future<List<Asset>> nextBatch() async {
    await _load();
    final f = _fetched;
    if (f == null || DateTime.now().difference(f) > _refreshEvery || _order.isEmpty) await _refresh();
    if (_order.isEmpty) return const [];
    if (_handed >= _order.length) await _newRound();

    final end = math.min(_handed + _batch, _order.length);
    final ids = _order.sublist(_handed, end);
    _handed = end;

    final google = {for (final a in GooglePhotos.I.items) a.id: a};
    final out = <Asset>[];
    final fetched = await Future.wait(
      ids.map((id) async {
        if (GooglePhotos.isGoogle(id)) return google[id];
        try {
          return await AppState.I.api.asset(id);
        } catch (_) {
          return null;
        }
      }),
    );
    for (final a in fetched) {
      if (a != null && !a.isVideo) out.add(a);
    }
    if (out.isEmpty && ids.any((id) => !GooglePhotos.isGoogle(id))) {
      // Couldn't load any of them (server down?): don't count them as shown.
      _handed -= ids.length;
      throw ApiException('Couldn\'t load photos from the server');
    }
    return out;
  }

  @override
  void shown(Asset a) {
    final i = _order.indexOf(a.id, _shown);
    if (i < 0 || i >= _handed) return;
    _shown = i + 1;
    _savePos();
  }

  @override
  void forget(String id) {
    final i = _order.indexOf(id);
    if (i < 0) return;
    _order.removeAt(i);
    if (i < _shown) _shown--;
    if (i < _handed) _handed--;
    _saveOrder();
    _savePos();
  }
}

/// Plays a feed in order, starting at [start], then wraps around.
class FeedSource extends SlideSource {
  FeedSource(this.feed, {this.start = 0, this.shuffle = false});
  final AssetFeed feed;
  final int start;
  final bool shuffle;
  int _cursor = -1;

  @override
  Future<List<Asset>> nextBatch() async {
    if (_cursor < 0) {
      _cursor = start;
    }
    // Make sure there is something past the cursor.
    while (_cursor >= feed.items.length && feed.hasMore) {
      await feed.loadMore();
      if (feed.error != null) break;
    }
    if (_cursor >= feed.items.length) {
      _cursor = 0; // wrap
    }
    final end = (_cursor + 30).clamp(0, feed.items.length);
    final batch = feed.items.sublist(_cursor, end).where((a) => !a.isVideo).toList();
    _cursor = end;
    if (shuffle) batch.shuffle();
    return batch;
  }
}
