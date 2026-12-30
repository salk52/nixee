import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'app_state.dart';
import 'feed.dart';
import 'google.dart';
import 'home.dart';
import 'slideshow.dart';
import 'theme.dart';
import 'tv.dart';
import 'viewer.dart';
import 'widgets.dart';

bool _portrait(BuildContext c) {
  final s = MediaQuery.sizeOf(c);
  return s.height > s.width;
}

/// Shared page header: overline, big title, subtitle, actions on the right.
class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.overline, required this.title, this.subtitle, this.actions});
  final String overline;
  final String title;
  final String? subtitle;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(overline, style: T.overline),
        const SizedBox(height: 6),
        Text(title, style: T.display, maxLines: 1, overflow: TextOverflow.ellipsis),
        if (subtitle != null && subtitle!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(subtitle!, style: T.body.copyWith(color: C.muted)),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 34, 48, 14),
      child: _portrait(context) || actions == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                text,
                if (actions != null) ...[const SizedBox(height: 18), actions!],
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: text),
                const SizedBox(width: 24),
                actions!,
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Photo grid (timeline / album / person / favorites)
// ---------------------------------------------------------------------------

class AssetGridScreen extends StatefulWidget {
  const AssetGridScreen._({
    required this.overline,
    required this.title,
    this.subtitle,
    required this.feed,
    required this.shuffleSource,
    this.coverId,
  });

  factory AssetGridScreen.timeline() =>
      AssetGridScreen._(overline: 'LIBRARY', title: 'All photos', feed: AssetFeed(), shuffleSource: BagSource('all'));

  factory AssetGridScreen.google() => AssetGridScreen._(
    overline: 'GOOGLE PHOTOS',
    title: 'From Google Photos',
    subtitle: plural(GooglePhotos.I.items.length, 'photo'),
    feed: AssetFeed.fixed(GooglePhotos.I.items),
    shuffleSource: BagSource('google'),
  );

  factory AssetGridScreen.favorites() =>
      AssetGridScreen._(overline: 'LIBRARY', title: 'Favorites', feed: AssetFeed(favorites: true), shuffleSource: BagSource('favorites'));

  factory AssetGridScreen.album(Album a) => AssetGridScreen._(
    overline: a.shared ? 'SHARED ALBUM' : 'ALBUM',
    title: a.name,
    subtitle: [plural(a.count, 'item'), fmtRange(a.start, a.end)].where((s) => s.isNotEmpty).join('  ·  '),
    feed: AssetFeed(albumId: a.id),
    shuffleSource: BagSource('album:${a.id}'),
    coverId: a.coverId,
  );

  factory AssetGridScreen.person(Person p) => AssetGridScreen._(
    overline: 'PERSON',
    title: p.name,
    feed: AssetFeed(personId: p.id),
    shuffleSource: BagSource('person:${p.id}'),
  );

  final String overline;
  final String title;
  final String? subtitle;
  final AssetFeed feed;
  final SlideSource shuffleSource;
  final String? coverId;

  @override
  State<AssetGridScreen> createState() => _AssetGridScreenState();
}

class _AssetGridScreenState extends State<AssetGridScreen> {
  final _header = FocusNode(debugLabel: 'grid-header');
  final _grid = FocusNode(debugLabel: 'grid');
  final _gridKey = GlobalKey<TvGridState>();
  int _index = 0;
  final _backdropId = ValueNotifier<String?>(null);

  AssetFeed get feed => widget.feed;

  @override
  void initState() {
    super.initState();
    _backdropId.value = widget.coverId;
    feed.addListener(_onFeed);
    if (feed.items.isEmpty) {
      feed.loadMore();
    } else {
      _focusGrid();
    }
  }

  bool _focused = false;
  void _onFeed() {
    if (!mounted) return;
    setState(() {});
    if (!_focused && feed.items.isNotEmpty) _focusGrid();
  }

  void _focusGrid() {
    _focused = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) (_grid.context != null ? _grid : _header).requestFocus();
    });
  }

  @override
  void dispose() {
    feed.removeListener(_onFeed);
    _backdropId.dispose();
    _header.dispose();
    _grid.dispose();
    super.dispose();
  }

  Future<void> _open(int i) async {
    final back = await Navigator.of(context).push<int>(fadeRoute(ViewerScreen(feed: feed, initialIndex: i)));
    if (back != null && mounted) _gridKey.currentState?.jumpTo(back);
  }

  void _slideshow({bool shuffle = false}) {
    Navigator.of(context).push(
      fadeRoute(
        SlideshowScreen(
          source: shuffle ? widget.shuffleSource : FeedSource(feed, start: _index),
          title: widget.title,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = feed.items;
    final cols = _portrait(context) ? 4 : 6;
    Widget body;
    if (items.isEmpty && (feed.loading || feed.hasMore) && feed.error == null) {
      body = const StatusView.loading();
    } else if (items.isEmpty) {
      body = StatusView.message(
        feed.error != null ? 'Couldn\'t load photos.\n${feed.error}' : 'Nothing here yet.',
        icon: feed.error != null ? Icons.cloud_off_rounded : Icons.photo_outlined,
      );
    } else {
      body = TvGrid(
        key: _gridKey,
        focusNode: _grid,
        itemCount: items.length,
        columns: cols,
        aspect: 1,
        gap: 12,
        onNearEnd: feed.loadMore,
        onIndexChanged: (i) {
          _index = i;
          _backdropId.value = items[i].id;
        },
        onSelect: _open,
        itemBuilder: (_, i, f) => PhotoTile(asset: items[i], focused: f, radius: 10),
      );
    }

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          SoftBackdrop.tracking(_backdropId, dim: 0.7),
          SafeArea(
            child: TvSections(
              nodes: [_header, _grid],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PageHeader(
                    overline: widget.overline,
                    title: widget.title,
                    subtitle: widget.subtitle,
                    actions: TvButtonBar(
                      focusNode: _header,
                      compact: true,
                      actions: [
                        TvAction(Icons.play_arrow_rounded, 'Play', _slideshow),
                        TvAction(Icons.shuffle_rounded, 'Shuffle', () => _slideshow(shuffle: true)),
                      ],
                    ),
                  ),
                  Expanded(child: body),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Albums
// ---------------------------------------------------------------------------

class AlbumsScreen extends StatefulWidget {
  const AlbumsScreen({super.key});

  @override
  State<AlbumsScreen> createState() => _AlbumsScreenState();
}

class _AlbumsScreenState extends State<AlbumsScreen> {
  final _grid = FocusNode(debugLabel: 'albums-grid');
  List<Album>? _albums;
  String? _error;
  final _backdropId = ValueNotifier<String?>(null);

  @override
  void initState() {
    super.initState();
    AppState.I.api.albums().then(
      (a) {
        if (!mounted) return;
        setState(() => _albums = a);
        WidgetsBinding.instance.addPostFrameCallback((_) => _grid.requestFocus());
      },
      onError: (e) {
        if (mounted) setState(() => _error = '$e');
      },
    );
  }

  @override
  void dispose() {
    _backdropId.dispose();
    _grid.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final albums = _albums;
    final portrait = _portrait(context);
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          SoftBackdrop.tracking(_backdropId, dim: 0.7),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PageHeader(overline: 'LIBRARY', title: 'Albums', subtitle: albums == null ? null : plural(albums.length, 'album')),
                Expanded(
                  child: _error != null
                      ? StatusView.message('Couldn\'t load albums.\n$_error')
                      : albums == null
                      ? const StatusView.loading()
                      : albums.isEmpty
                      ? const StatusView.message('No albums yet.', icon: Icons.photo_album_outlined)
                      : TvGrid(
                          focusNode: _grid,
                          itemCount: albums.length,
                          columns: portrait ? 3 : 4,
                          aspect: 4 / 3,
                          extraHeight: 58,
                          gap: 26,
                          onIndexChanged: (i) => _backdropId.value = albums[i].coverId,
                          onSelect: (i) => Navigator.of(context).push(fadeRoute(AssetGridScreen.album(albums[i]))),
                          itemBuilder: (_, i, f) => AlbumTile(album: albums[i], focused: f),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// People
// ---------------------------------------------------------------------------

class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final _grid = FocusNode(debugLabel: 'people-grid');
  List<Person>? _people;
  String? _error;

  @override
  void initState() {
    super.initState();
    AppState.I.api.people().then(
      (p) {
        if (!mounted) return;
        setState(() => _people = p);
        WidgetsBinding.instance.addPostFrameCallback((_) => _grid.requestFocus());
      },
      onError: (e) {
        if (mounted) setState(() => _error = '$e');
      },
    );
  }

  @override
  void dispose() {
    _grid.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const SoftBackdrop(assetId: null),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PageHeader(
                  overline: 'LIBRARY',
                  title: 'People',
                  subtitle: people == null ? null : plural(people.length, 'person', 'people'),
                ),
                Expanded(
                  child: _error != null
                      ? StatusView.message('Couldn\'t load people.\n$_error')
                      : people == null
                      ? const StatusView.loading()
                      : people.isEmpty
                      ? const StatusView.message(
                          'No named people yet.\nName faces in Immich to see them here.',
                          icon: Icons.person_outline_rounded,
                        )
                      : TvGrid(
                          focusNode: _grid,
                          itemCount: people.length,
                          columns: _portrait(context) ? 4 : 7,
                          aspect: 1,
                          extraHeight: 44,
                          gap: 28,
                          onSelect: (i) => Navigator.of(context).push(fadeRoute(AssetGridScreen.person(people[i]))),
                          itemBuilder: (_, i, f) => PersonTile(person: people[i], focused: f),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
