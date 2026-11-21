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
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';

import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../services/cloudinary_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
// CONFIG
// ═══════════════════════════════════════════════════════════════════════════
const String _kGiphyApiKey = '7tXB3cisPGymcszQX85JFOY6kp3Gz47T';

const String _kUserNameField = 'display_name';
const String _kUserAvatarField = 'avatar_url';

const Color _kAccent = Color(0xFF3390EC);
const int _kPageSize = 80;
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
      .replaceAll('\n', ' ');
}

String _previewOf(Map<String, dynamic>? m) {
  if (m == null || m.isEmpty) return 'Message';
  switch ((m['type'] ?? m['media_type'] ?? 'text').toString()) {
    case 'image':
      return '📷 Photo';
    case 'video':
      return '🎬 Video';
    case 'audio':
      return m['file_name'] != null ? '🎵 ${m['file_name']}' : '🎤 Voice message';
    case 'gif':
      return 'GIF';
    case 'sticker':
      return 'Sticker';
    case 'file':
      return '📎 ${m['file_name'] ?? 'File'}';
    case 'system':
      return (m['content'] ?? m['text'] ?? '').toString();
    default:
      final t = (m['text'] ?? '').toString();
      return t.isEmpty ? 'Message' : t;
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

/// Turns any picked image into a 512x512 transparent PNG sticker.
/// shape: 'rounded' | 'circle' | 'original'
Future<Uint8List> _renderSticker(Uint8List source, String shape) async {
  final codec = await ui.instantiateImageCodec(source, targetWidth: 1024);
  final frame = await codec.getNextFrame();
  final img = frame.image;
  const s = 512.0;
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec, const Rect.fromLTWH(0, 0, s, s));
  final iw = img.width.toDouble();
  final ih = img.height.toDouble();
  final paint = Paint()
    ..isAntiAlias = true
    ..filterQuality = FilterQuality.high;
  if (shape == 'original') {
    final scale = math.min(s / iw, s / ih);
    final w = iw * scale;
    final h = ih * scale;
    final dst = Rect.fromLTWH((s - w) / 2, (s - h) / 2, w, h);
    canvas.clipRRect(RRect.fromRectAndRadius(dst, const Radius.circular(28)));
    canvas.drawImageRect(img, Rect.fromLTWH(0, 0, iw, ih), dst, paint);
  } else {
    final scale = math.max(s / iw, s / ih);
    final sw = s / scale;
    final sh = s / scale;
    final srcRect = Rect.fromLTWH((iw - sw) / 2, (ih - sh) / 2, sw, sh);
    const dst = Rect.fromLTWH(0, 0, s, s);
    if (shape == 'circle') {
      canvas.clipPath(Path()..addOval(dst));
    } else {
      canvas.clipRRect(RRect.fromRectAndRadius(dst, const Radius.circular(96)));
    }
    canvas.drawImageRect(img, srcRect, dst, paint);
  }
  final out = await rec.endRecording().toImage(512, 512);
  final data = await out.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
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

  /// Returns MediaRecorder.maxAmplitude when MainActivity implements an
  /// `amplitude` method. Returns null when it is not available.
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
  final _messageController = TextEditingController();
  final _messageFocus = FocusNode();
  final _scrollController = ScrollController();
  final _picker = ImagePicker();
  final _audioPlayer = AudioPlayer();
  final _LocalRecorder _audioRecorder = _LocalRecorder();
  final ValueNotifier<int> _infoTick = ValueNotifier<int>(0);

  // Session
  String? _me;
  String? _authName;
  bool _isMePremium = false;
  Map<String, dynamic>? _channel;
  Map<String, dynamic>? _myData;
  String? _loadError;

  // Wallpapers: the newest of (channel wallpaper, my personal wallpaper) wins
  String? _channelWallpaper;
  int _channelWallpaperMs = 0;
  String? _personalWallpaper;
  int _personalWallpaperMs = 0;

  String? get _wallpaper {
    final c = _channelWallpaper;
    final p = _personalWallpaper;
    if (p == null) return c;
    if (c == null) return p;
    return _channelWallpaperMs > _personalWallpaperMs ? c : p;
  }

  // Messages
  List<Map<String, dynamic>> _live = [];
  List<Map<String, dynamic>> _older = [];
  List<Map<String, dynamic>> _visible = [];
  List<Map<String, dynamic>> _scheduled = [];
  List<Map<String, dynamic>> _pins = [];
  List<Map<String, dynamic>> _myStickers = [];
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
  StreamSubscription? _stickerSub;
  Timer? _loadingFallback;
  Timer? _ticker;
  Timer? _flashTimer;
  Timer? _ampTimer;

  // Local (device) state: read pointer, cleared point, counted views
  int _lastReadMs = 0;
  int _clearedMs = 0;
  final Set<String> _viewed = {};
  final Map<String, Timer> _viewTimers = {};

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
  String? _editingId;
  bool _multiSelectMode = false;
  final Set<String> _selectedIds = {};
  String? _highlightId;
  final Map<String, GlobalKey> _msgKeys = {};
  final Map<String, Map<String, dynamic>> _userCache = {};

  // Voice recording
  bool _isRecording = false;
  bool _recStarting = false;
  bool _recFinishEarly = false;
  bool _recCancel = false;
  int _recSeconds = 0;
  DateTime? _recStart;
  bool _ampReal = true; // flips to false when MainActivity has no amplitude()
  double _simLevel = 0.3;
  final math.Random _rnd = math.Random();
  final List<double> _ampSamples = [];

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
  String get _channelLink {
    final l = _channel?['invite_link'];
    if (l is String && l.isNotEmpty) return l;
    return 'lumachat://channel/${widget.channelId}';
  }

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
    _listenToStickers();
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
    _loadingFallback?.cancel();
    _ticker?.cancel();
    _flashTimer?.cancel();
    _ampTimer?.cancel();
    _msgSub?.cancel();
    _chanSub?.cancel();
    _pinSub?.cancel();
    _meSub?.cancel();
    _stickerSub?.cancel();
    for (final t in _viewTimers.values) {
      t.cancel();
    }
    _infoTick.dispose();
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
      if (!mounted || !doc.exists) return;
      setState(() {
        _channel = doc.data();
        final w = _channel?['wallpaper_url'];
        _channelWallpaper = (w is String && w.isNotEmpty) ? w : null;
        final ts = _channel?['wallpaper_updated_at'];
        _channelWallpaperMs = ts is Timestamp ? ts.millisecondsSinceEpoch : 0;
      });
      _infoTick.value++;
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

  void _listenToStickers() {
    _stickerSub = FirebaseFirestore.instance
        .collection('users')
        .doc(_me)
        .collection('stickers')
        .orderBy('created_at', descending: true)
        .limit(100)
        .snapshots()
        .listen((snap) {
      if (!mounted) return;
      setState(() => _myStickers = snap.docs.map((d) => <String, dynamic>{'id': d.id, ...d.data()}).toList());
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
      _infoTick.value++;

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
        final times = data?['chat_wallpaper_times'];
        setState(() {
          if (walls is Map && walls[widget.channelId] is String) {
            final v = walls[widget.channelId] as String;
            if (v.isNotEmpty) _personalWallpaper = v;
          }
          if (times is Map && times[widget.channelId] is num) {
            _personalWallpaperMs = (times[widget.channelId] as num).toInt();
          }
        });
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
    _infoTick.value++;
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

  /// Real view counting: once per device per post, after the post stayed built for 1s.
  void _trackView(Map<String, dynamic> m) {
    final id = m['id']?.toString();
    final me = _me;
    if (id == null || me == null || m['type'] == 'system') return;
    if (m['sender_id'] == me || m['_pending'] == true) return;
    if (_viewed.contains(id) || _viewTimers.containsKey(id)) return;
    _viewTimers[id] = Timer(const Duration(seconds: 1), () async {
      _viewTimers.remove(id);
      if (!mounted) return;
      _viewed.add(id);
      _saveViewed();
      try {
        await _msgDoc(id).update({'views': FieldValue.increment(1)});
      } catch (_) {}
    });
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

  void _wrapSelection(String open, [String? close]) {
    close ??= open;
    final t = _messageController.text;
    final s = _messageController.selection;
    if (!s.isValid || s.isCollapsed) return;
    final a = math.min(s.start, s.end);
    final b = math.max(s.start, s.end);
    final hasBefore = a >= open.length && t.substring(a - open.length, a) == open;
    final hasAfter = b + close.length <= t.length && t.substring(b, b + close.length) == close;
    if (hasBefore && hasAfter) {
      final nt = t.substring(0, a - open.length) + t.substring(a, b) + t.substring(b + close.length);
      _messageController.value = TextEditingValue(
        text: nt,
        selection: TextSelection(baseOffset: a - open.length, extentOffset: b - open.length),
      );
      return;
    }
    final nt = t.replaceRange(a, b, '$open${t.substring(a, b)}$close');
    _messageController.value = TextEditingValue(
      text: nt,
      selection: TextSelection(baseOffset: a + open.length, extentOffset: b + open.length),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // POSTING (admins only)
  // ═══════════════════════════════════════════════════════════════════════
  Future<String?> _postMessage(Map<String, dynamic> data,
      {DateTime? scheduleAt, bool silent = false, bool system = false}) async {
    final me = _me;
    if (me == null) return null;
    if (!_isAdmin) {
      _showSnack('Only admins can post in this channel');
      return null;
    }
    final msgId = const Uuid().v4();
    final payload = <String, dynamic>{
      'id': msgId,
      'sender_id': me,
      'created_at': scheduleAt != null ? Timestamp.fromDate(scheduleAt) : FieldValue.serverTimestamp(),
      if (scheduleAt != null) 'scheduled_at': Timestamp.fromDate(scheduleAt),
      'views': 0,
      'is_read': true,
      if (silent) 'is_silent': true,
      if (!system && _signaturesEnabled) 'signature': _mySignature,
      ...data,
    };
    // Not awaited: the local snapshot shows the post immediately (works offline too).
    _msgs.doc(msgId).set(payload).catchError((e) {
      _showSnack('Post failed: $e');
    });
    if (scheduleAt == null) {
      _chatRef.update({
        'last_message': _stripFormatting(_previewOf(payload)),
        'last_message_at': FieldValue.serverTimestamp(),
        'last_message_sender_id': me,
      }).catchError((_) {});
    }
    if (!_atBottom && scheduleAt == null) Future.delayed(const Duration(milliseconds: 200), _scrollToBottom);
    return msgId;
  }

  Future<void> _sendPost({bool silent = false, DateTime? scheduleAt}) async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    if (_editingId != null) {
      await _commitEdit(text);
      return;
    }
    _messageController.clear();
    final id = await _postMessage({'text': text, 'type': 'text', 'media_type': 'text'}, silent: silent, scheduleAt: scheduleAt);
    if (id != null && scheduleAt != null) {
      _showSnack('Post scheduled for ${DateFormat('MMM d, HH:mm').format(scheduleAt)}');
    }
  }

  Future<void> _commitEdit(String text) async {
    final id = _editingId;
    if (id == null) return;
    _messageController.clear();
    setState(() => _editingId = null);
    try {
      await _msgDoc(id).update({'text': text, 'edited': true, 'edited_at': FieldValue.serverTimestamp()});
      if (_visible.isNotEmpty && _visible.first['id'] == id) {
        _chatRef.update({'last_message': _stripFormatting(text)}).catchError((_) {});
      }
      _syncOlder(id);
    } catch (e) {
      _showSnack('Edit failed: $e');
    }
  }

  void _startEdit(Map<String, dynamic> m) {
    final text = (m['text'] ?? '').toString();
    setState(() {
      _editingId = m['id'].toString();
      _messageController.text = text;
      _messageController.selection = TextSelection.collapsed(offset: text.length);
    });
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

  // ─── Custom stickers ───
  Future<AssetEntity?> _pickAsset(String title) {
    return Navigator.push<AssetEntity>(
      context,
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _GalleryPickerScreen(title: title)),
    );
  }

  Future<File?> _assetToJpeg(AssetEntity a, {int w = 1080, int h = 1080}) async {
    try {
      final data = await a.thumbnailDataWithSize(ThumbnailSize(w, h), quality: 88);
      if (data == null) return null;
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/pick_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await f.writeAsBytes(data);
      return f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _createSticker() async {
    final me = _me;
    if (me == null) return;
    final asset = await _pickAsset('Pick a photo for your sticker');
    if (asset == null || !mounted) return;
    final raw = await asset.thumbnailDataWithSize(const ThumbnailSize(1024, 1024), quality: 95);
    if (raw == null) {
      _showSnack('Could not read that image');
      return;
    }
    if (!mounted) return;
    final png = await showDialog<Uint8List>(
      context: context,
      builder: (_) => _StickerEditorDialog(source: raw),
    );
    if (png == null || !mounted) return;
    _showSnack('Creating sticker...');
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/sticker_${DateTime.now().millisecondsSinceEpoch}.png');
      await f.writeAsBytes(png);
      final url = await CloudinaryService.uploadImage(f, 'luma/stickers');
      if (url == null) {
        _showSnack('Upload failed');
        return;
      }
      await _saveSticker(url);
      _showSnack('Sticker added to your collection');
    } catch (e) {
      _showSnack('Could not create sticker: $e');
    }
  }

  Future<void> _saveSticker(String url) async {
    final me = _me;
    if (me == null) return;
    if (_myStickers.any((s) => s['url'] == url)) {
      _showSnack('Already in your stickers');
      return;
    }
    final id = const Uuid().v4();
    try {
      await FirebaseFirestore.instance.collection('users').doc(me).collection('stickers').doc(id).set({
        'id': id,
        'url': url,
        'created_at': FieldValue.serverTimestamp(),
      });
      _showSnack('Added to your stickers');
    } catch (e) {
      _showSnack('Could not save sticker: $e');
    }
  }

  Future<void> _deleteSticker(String id) async {
    final me = _me;
    if (me == null) return;
    final ok = await _confirm('Delete sticker?', 'It will be removed from your collection.');
    if (!ok) return;
    try {
      await FirebaseFirestore.instance.collection('users').doc(me).collection('stickers').doc(id).delete();
    } catch (e) {
      _showSnack('Could not delete: $e');
    }
  }

  Future<void> _sendAssets(List<AssetEntity> assets) async {
    final limit = _isMePremium ? (5 * 1024 * 1024 * 1024) : (200 * 1024 * 1024);
    for (var i = 0; i < assets.length; i++) {
      final a = assets[i];
      try {
        final file = await a.file;
        if (file == null) continue;
        final size = await file.length();
        if (size > limit) {
          _showSnack(_isMePremium ? 'Max 5GB' : 'Upgrade to Premium for >200MB');
          continue;
        }
        final isVideo = a.type == AssetType.video;
        _showSnack('Uploading ${i + 1}/${assets.length}...');
        final url = isVideo
            ? await CloudinaryService.uploadVideo(file, 'luma/channels')
            : await CloudinaryService.uploadImage(file, 'luma/channels');
        if (url == null) {
          _showSnack('Upload failed');
          continue;
        }
        await _postMessage({
          'type': isVideo ? 'video' : 'image',
          'media_type': isVideo ? 'video' : 'image',
          'media_url': url,
        });
      } catch (e) {
        _showSnack('Post failed: $e');
      }
    }
    if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
  }

  Future<void> _pickFromCamera({bool closeSheet = false}) async {
    try {
      if (closeSheet) {
        Navigator.pop(context);
        await Future.delayed(const Duration(milliseconds: 300));
      }
      final XFile? photo = await _picker.pickImage(source: ImageSource.camera);
      if (photo != null) {
        _showSnack('Uploading...');
        final url = await CloudinaryService.uploadImage(File(photo.path), 'luma/channels');
        if (url != null && mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          await _postMessage({'type': 'image', 'media_type': 'image', 'media_url': url});
        } else {
          _showSnack('Upload failed');
        }
      }
    } catch (e) {
      _showSnack('Camera error: $e');
    }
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
  // VOICE POSTS (with live waveform)
  // ═══════════════════════════════════════════════════════════════════════
  double _nextAmplitudeSample(int? real) {
    if (_ampReal && real != null) return math.sqrt(_c01(real / 32767.0));
    // No native amplitude: animate a natural-looking voice wave instead.
    final target = 0.12 + _rnd.nextDouble() * 0.88;
    _simLevel += (target - _simLevel) * 0.55;
    return _c01(_simLevel);
  }

  Future<void> _startRecording() async {
    if (_isRecording || _recStarting || !_isAdmin) return;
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
      _ampReal = true;
      _simLevel = 0.3;
      _recStart = DateTime.now();
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _recSeconds = 0;
        _recCancel = false;
      });
      _ampTimer?.cancel();
      _ampTimer = Timer.periodic(const Duration(milliseconds: 80), (_) async {
        if (!_isRecording) return;
        int? real;
        if (_ampReal) {
          real = await _audioRecorder.amplitude();
          if (real == null) _ampReal = false;
        }
        if (!_isRecording) return;
        _ampSamples.add(_nextAmplitudeSample(real));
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
    if (_ampSamples.length < 8) return null;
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

  Future<void> _openMedia(Map<String, dynamic> m) async {
    final url = m['media_url']?.toString();
    if (url == null) return;
    final type = (m['type'] ?? '').toString();
    final ext = type == 'image'
        ? 'jpg'
        : type == 'video'
            ? 'mp4'
            : type == 'audio'
                ? 'm4a'
                : 'bin';
    try {
      final path = await _download(url, ext: ext, fileName: m['file_name']?.toString());
      if (path == null || !mounted) return;
      if (type == 'image') {
        Navigator.push(context, MaterialPageRoute(builder: (_) => _ImageViewerScreen(imagePath: path)));
      } else {
        await OpenFilex.open(path);
      }
    } catch (e) {
      _showSnack('Download failed: $e');
    }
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
    final id = m['id'].toString();
    final r = m['reactions'];
    final has = r is Map && r[emoji] is List && (r[emoji] as List).contains(me);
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
    } catch (e) {
      _showSnack('Could not pin: $e');
    }
  }

  Future<void> _unpin(String messageId) async {
    try {
      await _pinsRef.doc(messageId).delete();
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

  Future<void> _deletePost(String id) async {
    try {
      await _msgDoc(id).update({'deleted_for_everyone': true, 'text': 'Deleted'});
      if (_pins.any((p) => p['message_id'] == id)) await _unpin(id);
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
    const keep = ['type', 'media_type', 'text', 'media_url', 'file_name', 'duration', 'waveform'];
    final out = <String, dynamic>{};
    for (final k in keep) {
      if (m[k] != null) out[k] = m[k];
    }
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
      ..showSnackBar(SnackBar(content: Text(s)));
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
                if (_pins.isNotEmpty) _buildPinnedBar(theme, isDark),
                Expanded(child: _buildListArea(theme, isDark)),
                _buildBottomArea(theme, isDark),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Wallpaper ───
  Widget _wallpaperLayer(bool isDark) {
    final w = _wallpaper;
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

  Widget _headerCircle({required IconData icon, required VoidCallback onTap}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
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
            _headerCircle(icon: _multiSelectMode ? Icons.close : Icons.arrow_back, onTap: _onBackPressed),
            const SizedBox(width: 8),
            Expanded(
              child: GestureDetector(
                onTap: _showChannelInfo,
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
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: theme.colorScheme.onSurface, fontSize: 15, fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (verified) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.verified, color: _kAccent, size: 14)),
                              if (_isMuted) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.notifications_off, size: 13, color: theme.colorScheme.onSurface.withOpacity(0.45))),
                            ]),
                            Text(
                              _channel == null ? '' : '$n subscriber${n == 1 ? '' : 's'}',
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
            const SizedBox(width: 8),
            _headerCircle(icon: Icons.search, onTap: () => _openSearch()),
            const SizedBox(width: 8),
            _headerCircle(icon: Icons.more_vert, onTap: _showMoreMenu),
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
            if (_isAdmin)
              IconButton(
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
    if (_me == null) {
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
      ],
    );
  }

  Widget _buildItem(int i, List<Map<String, dynamic>> list, ThemeData theme, bool isDark) {
    final m = list[i];
    final id = m['id'].toString();
    final older = i + 1 < list.length ? list[i + 1] : null;
    final t = _msgTime(m);
    final showDate = older == null || !_sameDay(t, _msgTime(older));
    final showDivider = id == _dividerAnchorId;
    _trackView(m);
    return KeyedSubtree(
      key: _keyFor(id),
      child: Column(
        children: [
          if (showDate) _dateChip(t, theme, isDark),
          if (showDivider) _unreadDivider(),
          m['type'] == 'system' ? _systemRow(m, theme, isDark) : _buildPost(m, theme, isDark),
        ],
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
  // POST CARD (shrink-wrapped like Telegram, with inline footer)
  // ═══════════════════════════════════════════════════════════════════════
  double _metaReserve(Map<String, dynamic> m) {
    var w = 46.0; // time
    if (m['_pending'] != true) w += 52; // eye + views
    if (m['is_silent'] == true) w += 16;
    if (m['edited'] == true) w += 38;
    final sig = m['signature']?.toString();
    if (sig != null && sig.isNotEmpty) w += math.min(sig.length * 6.5, 100) + 10;
    return w;
  }

  /// Views + time footer. onMedia = white pill that sits on top of a photo/video/sticker.
  Widget _metaRow(Map<String, dynamic> m, ThemeData theme, {bool onMedia = false}) {
    final metaColor = onMedia ? Colors.white : theme.colorScheme.onSurface.withOpacity(0.5);
    final views = (m['views'] as num?)?.toInt() ?? 0;
    final sig = m['signature']?.toString();
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sig != null && sig.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 100),
              child: Text(sig,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: onMedia ? Colors.white : _kAccent, fontWeight: FontWeight.w600)),
            ),
          ),
        if (m['_pending'] == true)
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
    if (!onMedia) return row;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: Colors.black.withOpacity(0.45), borderRadius: BorderRadius.circular(10)),
      child: row,
    );
  }

  Widget _withOverlay(Widget media, Widget? overlay) {
    if (overlay == null) return media;
    return Stack(children: [media, Positioned(right: 6, bottom: 6, child: overlay)]);
  }

  Widget _commentsChip(Map<String, dynamic> m, {required bool solid, required bool isDark}) {
    final count = (m['comments_count'] as num?)?.toInt() ?? 0;
    final label = count == 0 ? 'Leave a comment' : '$count comment${count == 1 ? '' : 's'}';
    return GestureDetector(
      onTap: () => _openComments(m),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        decoration: BoxDecoration(
          color: solid ? (isDark ? const Color(0xFF1F2C34) : Colors.white) : _kAccent.withOpacity(0.10),
          borderRadius: BorderRadius.circular(14),
          boxShadow: solid ? [BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 3, offset: const Offset(0, 1))] : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.chat_bubble_outline, size: 15, color: _kAccent),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(fontSize: 13, color: _kAccent, fontWeight: FontWeight.w600)),
            const SizedBox(width: 2),
            const Icon(Icons.chevron_right, size: 16, color: _kAccent),
          ],
        ),
      ),
    );
  }

  Widget _buildPost(Map<String, dynamic> m, ThemeData theme, bool isDark) {
    final id = m['id'].toString();
    final type = (m['type'] ?? m['media_type'] ?? 'text').toString();
    final url = m['media_url']?.toString();
    final text = (m['text'] ?? '').toString();
    final selected = _selectedIds.contains(id);
    final highlighted = _highlightId == id;

    final frameless = (type == 'sticker' || type == 'gif') && url != null && text.isEmpty;
    final isImgVid = (type == 'image' || type == 'video') && url != null;
    final isAudio = type == 'audio' && url != null;
    final isFile = type == 'file' && url != null;
    final link = (type == 'text' && text.isNotEmpty) ? _firstUrl(text) : null;

    final baseColor = isDark ? const Color(0xFF1F2C34) : Colors.white;
    var color = frameless ? Colors.transparent : baseColor;
    if (selected) color = Color.alphaBlend(_kAccent.withOpacity(0.3), color);
    if (highlighted) color = Color.alphaBlend(_kAccent.withOpacity(0.35), color);

    // Inner width: null = shrink-wrap to the text (like Telegram).
    double? innerW;
    if (isImgVid) {
      innerW = 270;
    } else if (isAudio || isFile) {
      innerW = 238;
    } else if (link != null) {
      innerW = 230;
    } else if ((type == 'sticker' || type == 'gif') && url != null) {
      innerW = 230;
    }

    final overlayMeta = (isImgVid || frameless) && text.isEmpty;
    final inlineMeta = text.isNotEmpty && innerW == null;
    final needFooter = !inlineMeta && !overlayMeta;
    final reactions = m['reactions'];
    final hasReactions = _reactionsEnabled && reactions is Map && reactions.values.any((v) => v is List && v.isNotEmpty);
    final showComments = _commentsEnabled && m['_pending'] != true;
    final onSurface = theme.colorScheme.onSurface;

    Widget pad(Widget w, {double top = 0}) =>
        Padding(padding: EdgeInsets.fromLTRB(isImgVid ? 9 : 0, top, isImgVid ? 9 : 0, 0), child: w);

    final parts = <Widget>[];

    if (m['forwarded_from'] != null) {
      parts.add(Padding(
        padding: isImgVid ? const EdgeInsets.fromLTRB(9, 6, 9, 4) : const EdgeInsets.only(bottom: 4),
        child: Text(
          'Forwarded from ${m['forwarded_from']}',
          style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: _kAccent, fontWeight: FontWeight.w600),
        ),
      ));
    }

    final pill = overlayMeta ? _metaRow(m, theme, onMedia: true) : null;
    if (url != null) {
      switch (type) {
        case 'image':
          parts.add(_withOverlay(_imageBubble(m, url), pill));
          break;
        case 'video':
          parts.add(_withOverlay(
            ClipRRect(borderRadius: BorderRadius.circular(15), child: _VideoBubble(key: ValueKey('vid_${m['id']}'), url: url)),
            pill,
          ));
          break;
        case 'audio':
          parts.add(_buildAudioBubble(m, theme));
          break;
        case 'file':
          parts.add(_buildFileBubble(m, theme));
          break;
        case 'sticker':
          parts.add(_withOverlay(
            CachedNetworkImage(
              imageUrl: url,
              width: 150,
              height: 150,
              fit: BoxFit.contain,
              placeholder: (_, __) => const SizedBox(width: 150, height: 150),
              errorWidget: (_, __, ___) => const SizedBox(width: 150, height: 150, child: Icon(Icons.broken_image, color: Colors.grey)),
            ),
            pill,
          ));
          break;
        case 'gif':
          parts.add(_withOverlay(
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: CachedNetworkImage(
                imageUrl: url,
                width: 220,
                fit: BoxFit.cover,
                placeholder: (_, __) => const SizedBox(width: 220, height: 150),
                errorWidget: (_, __, ___) => const SizedBox(width: 220, height: 120, child: Icon(Icons.broken_image, color: Colors.grey)),
              ),
            ),
            pill,
          ));
          break;
      }
    }

    if (text.isNotEmpty) {
      final style = TextStyle(color: onSurface, fontSize: 16, height: 1.3);
      final Widget body = inlineMeta
          ? Stack(children: [
              _RichMessageText(
                text: text,
                style: style,
                mentionNames: const [],
                mentionColor: _kAccent,
                linkColor: _kAccent,
                trailingWidth: _metaReserve(m),
              ),
              Positioned(right: 0, bottom: 0, child: _metaRow(m, theme)),
            ])
          : _RichMessageText(text: text, style: style, mentionNames: const [], mentionColor: _kAccent, linkColor: _kAccent);
      parts.add(pad(body, top: parts.isEmpty ? 0 : 6));
      if (link != null) parts.add(pad(_LinkPreviewCard(url: link), top: 6));
    }

    if (hasReactions && !frameless) parts.add(pad(_reactionsRow(m), top: 0));
    if (needFooter && !frameless) parts.add(pad(Align(alignment: Alignment.centerRight, child: _metaRow(m, theme)), top: 4));
    if (showComments && !frameless) parts.add(pad(_commentsChip(m, solid: false, isDark: isDark), top: 7));
    if (isImgVid && parts.length > 1) parts.add(const SizedBox(height: 5));

    final inner = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: parts);

    final maxW = MediaQuery.of(context).size.width * 0.82;
    final radius = const BorderRadius.only(
      topLeft: Radius.circular(18),
      topRight: Radius.circular(18),
      bottomRight: Radius.circular(18),
      bottomLeft: Radius.circular(5),
    );

    Widget card;
    if (frameless) {
      // Stickers / GIFs: no bubble, no background. Reactions + comments float beneath.
      card = AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        constraints: BoxConstraints(maxWidth: maxW),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            inner,
            if (hasReactions) _reactionsRow(m),
            if (showComments) Padding(padding: const EdgeInsets.only(top: 4), child: _commentsChip(m, solid: true, isDark: isDark)),
          ],
        ),
      );
    } else {
      card = AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        constraints: BoxConstraints(maxWidth: maxW),
        padding: isImgVid ? const EdgeInsets.all(3) : const EdgeInsets.fromLTRB(12, 7, 12, 6),
        decoration: BoxDecoration(
          color: color,
          borderRadius: radius,
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.07), blurRadius: 3, offset: const Offset(0, 1))],
        ),
        child: innerW != null ? SizedBox(width: innerW, child: inner) : inner,
      );
    }

    final row = Row(
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_multiSelectMode)
          Padding(
            padding: const EdgeInsets.only(right: 6, left: 2),
            child: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked, color: selected ? _kAccent : Colors.grey, size: 22),
          ),
        Flexible(
          child: GestureDetector(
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
        ),
      ],
    );

    return Padding(padding: const EdgeInsets.only(bottom: 6), child: row);
  }

  Widget _reactionsRow(Map<String, dynamic> m) {
    final r = m['reactions'];
    if (r is! Map) return const SizedBox.shrink();
    final me = _me;
    final chips = <Widget>[];
    r.forEach((k, v) {
      if (v is List && v.isNotEmpty) {
        final mine = v.contains(me);
        chips.add(GestureDetector(
          onTap: () => _toggleReaction(m, k.toString()),
          onLongPress: () => _showWhoReacted(m),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: mine ? _kAccent.withOpacity(0.25) : Colors.black.withOpacity(0.07),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: mine ? _kAccent : Colors.transparent),
            ),
            child: Text('$k ${v.length}', style: const TextStyle(fontSize: 13)),
          ),
        ));
      }
    });
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(spacing: 4, runSpacing: 4, children: chips),
    );
  }

  Widget _imageBubble(Map<String, dynamic> m, String url) {
    return GestureDetector(
      onTap: () => _openMedia(m),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
          child: CachedNetworkImage(
            imageUrl: url,
            width: 270,
            fit: BoxFit.cover,
            placeholder: (_, __) => Container(
              width: 270,
              height: 180,
              color: Colors.black12,
              alignment: Alignment.center,
              child: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            errorWidget: (_, __, ___) => Container(
              width: 270,
              height: 120,
              color: Colors.black12,
              alignment: Alignment.center,
              child: const Icon(Icons.broken_image, color: Colors.grey),
            ),
          ),
        ),
      ),
    );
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
    final wf = (m['waveform'] is List)
        ? (m['waveform'] as List).map((e) => (e is num ? e.toDouble() : 0.0) / 31.0).toList()
        : null;
    final total = Duration(seconds: (m['duration'] as num?)?.toInt() ?? 0);
    final loaded = _loadedAudioId == id;
    final inactive = theme.colorScheme.onSurface.withOpacity(0.25);

    Widget body(bool playing, Duration pos, Duration dur) {
      final d = dur > Duration.zero ? dur : total;
      final prog = d.inMilliseconds > 0 ? _c01(pos.inMilliseconds / d.inMilliseconds) : 0.0;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () => _togglePlay(m),
            child: Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(color: _kAccent, shape: BoxShape.circle),
              child: Icon(playing ? Icons.pause : Icons.play_arrow, color: Colors.white),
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
  Widget _menuTile(IconData icon, String label, VoidCallback onTap, {Color? color}) {
    return ListTile(
      dense: true,
      leading: Icon(icon, color: color),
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
    final hasDownload = m['media_url'] != null && (type == 'image' || type == 'video' || type == 'file' || type == 'audio');
    final canReact = _reactionsEnabled && _isMember;
    final isStickerLike = (type == 'sticker' || type == 'gif') && m['media_url'] != null;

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
                          for (final e in _kQuickReactions)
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
                  if (type == 'text' && text.isNotEmpty)
                    _menuTile(Icons.copy, 'Copy', () {
                      close();
                      Clipboard.setData(ClipboardData(text: text));
                      _showSnack('Copied');
                    }),
                  _menuTile(Icons.forward, 'Forward', () {
                    close();
                    _forwardMessages([m]);
                  }),
                  if (_isAdmin && isStickerLike)
                    _menuTile(Icons.sticky_note_2_outlined, 'Add to my stickers', () {
                      close();
                      _saveSticker(m['media_url'].toString());
                    }),
                  if (_isAdmin)
                    _menuTile(pinned ? Icons.push_pin_outlined : Icons.push_pin, pinned ? 'Unpin' : 'Pin', () {
                      close();
                      pinned ? _unpin(id) : _pinPost(m);
                    }),
                  if (_isAdmin && type == 'text')
                    _menuTile(Icons.edit, 'Edit', () {
                      close();
                      _startEdit(m);
                    }),
                  if (hasDownload)
                    _menuTile(Icons.download, 'Download', () {
                      close();
                      _openMedia(m);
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
                  if (_isAdmin)
                    _menuTile(Icons.delete, 'Delete', () async {
                      close();
                      if (await _confirm('Delete post?', 'This removes it for all subscribers.')) _deletePost(id);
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
      builder: (ctx) => ValueListenableBuilder<int>(
        valueListenable: _infoTick,
        builder: (ctx, _, __) => SafeArea(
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
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // MORE MENU / SEARCH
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
                    _showChannelInfo();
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
                    _menuTile(Icons.edit_outlined, 'Edit channel', () {
                      close();
                      _showEditChannel();
                    }),
                  if (_isAdmin)
                    _menuTile(Icons.image_outlined, 'Wallpaper for all subscribers', () {
                      close();
                      _showWallpaperSheet(everyone: true);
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
                  trailing: _isAdmin
                      ? IconButton(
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

  // ═══════════════════════════════════════════════════════════════════════
  // WALLPAPER (custom gallery, per-user OR for every subscriber)
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _applyWallpaper(String? value, {required bool everyone}) async {
    final me = _me;
    if (me == null) return;
    try {
      if (everyone && _isAdmin) {
        await _chatRef.update({
          'wallpaper_url': value ?? FieldValue.delete(),
          'wallpaper_updated_at': FieldValue.serverTimestamp(),
        });
        // The admin should see the channel wallpaper too, so drop a personal override.
        if (_personalWallpaper != null) {
          setState(() => _personalWallpaper = null);
          await FirebaseFirestore.instance.collection('user_settings').doc(me).set({
            'chat_wallpapers': {widget.channelId: FieldValue.delete()},
          }, SetOptions(merge: true));
        }
        _showSnack(value == null ? 'Channel wallpaper removed' : 'Wallpaper updated for all subscribers');
      } else {
        final now = DateTime.now().millisecondsSinceEpoch;
        setState(() {
          _personalWallpaper = value;
          _personalWallpaperMs = now;
        });
        await FirebaseFirestore.instance.collection('user_settings').doc(me).set({
          'chat_wallpapers': {widget.channelId: value ?? FieldValue.delete()},
          'chat_wallpaper_times': {widget.channelId: now},
        }, SetOptions(merge: true));
      }
    } catch (e) {
      _showSnack('Could not save wallpaper: $e');
    }
  }

  Future<void> _pickWallpaperFromGallery({required bool everyone}) async {
    final asset = await _pickAsset('Choose wallpaper');
    if (asset == null || !mounted) return;
    _showSnack('Uploading wallpaper...');
    final file = await _assetToJpeg(asset, w: 1440, h: 2560);
    if (file == null) {
      _showSnack('Could not read that image');
      return;
    }
    final url = await CloudinaryService.uploadImage(file, everyone ? 'luma/channel_walls' : 'luma/wallpapers');
    if (url == null) {
      _showSnack('Upload failed');
      return;
    }
    if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
    await _applyWallpaper(url, everyone: everyone);
  }

  Widget _wallpaperSwatch(String value, String? current, VoidCallback onTap) {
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
    final selected = current == value;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: deco.copyWith(border: Border.all(color: selected ? _kAccent : Colors.black12, width: selected ? 3 : 1)),
        child: selected ? const Center(child: Icon(Icons.check, color: Colors.white)) : null,
      ),
    );
  }

  void _showWallpaperSheet({bool everyone = false}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    var forAll = everyone && _isAdmin;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final current = forAll ? _channelWallpaper : _wallpaper;
          return SafeArea(
            child: Container(
              margin: const EdgeInsets.all(10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: isDark ? const Color(0xFF17212B) : Colors.white, borderRadius: BorderRadius.circular(20)),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Wallpaper', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    if (_isAdmin) ...[
                      const SizedBox(height: 10),
                      Row(children: [
                        ChoiceChip(
                          label: const Text('Only for me'),
                          selected: !forAll,
                          onSelected: (_) => setSheet(() => forAll = false),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('All subscribers'),
                          selected: forAll,
                          onSelected: (_) => setSheet(() => forAll = true),
                        ),
                      ]),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 150,
                      child: GridView.count(
                        crossAxisCount: 6,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        physics: const NeverScrollableScrollPhysics(),
                        children: _kWallpaperPresets
                            .map((v) => _wallpaperSwatch(v, current, () {
                                  Navigator.pop(ctx);
                                  _applyWallpaper(v, everyone: forAll);
                                }))
                            .toList(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.photo_library_outlined),
                      title: Text(forAll ? 'Choose from gallery (for everyone)' : 'Choose from gallery'),
                      onTap: () {
                        Navigator.pop(ctx);
                        _pickWallpaperFromGallery(everyone: forAll);
                      },
                    ),
                    if (!forAll && _personalWallpaper != null)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.hide_image_outlined, color: Colors.red),
                        title: Text(_channelWallpaper != null ? 'Use channel wallpaper' : 'Remove wallpaper', style: const TextStyle(color: Colors.red)),
                        onTap: () {
                          Navigator.pop(ctx);
                          _applyWallpaper(null, everyone: false);
                        },
                      ),
                    if (forAll && _channelWallpaper != null)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.hide_image_outlined, color: Colors.red),
                        title: const Text('Remove channel wallpaper', style: TextStyle(color: Colors.red)),
                        onTap: () {
                          Navigator.pop(ctx);
                          _applyWallpaper(null, everyone: true);
                        },
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // CHANNEL INFO (Telegram-style sheet)
  // ═══════════════════════════════════════════════════════════════════════
  void _showChannelInfo() {
    final ids = (_channel?['participants'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
    _fetchUsers(ids.take(60));
    var tab = 0;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.92,
        minChildSize: 0.5,
        maxChildSize: 0.97,
        expand: false,
        builder: (ctx, scroll) => ValueListenableBuilder<int>(
          valueListenable: _infoTick,
          builder: (ctx, _, __) => StatefulBuilder(
            builder: (ctx, setSheet) => _channelInfoBody(ctx, scroll, tab, (t) => setSheet(() => tab = t)),
          ),
        ),
      ),
    );
  }

  Widget _infoCard(bool isDark, List<Widget> children, {EdgeInsets? padding}) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: padding ?? const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2C34) : Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  Widget _infoAction(IconData icon, String label, VoidCallback onTap, bool isDark, {Color? color}) {
    final c = color ?? _kAccent;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1F2C34) : Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: c, size: 24),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 12, color: c, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }

  Widget _statBox(String value, String label, bool isDark) {
    return Expanded(
      child: Column(children: [
        Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _kAccent)),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(fontSize: 11.5, color: Colors.grey[500])),
      ]),
    );
  }

  Widget _personRow(String uid, String role) {
    final avatar = _avatarOfUser(uid);
    final name = uid == _me ? 'You' : _nameOfUser(uid);
    return ListTile(
      dense: true,
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: _colorForUid(uid).withOpacity(0.25),
        backgroundImage: avatar != null ? CachedNetworkImageProvider(avatar) : null,
        child: avatar == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?', style: TextStyle(color: _colorForUid(uid), fontWeight: FontWeight.bold)) : null,
      ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
      trailing: role == 'subscriber'
          ? null
          : Text(role == 'owner' ? 'Owner' : 'Admin', style: const TextStyle(color: _kAccent, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }

  Widget _channelInfoBody(BuildContext ctx, ScrollController scroll, int tab, ValueChanged<int> setTab) {
    final theme = Theme.of(ctx);
    final isDark = theme.brightness == Brightness.dark;
    final avatar = _avatar;
    final verified = _channel?['is_verified'] == true;
    final desc = _description;
    final data = _channel?['participants_data'];
    final participants = (_channel?['participants'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
    String roleOf(String uid) => (data is Map && data[uid] is Map ? (data[uid]['role'] ?? 'subscriber') : 'subscriber').toString();
    final admins = participants.where((u) => roleOf(u) == 'owner' || roleOf(u) == 'admin').toList()
      ..sort((a, b) => roleOf(a) == 'owner' ? -1 : (roleOf(b) == 'owner' ? 1 : 0));
    final subs = participants.where((u) => roleOf(u) == 'subscriber').toList();

    final msgs = _visible.where((m) => m['type'] != 'system').toList();
    final media = msgs.where((m) => (m['type'] == 'image' || m['type'] == 'video') && m['media_url'] != null).toList();
    final files = msgs.where((m) => m['type'] == 'file' || (m['type'] == 'audio' && m['file_name'] != null)).toList();
    final links = msgs.where((m) => m['type'] == 'text' && _firstUrl((m['text'] ?? '').toString()) != null).toList();
    final voices = msgs.where((m) => m['type'] == 'audio' && m['file_name'] == null).toList();
    final totalViews = msgs.fold<int>(0, (a, m) => a + ((m['views'] as num?)?.toInt() ?? 0));

    void jump(Map<String, dynamic> m) {
      Navigator.pop(ctx);
      _jumpToMessage(m['id'].toString());
    }

    Widget sharedContent() {
      if (tab == 0) {
        if (media.isEmpty) return Padding(padding: const EdgeInsets.all(24), child: Center(child: Text('No media yet', style: TextStyle(color: Colors.grey[500]))));
        final shown = media.take(30).toList();
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(2),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 2, mainAxisSpacing: 2),
          itemCount: shown.length,
          itemBuilder: (_, i) {
            final m = shown[i];
            return GestureDetector(
              onTap: () => jump(m),
              child: m['type'] == 'video'
                  ? Container(color: Colors.black87, child: const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 32)))
                  : CachedNetworkImage(imageUrl: m['media_url'].toString(), fit: BoxFit.cover, errorWidget: (_, __, ___) => Container(color: Colors.black12)),
            );
          },
        );
      }
      final list = tab == 1 ? files : (tab == 2 ? links : voices);
      if (list.isEmpty) {
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Center(child: Text(tab == 1 ? 'No files yet' : (tab == 2 ? 'No links yet' : 'No voice messages yet'), style: TextStyle(color: Colors.grey[500]))),
        );
      }
      return Column(
        children: list.take(30).map((m) {
          if (tab == 1) {
            return ListTile(
              dense: true,
              leading: const CircleAvatar(backgroundColor: _kAccent, child: Icon(Icons.insert_drive_file, color: Colors.white, size: 20)),
              title: Text((m['file_name'] ?? 'File').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(DateFormat('d MMM y').format(_msgTime(m))),
              onTap: () => jump(m),
            );
          }
          if (tab == 2) {
            return ListTile(
              dense: true,
              leading: const CircleAvatar(backgroundColor: _kAccent, child: Icon(Icons.link, color: Colors.white, size: 20)),
              title: Text(_firstUrl((m['text'] ?? '').toString()) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _kAccent)),
              subtitle: Text(DateFormat('d MMM y').format(_msgTime(m))),
              onTap: () => jump(m),
            );
          }
          return ListTile(
            dense: true,
            leading: const CircleAvatar(backgroundColor: _kAccent, child: Icon(Icons.mic, color: Colors.white, size: 20)),
            title: Text('Voice message  ${_fmtDur((m['duration'] as num?)?.toInt() ?? 0)}'),
            subtitle: Text(DateFormat('d MMM y').format(_msgTime(m))),
            onTap: () => jump(m),
          );
        }).toList(),
      );
    }

    Widget tabChip(String label, int count, int i) {
      final sel = tab == i;
      return GestureDetector(
        onTap: () => setTab(i),
        child: Container(
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: sel ? _kAccent : _kAccent.withOpacity(0.10),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text('$label $count', style: TextStyle(color: sel ? Colors.white : _kAccent, fontWeight: FontWeight.w600, fontSize: 13)),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0E1621) : const Color(0xFFF1F3F5),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: ListView(
          controller: scroll,
          padding: const EdgeInsets.only(bottom: 30),
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 14),
                height: 4,
                width: 40,
                decoration: BoxDecoration(color: Colors.grey[400], borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Center(
              child: CircleAvatar(
                radius: 48,
                backgroundColor: _kAccent.withOpacity(0.15),
                backgroundImage: avatar != null ? CachedNetworkImageProvider(avatar) : null,
                child: avatar == null ? const Icon(Icons.campaign, color: _kAccent, size: 44) : null,
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(
                  child: Text(_name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                ),
                if (verified) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.verified, color: _kAccent, size: 20)),
              ]),
            ),
            const SizedBox(height: 4),
            Center(child: Text('channel · $_subscriberCount subscriber${_subscriberCount == 1 ? '' : 's'}', style: TextStyle(color: Colors.grey[500], fontSize: 13.5))),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                if (_isMember)
                  _infoAction(_isMuted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, _isMuted ? 'Unmute' : 'Mute', _toggleMute, isDark)
                else
                  _infoAction(Icons.add, 'Join', _joinChannel, isDark),
                _infoAction(Icons.search, 'Search', () {
                  Navigator.pop(ctx);
                  _openSearch();
                }, isDark),
                _infoAction(Icons.share_outlined, 'Share', () {
                  Clipboard.setData(ClipboardData(text: _channelLink));
                  _showSnack('Channel link copied');
                }, isDark),
                if (_isMember && !_isOwner)
                  _infoAction(Icons.exit_to_app, 'Leave', () {
                    Navigator.pop(ctx);
                    _leaveChannel();
                  }, isDark, color: Colors.red)
                else
                  _infoAction(Icons.wallpaper, 'Wallpaper', () {
                    Navigator.pop(ctx);
                    _showWallpaperSheet();
                  }, isDark),
              ]),
            ),
            const SizedBox(height: 6),
            _infoCard(isDark, [
              if (desc.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(desc, style: const TextStyle(fontSize: 15, height: 1.3)),
                    const SizedBox(height: 2),
                    const Text('Description', style: TextStyle(color: _kAccent, fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ]),
                ),
              InkWell(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: _channelLink));
                  _showSnack('Channel link copied');
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_channelLink, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, color: _kAccent)),
                        const SizedBox(height: 2),
                        const Text('Link', style: TextStyle(color: _kAccent, fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ]),
                    ),
                    Icon(Icons.copy, size: 18, color: Colors.grey[500]),
                  ]),
                ),
              ),
              if (_isMember)
                SwitchListTile(
                  dense: true,
                  value: !_isMuted,
                  activeColor: _kAccent,
                  title: const Text('Notifications'),
                  secondary: const Icon(Icons.notifications_none),
                  onChanged: (_) => _toggleMute(),
                ),
            ]),
            if (_isAdmin)
              _infoCard(isDark, [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(children: [
                    _statBox('$_subscriberCount', 'Subscribers', isDark),
                    _statBox('${msgs.length}', 'Posts loaded', isDark),
                    _statBox(_formatViews(totalViews), 'Views', isDark),
                  ]),
                ),
                const Divider(height: 1),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.edit_outlined, color: _kAccent),
                  title: const Text('Edit channel'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showEditChannel();
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.image_outlined, color: _kAccent),
                  title: const Text('Wallpaper for all subscribers'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showWallpaperSheet(everyone: true);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.schedule, color: _kAccent),
                  title: Text('Scheduled posts${_scheduled.isEmpty ? '' : ' (${_scheduled.length})'}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showScheduledList();
                  },
                ),
              ]),
            _infoCard(isDark, [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    tabChip('Media', media.length, 0),
                    tabChip('Files', files.length, 1),
                    tabChip('Links', links.length, 2),
                    tabChip('Voice', voices.length, 3),
                  ]),
                ),
              ),
              sharedContent(),
            ]),
            if (admins.isNotEmpty)
              _infoCard(isDark, [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 2),
                  child: Text('Administrators', style: TextStyle(color: _kAccent, fontSize: 13, fontWeight: FontWeight.w700)),
                ),
                for (final u in admins) _personRow(u, roleOf(u)),
              ]),
            if (_isAdmin && subs.isNotEmpty)
              _infoCard(isDark, [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                  child: Text('Subscribers (${subs.length})', style: const TextStyle(color: _kAccent, fontSize: 13, fontWeight: FontWeight.w700)),
                ),
                for (final u in subs.take(50)) _personRow(u, 'subscriber'),
                if (subs.length > 50)
                  Padding(padding: const EdgeInsets.all(12), child: Text('+ ${subs.length - 50} more', style: TextStyle(color: Colors.grey[500]))),
              ]),
            if (_isMember && !_isOwner)
              _infoCard(isDark, [
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.exit_to_app, color: Colors.red),
                  title: const Text('Leave channel', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _leaveChannel();
                  },
                ),
              ]),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // EDIT CHANNEL
  // ═══════════════════════════════════════════════════════════════════════
  void _showEditChannel() {
    if (!_isAdmin) return;
    final nameC = TextEditingController(text: _name);
    final descC = TextEditingController(text: _description);
    var sig = _signaturesEnabled;
    var com = _commentsEnabled;
    var rea = _reactionsEnabled;
    String? newAvatar;
    var busy = false;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final avatar = newAvatar ?? _avatar;
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.9),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF17212B) : Colors.white,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(child: Container(height: 4, width: 40, decoration: BoxDecoration(color: Colors.grey[400], borderRadius: BorderRadius.circular(2)))),
                      const SizedBox(height: 14),
                      const Text('Edit channel', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 16),
                      Center(
                        child: GestureDetector(
                          onTap: busy
                              ? null
                              : () async {
                                  final a = await _pickAsset('Channel photo');
                                  if (a == null || !ctx.mounted) return;
                                  setSheet(() => busy = true);
                                  final f = await _assetToJpeg(a, w: 800, h: 800);
                                  final url = f == null ? null : await CloudinaryService.uploadImage(f, 'luma/channel_avatars');
                                  if (!ctx.mounted) return;
                                  setSheet(() {
                                    busy = false;
                                    if (url != null) newAvatar = url;
                                  });
                                  if (url == null) _showSnack('Upload failed');
                                },
                          child: Stack(children: [
                            CircleAvatar(
                              radius: 44,
                              backgroundColor: _kAccent.withOpacity(0.15),
                              backgroundImage: avatar != null ? CachedNetworkImageProvider(avatar) : null,
                              child: avatar == null ? const Icon(Icons.campaign, color: _kAccent, size: 40) : null,
                            ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: const BoxDecoration(color: _kAccent, shape: BoxShape.circle),
                                child: busy
                                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                    : const Icon(Icons.camera_alt, color: Colors.white, size: 14),
                              ),
                            ),
                          ]),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: nameC,
                        maxLength: 64,
                        decoration: const InputDecoration(labelText: 'Channel name', border: OutlineInputBorder()),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: descC,
                        maxLength: 255,
                        minLines: 2,
                        maxLines: 5,
                        decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder()),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: sig,
                        activeColor: _kAccent,
                        title: const Text('Sign messages'),
                        subtitle: const Text('Show the admin name on each post'),
                        onChanged: (v) => setSheet(() => sig = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: com,
                        activeColor: _kAccent,
                        title: const Text('Comments'),
                        subtitle: const Text('Let subscribers comment under posts'),
                        onChanged: (v) => setSheet(() => com = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: rea,
                        activeColor: _kAccent,
                        title: const Text('Reactions'),
                        subtitle: const Text('Let subscribers react to posts'),
                        onChanged: (v) => setSheet(() => rea = v),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: _kAccent, foregroundColor: Colors.white, shape: const StadiumBorder()),
                          onPressed: busy
                              ? null
                              : () async {
                                  final n = nameC.text.trim();
                                  if (n.isEmpty) {
                                    _showSnack('Channel name cannot be empty');
                                    return;
                                  }
                                  try {
                                    await _chatRef.update({
                                      'name': n,
                                      'description': descC.text.trim(),
                                      if (newAvatar != null) 'avatar_url': newAvatar,
                                      'settings.signatures_enabled': sig,
                                      'settings.comments_enabled': com,
                                      'settings.reactions_enabled': rea,
                                    });
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    _showSnack('Channel updated');
                                  } catch (e) {
                                    _showSnack('Could not save: $e');
                                  }
                                },
                          child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      Future.delayed(const Duration(milliseconds: 600), () {
        nameC.dispose();
        descC.dispose();
      });
    });
  }
