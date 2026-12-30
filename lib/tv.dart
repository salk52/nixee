import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets.dart';

// TV-style navigation primitives.
//
// Each navigable section (a row, a grid, a bar of buttons) owns ONE FocusNode
// and keeps its own "selected index". Left/Right/OK are handled inside the
// section; Up/Down bubble to [TvSections], which moves between sections and
// remembers where you were in each one. This is deterministic on a D-pad,
// unlike geometric focus traversal through lazy lists.

typedef TvItemBuilder = Widget Function(BuildContext context, int index, bool focused);

// Keep the scroll view mounted and notify only tiles whose highlight changed.
class _Highlight extends InheritedModel<int> {
  const _Highlight(this.index, {required super.child});
  final int? index;

  static Widget track(ValueNotifier<int?> index, Widget child) => ValueListenableBuilder<int?>(
    valueListenable: index,
    builder: (_, value, child) => _Highlight(value, child: child!),
    child: child,
  );

  static Widget tile(int i, TvItemBuilder buildTile) => Builder(
    builder: (context) {
      final selected = InheritedModel.inheritFrom<_Highlight>(context, aspect: i)?.index;
      return buildTile(context, i, selected == i);
    },
  );

  @override
  bool updateShouldNotify(_Highlight oldWidget) => index != oldWidget.index;

  @override
  bool updateShouldNotifyDependent(_Highlight oldWidget, Set<int> dependencies) =>
      dependencies.contains(index) || dependencies.contains(oldWidget.index);
}

/// Vertical stack of sections; Up/Down moves focus between them.
class TvSections extends StatelessWidget {
  const TvSections({super.key, required this.nodes, required this.child});

  /// Focus nodes of the sections, top to bottom. Nodes that are not attached
  /// (section not shown yet) are skipped.
  final List<FocusNode> nodes;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) {
        if (!Keys.isPress(e)) return KeyEventResult.ignored;
        final up = e.logicalKey == LogicalKeyboardKey.arrowUp;
        final down = e.logicalKey == LogicalKeyboardKey.arrowDown;
        if (!up && !down) return KeyEventResult.ignored;
        final current = nodes.indexWhere((n) => n.hasFocus);
        if (current < 0) {
          final first = nodes.where((n) => n.context != null).firstOrNull;
          first?.requestFocus();
          return KeyEventResult.handled;
        }
        var i = current;
        while (true) {
          i += up ? -1 : 1;
          if (i < 0 || i >= nodes.length) return KeyEventResult.handled;
          final n = nodes[i];
          if (n.context != null && n.canRequestFocus) {
            n.requestFocus();
            return KeyEventResult.handled;
          }
        }
      },
      child: child,
    );
  }
}

/// Scrolls the nearest Scrollable so this section is visible when it gains focus.
class TvAnchor extends StatefulWidget {
  const TvAnchor({super.key, required this.node, required this.child, this.alignment = 0.12});
  final FocusNode node;
  final Widget child;
  final double alignment;

  @override
  State<TvAnchor> createState() => _TvAnchorState();
}

class _TvAnchorState extends State<TvAnchor> {
  @override
  void initState() {
    super.initState();
    widget.node.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(TvAnchor old) {
    super.didUpdateWidget(old);
    if (old.node != widget.node) {
      old.node.removeListener(_onFocus);
      widget.node.addListener(_onFocus);
    }
  }

  @override
  void dispose() {
    widget.node.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    if (!widget.node.hasFocus || !mounted) return;
    Scrollable.ensureVisible(context, alignment: widget.alignment, duration: kMed, curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Horizontal row of tiles; the selection stays anchored near the left edge.
class TvRow extends StatefulWidget {
  const TvRow({
    super.key,
    required this.focusNode,
    required this.itemCount,
    required this.itemWidth,
    required this.itemHeight,
    required this.itemBuilder,
    this.onSelect,
    this.onIndexChanged,
    this.gap = 22,
    this.padding = 48,
    this.anchorSlot = 0,
    this.onNearEnd,
  });

  final FocusNode focusNode;
  final int itemCount;
  final double itemWidth;
  final double itemHeight;
  final TvItemBuilder itemBuilder;
  final ValueChanged<int>? onSelect;
  final ValueChanged<int>? onIndexChanged;
  final VoidCallback? onNearEnd;
  final double gap;
  final double padding;
  final int anchorSlot;

  @override
  State<TvRow> createState() => _TvRowState();
}

class _TvRowState extends State<TvRow> {
  static const _vpad = 16.0;
  final _highlight = ValueNotifier<int?>(null);
  int _index = 0;
  final _ctrl = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocus);
    _highlight.value = widget.focusNode.hasFocus ? _index : null;
  }

  @override
  void didUpdateWidget(TvRow old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_onFocus);
      widget.focusNode.addListener(_onFocus);
    }
    if (_index >= widget.itemCount) _index = (widget.itemCount - 1).clamp(0, 1 << 30);
    _highlight.value = widget.focusNode.hasFocus ? _index : null;
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocus);
    _highlight.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (!mounted) return;
    _highlight.value = widget.focusNode.hasFocus ? _index : null;
    if (widget.focusNode.hasFocus) widget.onIndexChanged?.call(_index);
  }

  void _go(int i) {
    _index = i;
    _highlight.value = widget.focusNode.hasFocus ? i : null;
    widget.onIndexChanged?.call(i);
    if (i >= widget.itemCount - 6) widget.onNearEnd?.call();
    if (!_ctrl.hasClients) return;
    final extent = widget.itemWidth + widget.gap;
    final target = ((i - widget.anchorSlot) * extent).clamp(0.0, _ctrl.position.maxScrollExtent);
    _ctrl.animateTo(target, duration: kMed, curve: Curves.easeOutCubic);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    if (Keys.isSelect(k)) {
      if (e is KeyDownEvent && widget.itemCount > 0) widget.onSelect?.call(_index);
      return KeyEventResult.handled;
    }
    if (!Keys.isPress(e)) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowLeft) {
      if (_index > 0) _go(_index - 1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight) {
      if (_index < widget.itemCount - 1) _go(_index + 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: _onKey,
      child: _Highlight.track(
        _highlight,
        SizedBox(
          height: widget.itemHeight + _vpad * 2,
          child: ListView.builder(
            controller: _ctrl,
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: widget.padding, vertical: _vpad),
            itemExtent: widget.itemWidth + widget.gap,
            itemCount: widget.itemCount,
            itemBuilder: (c, i) => Padding(
              padding: EdgeInsets.only(right: widget.gap),
              child: _Highlight.tile(i, widget.itemBuilder),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fixed-column grid; Up from the top row bubbles out (to a header).
class TvGrid extends StatefulWidget {
  const TvGrid({
    super.key,
    required this.focusNode,
    required this.itemCount,
    required this.columns,
    required this.aspect,
    required this.itemBuilder,
    this.extraHeight = 0,
    this.gap = 18,
    this.padding = const EdgeInsets.fromLTRB(48, 12, 48, 48),
    this.onSelect,
    this.onNearEnd,
    this.onIndexChanged,
  });

  final FocusNode focusNode;
  final int itemCount;
  final int columns;
  final double aspect; // tile width / height
  final double extraHeight; // e.g. label under the tile
  final TvItemBuilder itemBuilder;
  final double gap;
  final EdgeInsets padding;
  final ValueChanged<int>? onSelect;
  final VoidCallback? onNearEnd;
  final ValueChanged<int>? onIndexChanged;

  @override
  State<TvGrid> createState() => TvGridState();
}

class TvGridState extends State<TvGrid> {
  final _highlight = ValueNotifier<int?>(null);
  int _index = 0;
  int get index => _index;
  final _ctrl = ScrollController();
  double _cellH = 100;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocus);
    _highlight.value = widget.focusNode.hasFocus ? _index : null;
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocus);
    _highlight.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (!mounted) return;
    _highlight.value = widget.focusNode.hasFocus ? _index : null;
    if (widget.focusNode.hasFocus) widget.onIndexChanged?.call(_index);
  }

  /// Moves the selection (e.g. after returning from the viewer).
  void jumpTo(int i) {
    if (i < 0 || i >= widget.itemCount) return;
    _go(i, animate: false);
  }

  void _go(int i, {bool animate = true}) {
    _index = i;
    _highlight.value = widget.focusNode.hasFocus ? i : null;
    widget.onIndexChanged?.call(i);
    if (i >= widget.itemCount - widget.columns * 4) widget.onNearEnd?.call();
    if (!_ctrl.hasClients) return;
    final row = i ~/ widget.columns;
    final rowTop = widget.padding.top + row * (_cellH + widget.gap);
    final vp = _ctrl.position.viewportDimension;
    final target = (rowTop - (vp - _cellH) * 0.35).clamp(0.0, _ctrl.position.maxScrollExtent);
    if (animate) {
      _ctrl.animateTo(target, duration: kMed, curve: Curves.easeOutCubic);
    } else {
      _ctrl.jumpTo(target);
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    final n = widget.itemCount;
    final cols = widget.columns;
    if (Keys.isSelect(k)) {
      if (e is KeyDownEvent && n > 0) widget.onSelect?.call(_index);
      return KeyEventResult.handled;
    }
    if (!Keys.isPress(e) || n == 0) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowLeft) {
      if (_index % cols > 0) _go(_index - 1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight) {
      if (_index % cols < cols - 1 && _index + 1 < n) _go(_index + 1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      if (_index - cols >= 0) {
        _go(_index - cols);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored; // to the header
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      if (_index + cols < n) {
        _go(_index + cols);
      } else if ((_index ~/ cols + 1) * cols < n) {
        _go(n - 1); // partial last row
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: _onKey,
      child: _Highlight.track(
        _highlight,
        LayoutBuilder(
          builder: (context, box) {
            final cols = widget.columns;
            final cellW = (box.maxWidth - widget.padding.horizontal - widget.gap * (cols - 1)) / cols;
            _cellH = cellW / widget.aspect + widget.extraHeight;
            return GridView.builder(
              controller: _ctrl,
              physics: const NeverScrollableScrollPhysics(),
              padding: widget.padding,
              clipBehavior: Clip.none,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: widget.gap,
                crossAxisSpacing: widget.gap,
                mainAxisExtent: _cellH,
              ),
              itemCount: widget.itemCount,
              itemBuilder: (_, i) => _Highlight.tile(i, widget.itemBuilder),
            );
          },
        ),
      ),
    );
  }
}

class TvAction {
  const TvAction(this.icon, this.label, this.onTap, {this.active = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
}

/// A row of pill buttons with its own selection.
class TvButtonBar extends StatefulWidget {
  const TvButtonBar({super.key, required this.focusNode, required this.actions, this.spacing = 14, this.compact = false, this.onKey});

  final FocusNode focusNode;
  final List<TvAction> actions;
  final double spacing;
  final bool compact;

  /// Extra handler that runs before the bar's own handling.
  final KeyEventResult Function(KeyEvent e)? onKey;

  @override
  State<TvButtonBar> createState() => _TvButtonBarState();
}

class _TvButtonBarState extends State<TvButtonBar> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocus);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final focused = widget.focusNode.hasFocus;
    if (_index >= widget.actions.length) _index = 0;
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: (_, e) {
        final extra = widget.onKey?.call(e);
        if (extra != null && extra != KeyEventResult.ignored) return extra;
        final k = e.logicalKey;
        if (Keys.isSelect(k)) {
          if (e is KeyDownEvent) widget.actions[_index].onTap();
          return KeyEventResult.handled;
        }
        if (!Keys.isPress(e)) return KeyEventResult.ignored;
        if (k == LogicalKeyboardKey.arrowLeft) {
          if (_index > 0) setState(() => _index--);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowRight) {
          if (_index < widget.actions.length - 1) setState(() => _index++);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Wrap(
        spacing: widget.spacing,
        runSpacing: 10,
        children: [
          for (var i = 0; i < widget.actions.length; i++)
            Pill(
              icon: widget.actions[i].icon,
              label: widget.actions[i].label,
              active: widget.actions[i].active,
              compact: widget.compact,
              focused: focused && i == _index,
            ),
        ],
      ),
    );
  }
}
