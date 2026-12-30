import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'app_state.dart';
import 'home.dart';
import 'theme.dart';
import 'widgets.dart';

/// First-run setup: the frame serves a tiny web page; the phone fills it in.
class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key});

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> with SingleTickerProviderStateMixin {
  HttpServer? _server;
  String? _url;
  String? _error;
  String _status = 'Waiting for your phone…';
  bool _done = false;
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))
    ..repeat(reverse: true);

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _pulse.dispose();
    _server?.close(force: true);
    super.dispose();
  }

  Future<String?> _localIp() async {
    final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
    ifaces.sort((a, b) {
      int score(NetworkInterface i) => i.name.startsWith('wlan')
          ? 0
          : i.name.startsWith('eth')
          ? 1
          : 2;
      return score(a).compareTo(score(b));
    });
    for (final i in ifaces) {
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.isLinkLocal) return a.address;
      }
    }
    return null;
  }

  Future<void> _start() async {
    try {
      final ip = await _localIp();
      if (ip == null) {
        setState(() => _error = 'The frame is not connected to a network.');
        return;
      }
      HttpServer server;
      try {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 8765, shared: true);
      } catch (_) {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      _server = server;
      setState(() => _url = 'http://$ip:${server.port}');
      server.listen(_handle);
    } catch (e) {
      setState(() => _error = 'Could not start pairing: $e');
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      if (req.method == 'GET' && (req.uri.path == '/' || req.uri.path.isEmpty)) {
        res.headers.contentType = ContentType.html;
        res.write(_page(AppState.I.creds.value?.server ?? ''));
      } else if (req.method == 'POST' && req.uri.path == '/pair') {
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        if (mounted) setState(() => _status = 'Checking with your Immich server…');
        res.headers.contentType = ContentType.json;
        try {
          final creds = await ImmichApi.pair(
            server: '${body['server'] ?? ''}',
            apiKey: body['apiKey'] as String?,
            email: body['email'] as String?,
            password: body['password'] as String?,
          );
          await AppState.I.saveCreds(creds);
          res.write(jsonEncode({'ok': true, 'name': creds.userName}));
          if (mounted) {
            setState(() {
              _done = true;
              _status = creds.userName.isEmpty ? 'Connected' : 'Connected as ${creds.userName}';
            });
            Timer(const Duration(milliseconds: 1400), () {
              if (!mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                PageRouteBuilder(
                  transitionDuration: kSlow,
                  pageBuilder: (_, _, _) => const HomeScreen(),
                  transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
                ),
                (_) => false,
              );
            });
          }
        } catch (e) {
          final msg = e is SocketException || e is TimeoutException ? 'Could not reach that server from the frame' : '$e';
          res.write(jsonEncode({'ok': false, 'error': msg}));
          if (mounted) setState(() => _status = 'Waiting for your phone…');
        }
      } else {
        res.statusCode = 404;
      }
    } catch (e) {
      res.statusCode = 400;
    } finally {
      await res.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final portrait = size.height > size.width;

    final intro = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Wordmark(size: 28),
        const SizedBox(height: 40),
        const Text('Connect your\nImmich library', style: T.display),
        const SizedBox(height: 18),
        Text(
          'Scan the code with your phone, or open the address below in any browser on the same Wi-Fi.',
          style: T.body.copyWith(color: C.muted, height: 1.4),
        ),
        const SizedBox(height: 32),
        _step('1', 'Scan the code'),
        _step('2', 'Enter your server address and an API key'),
        _step('3', 'Your photos appear here'),
        const SizedBox(height: 28),
        if (_url != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(color: C.surfaceHi, borderRadius: BorderRadius.circular(12)),
            child: Text(_url!, style: T.title.copyWith(fontSize: 24, fontWeight: FontWeight.w500)),
          ),
        const SizedBox(height: 22),
        _statusLine(),
      ],
    );

    final qr = AnimatedSwitcher(
      duration: kMed,
      child: _done
          ? Container(
              key: const ValueKey('done'),
              width: 300,
              height: 300,
              decoration: BoxDecoration(gradient: C.accentGradient, borderRadius: BorderRadius.circular(28)),
              child: const Icon(Icons.check_rounded, size: 140, color: C.bg),
            )
          : Container(
              key: const ValueKey('qr'),
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28)),
              child: _url == null
                  ? const SizedBox(width: 256, height: 256, child: StatusView.loading())
                  : QrImageView(
                      data: _url!,
                      size: 256,
                      padding: EdgeInsets.zero,
                      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: C.bg),
                      dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.circle, color: C.bg),
                    ),
            ),
    );

    return PopScope(
      canPop: false, // Nixee is the home app: nowhere to go back to.
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const _Glow(),
            SafeArea(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: portrait ? 56 : 80, vertical: 48),
                child: _error != null
                    ? StatusView.message(_error!, icon: Icons.wifi_off_rounded)
                    : portrait
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          intro,
                          const SizedBox(height: 56),
                          Center(child: qr),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(child: intro),
                          const SizedBox(width: 64),
                          qr,
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _step(String n, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: const BoxDecoration(shape: BoxShape.circle, color: C.surfaceHi),
          child: Text(n, style: T.label.copyWith(color: C.accent)),
        ),
        const SizedBox(width: 14),
        Text(text, style: T.body),
      ],
    ),
  );

  Widget _statusLine() => Row(
    children: [
      FadeTransition(
        opacity: _done ? const AlwaysStoppedAnimation(1) : Tween(begin: 0.25, end: 1.0).animate(_pulse),
        child: Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(shape: BoxShape.circle, color: _done ? const Color(0xFF5BE49B) : C.accent),
        ),
      ),
      const SizedBox(width: 12),
      Text(_status, style: T.body.copyWith(color: C.muted)),
    ],
  );
}

/// Soft accent glow in the corner, drawn with a radial gradient (cheap).
class _Glow extends StatelessWidget {
  const _Glow();
  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(center: Alignment(-0.9, -1.0), radius: 1.3, colors: [Color(0x332E3A8C), Color(0x00000000)]),
    ),
  );
}

String _page(String server) {
  final esc = const HtmlEscape(HtmlEscapeMode.attribute).convert(server);
  return '''<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Connect Nixee</title>
<style>
:root{--bg:#0a0b10;--card:#151822;--hi:#1f2331;--text:#f3f4f8;--muted:#979db2;--a:#8e9bff;--b:#c79eff;--err:#ff6e8e}
*{box-sizing:border-box}body{margin:0;min-height:100vh;background:radial-gradient(120% 80% at 0% 0%,#1b2150 0%,var(--bg) 55%);color:var(--text);font:16px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;display:flex;justify-content:center;padding:28px 18px}
main{width:100%;max-width:440px}
.brand{display:flex;align-items:center;gap:10px;font-weight:600;font-size:20px;margin-bottom:28px}
.logo{width:28px;height:28px;border-radius:9px;background:linear-gradient(135deg,var(--a),var(--b))}
h1{font-size:28px;line-height:1.15;margin:0 0 8px;letter-spacing:-.02em}
p.sub{color:var(--muted);margin:0 0 24px}
.card{background:var(--card);border-radius:20px;padding:22px}
label{display:block;font-size:13px;font-weight:600;letter-spacing:.04em;text-transform:uppercase;color:var(--muted);margin:16px 0 8px}
label:first-child{margin-top:0}
input{width:100%;padding:14px 16px;border-radius:12px;border:1px solid transparent;background:var(--hi);color:var(--text);font-size:16px;outline:none}
input:focus{border-color:var(--a)}
.tabs{display:flex;background:var(--hi);border-radius:12px;padding:4px;margin:18px 0 4px}
.tabs button{flex:1;border:0;background:none;color:var(--muted);padding:10px;border-radius:9px;font-size:15px;font-weight:600}
.tabs button.on{background:var(--card);color:var(--text)}
.hint{color:var(--muted);font-size:14px;margin-top:10px}
.go{margin-top:22px;width:100%;padding:15px;border:0;border-radius:14px;font-size:17px;font-weight:600;color:#0a0b10;background:linear-gradient(135deg,var(--a),var(--b))}
.go:disabled{opacity:.6}
.msg{margin-top:14px;min-height:22px;font-weight:500}
.msg.err{color:var(--err)}.msg.ok{color:#5be49b}
.hidden{display:none}
</style></head><body><main>
<div class="brand"><div class="logo"></div>Nixee</div>
<h1>Connect your frame</h1>
<p class="sub">Your details go straight to the frame on your Wi-Fi.</p>
<form class="card" id="f">
<label for="server">Immich server</label>
<input id="server" inputmode="url" autocomplete="url" placeholder="http://192.168.1.10:2283" value="$esc" required>
<div class="tabs"><button type="button" id="tk" class="on">API key</button><button type="button" id="tp">Email &amp; password</button></div>
<div id="pk">
<label for="key">API key</label>
<input id="key" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="Paste your key">
<div class="hint">In Immich: Account settings → API keys → New API key.</div>
</div>
<div id="pp" class="hidden">
<label for="email">Email</label><input id="email" type="email" autocomplete="username">
<label for="pw">Password</label><input id="pw" type="password" autocomplete="current-password">
</div>
<button class="go" id="go">Connect</button>
<div class="msg" id="m"></div>
</form>
<script>
let mode='key';const \$=id=>document.getElementById(id);
\$('tk').onclick=()=>{mode='key';\$('tk').className='on';\$('tp').className='';\$('pk').classList.remove('hidden');\$('pp').classList.add('hidden')};
\$('tp').onclick=()=>{mode='pw';\$('tp').className='on';\$('tk').className='';\$('pp').classList.remove('hidden');\$('pk').classList.add('hidden')};
\$('f').onsubmit=async e=>{e.preventDefault();const m=\$('m');m.className='msg';m.textContent='Connecting…';\$('go').disabled=true;
const body={server:\$('server').value};if(mode==='key')body.apiKey=\$('key').value.trim();else{body.email=\$('email').value;body.password=\$('pw').value}
try{const r=await fetch('/pair',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});const j=await r.json();
if(j.ok){m.className='msg ok';m.textContent='Connected'+(j.name?' as '+j.name:'')+'. You can put your phone away.'}else{m.className='msg err';m.textContent=j.error||'Something went wrong';\$('go').disabled=false}}
catch(err){m.className='msg err';m.textContent='Lost connection to the frame';\$('go').disabled=false}};
</script></main></body></html>''';
}
