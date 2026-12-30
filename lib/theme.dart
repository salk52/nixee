import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Design tokens.
class C {
  static const bg = Color(0xFF0A0B10);
  static const surface = Color(0xFF151822);
  static const surfaceHi = Color(0xFF1F2331);
  static const line = Color(0x1FFFFFFF);
  static const text = Color(0xFFF3F4F8);
  static const muted = Color(0xFF979DB2);
  static const faint = Color(0xFF5E6479);
  static const accent = Color(0xFF8E9BFF);
  static const accent2 = Color(0xFFC79EFF);
  static const heart = Color(0xFFFF6E8E);

  static const accentGradient = LinearGradient(colors: [accent, accent2], begin: Alignment.topLeft, end: Alignment.bottomRight);
}

const kFont = 'Outfit';
const kFast = Duration(milliseconds: 180);
const kMed = Duration(milliseconds: 320);
const kSlow = Duration(milliseconds: 700);

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: kFont,
    scaffoldBackgroundColor: C.bg,
    colorScheme: const ColorScheme.dark(primary: C.accent, secondary: C.accent2, surface: C.surface, onSurface: C.text),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    focusColor: Colors.transparent,
    hoverColor: Colors.transparent,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: C.text, displayColor: C.text, fontFamily: kFont),
  );
}

/// Text styles tuned for viewing from across a room.
class T {
  static const display = TextStyle(
    fontFamily: kFont,
    fontSize: 44,
    fontWeight: FontWeight.w600,
    height: 1.05,
    letterSpacing: -0.8,
    color: C.text,
  );
  static const title = TextStyle(fontFamily: kFont, fontSize: 30, fontWeight: FontWeight.w600, letterSpacing: -0.4, color: C.text);
  static const section = TextStyle(fontFamily: kFont, fontSize: 21, fontWeight: FontWeight.w500, letterSpacing: 0.1, color: C.text);
  static const body = TextStyle(fontFamily: kFont, fontSize: 17, fontWeight: FontWeight.w400, color: C.text);
  static const label = TextStyle(fontFamily: kFont, fontSize: 16, fontWeight: FontWeight.w500, color: C.text);
  static const caption = TextStyle(fontFamily: kFont, fontSize: 14, fontWeight: FontWeight.w400, color: C.muted);
  static const overline = TextStyle(fontFamily: kFont, fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 1.6, color: C.accent);
}

// ---------------------------------------------------------------------------
// Remote control keys (Nixplay W10F IR remote)
// ---------------------------------------------------------------------------

class Keys {
  static final power = LogicalKeyboardKey.f1; // remote "Power"
  static final play = LogicalKeyboardKey.f2; // 2nd button on the remote: slideshow
  static final menu = LogicalKeyboardKey.f4; // last button on the remote: settings / options

  static bool isPress(KeyEvent e) => e is KeyDownEvent || e is KeyRepeatEvent;

  static bool isSelect(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.select ||
      k == LogicalKeyboardKey.enter ||
      k == LogicalKeyboardKey.numpadEnter ||
      k == LogicalKeyboardKey.gameButtonA ||
      k == LogicalKeyboardKey.space;
}

// ---------------------------------------------------------------------------
// Date formatting (no intl dependency)
// ---------------------------------------------------------------------------

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String fmtDate(DateTime d, {bool weekday = false, bool year = true}) {
  final s = '${d.day} ${_months[d.month - 1]}${year ? ' ${d.year}' : ''}';
  return weekday ? '${_days[d.weekday - 1]}, $s' : s;
}

/// 15 Aug 2018
String fmtShortDate(DateTime d) => '${d.day} ${_months[d.month - 1].substring(0, 3)} ${d.year}';

String fmtMonthYear(DateTime d) => '${_months[d.month - 1]} ${d.year}';

String fmtTime(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String fmtRange(DateTime? a, DateTime? b) {
  if (a == null) return '';
  if (b == null || (a.year == b.year && a.month == b.month)) return fmtMonthYear(a);
  if (a.year == b.year) return '${_months[a.month - 1].substring(0, 3)} – ${_months[b.month - 1].substring(0, 3)} ${a.year}';
  return '${a.year} – ${b.year}';
}

String fmtDuration(Duration d) {
  final m = d.inMinutes;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return d.inHours > 0 ? '${d.inHours}:${(m % 60).toString().padLeft(2, '0')}:$s' : '$m:$s';
}

String plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : (many ?? '${one}s')}';
