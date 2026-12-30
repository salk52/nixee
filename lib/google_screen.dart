import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'browse.dart';
import 'google.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Stage { setup, idle, picking }

/// Settings → Google Photos.
///
/// Setup: the frame listens on port [setupPort]; the PC script
/// (tools/connect-google.ps1) signs in to Google in the PC's browser and
/// sends the account here. After that: QR code → pick on phone → download.
class GooglePhotosScreen extends StatefulWidget {
  const GooglePhotosScreen({super.key});

  static const setupPort = 8766;

  @override
  State<GooglePhotosScreen> createState() => _GooglePhotosScreenState();
}

class _GooglePhotosScreenState extends State<GooglePhotosScreen> {
  final _focus = FocusNode(debugLabel: 'google');
  GooglePhotos get g => GooglePhotos.I;

  _Stage _stage = GooglePhotos.I.connected ? _Stage.idle : _Stage.setup;
  int _index = 0;
  bool _confirm = false; // second OK for destructive rows
  String? _ip;
  HttpServer? _server;
  String? _setupError;
  double? _sizeMb;

  // picking
  PickerSession? _session;
  Timer? _poll;
  DateTime? _pollUntil;

  @override
  void initState() {
    super.initState();
    g.revision.addListener(_refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    if (_stage == _Stage.setup) _startSetupServer();
    _updateSize();
  }

  @override
  void dispose() {
    g.revision.removeListener(_refresh);
    _poll?.cancel();
    _server?.close(force: true);
    final s = _session;
    if (s != null) g.deleteSession(s.id);
    _focus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {});
    if (g.importing.value == null) _updateSize();
  }

  Future<void> _updateSize() async {
    final mb = await g.sizeMb();
    if (mounted) setState(() => _sizeMb = mb);
  }

  // ---------- setup (account arrives from the PC script) ----------

  Future<void> _startSetupServer() async {
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final i in ifaces) {
        for (final a in i.addresses) {
          if (!a.isLoopback && !a.isLinkLocal) _ip ??= a.address;
        }
      }
      _server = await HttpServer.bind(InternetAddress.anyIPv4, GooglePhotosScreen.setupPort, shared: true);
      _server!.listen(_handleSetup);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _setupError = 'Couldn\'t open the setup port: $e');
    }
  }

  Future<void> _handleSetup(HttpRequest req) async {
    final res = req.response..headers.contentType = ContentType.json;
    try {
      if (req.method == 'GET' && req.uri.path == '/google') {
        res.write(jsonEncode({'lumen': true, 'connected': g.connected}));
      } else if (req.method == 'POST' && req.uri.path == '/google') {
        final j = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        try {
          await g.connect(clientId: '${j['clientId']}', clientSecret: '${j['clientSecret']}', refreshToken: '${j['refreshToken']}');
          res.write(jsonEncode({'ok': true}));
          if (mounted) {
            setState(() {
              _stage = _Stage.idle;
              _index = 0;
            });
            showToast(context, Icons.check_rounded, 'Google Photos connected');
          }
          // Close the setup port only after this reply has been sent.
          final server = _server;
          _server = null;
          Timer(const Duration(seconds: 2), () => server?.close(force: true));
        } catch (e) {
          res.write(jsonEncode({'ok': false, 'error': '$e'}));
        }
      } else {
        res.statusCode = 404;
      }
    } catch (_) {
      res.statusCode = 400;
    } finally {
      await res.close();
    }
  }

  // ---------- picking ----------

  Future<void> _startPicking() async {
    try {
      final s = await g.createSession();
      if (!mounted) {
        g.deleteSession(s.id);
        return;
      }
      setState(() {
        _session = s;
        _stage = _Stage.picking;
        _pollUntil = DateTime.now().add(s.timeout);
      });
      _schedulePoll(s.pollEvery);
    } catch (e) {
      if (mounted) showToast(context, Icons.error_outline_rounded, _short(e));
    }
  }

  void _schedulePoll(Duration every) {
    _poll?.cancel();
    _poll = Timer(every, _pollOnce);
  }

  Future<void> _pollOnce() async {
    final s = _session;
    if (s == null || !mounted) return;
    if (DateTime.now().isAfter(_pollUntil!)) {
      _cancelPicking();
      showToast(context, Icons.timer_off_outlined, 'Picking timed out');
      return;
    }
    try {
      final now = await g.getSession(s.id);
      if (!mounted || _session?.id != s.id) return;
      if (now.done) {
        // Hand off to the background download; the menu is usable right away.
        _poll?.cancel();
        _session = null; // the importer deletes the session when it's done
        g.importInBackground(s.id);
        setState(() {
          _stage = _Stage.idle;
          _index = 0;
        });
        showToast(context, Icons.downloading_rounded, 'Downloading your picks in the background');
      } else {
        _schedulePoll(now.pollEvery);
      }
    } catch (_) {
      _schedulePoll(const Duration(seconds: 10)); // network hiccup: keep waiting
    }
  }

  void _cancelPicking() {
    _poll?.cancel();
    final s = _session;
    _session = null;
    if (s != null) g.deleteSession(s.id);
    setState(() => _stage = _Stage.idle);
  }

  String _short(Object e) => e is ApiException ? e.message : 'Couldn\'t reach Google Photos';

  // ---------- menu ----------

  List<({IconData icon, String label, String? sub, VoidCallback onTap, bool danger})> _rows() {
    final n = g.items.length;
    return [
      (
        icon: Icons.add_photo_alternate_outlined,
        label: 'Add photos from Google Photos',
        sub: 'Pick them on your phone',
        onTap: _startPicking,
        danger: false,
      ),
      if (n > 0)
        (
          icon: Icons.grid_view_rounded,
          label: 'Show photos on the frame',
          sub: plural(n, 'photo'),
          onTap: () => Navigator.of(context).push(fadeRoute(AssetGridScreen.google())),
          danger: false,
        ),
      if (n > 0)
        (
          icon: Icons.delete_sweep_outlined,
          label: _confirm && _index == 2 ? 'Press OK again to remove all' : 'Remove all from frame',
          sub: 'Google Photos is not changed',
          onTap: () async {
            if (!_confirm) {
              setState(() => _confirm = true);
              return;
            }
            await g.removeAll();
            if (!mounted) return;
            setState(() {
              _confirm = false;
              _index = 0;
            });
            _updateSize();
            showToast(context, Icons.check_rounded, 'Removed all Google photos from the frame');
          },
          danger: true,
        ),
      (
        icon: Icons.link_off_rounded,
        label: _confirm && _index == (n > 0 ? 3 : 1) ? 'Press OK again to disconnect' : 'Disconnect Google account',
        sub: 'Photos already on the frame stay',
        onTap: () async {
          if (!_confirm) {
            setState(() => _confirm = true);
            return;
          }
          await g.disconnect();
          if (!mounted) return;
          setState(() {
            _confirm = false;
            _stage = _Stage.setup;
          });
          _startSetupServer();
        },
        danger: true,
      ),
    ];
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    if (_stage != _Stage.idle) return KeyEventResult.ignored;
    final rows = _rows();
    if (Keys.isSelect(k)) {
      if (e is KeyDownEvent) rows[_index].onTap();
      return KeyEventResult.handled;
    }
    if (!Keys.isPress(e)) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowUp && _index > 0) {
      setState(() {
        _index--;
        _confirm = false;
      });
    } else if (k == LogicalKeyboardKey.arrowDown && _index < rows.length - 1) {
      setState(() {
        _index++;
        _confirm = false;
      });
    }
    return KeyEventResult.handled;
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _stage != _Stage.picking,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _stage == _Stage.picking) _cancelPicking();
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const SoftBackdrop(assetId: null),
            SafeArea(
              child: Focus(
                focusNode: _focus,
                onKeyEvent: _onKey,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 820),
                    child: SingleChildScrollView(
                      physics: const NeverScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(48, 40, 48, 60),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text('GOOGLE PHOTOS', style: T.overline),
                          const SizedBox(height: 8),
                          const Text('Google Photos', style: T.display),
                          const SizedBox(height: 24),
                          ...switch (_stage) {
                            _Stage.setup => _setup(),
                            _Stage.idle => _idle(),
                            _Stage.picking => _picking(),
                          },
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _setup() => [
    Text(
      'Not connected yet. Run the Nixee setup on your computer; it signs in to Google in your browser and sends the connection to this frame.',
      style: T.body.copyWith(color: C.muted, height: 1.4),
    ),
    const SizedBox(height: 24),
    _card(
      Row(
        children: [
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: C.accent)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              _setupError ?? (_ip == null ? 'Starting…' : 'Waiting for setup at $_ip:${GooglePhotosScreen.setupPort}'),
              style: T.body,
            ),
          ),
        ],
      ),
    ),
  ];

  List<Widget> _idle() {
    final rows = _rows();
    final n = g.items.length;
    return [
      Text(
        n == 0
            ? 'Connected. Pick photos on your phone and the frame keeps a copy to show.'
            : '${plural(n, 'photo')} on the frame${_sizeMb == null ? '' : '  ·  ${_sizeMb!.toStringAsFixed(0)} MB'}',
        style: T.body.copyWith(color: C.muted),
      ),
      const SizedBox(height: 22),
      _backgroundStatus(),
      for (var i = 0; i < rows.length; i++)
        _row(rows[i].icon, rows[i].label, rows[i].sub, i == _index, rows[i].danger && _confirm && i == _index),
      const SizedBox(height: 18),
      Text('To show them in the slideshow: Settings → Photos from → Google Photos.', style: T.caption),
    ];
  }

  List<Widget> _picking() => [
    Text('Scan with your phone, choose photos in Google Photos, then tap Done.', style: T.body.copyWith(color: C.muted, height: 1.4)),
    const SizedBox(height: 28),
    Center(
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28)),
        child: QrImageView(
          data: _session?.uri ?? '',
          size: 300,
          padding: EdgeInsets.zero,
          eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: C.bg),
          dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: C.bg),
        ),
      ),
    ),
    const SizedBox(height: 24),
    Center(child: Text('Waiting for your picks…     Back  cancel', style: T.caption)),
  ];

  /// Live status of the background download (shown above the menu).
  Widget _backgroundStatus() => ValueListenableBuilder<(int, int)?>(
    valueListenable: g.importing,
    builder: (_, p, _) {
      if (p == null) return const SizedBox.shrink();
      final (done, total) = p;
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                total == 0 ? 'Getting your picks…' : 'Downloading in the background: ${done.clamp(0, total)} of $total',
                style: T.body.copyWith(fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: total == 0 ? null : done / total,
                  minHeight: 6,
                  backgroundColor: const Color(0x26FFFFFF),
                  color: C.accent,
                ),
              ),
              const SizedBox(height: 10),
              Text('You can leave this screen; photos appear as they arrive.', style: T.caption),
            ],
          ),
        ),
      );
    },
  );

  Widget _card(Widget child) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
    decoration: BoxDecoration(color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(16)),
    child: child,
  );

  Widget _row(IconData icon, String label, String? sub, bool focused, bool danger) {
    final bg = danger ? const Color(0xFFE5484D) : (focused ? Colors.white : const Color(0x14FFFFFF));
    final fg = danger ? Colors.white : (focused ? C.bg : C.text);
    final sfg = danger ? const Color(0xE6FFFFFF) : (focused ? const Color(0xFF3A3F52) : C.muted);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: AnimatedScale(
        scale: focused ? 1.02 : 1,
        duration: kFast,
        child: AnimatedContainer(
          duration: kFast,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
          child: Row(
            children: [
              Icon(icon, color: focused || danger ? fg : C.muted, size: 24),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: T.body.copyWith(color: fg, fontWeight: FontWeight.w500),
                    ),
                    if (sub != null) Text(sub, style: T.caption.copyWith(color: sfg)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
