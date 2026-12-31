// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera/camera.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:photo_manager/photo_manager.dart' hide LatLng;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';
import '../../utils/luma_toast.dart';
import '../chat/custom_emoji_kit.dart';
import '../chat/rich_composer.dart';

import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../services/api_config.dart';
import '../../services/cloudinary_service.dart';
import '../../services/notification_api_service.dart';
import '../../services/app_remote_config_service.dart';
import '../../widgets/luma_gallery_picker.dart';

// ═══════════════════════════════════════════════════════════════════════════
// CONFIG
// ═══════════════════════════════════════════════════════════════════════════
/// GIPHY key (same key the group screen uses). You can still override it at
/// build time with `--dart-define=GIPHY_API_KEY=...`.
const String _kGiphyApiKey = String.fromEnvironment(
  'GIPHY_API_KEY',
  defaultValue: '7tXB3cisPGymcszQX85JFOY6kp3Gz47T',
);

/// Base of the deep link used for "Share channel" / invite links.
/// Change this to your real domain / scheme if you have one.
const String _kLinkBase = 'lumachat://channel/';

/// Consecutive photos/videos from the same admin that are posted within this
/// many minutes of each other are shown together as one Telegram-style grid.
const int _kMediaGroupMinutes = 2;

// Field names in your Firestore `users` documents.
const String _kUserNameField = 'display_name';
const String _kUserAvatarField = 'avatar_url';

const Color _kAccent = Color(0xFF3390EC);
const int _kPageSize = 80;
const int _kAlbumMax = 10;
const List<String> _kQuickReactions = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

const List<Color> _kNameColors = [
  Color(0xFFE17076),
  Color(0xFFFAA774),
  Color(0xFFA695E7),
  Color(0xFF7BC862),
  Color(0xFF6EC9CB),
  Color(0xFF65AADD),
  Color(0xFFEE7AAE),
  Color(0xFFE5B35C),
];

const List<String> _kWallpaperPresets = [
  'color:FFDCE8C8',
  'color:FFC9E4F5',
  'color:FFF3E1D3',
  'color:FFE6DAF2',
  'color:FF0E1621',
  'color:FF1B2B24',
  'color:FF2A2438',
  'color:FF101010',
  'grad:FF74EBD5,FF9FACE6',
  'grad:FFFF9A9E,FFFAD0C4',
  'grad:FF141E30,FF243B55',
  'grad:FF0F2027,FF2C5364',
];

// ═══════════════════════════════════════════════════════════════════════════
// HELPERS
// ═══════════════════════════════════════════════════════════════════════════
String _fmtDur(int s) =>
    '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

double _c01(double v) => v < 0 ? 0.0 : (v > 1 ? 1.0 : v);

Color _colorForUid(String? uid) {
  final h = (uid ?? '').codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff);
  return _kNameColors[h % _kNameColors.length];
}

DateTime _msgTime(Map<String, dynamic> m) {
  final ts = m['created_at'];
  if (ts is Timestamp) return ts.toDate();
  return DateTime.now();
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _dayLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (d.year == now.year) return DateFormat('MMMM d').format(d);
  return DateFormat('MMMM d, y').format(d);
}

String _stripFormatting(String s) {
  return s
      .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*', dotAll: true), (m) => m.group(1)!)
      .replaceAllMapped(RegExp(r'__(.+?)__', dotAll: true), (m) => m.group(1)!)
      .replaceAllMapped(RegExp(r'`(.+?)`', dotAll: true), (m) => m.group(1)!)
      .replaceAllMapped(RegExp(r'\|\|(.+?)\|\|', dotAll: true), (m) => '▒▒▒')
      .replaceAll('\n', ' ')
      .replaceAllMapped(RegExp(r'\[\[lumaemoji:[^\]]+\]\]'), (_) => '✨');
}

String _previewOf(Map<String, dynamic>? m) {
  if (m == null || m.isEmpty) return 'Message';
  switch ((m['type'] ?? m['media_type'] ?? 'text').toString()) {
    case 'image':
      return '📷 Photo';
    case 'video':
      return '🎬 Video';
    case 'album':
      final n = (m['album_items'] is List) ? (m['album_items'] as List).length : 0;
      return n > 0 ? '🖼 Album ($n)' : '🖼 Album';
    case 'audio':
      return m['file_name'] != null ? '🎵 ${m['file_name']}' : '🎤 Voice message';
    case 'gif':
      return 'GIF';
    case 'sticker':
      return 'Sticker';
    case 'custom_emoji':
      return '✨ Custom emoji';
    case 'file':
      return '📎 ${m['file_name'] ?? 'File'}';
    case 'location':
      return '📍 Location';
    case 'live_location':
      return '📍 Live location';
    case 'contact':
      return '👤 ${m['contact_name'] ?? 'Contact'}';
    case 'system':
      return (m['content'] ?? m['text'] ?? '').toString();
    default:
      final t = (m['text'] ?? '').toString();
      return t.isEmpty ? 'Message' : t.replaceAll(RegExp(r'\[\[lumaemoji:[^\]]+\]\]'), 'Custom emoji');
  }
}

String? _firstUrl(String text) {
  final m = RegExp(r'https?://[^\s]+').firstMatch(text);
  if (m == null) return null;
  var u = m.group(0)!;
  while (u.isNotEmpty && '.,;:!?)'.contains(u[u.length - 1])) {
    u = u.substring(0, u.length - 1);
  }
  return u.isEmpty ? null : u;
}

Future<void> _openUrl(String url) async {
  try {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {}
}

Future<void> _openInMaps(double lat, double lng) =>
    _openUrl('https://www.google.com/maps/search/?api=1&query=$lat,$lng');

/// Cloudinary serves a poster frame for a video when the extension is .jpg.
String? _videoThumb(String url) {
  if (!url.contains('/video/upload/')) return null;
  final dot = url.lastIndexOf('.');
  if (dot < url.lastIndexOf('/')) return null;
  return '${url.substring(0, dot)}.jpg';
}

Future<File> _downloadToTemp(String url, String ext) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/luma_${DateTime.now().microsecondsSinceEpoch}.$ext');
  final client = http.Client();
  try {
    final res = await client.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    final sink = f.openWrite();
    await res.stream.pipe(sink);
    return f;
  } catch (_) {
    if (f.existsSync()) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
    rethrow;
  } finally {
    client.close();
  }
}

/// Returns null on success, or a readable error.
Future<String?> _saveMediaToGallery(String url, bool isVideo) async {
  try {
    final ps = await PhotoManager.requestPermissionExtend();
    if (!ps.hasAccess) return 'Allow photo access to save media';
    final f = await _downloadToTemp(url, isVideo ? 'mp4' : 'jpg');
    final title = 'luma_${DateTime.now().millisecondsSinceEpoch}.${isVideo ? 'mp4' : 'jpg'}';
    if (isVideo) {
      await PhotoManager.editor.saveVideo(f, title: title);
    } else {
      await PhotoManager.editor.saveImageWithPath(f.path, title: title);
    }
    try {
      f.deleteSync();
    } catch (_) {}
    return null;
  } catch (e) {
    return 'Could not save: $e';
  }
}

class _MediaItem {
  final String url;
  final bool isVideo;
  const _MediaItem(this.url, this.isVideo);
}

/// Media of a post: the items of an album, or the single image/video/gif.
List<_MediaItem> _mediaItemsOf(Map<String, dynamic> m) {
  final type = (m['type'] ?? '').toString();
  if (type == 'album') {
    final raw = m['album_items'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => _MediaItem((e['url'] ?? '').toString(), (e['type'] ?? '').toString() == 'video'))
          .where((i) => i.url.isNotEmpty)
          .toList();
    }
  }
  final url = m['media_url']?.toString();
  if (url == null || url.isEmpty) return [];
  return [_MediaItem(url, type == 'video')];
}

// ═══════════════════════════════════════════════════════════════════════════
// SHARED HELPERS (hashing, Cloudinary transforms, waveforms, admin log, icons)
// ═══════════════════════════════════════════════════════════════════════════
int _stableHash(String s) {
  var h = 0x811C9DC5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

bool _isCloudinary(String url) => url.contains('res.cloudinary.com') && url.contains('/upload/');

String _cldInsert(String url, String transform) {
  const k = '/upload/';
  if (!_isCloudinary(url) || transform.isEmpty) return url;
  final i = url.indexOf(k);
  return '${url.substring(0, i + k.length)}$transform/${url.substring(i + k.length)}';
}

/// Cloudinary video transform for trim / mute / rotate / look.
String _videoTransform(double start, double end, bool mute, {int turns = 0, int look = 0}) {
  final parts = <String>[];
  if (start > 0.05) parts.add('so_${start.toStringAsFixed(1)}');
  if (end > 0.05) parts.add('eo_${end.toStringAsFixed(1)}');
  if (mute) parts.add('ac_none');
  if (turns % 4 != 0) parts.add('a_${(turns % 4) * 90}');
  switch (look) {
    case 1:
      parts.add('e_saturation:50');
      break;
    case 2:
      parts.add('e_grayscale');
      break;
    case 3:
      parts.add('e_sepia:60');
      break;
    default:
      break;
  }
  return parts.join(',');
}

/// Natural-looking pseudo waveform. Used for the live recording wave when the
/// native recorder gives no amplitude, and for voice notes without a stored wave.
List<double> _seedWave(String seed, {int n = 40}) {
  final r = math.Random(_stableHash(seed));
  final out = <double>[];
  var prev = 0.5;
  for (var i = 0; i < n; i++) {
    prev = _c01(prev * 0.45 + r.nextDouble() * 0.75 + 0.06);
    out.add(math.max(0.14, prev));
  }
  return out;
}

/// Telegram-style "forward" arrow (a mirrored curved reply arrow).
class _ForwardIcon extends StatelessWidget {
  final double size;
  final Color? color;
  const _ForwardIcon({this.size = 22, this.color});

  @override
  Widget build(BuildContext context) {
    return Transform.flip(
      flipX: true,
      child: Icon(Icons.reply_rounded, size: size, color: color),
    );
  }
}

/// Admin log entry (shown in channel info > Recent actions). Never throws.
Future<void> _writeAdminLog(String chatId, String? adminId, String action, {String? target, String? detail}) async {
  if (adminId == null) return;
  try {
    await FirebaseFirestore.instance.collection('chats').doc(chatId).collection('admin_log').add({
      'admin_id': adminId,
      'action': action,
      if (target != null) 'target_id': target,
      if (detail != null) 'detail': detail,
      'created_at': FieldValue.serverTimestamp(),
    });
  } catch (_) {}
}

// ═══════════════════════════════════════════════════════════════════════════
// CUSTOM MESSAGE FORMATTING
//   Posts store the PLAIN text plus a list of entities
//     {'t': 'b'|'i'|'u'|'s'|'m'|'sp'|'q'|'l', 'o': offset, 'l': length, 'u': url?}
//   so nothing like ** or __ is ever shown to the reader. Old posts that were
//   written with markdown-style markers (no `entities` field) still render.
// ═══════════════════════════════════════════════════════════════════════════
class _FmtSpan {
  int start;
  int end;
  final String type;
  final String? url;
  int ref = -1;
  _FmtSpan(this.start, this.end, this.type, [this.url]);

  Map<String, dynamic> toMap() => {'t': type, 'o': start, 'l': end - start, if (url != null) 'u': url};
}

List<_FmtSpan> _spansFromEntities(dynamic raw, int textLen) {
  final out = <_FmtSpan>[];
  if (raw is! List) return out;
  for (final e in raw) {
    if (e is! Map) continue;
    final t = (e['t'] ?? '').toString();
    final o = (e['o'] as num?)?.toInt();
    final l = (e['l'] as num?)?.toInt();
    if (t.isEmpty || o == null || l == null || l <= 0) continue;
    final a = o.clamp(0, textLen).toInt();
    final b = (o + l).clamp(0, textLen).toInt();
    if (b <= a) continue;
    final sp = _FmtSpan(a, b, t, e['u']?.toString());
    sp.ref = out.length;
    out.add(sp);
  }
  return out;
}

TextStyle _fmtStyle(Iterable<String> types, TextStyle base, {bool editor = false, Color? linkColor, Color? accent}) {
  var s = base;
  final deco = <TextDecoration>[];
  final tint = (base.color ?? Colors.black);
  for (final t in types) {
    switch (t) {
      case 'b':
        s = s.copyWith(fontWeight: FontWeight.w800);
        break;
      case 'i':
        s = s.copyWith(fontStyle: FontStyle.italic);
        break;
      case 'u':
        deco.add(TextDecoration.underline);
        break;
      case 's':
        deco.add(TextDecoration.lineThrough);
        break;
      case 'm':
        s = s.copyWith(fontFamily: 'monospace', backgroundColor: tint.withOpacity(0.12));
        break;
      case 'sp':
        if (editor) s = s.copyWith(backgroundColor: tint.withOpacity(0.2));
        break;
      case 'q':
        if (editor) s = s.copyWith(color: accent ?? _kAccent);
        break;
      case 'l':
        s = s.copyWith(color: linkColor ?? _kAccent);
        deco.add(TextDecoration.underline);
        break;
    }
  }
  if (deco.isNotEmpty) s = s.copyWith(decoration: TextDecoration.combine(deco));
  return s;
}

/// A text controller that renders its own formatting while you type
/// (bold really looks bold in the composer — no markers).
class _FormatController extends TextEditingController {
  final List<_FmtSpan> spans = [];
  final Set<String> active = {};
  String _prev = '';
  TextSelection _prevSel = const TextSelection.collapsed(offset: -1);
  bool _silent = false;

  _FormatController() {
    addListener(_onChange);
  }

  void _onChange() {
    final t = text;
    if (_silent) {
      _prev = t;
      _prevSel = selection;
      return;
    }
    if (t == _prev) {
      if (selection != _prevSel) {
        _prevSel = selection;
        if (active.isNotEmpty && selection.isCollapsed) active.clear();
      }
      return;
    }
    final old = _prev;
    _prev = t;
    _prevSel = selection;
    var p = 0;
    final minLen = math.min(old.length, t.length);
    while (p < minLen && old.codeUnitAt(p) == t.codeUnitAt(p)) {
      p++;
    }
    var so = old.length;
    var sn = t.length;
    while (so > p && sn > p && old.codeUnitAt(so - 1) == t.codeUnitAt(sn - 1)) {
      so--;
      sn--;
    }
    final delta = sn - so;
    for (final s in spans) {
      s.start = s.start < p ? s.start : (s.start >= so ? s.start + delta : p);
      s.end = s.end <= p ? s.end : (s.end >= so ? s.end + delta : p);
    }
    spans.removeWhere((s) => s.end <= s.start || s.start < 0);
    if (sn > p && active.isNotEmpty) {
      for (final a in active) {
        spans.add(_FmtSpan(p, sn, a));
      }
    }
    if (t.isEmpty) {
      spans.clear();
      active.clear();
    }
    _normalize();
  }

  void _normalize() {
    if (spans.length < 2) return;
    spans.sort((a, b) {
      final c = '${a.type}|${a.url ?? ''}'.compareTo('${b.type}|${b.url ?? ''}');
      return c != 0 ? c : a.start.compareTo(b.start);
    });
    final out = <_FmtSpan>[];
    for (final s in spans) {
      if (out.isNotEmpty) {
        final l = out.last;
        if (l.type == s.type && l.url == s.url && s.start <= l.end) {
          if (s.end > l.end) l.end = s.end;
          continue;
        }
      }
      out.add(s);
    }
    spans
      ..clear()
      ..addAll(out);
  }

  /// Replaces text + formatting without treating it as a user edit (used for "Edit post").
  void setFormatted(String newText, List<_FmtSpan> newSpans) {
    _silent = true;
    spans
      ..clear()
      ..addAll(newSpans);
    active.clear();
    value = TextEditingValue(text: newText, selection: TextSelection.collapsed(offset: newText.length));
    _prev = newText;
    _silent = false;
    notifyListeners();
  }

  /// Old posts used ** __ ` || markers: turn them into real formatting when editing.
  void setLegacy(String raw) {
    final re = RegExp(r'\*\*(.+?)\*\*|__(.+?)__|`(.+?)`|\|\|(.+?)\|\|', dotAll: true);
    final buf = StringBuffer();
    final out = <_FmtSpan>[];
    var last = 0;
    for (final m in re.allMatches(raw)) {
      buf.write(raw.substring(last, m.start));
      final inner = (m.group(1) ?? m.group(2) ?? m.group(3) ?? m.group(4))!;
      final type = m.group(1) != null ? 'b' : (m.group(2) != null ? 'i' : (m.group(3) != null ? 'm' : 'sp'));
      final a = buf.length;
      buf.write(inner);
      out.add(_FmtSpan(a, buf.length, type));
      last = m.end;
    }
    buf.write(raw.substring(last));
    setFormatted(buf.toString(), out);
  }

  @override
  void clear() {
    _silent = true;
    spans.clear();
    active.clear();
    super.clear();
    _prev = '';
    _silent = false;
  }

  bool _covered(int a, int b, String type) {
    final list = spans.where((s) => s.type == type && s.end > a && s.start < b).toList()
      ..sort((x, y) => x.start.compareTo(y.start));
    var pos = a;
    for (final s in list) {
      if (s.start > pos) return false;
      if (s.end > pos) pos = s.end;
      if (pos >= b) return true;
    }
    return pos >= b;
  }

  bool isOn(String type) {
    final sel = selection;
    if (sel.isValid && !sel.isCollapsed) {
      return _covered(math.min(sel.start, sel.end), math.max(sel.start, sel.end), type);
    }
    return active.contains(type);
  }

  String? linkUnderSelection() {
    final sel = selection;
    if (!sel.isValid) return null;
    final a = math.min(sel.start, sel.end);
    for (final s in spans) {
      if (s.type == 'l' && s.start <= a && s.end > a) return s.url;
    }
    return null;
  }

  void _remove(int a, int b, String type) {
    final out = <_FmtSpan>[];
    for (final s in spans) {
      if (s.type != type || s.end <= a || s.start >= b) {
        out.add(s);
        continue;
      }
      if (s.start < a) out.add(_FmtSpan(s.start, a, s.type, s.url));
      if (s.end > b) out.add(_FmtSpan(b, s.end, s.type, s.url));
    }
    spans
      ..clear()
      ..addAll(out);
  }

  void toggle(String type, {String? url}) {
    final sel = selection;
    if (!sel.isValid || sel.isCollapsed) {
      if (type == 'l' || type == 'q') return;
      if (!active.remove(type)) active.add(type);
      notifyListeners();
      return;
    }
    var a = math.min(sel.start, sel.end);
    var b = math.max(sel.start, sel.end);
    final t = text;
    if (type == 'q') {
      final ls = t.lastIndexOf('\n', a - 1);
      a = ls < 0 ? 0 : ls + 1;
      final le = t.indexOf('\n', b);
      b = le < 0 ? t.length : le;
    }
    if (type == 'l') {
      _remove(a, b, 'l');
      if (url != null && url.isNotEmpty) spans.add(_FmtSpan(a, b, 'l', url));
    } else if (_covered(a, b, type)) {
      _remove(a, b, type);
    } else {
      spans.add(_FmtSpan(a, b, type));
    }
    _normalize();
    notifyListeners();
  }

  void clearFormatting() {
    final sel = selection;
    if (!sel.isValid || sel.isCollapsed) {
      spans.clear();
      active.clear();
    } else {
      final a = math.min(sel.start, sel.end);
      final b = math.max(sel.start, sel.end);
      for (final type in ['b', 'i', 'u', 's', 'm', 'sp', 'q', 'l']) {
        _remove(a, b, type);
      }
    }
    notifyListeners();
  }

  /// Entities for the trimmed text (offsets shifted by the trimmed leading whitespace).
  List<Map<String, dynamic>> entities(int lead, int trimmedLen) {
    final out = <Map<String, dynamic>>[];
    final sorted = [...spans]..sort((a, b) => a.start.compareTo(b.start));
    for (final s in sorted) {
      final a = (s.start - lead).clamp(0, trimmedLen).toInt();
      final b = (s.end - lead).clamp(0, trimmedLen).toInt();
      if (b > a) out.add(_FmtSpan(a, b, s.type, s.url).toMap());
    }
    return out;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final t = text;
    if (t.isEmpty) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final base = style ?? const TextStyle();
    final cuts = <int>{0, t.length};
    for (final s in spans) {
      cuts.add(s.start.clamp(0, t.length).toInt());
      cuts.add(s.end.clamp(0, t.length).toInt());
    }
    final pts = cuts.toList()..sort();
    final children = <InlineSpan>[];
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      if (a == b) continue;
      final types = spans.where((s) => s.start <= a && s.end >= b).map((s) => s.type);
      children.addAll(customEmojiInputSpans(t.substring(a, b), _fmtStyle(types, base, editor: true)));
    }
    return TextSpan(style: base, children: children);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// NATIVE RECORDER (talks directly to MainActivity.kt)
// ═══════════════════════════════════════════════════════════════════════════
class _LocalRecorder {
  static const _channel = MethodChannel('com.lumachat.app/recorder');
  Future<void> start(String path) async => await _channel.invokeMethod('start', {'path': path});
  Future<String?> stop() async => await _channel.invokeMethod<String>('stop');
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod('cancel');
    } catch (_) {}
  }

  /// Optional: returns MediaRecorder.getMaxAmplitude() if MainActivity implements
  /// an `amplitude` method. Returns null when it is not available.
  Future<int?> amplitude() async {
    try {
      return await _channel.invokeMethod<int>('amplitude');
    } catch (_) {
      return null;
    }
  }
}

class _ChatChoice {
  final String id;
  final String title;
  final String? avatar;
  _ChatChoice({required this.id, required this.title, this.avatar});
}

/// Counts a view only after the post stayed mounted for one second.
/// Unlike the old build-time timer, it is cancelled when the post leaves the tree.
class _ViewTracker extends StatefulWidget {
  final bool enabled;
  final VoidCallback onViewed;
  final Widget child;
  const _ViewTracker({required this.enabled, required this.onViewed, required this.child});

  @override
  State<_ViewTracker> createState() => _ViewTrackerState();
}

class _ViewTrackerState extends State<_ViewTracker> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _start();
  }

  @override
  void didUpdateWidget(covariant _ViewTracker old) {
    super.didUpdateWidget(old);
    if (!old.enabled && widget.enabled) _start();
    if (old.enabled && !widget.enabled) _t?.cancel();
  }

  void _start() {
    _t?.cancel();
    _t = Timer(const Duration(seconds: 1), () {
      if (mounted) widget.onViewed();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ═══════════════════════════════════════════════════════════════════════════
// SCREEN
// ═══════════════════════════════════════════════════════════════════════════
class ChannelChatScreen extends StatefulWidget {
  final String channelId;
  final String channelName;
  final String? channelAvatar;

  const ChannelChatScreen({
    super.key,
    required this.channelId,
    required this.channelName,
    this.channelAvatar,
  });

  @override
  State<ChannelChatScreen> createState() => _ChannelChatScreenState();
}

class _ChannelChatScreenState extends State<ChannelChatScreen> {
  // Controllers
  final _messageController = _FormatController();
  final _messageFocus = FocusNode();
  final _scrollController = ScrollController();
  final _picker = ImagePicker();
  final _audioPlayer = AudioPlayer();
  final _LocalRecorder _audioRecorder = _LocalRecorder();

  // Session
  String? _me;
  String? _authName;
  bool _isMePremium = false;
  Map<String, dynamic>? _channel;
  Map<String, dynamic>? _myData;
  String? _wallpaper;
  String? _loadError;
  bool _channelMissing = false;

  // Messages
  List<Map<String, dynamic>> _live = [];
  List<Map<String, dynamic>> _older = [];
  List<Map<String, dynamic>> _visible = [];
  List<Map<String, dynamic>> _scheduled = [];
  List<Map<String, dynamic>> _pins = [];
  DateTime? _nextDue;
  int _pinIndex = 0;
  bool _messagesLoaded = false;
  bool _loadingOlder = false;
  bool _noMoreOlder = false;
  bool _firstSnapshotDone = false;

  // Subscriptions / timers
  StreamSubscription? _msgSub;
  StreamSubscription? _chanSub;
  StreamSubscription? _pinSub;
  StreamSubscription? _meSub;
  Timer? _loadingFallback;
  Timer? _ticker;
  Timer? _flashTimer;
  Timer? _ampTimer;

  // Live location sharing (runs while this screen is open)
  StreamSubscription<Position>? _liveSub;
  Timer? _liveTimer;
  String? _liveMsgId;

  // Local (device) state: read pointer, cleared point, counted views
  int _lastReadMs = 0;
  int _clearedMs = 0;
  final Set<String> _viewed = {};

  // Unread
  int _unreadCount = 0;
  String? _firstUnreadId;
  String? _dividerAnchorId;
  int _dividerCount = 0;
  bool _atBottom = true;
  bool _showFab = false;

  // UI state
  String? _activePanel; // 'emoji' | 'gif' | 'sticker'
  bool _hasText = false;
  bool _hasSelection = false;
  bool _fmtBarOpen = false;
  String? _editingId;
  bool _multiSelectMode = false;
  final Set<String> _selectedIds = {};
  String? _highlightId;
  final Map<String, GlobalKey> _msgKeys = {};
  final Map<String, Map<String, dynamic>> _userCache = {};
  final Map<String, int> _mediaRetry = {};

  // Photos/videos posted close together are shown as one grid.
  // lead id (oldest post of the group) -> members, oldest first
  Map<String, List<Map<String, dynamic>>> _groups = {};
  // any member id -> lead id
  Map<String, String> _groupLeadOf = {};

  // Voice recording
  bool _isRecording = false;
  bool _recStarting = false;
  bool _recFinishEarly = false;
  bool _recCancel = false;
  bool _recLocked = false;
  int _recSeconds = 0;
  DateTime? _recStart;
  bool _ampSupported = true;
  final List<double> _ampSamples = [];
  final math.Random _rnd = math.Random();
  double _synthPrev = 0.4;

  // Audio playback
  String? _loadedAudioId;

  // Downloads
  final Map<String, String> _localCache = {};

  // Attachment sheet
  int _selectedBottomTab = 0;
  final List<AssetEntity> _selectedAssets = [];
  Future<List<AssetEntity>>? _assetsFuture;
  Future<List<AssetEntity>>? _audioFuture;
  final _musicSearch = TextEditingController();

  // ─── Firestore refs ───
  DocumentReference<Map<String, dynamic>> get _chatRef =>
      FirebaseFirestore.instance.collection('chats').doc(widget.channelId);
  CollectionReference<Map<String, dynamic>> get _msgs => _chatRef.collection('messages');
  DocumentReference<Map<String, dynamic>> _msgDoc(String id) => _msgs.doc(id);
  CollectionReference<Map<String, dynamic>> get _pinsRef => _chatRef.collection('pinned_messages');

  // ─── Derived state ───
  String get _role => (_channel?['participants_data']?[_me]?['role'] ?? 'subscriber').toString();
  bool get _isAdmin => _role == 'owner' || _role == 'admin';
  bool get _isOwner => _role == 'owner';

  /// Fine-grained admin rights (owner: everything; admin: whatever the owner granted).
  Map<String, dynamic> get _myPerms {
    final p = _channel?['participants_data']?[_me]?['permissions'];
    return p is Map ? Map<String, dynamic>.from(p) : <String, dynamic>{};
  }

  bool _can(String perm) {
    if (_isOwner) return true;
    if (!_isAdmin) return false;
    final v = _myPerms[perm];
    if (v is bool) return v;
    return perm != 'add_admins';
  }

  bool get _isBanned {
    final b = _channel?['banned_users'];
    return b is List && b.map((e) => e.toString()).contains(_me);
  }
  bool get _isMember {
    final p = _channel?['participants'];
    if (p is List) return p.map((e) => e.toString()).contains(_me);
    return true;
  }

  Map<String, dynamic> get _settings {
    final s = _channel?['settings'];
    return s is Map ? Map<String, dynamic>.from(s) : <String, dynamic>{};
  }

  bool get _signaturesEnabled => _settings['signatures_enabled'] == true;
  bool get _commentsEnabled => _settings['comments_enabled'] != false;
  bool get _reactionsEnabled => _settings['reactions_enabled'] != false;

  /// "Restrict saving content": subscribers can't copy / forward / save posts.
  bool get _protected => _settings['protected_content'] == true && !_isAdmin;
  List<String> get _allowedReactions {
    final a = _settings['allowed_reactions'];
    return a is List ? a.map((e) => e.toString()).toList() : <String>[];
  }

  List<String> get _quickReactions {
    final a = _allowedReactions;
    return a.isEmpty ? _kQuickReactions : a.take(6).toList();
  }

  /// Wallpaper set by the admins for everybody. It wins over a personal one.
  String get _chWallpaper {
    final w = _channel?['wallpaper_url'];
    return (w is String) ? w : '';
  }

  String? get _effectiveWallpaper => _chWallpaper.isNotEmpty ? _chWallpaper : _wallpaper;
  int get _subscriberCount => (_channel?['participants'] as List?)?.length ?? 0;
  bool get _isMuted {
    final m = _channel?['muted_for'];
    return m is List && m.contains(_me);
  }

  String get _name {
    final n = _channel?['name'] ?? _channel?['title'];
    if (n is String && n.trim().isNotEmpty) return n;
    return widget.channelName;
  }

  String? get _avatar {
    for (final v in [_channel?['avatar_url'], _channel?['photo_url'], widget.channelAvatar]) {
      if (v is String && v.isNotEmpty) return v;
    }
    return null;
  }

  String get _description => (_channel?['description'] ?? _channel?['about'] ?? '').toString();
  String get _mySignature {
    final n = _myData?[_kUserNameField];
    if (n is String && n.isNotEmpty) return n;
    return _authName ?? 'Admin';
  }

  String _nameOfUser(String? uid) => (_userCache[uid]?[_kUserNameField] ?? 'Member').toString();
  String? _avatarOfUser(String? uid) {
    final a = _userCache[uid]?[_kUserAvatarField];
    return (a is String && a.isNotEmpty) ? a : null;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // LIFECYCLE
  // ═══════════════════════════════════════════════════════════════════════
  @override
  void initState() {
    super.initState();
    _messageController.addListener(_onComposerChanged);
    _scrollController.addListener(_onScroll);
    // Safety net: the screen can never be stuck on a spinner.
    _loadingFallback = Timer(const Duration(seconds: 5), () {
      if (mounted && !_messagesLoaded) setState(() => _messagesLoaded = true);
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    _init();
  }

  Future<void> _init() async {
    final auth = Provider.of<LumaAuthProvider>(context, listen: false);
    _me = auth.user?.uid ?? auth.mockUserId;
    _authName = auth.displayName;
    if (_me == null) {
      _messagesLoaded = true;
      return;
    }
    await _loadLocal();
    if (!mounted) return;
    _listenToChannel();
    _listenToMessages();
    _listenToPins();
    _listenToMe();
    _loadWallpaper();
  }

  Future<void> _loadLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lr = prefs.getInt('chlr_${widget.channelId}');
      _lastReadMs = lr ?? DateTime.now().millisecondsSinceEpoch;
      if (lr == null) await prefs.setInt('chlr_${widget.channelId}', _lastReadMs);
      _clearedMs = prefs.getInt('chclr_${widget.channelId}') ?? 0;
      _viewed.addAll(prefs.getStringList('chviews_${widget.channelId}') ?? const <String>[]);
    } catch (_) {
      _lastReadMs = DateTime.now().millisecondsSinceEpoch;
    }
  }

  Future<void> _saveLastRead() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('chlr_${widget.channelId}', _lastReadMs);
    } catch (_) {}
  }

  Future<void> _saveViewed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var list = _viewed.toList();
      if (list.length > 1500) list = list.sublist(list.length - 1500);
      await prefs.setStringList('chviews_${widget.channelId}', list);
    } catch (_) {}
  }

  @override
  void dispose() {
    _stopLive();
    _loadingFallback?.cancel();
    _ticker?.cancel();
    _flashTimer?.cancel();
    _ampTimer?.cancel();
    _msgSub?.cancel();
    _chanSub?.cancel();
    _pinSub?.cancel();
    _meSub?.cancel();
    _messageController.dispose();
    _messageFocus.dispose();
    _scrollController.dispose();
    _musicSearch.dispose();
    _audioPlayer.dispose();
    _audioRecorder.cancel();
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    var changed = false;
    if (_isRecording && _recStart != null) {
      final s = DateTime.now().difference(_recStart!).inSeconds;
      if (s != _recSeconds) {
        _recSeconds = s;
        changed = true;
      }
    }
    // A scheduled post became due: show it.
    final due = _nextDue;
    if (due != null && !due.isAfter(DateTime.now())) {
      _refreshVisible();
      changed = true;
    }
    if (changed) setState(() {});
  }

  String _friendlyError(Object e) {
    final s = e.toString();
    if (s.contains('permission-denied')) return 'Firestore rules blocked this channel (permission-denied)';
    if (s.contains('unavailable') || s.contains('TimeoutException')) return 'Network problem. Check your connection';
    return s;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // LISTENERS
  // ═══════════════════════════════════════════════════════════════════════
  void _listenToChannel() {
    _chanSub = _chatRef.snapshots().listen((doc) {
      if (!mounted) return;
      if (!doc.exists) {
        // A missing doc from the local cache may just be "not synced yet".
        if (!doc.metadata.isFromCache) setState(() => _channelMissing = true);
        return;
      }
      setState(() {
        _channelMissing = false;
        _channel = doc.data();
      });
    }, onError: (e) {
      if (mounted) {
        setState(() {
          _loadError = _friendlyError(e);
          _messagesLoaded = true;
        });
      }
    });
  }

  void _listenToMe() {
    _meSub = FirebaseFirestore.instance.collection('users').doc(_me).snapshots().listen((doc) {
      final d = doc.data();
      if (!mounted || d == null) return;
      setState(() {
        _myData = d;
        _isMePremium = d['is_premium'] == true;
      });
    }, onError: (_) {});
  }

  void _listenToMessages() {
    _msgSub = _msgs
        .orderBy('created_at', descending: true)
        .limit(_kPageSize)
        .snapshots(includeMetadataChanges: true)
        .listen((snap) {
      if (!mounted) return;
      final loaded = snap.docs
          .map((d) => <String, dynamic>{'id': d.id, ...d.data(), '_pending': d.metadata.hasPendingWrites})
          .toList();

      setState(() {
        if (_live.isNotEmpty && loaded.isNotEmpty) {
          final newIds = loaded.map((e) => e['id']).toSet();
          Timestamp? newOldest;
          for (var i = loaded.length - 1; i >= 0; i--) {
            final ts = loaded[i]['created_at'];
            if (ts is Timestamp) {
              newOldest = ts;
              break;
            }
          }
          final oldestTs = newOldest;
          if (oldestTs != null) {
            final dropped = _live.where((m) {
              if (newIds.contains(m['id'])) return false;
              final ts = m['created_at'];
              return ts is Timestamp && ts.compareTo(oldestTs) < 0;
            }).toList();
            if (dropped.isNotEmpty) _older = [...dropped, ..._older];
          }
        }
        _live = loaded;
        _loadError = null;
        if (loaded.isNotEmpty || !snap.metadata.isFromCache) _messagesLoaded = true;
        if (loaded.length < _kPageSize && !snap.metadata.isFromCache) _noMoreOlder = true;
        _refreshVisible();
      });

      if (!_firstSnapshotDone && _messagesLoaded) {
        _firstSnapshotDone = true;
        if (_unreadCount > 0 && _firstUnreadId != null) {
          setState(() {
            _dividerAnchorId = _firstUnreadId;
            _dividerCount = _unreadCount;
            _atBottom = false;
            _showFab = true;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToMessage(_dividerAnchorId));
        }
      }
      _markRead();
    }, onError: (e) {
      if (mounted) {
        setState(() {
          _loadError = _friendlyError(e);
          _messagesLoaded = true;
        });
      }
    });
  }

  void _listenToPins() {
    _pinSub = _pinsRef.orderBy('pinned_at', descending: true).snapshots().listen((snap) {
      if (!mounted) return;
      setState(() {
        _pins = snap.docs.map((d) => <String, dynamic>{'id': d.id, ...d.data()}).toList();
        if (_pinIndex >= _pins.length) _pinIndex = 0;
      });
    }, onError: (_) {});
  }

  Future<void> _loadWallpaper() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('user_settings').doc(_me).get();
      if (doc.exists && mounted) {
        final data = doc.data();
        final walls = data?['chat_wallpapers'];
        if (walls is Map && walls[widget.channelId] is String) {
          final v = walls[widget.channelId] as String;
          if (v.isNotEmpty) setState(() => _wallpaper = v);
        }
      }
    } catch (_) {}
  }

  Future<void> _fetchUsers(Iterable<String> ids) async {
    final need = ids.where((id) => !_userCache.containsKey(id)).toSet().toList();
    for (var i = 0; i < need.length; i += 10) {
      final chunk = need.sublist(i, math.min(i + 10, need.length));
      try {
        final snap = await FirebaseFirestore.instance
            .collection('users')
            .where(FieldPath.documentId, whereIn: chunk)
            .get()
            .timeout(const Duration(seconds: 10));
        for (final d in snap.docs) {
          _userCache[d.id] = d.data();
        }
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  // ═══════════════════════════════════════════════════════════════════════
  // VISIBLE LIST / UNREAD / VIEWS
  // ═══════════════════════════════════════════════════════════════════════
  void _refreshVisible() {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    final sched = <Map<String, dynamic>>[];
    final now = DateTime.now();
    DateTime? nextDue;
    for (final m in [..._live, ..._older]) {
      final id = m['id']?.toString();
      if (id == null || !seen.add(id)) continue;
      if (m['deleted_for_everyone'] == true) continue;
      final sch = m['scheduled_at'];
      if (sch is Timestamp && sch.toDate().isAfter(now)) {
        sched.add(m);
        final d = sch.toDate();
        if (nextDue == null || d.isBefore(nextDue)) nextDue = d;
        continue;
      }
      final ts = m['created_at'];
      if (_clearedMs > 0 && ts is Timestamp && ts.millisecondsSinceEpoch <= _clearedMs) continue;
      out.add(m);
    }
    _visible = out;
    _scheduled = sched;
    _nextDue = nextDue;
    _computeGroups();

    var c = 0;
    String? first;
    for (final m in out) {
      if (m['sender_id'] == _me || m['type'] == 'system' || m['_pending'] == true) continue;
      final ts = m['created_at'];
      if (ts is Timestamp && ts.millisecondsSinceEpoch > _lastReadMs) {
        c++;
        first = m['id']?.toString();
      }
    }
    _unreadCount = c;
    _firstUnreadId = first;
  }

  // ─── Auto-grouping of photos / videos posted close together ───
  bool _groupable(Map<String, dynamic> m) {
    final t = (m['type'] ?? '').toString();
    if (t != 'image' && t != 'video') return false;
    if (m['forwarded_from'] != null) return false;
    final u = m['media_url']?.toString();
    return u != null && u.isNotEmpty;
  }

  void _computeGroups() {
    final groups = <String, List<Map<String, dynamic>>>{};
    final leadOf = <String, String>{};
    final chrono = _visible.reversed.toList(); // oldest first
    var cur = <Map<String, dynamic>>[];
    var curHasText = false;

    void flush() {
      if (cur.length >= 2) {
        final lead = cur.first['id'].toString();
        groups[lead] = List<Map<String, dynamic>>.from(cur);
        for (final x in cur) {
          leadOf[x['id'].toString()] = lead;
        }
      }
      cur = <Map<String, dynamic>>[];
      curHasText = false;
    }

    for (final m in chrono) {
      if (!_groupable(m)) {
        flush();
        continue;
      }
      final hasText = (m['text'] ?? '').toString().trim().isNotEmpty;
      if (cur.isNotEmpty) {
        final last = cur.last;
        final gap = _msgTime(m).difference(_msgTime(last)).inSeconds.abs();
        final ok = m['sender_id'] == last['sender_id'] &&
            (m['signature'] ?? '') == (last['signature'] ?? '') &&
            gap <= _kMediaGroupMinutes * 60 &&
            _sameDay(_msgTime(m), _msgTime(last)) &&
            cur.length < _kAlbumMax &&
            !(hasText && curHasText);
        if (!ok) flush();
      }
      cur.add(m);
      if (hasText) curHasText = true;
    }
    flush();
    _groups = groups;
    _groupLeadOf = leadOf;
  }

  /// One synthetic "album" post that stands for a whole group (its lead is the oldest member).
  Map<String, dynamic> _groupMessage(Map<String, dynamic> lead, List<Map<String, dynamic>> members) {
    final items = <Map<String, dynamic>>[
      for (final x in members) {'url': x['media_url'].toString(), 'type': x['type'] == 'video' ? 'video' : 'image'},
    ];
    String text = '';
    dynamic ents;
    for (final x in members) {
      final t = (x['text'] ?? '').toString();
      if (t.trim().isNotEmpty) {
        text = t;
        ents = x['entities'];
        break;
      }
    }
    var views = 0;
    var pending = false;
    for (final x in members) {
      views = math.max(views, (x['views'] as num?)?.toInt() ?? 0);
      if (x['_pending'] == true) pending = true;
    }
    return {
      ...lead,
      'type': 'album',
      'media_type': 'album',
      'media_url': items.first['url'],
      'album_items': items,
      'text': text,
      'entities': ents,
      'views': views,
      '_pending': pending,
      '_group_ids': [for (final x in members) x['id'].toString()],
    };
  }

  /// Ids of every real post behind a (possibly grouped) post.
  List<String> _idsBehind(Map<String, dynamic> m) {
    final g = m['_group_ids'];
    if (g is List) return g.map((e) => e.toString()).toList();
    final id = m['id'].toString();
    final lead = _groupLeadOf[id];
    if (lead != null && _groups[lead] != null) return _groups[lead]!.map((e) => e['id'].toString()).toList();
    return [id];
  }

  void _markRead() {
    if (!_atBottom || !_messagesLoaded || _visible.isEmpty) return;
    final newest = _msgTime(_visible.first).millisecondsSinceEpoch;
    if (newest > _lastReadMs) {
      setState(() {
        _lastReadMs = newest;
        _refreshVisible();
      });
      _saveLastRead();
    }
  }

  bool _shouldTrackView(Map<String, dynamic> m) {
    final id = m['id']?.toString();
    final me = _me;
    if (id == null || me == null || m['type'] == 'system') return false;
    if (m['sender_id'] == me || m['_pending'] == true) return false;
    return !_viewed.contains(id);
  }

  /// Real view counting: once per device per post, after the post stayed mounted for 1s.
  /// Called from [_ViewTracker], never from build().
  Future<void> _countView(Map<String, dynamic> m) async {
    final id = m['id']?.toString();
    if (id == null || !mounted || _viewed.contains(id)) return;
    _viewed.add(id);
    _saveViewed();
    try {
      await _msgDoc(id).update({'views': FieldValue.increment(1)});
    } catch (_) {}
  }

  String _formatViews(int views) {
    if (views >= 1000000) return '${(views / 1000000).toStringAsFixed(1)}M';
    if (views >= 1000) return '${(views / 1000).toStringAsFixed(1)}K';
    return views.toString();
  }

  Future<void> _syncOlder(String id) async {
    final idx = _older.indexWhere((m) => m['id'] == id);
    if (idx < 0) return;
    try {
      final d = await _msgDoc(id).get();
      final data = d.data();
      if (!mounted) return;
      setState(() {
        if (d.exists && data != null) {
          _older[idx] = <String, dynamic>{'id': d.id, ...data, '_pending': false};
        }
        _refreshVisible();
      });
    } catch (_) {}
  }

  Future<bool> _loadOlder() async {
    if (_loadingOlder || _noMoreOlder || _me == null) return false;
    Timestamp? oldest;
    final raw = [..._live, ..._older];
    for (var i = raw.length - 1; i >= 0; i--) {
      final ts = raw[i]['created_at'];
      if (ts is Timestamp) {
        oldest = ts;
        break;
      }
    }
    if (oldest == null) return false;
    setState(() => _loadingOlder = true);
    try {
      final snap = await _msgs
          .orderBy('created_at', descending: true)
          .startAfter([oldest])
          .limit(_kPageSize)
          .get()
          .timeout(const Duration(seconds: 15));
      if (!mounted) return false;
      final more = snap.docs
          .map((d) => <String, dynamic>{'id': d.id, ...d.data(), '_pending': false})
          .toList();
      setState(() {
        _older = [..._older, ...more];
        _loadingOlder = false;
        if (more.length < _kPageSize) _noMoreOlder = true;
        _refreshVisible();
      });
      return more.isNotEmpty;
    } catch (_) {
      if (mounted) setState(() => _loadingOlder = false);
      return false;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // SCROLL / JUMP
  // ═══════════════════════════════════════════════════════════════════════
  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final p = _scrollController.position;
    final atBottom = p.pixels < 80;
    final showFab = p.pixels > 400;
    if (atBottom != _atBottom || showFab != _showFab) {
      setState(() {
        _atBottom = atBottom;
        _showFab = showFab;
      });
      if (atBottom) _markRead();
    }
    if (p.pixels > p.maxScrollExtent - 300) _loadOlder();
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  GlobalKey _keyFor(String id) => _msgKeys.putIfAbsent(id, () => GlobalKey());

  Future<void> _jumpToMessage(String? id, {int depth = 0}) async {
    if (id == null || !mounted) return;
    id = _groupLeadOf[id] ?? id;
    final idx = _visible.indexWhere((m) => m['id'] == id);
    if (idx < 0) {
      if (depth < 8 && !_noMoreOlder) {
        await _loadOlder();
        if (!mounted) return;
        return _jumpToMessage(id, depth: depth + 1);
      }
      _showSnack('That post was not found');
      return;
    }
    for (var attempt = 0; attempt < 10; attempt++) {
      final ctx = _msgKeys[id]?.currentContext;
      if (ctx != null) {
        await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), alignment: 0.4, curve: Curves.easeOut);
        _flash(id);
        return;
      }
      if (!_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      final est = (max * idx / math.max(1, _visible.length)).clamp(0.0, max).toDouble();
      _scrollController.jumpTo(est);
      await Future.delayed(const Duration(milliseconds: 60));
      if (!mounted) return;
    }
  }

  void _flash(String id) {
    setState(() => _highlightId = id);
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _highlightId = null);
    });
  }

  // ═══════════════════════════════════════════════════════════════════════
  // COMPOSER STATE
  // ═══════════════════════════════════════════════════════════════════════
  void _onComposerChanged() {
    final text = _messageController.text;
    final sel = _messageController.selection;
    final has = text.trim().isNotEmpty;
    final hasSel = sel.isValid && !sel.isCollapsed;
    if (has != _hasText || hasSel != _hasSelection) {
      setState(() {
        _hasText = has;
        _hasSelection = hasSel;
      });
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // POSTING (admins only)
  // ═══════════════════════════════════════════════════════════════════════
  Future<String?> _postMessage(Map<String, dynamic> data,
      {DateTime? scheduleAt, bool silent = false, bool system = false}) async {
    final me = _me;
    if (me == null) return null;
    if (!system) {
      final remote = Provider.of<AppRemoteConfigService>(context, listen: false);
      if (remote.isBanned || remote.messagingRestricted || !remote.featureAllowed('messaging_enabled')) {
        _showSnack(remote.isBanned ? 'This account is currently banned.' : remote.messagingRestricted ? 'Messaging is restricted for this account.' : 'Messaging is temporarily disabled by Luma.');
        return null;
      }
      final type = (data['media_type'] ?? data['type'] ?? 'text').toString();
      if (!remote.featureAllowed('media_uploads_enabled') &&
          const {'image', 'video', 'audio', 'voice', 'file', 'gif', 'sticker'}.contains(type)) {
        _showSnack('Media uploads are temporarily disabled by Luma.');
        return null;
      }
    }
    if (!system && !_can('post')) {
      _showSnack(_isAdmin ? 'You do not have permission to post' : 'Only admins can post in this channel');
      return null;
    }
    if (system && !_isAdmin) return null;
    final silentPost = silent || _settings['silent_default'] == true;
    final msgId = const Uuid().v4();
    final payload = <String, dynamic>{
      'id': msgId,
      'sender_id': me,
      'created_at': scheduleAt != null ? Timestamp.fromDate(scheduleAt) : FieldValue.serverTimestamp(),
      if (scheduleAt != null) 'scheduled_at': Timestamp.fromDate(scheduleAt),
      'views': 0,
      'is_read': true,
      'sent_to_fcm': system || silentPost || scheduleAt != null,
      if (silentPost) 'is_silent': true,
      if (!system && _signaturesEnabled) 'signature': _mySignature,
      ...data,
    };
    // Not awaited: the local snapshot shows the post immediately (works offline too).
    _msgs.doc(msgId).set(payload).then((_) {
      if (!system && !silentPost && scheduleAt == null) {
        unawaited(NotificationApiService.notifyMessage(chatId: widget.channelId, messageId: msgId));
      }
    }).catchError((e) {
      _showSnack('Post failed: $e');
    });
    if (scheduleAt == null) {
      _chatRef.update({
        'last_message': _stripFormatting(_previewOf(payload)).replaceAll(RegExp(r'\[\[lumaemoji:[^\]]+\]\]'), '✨'),
        'last_message_at': FieldValue.serverTimestamp(),
        'last_message_sender_id': me,
      }).catchError((_) {});
    }
    if (!_atBottom && scheduleAt == null) Future.delayed(const Duration(milliseconds: 200), _scrollToBottom);
    return msgId;
  }

  Future<void> _sendPost({bool silent = false, DateTime? scheduleAt}) async {
    final raw = _messageController.text;
    final text = raw.trim();
    if (text.isEmpty) return;
    final lead = raw.length - raw.trimLeft().length;
    final ents = _messageController.entities(lead, text.length);
    if (_editingId != null) {
      await _commitEdit(text, ents);
      return;
    }
    _messageController.clear();
    final emojiAssets = await resolveCustomEmojiAssetsForText(text);
    if (isCustomEmojiOnlyText(text)) {
      final token = RegExp(r'\[\[lumaemoji:[^\]]+\]\]').firstMatch(text)?.group(0);
      final url = token == null ? null : emojiAssets[token];
      if (token != null && url != null && url.isNotEmpty) {
        final emojiId = await _postMessage({'type': 'custom_emoji', 'media_type': 'custom_emoji', 'media_url': url, 'custom_emoji_token': token}, silent: silent, scheduleAt: scheduleAt);
        if (emojiId != null && scheduleAt != null) _showSnack('Post scheduled for ${DateFormat('MMM d, HH:mm').format(scheduleAt)}');
        return;
      }
    }
    final id = await _postMessage(
      {'text': text, 'type': 'text', 'media_type': 'text', 'entities': ents, if (emojiAssets.isNotEmpty) 'custom_emoji_assets': emojiAssets},
      silent: silent,
      scheduleAt: scheduleAt,
    );
    if (id != null && scheduleAt != null) {
      _showSnack('Post scheduled for ${DateFormat('MMM d, HH:mm').format(scheduleAt)}');
    }
  }

  Future<void> _commitEdit(String text, List<Map<String, dynamic>> ents) async {
    final id = _editingId;
    if (id == null) return;
    _messageController.clear();
    setState(() => _editingId = null);
    try {
      await _msgDoc(id).update({'text': text, 'entities': ents, 'edited': true, 'edited_at': FieldValue.serverTimestamp()});
      _writeAdminLog(widget.channelId, _me, 'edit_post', target: id);
      if (_visible.isNotEmpty && _visible.first['id'] == id) {
        _chatRef.update({'last_message': _stripFormatting(text).replaceAll(RegExp(r'\[\[lumaemoji:[^\]]+\]\]'), '✨')}).catchError((_) {});
      }
      _syncOlder(id);
    } catch (e) {
      _showSnack('Edit failed: $e');
    }
  }

  void _startEdit(Map<String, dynamic> m) {
    final text = (m['text'] ?? '').toString();
    setState(() => _editingId = m['id'].toString());
    // New-style posts carry entities; old ones had ** / __ markers: show them as real formatting.
    if (m['entities'] is List) {
      _messageController.setFormatted(text, _spansFromEntities(m['entities'], text.length));
    } else {
      _messageController.setLegacy(text);
    }
    _messageFocus.requestFocus();
  }

  void _cancelEdit() {
    _messageController.clear();
    setState(() => _editingId = null);
  }

  Future<void> _sendSticker(String url) async {
    final id = await _postMessage({'type': 'sticker', 'media_type': 'sticker', 'media_url': url});
    if (id != null && mounted) setState(() => _activePanel = null);
  }

  Future<void> _sendGif(String url) async {
    final id = await _postMessage({'type': 'gif', 'media_type': 'gif', 'media_url': url});
    if (id != null && mounted) setState(() => _activePanel = null);
  }

  /// One selected item posts as a photo/video. Several items post as ONE album
  /// post (type `album`, items in `album_items`) so they share a single footer,
  /// reactions and comments. `media_url` holds the first item for older readers.
  Future<void> _sendAssets(List<AssetEntity> assets) async {
    final limit = _isMePremium ? (5 * 1024 * 1024 * 1024) : (200 * 1024 * 1024);
    final uploaded = <Map<String, dynamic>>[];
    var failed = 0;
    for (var i = 0; i < assets.length; i++) {
      final a = assets[i];
      try {
        final file = await a.file;
        if (file == null) {
          failed++;
          continue;
        }
        final size = await file.length();
        if (size > limit) {
          _showSnack(_isMePremium ? 'Max 5GB' : 'Upgrade to Premium for >200MB');
          failed++;
          continue;
        }
        final isVideo = a.type == AssetType.video;
        _showSnack('Uploading ${i + 1}/${assets.length}...');
        final url = isVideo
            ? await CloudinaryService.uploadVideo(file, 'luma/channels')
            : await CloudinaryService.uploadImage(file, 'luma/channels');
        if (url == null) {
          failed++;
          continue;
        }
        uploaded.add({'url': url, 'type': isVideo ? 'video' : 'image'});
      } catch (_) {
        failed++;
      }
    }
    if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
    if (uploaded.isEmpty) {
      _showSnack('Upload failed');
      return;
    }
    if (uploaded.length == 1) {
      final it = uploaded.first;
      await _postMessage({'type': it['type'], 'media_type': it['type'], 'media_url': it['url']});
    } else {
      for (var i = 0; i < uploaded.length; i += _kAlbumMax) {
        final chunk = uploaded.sublist(i, math.min(i + _kAlbumMax, uploaded.length));
        if (chunk.length == 1) {
          final it = chunk.first;
          await _postMessage({'type': it['type'], 'media_type': it['type'], 'media_url': it['url']});
        } else {
          await _postMessage({
            'type': 'album',
            'media_type': 'album',
            'media_url': chunk.first['url'],
            'album_items': chunk,
          });
        }
      }
    }
    if (failed > 0) _showSnack('$failed item${failed == 1 ? '' : 's'} failed to upload');
  }

  Future<void> _pickFromCamera({bool closeSheet = false}) async {
    try {
      if (closeSheet) {
        Navigator.pop(context);
        await Future.delayed(const Duration(milliseconds: 300));
      }
      final XFile? photo = await _picker.pickImage(source: ImageSource.camera);
      if (photo == null || !mounted) return;
      await _editFilesAndSend([_EdSrc.file(File(photo.path))]);
    } catch (e) {
      _showSnack('Camera error: $e');
    }
  }

  Future<void> _editFilesAndSend(List<_EdSrc> srcs) async {
    final res = await Navigator.push<List<_EditedMedia>>(
      context,
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _MediaEditorScreen(sources: srcs)),
    );
    if (res == null || res.isEmpty || !mounted) return;
    await _sendEdited(res);
  }

  /// Opens the photo/video editor for gallery assets, then posts the result.
  Future<void> _openEditor(List<AssetEntity> assets, int start) async {
    if (assets.isEmpty) return;
    final res = await Navigator.push<List<_EditedMedia>>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _MediaEditorScreen(sources: [for (final a in assets) _EdSrc.asset(a)], initialIndex: start),
      ),
    );
    if (res == null || res.isEmpty || !mounted) return;
    _selectedAssets.clear();
    Navigator.pop(context); // close the attachment sheet
    await _sendEdited(res);
  }

  /// Uploads edited media. Several items become one album post (or separate posts if the
  /// editor's "Separate posts" was chosen). The first caption becomes the post text.
  Future<void> _sendEdited(List<_EditedMedia> list) async {
    if (list.isEmpty) return;
    final limit = _isMePremium ? (5 * 1024 * 1024 * 1024) : (200 * 1024 * 1024);
    final items = <Map<String, dynamic>>[];
    final caps = <String>[];
    var failed = 0;
    for (var i = 0; i < list.length; i++) {
      final e = list[i];
      try {
        final size = await e.file.length();
        if (size > limit) {
          _showSnack(_isMePremium ? 'Max 5GB' : 'Upgrade to Premium for >200MB');
          failed++;
          continue;
        }
        _showSnack('Uploading ${i + 1}/${list.length}...');
        var url = e.isVideo
            ? await CloudinaryService.uploadVideo(e.file, 'luma/channels')
            : await CloudinaryService.uploadImage(e.file, 'luma/channels');
        if (url == null) {
          failed++;
          continue;
        }
        if (e.isVideo) {
          final t = _videoTransform(e.trimStart, e.trimEnd, e.mute, turns: e.turns, look: e.look);
          if (t.isNotEmpty) url = _cldInsert(url, t);
        }
        items.add({
          'url': url,
          'type': e.isVideo ? 'video' : 'image',
          if (e.width > 0) 'width': e.width,
          if (e.height > 0) 'height': e.height,
        });
        caps.add(e.caption.trim());
      } catch (_) {
        failed++;
      }
    }
    if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
    if (items.isEmpty) {
      _showSnack('Upload failed');
      return;
    }
    final asAlbum = list.first.album && items.length > 1;
    if (!asAlbum) {
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        await _postMessage({
          'type': it['type'],
          'media_type': it['type'],
          'media_url': it['url'],
          if (caps[i].isNotEmpty) 'text': caps[i],
          'entities': <Map<String, dynamic>>[],
        });
      }
    } else {
      for (var i = 0; i < items.length; i += _kAlbumMax) {
        final end = math.min(i + _kAlbumMax, items.length);
        final chunk = items.sublist(i, end);
        final cap = caps.sublist(i, end).firstWhere((c) => c.isNotEmpty, orElse: () => '');
        if (chunk.length == 1) {
          await _postMessage({
            'type': chunk.first['type'],
            'media_type': chunk.first['type'],
            'media_url': chunk.first['url'],
            if (cap.isNotEmpty) 'text': cap,
            'entities': <Map<String, dynamic>>[],
          });
        } else {
          await _postMessage({
            'type': 'album',
            'media_type': 'album',
            'media_url': chunk.first['url'],
            'album_items': chunk,
            if (cap.isNotEmpty) 'text': cap,
            'entities': <Map<String, dynamic>>[],
          });
        }
      }
    }
    if (failed > 0) _showSnack('$failed item${failed == 1 ? '' : 's'} failed to upload');
  }

  Future<void> _uploadAndSendFile(File file, String name) async {
    _showSnack('Uploading file...');
    final url = await CloudinaryService.uploadFile(file, 'luma/channel_files');
    if (url != null) {
      if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
      await _postMessage({'type': 'file', 'media_type': 'file', 'media_url': url, 'file_name': name});
    } else {
      _showSnack('Upload failed');
    }
  }

  // ─── Location ───
  Future<void> _sendLocation(Position p) async {
    await _postMessage({
      'type': 'location',
      'media_type': 'location',
      'latitude': p.latitude,
      'longitude': p.longitude,
      'accuracy': p.accuracy,
    });
  }

  Future<void> _shareLive(Position p, Duration d) async {
    final until = DateTime.now().add(d);
    final id = await _postMessage({
      'type': 'live_location',
      'media_type': 'live_location',
      'latitude': p.latitude,
      'longitude': p.longitude,
      'accuracy': p.accuracy,
      'live_until': Timestamp.fromDate(until),
    });
    if (id != null) {
      _startLive(id, until);
      _showSnack('Sharing live location while the app is open');
    }
  }

  void _startLive(String msgId, DateTime until) {
    _stopLive();
    final remaining = until.difference(DateTime.now());
    if (remaining.isNegative) return;
    _liveMsgId = msgId;
    _liveSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 10),
    ).listen((p) {
      _msgDoc(msgId).update({
        'latitude': p.latitude,
        'longitude': p.longitude,
        'accuracy': p.accuracy,
        'live_updated_at': FieldValue.serverTimestamp(),
      }).catchError((_) {});
    }, onError: (_) {});
    _liveTimer = Timer(remaining, _stopLive);
  }

  void _stopLive() {
    _liveSub?.cancel();
    _liveSub = null;
    _liveTimer?.cancel();
    _liveTimer = null;
    final id = _liveMsgId;
    _liveMsgId = null;
    if (id != null) {
      _msgDoc(id).update({'live_ended': true}).catchError((_) {});
    }
  }

  // ─── Silent / scheduled sending ───
  void _showSendOptions() {
    if (!_hasText) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: isDark ? const Color(0xFF17212B) : Colors.white, borderRadius: BorderRadius.circular(20)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 6),
              _menuTile(Icons.notifications_off_outlined, 'Send without sound', () {
                Navigator.pop(ctx);
                _sendPost(silent: true);
              }),
              _menuTile(Icons.schedule, 'Schedule post', () {
                Navigator.pop(ctx);
                _pickScheduleTime();
              }),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickScheduleTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 5))));
    if (time == null) return;
    final at = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!at.isAfter(DateTime.now())) {
      _showSnack('Pick a time in the future');
      return;
    }
    _sendPost(scheduleAt: at);
  }

  void _showScheduledList() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(10),
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.6),
          decoration: BoxDecoration(color: isDark ? const Color(0xFF17212B) : Colors.white, borderRadius: BorderRadius.circular(20)),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 10),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text('Scheduled posts', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              if (_scheduled.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No scheduled posts'))),
              for (final m in _scheduled)
                ListTile(
                  leading: const Icon(Icons.schedule, color: _kAccent),
                  title: Text(_stripFormatting(_previewOf(m)), maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(DateFormat('MMM d, HH:mm').format((m['scheduled_at'] as Timestamp).toDate())),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Send now',
                      icon: const Icon(Icons.send, size: 20, color: _kAccent),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _sendScheduledNow(m);
                      },
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _deletePost(m['id'].toString());
                      },
                    ),
                  ]),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sendScheduledNow(Map<String, dynamic> m) async {
    final id = m['id'].toString();
    try {
      await _msgDoc(id).update({
        'created_at': FieldValue.serverTimestamp(),
        'scheduled_at': FieldValue.delete(),
      });
      _chatRef.update({
        'last_message': _stripFormatting(_previewOf(m)),
        'last_message_at': FieldValue.serverTimestamp(),
      }).catchError((_) {});
    } catch (e) {
      _showSnack('Could not send: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // VOICE POSTS
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _startRecording() async {
    if (_isRecording || _recStarting || !_can('post')) return;
    _recStarting = true;
    _recFinishEarly = false;
    try {
      final mic = await Permission.microphone.request();
      if (!mic.isGranted) {
        _showSnack('Microphone permission is required');
        _recStarting = false;
        return;
      }
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _audioRecorder.start(path);
      HapticFeedback.mediumImpact();
      _ampSamples.clear();
      _ampSupported = true;
      _recStart = DateTime.now();
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _recSeconds = 0;
        _recCancel = false;
        _recLocked = false;
      });
      _ampTimer?.cancel();
      _ampTimer = Timer.periodic(const Duration(milliseconds: 90), (_) async {
        if (!_isRecording) return;
        final a = await _audioRecorder.amplitude();
        double v;
        if (a == null) {
          // The native recorder gives no amplitude: animate a natural-looking wave instead.
          _ampSupported = false;
          _synthPrev = _c01(_synthPrev * 0.45 + _rnd.nextDouble() * 0.75 + 0.05);
          v = math.max(0.12, _synthPrev);
        } else {
          v = math.sqrt(_c01(a / 32767.0));
        }
        _ampSamples.add(v);
        if (mounted) setState(() {});
      });
    } catch (e) {
      _showSnack('Could not start recording: $e');
    } finally {
      _recStarting = false;
    }
    if (_recFinishEarly) {
      _recFinishEarly = false;
      await _finishRecording(cancel: true);
    }
  }

  List<int>? _buildWaveform() {
    if (_ampSamples.length < 8) {
      return _seedWave('rec${DateTime.now().millisecondsSinceEpoch}').map((e) => (e * 31).round()).toList();
    }
    const bars = 40;
    final out = <int>[];
    for (var i = 0; i < bars; i++) {
      final a = (i * _ampSamples.length / bars).floor();
      final b = math.max(a + 1, ((i + 1) * _ampSamples.length / bars).floor());
      var peak = 0.0;
      for (var j = a; j < b && j < _ampSamples.length; j++) {
        peak = math.max(peak, _ampSamples[j]);
      }
      out.add((peak * 31).round());
    }
    return out;
  }

  Future<void> _finishRecording({required bool cancel}) async {
    if (_recStarting) {
      _recFinishEarly = true;
      return;
    }
    if (!_isRecording) return;
    _ampTimer?.cancel();
    final ms = _recStart == null ? 0 : DateTime.now().difference(_recStart!).inMilliseconds;
    final wave = _buildWaveform();
    setState(() {
      _isRecording = false;
      _recCancel = false;
      _recLocked = false;
    });
    if (cancel || ms < 800) {
      await _audioRecorder.cancel();
      if (!cancel) _showSnack('Hold to record, release to send');
      return;
    }
    final path = await _audioRecorder.stop();
    if (path == null) return;
    _showSnack('Uploading voice message...');
    final url = await CloudinaryService.uploadAudio(File(path), 'luma/voices');
    if (url == null) {
      _showSnack('Upload failed');
      return;
    }
    if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
    await _postMessage({
      'type': 'audio',
      'media_type': 'audio',
      'media_url': url,
      'duration': math.max(1, (ms / 1000).round()),
      if (wave != null) 'waveform': wave,
    });
  }

  // ═══════════════════════════════════════════════════════════════════════
  // AUDIO PLAYBACK / DOWNLOADS
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _togglePlay(Map<String, dynamic> m) async {
    final id = m['id'].toString();
    final url = m['media_url']?.toString();
    if (url == null) return;
    try {
      if (_loadedAudioId == id) {
        if (_audioPlayer.processingState == ProcessingState.completed) {
          await _audioPlayer.seek(Duration.zero);
          _audioPlayer.play();
        } else if (_audioPlayer.playing) {
          await _audioPlayer.pause();
        } else {
          _audioPlayer.play();
        }
        return;
      }
      setState(() => _loadedAudioId = id);
      await _audioPlayer.setUrl(url);
      _audioPlayer.play();
    } catch (e) {
      _showSnack('Playback failed: $e');
      if (mounted) setState(() => _loadedAudioId = null);
    }
  }

  void _seekAudio(Map<String, dynamic> m, double frac, Duration total) {
    if (_loadedAudioId != m['id'].toString() || total == Duration.zero) {
      _togglePlay(m);
      return;
    }
    _audioPlayer.seek(Duration(milliseconds: (total.inMilliseconds * _c01(frac)).round()));
  }

  Future<String?> _download(String url, {required String ext, String? fileName}) async {
    final cached = _localCache[url];
    if (cached != null && File(cached).existsSync()) return cached;

    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/luma_downloads');
    if (!folder.existsSync()) folder.createSync(recursive: true);
    final safe = (fileName != null && fileName.isNotEmpty)
        ? fileName.replaceAll(RegExp(r'[^\w\.\- ]'), '_')
        : 'luma.$ext';
    final path = '${folder.path}/${url.hashCode.abs()}_$safe';
    final f = File(path);
    if (f.existsSync()) {
      _localCache[url] = path;
      return path;
    }

    final progress = ValueNotifier<double?>(null);
    var dialogShown = false;
    if (mounted) {
      dialogShown = true;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          content: ValueListenableBuilder<double?>(
            valueListenable: progress,
            builder: (_, v, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(v == null ? 'Downloading…' : 'Downloading… ${(v * 100).round()}%'),
                const SizedBox(height: 14),
                LinearProgressIndicator(value: v),
              ],
            ),
          ),
        ),
      );
    }
    final client = http.Client();
    try {
      final res = await client.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      final total = res.contentLength ?? 0;
      final sink = f.openWrite();
      var got = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) progress.value = got / total;
      }
      await sink.close();
      _localCache[url] = path;
      return path;
    } catch (e) {
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close();
      if (dialogShown && mounted) Navigator.of(context, rootNavigator: true).pop();
      progress.dispose();
    }
  }

  /// Files and audio: download, then open with the system handler.
  /// Photos, videos, GIFs and albums open in the in-app viewer instead.
  Future<void> _openMedia(Map<String, dynamic> m) async {
    final type = (m['type'] ?? '').toString();
    if (type == 'image' || type == 'video' || type == 'gif' || type == 'album') {
      _openViewer(m);
      return;
    }
    final url = m['media_url']?.toString();
    if (url == null) return;
    final ext = type == 'audio' ? 'm4a' : 'bin';
    try {
      final path = await _download(url, ext: ext, fileName: m['file_name']?.toString());
      if (path == null || !mounted) return;
      await OpenFilex.open(path);
    } catch (e) {
      _showSnack('Download failed: $e');
    }
  }

  Future<void> _openViewer(Map<String, dynamic> m, {int index = 0}) async {
    final items = _mediaItemsOf(m);
    if (items.isEmpty) return;
    final who = (m['signature'] ?? '').toString();
    final subtitle = [if (who.isNotEmpty) who, DateFormat('MMM d, HH:mm').format(_msgTime(m))].join(' · ');
    final res = await Navigator.push<String>(
      context,
      PageRouteBuilder<String>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, __, ___) => _MediaViewerScreen(
          items: items,
          initialIndex: index.clamp(0, items.length - 1),
          caption: (m['text'] ?? '').toString(),
          subtitle: subtitle,
          commentsEnabled: _commentsEnabled,
          canSave: !_protected,
          canForward: !_protected,
          canSetPersonalWallpaper: _chWallpaper.isEmpty,
          canSetChannelWallpaper: _can('change_info'),
        ),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      ),
    );
    if (!mounted || res == null) return;
    if (res == 'forward') {
      _forwardMessages([m]);
    } else if (res == 'jump') {
      _jumpToMessage(m['id']?.toString());
    } else if (res == 'comments') {
      _openComments(m);
    } else if (res.startsWith('wp_me:')) {
      await _setWallpaper(res.substring(6));
      _showSnack('Wallpaper set');
    } else if (res.startsWith('wp_all:')) {
      await _setChannelWallpaper(res.substring(7));
    }
  }

  Future<void> _saveFromPost(Map<String, dynamic> m) async {
    final items = _mediaItemsOf(m);
    if (items.isEmpty) return;
    String? err;
    for (var i = 0; i < items.length; i++) {
      _showSnack(items.length > 1 ? 'Saving ${i + 1}/${items.length}…' : 'Saving…');
      err = await _saveMediaToGallery(items[i].url, items[i].isVideo);
      if (err != null) break;
    }
    _showSnack(err ?? (items.length > 1 ? 'Saved ${items.length} items to gallery' : 'Saved to gallery'));
  }

  // ═══════════════════════════════════════════════════════════════════════
  // POST ACTIONS
  // ═══════════════════════════════════════════════════════════════════════
  Map<String, dynamic>? _findMessage(String? id) {
    if (id == null) return null;
    for (final m in _visible) {
      if (m['id'] == id) return m;
    }
    return null;
  }

  Future<void> _toggleReaction(Map<String, dynamic> m, String emoji) async {
    final me = _me;
    if (me == null || !_reactionsEnabled) return;
    if (!_isMember) {
      _showSnack('Join the channel to react');
      return;
    }
    HapticFeedback.selectionClick();
    final id = m['id'].toString();
    final r = m['reactions'];
    final has = r is Map && r[emoji] is List && (r[emoji] as List).contains(me);
    final allowed = _allowedReactions;
    if (!has && allowed.isNotEmpty && !allowed.contains(emoji)) {
      _showSnack('This reaction is not allowed in this channel');
      return;
    }
    try {
      await _msgDoc(id).update(<Object, Object?>{
        FieldPath(['reactions', emoji]): has ? FieldValue.arrayRemove([me]) : FieldValue.arrayUnion([me]),
      });
      _syncOlder(id);
    } catch (e) {
      _showSnack('Could not react: $e');
    }
  }

  Future<void> _pinPost(Map<String, dynamic> m) async {
    final id = m['id'].toString();
    try {
      await _pinsRef.doc(id).set({
        'message_id': id,
        'pinned_at': FieldValue.serverTimestamp(),
        'pinned_by': _me,
        'preview': _stripFormatting(_previewOf(m)),
      });
      await _postMessage({
        'type': 'system',
        'media_type': 'system',
        'content': 'A post was pinned',
        'system_kind': 'pin',
        'target_id': id,
      }, system: true);
      _writeAdminLog(widget.channelId, _me, 'pin_post', target: id);
    } catch (e) {
      _showSnack('Could not pin: $e');
    }
  }

  Future<void> _unpin(String messageId) async {
    try {
      await _pinsRef.doc(messageId).delete();
      _writeAdminLog(widget.channelId, _me, 'unpin_post', target: messageId);
    } catch (e) {
      _showSnack('Could not unpin: $e');
    }
  }

  Future<bool> _confirm(String title, String body, {String action = 'Delete'}) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action, style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    return r == true;
  }

  /// Soft-deletes the post (keeps the doc so old clients/pins don't break) and
  /// removes its comments in the same atomic batch.
  Future<void> _deletePost(String id) async {
    try {
      final batch = FirebaseFirestore.instance.batch();
      try {
        final cs = await _msgDoc(id).collection('comments').limit(450).get().timeout(const Duration(seconds: 10));
        for (final c in cs.docs) {
          batch.delete(c.reference);
        }
      } catch (_) {}
      batch.update(_msgDoc(id), {'deleted_for_everyone': true, 'text': 'Deleted', 'comments_count': 0});
      await batch.commit();
      if (_pins.any((p) => p['message_id'] == id)) await _unpin(id);
      _writeAdminLog(widget.channelId, _me, 'delete_post', target: id);
      _syncOlder(id);
    } catch (e) {
      _showSnack('Delete failed: $e');
    }
  }

  // ─── Forward ───
  Future<List<_ChatChoice>> _loadForwardTargets() async {
    final me = _me;
    if (me == null) return [];
    final snap = await FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: me)
        .limit(50)
        .get()
        .timeout(const Duration(seconds: 15));
    final futures = snap.docs.map((d) async {
      final data = d.data();
      var title = (data['name'] ?? data['group_name'] ?? '').toString();
      String? avatar = (data['avatar_url'] ?? data['photo_url'])?.toString();
      final parts = (data['participants'] as List?)?.map((e) => e.toString()).toList() ?? [];
      if (title.isEmpty && parts.length == 2) {
        final other = parts.firstWhere((p) => p != me, orElse: () => '');
        if (other.isNotEmpty) {
          try {
            final u = await FirebaseFirestore.instance.collection('users').doc(other).get();
            title = (u.data()?[_kUserNameField] ?? '').toString();
            avatar = u.data()?[_kUserAvatarField]?.toString();
          } catch (_) {}
        }
      }
      if (title.isEmpty) title = 'Chat';
      return _ChatChoice(id: d.id, title: title, avatar: avatar);
    });
    return Future.wait(futures);
  }

  Map<String, dynamic> _forwardPayload(Map<String, dynamic> m) {
    const keep = [
      'type', 'media_type', 'text', 'media_url', 'file_name', 'duration', 'waveform',
      'latitude', 'longitude', 'accuracy', 'album_items', 'entities',
    ];
    final out = <String, dynamic>{};
    for (final k in keep) {
      if (m[k] != null) out[k] = m[k];
    }
    if (out['type'] == 'live_location') out['type'] = 'location';
    if (out['media_type'] == 'live_location') out['media_type'] = 'location';
    out['forwarded_from'] = m['forwarded_from'] ?? _name;
    out['forwarded_from_id'] = m['forwarded_from_id'] ?? widget.channelId;
    return out;
  }

  Future<void> _forwardMessages(List<Map<String, dynamic>> msgs) async {
    final me = _me;
    if (me == null) return;
    final list = msgs.where((m) => m['type'] != 'system').toList();
    if (list.isEmpty) return;
    list.sort((a, b) => _msgTime(a).compareTo(_msgTime(b)));
    final targets = await showModalBottomSheet<List<_ChatChoice>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ForwardPicker(loader: _loadForwardTargets),
    );
    if (targets == null || targets.isEmpty || !mounted) return;
    try {
      final batch = FirebaseFirestore.instance.batch();
      for (final t in targets) {
        final chatRef = FirebaseFirestore.instance.collection('chats').doc(t.id);
        for (final m in list) {
          final newId = const Uuid().v4();
          batch.set(chatRef.collection('messages').doc(newId), {
            'id': newId,
            'sender_id': me,
            'created_at': FieldValue.serverTimestamp(),
            'is_read': false,
            'read_by': [me],
            'delivered_to': [me],
            ..._forwardPayload(m),
          });
        }
        batch.update(chatRef, {
          'last_message': _stripFormatting(_previewOf(_forwardPayload(list.last))),
          'last_message_at': FieldValue.serverTimestamp(),
          'last_message_sender_id': me,
        });
      }
      await batch.commit();
      _showSnack('Forwarded to ${targets.length} chat${targets.length == 1 ? '' : 's'}');
      if (mounted && _multiSelectMode) {
        setState(() {
          _multiSelectMode = false;
          _selectedIds.clear();
        });
      }
    } catch (e) {
      _showSnack('Forward failed: $e');
    }
  }

  // ─── Subscription actions ───
  Future<void> _toggleMute() async {
    final me = _me;
    if (me == null) return;
    try {
      await _chatRef.update({'muted_for': _isMuted ? FieldValue.arrayRemove([me]) : FieldValue.arrayUnion([me])});
    } catch (e) {
      _showSnack('Could not update notifications: $e');
    }
  }

  Future<void> _joinChannel() async {
    final me = _me;
    if (me == null) return;
    if (_isBanned) {
      _showSnack('You were removed from this channel by an admin');
      return;
    }
    try {
      await _chatRef.update(<Object, Object?>{
        'participants': FieldValue.arrayUnion([me]),
        FieldPath(['participants_data', me, 'role']): 'subscriber',
      });
    } catch (e) {
      _showSnack('Could not join: $e');
    }
  }

  Future<void> _leaveChannel() async {
    final me = _me;
    if (me == null) return;
    if (_isOwner) {
      _showSnack('Owners cannot leave. Transfer ownership first.');
      return;
    }
    final ok = await _confirm('Leave channel?', 'You will stop receiving posts from $_name.', action: 'Leave');
    if (!ok) return;
    try {
      await _chatRef.update(<Object, Object?>{
        'participants': FieldValue.arrayRemove([me]),
        FieldPath(['participants_data', me]): FieldValue.delete(),
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      _showSnack('Could not leave: $e');
    }
  }

  Future<void> _clearHistory() async {
    final ok = await _confirm('Clear history?', 'Posts are removed from this screen on this device only.', action: 'Clear');
    if (!ok) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('chclr_${widget.channelId}', now);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _clearedMs = now;
      _lastReadMs = now;
      _refreshVisible();
    });
  }

  // ═══════════════════════════════════════════════════════════════════════
  // LOADERS / HELPERS
  // ═══════════════════════════════════════════════════════════════════════
  Future<List<AssetEntity>> _loadAssets(RequestType type, {int size = 90}) async {
    final ps = await PhotoManager.requestPermissionExtend().timeout(const Duration(seconds: 45));
    if (!ps.hasAccess) throw Exception('Permission denied');
    final paths = await PhotoManager.getAssetPathList(type: type, onlyAll: true).timeout(const Duration(seconds: 20));
    if (paths.isEmpty) return [];
    return paths.first.getAssetListPaged(page: 0, size: size).timeout(const Duration(seconds: 20));
  }

  void _showSnack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(LumaToast.friendlyError(s))));
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final topInset = MediaQuery.of(context).padding.top + 62;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(62),
        child: _buildHeader(theme, isDark),
      ),
      body: Stack(
        children: [
          _wallpaperLayer(isDark),
          Padding(
            padding: EdgeInsets.only(top: topInset),
            child: Column(
              children: [
                if (_pins.isNotEmpty && !_channelMissing) _buildPinnedBar(theme, isDark),
                Expanded(child: _buildListArea(theme, isDark)),
                if (!_channelMissing) _buildBottomArea(theme, isDark),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Wallpaper ───
  Widget _wallpaperLayer(bool isDark) {
    final w = _effectiveWallpaper;
    if (w == null || w.isEmpty) return const SizedBox.shrink();
    try {
      if (w.startsWith('color:')) {
        return Positioned.fill(child: ColoredBox(color: Color(int.parse(w.substring(6), radix: 16))));
      }
      if (w.startsWith('grad:')) {
        final cols = w.substring(5).split(',').map((h) => Color(int.parse(h, radix: 16))).toList();
        if (cols.length >= 2) {
          return Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: cols),
              ),
            ),
          );
        }
        return const SizedBox.shrink();
      }
    } catch (_) {
      return const SizedBox.shrink();
    }
    return Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CachedNetworkImage(imageUrl: w, fit: BoxFit.cover, errorWidget: (_, __, ___) => const SizedBox.shrink()),
          ColoredBox(color: Colors.black.withOpacity(isDark ? 0.35 : 0.06)),
        ],
      ),
    );
  }

  // ─── Header ───
  BoxDecoration _headerDecoration(bool isDark, {double radius = 24}) => BoxDecoration(
        color: isDark ? const Color(0xFF1F2C34) : Colors.white,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 6, offset: const Offset(0, 2))],
      );

  Widget _headerCircle({required IconData icon, required VoidCallback onTap, required String tooltip}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1F2C34) : Colors.white,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 6, offset: const Offset(0, 2))],
        ),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Center(child: Icon(icon, color: theme.colorScheme.onSurface, size: 22)),
          ),
        ),
      ),
    );
  }

  /// Telegram-style info modal. Subscribers and admins get different content.
  void _openChannelInfo() {
    final me = _me;
    if (me == null || _channelMissing) return;
    FocusScope.of(context).unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ChannelInfoSheet(
        channelId: widget.channelId,
        me: me,
        fallbackName: widget.channelName,
        fallbackAvatar: widget.channelAvatar,
        pinnedCount: _pins.length,
        scheduledCount: _scheduled.length,
        onOpenMedia: (tab) => _openSearch(tab: tab),
        onSearch: () => _openSearch(),
        onPinned: _showPinnedList,
        onScheduled: _showScheduledList,
        onPersonalWallpaper: _showWallpaperSheet,
        onChannelWallpaper: () => _showWallpaperSheet(forEveryone: true),
        onClearHistory: _clearHistory,
        onLeave: _leaveChannel,
      ),
    );
  }

  void _onBackPressed() {
    if (_activePanel != null) {
      setState(() => _activePanel = null);
      return;
    }
    if (_multiSelectMode) {
      setState(() {
        _multiSelectMode = false;
        _selectedIds.clear();
      });
      return;
    }
    Navigator.pop(context);
  }

  Widget _buildHeader(ThemeData theme, bool isDark) {
    final avatar = _avatar;
    final name = _name;
    final verified = _channel?['is_verified'] == true;
    final n = _subscriberCount;
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Row(
          children: [
            _headerCircle(
              icon: _multiSelectMode ? Icons.close : Icons.arrow_back,
              tooltip: _multiSelectMode ? 'Cancel selection' : 'Back',
              onTap: _onBackPressed,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                button: true,
                label: 'Channel info for $name',
                child: GestureDetector(
                  onTap: _channelMissing ? null : _openChannelInfo,
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.fromLTRB(4, 0, 12, 0),
                    decoration: _headerDecoration(isDark, radius: 26),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 19,
                          backgroundColor: _kAccent.withOpacity(0.15),
                          backgroundImage: avatar != null ? CachedNetworkImageProvider(avatar) : null,
                          child: avatar == null ? const Icon(Icons.campaign, color: _kAccent, size: 20) : null,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(children: [
                                Flexible(
                                  child: Text(
                                    name.isEmpty ? 'Channel' : name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: theme.colorScheme.onSurface, fontSize: 15, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                if (verified) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.verified, color: _kAccent, size: 14)),
                                if (_isMuted) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.notifications_off, size: 13, color: theme.colorScheme.onSurface.withOpacity(0.45))),
                              ]),
                              Text(
                                _channelMissing ? 'Unavailable' : (_channel == null ? '' : '$n subscriber${n == 1 ? '' : 's'}'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: theme.colorScheme.onSurface.withOpacity(0.55), fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _headerCircle(icon: Icons.search, tooltip: 'Search', onTap: () => _openSearch()),
            const SizedBox(width: 8),
            _headerCircle(icon: Icons.more_vert, tooltip: 'More', onTap: _showMoreMenu),
          ],
        ),
      ),
    );
  }

  // ─── Pinned bar ───
  Widget _buildPinnedBar(ThemeData theme, bool isDark) {
    final idx = _pinIndex.clamp(0, _pins.length - 1);
    final p = _pins[idx];
    final mid = p['message_id']?.toString();
    final msg = _findMessage(mid);
    final preview = msg != null ? _stripFormatting(_previewOf(msg)) : (p['preview'] ?? 'Pinned post').toString();
    final segs = math.min(_pins.length, 4);
    return GestureDetector(
      onTap: () {
        _jumpToMessage(mid);
        if (_pins.length > 1) setState(() => _pinIndex = (idx + 1) % _pins.length);
      },
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 4),
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: _headerDecoration(isDark, radius: 16),
        child: Row(
          children: [
            SizedBox(
              height: 32,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(segs, (i) {
                  final active = (idx % segs) == i;
                  return Container(
                    width: 3,
                    height: 28 / segs - 2,
                    margin: const EdgeInsets.symmetric(vertical: 1),
                    decoration: BoxDecoration(
                      color: active ? _kAccent : _kAccent.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _pins.length > 1 ? 'Pinned post #${idx + 1}' : 'Pinned post',
                    style: const TextStyle(color: _kAccent, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
            if (_can('pin'))
              IconButton(
                tooltip: 'Unpin',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => _unpin(mid ?? p['id'].toString()),
              )
            else
              const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.push_pin, size: 16, color: _kAccent)),
          ],
        ),
      ),
    );
  }

  // ─── Post list ───
  Widget _buildListArea(ThemeData theme, bool isDark) {
    final list = _visible;
    Widget body;
    if (_channelMissing) {
      body = Center(
        child: Container(
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(20),
          decoration: _headerDecoration(isDark, radius: 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.campaign_outlined, color: Colors.grey, size: 40),
              const SizedBox(height: 10),
              const Text('This channel is unavailable', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('It may have been deleted or made private.', textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.onSurface.withOpacity(0.6))),
              const SizedBox(height: 8),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Go back')),
            ],
          ),
        ),
      );
    } else if (_me == null) {
      body = const Center(child: Text('Please sign in again to use this channel'));
    } else if (_loadError != null && list.isEmpty) {
      body = Center(
        child: Container(
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(16),
          decoration: _headerDecoration(isDark, radius: 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.orange, size: 36),
              const SizedBox(height: 8),
              Text(_loadError!, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () {
                  _msgSub?.cancel();
                  _chanSub?.cancel();
                  _pinSub?.cancel();
                  setState(() {
                    _loadError = null;
                    _messagesLoaded = false;
                  });
                  _listenToChannel();
                  _listenToMessages();
                  _listenToPins();
                },
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    } else if (!_messagesLoaded) {
      body = const Center(child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)));
    } else if (list.isEmpty) {
      body = Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: _headerDecoration(isDark, radius: 18),
          child: Text(_isAdmin ? 'No posts yet. Write your first post 📣' : 'No posts yet'),
        ),
      );
    } else {
      body = ListView.builder(
        controller: _scrollController,
        reverse: true,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
        itemCount: list.length + 1,
        itemBuilder: (context, i) {
          if (i == list.length) {
            return _loadingOlder
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                  )
                : const SizedBox(height: 4);
          }
          return _buildItem(i, list, theme, isDark);
        },
      );
    }

    return Stack(
      children: [
        Positioned.fill(child: body),
        if (_unreadCount > 0 && !_atBottom)
          Positioned(
            top: 8,
            left: 0,
            right: 0,
            child: Center(
              child: Material(
                color: _kAccent,
                shape: const StadiumBorder(),
                elevation: 3,
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => _firstUnreadId != null ? _jumpToMessage(_firstUnreadId) : _scrollToBottom(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text(
                      '$_unreadCount new post${_unreadCount == 1 ? '' : 's'}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (_showFab)
          Positioned(
            right: 12,
            bottom: 12,
            child: Semantics(
              button: true,
              label: 'Jump to latest post',
              child: GestureDetector(
                onTap: _scrollToBottom,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1F2C34) : Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 6, offset: const Offset(0, 2))],
                      ),
                      child: Icon(Icons.keyboard_arrow_down, color: theme.colorScheme.onSurface, size: 28),
                    ),
                    if (_unreadCount > 0)
                      Positioned(
                        top: -6,
                        right: -4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: _kAccent, borderRadius: BorderRadius.circular(10)),
                          child: Text(
                            _unreadCount > 99 ? '99+' : '$_unreadCount',
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildItem(int i, List<Map<String, dynamic>> list, ThemeData theme, bool isDark) {
    var m = list[i];
    final id = m['id'].toString();
    // A photo/video that belongs to a grid is drawn inside the grid's lead post.
    final leadId = _groupLeadOf[id];
    if (leadId != null && leadId != id) return const SizedBox.shrink();
    final grp = _groups[id];
    if (grp != null) m = _groupMessage(m, grp);

    final older = i + 1 < list.length ? list[i + 1] : null;
    final t = _msgTime(m);
    final showDate = older == null || !_sameDay(t, _msgTime(older));
    final anchor = _dividerAnchorId;
    final showDivider = anchor != null && id == (_groupLeadOf[anchor] ?? anchor);
    final Widget body;
    if (m['type'] == 'system') {
      body = _systemRow(m, theme, isDark);
    } else if (_isLoose(m)) {
      body = _buildLoosePost(m, theme, isDark);
    } else {
      body = _buildPost(m, theme, isDark);
    }
    final shown = m;
    return KeyedSubtree(
      key: _keyFor(id),
      child: _ViewTracker(
        enabled: _shouldTrackView(shown),
        onViewed: () {
          for (final x in (grp ?? [shown])) {
            _countView(x);
          }
        },
        child: Column(
          children: [
            if (showDate) _dateChip(t, theme, isDark),
            if (showDivider) _unreadDivider(),
            body,
          ],
        ),
      ),
    );
  }

  Widget _dateChip(DateTime t, ThemeData theme, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xCC1F2C34) : Colors.white.withOpacity(0.85),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(_dayLabel(t), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface.withOpacity(0.75))),
        ),
      ),
    );
  }

  Widget _unreadDivider() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.symmetric(vertical: 5),
      color: _kAccent.withOpacity(0.14),
      child: Center(
        child: Text(
          '$_dividerCount new post${_dividerCount == 1 ? '' : 's'}',
          style: const TextStyle(color: _kAccent, fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _systemRow(Map<String, dynamic> m, ThemeData theme, bool isDark) {
    final text = (m['content'] ?? m['text'] ?? '').toString();
    final target = m['target_id']?.toString();
    final kind = m['system_kind']?.toString();
    return Center(
      child: GestureDetector(
        onTap: (kind == 'pin' && target != null) ? () => _jumpToMessage(target) : null,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xCC1F2C34) : Colors.white.withOpacity(0.85),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (kind == 'pin') const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.push_pin, size: 13, color: _kAccent)),
              Flexible(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurface.withOpacity(0.75)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // POST CARD (broadcast layout: full-bleed media, compact footer,
  // forward button beside the card — no left/right chat bubbles)
  // ═══════════════════════════════════════════════════════════════════════
  Widget _buildPost(Map<String, dynamic> m, ThemeData theme, bool isDark) {
    final id = m['id'].toString();
    final selected = _selectedIds.contains(id);
    final baseColor = isDark ? const Color(0xFF1F2C34) : Colors.white;
    var color = baseColor;
    if (selected) color = Color.alphaBlend(_kAccent.withOpacity(0.3), baseColor);
    if (_highlightId == id) color = Color.alphaBlend(_kAccent.withOpacity(0.35), baseColor);

    final pending = m['_pending'] == true;
    final reactions = m['reactions'];
    final hasReactions = _reactionsEnabled && reactions is Map && reactions.values.any((v) => v is List && v.isNotEmpty);
    final screenW = MediaQuery.of(context).size.width;
    final cardW = math.min(screenW - 16 - 46 - (_multiSelectMode ? 30 : 0), 520.0);
    final commentsCount = (m['comments_count'] as num?)?.toInt() ?? 0;
    final media = _mediaBlock(m);
    final forwarded = m['forwarded_from'] != null;

    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: cardW,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 2, offset: const Offset(0, 1))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (forwarded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _ForwardIcon(size: 14, color: _kAccent),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      'Forwarded from ${m['forwarded_from']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: _kAccent, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          if (media != null) Padding(padding: EdgeInsets.only(top: forwarded ? 4 : 0), child: media),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ..._inlineBlocks(m, theme, isDark),
                if (hasReactions) _reactionsRow(m),
                const SizedBox(height: 4),
                _postFooter(m, theme, hasReactions),
              ],
            ),
          ),
          if (_commentsEnabled && !pending) ...[
            Divider(height: 1, thickness: 0.6, color: theme.colorScheme.onSurface.withOpacity(0.08)),
            Semantics(
              button: true,
              label: commentsCount == 0 ? 'Leave a comment' : '$commentsCount comments',
              child: InkWell(
                onTap: () => _openComments(m),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Row(
                    children: [
                      const Icon(Icons.chat_bubble_outline, size: 16, color: _kAccent),
                      const SizedBox(width: 8),
                      Text(
                        commentsCount == 0 ? 'Leave a comment' : '$commentsCount comment${commentsCount == 1 ? '' : 's'}',
                        style: const TextStyle(fontSize: 13, color: _kAccent, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      const Icon(Icons.chevron_right, size: 18, color: _kAccent),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    final row = Row(
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_multiSelectMode)
          Padding(
            padding: const EdgeInsets.only(right: 6, left: 2),
            child: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked,
                color: selected ? _kAccent : Colors.grey, size: 22),
          ),
        GestureDetector(
          onTap: _multiSelectMode
              ? () => setState(() {
                    selected ? _selectedIds.remove(id) : _selectedIds.add(id);
                    if (_selectedIds.isEmpty) _multiSelectMode = false;
                  })
              : null,
          onDoubleTap: (_multiSelectMode || !_reactionsEnabled) ? null : () => _toggleReaction(m, '❤️'),
          onLongPress: _multiSelectMode ? null : () => _showPostMenu(m),
          child: card,
        ),
        if (!_multiSelectMode && !pending && !_protected) Padding(padding: const EdgeInsets.only(left: 6), child: _forwardChip(m, isDark)),
      ],
    );

    return Padding(padding: const EdgeInsets.only(bottom: 8), child: row);
  }

  // ═══════════════════════════════════════════════════════════════════════
  // STICKERS & GIFs: no card background, icon-only comment button
  // ═══════════════════════════════════════════════════════════════════════
  bool _isLoose(Map<String, dynamic> m) {
    final t = (m['type'] ?? '').toString();
    return (t == 'sticker' || t == 'gif') &&
        (m['media_url']?.toString().isNotEmpty ?? false) &&
        (m['text'] ?? '').toString().trim().isEmpty;
  }

  Widget _sideChip({required Widget child, required String tooltip, required VoidCallback onTap, bool isDark = false}) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: isDark ? const Color(0xCC1F2C34) : Colors.white.withOpacity(0.9),
        shape: const CircleBorder(),
        elevation: 1,
        child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 40, height: 40, child: Center(child: child))),
      ),
    );
  }

  Widget _commentIconChip(Map<String, dynamic> m, int count, bool isDark) {
    final col = Theme.of(context).colorScheme.onSurface.withOpacity(0.65);
    return Semantics(
      button: true,
      label: count == 0 ? 'Comments' : '$count comments',
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _sideChip(
            isDark: isDark,
            tooltip: 'Comments',
            onTap: () => _openComments(m),
            child: Icon(Icons.mode_comment_outlined, size: 20, color: col),
          ),
          if (count > 0)
            Positioned(
              top: -3,
              right: -3,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                constraints: const BoxConstraints(minWidth: 17),
                decoration: BoxDecoration(color: _kAccent, borderRadius: BorderRadius.circular(9)),
                child: Text(count > 99 ? '99+' : '$count', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLoosePost(Map<String, dynamic> m, ThemeData theme, bool isDark) {
    final id = m['id'].toString();
    final selected = _selectedIds.contains(id);
    final hl = selected || _highlightId == id;
    final type = (m['type'] ?? '').toString();
    final url = m['media_url'].toString();
    final pending = m['_pending'] == true;
    final reactions = m['reactions'];
    final hasReactions = _reactionsEnabled && reactions is Map && reactions.values.any((v) => v is List && v.isNotEmpty);
    final canReact = _reactionsEnabled && _isMember;
    final commentsCount = (m['comments_count'] as num?)?.toInt() ?? 0;
    final views = (m['views'] as num?)?.toInt() ?? 0;
    final signature = m['signature']?.toString();
    final forwarded = m['forwarded_from'] != null;
    final screenW = MediaQuery.of(context).size.width;
    final sideW = 52 + (_multiSelectMode ? 30 : 0);
    final maxW = math.min(screenW - 16 - sideW, type == 'sticker' ? 320.0 : 300.0);

    Widget media;
    if (type == 'sticker') {
      media = CachedNetworkImage(
        key: ValueKey('$url#${_mediaRetry[url] ?? 0}'),
        imageUrl: url,
        width: maxW,
        height: maxW,
        fit: BoxFit.contain,
        placeholder: (_, __) => SizedBox(width: maxW, height: maxW, child: const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))),
        errorWidget: (_, __, ___) => SizedBox(width: maxW, child: _failedMedia(url, height: 110)),
      );
    } else {
      media = ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW, maxHeight: 320),
          child: CachedNetworkImage(
            key: ValueKey('$url#${_mediaRetry[url] ?? 0}'),
            imageUrl: url,
            width: maxW,
            fit: BoxFit.cover,
            placeholder: (_, __) => Container(width: maxW, height: 180, color: Colors.black12),
            errorWidget: (_, __, ___) => SizedBox(width: maxW, child: _failedMedia(url, height: 120)),
          ),
        ),
      );
    }

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: Colors.black.withOpacity(0.4), borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (signature != null && signature.isNotEmpty) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 80),
              child: Text(signature, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 5),
          ],
          if (pending)
            const Icon(Icons.access_time, size: 11, color: Colors.white70)
          else ...[
            const Icon(Icons.remove_red_eye_outlined, size: 11, color: Colors.white70),
            const SizedBox(width: 3),
            Text(_formatViews(views), style: const TextStyle(color: Colors.white, fontSize: 10.5)),
          ],
          const SizedBox(width: 5),
          Text(DateFormat('HH:mm').format(_msgTime(m)), style: const TextStyle(color: Colors.white, fontSize: 10.5)),
        ],
      ),
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (forwarded)
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: Colors.black.withOpacity(0.4), borderRadius: BorderRadius.circular(10)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _ForwardIcon(size: 12, color: Colors.white),
                const SizedBox(width: 4),
                Text('Forwarded from ${m['forwarded_from']}', style: const TextStyle(color: Colors.white, fontSize: 11, fontStyle: FontStyle.italic)),
              ],
            ),
          ),
        Stack(children: [media, Positioned(right: 6, bottom: 6, child: pill)]),
        if (hasReactions) _reactionsRow(m),
      ],
    );

    final sideButtons = <Widget>[
      if (canReact && !hasReactions && !pending)
        _sideChip(isDark: isDark, tooltip: 'Add reaction', onTap: () => _showReactionPicker(m), child: Icon(Icons.add_reaction_outlined, size: 20, color: theme.colorScheme.onSurface.withOpacity(0.65))),
      if (_commentsEnabled && !pending) _commentIconChip(m, commentsCount, isDark),
      if (!_multiSelectMode && !pending && !_protected) _forwardChip(m, isDark),
    ];

    final row = Row(
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_multiSelectMode)
          Padding(
            padding: const EdgeInsets.only(right: 6, left: 2),
            child: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked, color: selected ? _kAccent : Colors.grey, size: 22),
          ),
        GestureDetector(
          onTap: _multiSelectMode
              ? () => setState(() {
                    selected ? _selectedIds.remove(id) : _selectedIds.add(id);
                    if (_selectedIds.isEmpty) _multiSelectMode = false;
                  })
              : (type == 'gif' ? () => _openViewer(m) : null),
          onDoubleTap: (_multiSelectMode || !_reactionsEnabled) ? null : () => _toggleReaction(m, '❤️'),
          onLongPress: _multiSelectMode ? null : () => _showPostMenu(m),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            padding: EdgeInsets.all(hl ? 3 : 0),
            decoration: BoxDecoration(
              color: hl ? _kAccent.withOpacity(0.3) : Colors.transparent,
              borderRadius: BorderRadius.circular(22),
            ),
            child: content,
          ),
        ),
        if (sideButtons.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < sideButtons.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  sideButtons[i],
                ],
              ],
            ),
          ),
      ],
    );
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: row);
  }

  Widget _forwardChip(Map<String, dynamic> m, bool isDark) {
    return Tooltip(
      message: 'Forward',
      child: Material(
        color: isDark ? const Color(0xCC1F2C34) : Colors.white.withOpacity(0.9),
        shape: const CircleBorder(),
        elevation: 1,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => _forwardMessages([m]),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(child: _ForwardIcon(size: 21, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.65))),
          ),
        ),
      ),
    );
  }

  Widget _postFooter(Map<String, dynamic> m, ThemeData theme, bool hasReactions) {
    final metaColor = theme.colorScheme.onSurface.withOpacity(0.5);
    final views = (m['views'] as num?)?.toInt() ?? 0;
    final signature = m['signature']?.toString();
    final pending = m['_pending'] == true;
    final canReact = _reactionsEnabled && _isMember;
    return Row(
      children: [
        if (canReact && !hasReactions && !pending)
          Tooltip(
            message: 'Add reaction',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _showReactionPicker(m),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 2, 8, 2),
                child: Icon(Icons.add_reaction_outlined, size: 17, color: metaColor),
              ),
            ),
          ),
        if (signature != null && signature.isNotEmpty)
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(signature, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: _kAccent, fontWeight: FontWeight.w600)),
            ),
          ),
        const Spacer(),
        if (pending)
          Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.access_time, size: 12, color: metaColor))
        else ...[
          Icon(Icons.remove_red_eye_outlined, size: 13, color: metaColor),
          const SizedBox(width: 3),
          Text(_formatViews(views), style: TextStyle(fontSize: 11, color: metaColor)),
          const SizedBox(width: 8),
        ],
        if (m['is_silent'] == true)
          Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.notifications_off_outlined, size: 11, color: metaColor)),
        if (m['edited'] == true)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text('edited', style: TextStyle(fontSize: 10, fontStyle: FontStyle.italic, color: metaColor)),
          ),
        Text(DateFormat('HH:mm').format(_msgTime(m)), style: TextStyle(fontSize: 10.5, color: metaColor)),
      ],
    );
  }

  Widget _reactionsRow(Map<String, dynamic> m) {
    final r = m['reactions'];
    if (r is! Map) return const SizedBox.shrink();
    final me = _me;
    final chips = <Widget>[];
    r.forEach((k, v) {
      if (v is List && v.isNotEmpty) {
        final mine = v.contains(me);
        chips.add(Semantics(
          button: true,
          selected: mine,
          label: '$k reaction, ${v.length}',
          child: GestureDetector(
            onTap: () => _toggleReaction(m, k.toString()),
            onLongPress: () => _showWhoReacted(m),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: mine ? _kAccent.withOpacity(0.25) : Colors.black.withOpacity(0.07),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: mine ? _kAccent : Colors.transparent),
              ),
              child: Text('$k ${v.length}', style: const TextStyle(fontSize: 13)),
            ),
          ),
        ));
      }
    });
    if (chips.isEmpty) return const SizedBox.shrink();
    if (_isMember) {
      chips.add(Tooltip(
        message: 'Add reaction',
        child: GestureDetector(
          onTap: () => _showReactionPicker(m),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: Colors.black.withOpacity(0.07), borderRadius: BorderRadius.circular(14)),
            child: Icon(Icons.add_reaction_outlined, size: 16, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55)),
          ),
        ),
      ));
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(spacing: 4, runSpacing: 4, children: chips),
    );
  }

  // ─── Full-bleed media (top of the card) ───
  Widget? _mediaBlock(Map<String, dynamic> m) {
    final type = (m['type'] ?? m['media_type'] ?? 'text').toString();
    final url = m['media_url']?.toString();
    switch (type) {
      case 'image':
        return url != null ? _imageBlock(m, url) : null;
      case 'gif':
        return url != null ? _imageBlock(m, url) : null;
      case 'video':
        return url != null
            ? _VideoBubble(
                key: ValueKey('vid_${m['id']}'),
                url: url,
                poster: _videoThumb(url),
                onExpand: () => _openViewer(m),
              )
            : null;
      case 'album':
        return _mediaItemsOf(m).isEmpty ? null : _albumBlock(m);
      case 'location':
      case 'live_location':
        return _locationBlock(m);
      default:
        return null;
    }
  }

  Widget _failedMedia(String url, {double height = 140}) {
    return GestureDetector(
      onTap: () async {
        await CachedNetworkImage.evictFromCache(url);
        if (mounted) setState(() => _mediaRetry[url] = (_mediaRetry[url] ?? 0) + 1);
      },
      child: Container(
        height: height,
        width: double.infinity,
        color: Colors.black12,
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.broken_image, color: Colors.grey),
          const SizedBox(height: 4),
          Text('Could not load. Tap to retry', style: TextStyle(color: Colors.grey[600], fontSize: 12)),
        ]),
      ),
    );
  }

  Widget _imageBlock(Map<String, dynamic> m, String url) {
    return GestureDetector(
      onTap: () => _openViewer(m),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 520),
        child: CachedNetworkImage(
          key: ValueKey('$url#${_mediaRetry[url] ?? 0}'),
          imageUrl: url,
          width: double.infinity,
          fit: BoxFit.cover,
          placeholder: (_, __) => Container(
            height: 220,
            color: Colors.black12,
            alignment: Alignment.center,
            child: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
          ),
          errorWidget: (_, __, ___) => _failedMedia(url),
        ),
      ),
    );
  }

  Widget _mediaTile(Map<String, dynamic> m, List<_MediaItem> items, int i) {
    final it = items[i];
    final src = it.isVideo ? _videoThumb(it.url) : it.url;
    return GestureDetector(
      onTap: () => _openViewer(m, index: i),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (src == null)
            Container(color: Colors.black87)
          else
            CachedNetworkImage(
              key: ValueKey('$src#${_mediaRetry[src] ?? 0}'),
              imageUrl: src,
              fit: BoxFit.cover,
              placeholder: (_, __) => Container(color: Colors.black12),
              errorWidget: (_, __, ___) => Container(color: Colors.black87, child: it.isVideo ? null : const Icon(Icons.broken_image, color: Colors.grey)),
            ),
          if (it.isVideo)
            Center(
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                child: const Icon(Icons.play_arrow, color: Colors.white, size: 26),
              ),
            ),
        ],
      ),
    );
  }

  /// Telegram-like mosaic: how many tiles go in each row for an album of n items.
  List<int> _albumPlan(int n) {
    const known = <int, List<int>>{
      2: [2],
      3: [1, 2],
      4: [2, 2],
      5: [2, 3],
      6: [3, 3],
      7: [1, 3, 3],
      8: [2, 3, 3],
      9: [3, 3, 3],
      10: [1, 3, 3, 3],
    };
    final k = known[n];
    if (k != null) return k;
    final rows = <int>[];
    var left = n;
    while (left > 0) {
      final t = left >= 3 ? 3 : left;
      rows.add(t);
      left -= t;
    }
    return rows;
  }

  Widget _albumBlock(Map<String, dynamic> m) {
    final items = _mediaItemsOf(m);
    final n = items.length;
    const gap = 2.0;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      if (n == 1) return SizedBox(width: w, height: w * 0.75, child: _mediaTile(m, items, 0));
      final plan = _albumPlan(n);
      var idx = 0;
      final rows = <Widget>[];
      for (var r = 0; r < plan.length; r++) {
        final cols = plan[r];
        final h = cols == 1 ? w * 0.62 : (w - gap * (cols - 1)) / cols;
        final start = idx;
        rows.add(Padding(
          padding: EdgeInsets.only(top: r == 0 ? 0 : gap),
          child: SizedBox(
            width: w,
            height: h,
            child: Row(children: [
              for (var k = 0; k < cols; k++) ...[
                if (k > 0) const SizedBox(width: gap),
                Expanded(child: _mediaTile(m, items, start + k)),
              ],
            ]),
          ),
        ));
        idx += cols;
      }
      return Column(mainAxisSize: MainAxisSize.min, children: rows);
    });
  }

  Widget _locationBlock(Map<String, dynamic> m) {
    final lat = (m['latitude'] as num?)?.toDouble();
    final lng = (m['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null) {
      return Container(
        height: 90,
        width: double.infinity,
        color: Colors.black12,
        alignment: Alignment.center,
        child: const Text('Location unavailable'),
      );
    }
    final live = m['type'] == 'live_location';
    final until = m['live_until'];
    final ended = live && (m['live_ended'] == true || (until is Timestamp && until.toDate().isBefore(DateTime.now())));
    final pos = LatLng(lat, lng);
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _LocationViewerScreen(
            chatId: widget.channelId,
            msgId: m['id'].toString(),
            lat: lat,
            lng: lng,
            live: live && !ended,
          ),
        ),
      ),
      child: SizedBox(
        height: 170,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: FlutterMap(
                key: ValueKey('map_${m['id']}_${lat.toStringAsFixed(5)}_${lng.toStringAsFixed(5)}'),
                options: MapOptions(initialCenter: pos, initialZoom: 15),
                children: [
                  TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.lumachat.app'),
                  MarkerLayer(markers: [Marker(point: pos, width: 36, height: 36, child: const Icon(Icons.location_on, color: Colors.red, size: 36))]),
                ],
              ),
            ),
            Positioned(
              left: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
                child: Text(
                  live ? (ended ? 'Live location ended' : 'Live location') : 'Location',
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Padded content (text, files, audio, stickers, link preview) ───
  List<Widget> _inlineBlocks(Map<String, dynamic> m, ThemeData theme, bool isDark) {
    final type = (m['type'] ?? m['media_type'] ?? 'text').toString();
    final url = m['media_url']?.toString();
    final out = <Widget>[];

    switch (type) {
      case 'poll':
        out.add(_pollBubble(m, theme));
        break;
      case 'audio':
        if (url != null) out.add(_buildAudioBubble(m, theme));
        break;
      case 'custom_emoji':
        if (url != null) out.add(Center(child: CachedNetworkImage(imageUrl: url, width: 144, height: 144, fit: BoxFit.contain, errorWidget: (_, __, ___) => const SizedBox(width: 144, height: 144, child: Icon(Icons.broken_image_outlined)))));
        break;
      case 'sticker':
        if (url != null) {
          out.add(Center(
            child: CachedNetworkImage(
              key: ValueKey('$url#${_mediaRetry[url] ?? 0}'),
              imageUrl: url,
              width: 260,
              fit: BoxFit.contain,
              errorWidget: (_, __, ___) => _failedMedia(url, height: 100),
            ),
          ));
        }
        break;
      case 'file':
        if (url != null) out.add(_buildFileBubble(m, theme));
        break;
      default:
        break;
    }

    final text = (m['text'] ?? '').toString();
    if (text.isNotEmpty && type != 'poll') {
      final emojiAssets = m['custom_emoji_assets'] is Map
          ? Map<String, dynamic>.from(m['custom_emoji_assets'] as Map)
          : <String, dynamic>{};
      final textStyle = TextStyle(color: theme.colorScheme.onSurface, fontSize: 15.5, height: 1.3);
      out.add(Padding(
        padding: EdgeInsets.only(top: out.isEmpty ? 0 : 6),
        child: !RegExp(r'\[\[lumaemoji:[^\]]+\]\]').hasMatch(text)
            ? _CollapsibleText(
                text: text,
                entities: m['entities'] is List ? _spansFromEntities(m['entities'], text.length) : null,
                style: textStyle,
                accent: _kAccent,
              )
            : CustomEmojiMessageText(text: text, assets: emojiAssets, style: textStyle),
      ));
      final link = type == 'text' ? _firstUrl(text) : null;
      if (link != null) {
        out.add(Padding(padding: const EdgeInsets.only(top: 6), child: _LinkPreviewCard(url: link)));
      }
    }
    return out;
  }

  Widget _buildFileBubble(Map<String, dynamic> m, ThemeData theme) {
    final name = (m['file_name'] ?? 'File').toString();
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    IconData icon = Icons.insert_drive_file;
    if (ext == 'pdf') icon = Icons.picture_as_pdf;
    if (['doc', 'docx', 'txt', 'rtf'].contains(ext)) icon = Icons.description;
    if (['xls', 'xlsx', 'csv'].contains(ext)) icon = Icons.table_chart;
    if (['zip', 'rar', '7z'].contains(ext)) icon = Icons.folder_zip;
    return GestureDetector(
      onTap: () => _openMedia(m),
      child: Row(
        children: [
          CircleAvatar(radius: 22, backgroundColor: _kAccent, child: Icon(icon, color: Colors.white)),
          const SizedBox(width: 10),
          Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))),
          const SizedBox(width: 6),
          Icon(Icons.download_rounded, size: 20, color: theme.colorScheme.onSurface.withOpacity(0.5)),
        ],
      ),
    );
  }

  Widget _buildAudioBubble(Map<String, dynamic> m, ThemeData theme) {
    final id = m['id'].toString();
    final isVoice = m['file_name'] == null;
    final stored = (m['waveform'] is List)
        ? (m['waveform'] as List).map((e) => (e is num ? e.toDouble() : 0.0) / 31.0).toList()
        : <double>[];
    final wf = stored.isNotEmpty ? stored : _seedWave(id);
    final total = Duration(seconds: (m['duration'] as num?)?.toInt() ?? 0);
    final loaded = _loadedAudioId == id;
    final inactive = theme.colorScheme.onSurface.withOpacity(0.25);

    Widget body(bool playing, Duration pos, Duration dur) {
      final d = dur > Duration.zero ? dur : total;
      final prog = d.inMilliseconds > 0 ? _c01(pos.inMilliseconds / d.inMilliseconds) : 0.0;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            label: playing ? 'Pause' : 'Play',
            child: GestureDetector(
              onTap: () => _togglePlay(m),
              child: Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(color: _kAccent, shape: BoxShape.circle),
                child: Icon(playing ? Icons.pause : Icons.play_arrow, color: Colors.white),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isVoice)
                SizedBox(
                  width: 170,
                  child: Text(m['file_name'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (det) => _seekAudio(m, det.localPosition.dx / 170, d),
                child: SizedBox(
                  width: 170,
                  height: 26,
                  child: CustomPaint(painter: _WavePainter(bars: wf, progress: prog, active: _kAccent, inactive: inactive)),
                ),
              ),
              Text(
                loaded ? '${_fmtDur(pos.inSeconds)} / ${_fmtDur(d.inSeconds)}' : _fmtDur(total.inSeconds),
                style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withOpacity(0.55)),
              ),
            ],
          ),
        ],
      );
    }

    if (!loaded) return body(false, Duration.zero, Duration.zero);
    return StreamBuilder<PlayerState>(
      stream: _audioPlayer.playerStateStream,
      builder: (_, s) {
        final st = s.data;
        final playing = (st?.playing ?? false) && st?.processingState != ProcessingState.completed;
        return StreamBuilder<Duration>(
          stream: _audioPlayer.positionStream,
          builder: (_, p) => body(playing, p.data ?? Duration.zero, _audioPlayer.duration ?? Duration.zero),
        );
      },
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // COMMENTS
  // ═══════════════════════════════════════════════════════════════════════
  void _openComments(Map<String, dynamic> m) {
    if (_me == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _CommentsScreen(
          channelId: widget.channelId,
          postId: m['id'].toString(),
          postPreview: _stripFormatting(_previewOf(m)),
          meId: _me!,
          isAdmin: _isAdmin,
          isMember: _isMember,
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // POST MENU / REACTIONS
  // ═══════════════════════════════════════════════════════════════════════
  Widget _menuTile(IconData icon, String label, VoidCallback onTap, {Color? color, Widget? leading}) {
    return ListTile(
      dense: true,
      leading: leading ?? Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: onTap,
    );
  }

  void _showPostMenu(Map<String, dynamic> m) {
    HapticFeedback.selectionClick();
    final id = m['id'].toString();
    final type = (m['type'] ?? 'text').toString();
    final text = (m['text'] ?? '').toString();
    final pinned = _pins.any((p) => p['message_id'] == id);
    final isMedia = type == 'image' || type == 'video' || type == 'gif' || type == 'album';
    final hasDownload = m['media_url'] != null && (isMedia || type == 'file' || type == 'audio');
    final canReact = _reactionsEnabled && _isMember;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
        void close() => Navigator.pop(sheetCtx);
        return SafeArea(
          child: Container(
            margin: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: isDark ? const Color(0xFF17212B) : Colors.white, borderRadius: BorderRadius.circular(20)),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (canReact) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (final e in _quickReactions)
                            GestureDetector(
                              onTap: () {
                                close();
                                _toggleReaction(m, e);
                              },
                              child: Padding(padding: const EdgeInsets.all(6), child: Text(e, style: const TextStyle(fontSize: 26))),
                            ),
                          GestureDetector(
                            onTap: () {
                              close();
                              _showReactionPicker(m);
                            },
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(color: Colors.grey.withOpacity(0.2), shape: BoxShape.circle),
                              child: const Icon(Icons.add, size: 20),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 8),
                  ],
                  if (_commentsEnabled)
                    _menuTile(Icons.chat_bubble_outline, 'Comments', () {
                      close();
                      _openComments(m);
                    }),
                  if (text.isNotEmpty && type != 'system' && !_protected)
                    _menuTile(Icons.copy, 'Copy text', () {
                      close();
                      Clipboard.setData(ClipboardData(text: text));
                      _showSnack('Copied');
                    }),
                  if (!_protected)
                    _menuTile(Icons.reply_rounded, 'Forward', () {
                      close();
                      _forwardMessages([m]);
                    }, leading: const _ForwardIcon(size: 24)),
                  if (_can('pin'))
                    _menuTile(pinned ? Icons.push_pin_outlined : Icons.push_pin, pinned ? 'Unpin' : 'Pin', () {
                      close();
                      pinned ? _unpin(id) : _pinPost(m);
                    }),
                  if (_can('edit') && type == 'text')
                    _menuTile(Icons.edit, 'Edit', () {
                      close();
                      _startEdit(m);
                    }),
                  if (hasDownload && !_protected)
                    _menuTile(
                      type == 'album' ? Icons.photo_library_outlined : Icons.download,
                      type == 'album' ? 'View album' : (isMedia ? 'Save to gallery' : 'Download'),
                      () {
                        close();
                        if (type == 'album') {
                          _openViewer(m);
                        } else if (isMedia) {
                          _saveFromPost(m);
                        } else {
                          _openMedia(m);
                        }
                      },
                    ),
                  if (_protected && type == 'album')
                    _menuTile(Icons.photo_library_outlined, 'View album', () {
                      close();
                      _openViewer(m);
                    }),
                  if (type == 'location' || type == 'live_location')
                    _menuTile(Icons.map_outlined, 'Open in maps', () {
                      close();
                      final lat = (m['latitude'] as num?)?.toDouble();
                      final lng = (m['longitude'] as num?)?.toDouble();
                      if (lat != null && lng != null) _openInMaps(lat, lng);
                    }),
                  if (m['reactions'] is Map && (m['reactions'] as Map).values.any((v) => v is List && v.isNotEmpty))
                    _menuTile(Icons.emoji_emotions_outlined, 'Who reacted', () {
                      close();
                      _showWhoReacted(m);
                    }),
                  _menuTile(Icons.check_circle_outline, 'Select', () {
                    close();
                    setState(() {
                      _multiSelectMode = true;
                      _selectedIds.add(id);
                    });
                  }),
                  if (_can('delete'))
                    _menuTile(Icons.delete, 'Delete', () async {
                      close();
                      final ids = _idsBehind(m);
                      final many = ids.length > 1;
                      if (await _confirm(many ? 'Delete ${ids.length} posts?' : 'Delete post?', 'This removes ${many ? 'them' : 'it'} and the comments for all subscribers.')) {
                        for (final x in ids) {
                          await _deletePost(x);
                        }
                      }
                    }, color: Colors.red),
                  const SizedBox(height: 6),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _showReactionPicker(Map<String, dynamic> m) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF17212B) : Colors.white;
    showModalBottomSheet(
      context: context,
      backgroundColor: bg,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 320,
          child: EmojiPicker(
            onEmojiSelected: (cat, emoji) {
              Navigator.pop(ctx);
              _toggleReaction(m, emoji.emoji);
            },
            config: Config(
              height: 320,
              emojiViewConfig: EmojiViewConfig(backgroundColor: bg, columns: 8, emojiSizeMax: 28),
              categoryViewConfig: CategoryViewConfig(
                backgroundColor: bg,
                indicatorColor: _kAccent,
                iconColorSelected: _kAccent,
              ),
              bottomActionBarConfig: BottomActionBarConfig(
                backgroundColor: bg,
                buttonColor: Colors.transparent,
              ),
              searchViewConfig: SearchViewConfig(backgroundColor: bg),
            ),
          ),
        ),
      ),
    );
  }

  void _showWhoReacted(Map<String, dynamic> m) {
    final r = m['reactions'];
    if (r is! Map) return;
    final entries = <MapEntry<String, List<String>>>[];
    r.forEach((k, v) {
      if (v is List && v.isNotEmpty) entries.add(MapEntry(k.toString(), v.map((e) => e.toString()).toList()));
    });
    if (entries.isEmpty) return;
    final all = <String>{};
    for (final e in entries) {
      all.addAll(e.value.take(50));
    }
    _fetchUsers(all);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          // refresh once the user docs have been fetched
          Future.delayed(const Duration(milliseconds: 700), () {
            if (ctx.mounted) setSheet(() {});
          });
          return SafeArea(
            child: Container(
              margin: const EdgeInsets.all(10),
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.6),
              decoration: BoxDecoration(color: isDark ? const Color(0xFF17212B) : Colors.white, borderRadius: BorderRadius.circular(20)),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 10),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text('Reactions', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  for (final e in entries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                      child: Text('${e.key}  ${e.value.length}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                    for (final uid in e.value.take(50))
                      ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundImage: _avatarOfUser(uid) != null ? CachedNetworkImageProvider(_avatarOfUser(uid)!) : null,
                          child: _avatarOfUser(uid) == null ? const Icon(Icons.person, size: 16) : null,
                        ),
                        title: Text(uid == _me ? 'You' : _nameOfUser(uid)),
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // MORE MENU / SEARCH / WALLPAPER
  // ═══════════════════════════════════════════════════════════════════════
  void _showMoreMenu() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) {
        void close() => Navigator.pop(sheetCtx);
        return SafeArea(
          child: Container(
            margin: const EdgeInsets.all(10),
            constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetCtx).size.height * 0.8),
            decoration: BoxDecoration(color: isDark ? const Color(0xFF17212B) : Colors.white, borderRadius: BorderRadius.circular(20)),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 6),
                  _menuTile(Icons.info_outline, 'Channel info', () {
                    close();
                    _openChannelInfo();
                  }),
                  _menuTile(Icons.search, 'Search', () {
                    close();
                    _openSearch();
                  }),
                  _menuTile(Icons.photo_library_outlined, 'Media, links and files', () {
                    close();
                    _openSearch(tab: 1);
                  }),
                  if (_pins.isNotEmpty)
                    _menuTile(Icons.push_pin_outlined, 'Pinned posts (${_pins.length})', () {
                      close();
                      _showPinnedList();
                    }),
                  if (_isMember)
                    _menuTile(_isMuted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, _isMuted ? 'Unmute' : 'Mute', () {
                      close();
                      _toggleMute();
                    }),
                  if (_chWallpaper.isEmpty)
                    _menuTile(Icons.wallpaper, 'Change wallpaper', () {
                      close();
                      _showWallpaperSheet();
                    }),
                  _menuTile(Icons.check_circle_outline, 'Select posts', () {
                    close();
                    setState(() => _multiSelectMode = true);
                  }),
                  if (_isAdmin)
                    _menuTile(Icons.schedule, 'Scheduled posts${_scheduled.isEmpty ? '' : ' (${_scheduled.length})'}', () {
                      close();
                      _showScheduledList();
                    }),
                  if (_isAdmin)
                    _menuTile(Icons.admin_panel_settings_outlined, 'Manage channel', () {
                      close();
                      _openChannelInfo();
                    }),
                  if (_isAdmin && _subscriberCount >= 500)
                    _menuTile(Icons.bar_chart, 'Statistics', () {
                      close();
                      Navigator.pushNamed(context, '/channel_stats', arguments: {'channelId': widget.channelId});
                    }),
                  if (_can('change_info'))
                    _menuTile(Icons.wallpaper, 'Channel wallpaper (for everyone)', () {
                      close();
                      _showWallpaperSheet(forEveryone: true);
                    }),
                  _menuTile(Icons.cleaning_services_outlined, 'Clear history', () {
                    close();
                    _clearHistory();
                  }),
                  if (_isMember && !_isOwner)
                    _menuTile(Icons.exit_to_app, 'Leave channel', () {
                      close();
                      _leaveChannel();
                    }, color: Colors.red),
                  const SizedBox(height: 6),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openSearch({int tab = 0}) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => _ChatSearchScreen(
          initialTab: tab,
          getMessages: () => _visible.where((m) => m['type'] != 'system').toList(),
          loadOlder: _loadOlder,
          hasMore: () => !_noMoreOlder,
          nameOf: (uid) => _name,
          avatarOf: (uid) => _avatar,
        ),
      ),
    );
    if (!mounted || result == null) return;
    _jumpToMessage(result);
  }

  void _showPinnedList() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(10),
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.6),
          decoration: BoxDecoration(color: isDark ? const Color(0xFF17212B) : Colors.white, borderRadius: BorderRadius.circular(20)),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 10),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text('Pinned posts', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              for (final p in _pins)
                ListTile(
                  leading: const Icon(Icons.push_pin, color: _kAccent, size: 20),
                  title: Text(
                    () {
                      final msg = _findMessage(p['message_id']?.toString());
                      return msg != null ? _stripFormatting(_previewOf(msg)) : (p['preview'] ?? 'Pinned post').toString();
                    }(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: _can('pin')
                      ? IconButton(
                          tooltip: 'Unpin',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            Navigator.pop(ctx);
                            _unpin(p['message_id']?.toString() ?? p['id'].toString());
                          },
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    _jumpToMessage(p['message_id']?.toString());
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Personal wallpaper (only for me). Ignored while the admins have set one for everybody.
  Future<void> _setWallpaper(String? value) async {
    final me = _me;
    if (me == null) return;
    setState(() => _wallpaper = value);
    try {
      await FirebaseFirestore.instance.collection('user_settings').doc(me).set({
        'chat_wallpapers': {widget.channelId: value ?? FieldValue.delete()},
      }, SetOptions(merge: true));
    } catch (e) {
      _showSnack('Could not save wallpaper: $e');
    }
  }

  Future<String?> _pickAndUploadWallpaper(String folder) async {
    final asset = await showLumaGalleryPicker(context, title: 'Choose wallpaper');
    if (asset == null || !mounted) return null;
    final file = await asset.originFile;
    if (file == null) {
      _showSnack('Could not open selected photo');
      return null;
    }
    _showSnack('Uploading wallpaper...');
    final url = await CloudinaryService.uploadImage(file, folder);
    if (url == null) {
      _showSnack('Upload failed');
      return null;
    }
    if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
    return url;
  }

  Future<void> _pickWallpaperFromGallery() async {
    final url = await _pickAndUploadWallpaper('luma/wallpapers');
    if (url != null) await _setWallpaper(url);
  }

  /// Admin wallpaper: stored on the channel document, so EVERY subscriber sees it.
  /// [value] is a preset ('color:…' / 'grad:…'), an image url, or null to remove it.
  Future<void> _setChannelWallpaper(String? value) async {
    if (!_can('change_info')) {
      _showSnack('You do not have permission to change the channel wallpaper');
      return;
    }
    try {
      await _chatRef.update({
        'wallpaper_url': value ?? FieldValue.delete(),
        'wallpaper_updated_by': _me,
        'wallpaper_updated_at': FieldValue.serverTimestamp(),
      });
      _writeAdminLog(widget.channelId, _me, value == null ? 'wallpaper_removed' : 'wallpaper_set');
      _showSnack(value == null ? 'Channel wallpaper removed' : 'Wallpaper updated for everyone');
    } catch (e) {
      _showSnack('Could not update: $e');
    }
  }

  Future<void> _pickChannelWallpaperFromGallery() async {
    final url = await _pickAndUploadWallpaper('luma/channel_walls');
    if (url != null) await _setChannelWallpaper(url);
  }

  Widget _wallpaperSwatch(String value, {required bool selected, required VoidCallback onTap}) {
    BoxDecoration deco;
    try {
      if (value.startsWith('color:')) {
        deco = BoxDecoration(color: Color(int.parse(value.substring(6), radix: 16)), borderRadius: BorderRadius.circular(12));
      } else {
        final cols = value.substring(5).split(',').map((h) => Color(int.parse(h, radix: 16))).toList();
        deco = BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: cols),
          borderRadius: BorderRadius.circular(12),
        );
      }
    } catch (_) {
      deco = BoxDecoration(color: Colors.grey, borderRadius: BorderRadius.circular(12));
    }
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: deco.copyWith(border: Border.all(color: selected ? _kAccent : Colors.black12, width: selected ? 3 : 1)),
        child: selected ? const Center(child: Icon(Icons.check, color: Colors.white)) : null,
      ),
    );
  }

  /// [forEveryone] = true: admin sheet (writes to the channel). false: personal sheet.
  void _showWallpaperSheet({bool forEveryone = false}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final current = forEveryone ? (_chWallpaper.isEmpty ? null : _chWallpaper) : _wallpaper;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: isDark ? const Color(0xFF17212B) : Colors.white, borderRadius: BorderRadius.circular(20)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(forEveryone ? 'Channel wallpaper' : 'Wallpaper (only for you)',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              if (forEveryone)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('Every subscriber will see this wallpaper in the channel.',
                      style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).colorScheme.onSurface.withOpacity(0.55))),
                ),
              const SizedBox(height: 12),
              SizedBox(
                height: 150,
                child: GridView.count(
                  crossAxisCount: 6,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (final v in _kWallpaperPresets)
                      _wallpaperSwatch(v, selected: current == v, onTap: () {
                        Navigator.pop(ctx);
                        forEveryone ? _setChannelWallpaper(v) : _setWallpaper(v);
                      }),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                dense: true,
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                onTap: () {
                  Navigator.pop(ctx);
                  forEveryone ? _pickChannelWallpaperFromGallery() : _pickWallpaperFromGallery();
                },
              ),
              if (current != null)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.hide_image_outlined, color: Colors.red),
                  title: const Text('Remove wallpaper', style: TextStyle(color: Colors.red)),
                  onTap: () {
                    Navigator.pop(ctx);
                    forEveryone ? _setChannelWallpaper(null) : _setWallpaper(null);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BOTTOM AREA (admin composer / subscriber footer / selection bar)
  // ═══════════════════════════════════════════════════════════════════════
  Widget _buildBottomArea(ThemeData theme, bool isDark) {
    Widget main;
    if (_multiSelectMode) {
      main = _buildMultiSelectBar(theme, isDark);
    } else if (_can('post')) {
      main = _buildComposer(theme, isDark);
    } else {
      main = _buildSubscriberFooter(theme, isDark);
    }
    final showBars = !_multiSelectMode && _can('post');

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showBars && _editingId != null) _buildEditBar(theme, isDark),
        if (showBars && (_hasSelection || _fmtBarOpen)) _buildFormatBar(theme, isDark),
        if (showBars && _signaturesEnabled) _buildSignatureBanner(),
        SafeArea(
          top: false,
          bottom: _activePanel == null,
          child: Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 8), child: main),
        ),
        if (_activePanel != null && _can('post')) _buildPanel(theme, isDark),
      ],
    );
  }

  Widget _buildSubscriberFooter(ThemeData theme, bool isDark) {
    final member = _isMember;
    final label = !member ? 'JOIN' : (_isMuted ? 'UNMUTE' : 'MUTE');
    final icon = !member ? Icons.add : (_isMuted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined);
    return Container(
      height: 48,
      decoration: _headerDecoration(isDark, radius: 26),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(26),
        child: InkWell(
          borderRadius: BorderRadius.circular(26),
          onTap: member ? _toggleMute : _joinChannel,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: _kAccent),
                const SizedBox(width: 8),
                Text(label, style: const TextStyle(color: _kAccent, fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _barShell(bool isDark, Widget child) {
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: _headerDecoration(isDark, radius: 16),
      child: child,
    );
  }

  Widget _buildEditBar(ThemeData theme, bool isDark) {
    final msg = _findMessage(_editingId);
    return _barShell(
      isDark,
      Row(children: [
        const Icon(Icons.edit, size: 20, color: _kAccent),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Edit post', style: TextStyle(color: _kAccent, fontSize: 12, fontWeight: FontWeight.w700)),
            Text(msg != null ? _stripFormatting((msg['text'] ?? '').toString()) : '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
          ]),
        ),
        IconButton(tooltip: 'Cancel edit', icon: const Icon(Icons.close, size: 18), onPressed: _cancelEdit),
      ]),
    );
  }

  Future<void> _editLink() async {
    final c = _messageController;
    final sel = c.selection;
    if (!sel.isValid || sel.isCollapsed) {
      _showSnack('Select the text you want to turn into a link');
      return;
    }
    final ctrl = TextEditingController(text: c.linkUnderSelection() ?? '');
    final had = c.linkUnderSelection() != null;
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add link'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://example.com'),
        ),
        actions: [
          if (had) TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Remove', style: TextStyle(color: Colors.red))),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    ctrl.dispose();
    if (res == null) return;
    c.selection = sel;
    c.toggle('l', url: res);
    _messageFocus.requestFocus();
  }

  /// Our own formatting toolbar: it formats the text for real (no ** or __ ever shows up).
  Widget _buildFormatBar(ThemeData theme, bool isDark) {
    return AnimatedBuilder(
      animation: _messageController,
      builder: (context, _) {
        final c = _messageController;
        Widget btn(IconData icon, String tip, String type, {VoidCallback? onTap}) {
          final on = type.isNotEmpty && c.isOn(type);
          return Tooltip(
            message: tip,
            child: InkWell(
              onTap: onTap ?? () => c.toggle(type),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 42,
                height: 38,
                margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                decoration: BoxDecoration(
                  color: on ? _kAccent.withOpacity(0.18) : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 21, color: on ? _kAccent : theme.colorScheme.onSurface.withOpacity(0.75)),
              ),
            ),
          );
        }

        return Container(
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          decoration: _headerDecoration(isDark, radius: 16),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              btn(Icons.format_bold, 'Bold', 'b'),
              btn(Icons.format_italic, 'Italic', 'i'),
              btn(Icons.format_underlined, 'Underline', 'u'),
              btn(Icons.format_strikethrough, 'Strikethrough', 's'),
              btn(Icons.code, 'Monospace', 'm'),
              btn(Icons.visibility_off_outlined, 'Spoiler', 'sp'),
              btn(Icons.format_quote, 'Quote', 'q'),
              btn(Icons.link, 'Link', 'l', onTap: _editLink),
              btn(Icons.format_clear, 'Clear formatting', '', onTap: c.clearFormatting),
            ]),
          ),
        );
      },
    );
  }

  Widget _buildSignatureBanner() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Row(children: [
        const Icon(Icons.draw_outlined, size: 14, color: _kAccent),
        const SizedBox(width: 6),
        Text('Posting as $_mySignature', style: const TextStyle(fontSize: 12, color: _kAccent, fontWeight: FontWeight.w600)),
      ]),
    );
  }

  Widget _buildMultiSelectBar(ThemeData theme, bool isDark) {
    final selected = <Map<String, dynamic>>[];
    for (final m in _visible) {
      final id = m['id'].toString();
      if (!_selectedIds.contains(id)) continue;
      final g = _groups[id];
      selected.add(g != null ? _groupMessage(m, g) : m);
    }
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: _headerDecoration(isDark, radius: 26),
      child: Row(children: [
        IconButton(
          tooltip: 'Cancel selection',
          icon: const Icon(Icons.close),
          onPressed: () => setState(() {
            _multiSelectMode = false;
            _selectedIds.clear();
          }),
        ),
        Text('${_selectedIds.length} selected', style: const TextStyle(fontWeight: FontWeight.bold)),
        const Spacer(),
        IconButton(
          tooltip: 'Copy text',
          icon: const Icon(Icons.copy),
          onPressed: (selected.isEmpty || _protected)
              ? null
              : () {
                  final list = [...selected]..sort((a, b) => _msgTime(a).compareTo(_msgTime(b)));
                  final txt = list
                      .where((m) => (m['text'] ?? '').toString().isNotEmpty && m['type'] == 'text')
                      .map((m) => m['text'].toString())
                      .join('\n\n');
                  if (txt.isEmpty) {
                    _showSnack('Nothing to copy');
                    return;
                  }
                  Clipboard.setData(ClipboardData(text: txt));
                  _showSnack('Copied');
                },
        ),
        IconButton(
          tooltip: 'Forward',
          icon: const _ForwardIcon(size: 24),
          onPressed: (selected.isEmpty || _protected) ? null : () => _forwardMessages(selected),
        ),
        if (_can('delete'))
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete, color: Colors.red),
            onPressed: selected.isEmpty
                ? null
                : () async {
                    final ok = await _confirm('Delete ${selected.length} post${selected.length == 1 ? '' : 's'}?', 'They will be removed for all subscribers.');
                    if (!ok) return;
                    for (final m in selected) {
                      for (final x in _idsBehind(m)) {
                        await _deletePost(x);
                      }
                    }
                    if (mounted) {
                      setState(() {
                        _multiSelectMode = false;
                        _selectedIds.clear();
                      });
                    }
                  },
          ),
      ]),
    );
  }

  // ─── Admin composer ───

  Future<void> _createPoll() async {
    if (!_can('post')) { _showSnack('Only channel admins can create polls'); return; }
    final question=TextEditingController(); final ctrls=[TextEditingController(),TextEditingController()];
    bool multiple=false,anonymous=false; DateTime? closesAt;
    try {
      final ok=await showDialog<bool>(context:context,builder:(dc)=>StatefulBuilder(builder:(ctx,setD)=>AlertDialog(
        title:const Text('Create channel poll'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          TextField(controller:question,maxLength:180,autofocus:true,decoration:const InputDecoration(labelText:'Question')),
          ...List.generate(ctrls.length,(i)=>TextField(controller:ctrls[i],maxLength:100,decoration:InputDecoration(labelText:'Option ${i+1}',
            suffixIcon:ctrls.length>2?IconButton(icon:const Icon(Icons.remove_circle_outline),onPressed:()=>setD(()=>ctrls.removeAt(i))):null))),
          TextButton.icon(onPressed:ctrls.length>=10?null:()=>setD(()=>ctrls.add(TextEditingController())),icon:const Icon(Icons.add),label:const Text('Add option')),
          SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Multiple answers'),value:multiple,onChanged:(v)=>setD(()=>multiple=v)),
          SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Anonymous voting'),value:anonymous,onChanged:(v)=>setD(()=>anonymous=v)),
          ListTile(contentPadding:EdgeInsets.zero,title:const Text('Closing time'),subtitle:Text(closesAt==null?'No closing time':DateFormat('MMM d, HH:mm').format(closesAt!)),
            trailing:IconButton(icon:const Icon(Icons.schedule),onPressed:()async{final d=await showDatePicker(context:ctx,firstDate:DateTime.now(),lastDate:DateTime.now().add(const Duration(days:365)),initialDate:DateTime.now());
              if(d==null||!ctx.mounted)return;final t=await showTimePicker(context:ctx,initialTime:TimeOfDay.now());if(t!=null)setD(()=>closesAt=DateTime(d.year,d.month,d.day,t.hour,t.minute));})),
        ])),actions:[TextButton(onPressed:()=>Navigator.pop(dc,false),child:const Text('Cancel')),FilledButton(onPressed:(){
          if(question.text.trim().isNotEmpty&&ctrls.map((c)=>c.text.trim()).where((v)=>v.isNotEmpty).length>=2)Navigator.pop(dc,true);
        },child:const Text('Publish poll'))])));
      if(ok!=true||!mounted)return;
      final labels=ctrls.map((c)=>c.text.trim()).where((v)=>v.isNotEmpty).toList();
      await _postMessage({'type':'poll','media_type':'poll','text':question.text.trim(),'poll_options':{for(final x in labels)x:0},
        'poll_votes':<String,dynamic>{},'poll_multiple':multiple,'poll_anonymous':anonymous,'poll_closed':false,
        'poll_closed_at':closesAt==null?null:Timestamp.fromDate(closesAt!)});
    } finally {question.dispose();for(final c in ctrls){c.dispose();}}
  }

  Future<void> _closePoll(Map<String,dynamic> m) async {
    final id=m['id']?.toString(); if(id==null)return;
    try { await _msgs.doc(id).update({'poll_closed':true,'poll_closed_at':FieldValue.serverTimestamp()}); }
    catch(e){_showSnack('Could not close poll: $e');}
  }

  Future<void> _votePoll(Map<String,dynamic> m,String option) async {
    final id=m['id']?.toString(),me=_me;if(id==null||me==null)return;
    try{await FirebaseFirestore.instance.runTransaction((tx)async{
      final ref=_msgs.doc(id);final snap=await tx.get(ref);if(!snap.exists)return;
      final data=snap.data() as Map<String,dynamic>;final end=data['poll_closed_at'];
      if(data['poll_closed']==true||(end is Timestamp&&!end.toDate().isAfter(DateTime.now())))return;
      final opts=Map<String,dynamic>.from(data['poll_options']??{});if(!opts.containsKey(option))return;
      final raw=Map<String,dynamic>.from(data['poll_votes']??{});
      final votes=<String,List<String>>{for(final e in raw.entries)e.key:List<String>.from(e.value??const[])};
      if(data['poll_multiple']!=true){for(final v in votes.values){v.remove(me);}}
      final selected=votes.putIfAbsent(option,()=> <String>[]);if(selected.contains(me)){selected.remove(me);}else{selected.add(me);}
      tx.update(ref,{'poll_votes':votes,'poll_options':{for(final e in opts.entries)e.key:(votes[e.key]??[]).length}});
    });}catch(e){_showSnack('Vote failed: $e');}
  }

  Widget _pollBubble(Map<String,dynamic> m,ThemeData theme){
    final opts=Map<String,dynamic>.from(m['poll_options']??{}),raw=Map<String,dynamic>.from(m['poll_votes']??{});
    final mine=<String>{for(final e in raw.entries)if(List<String>.from(e.value??const[]).contains(_me))e.key};
    final total=opts.values.fold<int>(0,(a,v)=>a+(v is num?v.toInt():0));final end=m['poll_closed_at'];
    final closed=m['poll_closed']==true||(end is Timestamp&&!end.toDate().isAfter(DateTime.now()));
    return Container(width:300,padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:theme.colorScheme.surfaceContainerHighest.withOpacity(.45),borderRadius:BorderRadius.circular(14)),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[const Icon(Icons.poll_outlined,color:_kAccent),const SizedBox(width:7),const Text('POLL',style:TextStyle(fontWeight:FontWeight.bold,fontSize:11)),
        const Spacer(),if((m['sender_id']==_me || _isAdmin) && !closed) IconButton(tooltip:'Close poll',visualDensity:VisualDensity.compact,
          icon:const Icon(Icons.lock_outline,size:18),onPressed:()=>_closePoll(m))]),
        const SizedBox(height:8),Text((m['text']??'Poll').toString(),style:const TextStyle(fontSize:16,fontWeight:FontWeight.w700)),
        ...opts.entries.map((e){final n=e.value is num?(e.value as num).toInt():0;return InkWell(onTap:closed?null:()=>_votePoll(m,e.key),
          child:Padding(padding:const EdgeInsets.symmetric(vertical:7),child:Column(children:[
            Row(children:[Icon(mine.contains(e.key)?Icons.check_circle:Icons.radio_button_unchecked,size:17,color:_kAccent),const SizedBox(width:8),Expanded(child:Text(e.key)),Text('$n')]),
            const SizedBox(height:4),LinearProgressIndicator(value:total==0?0:n/total,minHeight:5,color:_kAccent)])));}),
        Text('$total votes · ${closed?'Closed':(m['poll_anonymous']==true?'Anonymous':'Visible')}',style:TextStyle(fontSize:11,color:theme.hintColor)),
      ]));
  }

  Widget _buildComposer(ThemeData theme, bool isDark) {
    final iconColor = theme.colorScheme.onSurface.withOpacity(0.55);
    final surface = isDark ? const Color(0xFF1F2C34) : Colors.white;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(26),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.10), blurRadius: 6, offset: const Offset(0, 2))],
            ),
            child: _isRecording
                ? _buildRecordingInner(theme)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      SizedBox(
                        width: 46,
                        height: 48,
                        child: IconButton(
                          tooltip: _activePanel != null ? 'Keyboard' : 'Emoji, GIFs and stickers',
                          padding: EdgeInsets.zero,
                          icon: Icon(_activePanel != null ? Icons.keyboard : Icons.emoji_emotions_outlined, color: iconColor),
                          onPressed: () {
                            if (_activePanel != null) {
                              setState(() => _activePanel = null);
                              _messageFocus.requestFocus();
                              SystemChannels.textInput.invokeMethod('TextInput.show');
                            } else {
                              FocusScope.of(context).unfocus();
                              setState(() => _activePanel = 'emoji');
                            }
                          },
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _messageController,
                          focusNode: _messageFocus,
                          minLines: 1,
                          maxLines: 6,
                          textCapitalization: TextCapitalization.sentences,
                          onTap: () {
                            if (_activePanel != null) setState(() => _activePanel = null);
                          },
                          decoration: InputDecoration(
                            hintText: 'Broadcast',
                            hintStyle: TextStyle(color: Colors.grey[500], fontSize: 16),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            filled: false,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 14),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        height: 48,
                        child: IconButton(
                          tooltip: 'Text formatting',
                          padding: EdgeInsets.zero,
                          icon: Icon(Icons.text_fields, color: _fmtBarOpen ? _kAccent : iconColor),
                          onPressed: () => setState(() => _fmtBarOpen = !_fmtBarOpen),
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        height: 48,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          icon: Icon(Icons.poll_outlined, color: iconColor),
                          tooltip: 'Create poll',
                          onPressed: _createPoll,
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        height: 48,
                        child: IconButton(
                          tooltip: 'Attach',
                          padding: EdgeInsets.zero,
                          icon: Icon(Icons.attach_file, color: iconColor),
                          onPressed: _showAttachmentSheet,
                        ),
                      ),
                      if (!_hasText && _editingId == null)
                        SizedBox(
                          width: 44,
                          height: 48,
                          child: IconButton(
                            tooltip: 'Camera',
                            padding: EdgeInsets.zero,
                            icon: Icon(Icons.camera_alt_outlined, color: iconColor),
                            onPressed: _pickFromCamera,
                          ),
                        ),
                    ],
                  ),
          ),
        ),
        const SizedBox(width: 8),
        _buildSendButton(theme),
      ],
    );
  }

  Widget _buildSendButton(ThemeData theme) {
    final showSend = _hasText || _editingId != null;
    Widget icon;
    if (_editingId != null) {
      icon = const Icon(Icons.check, color: Colors.white, size: 24);
    } else if (_hasText) {
      icon = const Icon(Icons.send, color: Colors.white, size: 22);
    } else {
      icon = const Icon(Icons.mic, color: Colors.white, size: 24);
    }
    final size = _isRecording ? 60.0 : 48.0;
    final circle = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: _recCancel ? Colors.red : _kAccent,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 6, offset: const Offset(0, 2))],
      ),
      child: Center(child: icon),
    );
    if (showSend) {
      return Semantics(
        button: true,
        label: _editingId != null ? 'Save edit' : 'Publish post. Long press for more options',
        child: GestureDetector(
          onTap: () => _sendPost(),
          onLongPress: _editingId == null ? _showSendOptions : null,
          child: circle,
        ),
      );
    }
    return Semantics(
      button: true,
      label: 'Hold to record a voice post',
      child: GestureDetector(
        onTap: () => _showSnack('Hold to record, release to send'),
        onLongPressStart: (_) => _startRecording(),
        onLongPressMoveUpdate: (d) {
          if (d.offsetFromOrigin.dy < -70 && !_recLocked) {
            HapticFeedback.selectionClick();
            setState(() {
              _recLocked = true;
              _recCancel = false;
            });
            return;
          }
          if (!_recLocked) {
            final cancel = d.offsetFromOrigin.dx < -90;
            if (cancel != _recCancel) setState(() => _recCancel = cancel);
          }
        },
        onLongPressEnd: (_) {
          if (!_recLocked) _finishRecording(cancel: _recCancel);
        },
        child: circle,
      ),
    );
  }

  Widget _buildRecordingInner(ThemeData theme) {
    final bars = _ampSamples.isNotEmpty
        ? List<double>.from(_ampSamples.length > 44 ? _ampSamples.sublist(_ampSamples.length - 44) : _ampSamples)
        : List<double>.generate(16, (i) => 0.18 + math.sin(DateTime.now().millisecondsSinceEpoch / 150 + i * 0.72).abs() * 0.62);
    final blink = (_ampSamples.length ~/ 6).isEven;
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          const SizedBox(width: 14),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: blink ? 10 : 7,
            height: blink ? 10 : 7,
            decoration: BoxDecoration(
              color: Colors.red,
              shape: BoxShape.circle,
              boxShadow: blink
                  ? [BoxShadow(color: Colors.red.withOpacity(0.45), blurRadius: 8, spreadRadius: 1)]
                  : const [],
            ),
          ),
          const SizedBox(width: 8),
          Text(_fmtDur(_recSeconds), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          Expanded(
            child: _recLocked
                ? const Text('Recording locked', style: TextStyle(color: _kAccent, fontWeight: FontWeight.w600))
                : (_recCancel
                ? const Text('Release to cancel', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600))
                : (bars.isNotEmpty
                    ? SizedBox(
                        height: 30,
                        child: CustomPaint(
                          // newest sample on the right, older bars scroll to the left
                          painter: _WavePainter(bars: bars, progress: 1.0, active: _kAccent, inactive: _kAccent, rightAlign: true, maxBars: 44),
                          size: Size.infinite,
                        ),
                      )
                    : Text('Recording…', style: TextStyle(color: theme.colorScheme.onSurface.withOpacity(0.6))))),
          ),
          if (_recLocked) ...[
            IconButton(
              tooltip: 'Discard recording',
              visualDensity: VisualDensity.compact,
              onPressed: () => _finishRecording(cancel: true),
              icon: const Icon(Icons.delete_outline, color: Colors.red, size: 22),
            ),
            IconButton(
              tooltip: 'Publish voice post',
              visualDensity: VisualDensity.compact,
              onPressed: () => _finishRecording(cancel: false),
              icon: const Icon(Icons.send_rounded, color: _kAccent, size: 22),
            ),
          ] else
          Padding(
            padding: const EdgeInsets.only(right: 14, left: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.swipe_left_rounded, size: 15, color: theme.colorScheme.onSurface.withOpacity(0.5)),
              const SizedBox(width: 3),
              Text('Slide to cancel', style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withOpacity(0.5))),
              const SizedBox(width: 8),
              Icon(Icons.swipe_up, size: 15, color: _kAccent), const SizedBox(width: 3), Text('Swipe up to lock', style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withOpacity(0.5))),
            ]),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // EMOJI / GIFs / STICKERS PANEL
  // ═══════════════════════════════════════════════════════════════════════
  Widget _buildPanel(ThemeData theme, bool isDark) {
    final bg = isDark ? const Color(0xFF17212B) : Colors.white;
    Widget content;
    if (_activePanel == 'custom') {
      content = CustomEmojiPanel(uid: _me ?? '', ownerName: _authName ?? 'Admin', onSelected: (token, url) {
        FormattedInputController.registerCustomEmoji(token, url);
        final value = _messageController.value;
        final start = value.selection.isValid ? value.selection.start : value.text.length;
        final end = value.selection.isValid ? value.selection.end : value.text.length;
        final next = value.text.replaceRange(start, end, token);
        _messageController.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: start + token.length));
        _messageFocus.requestFocus();
      });
    } else if (_activePanel == 'sticker') {
      content = _GiphyPanel(key: const ValueKey('giphy_stickers'), isSticker: true, apiKey: _kGiphyApiKey, onSelected: _sendSticker);
    } else if (_activePanel == 'gif') {
      content = _GiphyPanel(key: const ValueKey('giphy_gifs'), isSticker: false, apiKey: _kGiphyApiKey, onSelected: _sendGif);
    } else {
      content = EmojiPicker(
        textEditingController: _messageController,
        config: Config(
          height: 272,
          emojiViewConfig: EmojiViewConfig(backgroundColor: bg, columns: 8, emojiSizeMax: 28),
          categoryViewConfig: CategoryViewConfig(
            backgroundColor: bg,
            indicatorColor: _kAccent,
            iconColorSelected: _kAccent,
            iconColor: theme.colorScheme.onSurface.withOpacity(0.55),
          ),
          bottomActionBarConfig: BottomActionBarConfig(
            backgroundColor: bg,
            buttonColor: Colors.transparent,
            buttonIconColor: theme.colorScheme.onSurface.withOpacity(0.7),
          ),
          searchViewConfig: SearchViewConfig(backgroundColor: bg),
        ),
      );
    }
    return Container(
      height: 340,
      color: bg,
      child: Column(children: [Expanded(child: content), _buildPanelTabs(theme, isDark)]),
    );
  }

  Widget _buildPanelTabs(ThemeData theme, bool isDark) {
    Widget tab(IconData icon, String key) {
      final selected = _activePanel == key;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _activePanel = key),
        child: Container(
          width: 54,
          height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? (isDark ? const Color(0xFF2B394A) : const Color(0xFFE9E9EC)) : Colors.transparent,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Tooltip(message: key == 'gif' ? 'GIF' : key[0].toUpperCase() + key.substring(1), child: Icon(icon, size: 22, color: selected ? _kAccent : theme.colorScheme.onSurface.withOpacity(0.55))),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: SafeArea(
        top: false,
        child: Center(
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1F2C34) : Colors.white,
              borderRadius: BorderRadius.circular(26),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 8, offset: const Offset(0, 2))],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [tab(Icons.emoji_emotions_outlined, 'emoji'), tab(Icons.gif, 'gif'), tab(Icons.sticky_note_2_outlined, 'sticker'), tab(Icons.auto_awesome, 'custom')]),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // ATTACHMENT SHEET (gallery / files / music / location)
  // ═══════════════════════════════════════════════════════════════════════
  void _showAttachmentSheet() {
    _selectedBottomTab = 0;
    _selectedAssets.clear();
    _assetsFuture = _loadAssets(RequestType.common);
    _audioFuture = null;
    _musicSearch.clear();
    FocusScope.of(context).unfocus();
    if (_activePanel != null) setState(() => _activePanel = null);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setModalState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final bg = isDark ? const Color(0xFF17212B) : Colors.white;
            return Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
              child: Container(
                height: MediaQuery.of(ctx).size.height * 0.85,
                decoration: BoxDecoration(color: bg, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                  child: Stack(
                    children: [
                      Column(
                        children: [
                          Container(
                            margin: const EdgeInsets.only(top: 10, bottom: 10),
                            height: 4,
                            width: 40,
                            decoration: BoxDecoration(color: Colors.grey[400], borderRadius: BorderRadius.circular(2)),
                          ),
                          Expanded(child: _buildBottomSheetContent(_selectedBottomTab, setModalState)),
                        ],
                      ),
                      if (_selectedBottomTab == 0 && _selectedAssets.isNotEmpty)
                        Positioned(
                          right: 16,
                          bottom: 96 + MediaQuery.of(ctx).padding.bottom,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _kAccent,
                              foregroundColor: Colors.white,
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            ),
                            icon: const Icon(Icons.auto_fix_high, size: 18),
                            label: Text(_selectedAssets.length > 1 ? 'Edit & post (${_selectedAssets.length})' : 'Edit & post'),
                            onPressed: () => _openEditor(List<AssetEntity>.from(_selectedAssets), 0),
                          ),
                        ),
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: 12 + MediaQuery.of(ctx).padding.bottom,
                        child: _buildBottomTabBar(setModalState),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildBottomSheetContent(int index, StateSetter setModalState) {
    switch (index) {
      case 0:
        return _buildCustomImagePicker(setModalState);
      case 1:
        return _buildFilePicker();
      case 2:
        return _buildMusicPicker(setModalState);
      case 3:
        return _LocationTab(
          onSendCurrent: (p) {
            Navigator.pop(context);
            _sendLocation(p);
          },
          onShareLive: (p, d) {
            Navigator.pop(context);
            _shareLive(p, d);
          },
        );
      default:
        return const Center(child: Text('Select an option'));
    }
  }

  Widget _buildCustomImagePicker(StateSetter setModalState) {
    return FutureBuilder<List<AssetEntity>>(
      future: _assetsFuture,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snap.hasError) {
          return Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.photo_library_outlined, size: 48, color: Colors.grey),
              const SizedBox(height: 8),
              const Text('Allow access to your photos'),
              const SizedBox(height: 8),
              TextButton(onPressed: () async => await PhotoManager.openSetting(), child: const Text('Open settings')),
              TextButton(onPressed: () => setModalState(() => _assetsFuture = _loadAssets(RequestType.common)), child: const Text('Retry')),
            ]),
          );
        }
        final assets = snap.data ?? [];
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(2, 2, 2, 110),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 2, mainAxisSpacing: 2),
          itemCount: assets.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) return _CameraPreviewTile(onTap: () => _pickFromCamera(closeSheet: true));
            final a = assets[i - 1];
            final selIndex = _selectedAssets.indexWhere((e) => e.id == a.id);
            void toggle() => setModalState(() {
                  if (selIndex >= 0) {
                    _selectedAssets.removeAt(selIndex);
                  } else {
                    _selectedAssets.add(a);
                  }
                });
            return _AssetThumb(
              key: ValueKey(a.id),
              entity: a,
              selectedIndex: selIndex,
              onSelect: toggle,
              // Tapping the picture opens the editor; with a selection running it adds to it instead.
              onTap: () {
                if (_selectedAssets.isNotEmpty && selIndex < 0) {
                  toggle();
                } else if (selIndex >= 0) {
                  _openEditor(List<AssetEntity>.from(_selectedAssets), selIndex);
                } else {
                  _openEditor([a], 0);
                }
              },
            );
          },
        );
      },
    );
  }

  Widget _buildListTile(IconData icon, Color color, String title, String subtitle, {required VoidCallback onTap}) {
    return ListTile(
      leading: CircleAvatar(backgroundColor: color, child: Icon(icon, color: Colors.white)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text(subtitle, style: TextStyle(color: Colors.grey[600])),
      onTap: onTap,
    );
  }

  Widget _buildFilePicker() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
      children: [
        _buildListTile(Icons.storage, Colors.green, 'Internal Storage', 'Browse your file system', onTap: () async {
          FilePickerResult? result = await FilePicker.platform.pickFiles();
          if (result != null && result.files.single.path != null) {
            if (!mounted) return;
            Navigator.pop(context);
            await _uploadAndSendFile(File(result.files.single.path!), result.files.single.name);
          }
        }),
        _buildListTile(Icons.videocam, Colors.orange, 'Video', 'Pick a video and trim / edit it', onTap: () async {
          Navigator.pop(context);
          final asset = await showLumaGalleryPicker(context, title: 'Choose video', allowVideos: true);
          if (asset == null || !mounted) return;
          if (asset.type != AssetType.video) {
            _showSnack('Please select a video');
            return;
          }
          final file = await asset.originFile;
          if (file == null) {
            _showSnack('Could not open selected video');
            return;
          }
          await _editFilesAndSend([_EdSrc.file(file, isVideo: true)]);
        }),
      ],
    );
  }

  Widget _buildMusicPicker(StateSetter setModalState) {
    _audioFuture ??= _loadAssets(RequestType.audio, size: 200);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12.0),
          child: TextField(
            controller: _musicSearch,
            onChanged: (_) => setModalState(() {}),
            decoration: InputDecoration(
              hintText: 'Search music',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: Colors.grey.withOpacity(0.15),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none),
            ),
          ),
        ),
        ListTile(
          leading: const CircleAvatar(backgroundColor: Colors.blue, child: Icon(Icons.audio_file, color: Colors.white)),
          title: const Text('Pick Audio File from Device'),
          subtitle: const Text('Select an MP3 or M4A'),
          onTap: () async {
            FilePickerResult? result = await FilePicker.platform.pickFiles(type: FileType.audio);
            if (result != null && result.files.single.path != null) {
              if (!mounted) return;
              Navigator.pop(context);
              _showSnack('Uploading audio...');
              final file = File(result.files.single.path!);
              final url = await CloudinaryService.uploadAudio(file, 'luma/music');
              if (url != null) {
                if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
                await _postMessage({'type': 'audio', 'media_type': 'audio', 'media_url': url, 'file_name': result.files.single.name});
              } else {
                _showSnack('Upload failed');
              }
            }
          },
        ),
        Expanded(
          child: FutureBuilder<List<AssetEntity>>(
            future: _audioFuture,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
              if (snap.hasError) {
                return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Allow access to your music'),
                    TextButton(onPressed: () async => await PhotoManager.openSetting(), child: const Text('Open settings')),
                    TextButton(onPressed: () => setModalState(() => _audioFuture = _loadAssets(RequestType.audio, size: 200)), child: const Text('Retry')),
                  ]),
                );
              }
              final q = _musicSearch.text.trim().toLowerCase();
              final items = (snap.data ?? []).where((a) => q.isEmpty || (a.title ?? '').toLowerCase().contains(q)).toList();
              if (items.isEmpty) return const Center(child: Text('No music found'));
              return ListView.builder(
                padding: const EdgeInsets.only(bottom: 110),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final a = items[i];
                  final title = (a.title == null || a.title!.isEmpty) ? 'Audio' : a.title!;
                  return ListTile(
                    leading: const CircleAvatar(backgroundColor: _kAccent, child: Icon(Icons.music_note, color: Colors.white)),
                    title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(_fmtDur(a.duration), style: TextStyle(color: Colors.grey[600])),
                    onTap: () async {
                      final file = await a.file;
                      if (file == null) {
                        _showSnack('Could not read this file');
                        return;
                      }
                      if (!mounted) return;
                      Navigator.pop(context);
                      _showSnack('Uploading audio...');
                      final url = await CloudinaryService.uploadAudio(file, 'luma/music');
                      if (url != null) {
                        if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
                        await _postMessage({'type': 'audio', 'media_type': 'audio', 'media_url': url, 'file_name': title, 'duration': a.duration});
                      } else {
                        _showSnack('Upload failed');
                      }
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildBottomTabBar(StateSetter setModalState) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2C34) : Colors.white,
        borderRadius: BorderRadius.circular(32),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.18), blurRadius: 12, offset: const Offset(0, 3))],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildTabIcon(Icons.photo_library_outlined, 'Gallery', 0, setModalState),
          _buildTabIcon(Icons.insert_drive_file_outlined, 'File', 1, setModalState),
          _buildTabIcon(Icons.play_circle_outline, 'Music', 2, setModalState),
          _buildTabIcon(Icons.location_on_outlined, 'Location', 3, setModalState),
        ],
      ),
    );
  }

  Widget _buildTabIcon(IconData icon, String label, int index, StateSetter setModalState) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = isDark ? Colors.white70 : Colors.black87;
    final isSelected = _selectedBottomTab == index;
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: GestureDetector(
        onTap: () => setModalState(() => _selectedBottomTab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? _kAccent.withOpacity(0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: isSelected ? _kAccent : base, size: 24),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  color: isSelected ? _kAccent : base,
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// COMMENTS (stored in chats/{channel}/messages/{post}/comments)
// ═══════════════════════════════════════════════════════════════════════════
class _CommentsScreen extends StatefulWidget {
  final String channelId;
  final String postId;
  final String postPreview;
  final String meId;
  final bool isAdmin;
  final bool isMember;

  const _CommentsScreen({
    required this.channelId,
    required this.postId,
    required this.postPreview,
    required this.meId,
    required this.isAdmin,
    required this.isMember,
  });

  @override
  State<_CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends State<_CommentsScreen> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  final Map<String, Map<String, dynamic>> _users = {};
  final Set<String> _fetching = {};
  bool _sending = false;

  DocumentReference<Map<String, dynamic>> get _postRef => FirebaseFirestore.instance
      .collection('chats')
      .doc(widget.channelId)
      .collection('messages')
      .doc(widget.postId);
  CollectionReference<Map<String, dynamic>> get _comments => _postRef.collection('comments');

  @override
  void dispose() {
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _fetchUser(String uid) async {
    if (_users.containsKey(uid) || !_fetching.add(uid)) return;
    try {
      final d = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      if (d.exists && d.data() != null && mounted) setState(() => _users[uid] = d.data()!);
    } catch (_) {}
  }

  /// The comment and the post's counter change in ONE atomic batch,
  /// so the count can no longer drift when one of the writes fails.
  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final id = const Uuid().v4();
    try {
      final batch = FirebaseFirestore.instance.batch();
      batch.set(_comments.doc(id), {
        'id': id,
        'sender_id': widget.meId,
        'text': text,
        'created_at': FieldValue.serverTimestamp(),
      });
      batch.update(_postRef, {'comments_count': FieldValue.increment(1)});
      await batch.commit();
      _ctrl.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(LumaToast.friendlyError('Could not send comment: $e'))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(String id) async {
    try {
      final batch = FirebaseFirestore.instance.batch();
      batch.delete(_comments.doc(id));
      batch.update(_postRef, {'comments_count': FieldValue.increment(-1)});
      await batch.commit();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(LumaToast.friendlyError('Could not delete: $e'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(title: const Text('Comments')),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: _kAccent.withOpacity(0.08),
              border: const Border(left: BorderSide(color: _kAccent, width: 3)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(widget.postPreview, maxLines: 3, overflow: TextOverflow.ellipsis),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _comments.orderBy('created_at').snapshots(),
              builder: (context, snap) {
                if (snap.hasError) {
                  final denied = snap.error.toString().contains('permission-denied');
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        denied ? 'Firestore rules do not allow reading comments yet (permission-denied).' : 'Could not load comments: ${snap.error}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final docs = snap.data!.docs;
                if (docs.isEmpty) return const Center(child: Text('No comments yet'));
                for (final d in docs) {
                  final uid = d.data()['sender_id']?.toString();
                  if (uid != null) _fetchUser(uid);
                }
                return ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  itemCount: docs.length,
                  itemBuilder: (context, i) {
                    final d = docs[i];
                    final data = d.data();
                    final uid = data['sender_id']?.toString();
                    final u = uid != null ? _users[uid] : null;
                    final name = (u?[_kUserNameField] ?? 'Member').toString();
                    final avatar = u?[_kUserAvatarField]?.toString();
                    final ts = data['created_at'];
                    final time = ts is Timestamp ? DateFormat('d MMM, HH:mm').format(ts.toDate()) : '';
                    final canDelete = uid == widget.meId || widget.isAdmin;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 17,
                            backgroundColor: _colorForUid(uid).withOpacity(0.25),
                            backgroundImage: (avatar != null && avatar.isNotEmpty) ? CachedNetworkImageProvider(avatar) : null,
                            child: (avatar == null || avatar.isEmpty)
                                ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?', style: TextStyle(color: _colorForUid(uid), fontWeight: FontWeight.bold))
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                              decoration: BoxDecoration(
                                color: isDark ? const Color(0xFF1F2C34) : const Color(0xFFF1F3F5),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: _colorForUid(uid)))),
                                    const Spacer(),
                                    Text(time, style: const TextStyle(fontSize: 10.5, color: Colors.grey)),
                                  ]),
                                  const SizedBox(height: 2),
                                  Text((data['text'] ?? '').toString(), style: const TextStyle(fontSize: 14.5)),
                                ],
                              ),
                            ),
                          ),
                          if (canDelete)
                            IconButton(
                              tooltip: 'Delete comment',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.delete_outline, size: 18, color: Colors.grey),
                              onPressed: () => _delete(d.id),
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (widget.isMember)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1F2C34) : Colors.white,
                          borderRadius: BorderRadius.circular(26),
                          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.10), blurRadius: 6, offset: const Offset(0, 2))],
                        ),
                        child: TextField(
                          controller: _ctrl,
                          minLines: 1,
                          maxLines: 4,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            hintText: 'Comment',
                            hintStyle: TextStyle(color: Colors.grey[500]),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Semantics(
                      button: true,
                      label: 'Send comment',
                      child: GestureDetector(
                        onTap: _send,
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: const BoxDecoration(color: _kAccent, shape: BoxShape.circle),
                          child: _sending
                              ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.send, color: Colors.white, size: 22),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            const SafeArea(
              top: false,
              child: Padding(padding: EdgeInsets.all(14), child: Text('Join the channel to comment', style: TextStyle(color: Colors.grey))),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// IN-CHAT SEARCH (Messages / Media / Links / Files)
// ═══════════════════════════════════════════════════════════════════════════
class _ChatSearchScreen extends StatefulWidget {
  final int initialTab;
  final List<Map<String, dynamic>> Function() getMessages;
  final Future<bool> Function() loadOlder;
  final bool Function() hasMore;
  final String Function(String? uid) nameOf;
  final String? Function(String? uid) avatarOf;

  const _ChatSearchScreen({
    required this.initialTab,
    required this.getMessages,
    required this.loadOlder,
    required this.hasMore,
    required this.nameOf,
    required this.avatarOf,
  });

  @override
  State<_ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends State<_ChatSearchScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this, initialIndex: widget.initialTab.clamp(0, 3));
  final _ctrl = TextEditingController();
  bool _loadingMore = false;

  @override
  void dispose() {
    _tabs.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  String get _q => _ctrl.text.trim().toLowerCase();

  Future<void> _more() async {
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    await widget.loadOlder();
    if (mounted) setState(() => _loadingMore = false);
  }

  Widget _loadMoreTile() {
    if (!widget.hasMore()) return const SizedBox(height: 24);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Center(
        child: _loadingMore
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
            : TextButton(onPressed: _more, child: const Text('Load older messages')),
      ),
    );
  }

  Widget _hint(String t) => Center(child: Text(t, style: TextStyle(color: Colors.grey[500])));

  Widget _avatar(String? uid, {double r = 18}) {
    final a = widget.avatarOf(uid);
    final name = widget.nameOf(uid);
    return CircleAvatar(
      radius: r,
      backgroundColor: _colorForUid(uid).withOpacity(0.25),
      backgroundImage: (a != null && a.isNotEmpty) ? CachedNetworkImageProvider(a) : null,
      child: (a == null || a.isEmpty) ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?', style: TextStyle(color: _colorForUid(uid))) : null,
    );
  }

  Widget _messagesTab() {
    final q = _q;
    if (q.isEmpty) return _hint('Type to search messages');
    final res = widget
        .getMessages()
        .where((m) => (m['type'] ?? 'text') == 'text' && _stripFormatting((m['text'] ?? '').toString()).toLowerCase().contains(q))
        .toList();
    return ListView(
      children: [
        if (res.isEmpty) Padding(padding: const EdgeInsets.all(24), child: _hint('No results in loaded messages')),
        ...res.map((m) => ListTile(
              leading: _avatar(m['sender_id']?.toString()),
              title: Text(widget.nameOf(m['sender_id']?.toString()), style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(_stripFormatting((m['text'] ?? '').toString()), maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: Text(DateFormat('d MMM').format(_msgTime(m)), style: const TextStyle(fontSize: 12)),
              onTap: () => Navigator.pop(context, m['id'].toString()),
            )),
        _loadMoreTile(),
      ],
    );
  }

  Widget _mediaTab() {
    final items = widget.getMessages().where((m) {
      final t = (m['type'] ?? '').toString();
      return (t == 'image' || t == 'video' || t == 'gif' || t == 'album') && m['media_url'] != null;
    }).toList();
    return CustomScrollView(
      slivers: [
        if (items.isEmpty)
          SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(32), child: _hint('No media in loaded messages')))
        else
          SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 2, mainAxisSpacing: 2),
            delegate: SliverChildBuilderDelegate((context, i) {
              final m = items[i];
              final media = _mediaItemsOf(m);
              final first = media.isNotEmpty ? media.first : _MediaItem(m['media_url'].toString(), m['type'] == 'video');
              final src = first.isVideo ? _videoThumb(first.url) : first.url;
              final isAlbum = m['type'] == 'album';
              return GestureDetector(
                onTap: () => Navigator.pop(context, m['id'].toString()),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    src == null
                        ? Container(color: Colors.black87)
                        : CachedNetworkImage(
                            imageUrl: src,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) => Container(color: Colors.black87, child: const Icon(Icons.broken_image, color: Colors.grey)),
                          ),
                    if (first.isVideo) const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 34)),
                    if (isAlbum)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                          child: Text('${media.length}', style: const TextStyle(color: Colors.white, fontSize: 11)),
                        ),
                      ),
                  ],
                ),
              );
            }, childCount: items.length),
          ),
        SliverToBoxAdapter(child: _loadMoreTile()),
      ],
    );
  }

  Widget _linksTab() {
    final q = _q;
    final entries = <MapEntry<String, Map<String, dynamic>>>[];
    for (final m in widget.getMessages()) {
      if ((m['type'] ?? 'text') != 'text') continue;
      final text = (m['text'] ?? '').toString();
      for (final match in RegExp(r'https?://[^\s]+').allMatches(text)) {
        var u = match.group(0)!;
        while (u.isNotEmpty && '.,;:!?)'.contains(u[u.length - 1])) {
          u = u.substring(0, u.length - 1);
        }
        if (u.isEmpty) continue;
        if (q.isEmpty || u.toLowerCase().contains(q) || text.toLowerCase().contains(q)) entries.add(MapEntry(u, m));
      }
    }
    return ListView(
      children: [
        if (entries.isEmpty) Padding(padding: const EdgeInsets.all(32), child: _hint('No links in loaded messages')),
        ...entries.map((e) => ListTile(
              leading: const CircleAvatar(backgroundColor: _kAccent, child: Icon(Icons.link, color: Colors.white)),
              title: Text(e.key, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _kAccent)),
              subtitle: Text('${widget.nameOf(e.value['sender_id']?.toString())} · ${DateFormat('d MMM').format(_msgTime(e.value))}'),
              trailing: IconButton(tooltip: 'Open link', icon: const Icon(Icons.open_in_new, size: 20), onPressed: () => _openUrl(e.key)),
              onTap: () => Navigator.pop(context, e.value['id'].toString()),
            )),
        _loadMoreTile(),
      ],
    );
  }

  Widget _filesTab() {
    final q = _q;
    final items = widget.getMessages().where((m) {
      final t = (m['type'] ?? '').toString();
      if (!(t == 'file' || (t == 'audio' && m['file_name'] != null))) return false;
      return q.isEmpty || (m['file_name'] ?? '').toString().toLowerCase().contains(q);
    }).toList();
    return ListView(
      children: [
        if (items.isEmpty) Padding(padding: const EdgeInsets.all(32), child: _hint('No files in loaded messages')),
        ...items.map((m) => ListTile(
              leading: CircleAvatar(
                backgroundColor: _kAccent,
                child: Icon(m['type'] == 'audio' ? Icons.music_note : Icons.insert_drive_file, color: Colors.white),
              ),
              title: Text((m['file_name'] ?? 'File').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${widget.nameOf(m['sender_id']?.toString())} · ${DateFormat('d MMM').format(_msgTime(m))}'),
              onTap: () => Navigator.pop(context, m['id'].toString()),
            )),
        _loadMoreTile(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _ctrl,
          autofocus: widget.initialTab == 0,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(hintText: 'Search', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false),
        ),
        actions: [
          if (_ctrl.text.isNotEmpty)
            IconButton(
              tooltip: 'Clear',
              icon: const Icon(Icons.close),
              onPressed: () {
                _ctrl.clear();
                setState(() {});
              },
            ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [Tab(text: 'Messages'), Tab(text: 'Media'), Tab(text: 'Links'), Tab(text: 'Files')],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [_messagesTab(), _mediaTab(), _linksTab(), _filesTab()],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// RICH TEXT (bold / italic / mono / spoiler / links / @mentions)
// ═══════════════════════════════════════════════════════════════════════════
class _RichMessageText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final List<String> mentionNames;
  final Color mentionColor;
  final Color linkColor;
  final int? maxLines;

  /// null = old post that used ** __ ` || markers. Non-null = formatted with entities.
  final List<_FmtSpan>? entities;

  const _RichMessageText({
    required this.text,
    required this.style,
    required this.mentionNames,
    required this.mentionColor,
    required this.linkColor,
    this.maxLines,
    this.entities,
  });

  @override
  State<_RichMessageText> createState() => _RichMessageTextState();
}

class _RichMessageTextState extends State<_RichMessageText> {
  final List<TapGestureRecognizer> _recs = [];
  final Set<int> _revealed = {};

  @override
  void dispose() {
    for (final r in _recs) {
      r.dispose();
    }
    super.dispose();
  }

  List<InlineSpan> _mentionSpans(String s, TextStyle base) {
    if (widget.mentionNames.isEmpty || s.isEmpty) return [TextSpan(text: s, style: base)];
    final names = [...widget.mentionNames]..sort((a, b) => b.length.compareTo(a.length));
    final re = RegExp('@(${names.map(RegExp.escape).join('|')})(?=\\s|\$|[.,!?;:])');
    final out = <InlineSpan>[];
    var last = 0;
    for (final m in re.allMatches(s)) {
      if (m.start > last) out.add(TextSpan(text: s.substring(last, m.start), style: base));
      out.add(TextSpan(text: m.group(0), style: base.copyWith(color: widget.mentionColor, fontWeight: FontWeight.w700)));
      last = m.end;
    }
    if (last < s.length) out.add(TextSpan(text: s.substring(last), style: base));
    return out;
  }

  /// Plain text with tappable links.
  List<InlineSpan> _linkSpans(String s, TextStyle base) {
    final out = <InlineSpan>[];
    var last = 0;
    for (final m in RegExp(r'https?://[^\s]+').allMatches(s)) {
      if (m.start > last) out.addAll(_mentionSpans(s.substring(last, m.start), base));
      var url = m.group(0)!;
      var trail = '';
      while (url.isNotEmpty && '.,;:!?)'.contains(url[url.length - 1])) {
        trail = url[url.length - 1] + trail;
        url = url.substring(0, url.length - 1);
      }
      final target = url;
      final rec = TapGestureRecognizer()..onTap = () => _openUrl(target);
      _recs.add(rec);
      out.add(TextSpan(text: url, style: base.copyWith(color: widget.linkColor, decoration: TextDecoration.underline), recognizer: rec));
      if (trail.isNotEmpty) out.add(TextSpan(text: trail, style: base));
      last = m.end;
    }
    if (last < s.length) out.addAll(_mentionSpans(s.substring(last), base));
    return out;
  }

  // ───── entity mode ─────
  List<InlineSpan> _entitySpans(String text, List<_FmtSpan> ents, TextStyle base) {
    final cuts = <int>{0, text.length};
    for (final e in ents) {
      cuts.add(e.start.clamp(0, text.length).toInt());
      cuts.add(e.end.clamp(0, text.length).toInt());
    }
    final pts = cuts.toList()..sort();
    final out = <InlineSpan>[];
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      if (a == b) continue;
      final covering = ents.where((e) => e.start <= a && e.end >= b).toList();
      final types = covering.map((e) => e.type).toSet();
      final piece = text.substring(a, b);
      var st = _fmtStyle(types, base, linkColor: widget.linkColor);
      final link = covering.where((e) => e.type == 'l').toList();
      final spoiler = covering.where((e) => e.type == 'sp').toList();
      if (spoiler.isNotEmpty) {
        final ref = spoiler.first.ref;
        final revealed = _revealed.contains(ref);
        if (!revealed) {
          final rec = TapGestureRecognizer()..onTap = () => setState(() => _revealed.add(ref));
          _recs.add(rec);
          out.add(TextSpan(
            text: piece,
            style: st.copyWith(color: Colors.transparent, backgroundColor: (base.color ?? Colors.black).withOpacity(0.5), decoration: TextDecoration.none),
            recognizer: rec,
          ));
          continue;
        }
      }
      if (link.isNotEmpty && link.first.url != null) {
        final target = link.first.url!;
        final rec = TapGestureRecognizer()..onTap = () => _openUrl(target.contains('://') ? target : 'https://$target');
        _recs.add(rec);
        out.add(TextSpan(text: piece, style: st, recognizer: rec));
      } else if (types.contains('m')) {
        out.add(TextSpan(text: piece, style: st));
      } else {
        out.addAll(_linkSpans(piece, st));
      }
    }
    return out;
  }

  Widget _entityBody(String text, List<_FmtSpan> ents) {
    final quotes = ents.where((e) => e.type == 'q').toList()..sort((a, b) => a.start.compareTo(b.start));
    final inline = ents.where((e) => e.type != 'q').toList();
    if (quotes.isEmpty) {
      return Text.rich(
        TextSpan(children: _entitySpans(text, inline, widget.style)),
        maxLines: widget.maxLines,
        overflow: widget.maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      );
    }
    final parts = <Widget>[];
    void seg(int a, int b, bool quote, {bool prevQuote = false, bool nextQuote = false}) {
      if (!quote) {
        if (prevQuote && a < b && text[a] == '\n') a++;
        if (nextQuote && b > a && text[b - 1] == '\n') b--;
      }
      if (a >= b) return;
      final sub = <_FmtSpan>[];
      for (final e in inline) {
        if (e.end > a && e.start < b) {
          final c = _FmtSpan(math.max(e.start, a) - a, math.min(e.end, b) - a, e.type, e.url)..ref = e.ref;
          sub.add(c);
        }
      }
      final w = Text.rich(TextSpan(children: _entitySpans(text.substring(a, b), sub, widget.style)));
      if (quote) {
        parts.add(Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.fromLTRB(9, 4, 8, 4),
          decoration: BoxDecoration(
            color: widget.linkColor.withOpacity(0.08),
            border: Border(left: BorderSide(color: widget.linkColor, width: 3)),
          ),
          child: w,
        ));
      } else {
        parts.add(w);
      }
    }

    var pos = 0;
    for (final q in quotes) {
      if (q.start < pos) continue;
      seg(pos, q.start, false, prevQuote: pos > 0, nextQuote: true);
      seg(q.start, q.end, true);
      pos = q.end;
    }
    seg(pos, text.length, false, prevQuote: true);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: parts);
  }

  // ───── legacy mode (old posts with ** __ ` || markers) ─────
  List<InlineSpan> _parse(String text, TextStyle base) {
    final spans = <InlineSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*|__(.+?)__|`(.+?)`|\|\|(.+?)\|\||(https?://[^\s]+)', dotAll: true);
    var last = 0;
    var spoilerIdx = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > last) spans.addAll(_mentionSpans(text.substring(last, m.start), base));
      if (m.group(1) != null) {
        spans.addAll(_mentionSpans(m.group(1)!, base.copyWith(fontWeight: FontWeight.w700)));
      } else if (m.group(2) != null) {
        spans.addAll(_mentionSpans(m.group(2)!, base.copyWith(fontStyle: FontStyle.italic)));
      } else if (m.group(3) != null) {
        spans.add(TextSpan(
          text: m.group(3),
          style: base.copyWith(fontFamily: 'monospace', backgroundColor: (base.color ?? Colors.black).withOpacity(0.12)),
        ));
      } else if (m.group(4) != null) {
        final idx = spoilerIdx++;
        final revealed = _revealed.contains(idx);
        final rec = TapGestureRecognizer()..onTap = () => setState(() => _revealed.add(idx));
        _recs.add(rec);
        spans.add(TextSpan(
          text: m.group(4),
          style: revealed
              ? base
              : base.copyWith(color: Colors.transparent, backgroundColor: (base.color ?? Colors.black).withOpacity(0.5)),
          recognizer: revealed ? null : rec,
        ));
      } else if (m.group(5) != null) {
        var url = m.group(5)!;
        var trail = '';
        while (url.isNotEmpty && '.,;:!?)'.contains(url[url.length - 1])) {
          trail = url[url.length - 1] + trail;
          url = url.substring(0, url.length - 1);
        }
        final target = url;
        final rec = TapGestureRecognizer()..onTap = () => _openUrl(target);
        _recs.add(rec);
        spans.add(TextSpan(
          text: url,
          style: base.copyWith(color: widget.linkColor, decoration: TextDecoration.underline),
          recognizer: rec,
        ));
        if (trail.isNotEmpty) spans.add(TextSpan(text: trail, style: base));
      }
      last = m.end;
    }
    if (last < text.length) spans.addAll(_mentionSpans(text.substring(last), base));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recs) {
      r.dispose();
    }
    _recs.clear();
    final ents = widget.entities;
    if (ents != null) return _entityBody(widget.text, ents);
    return Text.rich(
      TextSpan(children: _parse(widget.text, widget.style)),
      maxLines: widget.maxLines,
      overflow: widget.maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
    );
  }
}

/// Long posts collapse to 12 lines with a Read more / Show less toggle.
class _CollapsibleText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final Color accent;
  final List<_FmtSpan>? entities;
  const _CollapsibleText({required this.text, required this.style, required this.accent, this.entities});

  @override
  State<_CollapsibleText> createState() => _CollapsibleTextState();
}

class _CollapsibleTextState extends State<_CollapsibleText> {
  static const int _lines = 12;
  bool _expanded = false;

  bool get _hasQuote => widget.entities?.any((e) => e.type == 'q') ?? false;
  bool get _long => !_hasQuote && (widget.text.length > 500 || '\n'.allMatches(widget.text).length >= _lines);

  @override
  Widget build(BuildContext context) {
    final long = _long;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _RichMessageText(
          text: widget.text,
          entities: widget.entities,
          style: widget.style,
          mentionNames: const [],
          mentionColor: widget.accent,
          linkColor: widget.accent,
          maxLines: (long && !_expanded) ? _lines : null,
        ),
        if (long)
          GestureDetector(
            onTap: () => setState(() => _expanded = !_expanded),
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 2),
              child: Text(_expanded ? 'Show less' : 'Read more', style: TextStyle(color: widget.accent, fontSize: 13.5, fontWeight: FontWeight.w700)),
            ),
          ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// VIDEO BUBBLE (poster first, loads the video only when tapped)
// ═══════════════════════════════════════════════════════════════════════════
class _VideoBubble extends StatefulWidget {
  final String url;
  final String? poster;
  final VoidCallback? onExpand;
  const _VideoBubble({super.key, required this.url, this.poster, this.onExpand});

  @override
  State<_VideoBubble> createState() => _VideoBubbleState();
}

class _VideoBubbleState extends State<_VideoBubble> {
  VideoPlayerController? _c;
  bool _loading = false;
  bool _error = false;

  void _tick() {
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    final existing = _c;
    if (existing != null) {
      if (existing.value.isPlaying) {
        existing.pause();
      } else {
        existing.play();
      }
      setState(() {});
      return;
    }
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
      await c.initialize();
      if (!mounted) {
        c.dispose();
        return;
      }
      c.addListener(_tick);
      await c.play();
      setState(() {
        _c = c;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  @override
  void dispose() {
    _c?.removeListener(_tick);
    _c?.dispose();
    super.dispose();
  }

  Widget _circleBtn(IconData icon, {double size = 30}) => Container(
        padding: const EdgeInsets.all(10),
        decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
        child: Icon(icon, color: Colors.white, size: size),
      );

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final ready = c != null && c.value.isInitialized;
    Widget body;
    if (ready) {
      final raw = c.value.aspectRatio == 0 ? 16 / 9 : c.value.aspectRatio;
      final ar = raw.clamp(0.6, 2.4).toDouble();
      body = AspectRatio(
        aspectRatio: ar,
        child: Stack(
          alignment: Alignment.center,
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            ClipRect(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
              ),
            ),
            if (!c.value.isPlaying) _circleBtn(Icons.play_arrow, size: 34),
            Positioned(left: 0, right: 0, bottom: 0, child: VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.only(top: 6))),
          ],
        ),
      );
    } else {
      body = AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.center,
          children: [
            const ColoredBox(color: Colors.black),
            if (widget.poster != null)
              CachedNetworkImage(imageUrl: widget.poster!, fit: BoxFit.cover, errorWidget: (_, __, ___) => const SizedBox.shrink()),
            Center(
              child: _loading
                  ? const SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                  : _error
                      ? Column(mainAxisSize: MainAxisSize.min, children: const [
                          Icon(Icons.error_outline, color: Colors.white70),
                          SizedBox(height: 4),
                          Text('Could not play. Tap to retry', style: TextStyle(color: Colors.white70, fontSize: 12)),
                        ])
                      : _circleBtn(Icons.play_arrow, size: 34),
            ),
          ],
        ),
      );
    }
    return SizedBox(
      width: double.infinity,
      child: Stack(
        children: [
          GestureDetector(onTap: _loading ? null : _start, child: body),
          if (widget.onExpand != null)
            Positioned(
              top: 6,
              right: 6,
              child: Tooltip(
                message: 'Full screen',
                child: GestureDetector(
                  onTap: () {
                    _c?.pause();
                    widget.onExpand!();
                  },
                  child: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                    child: const Icon(Icons.fullscreen, size: 18, color: Colors.white),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// LINK PREVIEW (real Open Graph fetch, cached)
// ═══════════════════════════════════════════════════════════════════════════
class _LinkPreviewData {
  final String url;
  final String host;
  final String? title;
  final String? description;
  final String? image;
  const _LinkPreviewData({required this.url, required this.host, this.title, this.description, this.image});
}

final Map<String, Future<_LinkPreviewData>> _linkPreviewCache = {};

String _unescapeHtml(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&#x27;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .trim();

Future<_LinkPreviewData> _loadLinkPreview(String url) {
  return _linkPreviewCache.putIfAbsent(url, () async {
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? url;
    try {
      final res = await http.get(uri!, headers: {'User-Agent': 'Mozilla/5.0 (compatible; LumaChatBot/1.0)'}).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return _LinkPreviewData(url: url, host: host);
      final body = res.body.length > 200000 ? res.body.substring(0, 200000) : res.body;

      String? meta(String prop) {
        final r1 = RegExp('''<meta[^>]+(?:property|name)=["']$prop["'][^>]*content=["']([^"']*)["']''', caseSensitive: false).firstMatch(body);
        if (r1 != null) return r1.group(1);
        final r2 = RegExp('''<meta[^>]+content=["']([^"']*)["'][^>]*(?:property|name)=["']$prop["']''', caseSensitive: false).firstMatch(body);
        return r2?.group(1);
      }

      var title = meta('og:title') ?? meta('twitter:title');
      title ??= RegExp(r'<title[^>]*>([^<]*)</title>', caseSensitive: false).firstMatch(body)?.group(1);
      final desc = meta('og:description') ?? meta('description') ?? meta('twitter:description');
      var image = meta('og:image') ?? meta('twitter:image');
      if (image != null && image.isNotEmpty) {
        image = uri.resolve(_unescapeHtml(image)).toString();
      }
      return _LinkPreviewData(
        url: url,
        host: host,
        title: (title == null || title.trim().isEmpty) ? null : _unescapeHtml(title),
        description: (desc == null || desc.trim().isEmpty) ? null : _unescapeHtml(desc),
        image: (image == null || image.isEmpty) ? null : image,
      );
    } catch (_) {
      return _LinkPreviewData(url: url, host: host);
    }
  });
}

class _LinkPreviewCard extends StatefulWidget {
  final String url;
  const _LinkPreviewCard({required this.url});

  @override
  State<_LinkPreviewCard> createState() => _LinkPreviewCardState();
}

class _LinkPreviewCardState extends State<_LinkPreviewCard> {
  late Future<_LinkPreviewData> _f;

  @override
  void initState() {
    super.initState();
    _f = _loadLinkPreview(widget.url);
  }

  @override
  void didUpdateWidget(covariant _LinkPreviewCard old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _f = _loadLinkPreview(widget.url);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_LinkPreviewData>(
      future: _f,
      builder: (context, snap) {
        final d = snap.data;
        if (d == null || (d.title == null && d.description == null && d.image == null)) return const SizedBox.shrink();
        return GestureDetector(
          onTap: () => _openUrl(d.url),
          onLongPress: () {
            Clipboard.setData(ClipboardData(text: d.url));
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(const SnackBar(content: Text('Link copied')));
          },
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            decoration: BoxDecoration(
              color: _kAccent.withOpacity(0.08),
              border: const Border(left: BorderSide(color: _kAccent, width: 3)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(d.host, style: const TextStyle(color: _kAccent, fontSize: 12, fontWeight: FontWeight.w700)),
                if (d.title != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(d.title!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                  ),
                if (d.description != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(d.description!, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                  ),
                if (d.image != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: CachedNetworkImage(
                        imageUrl: d.image!,
                        width: double.infinity,
                        height: 150,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// WAVEFORM PAINTER
// ═══════════════════════════════════════════════════════════════════════════
class _WavePainter extends CustomPainter {
  final List<double>? bars;
  final double progress;
  final Color active;
  final Color inactive;
  final bool rightAlign;
  final int maxBars;

  _WavePainter({
    required this.bars,
    required this.progress,
    required this.active,
    required this.inactive,
    this.rightAlign = false,
    this.maxBars = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final b = bars;
    final pr = _c01(progress);
    if (b == null || b.isEmpty) {
      final track = Paint()
        ..color = inactive
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      final done = Paint()
        ..color = active
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      final y = size.height / 2;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), track);
      canvas.drawLine(Offset(0, y), Offset(size.width * pr, y), done);
      canvas.drawCircle(Offset(size.width * pr, y), 5, Paint()..color = active);
      return;
    }
    final n = b.length;
    const gap = 2.0;
    final slots = (rightAlign && maxBars > n) ? maxBars : n;
    final w = math.max(1.5, (size.width - gap * (slots - 1)) / slots);
    final offset = rightAlign ? (slots - n) * (w + gap) : 0.0;
    for (var i = 0; i < n; i++) {
      final h = math.max(4.0, _c01(b[i]) * size.height);
      final x = offset + i * (w + gap);
      final played = (i + 0.5) / n <= pr;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, (size.height - h) / 2, w, h), Radius.circular(w / 2)),
        Paint()..color = played ? active : inactive,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter o) =>
      o.progress != progress || o.bars != bars || o.active != active || o.inactive != inactive || o.rightAlign != rightAlign;
}

// ═══════════════════════════════════════════════════════════════════════════
// FORWARD PICKER
// ═══════════════════════════════════════════════════════════════════════════
class _ForwardPicker extends StatefulWidget {
  final Future<List<_ChatChoice>> Function() loader;
  const _ForwardPicker({required this.loader});

  @override
  State<_ForwardPicker> createState() => _ForwardPickerState();
}

class _ForwardPickerState extends State<_ForwardPicker> {
  late final Future<List<_ChatChoice>> _f = widget.loader();
  final Set<String> _sel = {};

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: MediaQuery.of(context).size.height * 0.7,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF17212B) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: FutureBuilder<List<_ChatChoice>>(
        future: _f,
        builder: (context, snap) {
          final list = snap.data ?? [];
          return Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 8),
                height: 4,
                width: 40,
                decoration: BoxDecoration(color: Colors.grey[400], borderRadius: BorderRadius.circular(2)),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Align(alignment: Alignment.centerLeft, child: Text('Forward to…', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              ),
              Expanded(
                child: snap.connectionState == ConnectionState.waiting
                    ? const Center(child: CircularProgressIndicator())
                    : snap.hasError
                        ? const Center(child: Text('Could not load your chats'))
                        : list.isEmpty
                            ? const Center(child: Text('No chats found'))
                            : ListView.builder(
                                itemCount: list.length,
                                itemBuilder: (context, i) {
                                  final c = list[i];
                                  final on = _sel.contains(c.id);
                                  return ListTile(
                                    leading: CircleAvatar(
                                      backgroundImage: (c.avatar != null && c.avatar!.isNotEmpty) ? CachedNetworkImageProvider(c.avatar!) : null,
                                      child: (c.avatar == null || c.avatar!.isEmpty) ? Text(c.title.isNotEmpty ? c.title[0].toUpperCase() : '?') : null,
                                    ),
                                    title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                    trailing: Icon(on ? Icons.check_circle : Icons.radio_button_unchecked, color: on ? _kAccent : Colors.grey),
                                    onTap: () => setState(() => on ? _sel.remove(c.id) : _sel.add(c.id)),
                                  );
                                },
                              ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: _kAccent, foregroundColor: Colors.white, shape: const StadiumBorder()),
                      onPressed: _sel.isEmpty ? null : () => Navigator.pop(context, list.where((c) => _sel.contains(c.id)).toList()),
                      child: Text(_sel.isEmpty ? 'Select chats' : 'Forward (${_sel.length})'),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ATTACHMENT SHEET WIDGETS
// ═══════════════════════════════════════════════════════════════════════════
class _CameraPreviewTile extends StatefulWidget {
  final VoidCallback onTap;
  const _CameraPreviewTile({required this.onTap});

  @override
  State<_CameraPreviewTile> createState() => _CameraPreviewTileState();
}

class _CameraPreviewTileState extends State<_CameraPreviewTile> {
  CameraController? _controller;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) return;
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.low, enableAudio: false);
      await c.initialize();
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() => _controller = c);
    } catch (_) {}
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return GestureDetector(
      onTap: widget.onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: Colors.black87),
          if (c != null && c.value.isInitialized && c.value.previewSize != null)
            ClipRect(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(width: c.value.previewSize!.height, height: c.value.previewSize!.width, child: CameraPreview(c)),
              ),
            ),
          const Center(child: Icon(Icons.camera_alt, color: Colors.white, size: 28)),
        ],
      ),
    );
  }
}

class _AssetThumb extends StatefulWidget {
  final AssetEntity entity;
  final int selectedIndex;
  final VoidCallback onTap;
  final VoidCallback? onSelect;
  final bool showCircle;
  const _AssetThumb({super.key, required this.entity, required this.selectedIndex, required this.onTap, this.onSelect, this.showCircle = true});

  @override
  State<_AssetThumb> createState() => _AssetThumbState();
}

class _AssetThumbState extends State<_AssetThumb> {
  late final Future<Uint8List?> _thumb = widget.entity.thumbnailDataWithSize(const ThumbnailSize(300, 300));

  @override
  Widget build(BuildContext context) {
    final selected = widget.selectedIndex >= 0;
    return GestureDetector(
      onTap: widget.onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List?>(
            future: _thumb,
            builder: (context, snap) {
              if (snap.data == null) return Container(color: Colors.grey.withOpacity(0.25));
              return Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true);
            },
          ),
          if (selected) Container(color: Colors.black26),
          if (widget.entity.type == AssetType.video)
            Positioned(
              left: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                child: Text(_fmtDur(widget.entity.duration), style: const TextStyle(color: Colors.white, fontSize: 11)),
              ),
            ),
          if (widget.showCircle)
            Positioned(
              top: 0,
              right: 0,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onSelect ?? widget.onTap,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? _kAccent : Colors.black26,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: selected
                        ? Text('${widget.selectedIndex + 1}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold))
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LocationTab extends StatefulWidget {
  final void Function(Position) onSendCurrent;
  final void Function(Position, Duration) onShareLive;
  const _LocationTab({required this.onSendCurrent, required this.onShareLive});

  @override
  State<_LocationTab> createState() => _LocationTabState();
}

class _LocationTabState extends State<_LocationTab> {
  Position? _pos;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _locate();
  }

  Future<void> _locate() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw 'Turn on location services';
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) throw 'Location permission denied';
      final p = await Geolocator.getCurrentPosition().timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() {
        _pos = p;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is TimeoutException ? 'Could not get your location. Try again.' : e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _chooseDuration() async {
    final d = await showDialog<Duration>(
      context: context,
      builder: (_) => SimpleDialog(
        title: const Text('Share live location for...'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(context, const Duration(minutes: 15)), child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('15 minutes'))),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, const Duration(hours: 1)), child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('1 hour'))),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, const Duration(hours: 8)), child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('8 hours'))),
        ],
      ),
    );
    if (d != null && _pos != null) widget.onShareLive(_pos!, d);
  }

  @override
  Widget build(BuildContext context) {
    final p = _pos;
    return Column(
      children: [
        Expanded(
          child: Container(
            width: double.infinity,
            color: Colors.grey.withOpacity(0.15),
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.location_off, size: 48, color: Colors.grey),
                          Padding(padding: const EdgeInsets.all(12), child: Text(_error!, textAlign: TextAlign.center)),
                          TextButton(onPressed: _locate, child: const Text('Retry')),
                          TextButton(onPressed: () async => await Geolocator.openAppSettings(), child: const Text('Open settings')),
                        ]),
                      )
                    : FlutterMap(
                        options: MapOptions(initialCenter: LatLng(p!.latitude, p.longitude), initialZoom: 16),
                        children: [
                          TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.lumachat.app'),
                          CircleLayer(circles: [
                            CircleMarker(
                              point: LatLng(p.latitude, p.longitude),
                              radius: math.max(p.accuracy, 3),
                              useRadiusInMeter: true,
                              color: Colors.blue.withOpacity(0.12),
                              borderColor: Colors.blue.withOpacity(0.4),
                              borderStrokeWidth: 1,
                            ),
                          ]),
                          MarkerLayer(markers: [Marker(point: LatLng(p.latitude, p.longitude), width: 40, height: 40, child: const Icon(Icons.location_on, color: Colors.red, size: 40))]),
                          const SimpleAttributionWidget(source: Text('OpenStreetMap contributors')),
                        ],
                      ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 110),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                enabled: p != null,
                leading: const CircleAvatar(backgroundColor: _kAccent, child: Icon(Icons.location_on, color: Colors.white)),
                title: const Text('Send My Current Location', style: TextStyle(color: _kAccent, fontWeight: FontWeight.bold)),
                subtitle: Text(p == null ? 'Locating...' : 'Accurate to ${p.accuracy.round()} meters'),
                onTap: p == null ? null : () => widget.onSendCurrent(p),
              ),
              ListTile(
                enabled: p != null,
                leading: const CircleAvatar(backgroundColor: Colors.green, child: Icon(Icons.location_searching, color: Colors.white)),
                title: const Text('Share My Live Location for...', style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
                subtitle: const Text('Updates while the app stays open'),
                onTap: p == null ? null : _chooseDuration,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LocationViewerScreen extends StatefulWidget {
  final String chatId;
  final String msgId;
  final double lat;
  final double lng;
  final bool live;
  const _LocationViewerScreen({required this.chatId, required this.msgId, required this.lat, required this.lng, required this.live});

  @override
  State<_LocationViewerScreen> createState() => _LocationViewerScreenState();
}

class _LocationViewerScreenState extends State<_LocationViewerScreen> {
  final MapController _map = MapController();
  double? _lat;
  double? _lng;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.live ? 'Live location' : 'Location'),
        actions: [
          IconButton(
            tooltip: 'Open in maps',
            icon: const Icon(Icons.open_in_new),
            onPressed: () => _openInMaps(_lat ?? widget.lat, _lng ?? widget.lng),
          ),
        ],
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('chats').doc(widget.chatId).collection('messages').doc(widget.msgId).snapshots(),
        builder: (context, snap) {
          final data = snap.data?.data();
          final lat = (data?['latitude'] as num?)?.toDouble() ?? widget.lat;
          final lng = (data?['longitude'] as num?)?.toDouble() ?? widget.lng;
          _lat = lat;
          _lng = lng;
          final pos = LatLng(lat, lng);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            try {
              _map.move(pos, 16);
            } catch (_) {}
          });
          return FlutterMap(
            mapController: _map,
            options: MapOptions(initialCenter: pos, initialZoom: 16),
            children: [
              TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.lumachat.app'),
              MarkerLayer(markers: [Marker(point: pos, width: 40, height: 40, child: const Icon(Icons.location_on, color: Colors.red, size: 40))]),
              const SimpleAttributionWidget(source: Text('OpenStreetMap contributors')),
            ],
          );
        },
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// FULL-SCREEN MEDIA VIEWER (photos, videos, GIFs, albums)
// ═══════════════════════════════════════════════════════════════════════════
/// Pops with one of: 'forward' · 'jump' · 'comments' · 'wp_me:<url>' · 'wp_all:<url>'.
class _MediaViewerScreen extends StatefulWidget {
  final List<_MediaItem> items;
  final int initialIndex;
  final String caption;
  final String subtitle;
  final bool commentsEnabled;
  final bool canSave;
  final bool canForward;
  final bool canSetPersonalWallpaper;
  final bool canSetChannelWallpaper;
  const _MediaViewerScreen({
    required this.items,
    required this.initialIndex,
    required this.caption,
    this.subtitle = '',
    this.commentsEnabled = false,
    this.canSave = true,
    this.canForward = true,
    this.canSetPersonalWallpaper = false,
    this.canSetChannelWallpaper = false,
  });

  @override
  State<_MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<_MediaViewerScreen> {
  late final PageController _pc = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  bool _chrome = true;
  bool _zoomed = false;
  bool _saving = false;
  double _dy = 0;
  late final List<int> _turns = List<int>.filled(widget.items.length, 0);
  bool _slideshow = false;
  Timer? _slideTimer;

  bool get _isVideo => widget.items[_index].isVideo;

  @override
  void dispose() {
    _slideTimer?.cancel();
    _pc.dispose();
    super.dispose();
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final it = widget.items[_index];
    final err = await _saveMediaToGallery(it.url, it.isVideo);
    if (!mounted) return;
    setState(() => _saving = false);
    _snack(err ?? 'Saved to gallery');
  }

  Future<void> _openWith() async {
    final it = widget.items[_index];
    try {
      final f = await _downloadToTemp(it.url, it.isVideo ? 'mp4' : 'jpg');
      await OpenFilex.open(f.path);
    } catch (e) {
      _snack('Could not open: $e');
    }
  }

  void _toggleSlideshow() {
    if (_slideshow) {
      _slideTimer?.cancel();
      setState(() => _slideshow = false);
      return;
    }
    setState(() {
      _slideshow = true;
      _chrome = false;
    });
    _slideTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !_pc.hasClients) return;
      if (widget.items[_index].isVideo) return; // let videos finish
      final next = (_index + 1) % widget.items.length;
      _pc.animateToPage(next, duration: const Duration(milliseconds: 350), curve: Curves.easeOut);
    });
  }

  void _stopSlideshow() {
    if (!_slideshow) return;
    _slideTimer?.cancel();
    setState(() => _slideshow = false);
  }

  void _showDetails() {
    final it = widget.items[_index];
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17212B),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        Widget row(String k, String v) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 84, child: Text(k, style: const TextStyle(color: Colors.white54, fontSize: 13))),
                Expanded(child: Text(v, style: const TextStyle(color: Colors.white, fontSize: 13.5))),
              ]),
            );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Details', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                row('Type', it.isVideo ? 'Video' : (it.url.toLowerCase().contains('.gif') ? 'GIF' : 'Photo')),
                row('Item', '${_index + 1} of ${widget.items.length}'),
                if (widget.subtitle.isNotEmpty) row('Posted', widget.subtitle),
                if (widget.caption.trim().isNotEmpty) row('Caption', widget.caption.trim()),
                row('Link', it.url),
                const SizedBox(height: 6),
                Row(children: [
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: it.url));
                      Navigator.pop(ctx);
                      _snack('Link copied');
                    },
                    icon: const Icon(Icons.link, size: 18),
                    label: const Text('Copy link'),
                  ),
                ]),
              ],
            ),
          ),
        );
      },
    );
  }

  double get _bottomChromeHeight {
    var h = 68.0;
    if (widget.items.length > 1) h += 58;
    if (widget.caption.trim().isNotEmpty) h += 56;
    return h;
  }

  Widget _actionBtn(IconData? icon, String label, VoidCallback? onTap, {Widget? custom, bool on = false}) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              custom ?? Icon(icon, color: onTap == null ? Colors.white30 : (on ? _kAccent : Colors.white), size: 23),
              const SizedBox(height: 3),
              Text(label, style: TextStyle(color: onTap == null ? Colors.white30 : (on ? _kAccent : Colors.white70), fontSize: 10.5)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumbStrip() {
    return SizedBox(
      height: 54,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        itemCount: widget.items.length,
        itemBuilder: (_, i) {
          final it = widget.items[i];
          final sel = i == _index;
          final src = it.isVideo ? _videoThumb(it.url) : it.url;
          return GestureDetector(
            onTap: () => _pc.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 44,
              height: 44,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: sel ? _kAccent : Colors.transparent, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (src == null)
                      const ColoredBox(color: Colors.black54)
                    else
                      CachedNetworkImage(imageUrl: src, fit: BoxFit.cover, errorWidget: (_, __, ___) => const ColoredBox(color: Colors.black54)),
                    if (it.isVideo) const Center(child: Icon(Icons.play_arrow, color: Colors.white, size: 18)),
                    if (!sel) const ColoredBox(color: Colors.black38),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.items.length;
    final hasCaption = widget.caption.trim().isNotEmpty;
    final fade = (1 - (_dy.abs() / 380)).clamp(0.25, 1.0).toDouble();
    final url = widget.items[_index].url;

    return Scaffold(
      backgroundColor: Colors.black.withOpacity(fade),
      body: Stack(
        children: [
          GestureDetector(
            onVerticalDragUpdate: _zoomed ? null : (d) => setState(() => _dy += d.delta.dy),
            onVerticalDragEnd: _zoomed
                ? null
                : (d) {
                    if (_dy.abs() > 130 || d.velocity.pixelsPerSecond.dy.abs() > 900) {
                      Navigator.pop(context);
                    } else {
                      setState(() => _dy = 0);
                    }
                  },
            child: Transform.translate(
              offset: Offset(0, _dy),
              child: PageView.builder(
                controller: _pc,
                physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
                itemCount: n,
                onPageChanged: (i) => setState(() {
                  _index = i;
                  _zoomed = false;
                }),
                itemBuilder: (context, i) {
                  final it = widget.items[i];
                  Widget child;
                  if (it.isVideo) {
                    child = _ViewerVideo(
                      key: ValueKey('v_${it.url}'),
                      url: it.url,
                      active: i == _index,
                      bottomInset: _chrome ? _bottomChromeHeight : 0,
                      onTap: () {
                        _stopSlideshow();
                        setState(() => _chrome = !_chrome);
                      },
                    );
                  } else {
                    child = _ZoomableImage(
                      key: ValueKey('i_${it.url}'),
                      url: it.url,
                      onTap: () {
                        _stopSlideshow();
                        setState(() => _chrome = !_chrome);
                      },
                      onZoomChanged: (z) {
                        if (i == _index && z != _zoomed) setState(() => _zoomed = z);
                      },
                    );
                  }
                  return RotatedBox(quarterTurns: _turns[i], child: child);
                },
              ),
            ),
          ),
          // ─── top bar ───
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_chrome,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _chrome ? fade : 0,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black87, Colors.transparent]),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Row(
                      children: [
                        IconButton(tooltip: 'Close', icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (n > 1) Text('${_index + 1} of $n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                              if (widget.subtitle.isNotEmpty)
                                Text(widget.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                            ],
                          ),
                        ),
                        if (n > 1)
                          IconButton(
                            tooltip: _slideshow ? 'Stop slideshow' : 'Slideshow',
                            icon: Icon(_slideshow ? Icons.pause_circle_outline : Icons.slideshow, color: Colors.white),
                            onPressed: _toggleSlideshow,
                          ),
                        PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, color: Colors.white),
                          color: const Color(0xFF1F2C34),
                          onSelected: (v) {
                            switch (v) {
                              case 'open':
                                _openWith();
                                break;
                              case 'jump':
                                Navigator.pop(context, 'jump');
                                break;
                              case 'link':
                                Clipboard.setData(ClipboardData(text: url));
                                _snack('Link copied');
                                break;
                              case 'info':
                                _showDetails();
                                break;
                              case 'wp_me':
                                Navigator.pop(context, 'wp_me:$url');
                                break;
                              case 'wp_all':
                                Navigator.pop(context, 'wp_all:$url');
                                break;
                            }
                          },
                          itemBuilder: (_) {
                            PopupMenuItem<String> item(String v, IconData i, String t) => PopupMenuItem(
                                  value: v,
                                  child: Row(children: [Icon(i, size: 19, color: Colors.white70), const SizedBox(width: 12), Text(t, style: const TextStyle(color: Colors.white))]),
                                );
                            return [
                              item('info', Icons.info_outline, 'Details'),
                              if (widget.canSave) item('link', Icons.link, 'Copy link'),
                              if (widget.canSave) item('open', Icons.open_in_new, 'Open with…'),
                              if (!_isVideo && widget.canSetPersonalWallpaper) item('wp_me', Icons.wallpaper, 'Set as my wallpaper'),
                              if (!_isVideo && widget.canSetChannelWallpaper) item('wp_all', Icons.wallpaper_outlined, 'Set as channel wallpaper'),
                              item('jump', Icons.my_location, 'Go to post'),
                            ];
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // ─── bottom: caption + thumbnails + actions ───
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              ignoring: !_chrome,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _chrome ? fade : 0,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black87]),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasCaption)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(widget.caption, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14.5)),
                            ),
                          ),
                        if (n > 1) _thumbStrip(),
                        Row(
                          children: [
                            _actionBtn(
                              Icons.download_rounded,
                              'Save',
                              widget.canSave ? _save : null,
                              custom: _saving ? const SizedBox(width: 23, height: 23, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : null,
                            ),
                            _actionBtn(null, 'Forward', widget.canForward ? () => Navigator.pop(context, 'forward') : null,
                                custom: _ForwardIcon(size: 25, color: widget.canForward ? Colors.white : Colors.white30)),
                            if (widget.commentsEnabled) _actionBtn(Icons.mode_comment_outlined, 'Comments', () => Navigator.pop(context, 'comments')),
                            _actionBtn(Icons.rotate_right, 'Rotate', () => setState(() {
                                  _turns[_index] = (_turns[_index] + 1) % 4;
                                  _zoomed = false;
                                })),
                            _actionBtn(Icons.info_outline, 'Details', _showDetails),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ZoomableImage extends StatefulWidget {
  final String url;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;
  const _ZoomableImage({super.key, required this.url, required this.onTap, required this.onZoomChanged});

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage> {
  final _tc = TransformationController();
  Offset _dtPos = Offset.zero;
  bool _zoomed = false;
  int _retry = 0;

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  void _notify() {
    final z = _tc.value.getMaxScaleOnAxis() > 1.02;
    if (z != _zoomed) {
      setState(() => _zoomed = z);
      widget.onZoomChanged(z);
    }
  }

  void _doubleTap() {
    if (_tc.value.getMaxScaleOnAxis() > 1.02) {
      _tc.value = Matrix4.identity();
    } else {
      const s = 2.5;
      _tc.value = Matrix4.identity()
        ..translate(-_dtPos.dx * (s - 1), -_dtPos.dy * (s - 1))
        ..scale(s);
    }
    _notify();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTapDown: (d) => _dtPos = d.localPosition,
      onDoubleTap: _doubleTap,
      child: InteractiveViewer(
        transformationController: _tc,
        minScale: 1,
        maxScale: 5,
        panEnabled: _zoomed,
        onInteractionUpdate: (_) => _notify(),
        onInteractionEnd: (_) => _notify(),
        child: CachedNetworkImage(
          key: ValueKey('${widget.url}#$_retry'),
          imageUrl: widget.url,
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.contain,
          progressIndicatorBuilder: (_, __, p) => Center(child: CircularProgressIndicator(value: p.progress, color: Colors.white)),
          errorWidget: (_, __, ___) => Center(
            child: TextButton.icon(
              icon: const Icon(Icons.refresh, color: Colors.white70),
              label: const Text('Could not load. Tap to retry', style: TextStyle(color: Colors.white70)),
              onPressed: () async {
                await CachedNetworkImage.evictFromCache(widget.url);
                if (mounted) setState(() => _retry++);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ViewerVideo extends StatefulWidget {
  final String url;
  final bool active;
  final double bottomInset;
  final VoidCallback onTap;
  const _ViewerVideo({super.key, required this.url, required this.active, required this.bottomInset, required this.onTap});

  @override
  State<_ViewerVideo> createState() => _ViewerVideoState();
}

class _ViewerVideoState extends State<_ViewerVideo> {
  VideoPlayerController? _c;
  bool _initializing = false;
  bool _error = false;
  bool _muted = false;
  bool _loop = false;
  double _speed = 1.0;

  @override
  void initState() {
    super.initState();
    if (widget.active) _init();
  }

  @override
  void didUpdateWidget(covariant _ViewerVideo old) {
    super.didUpdateWidget(old);
    if (widget.active && _c == null && !_initializing && !_error) _init();
    if (!widget.active) _c?.pause();
  }

  Future<void> _init() async {
    _initializing = true;
    if (mounted) setState(() => _error = false);
    try {
      final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
      await c.initialize();
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() => _c = c);
      if (widget.active) c.play();
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      _initializing = false;
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  void _toggleMute() {
    final c = _c;
    if (c == null) return;
    setState(() => _muted = !_muted);
    c.setVolume(_muted ? 0 : 1);
  }

  void _skip(int seconds) {
    final c = _c;
    if (c == null) return;
    final total = c.value.duration.inMilliseconds;
    final target = (c.value.position.inMilliseconds + seconds * 1000).clamp(0, total).toInt();
    c.seekTo(Duration(milliseconds: target));
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (_error) {
      return Center(
        child: TextButton.icon(
          icon: const Icon(Icons.refresh, color: Colors.white70),
          label: const Text('Could not play. Tap to retry', style: TextStyle(color: Colors.white70)),
          onPressed: _init,
        ),
      );
    }
    if (c == null || !c.value.isInitialized) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    final bottomPad = MediaQuery.of(context).padding.bottom + widget.bottomInset + 8;
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Center(
            child: AspectRatio(aspectRatio: c.value.aspectRatio == 0 ? 16 / 9 : c.value.aspectRatio, child: VideoPlayer(c)),
          ),
        ),
        Positioned(
          left: 8,
          right: 8,
          bottom: bottomPad,
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: c,
            builder: (context, v, _) {
              final total = v.duration.inMilliseconds;
              final pos = v.position.inMilliseconds.clamp(0, total > 0 ? total : 1).toDouble();
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(22)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                          tooltip: _loop ? 'Loop on' : 'Loop off',
                          icon: Icon(Icons.repeat, color: _loop ? _kAccent : Colors.white70, size: 20),
                          onPressed: () {
                            setState(() => _loop = !_loop);
                            c.setLooping(_loop);
                          },
                        ),
                        IconButton(tooltip: 'Back 10 seconds', icon: const Icon(Icons.replay_10, color: Colors.white), onPressed: () => _skip(-10)),
                        IconButton(
                          tooltip: v.isPlaying ? 'Pause' : 'Play',
                          iconSize: 34,
                          icon: Icon(v.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill, color: Colors.white),
                          onPressed: () {
                            if (v.isPlaying) {
                              c.pause();
                            } else {
                              if (total > 0 && v.position >= v.duration) c.seekTo(Duration.zero);
                              c.play();
                            }
                          },
                        ),
                        IconButton(tooltip: 'Skip 10 seconds', icon: const Icon(Icons.forward_10, color: Colors.white), onPressed: () => _skip(10)),
                        PopupMenuButton<double>(
                          tooltip: 'Playback speed',
                          color: const Color(0xFF1F2C34),
                          initialValue: _speed,
                          onSelected: (x) {
                            setState(() => _speed = x);
                            c.setPlaybackSpeed(x);
                          },
                          itemBuilder: (_) => [
                            for (final x in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                              PopupMenuItem(value: x, child: Text('${x}x', style: TextStyle(color: x == _speed ? _kAccent : Colors.white))),
                          ],
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            child: Text('${_speed}x', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const SizedBox(width: 8),
                        Text(_fmtDur(v.position.inSeconds), style: const TextStyle(color: Colors.white, fontSize: 12)),
                        Expanded(
                          child: Slider(
                            value: pos,
                            max: total > 0 ? total.toDouble() : 1,
                            activeColor: _kAccent,
                            inactiveColor: Colors.white24,
                            onChanged: total > 0 ? (x) => c.seekTo(Duration(milliseconds: x.round())) : null,
                          ),
                        ),
                        Text(_fmtDur(v.duration.inSeconds), style: const TextStyle(color: Colors.white, fontSize: 12)),
                        IconButton(
                          tooltip: _muted ? 'Unmute' : 'Mute',
                          icon: Icon(_muted ? Icons.volume_off : Icons.volume_up, color: Colors.white, size: 20),
                          onPressed: _toggleMute,
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// GIPHY PANEL (stickers + GIFs)
// ═══════════════════════════════════════════════════════════════════════════
class _GiphyItem {
  final String preview;
  final String full;
  _GiphyItem(this.preview, this.full);
}

class _GiphyPanel extends StatefulWidget {
  final bool isSticker;
  final String apiKey;
  final void Function(String url) onSelected;
  const _GiphyPanel({super.key, required this.isSticker, required this.apiKey, required this.onSelected});

  @override
  State<_GiphyPanel> createState() => _GiphyPanelState();
}

class _GiphyPanelState extends State<_GiphyPanel> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<_GiphyItem> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.apiKey.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'GIPHY API key is missing';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final kind = widget.isSticker ? 'stickers' : 'gifs';
      final q = _ctrl.text.trim();
      final uri = q.isEmpty
          ? Uri.https('api.giphy.com', '/v1/$kind/trending', {'api_key': widget.apiKey, 'limit': '36'})
          : Uri.https('api.giphy.com', '/v1/$kind/search', {'api_key': widget.apiKey, 'q': q, 'limit': '36'});
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) throw Exception('GIPHY error ${res.statusCode}');
      final list = (jsonDecode(res.body)['data'] as List?) ?? [];
      final items = <_GiphyItem>[];
      for (final g in list) {
        final images = g['images'] as Map<String, dynamic>?;
        if (images == null) continue;
        final preview = images['fixed_width']?['url'] ?? images['fixed_height']?['url'];
        final full = images['fixed_height']?['url'] ?? images['original']?['url'];
        if (preview != null && full != null) items.add(_GiphyItem(preview.toString(), full.toString()));
      }
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load ${widget.isSticker ? 'stickers' : 'GIFs'}. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = widget.isSticker ? 'Stickers' : 'GIFs';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: TextField(
            controller: _ctrl,
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 450), _load);
            },
            decoration: InputDecoration(
              hintText: 'Search $label',
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              filled: true,
              fillColor: Colors.grey.withOpacity(0.15),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(children: [
            Text(_ctrl.text.trim().isEmpty ? 'Trending $label' : 'Results',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface.withOpacity(0.6))),
            const Spacer(),
            Text('Powered by GIPHY', style: TextStyle(fontSize: 10, color: theme.colorScheme.onSurface.withOpacity(0.4))),
          ]),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(_error!, textAlign: TextAlign.center)), TextButton(onPressed: _load, child: const Text('Retry'))]))
                  : _items.isEmpty
                      ? Center(child: Text('Nothing found', style: TextStyle(color: theme.colorScheme.onSurface.withOpacity(0.6))))
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 6, mainAxisSpacing: 6),
                          itemCount: _items.length,
                          itemBuilder: (context, i) {
                            final it = _items[i];
                            return GestureDetector(
                              onTap: () => widget.onSelected(it.full),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: CachedNetworkImage(
                                  imageUrl: it.preview,
                                  fit: widget.isSticker ? BoxFit.contain : BoxFit.cover,
                                  placeholder: (_, __) => Container(color: Colors.grey.withOpacity(0.2)),
                                  errorWidget: (_, __, ___) => Container(color: Colors.grey.withOpacity(0.2), child: const Icon(Icons.broken_image, color: Colors.grey)),
                                ),
                              ),
                            );
                          },
                        ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// MEDIA EDITOR  (photos: crop/rotate/flip, filters, adjust, draw, text, emoji;
//                videos: trim + mute; sticker mode; avatar mode)
// ═══════════════════════════════════════════════════════════════════════════
const List<Color> _kEdColors = [
  Colors.white,
  Colors.black,
  Color(0xFFFF3B30),
  Color(0xFFFF9500),
  Color(0xFFFFCC00),
  Color(0xFF34C759),
  Color(0xFF32ADE6),
  Color(0xFF3390EC),
  Color(0xFFAF52DE),
  Color(0xFFFF2D92),
];
const List<String> _kFilterNames = ['Original', 'Vivid', 'Warm', 'Cool', 'B&W', 'Sepia', 'Fade', 'Noir', 'Vintage'];
const List<String> _kVideoLooks = ['Original', 'Vivid', 'B&W', 'Sepia'];
const List<double> _kIdentityCm = [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0];

/// Result handed back by the editor.
class _EditedMedia {
  final File file;
  final bool isVideo;
  final String caption;
  final int width;
  final int height;
  final double trimStart;
  final double trimEnd; // 0 = not trimmed
  final double duration;
  final bool mute;
  final String emoji;
  final int turns;
  final int look;
  final bool album;
  _EditedMedia({
    required this.file,
    required this.isVideo,
    this.caption = '',
    this.width = 0,
    this.height = 0,
    this.trimStart = 0,
    this.trimEnd = 0,
    this.duration = 0,
    this.mute = false,
    this.emoji = '',
    this.turns = 0,
    this.look = 0,
    this.album = true,
  });
}

class _EdStroke {
  final Color color;
  final double width;
  final bool erase;
  final int kind; // 0 pen · 1 marker · 2 neon
  final List<Offset> pts = [];
  _EdStroke(this.color, this.width, this.erase, [this.kind = 0]);
}

class _EdOverlay {
  String text;
  Color color;
  double fontSize;
  bool bg;
  bool outline;
  bool emoji;
  Offset pos;
  double scale;
  double rot;
  _EdOverlay({
    required this.text,
    required this.color,
    this.fontSize = 34,
    this.bg = false,
    this.outline = false,
    this.emoji = false,
    this.pos = const Offset(0.5, 0.5),
    this.scale = 1,
    this.rot = 0,
  });
}

class _EdItem {
  final AssetEntity? asset;
  final bool isVideo;
  File? file;
  ui.Image? img;
  VideoPlayerController? vc;
  bool failed = false;
  String caption = '';
  double aspect = 0; // 0 = original
  int turns = 0;
  bool flipX = false;
  bool flipY = false;
  double warm = 0;
  double fade = 0;
  double vignette = 0;
  int look = 0; // video look (Cloudinary effect)
  double zoom = 1;
  Offset pan = Offset.zero;
  int filter = 0;
  double bright = 0;
  double contrast = 0;
  double sat = 0;
  final List<_EdStroke> strokes = [];
  final List<_EdOverlay> overlays = [];
  double trimStart = 0;
  double trimEnd = 0;
  double duration = 0;
  bool mute = false;

  _EdItem(this.asset, {File? src, bool video = false})
      : file = src,
        isVideo = asset != null ? asset!.type == AssetType.video : video;

  int get srcW => asset?.orientatedWidth ?? 0;
  int get srcH => asset?.orientatedHeight ?? 0;

  double get imgAspect {
    final i = img;
    if (i != null) {
      return turns.isOdd ? i.height / i.width : i.width / i.height;
    }
    final c = vc;
    if (c != null && c.value.isInitialized && c.value.aspectRatio > 0) return c.value.aspectRatio;
    return 1;
  }

  bool get edited =>
      aspect != 0 ||
      turns != 0 ||
      flipX ||
      flipY ||
      warm != 0 ||
      fade != 0 ||
      vignette != 0 ||
      zoom != 1 ||
      filter != 0 ||
      bright != 0 ||
      contrast != 0 ||
      sat != 0 ||
      strokes.isNotEmpty ||
      overlays.isNotEmpty;
}

List<double> _cmMul(List<double> a, List<double> b) {
  // result = b applied after a (4x5 colour matrices)
  final r = List<double>.filled(20, 0);
  for (var i = 0; i < 4; i++) {
    for (var j = 0; j < 5; j++) {
      var v = 0.0;
      for (var k = 0; k < 4; k++) {
        v += b[i * 5 + k] * a[k * 5 + j];
      }
      if (j == 4) v += b[i * 5 + 4];
      r[i * 5 + j] = v;
    }
  }
  return r;
}

List<double> _satCm(double s) {
  const lr = 0.3086, lg = 0.6094, lb = 0.0820;
  final i = 1 - s;
  return <double>[
    i * lr + s, i * lg, i * lb, 0, 0, //
    i * lr, i * lg + s, i * lb, 0, 0, //
    i * lr, i * lg, i * lb + s, 0, 0, //
    0, 0, 0, 1, 0,
  ];
}

List<double> _contrastCm(double c) {
  final o = 128.0 * (1 - c);
  return <double>[c, 0, 0, 0, o, 0, c, 0, 0, o, 0, 0, c, 0, o, 0, 0, 0, 1, 0];
}

List<double> _brightCm(double b) => <double>[1, 0, 0, 0, b, 0, 1, 0, 0, b, 0, 0, 1, 0, b, 0, 0, 0, 1, 0];

List<double> _filterCm(int i) {
  switch (i) {
    case 1:
      return _cmMul(_satCm(1.5), _contrastCm(1.1));
    case 2:
      return <double>[1.1, 0, 0, 0, 10, 0, 1.0, 0, 0, 0, 0, 0, 0.88, 0, -8, 0, 0, 0, 1, 0];
    case 3:
      return <double>[0.9, 0, 0, 0, -6, 0, 1.0, 0, 0, 0, 0, 0, 1.12, 0, 12, 0, 0, 0, 1, 0];
    case 4:
      return _satCm(0);
    case 5:
      return <double>[0.393, 0.769, 0.189, 0, 0, 0.349, 0.686, 0.168, 0, 0, 0.272, 0.534, 0.131, 0, 0, 0, 0, 0, 1, 0];
    case 6:
      return _cmMul(_cmMul(_satCm(0.8), _contrastCm(0.85)), _brightCm(22));
    case 7:
      return _cmMul(_satCm(0), _contrastCm(1.35));
    case 8:
      return <double>[0.9, 0.1, 0, 0, 10, 0.05, 0.85, 0.05, 0, 5, 0, 0.1, 0.75, 0, 10, 0, 0, 0, 1, 0];
    default:
      return List<double>.from(_kIdentityCm);
  }
}

List<double> _warmCm(double w) =>
    <double>[1, 0, 0, 0, w * 28, 0, 1, 0, 0, w * 6, 0, 0, 1, 0, -w * 28, 0, 0, 0, 1, 0];

List<double> _itemCm(_EdItem it) {
  var m = _filterCm(it.filter);
  if (it.warm != 0) m = _cmMul(m, _warmCm(it.warm));
  if (it.fade != 0) m = _cmMul(m, _cmMul(_contrastCm(1 - 0.3 * it.fade), _brightCm(it.fade * 30)));
  if (it.bright != 0) m = _cmMul(m, _brightCm(it.bright * 90));
  if (it.contrast != 0) m = _cmMul(m, _contrastCm(1 + it.contrast * 0.6));
  if (it.sat != 0) m = _cmMul(m, _satCm(1 + it.sat));
  return m;
}

class _StrokePainter extends CustomPainter {
  final List<_EdStroke> strokes;
  final _EdStroke? live;
  _StrokePainter(this.strokes, this.live);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.saveLayer(Offset.zero & size, Paint());
    final all = <_EdStroke>[...strokes];
    if (live != null) all.add(live!);
    for (final s in all) {
      if (s.pts.isEmpty) continue;
      final paint = Paint()
        ..color = s.kind == 1 ? s.color.withOpacity(0.45) : s.color
        ..strokeWidth = s.kind == 1 ? s.width * 2.2 : s.width
        ..strokeCap = s.kind == 1 ? StrokeCap.square : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..isAntiAlias = true;
      if (s.erase) paint.blendMode = BlendMode.clear;
      if (s.kind == 2 && !s.erase) paint.maskFilter = const MaskFilter.blur(BlurStyle.normal, 7);
      Offset pt(int i) => Offset(s.pts[i].dx * size.width, s.pts[i].dy * size.height);
      if (s.pts.length == 1) {
        canvas.drawCircle(pt(0), s.width / 2, paint..style = PaintingStyle.fill);
        continue;
      }
      final path = ui.Path()..moveTo(pt(0).dx, pt(0).dy);
      for (var i = 1; i < s.pts.length; i++) {
        final p = pt(i);
        final prev = pt(i - 1);
        path.quadraticBezierTo(prev.dx, prev.dy, (prev.dx + p.dx) / 2, (prev.dy + p.dy) / 2);
      }
      path.lineTo(pt(s.pts.length - 1).dx, pt(s.pts.length - 1).dy);
      canvas.drawPath(path, paint);
      if (s.kind == 2 && !s.erase) {
        canvas.drawPath(
          path,
          Paint()
            ..color = Colors.white
            ..strokeWidth = math.max(1.5, s.width * 0.38)
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke
            ..isAntiAlias = true,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StrokePainter old) => true;
}

/// A picture/video to edit: either a gallery asset or a plain file (camera shot, picked video).
class _EdSrc {
  final AssetEntity? asset;
  final File? file;
  final bool video;
  const _EdSrc.asset(AssetEntity a)
      : asset = a,
        file = null,
        video = false;
  const _EdSrc.file(File f, {bool isVideo = false})
      : asset = null,
        file = f,
        video = isVideo;
}

class _MediaEditorScreen extends StatefulWidget {
  final List<_EdSrc> sources;
  final int initialIndex;
  final String mode; // 'media' | 'sticker' | 'avatar'
  const _MediaEditorScreen({required this.sources, this.initialIndex = 0, this.mode = 'media'});

  @override
  State<_MediaEditorScreen> createState() => _MediaEditorScreenState();
}

class _MediaEditorScreenState extends State<_MediaEditorScreen> {
  final List<_EdItem> _items = [];
  int _cur = 0;
  String _tool = ''; // '' | crop | filter | adjust | draw
  final GlobalKey _boundaryKey = GlobalKey();
  final TextEditingController _caption = TextEditingController();
  Size _canvas = const Size(300, 300);
  bool _busy = false;
  bool _album = true;
  int _brush = 0; // 0 pen · 1 marker · 2 neon
  double _textSize = 34;

  Color _drawColor = Colors.white;
  double _drawW = 6;
  bool _erase = false;
  _EdStroke? _live;

  _EdOverlay? _drag;
  Offset _dragOff = Offset.zero;
  double _baseScale = 1;
  double _baseRot = 0;
  bool _overTrash = false;
  Offset _focalStart = Offset.zero;
  Offset _panStart = Offset.zero;
  double _zoomStart = 1;
  String _emoji = '😀';

  bool get _isMedia => widget.mode == 'media';
  bool get _isSticker => widget.mode == 'sticker';
  _EdItem get _it => _items[_cur];

  @override
  void initState() {
    super.initState();
    for (final a in widget.sources) {
      _items.add(a.asset != null ? _EdItem(a.asset) : _EdItem(null, src: a.file, video: a.video));
    }
    _cur = widget.initialIndex.clamp(0, math.max(0, _items.length - 1)).toInt();
    for (final it in _items) {
      _loadItem(it);
    }
  }

  @override
  void dispose() {
    for (final it in _items) {
      it.vc?.dispose();
    }
    _caption.dispose();
    super.dispose();
  }

  Future<void> _loadItem(_EdItem it) async {
    try {
      final f = it.file ?? await it.asset?.file;
      if (f == null) throw Exception('no file');
      it.file = f;
      if (it.isVideo) {
        final c = VideoPlayerController.file(f);
        await c.initialize();
        it.vc = c;
        it.duration = c.value.duration.inMilliseconds / 1000.0;
        it.trimStart = 0;
        it.trimEnd = it.duration;
        await c.setLooping(true);
        c.addListener(() {
          if (it.trimEnd > 0 && c.value.isInitialized && c.value.position.inMilliseconds / 1000.0 >= it.trimEnd) {
            c.seekTo(Duration(milliseconds: (it.trimStart * 1000).round()));
          }
        });
        if (_items.indexOf(it) == _cur) await c.play();
      } else {
        final provider = ResizeImage(FileImage(f), width: 2048, policy: ResizeImagePolicy.fit);
        final completer = Completer<ui.Image>();
        final stream = provider.resolve(ImageConfiguration.empty);
        late ImageStreamListener l;
        l = ImageStreamListener((info, _) {
          if (!completer.isCompleted) completer.complete(info.clone().image);
          stream.removeListener(l);
        }, onError: (e, s) {
          if (!completer.isCompleted) completer.completeError(e);
          stream.removeListener(l);
        });
        stream.addListener(l);
        it.img = await completer.future;
      }
    } catch (_) {
      it.failed = true;
    }
    if (mounted) setState(() {});
  }

  void _switchTo(int i) {
    if (i == _cur || i < 0 || i >= _items.length) return;
    _it.caption = _caption.text;
    _it.vc?.pause();
    setState(() {
      _cur = i;
      _tool = '';
      _caption.text = _it.caption;
    });
    _it.vc?.play();
  }

  // ───────── geometry helpers ─────────
  Size _fit(_EdItem it, double cw, double ch) {
    final ia = it.imgAspect;
    if (ia > cw / ch) return Size(ch * ia, ch);
    return Size(cw, cw / ia);
  }

  Offset _clampPan(_EdItem it, Offset p, double cw, double ch) {
    final s = _fit(it, cw, ch);
    final mx = math.max(0.0, (s.width * it.zoom - cw) / 2) / cw;
    final my = math.max(0.0, (s.height * it.zoom - ch) / 2) / ch;
    return Offset(p.dx.clamp(-mx, mx).toDouble(), p.dy.clamp(-my, my).toDouble());
  }

  _EdOverlay? _hitOverlay(_EdItem it, Offset p, double cw, double ch) {
    for (final o in it.overlays.reversed) {
      final c = Offset(o.pos.dx * cw, o.pos.dy * ch);
      final lines = o.text.split('\n');
      final longest = lines.fold<int>(1, (a, b) => math.max(a, b.length));
      final w = (o.emoji ? o.fontSize * 1.3 : longest * o.fontSize * 0.6 + 16) * o.scale;
      final h = o.fontSize * 1.5 * lines.length * o.scale;
      if ((p.dx - c.dx).abs() < w / 2 + 12 && (p.dy - c.dy).abs() < h / 2 + 12) return o;
    }
    return null;
  }

  // ───────── gestures ─────────
  void _onScaleStart(ScaleStartDetails d, _EdItem it, double cw, double ch) {
    final p = d.localFocalPoint;
    if (_tool == 'draw') {
      final s = _EdStroke(_erase ? Colors.black : _drawColor, _drawW, _erase, _brush)..pts.add(Offset(_c01(p.dx / cw), _c01(p.dy / ch)));
      setState(() => _live = s);
      return;
    }
    if (_tool == 'crop') {
      _focalStart = p;
      _panStart = it.pan;
      _zoomStart = it.zoom;
      return;
    }
    final o = _hitOverlay(it, p, cw, ch);
    if (o != null) {
      it.overlays.remove(o);
      it.overlays.add(o);
      _drag = o;
      _dragOff = Offset(o.pos.dx * cw, o.pos.dy * ch) - p;
      _baseScale = o.scale;
      _baseRot = o.rot;
      setState(() {});
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails d, _EdItem it, double cw, double ch) {
    final p = d.localFocalPoint;
    if (_tool == 'draw') {
      final s = _live;
      if (s == null) return;
      setState(() => s.pts.add(Offset(_c01(p.dx / cw), _c01(p.dy / ch))));
      return;
    }
    if (_tool == 'crop') {
      setState(() {
        it.zoom = (_zoomStart * d.scale).clamp(1.0, 6.0).toDouble();
        final dx = (p.dx - _focalStart.dx) / cw;
        final dy = (p.dy - _focalStart.dy) / ch;
        it.pan = _clampPan(it, Offset(_panStart.dx + dx, _panStart.dy + dy), cw, ch);
      });
      return;
    }
    final o = _drag;
    if (o == null) return;
    setState(() {
      o.pos = Offset((p.dx + _dragOff.dx) / cw, (p.dy + _dragOff.dy) / ch);
      o.scale = (_baseScale * d.scale).clamp(0.3, 6.0).toDouble();
      o.rot = _baseRot + d.rotation;
      _overTrash = p.dy > ch - 56;
    });
  }

  void _onScaleEnd(_EdItem it) {
    if (_live != null) {
      it.strokes.add(_live!);
      setState(() => _live = null);
      return;
    }
    final o = _drag;
    if (o != null) {
      setState(() {
        if (_overTrash) it.overlays.remove(o);
        _drag = null;
        _overTrash = false;
      });
    }
  }

  void _onTapCanvas(Offset p, _EdItem it, double cw, double ch) {
    if (_tool == 'draw' || _tool == 'crop') return;
    final o = _hitOverlay(it, p, cw, ch);
    if (o != null && !o.emoji) _editText(existing: o);
  }

  // ───────── text / emoji ─────────
  Future<void> _editText({_EdOverlay? existing}) async {
    final ctrl = TextEditingController(text: existing?.text ?? '');
    var color = existing?.color ?? Colors.white;
    var bg = existing?.bg ?? false;
    var outline = existing?.outline ?? false;
    var size = existing?.fontSize ?? _textSize;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: const Color(0xFF1C1C1E),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                maxLines: 4,
                minLines: 1,
                style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w700),
                decoration: const InputDecoration(border: InputBorder.none, hintText: 'Enter text', hintStyle: TextStyle(color: Colors.white38)),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 34,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final c in _kEdColors)
                      GestureDetector(
                        onTap: () => setD(() => color = c),
                        child: Container(
                          width: 28,
                          height: 28,
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: Border.all(color: color == c ? _kAccent : Colors.white24, width: color == c ? 3 : 1),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Row(children: [
                const Text('Background', style: TextStyle(color: Colors.white70)),
                const Spacer(),
                Switch(value: bg, onChanged: (v) => setD(() => bg = v)),
              ]),
              Row(children: [
                const Text('Outline', style: TextStyle(color: Colors.white70)),
                const Spacer(),
                Switch(value: outline, onChanged: (v) => setD(() => outline = v)),
              ]),
              Row(children: [
                const Icon(Icons.text_fields, size: 16, color: Colors.white54),
                Expanded(child: Slider(value: size, min: 18, max: 72, onChanged: (v) => setD(() => size = v))),
              ]),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Done')),
          ],
        ),
      ),
    );
    final t = ctrl.text.trim();
    if (ok != true || t.isEmpty || !mounted) return;
    setState(() {
      if (existing != null) {
        existing.text = t;
        existing.color = color;
        existing.bg = bg;
        existing.outline = outline;
        existing.fontSize = size;
      } else {
        _textSize = size;
        _it.overlays.add(_EdOverlay(text: t, color: color, bg: bg, outline: outline, fontSize: size));
      }
    });
  }

  void _addEmoji() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF17212B),
      builder: (ctx) => SizedBox(
        height: 330,
        child: EmojiPicker(
          onEmojiSelected: (cat, emoji) {
            Navigator.pop(ctx);
            setState(() => _it.overlays.add(_EdOverlay(text: emoji.emoji, color: Colors.white, fontSize: 64, emoji: true)));
          },
          config: Config(height: 330, emojiViewConfig: EmojiViewConfig(columns: 8, emojiSizeMax: 28, backgroundColor: const Color(0xFF17212B))),
        ),
      ),
    );
  }

  // ───────── render + finish ─────────
  Future<_EditedMedia?> _render(_EdItem it) async {
    final ctx = _boundaryKey.currentContext;
    if (ctx == null) return null;
    final boundary = ctx.findRenderObject() as RenderRepaintBoundary;
    final maxSide = _isSticker ? 512.0 : (widget.mode == 'avatar' ? 800.0 : 1600.0);
    final pr = math.max(0.5, maxSide / math.max(_canvas.width, _canvas.height));
    final image = await boundary.toImage(pixelRatio: pr);
    final bd = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bd == null) return null;
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/edit_${DateTime.now().microsecondsSinceEpoch}.png');
    await f.writeAsBytes(bd.buffer.asUint8List());
    return _EditedMedia(file: f, isVideo: false, caption: it.caption, width: image.width, height: image.height, album: _album);
  }

  Future<void> _finish() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    _it.caption = _caption.text.trim();
    setState(() {
      _busy = true;
      _tool = '';
    });
    final out = <_EditedMedia>[];
    try {
      for (var i = 0; i < _items.length; i++) {
        final it = _items[i];
        final f = it.file;
        if (f == null || it.failed) continue;
        it.vc?.pause();
        if (it.isVideo) {
          final trimmed = it.trimStart > 0.05 || (it.duration > 0 && it.trimEnd < it.duration - 0.05);
          out.add(_EditedMedia(
            file: f,
            isVideo: true,
            caption: it.caption,
            width: it.srcW,
            height: it.srcH,
            trimStart: trimmed ? it.trimStart : 0,
            trimEnd: trimmed ? it.trimEnd : 0,
            duration: it.duration,
            mute: it.mute,
            turns: it.turns,
            look: it.look,
            album: _album,
          ));
          continue;
        }
        if (_isMedia && !it.edited) {
          out.add(_EditedMedia(file: f, isVideo: false, caption: it.caption, width: it.srcW, height: it.srcH, album: _album));
          continue;
        }
        if (i != _cur) {
          setState(() => _cur = i);
          await WidgetsBinding.instance.endOfFrame;
          await Future.delayed(const Duration(milliseconds: 80));
        }
        final r = await _render(it);
        if (r != null) out.add(r);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(LumaToast.friendlyError('Could not export: $e'))));
    }
    if (mounted) Navigator.pop(context, out);
  }

  // ───────── build ─────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                _topBar(),
                Expanded(child: _items.isEmpty ? const SizedBox.shrink() : _stage()),
                if (_items.isNotEmpty) _bottomPanel(),
              ],
            ),
            if (_busy)
              Positioned.fill(
                child: Container(
                  color: Colors.black54,
                  alignment: Alignment.center,
                  child: const CircularProgressIndicator(color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _topBar() {
    final inTool = _tool.isNotEmpty;
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          IconButton(
            icon: Icon(inTool ? Icons.check : Icons.close, color: Colors.white),
            onPressed: () {
              if (inTool) {
                setState(() => _tool = '');
              } else {
                Navigator.pop(context);
              }
            },
          ),
          Expanded(
            child: Text(
              _isSticker ? 'New sticker' : (widget.mode == 'avatar' ? 'Group photo' : (_items.length > 1 ? '${_cur + 1} of ${_items.length}' : 'Edit')),
              style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Reset edits',
            icon: const Icon(Icons.restart_alt, color: Colors.white),
            onPressed: () => setState(() {
              final it = _it;
              it.aspect = 0;
              it.turns = 0;
              it.flipX = false;
              it.flipY = false;
              it.zoom = 1;
              it.pan = Offset.zero;
              it.filter = 0;
              it.bright = 0;
              it.contrast = 0;
              it.sat = 0;
              it.warm = 0;
              it.fade = 0;
              it.vignette = 0;
              it.look = 0;
              it.strokes.clear();
              it.overlays.clear();
            }),
          ),
          if (_items.length > 1)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.white),
              onPressed: () {
                setState(() {
                  _items[_cur].vc?.dispose();
                  _items.removeAt(_cur);
                  if (_cur >= _items.length) _cur = _items.length - 1;
                  _caption.text = _it.caption;
                });
              },
            ),
        ],
      ),
    );
  }

  Widget _stage() {
    final it = _it;
    if (it.failed) return const Center(child: Text('Could not open this file', style: TextStyle(color: Colors.white70)));
    if (it.isVideo) return _videoStage(it);
    if (it.img == null) return const Center(child: CircularProgressIndicator(color: Colors.white));
    return LayoutBuilder(builder: (ctx, bc) {
      final a = (!_isMedia) ? 1.0 : (it.aspect > 0 ? it.aspect : it.imgAspect);
      final aw = bc.maxWidth - 16;
      final ah = bc.maxHeight - 12;
      double cw, ch;
      if (a > aw / ah) {
        cw = aw;
        ch = aw / a;
      } else {
        ch = ah;
        cw = ah * a;
      }
      _canvas = Size(cw, ch);
      return Center(
        child: SizedBox(
          width: cw,
          height: ch,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: _canvasWidget(it, cw, ch)),
              if (_drag != null)
                Positioned(
                  bottom: 8,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: _overTrash ? 58 : 46,
                      height: _overTrash ? 58 : 46,
                      decoration: BoxDecoration(color: _overTrash ? Colors.red : Colors.black54, shape: BoxShape.circle),
                      child: const Icon(Icons.delete, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }

  Widget _canvasWidget(_EdItem it, double cw, double ch) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: (d) => _onScaleStart(d, it, cw, ch),
      onScaleUpdate: (d) => _onScaleUpdate(d, it, cw, ch),
      onScaleEnd: (_) => _onScaleEnd(it),
      onTapUp: (d) => _onTapCanvas(d.localPosition, it, cw, ch),
      child: RepaintBoundary(
        key: _boundaryKey,
        child: ClipRect(
          child: Stack(
            children: [
              if (_isMedia) const Positioned.fill(child: ColoredBox(color: Colors.black)),
              Positioned.fill(child: _imageLayer(it, cw, ch)),
              if (it.vignette > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          radius: 0.95,
                          colors: [Colors.transparent, Colors.black.withOpacity(0.8 * it.vignette)],
                          stops: const [0.5, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned.fill(child: CustomPaint(painter: _StrokePainter(it.strokes, _live))),
              for (final o in it.overlays) _overlayWidget(o, cw, ch),
            ],
          ),
        ),
      ),
    );
  }

  Widget _imageLayer(_EdItem it, double cw, double ch) {
    final img = it.img!;
    final s = _fit(it, cw, ch);
    Widget raw = RawImage(image: img, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
    raw = RotatedBox(quarterTurns: it.turns, child: raw);
    raw = Transform(
      alignment: Alignment.center,
      transform: Matrix4.diagonal3Values(it.flipX ? -it.zoom : it.zoom, it.flipY ? -it.zoom : it.zoom, 1),
      child: raw,
    );
    final cm = _itemCm(it);
    final hasCm = it.filter != 0 || it.bright != 0 || it.contrast != 0 || it.sat != 0 || it.warm != 0 || it.fade != 0;
    if (hasCm) raw = ColorFiltered(colorFilter: ColorFilter.matrix(cm), child: raw);
    return Stack(
      children: [
        Positioned(
          left: (cw - s.width) / 2 + it.pan.dx * cw,
          top: (ch - s.height) / 2 + it.pan.dy * ch,
          width: s.width,
          height: s.height,
          child: raw,
        ),
      ],
    );
  }

  Widget _overlayWidget(_EdOverlay o, double cw, double ch) {
    final lum = o.color.computeLuminance();
    final child = o.emoji
        ? Text(o.text, style: TextStyle(fontSize: o.fontSize))
        : Container(
            padding: o.bg ? const EdgeInsets.symmetric(horizontal: 10, vertical: 4) : EdgeInsets.zero,
            decoration: o.bg ? BoxDecoration(color: o.color, borderRadius: BorderRadius.circular(8)) : null,
            child: o.outline && !o.bg
                ? Stack(children: [
                    Text(
                      o.text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: o.fontSize,
                        fontWeight: FontWeight.w800,
                        foreground: Paint()
                          ..style = PaintingStyle.stroke
                          ..strokeWidth = 5
                          ..strokeJoin = StrokeJoin.round
                          ..color = lum > 0.5 ? Colors.black : Colors.white,
                      ),
                    ),
                    Text(o.text, textAlign: TextAlign.center, style: TextStyle(color: o.color, fontSize: o.fontSize, fontWeight: FontWeight.w800)),
                  ])
                : Text(
              o.text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: o.bg ? (lum > 0.5 ? Colors.black : Colors.white) : o.color,
                fontSize: o.fontSize,
                fontWeight: FontWeight.w700,
                shadows: o.bg ? null : const [Shadow(blurRadius: 4, color: Colors.black54)],
              ),
            ),
          );
    return Positioned(
      left: o.pos.dx * cw - 600,
      top: o.pos.dy * ch - 300,
      width: 1200,
      height: 600,
      child: IgnorePointer(
        child: Center(
          child: Transform.rotate(angle: o.rot, child: Transform.scale(scale: o.scale, child: child)),
        ),
      ),
    );
  }

  Widget _videoStage(_EdItem it) {
    final c = it.vc;
    if (c == null || !c.value.isInitialized) return const Center(child: CircularProgressIndicator(color: Colors.white));
    return GestureDetector(
      onTap: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
      child: Center(
        child: AspectRatio(
          aspectRatio: it.turns.isOdd ? 1 / (c.value.aspectRatio == 0 ? 1 : c.value.aspectRatio) : (c.value.aspectRatio == 0 ? 1 : c.value.aspectRatio),
          child: Stack(
            alignment: Alignment.center,
            children: [
              RotatedBox(
                quarterTurns: it.turns,
                child: it.look == 0
                    ? VideoPlayer(c)
                    : ColorFiltered(colorFilter: ColorFilter.matrix(_filterCm(const [0, 1, 4, 5][it.look])), child: VideoPlayer(c)),
              ),
              if (!c.value.isPlaying)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                  child: const Icon(Icons.play_arrow, color: Colors.white, size: 36),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ───────── bottom panels ─────────
  Widget _bottomPanel() {
    final it = _it;
    return Container(
      color: const Color(0xFF111111),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_items.length > 1) _thumbStrip(),
          if (!it.isVideo && _tool == 'crop') _cropPanel(it),
          if (!it.isVideo && _tool == 'filter') _filterPanel(it),
          if (!it.isVideo && _tool == 'adjust') _adjustPanel(it),
          if (!it.isVideo && _tool == 'draw') _drawPanel(it),
          if (it.isVideo) _videoPanel(it),
          if (!it.isVideo && _tool.isEmpty) _toolRow(),
          _footer(),
        ],
      ),
    );
  }

  Widget _thumbStrip() {
    return SizedBox(
      height: 56,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        itemCount: _items.length,
        itemBuilder: (_, i) {
          final sel = i == _cur;
          return GestureDetector(
            onTap: () => _switchTo(i),
            child: Container(
              width: 48,
              height: 48,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(border: Border.all(color: sel ? _kAccent : Colors.transparent, width: 2), borderRadius: BorderRadius.circular(6)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: _items[i].asset != null
                    ? _AssetThumb(entity: _items[i].asset!, selectedIndex: -1, showCircle: false, onTap: () => _switchTo(i))
                    : (_items[i].isVideo
                        ? const ColoredBox(color: Colors.black54, child: Center(child: Icon(Icons.play_arrow, color: Colors.white)))
                        : (_items[i].file != null ? Image.file(_items[i].file!, fit: BoxFit.cover, cacheWidth: 120) : const ColoredBox(color: Colors.black54))),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _toolBtn(IconData icon, String label, String tool, {VoidCallback? onTap}) {
    final on = tool.isNotEmpty && _tool == tool;
    return Expanded(
      child: InkWell(
        onTap: onTap ?? () => setState(() => _tool = on ? '' : tool),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: on ? _kAccent : Colors.white, size: 24),
              const SizedBox(height: 2),
              Text(label, style: TextStyle(color: on ? _kAccent : Colors.white70, fontSize: 10.5)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolRow() {
    return Row(
      children: [
        _toolBtn(Icons.crop_rotate, 'Crop', 'crop'),
        _toolBtn(Icons.auto_awesome, 'Filters', 'filter'),
        _toolBtn(Icons.tune, 'Adjust', 'adjust'),
        _toolBtn(Icons.brush, 'Draw', 'draw'),
        _toolBtn(Icons.title, 'Text', '', onTap: () => _editText()),
        _toolBtn(Icons.emoji_emotions_outlined, 'Emoji', '', onTap: _addEmoji),
      ],
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(color: on ? _kAccent : const Color(0xFF2A2A2C), borderRadius: BorderRadius.circular(18)),
        child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _cropPanel(_EdItem it) {
    const presets = <String, double>{
      'Original': 0,
      'Square': 1,
      '3:4': 3 / 4,
      '4:3': 4 / 3,
      '9:16': 9 / 16,
      '16:9': 16 / 9,
      '2:3': 2 / 3,
      '3:2': 3 / 2,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Pinch and drag the picture to crop', style: TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 6),
          if (_isMedia)
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final e in presets.entries)
                    _chip(e.key, (it.aspect - e.value).abs() < 0.001, () {
                      setState(() {
                        it.aspect = e.value;
                        it.zoom = 1;
                        it.pan = Offset.zero;
                      });
                    }),
                ],
              ),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                icon: const Icon(Icons.rotate_left, color: Colors.white),
                onPressed: () => setState(() {
                  it.turns = (it.turns + 3) % 4;
                  it.zoom = 1;
                  it.pan = Offset.zero;
                }),
              ),
              IconButton(
                icon: const Icon(Icons.rotate_right, color: Colors.white),
                onPressed: () => setState(() {
                  it.turns = (it.turns + 1) % 4;
                  it.zoom = 1;
                  it.pan = Offset.zero;
                }),
              ),
              IconButton(tooltip: 'Mirror', icon: const Icon(Icons.flip, color: Colors.white), onPressed: () => setState(() => it.flipX = !it.flipX)),
              IconButton(
                tooltip: 'Flip upside down',
                icon: const RotatedBox(quarterTurns: 1, child: Icon(Icons.flip, color: Colors.white)),
                onPressed: () => setState(() => it.flipY = !it.flipY),
              ),
              TextButton(
                onPressed: () => setState(() {
                  it.aspect = 0;
                  it.turns = 0;
                  it.flipX = false;
                  it.flipY = false;
                  it.zoom = 1;
                  it.pan = Offset.zero;
                }),
                child: const Text('Reset'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filterPanel(_EdItem it) {
    return SizedBox(
      height: 98,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(8),
        itemCount: _kFilterNames.length,
        itemBuilder: (_, i) {
          final on = it.filter == i;
          return GestureDetector(
            onTap: () => setState(() => it.filter = i),
            child: Container(
              width: 66,
              margin: const EdgeInsets.only(right: 8),
              child: Column(
                children: [
                  Container(
                    width: 62,
                    height: 62,
                    decoration: BoxDecoration(border: Border.all(color: on ? _kAccent : Colors.transparent, width: 2), borderRadius: BorderRadius.circular(8)),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: ColorFiltered(
                        colorFilter: ColorFilter.matrix(_filterCm(i)),
                        child: RawImage(image: it.img, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(_kFilterNames[i], style: TextStyle(color: on ? _kAccent : Colors.white70, fontSize: 11)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _slider(String label, double v, ValueChanged<double> onChanged, {double min = -1}) {
    return Row(
      children: [
        SizedBox(width: 88, child: Padding(padding: const EdgeInsets.only(left: 16), child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13)))),
        Expanded(child: Slider(value: v, min: min, max: 1, onChanged: onChanged)),
        SizedBox(width: 40, child: Text('${(v * 100).round()}', style: const TextStyle(color: Colors.white54, fontSize: 12))),
      ],
    );
  }

  Widget _adjustPanel(_EdItem it) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _slider('Brightness', it.bright, (v) => setState(() => it.bright = v)),
        _slider('Contrast', it.contrast, (v) => setState(() => it.contrast = v)),
        _slider('Saturation', it.sat, (v) => setState(() => it.sat = v)),
        _slider('Warmth', it.warm, (v) => setState(() => it.warm = v)),
        _slider('Fade', it.fade, (v) => setState(() => it.fade = v), min: 0),
        _slider('Vignette', it.vignette, (v) => setState(() => it.vignette = v), min: 0),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton.icon(
              onPressed: () => setState(() {
                it.bright = 0.06;
                it.contrast = 0.14;
                it.sat = 0.16;
              }),
              icon: const Icon(Icons.auto_fix_high, size: 18),
              label: const Text('Auto enhance'),
            ),
            TextButton(
              onPressed: () => setState(() {
                it.bright = 0;
                it.contrast = 0;
                it.sat = 0;
                it.warm = 0;
                it.fade = 0;
                it.vignette = 0;
              }),
              child: const Text('Reset'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _drawPanel(_EdItem it) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 38,
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final c in _kEdColors)
                        GestureDetector(
                          onTap: () => setState(() {
                            _drawColor = c;
                            _erase = false;
                          }),
                          child: Container(
                            width: 30,
                            height: 30,
                            margin: const EdgeInsets.only(right: 10, top: 4),
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: Border.all(color: (!_erase && _drawColor == c) ? _kAccent : Colors.white24, width: (!_erase && _drawColor == c) ? 3 : 1),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.auto_fix_normal, color: _erase ? _kAccent : Colors.white),
                  tooltip: 'Eraser',
                  onPressed: () => setState(() => _erase = !_erase),
                ),
                IconButton(
                  icon: const Icon(Icons.undo, color: Colors.white),
                  tooltip: 'Undo',
                  onPressed: it.strokes.isEmpty ? null : () => setState(() => it.strokes.removeLast()),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                _chip('Pen', _brush == 0, () => setState(() => _brush = 0)),
                _chip('Marker', _brush == 1, () => setState(() => _brush = 1)),
                _chip('Neon', _brush == 2, () => setState(() => _brush = 2)),
              ],
            ),
          ),
          Row(
            children: [
              const Padding(padding: EdgeInsets.only(left: 16), child: Icon(Icons.circle, size: 8, color: Colors.white54)),
              Expanded(child: Slider(value: _drawW, min: 2, max: 28, onChanged: (v) => setState(() => _drawW = v))),
              const Padding(padding: EdgeInsets.only(right: 16), child: Icon(Icons.circle, size: 20, color: Colors.white54)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _videoPanel(_EdItem it) {
    final c = it.vc;
    if (c == null || it.duration <= 0) return const SizedBox(height: 8);
    final maxLen = _isSticker ? 3.0 : it.duration;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(_fmtDur(it.trimStart.round()), style: const TextStyle(color: Colors.white70, fontSize: 12)),
              Expanded(
                child: RangeSlider(
                  values: RangeValues(it.trimStart.clamp(0.0, it.duration).toDouble(), it.trimEnd.clamp(0.0, it.duration).toDouble()),
                  min: 0,
                  max: it.duration,
                  onChanged: (v) {
                    var s = v.start;
                    var e = v.end;
                    if (e - s < 0.5) return;
                    if (e - s > maxLen) {
                      if (s != it.trimStart) {
                        e = s + maxLen;
                      } else {
                        s = e - maxLen;
                      }
                    }
                    setState(() {
                      final startMoved = s != it.trimStart;
                      it.trimStart = s;
                      it.trimEnd = e;
                      c.seekTo(Duration(milliseconds: ((startMoved ? s : e - 0.3) * 1000).round()));
                    });
                  },
                ),
              ),
              Text(_fmtDur(it.trimEnd.round()), style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton.icon(
                onPressed: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
                icon: Icon(c.value.isPlaying ? Icons.pause : Icons.play_arrow, color: Colors.white),
                label: Text(c.value.isPlaying ? 'Pause' : 'Play', style: const TextStyle(color: Colors.white)),
              ),
              if (!_isSticker)
                TextButton.icon(
                  onPressed: () => setState(() {
                    it.mute = !it.mute;
                    c.setVolume(it.mute ? 0 : 1);
                  }),
                  icon: Icon(it.mute ? Icons.volume_off : Icons.volume_up, color: it.mute ? _kAccent : Colors.white),
                  label: Text(it.mute ? 'Muted' : 'Sound', style: TextStyle(color: it.mute ? _kAccent : Colors.white)),
                ),
            ],
          ),
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                _chip('Rotate', false, () => setState(() => it.turns = (it.turns + 1) % 4)),
                for (var i = 0; i < _kVideoLooks.length; i++) _chip(_kVideoLooks[i], it.look == i, () => setState(() => it.look = i)),
              ],
            ),
          ),
          const Text('Drawing and text apply to photos only', style: TextStyle(color: Colors.white30, fontSize: 11)),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _footer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_items.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              _chip('Group as one album', _album, () => setState(() => _album = true)),
              _chip('Separate posts', !_album, () => setState(() => _album = false)),
            ]),
          ),
        Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(color: const Color(0xFF2A2A2C), borderRadius: BorderRadius.circular(22)),
              child: TextField(
                controller: _caption,
                maxLines: 4,
                minLines: 1,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: 'Add a caption...',
                  hintStyle: TextStyle(color: Colors.white38),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: _finish,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                const CircleAvatar(radius: 24, backgroundColor: _kAccent, child: Icon(Icons.send, color: Colors.white)),
                if (_items.length > 1)
                  Positioned(
                    top: -4,
                    right: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                      child: Text('${_items.length}', style: const TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      ]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// CHANNEL INFO MODAL (Telegram style). Members and admins get different content.
// ═══════════════════════════════════════════════════════════════════════════
const Map<String, String> _kAdminPerms = {
  'post': 'Post messages',
  'edit': 'Edit messages of others',
  'delete': 'Delete messages of others',
  'pin': 'Pin messages',
  'change_info': 'Change channel info and wallpaper',
  'manage_subs': 'Manage subscribers',
  'add_admins': 'Add new admins',
};

const List<String> _kReactionChoices = ['👍', '❤️', '🔥', '🎉', '😂', '😮', '😢', '🙏', '👏', '💯', '🤔', '👎'];

class _ChannelInfoSheet extends StatefulWidget {
  final String channelId;
  final String me;
  final String fallbackName;
  final String? fallbackAvatar;
  final int pinnedCount;
  final int scheduledCount;
  final void Function(int tab) onOpenMedia;
  final VoidCallback onSearch;
  final VoidCallback onPinned;
  final VoidCallback onScheduled;
  final VoidCallback onPersonalWallpaper;
  final VoidCallback onChannelWallpaper;
  final VoidCallback onClearHistory;
  final VoidCallback onLeave;

  const _ChannelInfoSheet({
    required this.channelId,
    required this.me,
    required this.fallbackName,
    required this.fallbackAvatar,
    required this.pinnedCount,
    required this.scheduledCount,
    required this.onOpenMedia,
    required this.onSearch,
    required this.onPinned,
    required this.onScheduled,
    required this.onPersonalWallpaper,
    required this.onChannelWallpaper,
    required this.onClearHistory,
    required this.onLeave,
  });

  @override
  State<_ChannelInfoSheet> createState() => _ChannelInfoSheetState();
}

class _ChannelInfoSheetState extends State<_ChannelInfoSheet> {
  StreamSubscription? _sub;
  Map<String, dynamic>? _ch;
  bool _missing = false;
  final Map<String, Map<String, dynamic>> _users = {};
  final Set<String> _fetching = {};
  final List<String> _stack = ['main'];
  final _search = TextEditingController();
  final _userCtrl = TextEditingController();
  final _picker = ImagePicker();
  bool _busy = false;

  // admin permission editor
  String? _editUid;
  bool _editNew = false;
  Map<String, bool> _editPerms = {};

  DocumentReference<Map<String, dynamic>> get _ref => FirebaseFirestore.instance.collection('chats').doc(widget.channelId);

  @override
  void initState() {
    super.initState();
    _sub = _ref.snapshots().listen((d) {
      if (!mounted) return;
      setState(() {
        _missing = !d.exists && !d.metadata.isFromCache;
        _ch = d.data() ?? _ch;
      });
      _prefetch();
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    _search.dispose();
    _userCtrl.dispose();
    super.dispose();
  }

  // ─── data helpers ───
  Map<String, dynamic> get _data => _ch ?? <String, dynamic>{};
  Map<String, dynamic> get _settings {
    final s = _data['settings'];
    return s is Map ? Map<String, dynamic>.from(s) : <String, dynamic>{};
  }

  List<String> _listOf(String key) {
    final v = _data[key];
    return v is List ? v.map((e) => e.toString()).toList() : <String>[];
  }

  Map<String, dynamic> get _pdata {
    final p = _data['participants_data'];
    return p is Map ? Map<String, dynamic>.from(p) : <String, dynamic>{};
  }

  String _roleOf(String uid) {
    final p = _pdata[uid];
    return (p is Map ? (p['role'] ?? 'subscriber') : 'subscriber').toString();
  }

  String get _myRole => _roleOf(widget.me);
  bool get _isOwner => _myRole == 'owner';
  bool get _isAdmin => _isOwner || _myRole == 'admin';
  bool get _isMember => _listOf('participants').contains(widget.me);
  bool get _isMuted => _listOf('muted_for').contains(widget.me);

  bool _can(String perm) {
    if (_isOwner) return true;
    if (!_isAdmin) return false;
    final p = _pdata[widget.me];
    final perms = p is Map ? p['permissions'] : null;
    if (perms is Map && perms[perm] is bool) return perms[perm] as bool;
    return perm != 'add_admins';
  }

  String get _name {
    final n = _data['name'] ?? _data['title'];
    return (n is String && n.trim().isNotEmpty) ? n : widget.fallbackName;
  }

  String? get _avatar {
    for (final v in [_data['avatar_url'], _data['photo_url'], widget.fallbackAvatar]) {
      if (v is String && v.isNotEmpty) return v;
    }
    return null;
  }

  String get _about => (_data['description'] ?? _data['about'] ?? '').toString();
  bool get _isPublic => _data['is_public'] == true;
  String get _username => (_data['username'] ?? '').toString();
  String get _link {
    if (_isPublic && _username.isNotEmpty) return '$_kLinkBase$_username';
    final code = (_data['invite_code'] ?? '').toString();
    return code.isEmpty ? '$_kLinkBase${widget.channelId}' : '$_kLinkBase${widget.channelId}?invite=$code';
  }

  String _who(String? uid) {
    if (uid == null) return 'Someone';
    if (uid == widget.me) return 'You';
    return (_users[uid]?[_kUserNameField] ?? 'User').toString();
  }

  String? _avatarOf(String? uid) {
    final a = _users[uid]?[_kUserAvatarField];
    return (a is String && a.isNotEmpty) ? a : null;
  }

  void _prefetch() {
    final ids = <String>{..._listOf('banned_users')};
    for (final e in _pdata.entries) {
      final r = e.value is Map ? (e.value['role'] ?? '') : '';
      if (r == 'owner' || r == 'admin') ids.add(e.key);
    }
    _fetch(ids);
  }

  Future<void> _fetch(Iterable<String> ids) async {
    final need = ids.where((id) => !_users.containsKey(id) && !_fetching.contains(id)).toSet().toList();
    if (need.isEmpty) return;
    _fetching.addAll(need);
    for (var i = 0; i < need.length; i += 10) {
      final chunk = need.sublist(i, math.min(i + 10, need.length));
      try {
        final snap = await FirebaseFirestore.instance
            .collection('users')
            .where(FieldPath.documentId, whereIn: chunk)
            .get()
            .timeout(const Duration(seconds: 10));
        for (final d in snap.docs) {
          _users[d.id] = d.data();
        }
      } catch (_) {}
      for (final c in chunk) {
        _users.putIfAbsent(c, () => <String, dynamic>{});
      }
    }
    if (mounted) setState(() {});
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _run(Future<void> Function() job, {String? ok}) async {
    try {
      await job();
      if (ok != null) _snack(ok);
    } catch (e) {
      _snack('Could not save: $e');
    }
  }

  Future<void> _setting(String key, dynamic value, {String? logLabel}) => _run(() async {
        await _ref.update({'settings.$key': value});
        _writeAdminLog(widget.channelId, widget.me, 'setting', detail: logLabel ?? key);
      });

  void _push(String page) => setState(() {
        _search.clear();
        _stack.add(page);
      });

  void _back() {
    if (_stack.length > 1) {
      setState(() {
        _search.clear();
        _stack.removeLast();
      });
    } else {
      Navigator.pop(context);
    }
  }

  // ─── look ───
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  Color get _bg => _dark ? const Color(0xFF17212B) : const Color(0xFFEFF1F4);
  Color get _surface => _dark ? const Color(0xFF1F2C34) : Colors.white;
  Color get _sub2 => Theme.of(context).colorScheme.onSurface.withOpacity(0.55);

  Widget _card(List<Widget> children) {
    final list = children.where((w) => w is! SizedBox || (w.height != 0)).toList();
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      decoration: BoxDecoration(color: _surface, borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: list),
    );
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 12, 16, 2),
        child: Text(t, style: const TextStyle(color: _kAccent, fontWeight: FontWeight.w700, fontSize: 13.5)),
      );

  Widget _tile(
    IconData icon,
    String title, {
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    bool danger = false,
    Color? iconColor,
  }) {
    final c = danger ? Colors.red : (iconColor ?? _kAccent);
    return ListTile(
      dense: true,
      leading: Icon(icon, color: c, size: 23),
      title: Text(title, style: TextStyle(color: danger ? Colors.red : null, fontWeight: FontWeight.w500, fontSize: 15)),
      subtitle: subtitle == null ? null : Text(subtitle, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: _sub2, fontSize: 12.5)),
      trailing: trailing ?? (onTap != null && !danger ? Icon(Icons.chevron_right, color: _sub2, size: 20) : null),
      onTap: onTap,
    );
  }

  Widget _switchTile(IconData icon, String title, bool value, ValueChanged<bool> onChanged, {String? subtitle}) {
    return SwitchListTile(
      dense: true,
      secondary: Icon(icon, color: _kAccent, size: 23),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15)),
      subtitle: subtitle == null ? null : Text(subtitle, style: TextStyle(color: _sub2, fontSize: 12.5)),
      value: value,
      activeColor: _kAccent,
      onChanged: onChanged,
    );
  }

  Widget _ava(String? uid, {double r = 20}) {
    final a = _avatarOf(uid);
    final n = _who(uid);
    return CircleAvatar(
      radius: r,
      backgroundColor: _colorForUid(uid).withOpacity(0.25),
      backgroundImage: a != null ? CachedNetworkImageProvider(a) : null,
      child: a == null ? Text(n.isNotEmpty ? n[0].toUpperCase() : '?', style: TextStyle(color: _colorForUid(uid), fontWeight: FontWeight.w700)) : null,
    );
  }

  // ─── actions ───
  Future<String?> _askText(String title, String initial, {int maxLines = 1, int maxLen = 255, String? hint}) async {
    final ctrl = TextEditingController(text: initial);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: maxLines,
          minLines: 1,
          maxLength: maxLen,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    ctrl.dispose();
    return r;
  }

  Future<bool> _confirm(String title, String body, {String action = 'Confirm'}) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action, style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _editName() async {
    final v = await _askText('Channel name', _name, maxLen: 64);
    if (v == null || v.isEmpty || v == _name) return;
    await _run(() async {
      await _ref.update({'name': v});
      _writeAdminLog(widget.channelId, widget.me, 'info_name', detail: v);
    }, ok: 'Name updated');
  }

  Future<void> _editAbout() async {
    final v = await _askText('Description', _about, maxLines: 5, maxLen: 255, hint: 'What is this channel about?');
    if (v == null || v == _about) return;
    await _run(() async {
      await _ref.update({'description': v});
      _writeAdminLog(widget.channelId, widget.me, 'info_desc');
    }, ok: 'Description updated');
  }

  Future<void> _changePhoto() async {
    final asset = await showLumaGalleryPicker(context, title: 'Choose channel photo');
    if (asset == null || !mounted) return;
    final file = await asset.originFile;
    if (file == null) {
      _snack('Could not open selected photo');
      return;
    }
    setState(() => _busy = true);
    _snack('Uploading photo...');
    final url = await CloudinaryService.uploadImage(file, 'luma/channel_avatars');
    if (!mounted) return;
    setState(() => _busy = false);
    if (url == null) {
      _snack('Upload failed');
      return;
    }
    await _run(() async {
      await _ref.update({'avatar_url': url});
      _writeAdminLog(widget.channelId, widget.me, 'info_photo');
    }, ok: 'Photo updated');
  }

  Future<void> _toggleMute() => _run(() async {
        await _ref.update({'muted_for': _isMuted ? FieldValue.arrayRemove([widget.me]) : FieldValue.arrayUnion([widget.me])});
      });

  Future<void> _join() async {
    if (_listOf('banned_users').contains(widget.me)) {
      _snack('You were removed from this channel by an admin');
      return;
    }
    await _run(() async {
      await _ref.update(<Object, Object?>{
        'participants': FieldValue.arrayUnion([widget.me]),
        FieldPath(['participants_data', widget.me, 'role']): 'subscriber',
      });
    });
  }

  void _copyLink() {
    Clipboard.setData(ClipboardData(text: _link));
    _snack('Link copied');
  }

  Future<void> _report() async {
    const reasons = ['Spam', 'Violence', 'Pornography', 'Child abuse', 'Copyright', 'Other'];
    final r = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _surface,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.all(14), child: Text('Report channel', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          for (final x in reasons) ListTile(dense: true, title: Text(x), onTap: () => Navigator.pop(ctx, x)),
        ]),
      ),
    );
    if (r == null) return;
    await _run(() async {
      await FirebaseFirestore.instance.collection('reports').add({
        'type': 'channel',
        'target_type': 'channel',
        'target_id': widget.channelId,
        'target_name': _name,
        'channel_id': widget.channelId,
        'reporter_uid': widget.me,
        'reporter_id': widget.me,
        'reason': r,
        'description': '',
        'source': 'luma_chat_app',
        'status': 'open',
        'created_at': FieldValue.serverTimestamp(),
      });
    }, ok: 'Thanks, we will review this channel');
  }

  Future<void> _removeUser(String uid, {bool ban = false}) async {
    final ok = await _confirm(ban ? 'Remove and ban?' : 'Remove from channel?', '${_who(uid)} ${ban ? 'will not be able to join again.' : 'will be removed from the subscribers.'}', action: ban ? 'Ban' : 'Remove');
    if (!ok) return;
    await _run(() async {
      await _ref.update(<Object, Object?>{
        'participants': FieldValue.arrayRemove([uid]),
        FieldPath(['participants_data', uid]): FieldValue.delete(),
        if (ban) 'banned_users': FieldValue.arrayUnion([uid]),
      });
      _writeAdminLog(widget.channelId, widget.me, ban ? 'ban_user' : 'remove_user', target: uid);
    }, ok: ban ? 'User banned' : 'User removed');
  }

  Future<void> _unban(String uid) => _run(() async {
        await _ref.update({'banned_users': FieldValue.arrayRemove([uid])});
        _writeAdminLog(widget.channelId, widget.me, 'unban_user', target: uid);
      }, ok: 'User can join again');

  void _beginEditAdmin(String uid, {required bool isNew}) {
    final p = _pdata[uid];
    final perms = p is Map && p['permissions'] is Map ? Map<String, dynamic>.from(p['permissions']) : <String, dynamic>{};
    setState(() {
      _editUid = uid;
      _editNew = isNew;
      _editPerms = {
        for (final k in _kAdminPerms.keys) k: perms[k] is bool ? perms[k] as bool : (k != 'add_admins'),
      };
      _search.clear();
      _stack.add('perms');
    });
  }

  Future<void> _saveAdmin() async {
    final uid = _editUid;
    if (uid == null) return;
    await _run(() async {
      await _ref.update(<Object, Object?>{
        FieldPath(['participants_data', uid, 'role']): 'admin',
        FieldPath(['participants_data', uid, 'permissions']): _editPerms,
      });
      _writeAdminLog(widget.channelId, widget.me, _editNew ? 'promote' : 'admin_perms', target: uid);
    }, ok: _editNew ? 'Admin added' : 'Permissions saved');
    if (mounted) {
      setState(() {
        _stack.removeWhere((p) => p == 'perms' || p == 'pick_admin');
        if (_stack.isEmpty) _stack.add('main');
      });
    }
  }

  Future<void> _dismissAdmin() async {
    final uid = _editUid;
    if (uid == null) return;
    final ok = await _confirm('Dismiss admin?', '${_who(uid)} will become a regular subscriber.', action: 'Dismiss');
    if (!ok) return;
    await _run(() async {
      await _ref.update(<Object, Object?>{
        FieldPath(['participants_data', uid, 'role']): 'subscriber',
        FieldPath(['participants_data', uid, 'permissions']): FieldValue.delete(),
      });
      _writeAdminLog(widget.channelId, widget.me, 'dismiss', target: uid);
    }, ok: 'Admin dismissed');
    if (mounted) setState(() => _stack.removeLast());
  }

  Future<void> _transferTo(String uid) async {
    final ok = await _confirm('Transfer ownership?', '${_who(uid)} becomes the owner. You stay an admin. This cannot be undone by you.', action: 'Transfer');
    if (!ok) return;
    await _run(() async {
      await _ref.update(<Object, Object?>{
        FieldPath(['participants_data', uid, 'role']): 'owner',
        FieldPath(['participants_data', widget.me, 'role']): 'admin',
        FieldPath(['participants_data', widget.me, 'permissions']): {for (final k in _kAdminPerms.keys) k: true},
      });
      _writeAdminLog(widget.channelId, widget.me, 'transfer', target: uid);
    }, ok: 'Ownership transferred');
    if (mounted) setState(() => _stack.removeLast());
  }

  Future<void> _deleteChannel() async {
    final ok = await _confirm('Delete channel?', 'This permanently deletes "$_name" for all ${_listOf('participants').length} subscribers.', action: 'Delete');
    if (!ok) return;
    try {
      await _ref.delete();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      _snack('Could not delete: $e');
    }
  }

  Future<void> _saveType({required bool public}) async {
    if (public) {
      final u = _userCtrl.text.trim().replaceAll('@', '');
      if (!RegExp(r'^[a-zA-Z0-9_]{5,32}$').hasMatch(u)) {
        _snack('Use 5-32 letters, numbers or underscores');
        return;
      }
      await _run(() async {
        final taken = await FirebaseFirestore.instance.collection('chats').where('username', isEqualTo: u).limit(1).get();
        if (taken.docs.isNotEmpty && taken.docs.first.id != widget.channelId) {
          _snack('This link is already taken');
          return;
        }
        await _ref.update({'is_public': true, 'username': u});
        _writeAdminLog(widget.channelId, widget.me, 'type_public', detail: u);
        _snack('Channel is now public');
      });
    } else {
      await _run(() async {
        await _ref.update({'is_public': false, 'username': FieldValue.delete(), if ((_data['invite_code'] ?? '').toString().isEmpty) 'invite_code': const Uuid().v4().substring(0, 8)});
        _writeAdminLog(widget.channelId, widget.me, 'type_private');
      }, ok: 'Channel is now private');
    }
  }

  Future<void> _revokeInvite() async {
    final ok = await _confirm('Revoke link?', 'The current invite link stops working and a new one is created.', action: 'Revoke');
    if (!ok) return;
    await _run(() async {
      await _ref.update({'invite_code': const Uuid().v4().substring(0, 8)});
      _writeAdminLog(widget.channelId, widget.me, 'invite_revoked');
    }, ok: 'New link created');
  }

  void _closeThen(VoidCallback cb) {
    Navigator.pop(context);
    cb();
  }

  // ═════════════════════════ pages ═════════════════════════
  Widget _header() {
    final avatar = _avatar;
    final n = _listOf('participants').length;
    final verified = _data['is_verified'] == true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Column(children: [
        Stack(children: [
          CircleAvatar(
            radius: 48,
            backgroundColor: _kAccent.withOpacity(0.15),
            backgroundImage: avatar != null ? CachedNetworkImageProvider(avatar) : null,
            child: avatar == null ? const Icon(Icons.campaign, size: 44, color: _kAccent) : null,
          ),
          if (_can('change_info'))
            Positioned(
              right: 0,
              bottom: 0,
              child: GestureDetector(
                onTap: _busy ? null : _changePhoto,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: _kAccent, shape: BoxShape.circle, border: Border.all(color: _bg, width: 2)),
                  child: _busy
                      ? const Padding(padding: EdgeInsets.all(7), child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.camera_alt, size: 16, color: Colors.white),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(child: Text(_name, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
          if (verified) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.verified, color: _kAccent, size: 19)),
        ]),
        const SizedBox(height: 2),
        Text('channel · $n subscriber${n == 1 ? '' : 's'}', style: TextStyle(color: _sub2, fontSize: 13.5)),
        if (_isAdmin)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(color: _kAccent.withOpacity(0.14), borderRadius: BorderRadius.circular(12)),
              child: Text(_isOwner ? 'You are the owner' : 'You are an admin', style: const TextStyle(color: _kAccent, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ),
      ]),
    );
  }

  Widget _actBtn(IconData icon, String label, VoidCallback? onTap, {Color? color}) {
    final c = color ?? _kAccent;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: _surface,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, color: c, size: 24),
                const SizedBox(height: 4),
                Text(label, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _actions() {
    final member = _isMember;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      child: Row(children: [
        if (!member)
          _actBtn(Icons.add, 'Join', _join)
        else
          _actBtn(_isMuted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, _isMuted ? 'Unmute' : 'Mute', _toggleMute),
        _actBtn(Icons.search, 'Search', () => _closeThen(widget.onSearch)),
        _actBtn(Icons.ios_share, 'Share', _copyLink),
        if (_isAdmin && _can('change_info'))
          _actBtn(Icons.edit_outlined, 'Edit', _editName)
        else if (member && !_isOwner)
          _actBtn(Icons.exit_to_app, 'Leave', () => _closeThen(widget.onLeave), color: Colors.red),
      ]),
    );
  }

  List<Widget> _aboutCard({required bool editable}) {
    final created = _data['created_at'];
    return [
      _card([
        if (_about.isNotEmpty || editable)
          _tile(Icons.info_outline, _about.isEmpty ? 'Add a description' : _about, subtitle: 'About', onTap: editable ? _editAbout : null, trailing: editable ? Icon(Icons.edit_outlined, color: _sub2, size: 18) : const SizedBox.shrink()),
        _tile(Icons.link, _link, subtitle: 'Link · tap to copy', onTap: _copyLink, trailing: const SizedBox.shrink()),
        if (created is Timestamp)
          _tile(Icons.calendar_today_outlined, DateFormat('MMMM d, y').format(created.toDate()), subtitle: 'Created', trailing: const SizedBox.shrink()),
      ]),
    ];
  }

  Widget _contentCard() {
    return _card([
      _tile(Icons.photo_library_outlined, 'Media', onTap: () => _closeThen(() => widget.onOpenMedia(1))),
      _tile(Icons.link, 'Links', onTap: () => _closeThen(() => widget.onOpenMedia(2))),
      _tile(Icons.insert_drive_file_outlined, 'Files', onTap: () => _closeThen(() => widget.onOpenMedia(3))),
      if (widget.pinnedCount > 0) _tile(Icons.push_pin_outlined, 'Pinned posts', subtitle: '${widget.pinnedCount}', onTap: () => _closeThen(widget.onPinned)),
      if (_isAdmin && widget.scheduledCount > 0) _tile(Icons.schedule, 'Scheduled posts', subtitle: '${widget.scheduledCount}', onTap: () => _closeThen(widget.onScheduled)),
    ]);
  }

  // ─── MEMBER ───
  List<Widget> _memberMain() {
    final chWall = (_data['wallpaper_url'] ?? '').toString().isNotEmpty;
    return [
      _header(),
      _actions(),
      ..._aboutCard(editable: false),
      _contentCard(),
      _card([
        if (_isMember) _switchTile(Icons.notifications_outlined, 'Notifications', !_isMuted, (_) => _toggleMute()),
        if (!chWall)
          _tile(Icons.wallpaper, 'Wallpaper', subtitle: 'Only for you', onTap: () => _closeThen(widget.onPersonalWallpaper))
        else
          _tile(Icons.wallpaper, 'Wallpaper', subtitle: 'Set by the channel admins', trailing: const SizedBox.shrink()),
        _tile(Icons.cleaning_services_outlined, 'Clear history', onTap: () => _closeThen(widget.onClearHistory)),
      ]),
      _card([
        _tile(Icons.flag_outlined, 'Report channel', danger: true, onTap: _report),
        if (_isMember && !_isOwner) _tile(Icons.exit_to_app, 'Leave channel', danger: true, onTap: () => _closeThen(widget.onLeave)),
      ]),
      const SizedBox(height: 24),
    ];
  }

  // ─── ADMIN ───
  List<Widget> _adminMain() {
    final s = _settings;
    final admins = _pdata.entries.where((e) => e.value is Map && (e.value['role'] == 'owner' || e.value['role'] == 'admin')).length;
    final subs = _listOf('participants').length;
    return [
      _header(),
      _actions(),
      ..._aboutCard(editable: _can('change_info')),
      if (_can('change_info')) ...[
        _section('Channel'),
        _card([
          _tile(_isPublic ? Icons.public : Icons.lock_outline, 'Channel type', subtitle: _isPublic ? 'Public · @$_username' : 'Private', onTap: () {
            _userCtrl.text = _username;
            _push('type');
          }),
          _tile(Icons.wallpaper, 'Wallpaper for everyone', subtitle: (_data['wallpaper_url'] ?? '').toString().isEmpty ? 'Not set' : 'Visible to all subscribers', onTap: () => _closeThen(widget.onChannelWallpaper)),
          _tile(Icons.add_reaction_outlined, 'Reactions', subtitle: s['reactions_enabled'] == false ? 'Off' : ((s['allowed_reactions'] is List && (s['allowed_reactions'] as List).isNotEmpty) ? '${(s['allowed_reactions'] as List).length} allowed' : 'All'), onTap: () => _push('reactions')),
          _switchTile(Icons.chat_bubble_outline, 'Comments', s['comments_enabled'] != false, (v) => _setting('comments_enabled', v, logLabel: 'Comments ${v ? 'on' : 'off'}'), subtitle: 'Subscribers can discuss posts'),
          _switchTile(Icons.draw_outlined, 'Sign messages', s['signatures_enabled'] == true, (v) => _setting('signatures_enabled', v, logLabel: 'Sign messages ${v ? 'on' : 'off'}'), subtitle: 'Show the admin name on posts'),
          _switchTile(Icons.shield_outlined, 'Restrict saving content', s['protected_content'] == true, (v) => _setting('protected_content', v, logLabel: 'Restrict saving ${v ? 'on' : 'off'}'), subtitle: 'Subscribers cannot copy, save or forward'),
          _switchTile(Icons.notifications_off_outlined, 'Silent posts by default', s['silent_default'] == true, (v) => _setting('silent_default', v, logLabel: 'Silent posts ${v ? 'on' : 'off'}'), subtitle: 'New posts do not send a notification'),
        ]),
      ],
      _section('Manage channel'),
      _card([
        _tile(Icons.admin_panel_settings_outlined, 'Administrators', subtitle: '$admins', onTap: () => _push('admins')),
        if (_can('manage_subs')) ...[
          _tile(Icons.people_outline, 'Subscribers', subtitle: '$subs', onTap: () {
            _fetch(_listOf('participants').take(300));
            _push('subs');
          }),
          _tile(Icons.person_off_outlined, 'Removed users', subtitle: '${_listOf('banned_users').length}', onTap: () => _push('banned')),
        ],
        _tile(Icons.history, 'Recent actions', onTap: () => _push('log')),
        if (subs >= 500) _tile(Icons.bar_chart, 'Statistics', onTap: () => _closeThen(() => Navigator.pushNamed(context, '/channel_stats', arguments: {'channelId': widget.channelId}))),
      ]),
      _section('Content'),
      _contentCard(),
      _card([
        if (_isMember) _switchTile(Icons.notifications_outlined, 'Notifications', !_isMuted, (_) => _toggleMute()),
        _tile(Icons.cleaning_services_outlined, 'Clear history', onTap: () => _closeThen(widget.onClearHistory)),
      ]),
      _card([
        if (_isOwner) _tile(Icons.swap_horiz, 'Transfer ownership', onTap: () => _push('transfer')),
        if (_isOwner) _tile(Icons.delete_forever_outlined, 'Delete channel', danger: true, onTap: _deleteChannel),
        if (!_isOwner && _isMember) _tile(Icons.exit_to_app, 'Leave channel', danger: true, onTap: () => _closeThen(widget.onLeave)),
      ]),
      const SizedBox(height: 24),
    ];
  }

  // ─── sub pages ───
  Widget _roleBadge(String r) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: (r == 'owner' ? Colors.orange : _kAccent).withOpacity(0.15), borderRadius: BorderRadius.circular(10)),
        child: Text(r == 'owner' ? 'Owner' : 'Admin', style: TextStyle(color: r == 'owner' ? Colors.orange : _kAccent, fontSize: 11, fontWeight: FontWeight.w700)),
      );

  List<Widget> _adminsPage() {
    final entries = _pdata.entries.where((e) => e.value is Map && (e.value['role'] == 'owner' || e.value['role'] == 'admin')).toList()
      ..sort((a, b) => (a.value['role'] == 'owner' ? 0 : 1).compareTo(b.value['role'] == 'owner' ? 0 : 1));
    return [
      if (_can('add_admins')) _card([_tile(Icons.person_add_alt_1_outlined, 'Add administrator', onTap: () {
        _fetch(_listOf('participants').take(300));
        _push('pick_admin');
      })]),
      _card([
        for (final e in entries)
          ListTile(
            leading: _ava(e.key),
            title: Text(_who(e.key), style: const TextStyle(fontWeight: FontWeight.w600)),
            trailing: _roleBadge((e.value['role'] ?? 'admin').toString()),
            onTap: (_can('add_admins') && e.value['role'] != 'owner' && e.key != widget.me) ? () => _beginEditAdmin(e.key, isNew: false) : null,
          ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 6, 22, 20),
        child: Text('Admins can post and manage the channel according to the rights the owner gave them.', style: TextStyle(color: _sub2, fontSize: 12.5)),
      ),
    ];
  }

  Widget _searchBox(String hint) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
        child: TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: const Icon(Icons.search),
            isDense: true,
            filled: true,
            fillColor: _surface,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
          ),
        ),
      );

  List<String> _filteredSubs({bool excludeAdmins = false}) {
    final q = _search.text.trim().toLowerCase();
    final banned = _listOf('banned_users');
    return _listOf('participants').where((u) {
      if (banned.contains(u)) return false;
      if (excludeAdmins && (_roleOf(u) == 'owner' || _roleOf(u) == 'admin')) return false;
      if (q.isEmpty) return true;
      return _who(u).toLowerCase().contains(q);
    }).take(300).toList();
  }

  List<Widget> _pickAdminPage() {
    final list = _filteredSubs(excludeAdmins: true);
    return [
      _searchBox('Search subscribers'),
      _card([
        if (list.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Center(child: Text('No subscribers to promote'))),
        for (final u in list) ListTile(leading: _ava(u), title: Text(_who(u)), onTap: () => _beginEditAdmin(u, isNew: true)),
      ]),
    ];
  }

  List<Widget> _permsPage() {
    final uid = _editUid;
    if (uid == null) return [];
    return [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(children: [_ava(uid, r: 34), const SizedBox(height: 8), Text(_who(uid), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))]),
      ),
      _section('What can this admin do?'),
      _card([
        for (final e in _kAdminPerms.entries)
          SwitchListTile(
            dense: true,
            title: Text(e.value, style: const TextStyle(fontSize: 15)),
            value: _editPerms[e.key] ?? false,
            activeColor: _kAccent,
            onChanged: (v) => setState(() => _editPerms[e.key] = v),
          ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: SizedBox(
          height: 48,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _kAccent, foregroundColor: Colors.white, shape: const StadiumBorder()),
            onPressed: _saveAdmin,
            child: Text(_editNew ? 'Promote to admin' : 'Save'),
          ),
        ),
      ),
      if (!_editNew) _card([_tile(Icons.person_remove_outlined, 'Dismiss admin', danger: true, onTap: _dismissAdmin)]),
      const SizedBox(height: 24),
    ];
  }

  List<Widget> _subsPage() {
    final list = _filteredSubs();
    final canAdmin = _can('add_admins');
    return [
      _searchBox('Search subscribers'),
      _card([
        if (list.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Center(child: Text('Nobody found'))),
        for (final u in list)
          ListTile(
            leading: _ava(u),
            title: Text(_who(u)),
            subtitle: (_roleOf(u) == 'owner' || _roleOf(u) == 'admin') ? Text(_roleOf(u) == 'owner' ? 'Owner' : 'Admin', style: const TextStyle(color: _kAccent, fontSize: 12)) : null,
            trailing: (u == widget.me || _roleOf(u) == 'owner')
                ? null
                : PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert, color: _sub2),
                    onSelected: (v) {
                      if (v == 'admin') _beginEditAdmin(u, isNew: _roleOf(u) != 'admin');
                      if (v == 'remove') _removeUser(u);
                      if (v == 'ban') _removeUser(u, ban: true);
                    },
                    itemBuilder: (_) => [
                      if (canAdmin) PopupMenuItem(value: 'admin', child: Text(_roleOf(u) == 'admin' ? 'Edit admin rights' : 'Promote to admin')),
                      if (_roleOf(u) != 'admin') const PopupMenuItem(value: 'remove', child: Text('Remove from channel')),
                      if (_roleOf(u) != 'admin') const PopupMenuItem(value: 'ban', child: Text('Remove and ban', style: TextStyle(color: Colors.red))),
                    ],
                  ),
          ),
      ]),
    ];
  }

  List<Widget> _bannedPage() {
    final list = _listOf('banned_users');
    return [
      _card([
        if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No removed users'))),
        for (final u in list)
          ListTile(leading: _ava(u), title: Text(_who(u)), trailing: TextButton(onPressed: () => _unban(u), child: const Text('Unban'))),
      ]),
    ];
  }

  List<Widget> _typePage() {
    return [
      _section('Channel type'),
      _card([
        RadioListTile<bool>(
          dense: true,
          value: false,
          groupValue: _isPublic,
          activeColor: _kAccent,
          title: const Text('Private'),
          subtitle: const Text('People can join only with an invite link'),
          onChanged: (_) => _saveType(public: false),
        ),
        RadioListTile<bool>(
          dense: true,
          value: true,
          groupValue: _isPublic,
          activeColor: _kAccent,
          title: const Text('Public'),
          subtitle: const Text('Anyone can find and join it by its link'),
          onChanged: (_) {
            if (_userCtrl.text.trim().isEmpty) {
              _snack('Choose a link name below, then tap Save');
            } else {
              _saveType(public: true);
            }
          },
        ),
      ]),
      _section(_isPublic ? 'Public link' : 'Public link name (for public channels)'),
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _userCtrl,
              decoration: InputDecoration(
                prefixText: '@',
                hintText: 'channel_name',
                isDense: true,
                filled: true,
                fillColor: _surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _kAccent, foregroundColor: Colors.white, shape: const StadiumBorder()),
            onPressed: () => _saveType(public: true),
            child: const Text('Save'),
          ),
        ]),
      ),
      _section('Link'),
      _card([
        _tile(Icons.link, _link, subtitle: 'Tap to copy', onTap: _copyLink, trailing: const SizedBox.shrink()),
        if (!_isPublic) _tile(Icons.refresh, 'Revoke link', danger: true, onTap: _revokeInvite),
      ]),
      const SizedBox(height: 24),
    ];
  }

  List<Widget> _reactionsPage() {
    final s = _settings;
    final on = s['reactions_enabled'] != false;
    final allowed = (s['allowed_reactions'] is List) ? (s['allowed_reactions'] as List).map((e) => e.toString()).toList() : <String>[];
    return [
      _card([_switchTile(Icons.add_reaction_outlined, 'Reactions', on, (v) => _setting('reactions_enabled', v, logLabel: 'Reactions ${v ? 'on' : 'off'}'))]),
      if (on) ...[
        _section('Allowed reactions'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text('Pick the reactions subscribers can use. Choose none to allow all of them.', style: TextStyle(color: _sub2, fontSize: 12.5)),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (final e in _kReactionChoices)
              GestureDetector(
                onTap: () {
                  final next = [...allowed];
                  next.contains(e) ? next.remove(e) : next.add(e);
                  _setting('allowed_reactions', next, logLabel: 'Allowed reactions');
                },
                child: Container(
                  width: 54,
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: allowed.contains(e) ? _kAccent.withOpacity(0.2) : _surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: allowed.contains(e) ? _kAccent : Colors.transparent, width: 2),
                  ),
                  child: Text(e, style: const TextStyle(fontSize: 26)),
                ),
              ),
          ]),
        ),
      ],
    ];
  }

  String _logText(Map<String, dynamic> l) {
    final a = (l['action'] ?? '').toString();
    final who = _who(l['admin_id']?.toString());
    final target = l['target_id'] != null ? _who(l['target_id'].toString()) : '';
    final d = (l['detail'] ?? '').toString();
    switch (a) {
      case 'edit_post':
        return '$who edited a post';
      case 'delete_post':
        return '$who deleted a post';
      case 'pin_post':
        return '$who pinned a post';
      case 'unpin_post':
        return '$who unpinned a post';
      case 'wallpaper_set':
        return '$who changed the channel wallpaper';
      case 'wallpaper_removed':
        return '$who removed the channel wallpaper';
      case 'info_name':
        return '$who changed the channel name to "$d"';
      case 'info_desc':
        return '$who changed the description';
      case 'info_photo':
        return '$who changed the channel photo';
      case 'promote':
        return '$who promoted $target to admin';
      case 'admin_perms':
        return '$who changed the rights of $target';
      case 'dismiss':
        return '$who dismissed $target as admin';
      case 'remove_user':
        return '$who removed $target';
      case 'ban_user':
        return '$who banned $target';
      case 'unban_user':
        return '$who unbanned $target';
      case 'transfer':
        return '$who transferred ownership to $target';
      case 'type_public':
        return '$who made the channel public (@$d)';
      case 'type_private':
        return '$who made the channel private';
      case 'invite_revoked':
        return '$who revoked the invite link';
      case 'setting':
        return '$who changed: $d';
      default:
        return '$who did something';
    }
  }

  List<Widget> _logPage() {
    return [
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _ref.collection('admin_log').orderBy('created_at', descending: true).limit(60).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Could not load recent actions')));
          if (!snap.hasData) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
          final docs = snap.data!.docs;
          final ids = <String>{};
          for (final d in docs) {
            final x = d.data();
            if (x['admin_id'] != null) ids.add(x['admin_id'].toString());
            if (x['target_id'] != null) ids.add(x['target_id'].toString());
          }
          WidgetsBinding.instance.addPostFrameCallback((_) => _fetch(ids));
          if (docs.isEmpty) return const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No actions yet')));
          return _card([
            for (final d in docs)
              ListTile(
                dense: true,
                leading: _ava(d.data()['admin_id']?.toString(), r: 17),
                title: Text(_logText(d.data()), style: const TextStyle(fontSize: 14)),
                subtitle: d.data()['created_at'] is Timestamp
                    ? Text(DateFormat('MMM d, HH:mm').format((d.data()['created_at'] as Timestamp).toDate()), style: TextStyle(color: _sub2, fontSize: 12))
                    : null,
              ),
          ]);
        },
      ),
    ];
  }

  List<Widget> _transferPage() {
    final admins = _pdata.entries.where((e) => e.value is Map && e.value['role'] == 'admin').map((e) => e.key).toList();
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 4),
        child: Text('Choose one of your admins to become the new owner.', style: TextStyle(color: _sub2, fontSize: 13)),
      ),
      _card([
        if (admins.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Center(child: Text('Add an administrator first'))),
        for (final u in admins) ListTile(leading: _ava(u), title: Text(_who(u)), onTap: () => _transferTo(u)),
      ]),
    ];
  }

  String get _page => _stack.last;

  String get _title {
    switch (_page) {
      case 'admins':
        return 'Administrators';
      case 'pick_admin':
        return 'Add administrator';
      case 'perms':
        return _editNew ? 'New admin' : 'Admin rights';
      case 'subs':
        return 'Subscribers';
      case 'banned':
        return 'Removed users';
      case 'type':
        return 'Channel type';
      case 'reactions':
        return 'Reactions';
      case 'log':
        return 'Recent actions';
      case 'transfer':
        return 'Transfer ownership';
      default:
        return _isAdmin ? 'Manage channel' : 'Channel info';
    }
  }

  List<Widget> _body() {
    if (_ch == null) {
      return [const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))];
    }
    if (_missing) return [const Padding(padding: EdgeInsets.all(40), child: Center(child: Text('This channel is unavailable')))];
    switch (_page) {
      case 'admins':
        return _adminsPage();
      case 'pick_admin':
        return _pickAdminPage();
      case 'perms':
        return _permsPage();
      case 'subs':
        return _subsPage();
      case 'banned':
        return _bannedPage();
      case 'type':
        return _typePage();
      case 'reactions':
        return _reactionsPage();
      case 'log':
        return _logPage();
      case 'transfer':
        return _transferPage();
      default:
        return _isAdmin ? _adminMain() : _memberMain();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _stack.length <= 1,
      onPopInvoked: (didPop) {
        if (!didPop && _stack.length > 1) _back();
      },
      child: DraggableScrollableSheet(
        initialChildSize: 0.93,
        minChildSize: 0.55,
        maxChildSize: 0.97,
        expand: false,
        builder: (ctx, sc) {
          return Container(
            decoration: BoxDecoration(color: _bg, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
            child: Column(children: [
              Container(margin: const EdgeInsets.only(top: 8, bottom: 2), height: 4, width: 40, decoration: BoxDecoration(color: Colors.grey[500], borderRadius: BorderRadius.circular(2))),
              SizedBox(
                height: 48,
                child: Row(children: [
                  IconButton(icon: Icon(_stack.length > 1 ? Icons.arrow_back : Icons.close), onPressed: _back),
                  Expanded(child: Text(_title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                ]),
              ),
              Expanded(
                child: ListView(
                  controller: sc,
                  padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
                  children: _body(),
                ),
              ),
            ]),
          );
        },
      ),
    );
  }
}

