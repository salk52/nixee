import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'app_state.dart';
import 'browse.dart';
import 'feed.dart';
import 'google.dart';
import 'settings.dart';
import 'slideshow.dart';
import 'theme.dart';
import 'tv.dart';
import 'viewer.dart';
import 'widgets.dart';

class _HeroItem {
  _HeroItem({required this.overline, required this.title, required this.subtitle, required this.coverId, required this.open});
  final String overline;
  final String title;
  final String subtitle;
  final String coverId;
  final VoidCallback open;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static bool _autoStarted = false;

  final _header = FocusNode(debugLabel: 'header');
  final _hero = FocusNode(debugLabel: 'hero');
  final _recent = FocusNode(debugLabel: 'recent');
  final _albums = FocusNode(debugLabel: 'albums');
  final _people = FocusNode(debugLabel: 'people');
  final _favs = FocusNode(debugLabel: 'favorites');
  final _google = FocusNode(debugLabel: 'google');

  void _onGoogleChanged() {
    if (mounted) setState(() {});
  }

  List<_HeroItem> _heroes = [];
  final _heroIndex = ValueNotifier(0);
  Timer? _heroTimer;

  AssetFeed? _recentFeed;
  AssetFeed? _favFeed;
  List<Album>? _albumList;
  List<Person>? _peopleList;

  final _backdropId = ValueNotifier<String?>(null);
  bool _loading = true;
  String? _error;

  // Keeping Home fresh on a frame that runs for days.
  static const _staleOnReturn = Duration(minutes: 10);
  static const _staleInBackground = Duration(minutes: 30);
  DateTime? _loadedAt;
  Timer? _refreshTimer;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _load();
    GooglePhotos.I.revision.addListener(_onGoogleChanged);
    _hero.addListener(() {
      if (_hero.hasFocus && _heroes.isNotEmpty) _backdropId.value = _heroes[_heroIndex.value].coverId;
    });
    _refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      final visible = ModalRoute.of(context)?.isCurrent == true;
      // Just came back (e.g. the screensaver ended): use the shorter rule.
      _maybeRefresh(visible && _wasAway ? _staleOnReturn : _staleInBackground);
      _wasAway = !visible;
    });
  }

  bool _wasAway = false;

  @override
  void dispose() {
    _heroTimer?.cancel();
    _refreshTimer?.cancel();
    _heroIndex.dispose();
    _backdropId.dispose();
    GooglePhotos.I.revision.removeListener(_onGoogleChanged);
    _retryTimer?.cancel();
    for (final n in [_header, _hero, _google, _recent, _albums, _people, _favs]) {
      n.dispose();
    }
    super.dispose();
  }

  /// Refreshes quietly if the data is older than [maxAge] or from another day
  /// ("On this day" changes at midnight). Only while Home is on screen.
  void _maybeRefresh(Duration maxAge) {
    final at = _loadedAt;
    // Asleep: nobody is looking; the next tick after waking catches up.
    if (!mounted || at == null || _refreshing || _loading || AppState.I.sleeping.value) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final now = DateTime.now();
    final newDay = now.year != at.year || now.month != at.month || now.day != at.day;
    if (newDay || now.difference(at) >= maxAge) _load(silent: true);
  }

  Future<void> _manualRefresh() async {
    if (_refreshing || _loading) return;
    final ok = await _load(silent: true);
    if (!mounted) return;
    if (ok) {
      showToast(context, Icons.check_rounded, 'Library refreshed');
    } else {
      showToast(context, Icons.cloud_off_rounded, 'Couldn\'t reach your Immich server');
    }
  }

  /// Loads everything on Home. A [silent] load keeps the current content and
  /// focus on screen and only swaps data in when it arrives. Returns success.
  Future<bool> _load({bool silent = false, bool retry = false}) async {
    _retryTimer?.cancel();
    silent = silent && _error == null && _loadedAt != null;
    if (silent) {
      setState(() => _refreshing = true);
    } else if (retry) {
      // Automatic retry: keep the "waiting" message up, no spinner flash.
    } else {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final api = AppState.I.api;
    Object? lastError;
    Future<R?> safe<R>(Future<R> f) async {
      try {
        return await f;
      } catch (e) {
        lastError = e;
        return null;
      }
    }

    final results = await Future.wait([
      safe(api.memories()),
      safe(api.search(page: 1, size: 40)),
      safe(api.albums()),
      safe(api.people()),
      safe(api.search(page: 1, size: 40, favorites: true)),
      safe(api.random(size: 6)),
    ]);
    if (!mounted) return false;

    final memories = results[0] as List<Memory>?;
    final recent = results[1] as AssetPage?;
    final albums = results[2] as List<Album>?;
    final people = results[3] as List<Person>?;
    final favs = results[4] as AssetPage?;
    final rnd = results[5] as List<Asset>?;

    final heroes = <_HeroItem>[];
    for (final m in memories ?? const <Memory>[]) {
      final cover = m.assets.firstWhere((a) => !a.isVideo, orElse: () => m.assets.first);
      heroes.add(
        _HeroItem(
          overline: 'ON THIS DAY',
          title: m.title,
          subtitle: '${plural(m.assets.length, 'photo')}${cover.takenAt != null ? '  ·  ${fmtDate(cover.takenAt!)}' : ''}',
          coverId: cover.id,
          open: () => _openSlideshow(FeedSource(AssetFeed.fixed(m.assets)), title: m.title),
        ),
      );
    }
    for (final a in (rnd ?? const <Asset>[]).take(heroes.isEmpty ? 6 : 3)) {
      final when = a.takenAt;
      heroes.add(
        _HeroItem(
          overline: 'REDISCOVER',
          title: when != null ? fmtMonthYear(when) : 'From your library',
          subtitle: a.place.isNotEmpty ? a.place : (when != null ? fmtDate(when, weekday: true) : ''),
          coverId: a.id,
          open: () => _openViewer(AssetFeed.fixed([a]), 0),
        ),
      );
    }

    final failed = memories == null && recent == null && albums == null;

    if (silent) {
      // Server unreachable: keep showing what we have, try again later.
      if (failed) {
        setState(() => _refreshing = false);
        return false;
      }
      setState(() {
        _refreshing = false;
        _loadedAt = DateTime.now();
        // Keep the previous data for any part that failed this time.
        if (memories != null || rnd != null) {
          _heroes = heroes;
          _heroIndex.value = 0;
          if (_hero.hasFocus && heroes.isNotEmpty) _backdropId.value = heroes.first.coverId;
        }
        if (recent != null) _recentFeed = AssetFeed(seed: recent.items, nextPage: recent.nextPage);
        if (favs != null) _favFeed = favs.items.isEmpty ? null : AssetFeed(favorites: true, seed: favs.items, nextPage: favs.nextPage);
        if (albums != null) _albumList = albums;
        if (people != null) _peopleList = people;
      });
      _startHeroTimer();
      // If the focused row vanished (e.g. no favorites any more), land somewhere sensible.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        final nodes = [_header, _hero, _google, _recent, _albums, _people, _favs];
        if (!nodes.any((n) => n.hasFocus)) {
          nodes.firstWhere((n) => n.context != null, orElse: () => _header).requestFocus();
        }
      });
      return true;
    }

    setState(() {
      _loading = false;
      _loadedAt = failed ? null : DateTime.now();
      _heroes = heroes;
      _heroIndex.value = 0;
      _recentFeed = recent == null ? null : AssetFeed(seed: recent.items, nextPage: recent.nextPage);
      _favFeed = favs == null || favs.items.isEmpty ? null : AssetFeed(favorites: true, seed: favs.items, nextPage: favs.nextPage);
      _albumList = albums;
      _peopleList = people;
      _error = failed ? _describe(lastError) : null;
      if (heroes.isNotEmpty) _backdropId.value = heroes.first.coverId;
    });
    _startHeroTimer();

    if (failed) {
      // Typical right after boot: Nixee starts before Wi-Fi is up. Keep trying.
      const steps = [3, 5, 10, 20, 30];
      final wait = steps[_retryAttempt.clamp(0, steps.length - 1)];
      _retryAttempt++;
      _retryTimer = Timer(Duration(seconds: wait), () {
        if (mounted) _load(retry: true);
      });
    } else {
      _retryAttempt = 0;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final first = [_hero, _google, _recent, _albums, _people, _favs, _header].firstWhere((n) => n.context != null, orElse: () => _header);
      if (!retry || !failed) first.requestFocus();
      if (!failed && !_autoStarted) {
        _autoStarted = true;
        if (AppState.I.settings.value.startInSlideshow) _startDefaultSlideshow();
      }
    });
    return !failed;
  }

  int _retryAttempt = 0;
  Timer? _retryTimer;

  /// A human message for why Home couldn't load.
  String _describe(Object? e) {
    final s = '$e';
    if (e is ApiException && (e.status == 401 || e.status == 403)) {
      return 'Immich no longer accepts this frame\'s key.\nOpen Settings and pair again.';
    }
    if (s.contains('unreachable') || s.contains('errno = 101') || s.contains('Failed host lookup') || s.contains('No route to host')) {
      return 'Waiting for the network…';
    }
    final host = Uri.tryParse(AppState.I.creds.value?.server ?? '')?.authority ?? 'your server';
    return 'Connecting to Immich at $host…';
  }

  void _startHeroTimer() {
    _heroTimer?.cancel();
    _heroTimer = Timer.periodic(const Duration(seconds: 9), (_) {
      if (_heroes.length < 2 || AppState.I.sleeping.value || !mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      _setHero((_heroIndex.value + 1) % _heroes.length);
    });
  }

  void _setHero(int i) {
    _heroIndex.value = i;
    if (_hero.hasFocus) _backdropId.value = _heroes[i].coverId;
  }

  // ---------- navigation ----------

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(fadeRoute(page));
    // Back on Home: refresh if we've been away a while.
    _maybeRefresh(_staleOnReturn);
  }

  void _openViewer(AssetFeed feed, int index) => _push(ViewerScreen(feed: feed, initialIndex: index));

  void _openSlideshow(SlideSource source, {String? title}) => _push(SlideshowScreen(source: source, title: title));

  void _startDefaultSlideshow() => _openSlideshow(BagSource.fromSetting(AppState.I.settings.value.source));

  Future<void> _openSettings() async {
    await _push(const SettingsScreen());
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final heroH = ((size.width - 96) * 9 / 16).clamp(220.0, size.height * (size.height > size.width ? 0.34 : 0.44));

    // Nixee is the frame's home app: Back on Home has nowhere to go.
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, e) {
            if (e is! KeyDownEvent) return KeyEventResult.ignored;
            if (e.logicalKey == Keys.play) {
              _startDefaultSlideshow();
              return KeyEventResult.handled;
            }
            if (e.logicalKey == Keys.menu) {
              _openSettings();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              SoftBackdrop.tracking(_backdropId, dim: 0.62),
              SafeArea(
                child: TvSections(
                  nodes: [_header, _hero, _google, _recent, _albums, _people, _favs],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _headerBar(),
                      Expanded(child: _body(heroH)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _headerBar() => Padding(
    padding: const EdgeInsets.fromLTRB(48, 26, 48, 8),
    child: Row(
      children: [
        const Wordmark(size: 26),
        const Spacer(),
        TvButtonBar(
          focusNode: _header,
          compact: true,
          actions: [
            TvAction(Icons.play_arrow_rounded, 'Slideshow', _startDefaultSlideshow),
            TvAction(Icons.photo_library_outlined, 'Albums', () => _push(const AlbumsScreen())),
            TvAction(_refreshing ? Icons.hourglass_top_rounded : Icons.refresh_rounded, '', _manualRefresh),
            TvAction(Icons.tune_rounded, '', _openSettings),
          ],
        ),
        const SizedBox(width: 28),
        const Clock(),
      ],
    ),
  );

  Widget _body(double heroH) {
    if (_loading) return const StatusView.loading();
    if (_error != null) {
      final waitingForWifi = _error!.startsWith('Waiting');
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(waitingForWifi ? Icons.wifi_rounded : Icons.cloud_sync_outlined, size: 52, color: C.faint),
            const SizedBox(height: 18),
            Text(
              _error!,
              style: T.title.copyWith(fontSize: 24, fontWeight: FontWeight.w500),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text('Retrying automatically. You can also press ↻ at the top.', style: T.caption),
          ],
        ),
      );
    }

    final recent = _recentFeed?.items ?? const <Asset>[];
    final google = GooglePhotos.I.items;
    final favs = _favFeed?.items ?? const <Asset>[];
    final albums = _albumList ?? const <Album>[];
    final people = _peopleList ?? const <Person>[];

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 80),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_heroes.isNotEmpty)
            TvAnchor(
              node: _hero,
              alignment: 0.0,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(48, 14, 48, 6),
                child: ValueListenableBuilder<int>(valueListenable: _heroIndex, builder: (_, index, _) => _heroCard(heroH, index)),
              ),
            ),
          if (google.isNotEmpty)
            _section(
              node: _google,
              title: 'From Google Photos',
              child: TvRow(
                focusNode: _google,
                itemCount: google.length.clamp(0, 30) + 1,
                itemWidth: 236,
                itemHeight: 158,
                onIndexChanged: (i) {
                  if (i < google.length && i < 30) _backdropId.value = google[i].id;
                },
                onSelect: (i) =>
                    i < google.length && i < 30 ? _openViewer(AssetFeed.fixed(GooglePhotos.I.items), i) : _push(AssetGridScreen.google()),
                itemBuilder: (_, i, f) =>
                    i < google.length && i < 30 ? PhotoTile(asset: google[i], focused: f) : SeeAllTile(focused: f, label: 'All'),
              ),
            ),
          if (recent.isNotEmpty)
            _section(
              node: _recent,
              title: 'Recent',
              child: TvRow(
                focusNode: _recent,
                itemCount: recent.length + 1,
                itemWidth: 236,
                itemHeight: 158,
                onIndexChanged: (i) {
                  if (i < recent.length) _backdropId.value = recent[i].id;
                },
                onSelect: (i) => i < recent.length ? _openViewer(_recentFeed!, i) : _push(AssetGridScreen.timeline()),
                itemBuilder: (_, i, f) =>
                    i < recent.length ? PhotoTile(asset: recent[i], focused: f) : SeeAllTile(focused: f, label: 'All photos'),
              ),
            ),
          if (albums.isNotEmpty)
            _section(
              node: _albums,
              title: 'Albums',
              child: TvRow(
                focusNode: _albums,
                itemCount: albums.length.clamp(0, 20) + 1,
                itemWidth: 260,
                itemHeight: 195 + 58,
                onIndexChanged: (i) {
                  if (i < albums.length && i < 20) _backdropId.value = albums[i].coverId;
                },
                onSelect: (i) => i < albums.length && i < 20 ? _push(AssetGridScreen.album(albums[i])) : _push(const AlbumsScreen()),
                itemBuilder: (_, i, f) => i < albums.length && i < 20
                    ? AlbumTile(album: albums[i], focused: f)
                    : SeeAllTile(focused: f, label: 'All albums', height: 195),
              ),
            ),
          if (people.isNotEmpty)
            _section(
              node: _people,
              title: 'People',
              child: TvRow(
                focusNode: _people,
                itemCount: people.length.clamp(0, 24) + (people.length > 24 ? 1 : 0),
                itemWidth: 140,
                itemHeight: 140 + 44,
                gap: 26,
                onSelect: (i) => i < people.length && i < 24 ? _push(AssetGridScreen.person(people[i])) : _push(const PeopleScreen()),
                itemBuilder: (_, i, f) => i < people.length && i < 24
                    ? PersonTile(person: people[i], focused: f)
                    : SeeAllTile(focused: f, label: 'Everyone', height: 140, circle: true),
              ),
            ),
          if (favs.isNotEmpty)
            _section(
              node: _favs,
              title: 'Favorites',
              child: TvRow(
                focusNode: _favs,
                itemCount: favs.length + 1,
                itemWidth: 236,
                itemHeight: 158,
                onIndexChanged: (i) {
                  if (i < favs.length) _backdropId.value = favs[i].id;
                },
                onSelect: (i) => i < favs.length ? _openViewer(_favFeed!, i) : _push(AssetGridScreen.favorites()),
                itemBuilder: (_, i, f) =>
                    i < favs.length ? PhotoTile(asset: favs[i], focused: f) : SeeAllTile(focused: f, label: 'All favorites'),
              ),
            ),
          if (_heroes.isEmpty && recent.isEmpty && albums.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 120),
              child: StatusView.message(
                'Your library is empty.\nUpload some photos to Immich and they will show up here.',
                icon: Icons.photo_outlined,
              ),
            ),
        ],
      ),
    );
  }

  Widget _section({required FocusNode node, required String title, required Widget child}) => TvAnchor(
    node: node,
    alignment: 0.08,
    child: Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 48),
            child: Text(title, style: T.section),
          ),
          child,
        ],
      ),
    ),
  );

  Widget _heroCard(double height, int index) {
    final item = _heroes[index.clamp(0, _heroes.length - 1)];
    final w = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Focus(
      focusNode: _hero,
      onKeyEvent: (_, e) {
        final k = e.logicalKey;
        if (Keys.isSelect(k)) {
          if (e is KeyDownEvent) item.open();
          return KeyEventResult.handled;
        }
        if (!Keys.isPress(e)) return KeyEventResult.ignored;
        if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.arrowLeft) {
          final d = k == LogicalKeyboardKey.arrowRight ? 1 : -1;
          _setHero((_heroIndex.value + d) % _heroes.length);
          _startHeroTimer();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ListenableBuilder(
        listenable: _hero,
        builder: (context, _) => FocusFrame(
          focused: _hero.hasFocus,
          radius: 22,
          scale: 1.015,
          child: SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 900),
                  child: NetImage(AppState.I.api.preview(item.coverId, width: (w * dpr).round()), key: ValueKey(item.coverId)),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomLeft,
                      end: Alignment.topRight,
                      colors: [Color(0xE6000000), Color(0x55000000), Color(0x00000000)],
                      stops: [0, 0.5, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: 34,
                  right: 34,
                  bottom: 28,
                  child: AnimatedSwitcher(
                    duration: kMed,
                    child: Column(
                      key: ValueKey(item.coverId),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(item.overline, style: T.overline),
                        const SizedBox(height: 6),
                        Text(item.title, style: T.display, maxLines: 1, overflow: TextOverflow.ellipsis),
                        if (item.subtitle.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(item.subtitle, style: T.body.copyWith(color: const Color(0xD9FFFFFF))),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_heroes.length > 1)
                  Positioned(
                    right: 30,
                    bottom: 34,
                    child: Row(
                      children: [
                        for (var i = 0; i < _heroes.length; i++)
                          AnimatedContainer(
                            duration: kMed,
                            margin: const EdgeInsets.only(left: 6),
                            width: i == index ? 22 : 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: i == index ? Colors.white : const Color(0x66FFFFFF),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tiles
// ---------------------------------------------------------------------------

class PhotoTile extends StatelessWidget {
  const PhotoTile({super.key, required this.asset, required this.focused, this.radius = 14});
  final Asset asset;
  final bool focused;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return FocusFrame(
      focused: focused,
      radius: radius,
      child: Stack(
        fit: StackFit.expand,
        children: [
          NetImage(AppState.I.api.thumb(asset.id)),
          if (asset.isVideo)
            Positioned(
              right: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(20)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.play_arrow_rounded, size: 16, color: Colors.white),
                    if (asset.duration != null) ...[
                      const SizedBox(width: 2),
                      Text(
                        fmtDuration(asset.duration!),
                        style: const TextStyle(fontFamily: kFont, fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (asset.isFavorite)
            const Positioned(
              left: 8,
              bottom: 8,
              child: Icon(
                Icons.favorite_rounded,
                size: 18,
                color: Colors.white,
                shadows: [Shadow(color: Color(0x88000000), blurRadius: 6)],
              ),
            ),
        ],
      ),
    );
  }
}

class AlbumTile extends StatelessWidget {
  const AlbumTile({super.key, required this.album, required this.focused});
  final Album album;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final range = fmtRange(album.start, album.end);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: FocusFrame(
            focused: focused,
            child: album.coverId == null
                ? const ColoredBox(
                    color: C.surfaceHi,
                    child: Center(child: Icon(Icons.photo_album_outlined, color: C.faint, size: 36)),
                  )
                : NetImage(AppState.I.api.thumb(album.coverId!, width: 400)),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          album.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: T.label.copyWith(color: focused ? Colors.white : C.text),
        ),
        const SizedBox(height: 2),
        Text(
          [plural(album.count, 'item'), if (range.isNotEmpty) range, if (album.shared) 'Shared'].join('  ·  '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: T.caption,
        ),
      ],
    );
  }
}

class PersonTile extends StatelessWidget {
  const PersonTile({super.key, required this.person, required this.focused});
  final Person person;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: FocusFrame(
            focused: focused,
            circle: true,
            scale: 1.09,
            child: NetImage(AppState.I.api.personThumb(person.id), icon: Icons.person_outline_rounded),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          person.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: T.label.copyWith(color: focused ? Colors.white : C.muted),
        ),
      ],
    );
  }
}

class SeeAllTile extends StatelessWidget {
  const SeeAllTile({super.key, required this.focused, required this.label, this.height, this.circle = false});
  final bool focused;
  final String label;
  final double? height;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final tile = FocusFrame(
      focused: focused,
      circle: circle,
      child: ColoredBox(
        color: focused ? const Color(0x33FFFFFF) : const Color(0x1AFFFFFF),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.arrow_forward_rounded, color: C.text, size: 30),
              if (!circle) ...[const SizedBox(height: 8), Text(label, style: T.label)],
            ],
          ),
        ),
      ),
    );
    if (height == null) return tile;
    return Column(
      crossAxisAlignment: circle ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        SizedBox(height: height, width: circle ? height : null, child: tile),
        if (circle) ...[const SizedBox(height: 12), Text(label, style: T.label.copyWith(color: focused ? Colors.white : C.muted))],
      ],
    );
  }
}
