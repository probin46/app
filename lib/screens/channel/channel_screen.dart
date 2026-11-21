// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera/camera.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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

import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../services/api_config.dart';
import '../../services/cloudinary_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
// CONFIG
// ═══════════════════════════════════════════════════════════════════════════
/// The GIPHY key is no longer hardcoded. Build with:
///   flutter run --dart-define=GIPHY_API_KEY=your_new_key
/// (rotate the old key that was committed in the source).
const String _kGiphyApiKey = String.fromEnvironment('GIPHY_API_KEY');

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
      .replaceAll('\n', ' ');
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
  final _messageController = TextEditingController();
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
  String? _editingId;
  bool _multiSelectMode = false;
  final Set<String> _selectedIds = {};
  String? _highlightId;
  final Map<String, GlobalKey> _msgKeys = {};
  final Map<String, Map<String, dynamic>> _userCache = {};
  final Map<String, int> _mediaRetry = {};

  // Voice recording
  bool _isRecording = false;
  bool _recStarting = false;
  bool _recFinishEarly = false;
  bool _recCancel = false;
  int _recSeconds = 0;
  DateTime? _recStart;
  bool _ampSupported = true;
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
        final w = _channel?['wallpaper_url'];
        if (_wallpaper == null && w is String && w.isNotEmpty) _wallpaper = w;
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
      _ampSupported = true;
      _recStart = DateTime.now();
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _recSeconds = 0;
        _recCancel = false;
      });
      _ampTimer?.cancel();
      _ampTimer = Timer.periodic(const Duration(milliseconds: 90), (_) async {
        if (!_isRecording) return;
        final a = await _audioRecorder.amplitude();
        if (a == null) {
          _ampSupported = false;
          _ampTimer?.cancel();
          return;
        }
        _ampSamples.add(math.sqrt(_c01(a / 32767.0)));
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
    if (!_ampSupported || _ampSamples.length < 8) return null;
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
    final res = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _MediaViewerScreen(
          items: items,
          initialIndex: index.clamp(0, items.length - 1),
          caption: (m['text'] ?? '').toString(),
        ),
      ),
    );
    if (!mounted || res == null) return;
    if (res == 'forward') {
      _forwardMessages([m]);
    } else if (res == 'jump') {
      _jumpToMessage(m['id']?.toString());
    }
  }

  Future<void> _saveFromPost(Map<String, dynamic> m) async {
    final items = _mediaItemsOf(m);
    if (items.isEmpty) return;
    _showSnack('Saving…');
    final err = await _saveMediaToGallery(items.first.url, items.first.isVideo);
    _showSnack(err ?? 'Saved to gallery');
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
      'latitude', 'longitude', 'accuracy', 'album_items',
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

  void _openChannelInfo() {
    Navigator.pushNamed(context, '/channel_info', arguments: {'channelId': widget.channelId});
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
            if (_isAdmin)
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
    final m = list[i];
    final id = m['id'].toString();
    final older = i + 1 < list.length ? list[i + 1] : null;
    final t = _msgTime(m);
    final showDate = older == null || !_sameDay(t, _msgTime(older));
    final showDivider = id == _dividerAnchorId;
    return KeyedSubtree(
      key: _keyFor(id),
      child: _ViewTracker(
        enabled: _shouldTrackView(m),
        onViewed: () => _countView(m),
        child: Column(
          children: [
            if (showDate) _dateChip(t, theme, isDark),
            if (showDivider) _unreadDivider(),
            m['type'] == 'system' ? _systemRow(m, theme, isDark) : _buildPost(m, theme, isDark),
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
              child: Text(
                'Forwarded from ${m['forwarded_from']}',
                style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: _kAccent, fontWeight: FontWeight.w600),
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
        if (!_multiSelectMode && !pending) Padding(padding: const EdgeInsets.only(left: 6), child: _forwardChip(m, isDark)),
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
            child: Icon(Icons.forward, size: 19, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.65)),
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

  Widget _albumBlock(Map<String, dynamic> m) {
    final items = _mediaItemsOf(m);
    final n = items.length;
    const gap = 2.0;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      if (n == 1) return SizedBox(width: w, height: w * 0.75, child: _mediaTile(m, items, 0));
      if (n == 2) {
        return SizedBox(
          width: w,
          height: w / 2,
          child: Row(children: [
            Expanded(child: _mediaTile(m, items, 0)),
            const SizedBox(width: gap),
            Expanded(child: _mediaTile(m, items, 1)),
          ]),
        );
      }
      if (n == 3) {
        return SizedBox(
          width: w,
          height: w * 0.9,
          child: Column(children: [
            Expanded(flex: 3, child: SizedBox(width: w, child: _mediaTile(m, items, 0))),
            const SizedBox(height: gap),
            Expanded(
              flex: 2,
              child: Row(children: [
                Expanded(child: _mediaTile(m, items, 1)),
                const SizedBox(width: gap),
                Expanded(child: _mediaTile(m, items, 2)),
              ]),
            ),
          ]),
        );
      }
      final rows = (n / 2).ceil();
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var r = 0; r < rows; r++)
            Padding(
              padding: EdgeInsets.only(top: r == 0 ? 0 : gap),
              child: SizedBox(
                width: w,
                height: w * 0.5,
                child: Row(children: [
                  Expanded(child: _mediaTile(m, items, 2 * r)),
                  const SizedBox(width: gap),
                  Expanded(child: 2 * r + 1 < n ? _mediaTile(m, items, 2 * r + 1) : const SizedBox.shrink()),
                ]),
              ),
            ),
        ],
      );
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
      case 'audio':
        if (url != null) out.add(_buildAudioBubble(m, theme));
        break;
      case 'sticker':
        if (url != null) {
          out.add(Center(
            child: CachedNetworkImage(
              key: ValueKey('$url#${_mediaRetry[url] ?? 0}'),
              imageUrl: url,
              width: 160,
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
    if (text.isNotEmpty) {
      out.add(Padding(
        padding: EdgeInsets.only(top: out.isEmpty ? 0 : 6),
        child: _CollapsibleText(
          text: text,
          style: TextStyle(color: theme.colorScheme.onSurface, fontSize: 15.5, height: 1.3),
          accent: _kAccent,
        ),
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
                  if (text.isNotEmpty && type != 'system')
                    _menuTile(Icons.copy, 'Copy text', () {
                      close();
                      Clipboard.setData(ClipboardData(text: text));
                      _showSnack('Copied');
                    }),
                  _menuTile(Icons.forward, 'Forward', () {
                    close();
                    _forwardMessages([m]);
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
                  if (_isAdmin)
                    _menuTile(Icons.delete, 'Delete', () async {
                      close();
                      if (await _confirm('Delete post?', 'This removes it and its comments for all subscribers.')) _deletePost(id);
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
                      Navigator.pushNamed(context, '/edit_channel', arguments: {'channelId': widget.channelId});
                    }),
                  if (_isAdmin && _subscriberCount >= 500)
                    _menuTile(Icons.bar_chart, 'Statistics', () {
                      close();
                      Navigator.pushNamed(context, '/channel_stats', arguments: {'channelId': widget.channelId});
                    }),
                  if (_isAdmin && _isMePremium)
                    _menuTile(Icons.image_outlined, 'Set wallpaper for everyone', () {
                      close();
                      _setChannelWallpaper();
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

  Future<void> _pickWallpaperFromGallery() async {
    final x = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (x == null) return;
    _showSnack('Uploading wallpaper...');
    final url = await CloudinaryService.uploadImage(File(x.path), 'luma/wallpapers');
    if (url == null) {
      _showSnack('Upload failed');
      return;
    }
    if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
    await _setWallpaper(url);
  }

  Future<void> _setChannelWallpaper() async {
    final x = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (x == null) return;
    _showSnack('Uploading wallpaper...');
    final url = await CloudinaryService.uploadImage(File(x.path), 'luma/channel_walls');
    if (url == null) {
      _showSnack('Upload failed');
      return;
    }
    try {
      await _chatRef.update({'wallpaper_url': url});
      _showSnack('Wallpaper updated for everyone');
    } catch (e) {
      _showSnack('Could not update: $e');
    }
  }

  Widget _wallpaperSwatch(String value) {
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
    final selected = _wallpaper == value;
    return GestureDetector(
      onTap: () {
        Navigator.pop(context);
        _setWallpaper(value);
      },
      child: Container(
        decoration: deco.copyWith(border: Border.all(color: selected ? _kAccent : Colors.black12, width: selected ? 3 : 1)),
        child: selected ? const Center(child: Icon(Icons.check, color: Colors.white)) : null,
      ),
    );
  }

  void _showWallpaperSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
              const Text('Wallpaper (only for you)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              SizedBox(
                height: 150,
                child: GridView.count(
                  crossAxisCount: 6,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  physics: const NeverScrollableScrollPhysics(),
                  children: _kWallpaperPresets.map(_wallpaperSwatch).toList(),
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                dense: true,
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickWallpaperFromGallery();
                },
              ),
              if (_wallpaper != null)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.hide_image_outlined, color: Colors.red),
                  title: const Text('Remove wallpaper', style: TextStyle(color: Colors.red)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _setWallpaper(null);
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
    } else if (_isAdmin) {
      main = _buildComposer(theme, isDark);
    } else {
      main = _buildSubscriberFooter(theme, isDark);
    }
    final showBars = !_multiSelectMode && _isAdmin;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showBars && _editingId != null) _buildEditBar(theme, isDark),
        if (showBars && _hasSelection) _buildFormatBar(theme, isDark),
        if (showBars && _signaturesEnabled) _buildSignatureBanner(),
        SafeArea(
          top: false,
          bottom: _activePanel == null,
          child: Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 8), child: main),
        ),
        if (_activePanel != null && _isAdmin) _buildPanel(theme, isDark),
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

  Widget _buildFormatBar(ThemeData theme, bool isDark) {
    Widget btn(String label, String tip, VoidCallback onTap, {TextStyle? style}) {
      return Expanded(
        child: Tooltip(
          message: tip,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(child: Text(label, style: style ?? const TextStyle(fontSize: 15))),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: _headerDecoration(isDark, radius: 16),
      child: Row(children: [
        btn('B', 'Bold', () => _wrapSelection('**'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
        btn('I', 'Italic', () => _wrapSelection('__'), style: const TextStyle(fontStyle: FontStyle.italic, fontSize: 16)),
        btn('Mono', 'Monospace', () => _wrapSelection('`'), style: const TextStyle(fontFamily: 'monospace', fontSize: 14)),
        btn('Spoiler', 'Spoiler', () => _wrapSelection('||'), style: const TextStyle(fontSize: 14)),
      ]),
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
    final selected = _visible.where((m) => _selectedIds.contains(m['id'])).toList();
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
          onPressed: selected.isEmpty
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
          icon: const Icon(Icons.forward),
          onPressed: selected.isEmpty ? null : () => _forwardMessages(selected),
        ),
        if (_isAdmin)
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete, color: Colors.red),
            onPressed: selected.isEmpty
                ? null
                : () async {
                    final ok = await _confirm('Delete ${selected.length} post${selected.length == 1 ? '' : 's'}?', 'They will be removed for all subscribers.');
                    if (!ok) return;
                    for (final m in selected) {
                      await _deletePost(m['id'].toString());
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
          final cancel = d.offsetFromOrigin.dx < -90;
          if (cancel != _recCancel) setState(() => _recCancel = cancel);
        },
        onLongPressEnd: (_) => _finishRecording(cancel: _recCancel),
        child: circle,
      ),
    );
  }

  Widget _buildRecordingInner(ThemeData theme) {
    final bars = _ampSamples.length > 40 ? _ampSamples.sublist(_ampSamples.length - 40) : _ampSamples;
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          const SizedBox(width: 14),
          const Icon(Icons.circle, size: 10, color: Colors.red),
          const SizedBox(width: 8),
          Text(_fmtDur(_recSeconds), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          Expanded(
            child: _recCancel
                ? const Text('Release to cancel', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600))
                : (_ampSupported && bars.isNotEmpty
                    ? SizedBox(
                        height: 26,
                        child: CustomPaint(
                          painter: _WavePainter(bars: bars, progress: 1.0, active: Colors.red, inactive: Colors.red),
                          size: Size.infinite,
                        ),
                      )
                    : Text('Recording…', style: TextStyle(color: theme.colorScheme.onSurface.withOpacity(0.6)))),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14, left: 8),
            child: Text('◀ slide to cancel', style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withOpacity(0.45))),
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
    if (_activePanel == 'sticker') {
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
    Widget tab(String label, String key) {
      final selected = _activePanel == key;
      return GestureDetector(
        onTap: () => setState(() => _activePanel = key),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? (isDark ? const Color(0xFF2B394A) : const Color(0xFFE9E9EC)) : Colors.transparent,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Text(label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: selected ? theme.colorScheme.onSurface : theme.colorScheme.onSurface.withOpacity(0.55),
              )),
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
            child: Row(mainAxisSize: MainAxisSize.min, children: [tab('Emoji', 'emoji'), tab('GIFs', 'gif'), tab('Stickers', 'sticker')]),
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
                            icon: const Icon(Icons.send, size: 18),
                            label: Text(_selectedAssets.length > 1 ? 'Post album (${_selectedAssets.length})' : 'Post 1'),
                            onPressed: () {
                              final list = List<AssetEntity>.from(_selectedAssets);
                              _selectedAssets.clear();
                              Navigator.pop(ctx);
                              _sendAssets(list);
                            },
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
            return _AssetThumb(
              key: ValueKey(a.id),
              entity: a,
              selectedIndex: selIndex,
              onTap: () => setModalState(() {
                if (selIndex >= 0) {
                  _selectedAssets.removeAt(selIndex);
                } else {
                  _selectedAssets.add(a);
                }
              }),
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
        _buildListTile(Icons.videocam, Colors.orange, 'Video', 'Pick a video from your gallery', onTap: () async {
          Navigator.pop(context);
          final x = await _picker.pickVideo(source: ImageSource.gallery);
          if (x == null) return;
          final file = File(x.path);
          final size = await file.length();
          final limit = _isMePremium ? (5 * 1024 * 1024 * 1024) : (200 * 1024 * 1024);
          if (size > limit) {
            _showSnack(_isMePremium ? 'Max 5GB' : 'Upgrade to Premium for >200MB');
            return;
          }
          _showSnack('Uploading...');
          final url = await CloudinaryService.uploadVideo(file, 'luma/channels');
          if (url == null) {
            _showSnack('Upload failed');
            return;
          }
          if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
          await _postMessage({'type': 'video', 'media_type': 'video', 'media_url': url});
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not send comment: $e')));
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete: $e')));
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

  const _RichMessageText({
    required this.text,
    required this.style,
    required this.mentionNames,
    required this.mentionColor,
    required this.linkColor,
    this.maxLines,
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
  const _CollapsibleText({required this.text, required this.style, required this.accent});

  @override
  State<_CollapsibleText> createState() => _CollapsibleTextState();
}

class _CollapsibleTextState extends State<_CollapsibleText> {
  static const int _lines = 12;
  bool _expanded = false;

  bool get _long => widget.text.length > 500 || '\n'.allMatches(widget.text).length >= _lines;

  @override
  Widget build(BuildContext context) {
    final long = _long;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _RichMessageText(
          text: widget.text,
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

  _WavePainter({required this.bars, required this.progress, required this.active, required this.inactive});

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
    final w = math.max(1.0, (size.width - gap * (n - 1)) / n);
    for (var i = 0; i < n; i++) {
      final h = math.max(3.0, _c01(b[i]) * size.height);
      final x = i * (w + gap);
      final played = (i + 0.5) / n <= pr;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, (size.height - h) / 2, w, h), Radius.circular(w / 2)),
        Paint()..color = played ? active : inactive,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter o) =>
      o.progress != progress || o.bars != bars || o.active != active || o.inactive != inactive;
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
  const _AssetThumb({super.key, required this.entity, required this.selectedIndex, required this.onTap});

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
          Positioned(
            top: 6,
            right: 6,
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
/// Pops with 'forward' or 'jump' when the user picks those actions.
class _MediaViewerScreen extends StatefulWidget {
  final List<_MediaItem> items;
  final int initialIndex;
  final String caption;
  const _MediaViewerScreen({required this.items, required this.initialIndex, required this.caption});

  @override
  State<_MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<_MediaViewerScreen> {
  late final PageController _pc = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  bool _chrome = true;
  bool _zoomed = false;
  bool _saving = false;

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    final n = widget.items.length;
    final hasCaption = widget.caption.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _pc,
            physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
            itemCount: n,
            onPageChanged: (i) => setState(() {
              _index = i;
              _zoomed = false;
            }),
            itemBuilder: (context, i) {
              final it = widget.items[i];
              if (it.isVideo) {
                return _ViewerVideo(
                  key: ValueKey('v_${it.url}'),
                  url: it.url,
                  active: i == _index,
                  bottomInset: hasCaption ? 90 : 0,
                  onTap: () => setState(() => _chrome = !_chrome),
                );
              }
              return _ZoomableImage(
                key: ValueKey('i_${it.url}'),
                url: it.url,
                onTap: () => setState(() => _chrome = !_chrome),
                onZoomChanged: (z) {
                  if (i == _index && z != _zoomed) setState(() => _zoomed = z);
                },
              );
            },
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_chrome,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _chrome ? 1 : 0,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black87, Colors.transparent]),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Row(
                      children: [
                        IconButton(tooltip: 'Close', icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
                        if (n > 1) Text('${_index + 1} / $n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Save to gallery',
                          icon: _saving
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.download, color: Colors.white),
                          onPressed: _save,
                        ),
                        IconButton(tooltip: 'Forward', icon: const Icon(Icons.forward, color: Colors.white), onPressed: () => Navigator.pop(context, 'forward')),
                        PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, color: Colors.white),
                          onSelected: (v) {
                            if (v == 'open') _openWith();
                            if (v == 'jump') Navigator.pop(context, 'jump');
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'open', child: Text('Open with…')),
                            PopupMenuItem(value: 'jump', child: Text('Go to post')),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (hasCaption)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !_chrome,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: _chrome ? 1 : 0,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(16, 24, 16, 12 + MediaQuery.of(context).padding.bottom),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black87]),
                    ),
                    child: Text(widget.caption, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14.5)),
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
      _zoomed = z;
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
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(24)),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: v.isPlaying ? 'Pause' : 'Play',
                      icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow, color: Colors.white),
                      onPressed: () {
                        if (v.isPlaying) {
                          c.pause();
                        } else {
                          if (total > 0 && v.position >= v.duration) c.seekTo(Duration.zero);
                          c.play();
                        }
                      },
                    ),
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
        _error = 'GIPHY key missing. Build with --dart-define=GIPHY_API_KEY=...';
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
        _error = 'Could not load ${widget.isSticker ? 'stickers' : 'GIFs'}';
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
