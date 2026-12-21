import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/auth_provider.dart' show LumaAuthProvider;
import '../providers/chat_provider.dart';
import '../utils/luma_toast.dart';
import '../widgets/luma_avatar.dart';
import 'chat/group_chat_screen.dart';
import 'chat/chat_screen.dart';
import 'contacts/contacts_screen.dart';
import 'status/status_screen.dart';
import 'settings/settings_screen.dart';
import 'calls/call_screen.dart';

// ⚠️ Where statuses live in Firestore. If the status rings do not show up, change these
// three names to match what CreateStatusScreen writes.
const String _kStatusCollection = 'statuses';
const String _kStatusTimeField = 'created_at';
const Duration _kStatusLife = Duration(hours: 24);

// ─── JSON helpers so chats (with Timestamps) can be saved on the phone ───
dynamic _toJsonSafe(dynamic v) {
  if (v == null || v is num || v is String || v is bool) return v;
  if (v is Timestamp) return {'__ts': v.millisecondsSinceEpoch};
  if (v is DateTime) return {'__ts': v.millisecondsSinceEpoch};
  if (v is Map) return v.map((k, val) => MapEntry(k.toString(), _toJsonSafe(val)));
  if (v is Iterable) return v.map(_toJsonSafe).toList();
  return null; // FieldValue, GeoPoint, etc.
}

dynamic _fromJsonSafe(dynamic v) {
  if (v is Map) {
    if (v.length == 1 && v['__ts'] is num) {
      return Timestamp.fromMillisecondsSinceEpoch((v['__ts'] as num).toInt());
    }
    return v.map((k, val) => MapEntry(k.toString(), _fromJsonSafe(val)));
  }
  if (v is List) return v.map(_fromJsonSafe).toList();
  return v;
}

Map<String, dynamic> _asMap(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

class MainAppScreen extends StatefulWidget {
  const MainAppScreen({super.key});

  @override
  State<MainAppScreen> createState() => _MainAppScreenState();
}

class _MainAppScreenState extends State<MainAppScreen> {
  int _bottomIndex = 0;
  int _folderIndex = 0;
  final Map<String, Map<String, dynamic>> _userCache = {};
  final Set<String> _inFlight = {};
  List<String> _myBlockedUsers = [];

  StreamSubscription? _blockedSub;
  StreamSubscription? _statusSub;
  Timer? _saveDebounce;
  final ValueNotifier<int> _tick = ValueNotifier<int>(0); // refreshes the archived page too
  List<Map<String, dynamic>> _rawChats = []; // straight from Firestore (archive flag, unread counters)
  StreamSubscription? _rawSub;

  // Selection mode (long press on a chat)
  final Set<String> _selectedChats = {};
  bool get _selectionMode => _selectedChats.isNotEmpty;

  // Folder state
  List<Map<String, dynamic>> _folders = [];

  // 🟢 OFFLINE copies (restored from the phone before the internet answers)
  List<Map<String, dynamic>> _cachedChats = [];
  final Map<String, int> _statusTimes = {}; // uid → latest status time (ms)

  // Unread
  final Map<String, int> _channelUnread = {};
  final Map<String, int> _channelUnreadStamp = {};
  final Map<String, int> _channelFailAt = {};
  final Set<String> _channelBusy = {};
  final Map<String, int> _seenAt = {}; // chats opened from here (hide badge instantly)

  // Instant (optimistic) archive / mute so the list reacts even when offline
  final Map<String, bool> _archivedOverride = {};
  final Map<String, bool> _mutedOverride = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (kIsWeb) {
        final joinCode = Uri.base.queryParameters['join']?.trim() ?? '';
        if (RegExp(r'^\d{6}
      final chat = Provider.of<ChatProvider>(context, listen: false);

      await _loadCaches();
      if (!mounted) return;

      if (auth.mockUserId != null) {
        chat.setMockUser(auth.mockUserId!);
      } else {
        chat.loadChats();
      }
      _listenToMyBlockedUsers();
      _listenToStatuses();
      _listenToMyChats();
      _loadFolders();
    });
  }

  @override
  void dispose() {
    _blockedSub?.cancel();
    _statusSub?.cancel();
    _rawSub?.cancel();
    _saveDebounce?.cancel();
    _tick.dispose();
    super.dispose();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // OFFLINE MODE: everything is saved on the phone and restored on start
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _loadCaches() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final rawChats = prefs.getString('cached_chats');
      if (rawChats != null) {
        _cachedChats = (jsonDecode(rawChats) as List).map((e) => _asMap(_fromJsonSafe(e))).toList();
      }

      final rawUsers = prefs.getString('cached_users');
      if (rawUsers != null) {
        (jsonDecode(rawUsers) as Map).forEach((k, v) => _userCache.putIfAbsent(k.toString(), () => _asMap(v)));
      }

      final rawStatus = prefs.getString('cached_status_times');
      if (rawStatus != null) {
        (jsonDecode(rawStatus) as Map).forEach((k, v) {
          if (v is num) _statusTimes[k.toString()] = v.toInt();
        });
      }

      final rawUnread = prefs.getString('cached_channel_unread');
      if (rawUnread != null) {
        (jsonDecode(rawUnread) as Map).forEach((k, v) {
          if (v is num) _channelUnread[k.toString()] = v.toInt();
        });
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void _scheduleSaveChats(List<Map<String, dynamic>> chats) {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 900), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('cached_chats', jsonEncode(chats.map(_toJsonSafe).toList()));
      } catch (_) {}
    });
  }

  Future<void> _saveSmall(String key, Object value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(value));
    } catch (_) {}
  }

  List<Map<String, dynamic>> _allChats() {
    final p = context.read<ChatProvider>();
    final base = p.chats.isNotEmpty ? p.chats : _cachedChats;
    if (_rawChats.isEmpty) return base;
    final rawById = {for (final r in _rawChats) r['id'] as String: r};
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final c in base) {
      final id = c['id'] as String? ?? '';
      seen.add(id);
      final raw = rawById[id];
      out.add(raw == null
          ? c
          : {
              ...c,
              'participants': raw['participants'],
              'participants_data': raw['participants_data'],
              'unread_counts': raw['unread_counts'],
            });
    }
    for (final r in _rawChats) {
      if (!seen.contains(r['id'])) out.add(r);
    }
    return out;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // CUSTOM FOLDERS LOGIC
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _loadFolders() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('custom_folders');
    if (saved != null) {
      setState(() {
        _folders = List<Map<String, dynamic>>.from(jsonDecode(saved));
      });
    }
  }

  Future<void> _saveFolders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_folders', jsonEncode(_folders));
  }

  void _showCreateFolderDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Folder'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(hintText: 'Folder name...'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final name = ctrl.text.trim();
              if (name.isEmpty) {
                LumaToast.warning(ctx, 'Type a folder name first');
                return;
              }
              setState(() {
                _folders.add({
                  'id': DateTime.now().millisecondsSinceEpoch.toString(),
                  'name': name,
                  'chatIds': <String>[],
                });
              });
              _saveFolders();
              Navigator.pop(ctx);
              LumaToast.success(context, 'Folder "$name" created');
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  /// Adds the given chats to a folder (or removes them if they are all already in it).
  void _addChatsToFolder(List<String> chatIds) {
    if (chatIds.isEmpty) return;
    if (_folders.isEmpty) {
      _showCreateFolderDialog();
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(chatIds.length == 1 ? 'Add to Folder' : 'Add ${chatIds.length} chats to Folder'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: _folders.map((f) {
            final list = f['chatIds'] as List;
            final allIn = chatIds.every((id) => list.contains(id));
            return ListTile(
              title: Text(f['name']),
              trailing: Icon(allIn ? Icons.check_circle : Icons.circle_outlined, color: allIn ? Colors.green : Colors.grey),
              onTap: () {
                setState(() {
                  if (allIn) {
                    list.removeWhere((id) => chatIds.contains(id));
                  } else {
                    for (final id in chatIds) {
                      if (!list.contains(id)) list.add(id);
                    }
                  }
                });
                _saveFolders();
                Navigator.pop(ctx);
                _clearSelection();
                LumaToast.success(context, allIn ? 'Removed from ${f['name']}' : 'Added to ${f['name']}');
              },
            );
          }).toList(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
        ],
      ),
    );
  }

  void _addChatToFolder(String chatId) => _addChatsToFolder([chatId]);

  void _editFolder(int index) {
    final ctrl = TextEditingController(text: _folders[index]['name']);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Folder'),
        content: TextField(controller: ctrl),
        actions: [
          TextButton(
            onPressed: () {
              setState(() {
                _folders.removeAt(index);
                if (_folderIndex > _folders.length) _folderIndex = 0;
              });
              _saveFolders();
              Navigator.pop(ctx);
              LumaToast.info(context, 'Folder deleted');
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              setState(() => _folders[index]['name'] = ctrl.text.trim());
              _saveFolders();
              Navigator.pop(ctx);
              LumaToast.success(context, 'Folder renamed');
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BLOCKED USERS, STATUSES & FETCHING
  // ═══════════════════════════════════════════════════════════════════════
  String get _myUid {
    final auth = Provider.of<LumaAuthProvider>(context, listen: false);
    final fromProvider = auth.currentUserId ?? auth.mockUserId;
    if (fromProvider != null && fromProvider.isNotEmpty) return fromProvider;
    return FirebaseAuth.instance.currentUser?.uid ?? '';
  }

  void _listenToMyBlockedUsers() {
    final uid = _myUid;
    if (uid.isEmpty) return;
    _blockedSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((doc) {
      if (!mounted || !doc.exists) return;
      setState(() {
        _myBlockedUsers = List<String>.from(doc.data()?['blocked_users'] ?? []);
      });
    }, onError: (_) {});
  }

  /// Users who posted a status in the last 24 hours get a ring around their picture.
  /// Listens to the chats you are in. Keeps the archive flag and unread counters
  /// correct even when the provider leaves some chats out.
  void _listenToMyChats() {
    final me = _myUid;
    if (me.isEmpty) return;
    _rawSub = FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: me)
        .snapshots()
        .listen((snap) {
      if (!mounted) return;
      setState(() {
        _rawChats = snap.docs.map((d) => <String, dynamic>{'id': d.id, ...d.data()}).toList();
      });
      _tick.value++;
    }, onError: (_) {});
  }

  void _listenToStatuses() {
    try {
      final cutoff = Timestamp.fromDate(DateTime.now().subtract(_kStatusLife));
      _statusSub = FirebaseFirestore.instance
          .collection(_kStatusCollection)
          .where(_kStatusTimeField, isGreaterThan: cutoff)
          .orderBy(_kStatusTimeField, descending: true)
          .limit(300)
          .snapshots()
          .listen((snap) {
        final times = <String, int>{};
        for (final d in snap.docs) {
          final m = d.data();
          final uid = (m['user_id'] ?? m['uid'] ?? m['owner_id'] ?? m['author_id'] ?? m['sender_id'])?.toString();
          if (uid == null || uid.isEmpty) continue;
          final exp = m['expires_at'];
          if (exp is Timestamp && exp.toDate().isBefore(DateTime.now())) continue;
          final t = m[_kStatusTimeField];
          final ms = t is Timestamp ? t.millisecondsSinceEpoch : DateTime.now().millisecondsSinceEpoch;
          if (ms > (times[uid] ?? 0)) times[uid] = ms;
        }
        if (!mounted) return;
        setState(() {
          _statusTimes
            ..clear()
            ..addAll(times);
        });
        _saveSmall('cached_status_times', times);
      }, onError: (_) {});
    } catch (_) {}
  }

  bool _hasStatus(String? uid) {
    if (uid == null || uid.isEmpty) return false;
    final t = _statusTimes[uid];
    return t != null && DateTime.now().millisecondsSinceEpoch - t < _kStatusLife.inMilliseconds;
  }

  bool _isUserOnline(Map<String, dynamic>? user) {
    if (user == null || user['is_online'] != true) return false;
    final raw = user['last_seen'];
    DateTime? lastSeen;
    if (raw is Timestamp) {
      lastSeen = raw.toDate();
    } else if (raw is DateTime) {
      lastSeen = raw;
    } else if (raw is String) {
      lastSeen = DateTime.tryParse(raw);
    } else if (raw is num) {
      final value = raw.toInt();
      lastSeen = DateTime.fromMillisecondsSinceEpoch(
        value < 1000000000000 ? value * 1000 : value,
      );
    }
    if (lastSeen == null) return false;
    final age = DateTime.now().difference(lastSeen);
    return !age.isNegative && age < const Duration(minutes: 2);
  }

  Future<void> _fetchOtherUser(String uid) async {
    if (uid.isEmpty || _userCache.containsKey(uid) || _inFlight.contains(uid)) return;
    _inFlight.add(uid);
    try {
      // OFFLINE: Try cache first so DM names show instantly with no network.
      DocumentSnapshot<Map<String, dynamic>>? doc;
      try {
        doc = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .get(const GetOptions(source: Source.cache));
        if (doc.exists == false) doc = null;
      } catch (_) {}

      if (doc == null || !doc.exists) {
        doc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      }

      if (doc.exists && doc.data() != null) {
        final d = doc.data()!;
        _userCache[uid] = {
          'uid': uid,
          'username': (d['username'] ?? '') as String,
          'display_name': (d['display_name'] ?? d['username'] ?? d['name'] ?? 'Unknown') as String,
          'avatar_url': d['avatar_url'],
          'email': d['email'],
          'is_bot': d['is_bot'] == true,
          'is_premium': d['is_premium'] == true,
          'is_online': d['is_online'] == true,
          'last_seen': d['last_seen'],
        };
        _saveSmall('cached_users', _userCache);
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() {});
      _tick.value++;
      _inFlight.remove(uid);
    }
  }

  String _formatChatTime(dynamic lastMessageAt) {
    if (lastMessageAt == null) return '';
    DateTime? parsed;
    if (lastMessageAt is Timestamp) {
      parsed = lastMessageAt.toDate();
    } else if (lastMessageAt is DateTime) {
      parsed = lastMessageAt;
    } else if (lastMessageAt is num) {
      final value = lastMessageAt.toInt();
      parsed = DateTime.fromMillisecondsSinceEpoch(
        value < 1000000000000 ? value * 1000 : value,
      );
    } else if (lastMessageAt is String) {
      parsed = DateTime.tryParse(lastMessageAt);
    }
    if (parsed == null) return '';
    final dt = parsed;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final msgDay = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(msgDay).inDays;
    if (diffDays == 0) return DateFormat('HH:mm').format(dt);
    if (diffDays == 1) return 'Yesterday';
    if (diffDays < 7) return DateFormat('EEE').format(dt);
    return DateFormat('MM/dd/yy').format(dt);
  }

  int _lastMs(Map<String, dynamic>? c) {
    final t = c?['last_message_at'];
    if (t is Timestamp) return t.millisecondsSinceEpoch;
    if (t is num) return t.toInt();
    return 0;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // UNREAD COUNTS
  //  • direct + group chats: counters kept on the chat by the server (unread_counts.<uid>)
  //  • channels: posts newer than the device's read pointer (chlr_<id>)
  // ═══════════════════════════════════════════════════════════════════════
  int _unreadFor(Map<String, dynamic> chat) {
    final id = chat['id'] as String? ?? '';
    final type = chat['type'] as String? ?? 'direct';

    final seen = _seenAt[id];
    if (seen != null) {
      if (_lastMs(chat) > seen) {
        _seenAt.remove(id); // a newer message arrived after you opened it
      } else {
        return 0;
      }
    }

    final local = _channelUnread[id] ?? 0;

    final fromProvider = (chat['unread_count'] as num?)?.toInt() ?? 0;
    var fromServer = 0;
    final counters = chat['unread_counts'];
    if (counters is Map) {
      final v = counters[_myUid];
      if (v is num) fromServer = v.toInt();
    }
    return math.max(local, math.max(fromProvider, fromServer));
  }

  Future<void> _refreshChannelUnread(String chatId, int stamp) async {
    if (_channelBusy.contains(chatId)) return;
    final failed = _channelFailAt[chatId];
    if (failed != null && DateTime.now().millisecondsSinceEpoch - failed < 30000) return;
    _channelBusy.add(chatId);
    try {
      final prefs = await SharedPreferences.getInstance();
      var lr = prefs.getInt('chlr_$chatId');
      if (lr == null) {
        lr = DateTime.now().millisecondsSinceEpoch;
        await prefs.setInt('chlr_$chatId', lr);
      }
      final snap = await FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .where('created_at', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(lr))
          .where('created_at', isLessThanOrEqualTo: Timestamp.now())
          .count()
          .get()
          .timeout(const Duration(seconds: 8));
      _channelUnread[chatId] = snap.count ?? 0;
      _channelUnreadStamp[chatId] = stamp;
      _channelFailAt.remove(chatId);
      _saveSmall('cached_channel_unread', _channelUnread);
      if (mounted) setState(() {});
    } catch (_) {
      _channelFailAt[chatId] = DateTime.now().millisecondsSinceEpoch; // offline: keep the saved number
    } finally {
      _channelBusy.remove(chatId);
    }
  }

  /// Opening a chat clears its badge right away (and on the server, so it stays cleared).
  void _markSeen(String chatId) {
    Map<String, dynamic>? chat;
    for (final c in _allChats()) {
      if (c['id'] == chatId) {
        chat = c;
        break;
      }
    }
    _seenAt[chatId] = _lastMs(chat);
    _channelUnread[chatId] = 0;
    SharedPreferences.getInstance().then((p) => p.setInt('chlr_$chatId', DateTime.now().millisecondsSinceEpoch));

    final me = _myUid;
    if (me.isNotEmpty && (chat?['type'] ?? 'direct') != 'channel') {
      // OFFLINE: Use a String key with dot-path so Firestore accepts it.
      // This write is queued automatically when offline.
      FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .update(<String, dynamic>{'unread_counts.$me': 0}).catchError((_) {});
    }
    if (mounted) setState(() {});
    _tick.value++;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // OPENING CHATS
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _openChat({
    required String chatId,
    required String name,
    required String? avatar,
    required bool isGroup,
    required bool isChannel,
    required String? otherUserId,
  }) async {
    if (!isChannel && !isGroup && (otherUserId == null || otherUserId.isEmpty)) {
      LumaToast.error(context, 'Could not find the other user for this chat');
      return;
    }

    _markSeen(chatId);

    if (isChannel) {
      await Navigator.pushNamed(context, '/channel', arguments: {'channelId': chatId, 'channelName': name});
    } else if (isGroup) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => GroupChatScreen(chatId: chatId, chatName: name, chatAvatar: avatar)),
      );
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(chatId: chatId, chatName: name, chatAvatar: avatar, otherUserId: otherUserId!),
        ),
      );
    }
    if (mounted) _markSeen(chatId); // messages that arrived while you were inside
  }

  // ═══════════════════════════════════════════════════════════════════════
  // SELECTION MODE
  // ═══════════════════════════════════════════════════════════════════════
  void _toggleSelect(String chatId) {
    setState(() {
      if (!_selectedChats.remove(chatId)) _selectedChats.add(chatId);
    });
  }

  void _clearSelection() {
    if (_selectedChats.isEmpty || !mounted) return;
    setState(() => _selectedChats.clear());
  }

  Map<String, dynamic>? _chatById(String id) {
    for (final c in _allChats()) {
      if (c['id'] == id) return c;
    }
    return null;
  }

  List<Map<String, dynamic>> _selectedChatMaps() =>
      _selectedChats.map(_chatById).whereType<Map<String, dynamic>>().toList();

  bool _isMutedFor(Map<String, dynamic> c) {
    final id = c['id'] as String? ?? '';
    final real = List<String>.from(c['muted_for'] ?? []).contains(_myUid);
    final o = _mutedOverride[id];
    if (o != null) {
      if (o == real) {
        _mutedOverride.remove(id);
      } else {
        return o;
      }
    }
    return real;
  }

  bool _isArchived(Map<String, dynamic> c) {
    final id = c['id'] as String? ?? '';
    final mine = _asMap(_asMap(c['participants_data'])[_myUid]);
    final real = mine['is_archived'] == true;
    final o = _archivedOverride[id];
    if (o != null) {
      if (o == real) {
        _archivedOverride.remove(id);
      } else {
        return o;
      }
    }
    return real;
  }

  Future<void> _bulkPin() async {
    final chats = _selectedChatMaps();
    if (chats.isEmpty) return;
    final provider = context.read<ChatProvider>();
    final allPinned = chats.every((c) => c['is_pinned'] == true);
    for (final c in chats) {
      final pinned = c['is_pinned'] == true;
      // togglePinChat flips the state, so only call it for chats that need to change
      if (allPinned ? pinned : !pinned) {
        await provider.togglePinChat(c['id'] as String);
      }
    }
    _clearSelection();
    if (mounted) LumaToast.success(context, allPinned ? 'Unpinned' : 'Pinned to the top');
  }

  Future<void> _bulkMute() async {
    final chats = _selectedChatMaps();
    if (chats.isEmpty) return;
    final allMuted = chats.every(_isMutedFor);
    _setMuted(chats.map((c) => c['id'] as String).toList(), !allMuted);
    _clearSelection();
  }

  void _setMuted(List<String> ids, bool mute) {
    final myUid = _myUid;
    if (myUid.isEmpty || ids.isEmpty) return;
    setState(() {
      for (final id in ids) {
        _mutedOverride[id] = mute;
      }
    });
    _tick.value++;
    final batch = FirebaseFirestore.instance.batch();
    for (final id in ids) {
      batch.update(FirebaseFirestore.instance.collection('chats').doc(id), {
        'muted_for': mute ? FieldValue.arrayUnion([myUid]) : FieldValue.arrayRemove([myUid]),
      });
    }
    // not awaited: works offline and syncs later
    batch.commit().then((_) {
      if (mounted) context.read<ChatProvider>().loadChats();
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        for (final id in ids) {
          _mutedOverride.remove(id);
        }
      });
      LumaToast.error(context, 'Could not update notifications');
    });
    LumaToast.success(context, mute ? 'Notifications muted' : 'Notifications on');
  }

  /// Archive / unarchive. The list updates instantly and syncs when the network is back.
  void _setArchived(List<String> ids, bool archived) {
    final me = _myUid;
    if (me.isEmpty || ids.isEmpty) return;
    setState(() {
      for (final id in ids) {
        _archivedOverride[id] = archived;
      }
    });
    _tick.value++;

    final batch = FirebaseFirestore.instance.batch();
    for (final id in ids) {
      // OFFLINE: String keys with dot-paths. These writes queue automatically offline.
      batch.update(FirebaseFirestore.instance.collection('chats').doc(id), <String, dynamic>{
        'participants_data.$me.is_archived': archived,
        if (archived) 'participants_data.$me.archived_at': FieldValue.serverTimestamp(),
        if (!archived) 'participants_data.$me.archived_at': FieldValue.delete(),
      });
    }
    batch.commit().then((_) {
      if (mounted) context.read<ChatProvider>().loadChats();
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        for (final id in ids) {
          _archivedOverride.remove(id);
        }
      });
      _tick.value++;
      LumaToast.error(context, 'Could not ${archived ? 'archive' : 'unarchive'}');
    });

    final n = ids.length;
    LumaToast.success(
      context,
      archived ? (n == 1 ? 'Chat archived' : '$n chats archived') : (n == 1 ? 'Chat moved back' : '$n chats moved back'),
      actionLabel: 'Undo',
      onAction: () => _setArchived(ids, !archived),
    );
  }

  Future<void> _bulkArchive() async {
    final ids = _selectedChats.toList();
    if (ids.isEmpty) return;
    _setArchived(ids, true);
    _clearSelection();
  }

  Future<void> _bulkDelete() async {
    final ids = _selectedChats.toList();
    if (ids.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ids.length == 1 ? 'Delete chat?' : 'Delete ${ids.length} chats?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final provider = context.read<ChatProvider>();
    var failed = 0;
    for (final id in ids) {
      try {
        await provider.deleteChat(id);
      } catch (_) {
        failed++;
      }
    }
    _clearSelection();
    if (!mounted) return;
    if (failed == 0) {
      LumaToast.success(context, ids.length == 1 ? 'Chat deleted' : '${ids.length} chats deleted');
    } else {
      LumaToast.error(context, 'Could not delete $failed chat${failed == 1 ? '' : 's'}');
    }
  }

  Future<void> _blockSelected(String otherUserId, bool isBlocked) async {
    final provider = context.read<ChatProvider>();
    try {
      if (isBlocked) {
        await provider.unblockUser(otherUserId);
      } else {
        await provider.blockUser(otherUserId);
      }
      if (mounted) LumaToast.success(context, isBlocked ? 'User unblocked' : 'User blocked');
    } catch (_) {
      if (mounted) LumaToast.error(context, 'Something went wrong. Try again');
    }
    _clearSelection();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // ARCHIVED CHATS (built in here, uses the exact same rule as the main list)
  // ═══════════════════════════════════════════════════════════════════════
  List<Map<String, dynamic>> _archivedChats() => _allChats().where(_isArchived).toList();

  void _openArchived() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (routeCtx) {
          final theme = Theme.of(routeCtx);
          return Scaffold(
            appBar: AppBar(title: const Text('Archived chats')),
            body: Consumer<ChatProvider>(
              builder: (_, __, ___) => ValueListenableBuilder<int>(
                valueListenable: _tick,
                builder: (_, __, ___) {
                  final list = _archivedChats();
                  if (list.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.inventory_2_outlined, size: 72, color: theme.colorScheme.onSurface.withOpacity(0.15)),
                            const SizedBox(height: 16),
                            Text('No archived chats', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            Text(
                              'Swipe a chat to the left and tap Archive to keep it out of your list.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.5)),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.only(top: 4, bottom: 24),
                    itemCount: list.length,
                    itemBuilder: (_, i) => _buildChatTile(list[i], archivedView: true),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) return;
        if (_selectionMode) {
          _clearSelection();
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Stack(
          children: [
            IndexedStack(
              index: _bottomIndex,
              children: [
                _buildChatsTab(),
                const StatusScreen(),
                _buildCallsTab(),
                const SettingsScreen(),
              ],
            ),
            ValueListenableBuilder<Map<String, dynamic>?>(
              valueListenable: CallScreen.minimizedCall,
              builder: (context, call, _) {
                if (call == null) return const SizedBox.shrink();
                final seconds = (call['duration'] as num?)?.toInt() ?? 0;
                final avatar = call['avatar']?.toString();
                final mm = (seconds ~/ 60).toString().padLeft(2, '0');
                final ss = (seconds % 60).toString().padLeft(2, '0');
                return Positioned(
                  left: 14, right: 14, bottom: 14,
                  child: Material(
                    color: const Color(0xFF183A32),
                    borderRadius: BorderRadius.circular(18), elevation: 8,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.pop(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(children: [
                          CircleAvatar(radius: 19,
                            backgroundImage: avatar != null && avatar.startsWith('http') ? NetworkImage(avatar) : null,
                            child: avatar == null || !avatar.startsWith('http') ? const Icon(Icons.call, color: Colors.white) : null),
                          const SizedBox(width: 10),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Call with ${call['name'] ?? 'Contact'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                            Text('${call['status'] ?? 'Calling'} • $mm:$ss', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                          ])),
                          const Icon(Icons.open_in_full, color: Colors.white),
                        ]),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        floatingActionButton: _buildFAB(),
        bottomNavigationBar: _buildBottomNav(),
      ),
    );
  }

  String _callLogTime(dynamic raw) {
    DateTime? date;
    if (raw is Timestamp) date = raw.toDate();
    if (raw is DateTime) date = raw;
    if (raw is num) {
      final value = raw.toInt();
      date = DateTime.fromMillisecondsSinceEpoch(value < 1000000000000 ? value * 1000 : value);
    }
    if (raw is String) date = DateTime.tryParse(raw);
    if (date == null) return 'Time unavailable';
    final now = DateTime.now();
    final sameDay = date.year == now.year && date.month == now.month && date.day == now.day;
    return sameDay ? DateFormat('h:mm a').format(date) : DateFormat('MMM d, h:mm a').format(date);
  }

  Widget _buildCallsTab() {
    final uid = _myUid;
    if (uid.isEmpty) return const Center(child: Text('Sign in to view calls'));
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            child: Row(children: [
              const Expanded(child: Text('Calls', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800))),
              IconButton(
                tooltip: 'New call',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CallScreen.options())),
                icon: const Icon(Icons.add_call),
              ),
            ]),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance.collection('call_logs')
                .where('participants', arrayContains: uid).snapshots(),
              builder: (context, snap) {
                if (snap.hasError) return const Center(child: Text('Could not load recent calls'));
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final docs = [...snap.data!.docs]..sort((a, b) {
                  final at = a.data()['created_at'];
                  final bt = b.data()['created_at'];
                  final am = at is Timestamp ? at.millisecondsSinceEpoch : 0;
                  final bm = bt is Timestamp ? bt.millisecondsSinceEpoch : 0;
                  return bm.compareTo(am);
                });
                if (docs.length > 60) docs.removeRange(60, docs.length);
                if (docs.isEmpty) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.call_outlined, size: 52, color: Theme.of(context).colorScheme.onSurface.withOpacity(.35)),
                  const SizedBox(height: 12), const Text('No recent calls yet'),
                  const SizedBox(height: 12),
                  FilledButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CallScreen.options())),
                    icon: const Icon(Icons.add_call), label: const Text('Start a call')),
                ]));
                return ListView.builder(itemCount: docs.length, itemBuilder: (context, index) {
                  final data = docs[index].data();
                  final caller = (data['caller_id'] ?? '').toString();
                  final receiver = (data['receiver_id'] ?? '').toString();
                  final peer = caller == uid ? receiver : caller;
                  final missed = data['status'] == 'missed';
                  final outgoing = caller == uid;
                  final callType = (data['call_type'] ?? 'voice').toString();
                  final savedName = (data['other_user_name'] ?? data['peer_name'] ?? '').toString();
                  final savedAvatar = (data['other_user_avatar'] ?? data['peer_avatar'] ?? '').toString();
                  final duration = (data['duration_seconds'] as num?)?.toInt() ?? 0;
                  return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    future: peer.isEmpty ? null : FirebaseFirestore.instance.collection('users').doc(peer).get(),
                    builder: (context, profileSnap) {
                      final profile = profileSnap.data?.data() ?? const <String, dynamic>{};
                      final name = savedName.isNotEmpty ? savedName :
                        (profile['display_name'] ?? profile['username'] ?? profile['name'] ?? 'Unknown').toString();
                      final avatar = savedAvatar.isNotEmpty ? savedAvatar :
                        (profile['avatar_url'] ?? profile['avatar_base64'] ?? '').toString();
                      final subtitle = [
                        missed ? 'Missed call' : (outgoing ? 'Outgoing' : 'Incoming'),
                        callType == 'video' ? 'Video call' : 'Voice call',
                        if (duration > 0) '\${duration ~/ 60}:\${(duration % 60).toString().padLeft(2, '0')}',
                      ].join(' · ');
                      ImageProvider? image;
                      if (avatar.startsWith('http')) image = NetworkImage(avatar);
                      else if (avatar.isNotEmpty) {
                        try {
                          final raw = avatar.contains(',') ? avatar.split(',').last : avatar;
                          image = MemoryImage(base64Decode(raw));
                        } catch (_) {}
                      }
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
                        leading: CircleAvatar(
                          radius: 25, backgroundColor: Theme.of(context).colorScheme.primary,
                          backgroundImage: image,
                          child: image == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)) : null,
                        ),
                        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(_callLogTime(data['created_at']),
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white54)),
                            Icon(missed ? Icons.call_missed : (outgoing ? Icons.call_made : Icons.call_received),
                              size: 18, color: missed ? Colors.redAccent : Colors.green),
                          ],
                        ),
                        onTap: peer.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) =>
                          CallScreen.outgoing(targetUserId: peer, targetUserName: name,
                            targetUserAvatar: avatar, isVideoCall: callType == 'video'))),
                      );
                    },
                  );
                });
              },
            ),
          ),
        ],
      ),
    );
  }
  // ═══════════════════════════════════════════════════════════════════════
  // BOTTOM NAV: floating capsule, the active tab sits in a glowing circle
  // ═══════════════════════════════════════════════════════════════════════
  Widget _buildBottomNav() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final auth = context.watch<LumaAuthProvider>();
    context.watch<ChatProvider>(); // so the Chats badge updates live
    final avatar = auth.userPhotoUrl;

    final unreadChats = _allChats().where((c) => !_isArchived(c) && !_isMutedFor(c) && _unreadFor(c) > 0).length;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        child: Container(
          height: 70,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF15151A) : Colors.white,
            borderRadius: BorderRadius.circular(35),
            border: Border.all(color: isDark ? Colors.white.withOpacity(0.07) : Colors.black.withOpacity(0.05)),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(isDark ? 0.55 : 0.12), blurRadius: 22, offset: const Offset(0, 8)),
            ],
          ),
          child: Row(
            children: [
              _navItem(index: 0, icon: Icons.forum_rounded, label: 'Chats', badge: unreadChats),
              _navItem(index: 1, icon: Icons.motion_photos_on_rounded, label: 'Status', dot: _hasStatus(_myUid) == false && _statusTimes.isNotEmpty),
              _navItem(index: 2, icon: Icons.call_rounded, label: 'Calls'),
              _navItem(index: 3, icon: Icons.settings_rounded, label: 'Settings'),
              _profileNavItem(avatar),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem({required int index, required IconData icon, required String label, int badge = 0, bool dot = false}) {
    final theme = Theme.of(context);
    final selected = index == _bottomIndex;
    final primary = theme.colorScheme.primary;
    final idle = theme.colorScheme.onSurface.withOpacity(0.5);

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_bottomIndex != index) HapticFeedback.selectionClick();
          setState(() {
            _bottomIndex = index;
            _selectedChats.clear();
          });
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutBack,
                  width: selected ? 44 : 36,
                  height: selected ? 44 : 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: selected
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [primary, Color.lerp(primary, const Color(0xFFB45CFF), 0.5)!],
                          )
                        : null,
                    boxShadow: selected ? [BoxShadow(color: primary.withOpacity(0.45), blurRadius: 14, offset: const Offset(0, 4))] : null,
                  ),
                  child: Icon(icon, size: selected ? 24 : 23, color: selected ? Colors.white : idle),
                ),
                if (badge > 0)
                  Positioned(
                    top: -3,
                    right: -5,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 18),
                      height: 18,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF3B5C),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: theme.brightness == Brightness.dark ? const Color(0xFF15151A) : Colors.white, width: 1.5),
                      ),
                      child: Text(badge > 99 ? '99+' : '$badge', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                    ),
                  )
                else if (dot && !selected)
                  Positioned(
                    top: 2,
                    right: 0,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(color: primary, shape: BoxShape.circle, border: Border.all(color: theme.scaffoldBackgroundColor, width: 1.5)),
                    ),
                  ),
              ],
            ),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              style: TextStyle(fontSize: 10.5, fontWeight: selected ? FontWeight.w800 : FontWeight.w500, color: selected ? primary : idle),
              child: Padding(padding: const EdgeInsets.only(top: 2), child: Text(label)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _profileNavItem(String? avatar) {
    final theme = Theme.of(context);
    final idle = theme.colorScheme.onSurface.withOpacity(0.5);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.pushNamed(context, '/profile');
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              child: LumaAvatar(url: avatar, radius: 17, fallbackIcon: Icons.person, showRing: _hasStatus(_myUid)),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('Profile', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: idle)),
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // FAB (opens contacts screen)
  // ═══════════════════════════════════════════════════════════════════════
  Widget? _buildFAB() {
    if (_bottomIndex != 0 || _selectionMode) return null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2.0, right: 6.0),
      child: FloatingActionButton(
        backgroundColor: const Color(0xFF3390EC),
        foregroundColor: Colors.white,
        elevation: 4,
        shape: const CircleBorder(),
        onPressed: () {
          HapticFeedback.lightImpact();
          Navigator.push(context, MaterialPageRoute(builder: (_) => const ContactsScreen()));
        },
        child: const Icon(Icons.add_comment, size: 26),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // CHATS TAB & FOLDERS
  // ═══════════════════════════════════════════════════════════════════════
  Widget _buildChatsTab() {
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(begin: const Offset(0, -0.15), end: Offset.zero).animate(anim),
                child: child,
              ),
            ),
            child: _selectionMode ? _buildSelectionBar() : _buildChatsAppBar(),
          ),
          _buildFolderPills(),
          Expanded(child: _buildChatsList()),
        ],
      ),
    );
  }

  Widget _buildChatsAppBar() {
    final theme = Theme.of(context);
    final auth = context.watch<LumaAuthProvider>();
    final avatar = auth.userPhotoUrl;
    final isDark = theme.brightness == Brightness.dark;
    final archivedCount = _allChats().where(_isArchived).length;

    return Padding(
      key: const ValueKey('normal_bar'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => Navigator.pushNamed(context, '/profile'),
            child: LumaAvatar(url: avatar, radius: 20, fallbackIcon: Icons.person, showRing: _hasStatus(_myUid)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Luma Chat', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
          ),
          IconButton(
            icon: Icon(Icons.search, color: theme.colorScheme.onSurface),
            onPressed: () => Navigator.pushNamed(context, '/global_search'),
          ),
          PopupMenuButton<String>(
            color: isDark ? const Color(0xFF1F2C34) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            icon: Icon(Icons.more_vert, color: theme.colorScheme.onSurface),
            onSelected: (value) {
              if (value == 'new_channel') {
                Navigator.pushNamed(context, '/create_channel');
              } else if (value == 'archive') {
                _openArchived();
              } else if (value == 'settings') {
                setState(() => _bottomIndex = 2);
              } else if (value == 'starred') {
                Navigator.pushNamed(context, '/saved_messages');
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'new_channel', child: Text('New channel', style: TextStyle(fontSize: 15))),
              PopupMenuItem(value: 'archive', child: Text(archivedCount > 0 ? 'Archived chats ($archivedCount)' : 'Archived chats', style: const TextStyle(fontSize: 15))),
              const PopupMenuItem(value: 'starred', child: Text('Starred messages', style: TextStyle(fontSize: 15))),
              const PopupMenuItem(value: 'settings', child: Text('Settings', style: TextStyle(fontSize: 15))),
            ],
          ),
        ],
      ),
    );
  }

  /// Telegram-style selection bar shown after a long press.
  Widget _buildSelectionBar() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final chats = _selectedChatMaps();
    final count = _selectedChats.length;

    final allPinned = chats.isNotEmpty && chats.every((c) => c['is_pinned'] == true);
    final allMuted = chats.isNotEmpty && chats.every(_isMutedFor);

    // Block / unblock is only offered when exactly one direct chat is selected.
    String? blockTarget;
    var blockTargetBlocked = false;
    if (chats.length == 1 && (chats.first['type'] ?? 'direct') == 'direct') {
      final parts = List<String>.from(chats.first['participants'] ?? []);
      final other = parts.firstWhere((id) => id != _myUid, orElse: () => '');
      if (other.isNotEmpty) {
        blockTarget = other;
        blockTargetBlocked = _myBlockedUsers.contains(other);
      }
    }

    Widget action(IconData icon, String tip, VoidCallback onTap, {Color? color}) {
      return IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        icon: Icon(icon, color: color ?? theme.colorScheme.onSurface, size: 23),
        onPressed: onTap,
      );
    }

    return Container(
      key: const ValueKey('selection_bar'),
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2C34) : Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: primary.withOpacity(0.35)),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.10), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.close, color: theme.colorScheme.onSurface),
            onPressed: _clearSelection,
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(begin: const Offset(0, 0.4), end: Offset.zero).animate(anim),
                child: child,
              ),
            ),
            child: Text(
              '$count',
              key: ValueKey(count),
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: primary),
            ),
          ),
          const Spacer(),
          action(allPinned ? Icons.push_pin_outlined : Icons.push_pin, allPinned ? 'Unpin' : 'Pin', _bulkPin),
          action(allMuted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, allMuted ? 'Unmute' : 'Mute', _bulkMute),
          action(Icons.archive_outlined, 'Archive', _bulkArchive),
          action(Icons.delete_outline, 'Delete', _bulkDelete, color: Colors.red),
          PopupMenuButton<String>(
            color: isDark ? const Color(0xFF1F2C34) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            icon: Icon(Icons.more_vert, color: theme.colorScheme.onSurface),
            onSelected: (v) {
              if (v == 'folder') _addChatsToFolder(_selectedChats.toList());
              if (v == 'block' && blockTarget != null) _blockSelected(blockTarget, blockTargetBlocked);
              if (v == 'all') {
                final visibleIds = _visibleChats().map((c) => c['id'] as String).toList();
                setState(() => _selectedChats.addAll(visibleIds));
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'folder', child: Text('Add to folder')),
              if (blockTarget != null) PopupMenuItem(value: 'block', child: Text(blockTargetBlocked ? 'Unblock' : 'Block')),
              const PopupMenuItem(value: 'all', child: Text('Select all')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFolderPills() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    context.watch<ChatProvider>();
    final allCount = _allChats().where((c) => !_isArchived(c)).length;

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        children: [
          GestureDetector(
            onTap: () => setState(() => _folderIndex = 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: _folderIndex == 0 ? (isDark ? const Color(0xFF2A3A52) : const Color(0xFFE8EDF2)) : Colors.transparent,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('All Chats', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: theme.colorScheme.onSurface)),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: _folderIndex == 0 ? theme.colorScheme.primary : Colors.grey, borderRadius: BorderRadius.circular(10)),
                    child: Text('$allCount', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                  ),
                ],
              ),
            ),
          ),
          ...List.generate(_folders.length, (i) {
            final folder = _folders[i];
            final selected = _folderIndex == i + 1;
            final count = (folder['chatIds'] as List).length;

            return GestureDetector(
              onTap: () => setState(() => _folderIndex = i + 1),
              onLongPress: () => _editFolder(i),
              child: Container(
                margin: const EdgeInsets.only(left: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: selected ? (isDark ? const Color(0xFF2A3A52) : const Color(0xFFE8EDF2)) : Colors.transparent,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(folder['name'], style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: theme.colorScheme.onSurface)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: selected ? theme.colorScheme.primary : Colors.grey, borderRadius: BorderRadius.circular(10)),
                      child: Text('$count', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                    ),
                  ],
                ),
              ),
            );
          }),
          GestureDetector(
            onTap: _showCreateFolderDialog,
            child: Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1A1A1A) : const Color(0xFFF1F1F1),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(Icons.add, size: 20, color: theme.colorScheme.onSurface.withOpacity(0.6)),
            ),
          ),
        ],
      ),
    );
  }

  /// Chats shown in the current folder, excluding archived ones.
  List<Map<String, dynamic>> _visibleFrom(List<Map<String, dynamic>> all) {
    var visible = all;

    if (_folderIndex > 0 && _folderIndex - 1 < _folders.length) {
      final folder = _folders[_folderIndex - 1];
      final allowedIds = List<String>.from(folder['chatIds']);
      visible = visible.where((c) => allowedIds.contains(c['id'])).toList();
    }
    return visible.where((c) => !_isArchived(c)).toList();
  }

  List<Map<String, dynamic>> _visibleChats() => _visibleFrom(_allChats());

  Widget _buildChatsList() {
    final theme = Theme.of(context);
    return Consumer<ChatProvider>(
      builder: (context, chatProvider, _) {
        final List<Map<String, dynamic>> all = chatProvider.chats.isNotEmpty ? chatProvider.chats : _cachedChats;

        // Saved copy: a loaded list replaces it; while loading (or offline) the saved copy is shown.
        if (chatProvider.chats.isNotEmpty) _scheduleSaveChats(chatProvider.chats);
        if (chatProvider.isLoading && all.isEmpty) {
          return Center(child: CircularProgressIndicator(color: theme.colorScheme.primary));
        }

        final visible = _visibleFrom(all);

        if (visible.isEmpty) return _buildEmptyState();
        return ListView.builder(
          padding: const EdgeInsets.only(top: 4, bottom: 110),
          itemCount: visible.length,
          itemBuilder: (context, i) => _buildChatTile(visible[i]),
        );
      },
    );
  }

  Widget _buildEmptyState() {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.chat_bubble_outline, size: 72, color: theme.colorScheme.onSurface.withOpacity(0.15)),
            const SizedBox(height: 16),
            Text('No chats yet', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text('Start a conversation by tapping the chat button.', textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.5))),
          ],
        ),
      ),
    );
  }

  Widget _unreadBadge(int unread, bool muted) {
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: muted ? const Color(0xFF8696A0) : const Color(0xFF25D366),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        unread > 999 ? '999+' : '$unread',
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.black),
      ),
    );
  }

  Widget _buildChatTile(Map<String, dynamic> chat, {bool archivedView = false}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final chatId = chat['id'] as String? ?? '';
    final chatType = chat['type'] as String? ?? 'direct';
    final isGroup = chatType == 'group';
    final isChannel = chatType == 'channel';
    final isBot = chatType == 'bot' || chat['is_bot'] == true;
    final isDirect = chatType == 'direct';
    final myUid = _myUid;

    String name;
    String? avatar;
    String? otherUserId;
    bool isPremium = false;

    if (isDirect) {
      final participants = List<String>.from(chat['participants'] ?? []);
      otherUserId = participants.firstWhere((id) => id != myUid, orElse: () => '');
      if (otherUserId.isNotEmpty && !_userCache.containsKey(otherUserId)) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _fetchOtherUser(otherUserId!));
      }
      final cached = otherUserId.isNotEmpty ? _userCache[otherUserId] : null;
      name = cached?['display_name'] ?? 'Loading...';
      avatar = cached?['avatar_url'];
      isPremium = cached?['is_premium'] == true;
    } else {
      name = (chat['name'] ?? chat['title'] ?? 'Unknown') as String;
      avatar = chat['avatar_url'] as String?;
    }

    // Channel unread counts are fetched against this device's read pointer
    {
      final stamp = _lastMs(chat);
      if (_channelUnreadStamp[chatId] != stamp) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _refreshChannelUnread(chatId, stamp));
      }
    }

    final lastMessage = chat['last_message'] ?? '';
    final unread = _unreadFor(chat);
    final isPinned = chat['is_pinned'] == true;
    final isArchived = _isArchived(chat);
    final isMuted = _isMutedFor(chat);
    final isBlockedByMe = isDirect && otherUserId != null && otherUserId.isNotEmpty && _myBlockedUsers.contains(otherUserId);
    final isSelected = !archivedView && _selectedChats.contains(chatId);
    final hasStatus = isDirect && otherUserId != null && _hasStatus(otherUserId);
    final isOnline = isDirect && otherUserId != null && _isUserOnline(_userCache[otherUserId]);

    final isSticker = lastMessage.toString().toLowerCase().contains('sticker');
    final previewText = isBlockedByMe ? 'Blocked' : isSticker ? '🌟 Sticker' : lastMessage.toString();

    final tile = InkWell(
      onTap: () {
        if (_selectionMode && !archivedView) {
          _toggleSelect(chatId);
        } else {
          _openChat(
            chatId: chatId,
            name: name,
            avatar: avatar,
            isGroup: isGroup,
            isChannel: isChannel,
            otherUserId: otherUserId,
          );
        }
      },
      onLongPress: archivedView
          ? null
          : () {
              HapticFeedback.mediumImpact();
              _toggleSelect(chatId);
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        color: isSelected ? theme.colorScheme.primary.withOpacity(isDark ? 0.22 : 0.12) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Stack(
              children: [
                GestureDetector(
                  // tapping a picture with a status ring opens the Status tab
                  onTap: hasStatus && !_selectionMode && !archivedView
                      ? () {
                          HapticFeedback.selectionClick();
                          setState(() => _bottomIndex = 1);
                        }
                      : null,
                  child: LumaAvatar(
                    url: avatar,
                    radius: 28,
                    showRing: hasStatus,
                    fallbackIcon: isChannel ? Icons.campaign : isGroup ? Icons.group : isBot ? Icons.smart_toy : Icons.person,
                  ),
                ),
                if (isOnline && !isSelected)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: const Color(0xFF25D366),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isDark ? Colors.black : Colors.white,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                if (isSelected)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: isDark ? const Color(0xFF000000) : Colors.white, width: 2),
                      ),
                      child: const Icon(Icons.check, size: 13, color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: unread > 0 ? FontWeight.w700 : FontWeight.w500, color: theme.colorScheme.onSurface))),
                      if (isPremium) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.stars, size: 16, color: Color(0xFFD4A73A)),
                      ],
                      if (isMuted) ...[const SizedBox(width: 4), Icon(Icons.notifications_off, size: 14, color: theme.colorScheme.onSurface.withOpacity(0.4))],
                      if (isPinned) ...[const SizedBox(width: 4), Icon(Icons.push_pin, size: 14, color: theme.colorScheme.onSurface.withOpacity(0.4))],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(previewText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: unread > 0 ? theme.colorScheme.onSurface.withOpacity(0.8) : theme.colorScheme.onSurface.withOpacity(0.55))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_formatChatTime(chat['last_message_at']), style: TextStyle(fontSize: 12, color: unread > 0 && !isMuted ? const Color(0xFF25D366) : theme.colorScheme.onSurface.withOpacity(0.4))),
                if (unread > 0) ...[
                  const SizedBox(height: 4),
                  _unreadBadge(unread, isMuted),
                ],
              ],
            ),
          ],
        ),
      ),
    );

    return Slidable(
      key: ValueKey('${archivedView ? 'a_' : ''}$chatId'),
      enabled: !_selectionMode,
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: archivedView ? 0.3 : 0.5,
        children: archivedView
            ? [
                SlidableAction(
                  onPressed: (_) => _setArchived([chatId], false),
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: Colors.white,
                  icon: Icons.unarchive_outlined,
                  label: 'Unarchive',
                ),
              ]
            : [
                SlidableAction(
                  onPressed: (_) => _addChatToFolder(chatId),
                  backgroundColor: const Color(0xFF4FAE4F),
                  foregroundColor: Colors.white,
                  icon: Icons.folder,
                  label: 'Folder',
                ),
                SlidableAction(
                  onPressed: (_) => _setArchived([chatId], !isArchived),
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: Colors.white,
                  icon: Icons.archive_outlined,
                  label: 'Archive',
                ),
              ],
      ),
      child: tile,
    );
  }
}
).hasMatch(joinCode)) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => CallScreen.active(
            channelName: joinCode, isVideoCall: false,
            targetUserId: 'unknown', targetUserName: 'Call Room',
          )));
        }
      }
      final auth = Provider.of<LumaAuthProvider>(context, listen: false);
      final chat = Provider.of<ChatProvider>(context, listen: false);

      await _loadCaches();
      if (!mounted) return;

      if (auth.mockUserId != null) {
        chat.setMockUser(auth.mockUserId!);
      } else {
        chat.loadChats();
      }
      _listenToMyBlockedUsers();
      _listenToStatuses();
      _listenToMyChats();
      _loadFolders();
    });
  }

  @override
  void dispose() {
    _blockedSub?.cancel();
    _statusSub?.cancel();
    _rawSub?.cancel();
    _saveDebounce?.cancel();
    _tick.dispose();
    super.dispose();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // OFFLINE MODE: everything is saved on the phone and restored on start
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _loadCaches() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final rawChats = prefs.getString('cached_chats');
      if (rawChats != null) {
        _cachedChats = (jsonDecode(rawChats) as List).map((e) => _asMap(_fromJsonSafe(e))).toList();
      }

      final rawUsers = prefs.getString('cached_users');
      if (rawUsers != null) {
        (jsonDecode(rawUsers) as Map).forEach((k, v) => _userCache.putIfAbsent(k.toString(), () => _asMap(v)));
      }

      final rawStatus = prefs.getString('cached_status_times');
      if (rawStatus != null) {
        (jsonDecode(rawStatus) as Map).forEach((k, v) {
          if (v is num) _statusTimes[k.toString()] = v.toInt();
        });
      }

      final rawUnread = prefs.getString('cached_channel_unread');
      if (rawUnread != null) {
        (jsonDecode(rawUnread) as Map).forEach((k, v) {
          if (v is num) _channelUnread[k.toString()] = v.toInt();
        });
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void _scheduleSaveChats(List<Map<String, dynamic>> chats) {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 900), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('cached_chats', jsonEncode(chats.map(_toJsonSafe).toList()));
      } catch (_) {}
    });
  }

  Future<void> _saveSmall(String key, Object value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(value));
    } catch (_) {}
  }

  List<Map<String, dynamic>> _allChats() {
    final p = context.read<ChatProvider>();
    final base = p.chats.isNotEmpty ? p.chats : _cachedChats;
    if (_rawChats.isEmpty) return base;
    final rawById = {for (final r in _rawChats) r['id'] as String: r};
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final c in base) {
      final id = c['id'] as String? ?? '';
      seen.add(id);
      final raw = rawById[id];
      out.add(raw == null
          ? c
          : {
              ...c,
              'participants': raw['participants'],
              'participants_data': raw['participants_data'],
              'unread_counts': raw['unread_counts'],
            });
    }
    for (final r in _rawChats) {
      if (!seen.contains(r['id'])) out.add(r);
    }
    return out;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // CUSTOM FOLDERS LOGIC
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _loadFolders() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('custom_folders');
    if (saved != null) {
      setState(() {
        _folders = List<Map<String, dynamic>>.from(jsonDecode(saved));
      });
    }
  }

  Future<void> _saveFolders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_folders', jsonEncode(_folders));
  }

  void _showCreateFolderDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Folder'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(hintText: 'Folder name...'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final name = ctrl.text.trim();
              if (name.isEmpty) {
                LumaToast.warning(ctx, 'Type a folder name first');
                return;
              }
              setState(() {
                _folders.add({
                  'id': DateTime.now().millisecondsSinceEpoch.toString(),
                  'name': name,
                  'chatIds': <String>[],
                });
              });
              _saveFolders();
              Navigator.pop(ctx);
              LumaToast.success(context, 'Folder "$name" created');
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  /// Adds the given chats to a folder (or removes them if they are all already in it).
  void _addChatsToFolder(List<String> chatIds) {
    if (chatIds.isEmpty) return;
    if (_folders.isEmpty) {
      _showCreateFolderDialog();
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(chatIds.length == 1 ? 'Add to Folder' : 'Add ${chatIds.length} chats to Folder'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: _folders.map((f) {
            final list = f['chatIds'] as List;
            final allIn = chatIds.every((id) => list.contains(id));
            return ListTile(
              title: Text(f['name']),
              trailing: Icon(allIn ? Icons.check_circle : Icons.circle_outlined, color: allIn ? Colors.green : Colors.grey),
              onTap: () {
                setState(() {
                  if (allIn) {
                    list.removeWhere((id) => chatIds.contains(id));
                  } else {
                    for (final id in chatIds) {
                      if (!list.contains(id)) list.add(id);
                    }
                  }
                });
                _saveFolders();
                Navigator.pop(ctx);
                _clearSelection();
                LumaToast.success(context, allIn ? 'Removed from ${f['name']}' : 'Added to ${f['name']}');
              },
            );
          }).toList(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
        ],
      ),
    );
  }

  void _addChatToFolder(String chatId) => _addChatsToFolder([chatId]);

  void _editFolder(int index) {
    final ctrl = TextEditingController(text: _folders[index]['name']);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Folder'),
        content: TextField(controller: ctrl),
        actions: [
          TextButton(
            onPressed: () {
              setState(() {
                _folders.removeAt(index);
                if (_folderIndex > _folders.length) _folderIndex = 0;
              });
              _saveFolders();
              Navigator.pop(ctx);
              LumaToast.info(context, 'Folder deleted');
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              setState(() => _folders[index]['name'] = ctrl.text.trim());
              _saveFolders();
              Navigator.pop(ctx);
              LumaToast.success(context, 'Folder renamed');
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BLOCKED USERS, STATUSES & FETCHING
  // ═══════════════════════════════════════════════════════════════════════
  String get _myUid {
    final auth = Provider.of<LumaAuthProvider>(context, listen: false);
    final fromProvider = auth.currentUserId ?? auth.mockUserId;
    if (fromProvider != null && fromProvider.isNotEmpty) return fromProvider;
    return FirebaseAuth.instance.currentUser?.uid ?? '';
  }

  void _listenToMyBlockedUsers() {
    final uid = _myUid;
    if (uid.isEmpty) return;
    _blockedSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((doc) {
      if (!mounted || !doc.exists) return;
      setState(() {
        _myBlockedUsers = List<String>.from(doc.data()?['blocked_users'] ?? []);
      });
    }, onError: (_) {});
  }

  /// Users who posted a status in the last 24 hours get a ring around their picture.
  /// Listens to the chats you are in. Keeps the archive flag and unread counters
  /// correct even when the provider leaves some chats out.
  void _listenToMyChats() {
    final me = _myUid;
    if (me.isEmpty) return;
    _rawSub = FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: me)
        .snapshots()
        .listen((snap) {
      if (!mounted) return;
      setState(() {
        _rawChats = snap.docs.map((d) => <String, dynamic>{'id': d.id, ...d.data()}).toList();
      });
      _tick.value++;
    }, onError: (_) {});
  }

  void _listenToStatuses() {
    try {
      final cutoff = Timestamp.fromDate(DateTime.now().subtract(_kStatusLife));
      _statusSub = FirebaseFirestore.instance
          .collection(_kStatusCollection)
          .where(_kStatusTimeField, isGreaterThan: cutoff)
          .orderBy(_kStatusTimeField, descending: true)
          .limit(300)
          .snapshots()
          .listen((snap) {
        final times = <String, int>{};
        for (final d in snap.docs) {
          final m = d.data();
          final uid = (m['user_id'] ?? m['uid'] ?? m['owner_id'] ?? m['author_id'] ?? m['sender_id'])?.toString();
          if (uid == null || uid.isEmpty) continue;
          final exp = m['expires_at'];
          if (exp is Timestamp && exp.toDate().isBefore(DateTime.now())) continue;
          final t = m[_kStatusTimeField];
          final ms = t is Timestamp ? t.millisecondsSinceEpoch : DateTime.now().millisecondsSinceEpoch;
          if (ms > (times[uid] ?? 0)) times[uid] = ms;
        }
        if (!mounted) return;
        setState(() {
          _statusTimes
            ..clear()
            ..addAll(times);
        });
        _saveSmall('cached_status_times', times);
      }, onError: (_) {});
    } catch (_) {}
  }

  bool _hasStatus(String? uid) {
    if (uid == null || uid.isEmpty) return false;
    final t = _statusTimes[uid];
    return t != null && DateTime.now().millisecondsSinceEpoch - t < _kStatusLife.inMilliseconds;
  }

  bool _isUserOnline(Map<String, dynamic>? user) {
    if (user == null || user['is_online'] != true) return false;
    final raw = user['last_seen'];
    DateTime? lastSeen;
    if (raw is Timestamp) {
      lastSeen = raw.toDate();
    } else if (raw is DateTime) {
      lastSeen = raw;
    } else if (raw is String) {
      lastSeen = DateTime.tryParse(raw);
    } else if (raw is num) {
      final value = raw.toInt();
      lastSeen = DateTime.fromMillisecondsSinceEpoch(
        value < 1000000000000 ? value * 1000 : value,
      );
    }
    if (lastSeen == null) return false;
    final age = DateTime.now().difference(lastSeen);
    return !age.isNegative && age < const Duration(minutes: 2);
  }

  Future<void> _fetchOtherUser(String uid) async {
    if (uid.isEmpty || _userCache.containsKey(uid) || _inFlight.contains(uid)) return;
    _inFlight.add(uid);
    try {
      // OFFLINE: Try cache first so DM names show instantly with no network.
      DocumentSnapshot<Map<String, dynamic>>? doc;
      try {
        doc = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .get(const GetOptions(source: Source.cache));
        if (doc.exists == false) doc = null;
      } catch (_) {}

      if (doc == null || !doc.exists) {
        doc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      }

      if (doc.exists && doc.data() != null) {
        final d = doc.data()!;
        _userCache[uid] = {
          'uid': uid,
          'username': (d['username'] ?? '') as String,
          'display_name': (d['display_name'] ?? d['username'] ?? d['name'] ?? 'Unknown') as String,
          'avatar_url': d['avatar_url'],
          'email': d['email'],
          'is_bot': d['is_bot'] == true,
          'is_premium': d['is_premium'] == true,
          'is_online': d['is_online'] == true,
          'last_seen': d['last_seen'],
        };
        _saveSmall('cached_users', _userCache);
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() {});
      _tick.value++;
      _inFlight.remove(uid);
    }
  }

  String _formatChatTime(dynamic lastMessageAt) {
    if (lastMessageAt == null) return '';
    DateTime? parsed;
    if (lastMessageAt is Timestamp) {
      parsed = lastMessageAt.toDate();
    } else if (lastMessageAt is DateTime) {
      parsed = lastMessageAt;
    } else if (lastMessageAt is num) {
      final value = lastMessageAt.toInt();
      parsed = DateTime.fromMillisecondsSinceEpoch(
        value < 1000000000000 ? value * 1000 : value,
      );
    } else if (lastMessageAt is String) {
      parsed = DateTime.tryParse(lastMessageAt);
    }
    if (parsed == null) return '';
    final dt = parsed;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final msgDay = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(msgDay).inDays;
    if (diffDays == 0) return DateFormat('HH:mm').format(dt);
    if (diffDays == 1) return 'Yesterday';
    if (diffDays < 7) return DateFormat('EEE').format(dt);
    return DateFormat('MM/dd/yy').format(dt);
  }

  int _lastMs(Map<String, dynamic>? c) {
    final t = c?['last_message_at'];
    if (t is Timestamp) return t.millisecondsSinceEpoch;
    if (t is num) return t.toInt();
    return 0;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // UNREAD COUNTS
  //  • direct + group chats: counters kept on the chat by the server (unread_counts.<uid>)
  //  • channels: posts newer than the device's read pointer (chlr_<id>)
  // ═══════════════════════════════════════════════════════════════════════
  int _unreadFor(Map<String, dynamic> chat) {
    final id = chat['id'] as String? ?? '';
    final type = chat['type'] as String? ?? 'direct';

    final seen = _seenAt[id];
    if (seen != null) {
      if (_lastMs(chat) > seen) {
        _seenAt.remove(id); // a newer message arrived after you opened it
      } else {
        return 0;
      }
    }

    final local = _channelUnread[id] ?? 0;

    final fromProvider = (chat['unread_count'] as num?)?.toInt() ?? 0;
    var fromServer = 0;
    final counters = chat['unread_counts'];
    if (counters is Map) {
      final v = counters[_myUid];
      if (v is num) fromServer = v.toInt();
    }
    return math.max(local, math.max(fromProvider, fromServer));
  }

  Future<void> _refreshChannelUnread(String chatId, int stamp) async {
    if (_channelBusy.contains(chatId)) return;
    final failed = _channelFailAt[chatId];
    if (failed != null && DateTime.now().millisecondsSinceEpoch - failed < 30000) return;
    _channelBusy.add(chatId);
    try {
      final prefs = await SharedPreferences.getInstance();
      var lr = prefs.getInt('chlr_$chatId');
      if (lr == null) {
        lr = DateTime.now().millisecondsSinceEpoch;
        await prefs.setInt('chlr_$chatId', lr);
      }
      final snap = await FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .where('created_at', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(lr))
          .where('created_at', isLessThanOrEqualTo: Timestamp.now())
          .count()
          .get()
          .timeout(const Duration(seconds: 8));
      _channelUnread[chatId] = snap.count ?? 0;
      _channelUnreadStamp[chatId] = stamp;
      _channelFailAt.remove(chatId);
      _saveSmall('cached_channel_unread', _channelUnread);
      if (mounted) setState(() {});
    } catch (_) {
      _channelFailAt[chatId] = DateTime.now().millisecondsSinceEpoch; // offline: keep the saved number
    } finally {
      _channelBusy.remove(chatId);
    }
  }

  /// Opening a chat clears its badge right away (and on the server, so it stays cleared).
  void _markSeen(String chatId) {
    Map<String, dynamic>? chat;
    for (final c in _allChats()) {
      if (c['id'] == chatId) {
        chat = c;
        break;
      }
    }
    _seenAt[chatId] = _lastMs(chat);
    _channelUnread[chatId] = 0;
    SharedPreferences.getInstance().then((p) => p.setInt('chlr_$chatId', DateTime.now().millisecondsSinceEpoch));

    final me = _myUid;
    if (me.isNotEmpty && (chat?['type'] ?? 'direct') != 'channel') {
      // OFFLINE: Use a String key with dot-path so Firestore accepts it.
      // This write is queued automatically when offline.
      FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .update(<String, dynamic>{'unread_counts.$me': 0}).catchError((_) {});
    }
    if (mounted) setState(() {});
    _tick.value++;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // OPENING CHATS
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _openChat({
    required String chatId,
    required String name,
    required String? avatar,
    required bool isGroup,
    required bool isChannel,
    required String? otherUserId,
  }) async {
    if (!isChannel && !isGroup && (otherUserId == null || otherUserId.isEmpty)) {
      LumaToast.error(context, 'Could not find the other user for this chat');
      return;
    }

    _markSeen(chatId);

    if (isChannel) {
      await Navigator.pushNamed(context, '/channel', arguments: {'channelId': chatId, 'channelName': name});
    } else if (isGroup) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => GroupChatScreen(chatId: chatId, chatName: name, chatAvatar: avatar)),
      );
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(chatId: chatId, chatName: name, chatAvatar: avatar, otherUserId: otherUserId!),
        ),
      );
    }
    if (mounted) _markSeen(chatId); // messages that arrived while you were inside
  }

  // ═══════════════════════════════════════════════════════════════════════
  // SELECTION MODE
  // ═══════════════════════════════════════════════════════════════════════
  void _toggleSelect(String chatId) {
    setState(() {
      if (!_selectedChats.remove(chatId)) _selectedChats.add(chatId);
    });
  }

  void _clearSelection() {
    if (_selectedChats.isEmpty || !mounted) return;
    setState(() => _selectedChats.clear());
  }

  Map<String, dynamic>? _chatById(String id) {
    for (final c in _allChats()) {
      if (c['id'] == id) return c;
    }
    return null;
  }

  List<Map<String, dynamic>> _selectedChatMaps() =>
      _selectedChats.map(_chatById).whereType<Map<String, dynamic>>().toList();

  bool _isMutedFor(Map<String, dynamic> c) {
    final id = c['id'] as String? ?? '';
    final real = List<String>.from(c['muted_for'] ?? []).contains(_myUid);
    final o = _mutedOverride[id];
    if (o != null) {
      if (o == real) {
        _mutedOverride.remove(id);
      } else {
        return o;
      }
    }
    return real;
  }

  bool _isArchived(Map<String, dynamic> c) {
    final id = c['id'] as String? ?? '';
    final mine = _asMap(_asMap(c['participants_data'])[_myUid]);
    final real = mine['is_archived'] == true;
    final o = _archivedOverride[id];
    if (o != null) {
      if (o == real) {
        _archivedOverride.remove(id);
      } else {
        return o;
      }
    }
    return real;
  }

  Future<void> _bulkPin() async {
    final chats = _selectedChatMaps();
    if (chats.isEmpty) return;
    final provider = context.read<ChatProvider>();
    final allPinned = chats.every((c) => c['is_pinned'] == true);
    for (final c in chats) {
      final pinned = c['is_pinned'] == true;
      // togglePinChat flips the state, so only call it for chats that need to change
      if (allPinned ? pinned : !pinned) {
        await provider.togglePinChat(c['id'] as String);
      }
    }
    _clearSelection();
    if (mounted) LumaToast.success(context, allPinned ? 'Unpinned' : 'Pinned to the top');
  }

  Future<void> _bulkMute() async {
    final chats = _selectedChatMaps();
    if (chats.isEmpty) return;
    final allMuted = chats.every(_isMutedFor);
    _setMuted(chats.map((c) => c['id'] as String).toList(), !allMuted);
    _clearSelection();
  }

  void _setMuted(List<String> ids, bool mute) {
    final myUid = _myUid;
    if (myUid.isEmpty || ids.isEmpty) return;
    setState(() {
      for (final id in ids) {
        _mutedOverride[id] = mute;
      }
    });
    _tick.value++;
    final batch = FirebaseFirestore.instance.batch();
    for (final id in ids) {
      batch.update(FirebaseFirestore.instance.collection('chats').doc(id), {
        'muted_for': mute ? FieldValue.arrayUnion([myUid]) : FieldValue.arrayRemove([myUid]),
      });
    }
    // not awaited: works offline and syncs later
    batch.commit().then((_) {
      if (mounted) context.read<ChatProvider>().loadChats();
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        for (final id in ids) {
          _mutedOverride.remove(id);
        }
      });
      LumaToast.error(context, 'Could not update notifications');
    });
    LumaToast.success(context, mute ? 'Notifications muted' : 'Notifications on');
  }

  /// Archive / unarchive. The list updates instantly and syncs when the network is back.
  void _setArchived(List<String> ids, bool archived) {
    final me = _myUid;
    if (me.isEmpty || ids.isEmpty) return;
    setState(() {
      for (final id in ids) {
        _archivedOverride[id] = archived;
      }
    });
    _tick.value++;

    final batch = FirebaseFirestore.instance.batch();
    for (final id in ids) {
      // OFFLINE: String keys with dot-paths. These writes queue automatically offline.
      batch.update(FirebaseFirestore.instance.collection('chats').doc(id), <String, dynamic>{
        'participants_data.$me.is_archived': archived,
        if (archived) 'participants_data.$me.archived_at': FieldValue.serverTimestamp(),
        if (!archived) 'participants_data.$me.archived_at': FieldValue.delete(),
      });
    }
    batch.commit().then((_) {
      if (mounted) context.read<ChatProvider>().loadChats();
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        for (final id in ids) {
          _archivedOverride.remove(id);
        }
      });
      _tick.value++;
      LumaToast.error(context, 'Could not ${archived ? 'archive' : 'unarchive'}');
    });

    final n = ids.length;
    LumaToast.success(
      context,
      archived ? (n == 1 ? 'Chat archived' : '$n chats archived') : (n == 1 ? 'Chat moved back' : '$n chats moved back'),
      actionLabel: 'Undo',
      onAction: () => _setArchived(ids, !archived),
    );
  }

  Future<void> _bulkArchive() async {
    final ids = _selectedChats.toList();
    if (ids.isEmpty) return;
    _setArchived(ids, true);
    _clearSelection();
  }

  Future<void> _bulkDelete() async {
    final ids = _selectedChats.toList();
    if (ids.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ids.length == 1 ? 'Delete chat?' : 'Delete ${ids.length} chats?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final provider = context.read<ChatProvider>();
    var failed = 0;
    for (final id in ids) {
      try {
        await provider.deleteChat(id);
      } catch (_) {
        failed++;
      }
    }
    _clearSelection();
    if (!mounted) return;
    if (failed == 0) {
      LumaToast.success(context, ids.length == 1 ? 'Chat deleted' : '${ids.length} chats deleted');
    } else {
      LumaToast.error(context, 'Could not delete $failed chat${failed == 1 ? '' : 's'}');
    }
  }

  Future<void> _blockSelected(String otherUserId, bool isBlocked) async {
    final provider = context.read<ChatProvider>();
    try {
      if (isBlocked) {
        await provider.unblockUser(otherUserId);
      } else {
        await provider.blockUser(otherUserId);
      }
      if (mounted) LumaToast.success(context, isBlocked ? 'User unblocked' : 'User blocked');
    } catch (_) {
      if (mounted) LumaToast.error(context, 'Something went wrong. Try again');
    }
    _clearSelection();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // ARCHIVED CHATS (built in here, uses the exact same rule as the main list)
  // ═══════════════════════════════════════════════════════════════════════
  List<Map<String, dynamic>> _archivedChats() => _allChats().where(_isArchived).toList();

  void _openArchived() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (routeCtx) {
          final theme = Theme.of(routeCtx);
          return Scaffold(
            appBar: AppBar(title: const Text('Archived chats')),
            body: Consumer<ChatProvider>(
              builder: (_, __, ___) => ValueListenableBuilder<int>(
                valueListenable: _tick,
                builder: (_, __, ___) {
                  final list = _archivedChats();
                  if (list.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.inventory_2_outlined, size: 72, color: theme.colorScheme.onSurface.withOpacity(0.15)),
                            const SizedBox(height: 16),
                            Text('No archived chats', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            Text(
                              'Swipe a chat to the left and tap Archive to keep it out of your list.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.5)),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.only(top: 4, bottom: 24),
                    itemCount: list.length,
                    itemBuilder: (_, i) => _buildChatTile(list[i], archivedView: true),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) return;
        if (_selectionMode) {
          _clearSelection();
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Stack(
          children: [
            IndexedStack(
              index: _bottomIndex,
              children: [
                _buildChatsTab(),
                const StatusScreen(),
                _buildCallsTab(),
                const SettingsScreen(),
              ],
            ),
            ValueListenableBuilder<Map<String, dynamic>?>(
              valueListenable: CallScreen.minimizedCall,
              builder: (context, call, _) {
                if (call == null) return const SizedBox.shrink();
                final seconds = (call['duration'] as num?)?.toInt() ?? 0;
                final avatar = call['avatar']?.toString();
                final mm = (seconds ~/ 60).toString().padLeft(2, '0');
                final ss = (seconds % 60).toString().padLeft(2, '0');
                return Positioned(
                  left: 14, right: 14, bottom: 14,
                  child: Material(
                    color: const Color(0xFF183A32),
                    borderRadius: BorderRadius.circular(18), elevation: 8,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.pop(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(children: [
                          CircleAvatar(radius: 19,
                            backgroundImage: avatar != null && avatar.startsWith('http') ? NetworkImage(avatar) : null,
                            child: avatar == null || !avatar.startsWith('http') ? const Icon(Icons.call, color: Colors.white) : null),
                          const SizedBox(width: 10),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Call with ${call['name'] ?? 'Contact'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                            Text('${call['status'] ?? 'Calling'} • $mm:$ss', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                          ])),
                          const Icon(Icons.open_in_full, color: Colors.white),
                        ]),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        floatingActionButton: _buildFAB(),
        bottomNavigationBar: _buildBottomNav(),
      ),
    );
  }

  String _callLogTime(dynamic raw) {
    DateTime? date;
    if (raw is Timestamp) date = raw.toDate();
    if (raw is DateTime) date = raw;
    if (raw is num) {
      final value = raw.toInt();
      date = DateTime.fromMillisecondsSinceEpoch(value < 1000000000000 ? value * 1000 : value);
    }
    if (raw is String) date = DateTime.tryParse(raw);
    if (date == null) return 'Time unavailable';
    final now = DateTime.now();
    final sameDay = date.year == now.year && date.month == now.month && date.day == now.day;
    return sameDay ? DateFormat('h:mm a').format(date) : DateFormat('MMM d, h:mm a').format(date);
  }

  Widget _buildCallsTab() {
    final uid = _myUid;
    if (uid.isEmpty) return const Center(child: Text('Sign in to view calls'));
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            child: Row(children: [
              const Expanded(child: Text('Calls', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800))),
              IconButton(
                tooltip: 'New call',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CallScreen.options())),
                icon: const Icon(Icons.add_call),
              ),
            ]),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance.collection('call_logs')
                .where('participants', arrayContains: uid).snapshots(),
              builder: (context, snap) {
                if (snap.hasError) return const Center(child: Text('Could not load recent calls'));
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final docs = [...snap.data!.docs]..sort((a, b) {
                  final at = a.data()['created_at'];
                  final bt = b.data()['created_at'];
                  final am = at is Timestamp ? at.millisecondsSinceEpoch : 0;
                  final bm = bt is Timestamp ? bt.millisecondsSinceEpoch : 0;
                  return bm.compareTo(am);
                });
                if (docs.length > 60) docs.removeRange(60, docs.length);
                if (docs.isEmpty) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.call_outlined, size: 52, color: Theme.of(context).colorScheme.onSurface.withOpacity(.35)),
                  const SizedBox(height: 12), const Text('No recent calls yet'),
                  const SizedBox(height: 12),
                  FilledButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CallScreen.options())),
                    icon: const Icon(Icons.add_call), label: const Text('Start a call')),
                ]));
                return ListView.builder(itemCount: docs.length, itemBuilder: (context, index) {
                  final data = docs[index].data();
                  final caller = (data['caller_id'] ?? '').toString();
                  final receiver = (data['receiver_id'] ?? '').toString();
                  final peer = caller == uid ? receiver : caller;
                  final missed = data['status'] == 'missed';
                  final outgoing = caller == uid;
                  final callType = (data['call_type'] ?? 'voice').toString();
                  final savedName = (data['other_user_name'] ?? data['peer_name'] ?? '').toString();
                  final savedAvatar = (data['other_user_avatar'] ?? data['peer_avatar'] ?? '').toString();
                  final duration = (data['duration_seconds'] as num?)?.toInt() ?? 0;
                  return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    future: peer.isEmpty ? null : FirebaseFirestore.instance.collection('users').doc(peer).get(),
                    builder: (context, profileSnap) {
                      final profile = profileSnap.data?.data() ?? const <String, dynamic>{};
                      final name = savedName.isNotEmpty ? savedName :
                        (profile['display_name'] ?? profile['username'] ?? profile['name'] ?? 'Unknown').toString();
                      final avatar = savedAvatar.isNotEmpty ? savedAvatar :
                        (profile['avatar_url'] ?? profile['avatar_base64'] ?? '').toString();
                      final subtitle = [
                        missed ? 'Missed call' : (outgoing ? 'Outgoing' : 'Incoming'),
                        callType == 'video' ? 'Video call' : 'Voice call',
                        if (duration > 0) '\${duration ~/ 60}:\${(duration % 60).toString().padLeft(2, '0')}',
                      ].join(' · ');
                      ImageProvider? image;
                      if (avatar.startsWith('http')) image = NetworkImage(avatar);
                      else if (avatar.isNotEmpty) {
                        try {
                          final raw = avatar.contains(',') ? avatar.split(',').last : avatar;
                          image = MemoryImage(base64Decode(raw));
                        } catch (_) {}
                      }
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
                        leading: CircleAvatar(
                          radius: 25, backgroundColor: Theme.of(context).colorScheme.primary,
                          backgroundImage: image,
                          child: image == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)) : null,
                        ),
                        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(_callLogTime(data['created_at']),
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white54)),
                            Icon(missed ? Icons.call_missed : (outgoing ? Icons.call_made : Icons.call_received),
                              size: 18, color: missed ? Colors.redAccent : Colors.green),
                          ],
                        ),
                        onTap: peer.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) =>
                          CallScreen.outgoing(targetUserId: peer, targetUserName: name,
                            targetUserAvatar: avatar, isVideoCall: callType == 'video'))),
                      );
                    },
                  );
                });
              },
            ),
          ),
        ],
      ),
    );
  }
  // ═══════════════════════════════════════════════════════════════════════
  // BOTTOM NAV: floating capsule, the active tab sits in a glowing circle
  // ═══════════════════════════════════════════════════════════════════════
  Widget _buildBottomNav() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final auth = context.watch<LumaAuthProvider>();
    context.watch<ChatProvider>(); // so the Chats badge updates live
    final avatar = auth.userPhotoUrl;

    final unreadChats = _allChats().where((c) => !_isArchived(c) && !_isMutedFor(c) && _unreadFor(c) > 0).length;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        child: Container(
          height: 70,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF15151A) : Colors.white,
            borderRadius: BorderRadius.circular(35),
            border: Border.all(color: isDark ? Colors.white.withOpacity(0.07) : Colors.black.withOpacity(0.05)),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(isDark ? 0.55 : 0.12), blurRadius: 22, offset: const Offset(0, 8)),
            ],
          ),
          child: Row(
            children: [
              _navItem(index: 0, icon: Icons.forum_rounded, label: 'Chats', badge: unreadChats),
              _navItem(index: 1, icon: Icons.motion_photos_on_rounded, label: 'Status', dot: _hasStatus(_myUid) == false && _statusTimes.isNotEmpty),
              _navItem(index: 2, icon: Icons.call_rounded, label: 'Calls'),
              _navItem(index: 3, icon: Icons.settings_rounded, label: 'Settings'),
              _profileNavItem(avatar),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem({required int index, required IconData icon, required String label, int badge = 0, bool dot = false}) {
    final theme = Theme.of(context);
    final selected = index == _bottomIndex;
    final primary = theme.colorScheme.primary;
    final idle = theme.colorScheme.onSurface.withOpacity(0.5);

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_bottomIndex != index) HapticFeedback.selectionClick();
          setState(() {
            _bottomIndex = index;
            _selectedChats.clear();
          });
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutBack,
                  width: selected ? 44 : 36,
                  height: selected ? 44 : 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: selected
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [primary, Color.lerp(primary, const Color(0xFFB45CFF), 0.5)!],
                          )
                        : null,
                    boxShadow: selected ? [BoxShadow(color: primary.withOpacity(0.45), blurRadius: 14, offset: const Offset(0, 4))] : null,
                  ),
                  child: Icon(icon, size: selected ? 24 : 23, color: selected ? Colors.white : idle),
                ),
                if (badge > 0)
                  Positioned(
                    top: -3,
                    right: -5,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 18),
                      height: 18,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF3B5C),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: theme.brightness == Brightness.dark ? const Color(0xFF15151A) : Colors.white, width: 1.5),
                      ),
                      child: Text(badge > 99 ? '99+' : '$badge', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                    ),
                  )
                else if (dot && !selected)
                  Positioned(
                    top: 2,
                    right: 0,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(color: primary, shape: BoxShape.circle, border: Border.all(color: theme.scaffoldBackgroundColor, width: 1.5)),
                    ),
                  ),
              ],
            ),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              style: TextStyle(fontSize: 10.5, fontWeight: selected ? FontWeight.w800 : FontWeight.w500, color: selected ? primary : idle),
              child: Padding(padding: const EdgeInsets.only(top: 2), child: Text(label)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _profileNavItem(String? avatar) {
    final theme = Theme.of(context);
    final idle = theme.colorScheme.onSurface.withOpacity(0.5);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.pushNamed(context, '/profile');
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              child: LumaAvatar(url: avatar, radius: 17, fallbackIcon: Icons.person, showRing: _hasStatus(_myUid)),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('Profile', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: idle)),
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // FAB (opens contacts screen)
  // ═══════════════════════════════════════════════════════════════════════
  Widget? _buildFAB() {
    if (_bottomIndex != 0 || _selectionMode) return null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2.0, right: 6.0),
      child: FloatingActionButton(
        backgroundColor: const Color(0xFF3390EC),
        foregroundColor: Colors.white,
        elevation: 4,
        shape: const CircleBorder(),
        onPressed: () {
          HapticFeedback.lightImpact();
          Navigator.push(context, MaterialPageRoute(builder: (_) => const ContactsScreen()));
        },
        child: const Icon(Icons.add_comment, size: 26),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // CHATS TAB & FOLDERS
  // ═══════════════════════════════════════════════════════════════════════
  Widget _buildChatsTab() {
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(begin: const Offset(0, -0.15), end: Offset.zero).animate(anim),
                child: child,
              ),
            ),
            child: _selectionMode ? _buildSelectionBar() : _buildChatsAppBar(),
          ),
          _buildFolderPills(),
          Expanded(child: _buildChatsList()),
        ],
      ),
    );
  }

  Widget _buildChatsAppBar() {
    final theme = Theme.of(context);
    final auth = context.watch<LumaAuthProvider>();
    final avatar = auth.userPhotoUrl;
    final isDark = theme.brightness == Brightness.dark;
    final archivedCount = _allChats().where(_isArchived).length;

    return Padding(
      key: const ValueKey('normal_bar'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => Navigator.pushNamed(context, '/profile'),
            child: LumaAvatar(url: avatar, radius: 20, fallbackIcon: Icons.person, showRing: _hasStatus(_myUid)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Luma Chat', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
          ),
          IconButton(
            icon: Icon(Icons.search, color: theme.colorScheme.onSurface),
            onPressed: () => Navigator.pushNamed(context, '/global_search'),
          ),
          PopupMenuButton<String>(
            color: isDark ? const Color(0xFF1F2C34) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            icon: Icon(Icons.more_vert, color: theme.colorScheme.onSurface),
            onSelected: (value) {
              if (value == 'new_channel') {
                Navigator.pushNamed(context, '/create_channel');
              } else if (value == 'archive') {
                _openArchived();
              } else if (value == 'settings') {
                setState(() => _bottomIndex = 2);
              } else if (value == 'starred') {
                Navigator.pushNamed(context, '/saved_messages');
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'new_channel', child: Text('New channel', style: TextStyle(fontSize: 15))),
              PopupMenuItem(value: 'archive', child: Text(archivedCount > 0 ? 'Archived chats ($archivedCount)' : 'Archived chats', style: const TextStyle(fontSize: 15))),
              const PopupMenuItem(value: 'starred', child: Text('Starred messages', style: TextStyle(fontSize: 15))),
              const PopupMenuItem(value: 'settings', child: Text('Settings', style: TextStyle(fontSize: 15))),
            ],
          ),
        ],
      ),
    );
  }

  /// Telegram-style selection bar shown after a long press.
  Widget _buildSelectionBar() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final chats = _selectedChatMaps();
    final count = _selectedChats.length;

    final allPinned = chats.isNotEmpty && chats.every((c) => c['is_pinned'] == true);
    final allMuted = chats.isNotEmpty && chats.every(_isMutedFor);

    // Block / unblock is only offered when exactly one direct chat is selected.
    String? blockTarget;
    var blockTargetBlocked = false;
    if (chats.length == 1 && (chats.first['type'] ?? 'direct') == 'direct') {
      final parts = List<String>.from(chats.first['participants'] ?? []);
      final other = parts.firstWhere((id) => id != _myUid, orElse: () => '');
      if (other.isNotEmpty) {
        blockTarget = other;
        blockTargetBlocked = _myBlockedUsers.contains(other);
      }
    }

    Widget action(IconData icon, String tip, VoidCallback onTap, {Color? color}) {
      return IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        icon: Icon(icon, color: color ?? theme.colorScheme.onSurface, size: 23),
        onPressed: onTap,
      );
    }

    return Container(
      key: const ValueKey('selection_bar'),
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2C34) : Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: primary.withOpacity(0.35)),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.10), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.close, color: theme.colorScheme.onSurface),
            onPressed: _clearSelection,
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(begin: const Offset(0, 0.4), end: Offset.zero).animate(anim),
                child: child,
              ),
            ),
            child: Text(
              '$count',
              key: ValueKey(count),
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: primary),
            ),
          ),
          const Spacer(),
          action(allPinned ? Icons.push_pin_outlined : Icons.push_pin, allPinned ? 'Unpin' : 'Pin', _bulkPin),
          action(allMuted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, allMuted ? 'Unmute' : 'Mute', _bulkMute),
          action(Icons.archive_outlined, 'Archive', _bulkArchive),
          action(Icons.delete_outline, 'Delete', _bulkDelete, color: Colors.red),
          PopupMenuButton<String>(
            color: isDark ? const Color(0xFF1F2C34) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            icon: Icon(Icons.more_vert, color: theme.colorScheme.onSurface),
            onSelected: (v) {
              if (v == 'folder') _addChatsToFolder(_selectedChats.toList());
              if (v == 'block' && blockTarget != null) _blockSelected(blockTarget, blockTargetBlocked);
              if (v == 'all') {
                final visibleIds = _visibleChats().map((c) => c['id'] as String).toList();
                setState(() => _selectedChats.addAll(visibleIds));
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'folder', child: Text('Add to folder')),
              if (blockTarget != null) PopupMenuItem(value: 'block', child: Text(blockTargetBlocked ? 'Unblock' : 'Block')),
              const PopupMenuItem(value: 'all', child: Text('Select all')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFolderPills() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    context.watch<ChatProvider>();
    final allCount = _allChats().where((c) => !_isArchived(c)).length;

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        children: [
          GestureDetector(
            onTap: () => setState(() => _folderIndex = 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: _folderIndex == 0 ? (isDark ? const Color(0xFF2A3A52) : const Color(0xFFE8EDF2)) : Colors.transparent,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('All Chats', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: theme.colorScheme.onSurface)),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: _folderIndex == 0 ? theme.colorScheme.primary : Colors.grey, borderRadius: BorderRadius.circular(10)),
                    child: Text('$allCount', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                  ),
                ],
              ),
            ),
          ),
          ...List.generate(_folders.length, (i) {
            final folder = _folders[i];
            final selected = _folderIndex == i + 1;
            final count = (folder['chatIds'] as List).length;

            return GestureDetector(
              onTap: () => setState(() => _folderIndex = i + 1),
              onLongPress: () => _editFolder(i),
              child: Container(
                margin: const EdgeInsets.only(left: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: selected ? (isDark ? const Color(0xFF2A3A52) : const Color(0xFFE8EDF2)) : Colors.transparent,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(folder['name'], style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: theme.colorScheme.onSurface)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: selected ? theme.colorScheme.primary : Colors.grey, borderRadius: BorderRadius.circular(10)),
                      child: Text('$count', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                    ),
                  ],
                ),
              ),
            );
          }),
          GestureDetector(
            onTap: _showCreateFolderDialog,
            child: Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1A1A1A) : const Color(0xFFF1F1F1),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(Icons.add, size: 20, color: theme.colorScheme.onSurface.withOpacity(0.6)),
            ),
          ),
        ],
      ),
    );
  }

  /// Chats shown in the current folder, excluding archived ones.
  List<Map<String, dynamic>> _visibleFrom(List<Map<String, dynamic>> all) {
    var visible = all;

    if (_folderIndex > 0 && _folderIndex - 1 < _folders.length) {
      final folder = _folders[_folderIndex - 1];
      final allowedIds = List<String>.from(folder['chatIds']);
      visible = visible.where((c) => allowedIds.contains(c['id'])).toList();
    }
    return visible.where((c) => !_isArchived(c)).toList();
  }

  List<Map<String, dynamic>> _visibleChats() => _visibleFrom(_allChats());

  Widget _buildChatsList() {
    final theme = Theme.of(context);
    return Consumer<ChatProvider>(
      builder: (context, chatProvider, _) {
        final List<Map<String, dynamic>> all = chatProvider.chats.isNotEmpty ? chatProvider.chats : _cachedChats;

        // Saved copy: a loaded list replaces it; while loading (or offline) the saved copy is shown.
        if (chatProvider.chats.isNotEmpty) _scheduleSaveChats(chatProvider.chats);
        if (chatProvider.isLoading && all.isEmpty) {
          return Center(child: CircularProgressIndicator(color: theme.colorScheme.primary));
        }

        final visible = _visibleFrom(all);

        if (visible.isEmpty) return _buildEmptyState();
        return ListView.builder(
          padding: const EdgeInsets.only(top: 4, bottom: 110),
          itemCount: visible.length,
          itemBuilder: (context, i) => _buildChatTile(visible[i]),
        );
      },
    );
  }

  Widget _buildEmptyState() {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.chat_bubble_outline, size: 72, color: theme.colorScheme.onSurface.withOpacity(0.15)),
            const SizedBox(height: 16),
            Text('No chats yet', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text('Start a conversation by tapping the chat button.', textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.5))),
          ],
        ),
      ),
    );
  }

  Widget _unreadBadge(int unread, bool muted) {
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: muted ? const Color(0xFF8696A0) : const Color(0xFF25D366),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        unread > 999 ? '999+' : '$unread',
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.black),
      ),
    );
  }

  Widget _buildChatTile(Map<String, dynamic> chat, {bool archivedView = false}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final chatId = chat['id'] as String? ?? '';
    final chatType = chat['type'] as String? ?? 'direct';
    final isGroup = chatType == 'group';
    final isChannel = chatType == 'channel';
    final isBot = chatType == 'bot' || chat['is_bot'] == true;
    final isDirect = chatType == 'direct';
    final myUid = _myUid;

    String name;
    String? avatar;
    String? otherUserId;
    bool isPremium = false;

    if (isDirect) {
      final participants = List<String>.from(chat['participants'] ?? []);
      otherUserId = participants.firstWhere((id) => id != myUid, orElse: () => '');
      if (otherUserId.isNotEmpty && !_userCache.containsKey(otherUserId)) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _fetchOtherUser(otherUserId!));
      }
      final cached = otherUserId.isNotEmpty ? _userCache[otherUserId] : null;
      name = cached?['display_name'] ?? 'Loading...';
      avatar = cached?['avatar_url'];
      isPremium = cached?['is_premium'] == true;
    } else {
      name = (chat['name'] ?? chat['title'] ?? 'Unknown') as String;
      avatar = chat['avatar_url'] as String?;
    }

    // Channel unread counts are fetched against this device's read pointer
    {
      final stamp = _lastMs(chat);
      if (_channelUnreadStamp[chatId] != stamp) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _refreshChannelUnread(chatId, stamp));
      }
    }

    final lastMessage = chat['last_message'] ?? '';
    final unread = _unreadFor(chat);
    final isPinned = chat['is_pinned'] == true;
    final isArchived = _isArchived(chat);
    final isMuted = _isMutedFor(chat);
    final isBlockedByMe = isDirect && otherUserId != null && otherUserId.isNotEmpty && _myBlockedUsers.contains(otherUserId);
    final isSelected = !archivedView && _selectedChats.contains(chatId);
    final hasStatus = isDirect && otherUserId != null && _hasStatus(otherUserId);
    final isOnline = isDirect && otherUserId != null && _isUserOnline(_userCache[otherUserId]);

    final isSticker = lastMessage.toString().toLowerCase().contains('sticker');
    final previewText = isBlockedByMe ? 'Blocked' : isSticker ? '🌟 Sticker' : lastMessage.toString();

    final tile = InkWell(
      onTap: () {
        if (_selectionMode && !archivedView) {
          _toggleSelect(chatId);
        } else {
          _openChat(
            chatId: chatId,
            name: name,
            avatar: avatar,
            isGroup: isGroup,
            isChannel: isChannel,
            otherUserId: otherUserId,
          );
        }
      },
      onLongPress: archivedView
          ? null
          : () {
              HapticFeedback.mediumImpact();
              _toggleSelect(chatId);
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        color: isSelected ? theme.colorScheme.primary.withOpacity(isDark ? 0.22 : 0.12) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Stack(
              children: [
                GestureDetector(
                  // tapping a picture with a status ring opens the Status tab
                  onTap: hasStatus && !_selectionMode && !archivedView
                      ? () {
                          HapticFeedback.selectionClick();
                          setState(() => _bottomIndex = 1);
                        }
                      : null,
                  child: LumaAvatar(
                    url: avatar,
                    radius: 28,
                    showRing: hasStatus,
                    fallbackIcon: isChannel ? Icons.campaign : isGroup ? Icons.group : isBot ? Icons.smart_toy : Icons.person,
                  ),
                ),
                if (isOnline && !isSelected)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: const Color(0xFF25D366),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isDark ? Colors.black : Colors.white,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                if (isSelected)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: isDark ? const Color(0xFF000000) : Colors.white, width: 2),
                      ),
                      child: const Icon(Icons.check, size: 13, color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: unread > 0 ? FontWeight.w700 : FontWeight.w500, color: theme.colorScheme.onSurface))),
                      if (isPremium) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.stars, size: 16, color: Color(0xFFD4A73A)),
                      ],
                      if (isMuted) ...[const SizedBox(width: 4), Icon(Icons.notifications_off, size: 14, color: theme.colorScheme.onSurface.withOpacity(0.4))],
                      if (isPinned) ...[const SizedBox(width: 4), Icon(Icons.push_pin, size: 14, color: theme.colorScheme.onSurface.withOpacity(0.4))],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(previewText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: unread > 0 ? theme.colorScheme.onSurface.withOpacity(0.8) : theme.colorScheme.onSurface.withOpacity(0.55))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_formatChatTime(chat['last_message_at']), style: TextStyle(fontSize: 12, color: unread > 0 && !isMuted ? const Color(0xFF25D366) : theme.colorScheme.onSurface.withOpacity(0.4))),
                if (unread > 0) ...[
                  const SizedBox(height: 4),
                  _unreadBadge(unread, isMuted),
                ],
              ],
            ),
          ],
        ),
      ),
    );

    return Slidable(
      key: ValueKey('${archivedView ? 'a_' : ''}$chatId'),
      enabled: !_selectionMode,
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: archivedView ? 0.3 : 0.5,
        children: archivedView
            ? [
                SlidableAction(
                  onPressed: (_) => _setArchived([chatId], false),
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: Colors.white,
                  icon: Icons.unarchive_outlined,
                  label: 'Unarchive',
                ),
              ]
            : [
                SlidableAction(
                  onPressed: (_) => _addChatToFolder(chatId),
                  backgroundColor: const Color(0xFF4FAE4F),
                  foregroundColor: Colors.white,
                  icon: Icons.folder,
                  label: 'Folder',
                ),
                SlidableAction(
                  onPressed: (_) => _setArchived([chatId], !isArchived),
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: Colors.white,
                  icon: Icons.archive_outlined,
                  label: 'Archive',
                ),
              ],
      ),
      child: tile,
    );
  }
}
