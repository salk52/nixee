import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'app_state.dart';
import 'google.dart';
import 'theme.dart';
import 'widgets.dart';

/// An extra, screen-specific entry (e.g. "Pause slideshow").
class PanelAction {
  const PanelAction(this.icon, this.label, this.onTap, {this.subtitle});
  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
}

class _Item {
  _Item(this.icon, this.label, this.onTap, {this.subtitle, this.danger = false, this.active = false});
  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final bool danger;
  final bool active;
}

/// Photo options driven by the remote: ▲ ▼ choose, OK select, Back close.
///
/// Shows the photo's details on top, then actions: favorite, add to album,
/// hide from the frame (archive), delete (Immich trash, confirmed).
class PhotoActionsPanel extends StatefulWidget {
  const PhotoActionsPanel({
    super.key,
    required this.asset,
    required this.onClose,
    required this.onRemoved,
    this.onChanged,
    this.leading = const [],
    this.trailing = const [],
  });

  final Asset asset;
  final VoidCallback onClose;

  /// The asset was trashed or archived: the host should drop it and move on.
  final ValueChanged<Asset> onRemoved;
  final VoidCallback? onChanged;
  final List<PanelAction> leading;
  final List<PanelAction> trailing;

  @override
  State<PhotoActionsPanel> createState() => PhotoActionsPanelState();
}

class PhotoActionsPanelState extends State<PhotoActionsPanel> {
  final _focus = FocusNode(debugLabel: 'photo-actions');
  final _keys = <int, GlobalKey>{};
  int _index = 0;
  bool _confirmDelete = false;
  bool _busy = false;
  Timer? _autoClose;

  // Album picker
  bool _pickingAlbum = false;
  List<Album>? _albums;
  String? _albumError;
  int _albumIndex = 0;

  Asset get asset => widget.asset;
  ImmichApi get api => AppState.I.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    _armAutoClose();
  }

  @override
  void dispose() {
    _autoClose?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _armAutoClose() {
    _autoClose?.cancel();
    _autoClose = Timer(const Duration(seconds: 40), () {
      if (mounted && !_busy) widget.onClose();
    });
  }

  List<_Item> _items() => asset.isGoogle ? _googleItems() : _immichItems();

  /// Google Photos access is read-only: the only change is to the frame's copy.
  List<_Item> _googleItems() => [
    for (final a in widget.leading) _Item(a.icon, a.label, a.onTap, subtitle: a.subtitle),
    _Item(
      Icons.delete_outline_rounded,
      _confirmDelete ? 'Press OK again to remove' : 'Remove from frame',
      () {
        if (!_confirmDelete) {
          setState(() => _confirmDelete = true);
          return;
        }
        _remove(() => GooglePhotos.I.remove(asset.id), 'Removed from the frame', Icons.delete_outline_rounded);
      },
      subtitle: 'Deletes the frame\'s copy. Google Photos is not changed.',
      danger: true,
    ),
    for (final a in widget.trailing) _Item(a.icon, a.label, a.onTap, subtitle: a.subtitle),
  ];

  List<_Item> _immichItems() => [
    for (final a in widget.leading) _Item(a.icon, a.label, a.onTap, subtitle: a.subtitle),
    _Item(
      asset.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      asset.isFavorite ? 'Remove from favorites' : 'Add to favorites',
      _toggleFavorite,
      active: asset.isFavorite,
    ),
    _Item(Icons.photo_album_outlined, 'Add to album…', _openAlbums),
    _Item(Icons.visibility_off_outlined, 'Hide from frame', _archive, subtitle: 'Moves it to the Immich archive'),
    _Item(
      Icons.delete_outline_rounded,
      _confirmDelete ? 'Press OK again to delete' : 'Delete',
      _delete,
      subtitle: 'Moves it to the Immich trash',
      danger: true,
    ),
    for (final a in widget.trailing) _Item(a.icon, a.label, a.onTap, subtitle: a.subtitle),
  ];

  // ---------- actions ----------

  Future<void> _toggleFavorite() async {
    final v = !asset.isFavorite;
    setState(() => asset.isFavorite = v);
    widget.onChanged?.call();
    try {
      await api.setFavorite(asset.id, v);
      if (mounted) {
        showToast(
          context,
          v ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          v ? 'Added to favorites' : 'Removed from favorites',
          iconColor: v ? C.heart : C.text,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => asset.isFavorite = !v);
      widget.onChanged?.call();
      showToast(context, Icons.error_outline_rounded, 'Couldn\'t update favorite');
    }
  }

  Future<void> _remove(Future<void> Function() call, String done, IconData icon) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await call();
      if (!mounted) return;
      showToast(context, icon, done);
      widget.onRemoved(asset);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      final msg = e.status == 403 ? 'The frame\'s API key isn\'t allowed to do that' : '$e';
      showToast(context, Icons.error_outline_rounded, msg);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, Icons.cloud_off_rounded, 'Couldn\'t reach your Immich server');
    }
  }

  void _archive() => _remove(() => api.archive(asset.id), 'Hidden from the frame', Icons.visibility_off_outlined);

  void _delete() {
    if (!_confirmDelete) {
      setState(() => _confirmDelete = true);
      return;
    }
    _remove(() => api.trash(asset.id), 'Moved to the Immich trash', Icons.delete_outline_rounded);
  }

  void _openAlbums() {
    setState(() {
      _pickingAlbum = true;
      _albumIndex = 0;
      _albumError = null;
    });
    if (_albums != null) return;
    api
        .albums(includeEmpty: true)
        .then(
          (a) {
            if (mounted) setState(() => _albums = a);
          },
          onError: (e) {
            if (mounted) setState(() => _albumError = '$e');
          },
        );
  }

  Future<void> _addTo(Album album) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final added = await api.addToAlbum(album.id, asset.id);
      if (!mounted) return;
      showToast(
        context,
        added ? Icons.check_rounded : Icons.info_outline_rounded,
        added ? 'Added to ${album.name}' : 'Already in ${album.name}',
      );
      setState(() {
        _busy = false;
        _pickingAlbum = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, Icons.error_outline_rounded, e is ApiException ? '$e' : 'Couldn\'t add to album');
    }
  }

  // ---------- keys ----------

  /// Called by the host screen's back handler (the remote's Back button):
  /// album list → menu → closed. Never leaves the screen.
  void handleBack() {
    _armAutoClose();
    _back();
  }

  void _back() {
    if (_pickingAlbum) {
      setState(() => _pickingAlbum = false);
    } else if (_confirmDelete) {
      setState(() => _confirmDelete = false);
    } else {
      widget.onClose();
    }
  }

  void _scrollTo(int i) {
    final ctx = _keys[i]?.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.5, duration: kMed, curve: Curves.easeOutCubic);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    _armAutoClose();
    final k = e.logicalKey;
    // Back is NOT handled here: Android also sends it as a "go back" to the
    // screen, and closing the menu on the key would let that second signal
    // exit the slideshow. The host's PopScope calls handleBack() instead.
    if (k == LogicalKeyboardKey.goBack) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.escape) {
      if (e is KeyDownEvent) _back();
      return KeyEventResult.handled;
    }
    if (k == Keys.play || k == Keys.menu) {
      if (e is KeyDownEvent) widget.onClose();
      return KeyEventResult.handled;
    }
    if (_busy) return KeyEventResult.handled;

    if (_pickingAlbum) {
      final albums = _albums ?? const <Album>[];
      if (Keys.isSelect(k)) {
        if (e is KeyDownEvent && albums.isNotEmpty) _addTo(albums[_albumIndex]);
      } else if (Keys.isPress(e) && k == LogicalKeyboardKey.arrowUp && _albumIndex > 0) {
        setState(() => _albumIndex--);
        _scrollTo(1000 + _albumIndex);
      } else if (Keys.isPress(e) && k == LogicalKeyboardKey.arrowDown && _albumIndex < albums.length - 1) {
        setState(() => _albumIndex++);
        _scrollTo(1000 + _albumIndex);
      }
      return KeyEventResult.handled;
    }

    final items = _items();
    if (Keys.isSelect(k)) {
      if (e is KeyDownEvent) items[_index].onTap();
    } else if (Keys.isPress(e) && k == LogicalKeyboardKey.arrowUp && _index > 0) {
      setState(() {
        _index--;
        _confirmDelete = false;
      });
      _scrollTo(_index);
    } else if (Keys.isPress(e) && k == LogicalKeyboardKey.arrowDown && _index < items.length - 1) {
      setState(() {
        _index++;
        _confirmDelete = false;
      });
      _scrollTo(_index);
    }
    // Left/Right are swallowed so the photo underneath doesn't change.
    return KeyEventResult.handled;
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final portrait = size.height > size.width;
    final panel = Container(
      width: portrait ? size.width : 440,
      constraints: BoxConstraints(maxHeight: portrait ? size.height * 0.62 : size.height),
      decoration: BoxDecoration(
        color: const Color(0xF5151822),
        borderRadius: portrait ? const BorderRadius.vertical(top: Radius.circular(28)) : null,
      ),
      child: Focus(
        focusNode: _focus,
        onKeyEvent: _onKey,
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(32, 30, 32, 34),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: _pickingAlbum ? _albumList() : [_details(), const SizedBox(height: 22), ..._actionList()],
          ),
        ),
      ),
    );
    return Align(alignment: portrait ? Alignment.bottomCenter : Alignment.centerRight, child: panel);
  }

  Widget _details() {
    final e = asset.exif;
    final when = asset.takenAt;
    final camera = [e['make'], e['model']].whereType<String>().join(' ').trim();
    final people = asset.peopleNames;
    final sub = [if (when != null) fmtTime(when), if (asset.place.isNotEmpty) asset.place].join('   ·   ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(asset.isGoogle ? 'FROM GOOGLE PHOTOS' : 'PHOTO', style: T.overline),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: Text(when != null ? fmtDate(when, weekday: true) : asset.fileName, style: T.title.copyWith(fontSize: 26))),
            if (asset.isFavorite) const Icon(Icons.favorite_rounded, color: C.heart, size: 24),
          ],
        ),
        if (sub.isNotEmpty) ...[const SizedBox(height: 4), Text(sub, style: T.body.copyWith(color: C.muted))],
        if (camera.isNotEmpty) ...[const SizedBox(height: 2), Text(camera, style: T.caption)],
        if (people.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in people)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: C.surfaceHi, borderRadius: BorderRadius.circular(20)),
                  child: Text(p, style: T.caption.copyWith(color: C.text)),
                ),
            ],
          ),
        ],
      ],
    );
  }

  List<Widget> _actionList() {
    final items = _items();
    return [
      for (var i = 0; i < items.length; i++)
        KeyedSubtree(
          key: _keys.putIfAbsent(i, GlobalKey.new),
          child: _row(
            icon: items[i].icon,
            label: items[i].label,
            subtitle: items[i].subtitle,
            focused: i == _index,
            danger: items[i].danger && (i == _index && _confirmDelete),
            iconColor: items[i].active ? C.heart : null,
            busy: _busy && i == _index,
          ),
        ),
    ];
  }

  List<Widget> _albumList() {
    final albums = _albums;
    return [
      const Text('ADD TO ALBUM', style: T.overline),
      const SizedBox(height: 6),
      Text('▲ ▼ choose     OK add     Back cancel', style: T.caption),
      const SizedBox(height: 18),
      if (_albumError != null)
        Text('Couldn\'t load albums.\n$_albumError', style: T.body.copyWith(color: C.muted))
      else if (albums == null)
        const Padding(padding: EdgeInsets.all(30), child: StatusView.loading())
      else if (albums.isEmpty)
        Text('You have no albums yet.', style: T.body.copyWith(color: C.muted))
      else
        for (var i = 0; i < albums.length; i++)
          KeyedSubtree(
            key: _keys.putIfAbsent(1000 + i, GlobalKey.new),
            child: _row(
              icon: albums[i].shared ? Icons.people_outline_rounded : Icons.photo_album_outlined,
              label: albums[i].name,
              subtitle: plural(albums[i].count, 'item'),
              focused: i == _albumIndex,
              busy: _busy && i == _albumIndex,
            ),
          ),
    ];
  }

  Widget _row({
    required IconData icon,
    required String label,
    String? subtitle,
    required bool focused,
    bool danger = false,
    Color? iconColor,
    bool busy = false,
  }) {
    final bg = danger ? const Color(0xFFE5484D) : (focused ? Colors.white : Colors.transparent);
    final fg = danger ? Colors.white : (focused ? C.bg : C.text);
    final sub = danger ? const Color(0xE6FFFFFF) : (focused ? const Color(0xFF3A3F52) : C.muted);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: AnimatedContainer(
        duration: kFast,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            busy
                ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: fg))
                : Icon(icon, color: iconColor ?? (focused || danger ? fg : C.muted), size: 22),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: T.body.copyWith(color: fg, fontWeight: FontWeight.w500),
                  ),
                  if (subtitle != null && (focused || danger)) Text(subtitle, style: T.caption.copyWith(color: sub)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
