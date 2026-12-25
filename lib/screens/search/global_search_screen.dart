import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../providers/settings_provider.dart';
import '../../utils/verified_badge.dart';
import '../../services/online_status_service.dart';
import '../chat/chat_screen.dart';
import '../chat/group_chat_screen.dart';

class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({super.key});

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  String _myUid = '';

  // ── Data sources (all searched locally = no Firestore composite indexes) ──
  List<Map<String, dynamic>> _allUsers = [];
  Map<String, Map<String, dynamic>> _usersById = {};
  List<Map<String, dynamic>> _myChats = [];
  List<Map<String, dynamic>> _publicChats = []; // every group/channel (lazy)
  bool _publicLoaded = false;
  bool _publicLoading = false;

  // ── Results ──
  List<Map<String, dynamic>> _chatResults = []; // chats/groups/channels I'm in
  List<Map<String, dynamic>> _userResults = []; // people I have no chat with
  List<Map<String, dynamic>> _discoverResults = []; // groups/channels to join

  bool _usersFailed = false;
  bool _usersLoaded = false;

  List<String> _recentSearches = [];
  final String _recentSearchesKey = 'global_search_recent';
  StreamSubscription? _usersSub;
  StreamSubscription? _chatsSub;
  StreamSubscription? _privacySub;
  Map<String, Map<String, dynamic>> _privacyByUserId = {};
  Map<String, bool> _onlineStatus = {};
  Timer? _debounce;
  SettingsProvider? _settingsProvider;

  @override
  void initState() {
    super.initState();
    final auth = Provider.of<LumaAuthProvider>(context, listen: false);
    _myUid = auth.user?.uid ?? auth.mockUserId ?? '';
    _settingsProvider = Provider.of<SettingsProvider>(context, listen: false)
      ..addListener(_onSettingsChanged);
    _loadRecentSearches();
    _subscribe();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _usersSub?.cancel();
    _chatsSub?.cancel();
    _privacySub?.cancel();
    _settingsProvider?.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted && _searchController.text.trim().isNotEmpty) _runLocalSearch();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // RECENT SEARCHES
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _loadRecentSearches() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _recentSearches = prefs.getStringList(_recentSearchesKey) ?? [];
    });
  }

  Future<void> _saveRecentSearches() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_recentSearchesKey, _recentSearches);
  }

  Future<void> _addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      _recentSearches.remove(trimmed);
      _recentSearches.insert(0, trimmed);
      if (_recentSearches.length > 10) {
        _recentSearches = _recentSearches.sublist(0, 10);
      }
    });
    await _saveRecentSearches();
  }

  Future<void> _clearRecentSearches() async {
    setState(() => _recentSearches.clear());
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_recentSearchesKey);
  }

  Future<void> _removeRecentSearch(String query) async {
    setState(() => _recentSearches.remove(query));
    await _saveRecentSearches();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // LIVE DATA (users + my chats)
  // ═══════════════════════════════════════════════════════════════════════
  void _subscribe() {
    _usersSub?.cancel();
    _chatsSub?.cancel();
    setState(() => _usersFailed = false);

    _privacySub = FirebaseFirestore.instance
        .collection('user_settings')
        .snapshots()
        .listen((snapshot) {
      if (!mounted) return;
      _privacyByUserId = {
        for (final doc in snapshot.docs) doc.id: doc.data(),
      };
      _runLocalSearch();
    }, onError: (e) {
      debugPrint('Search: privacy settings stream error: $e');
    });

    _usersSub = FirebaseFirestore.instance
        .collection('users')
        .snapshots()
        .listen((snapshot) {
      if (!mounted) return;
      final online = <String, bool>{};
      final list = <Map<String, dynamic>>[];
      final byId = <String, Map<String, dynamic>>{};
      for (final doc in snapshot.docs) {
        final data = doc.data();
        data['id'] = doc.id;
        list.add(data);
        byId[doc.id] = data;
        online[doc.id] =
            OnlineStatusService.isUserOnline(data['last_seen'] as Timestamp?);
      }
      setState(() {
        _allUsers = list;
        _usersById = byId;
        _onlineStatus = online;
        _usersLoaded = true;
        _usersFailed = false;
      });
      _runLocalSearch();
    }, onError: (e) {
      debugPrint('Search: users stream error: $e');
      if (!mounted) return;
      setState(() => _usersFailed = true);
    });

    if (_myUid.isNotEmpty) {
      _chatsSub = FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: _myUid)
          .snapshots()
          .listen((snap) {
        if (!mounted) return;
        _myChats = snap.docs
            .map((d) => <String, dynamic>{'id': d.id, ...d.data()})
            .toList();
        _runLocalSearch();
      }, onError: (e) {
        debugPrint('Search: chats stream error: $e');
      });
    }
  }

  /// Loads every group/channel once (single-field query → no index needed).
  Future<void> _loadPublicChats() async {
    if (_publicLoaded || _publicLoading) return;
    _publicLoading = true;
    final found = <Map<String, dynamic>>[];
    for (final type in const ['group', 'channel']) {
      try {
        final snap = await FirebaseFirestore.instance
            .collection('chats')
            .where('type', isEqualTo: type)
            .limit(500)
            .get();
        for (final d in snap.docs) {
          found.add(<String, dynamic>{'id': d.id, ...d.data()});
        }
      } catch (e) {
        // One failing type must not break the whole search.
        debugPrint('Search: could not load public $type chats: $e');
      }
    }
    _publicChats = found;
    _publicLoaded = true;
    _publicLoading = false;
    if (mounted) _runLocalSearch();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // SEARCH (all matching is done locally, case-insensitive)
  // ═══════════════════════════════════════════════════════════════════════
  String get _query {
    var q = _searchController.text.trim();
    if (q.startsWith('@')) q = q.substring(1);
    return q.toLowerCase();
  }

  /// 0 = no match, 3 = starts with, 2 = a word starts with, 1 = contains.
  int _score(String q, Iterable<dynamic> fields) {
    var best = 0;
    for (final f in fields) {
      if (f == null) continue;
      var s = f.toString().toLowerCase();
      if (s.startsWith('@')) s = s.substring(1);
      if (s.isEmpty) continue;
      int sc = 0;
      if (s.startsWith(q)) {
        sc = 3;
      } else if (s.contains(' $q')) {
        sc = 2;
      } else if (s.contains(q)) {
        sc = 1;
      }
      if (sc > best) best = sc;
    }
    return best;
  }

  int _scoreUser(String q, Map<String, dynamic> u, {bool respectDiscoverability = false}) {
    final privacy = respectDiscoverability
        ? (_privacyByUserId[u['id']?.toString() ?? ''] ?? const <String, dynamic>{})
        : const <String, dynamic>{};
    final username = privacy['find_by_username'] == false ? null : u['username'];
    var s = _score(q, [username, u['display_name'], u['name']]);
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    if (privacy['find_by_phone'] != false && s == 0 && digits.length >= 4) {
      final phone =
          (u['phone_number'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
      if (phone.isNotEmpty && phone.contains(digits)) s = 1;
    }
    return s;
  }

  int _ms(Map<String, dynamic> c) {
    for (final k in const ['last_message_at', 'updated_at', 'created_at']) {
      final v = c[k];
      if (v is Timestamp) return v.millisecondsSinceEpoch;
    }
    return 0;
  }

  void _onSearchChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    if (_query.isEmpty) {
      setState(() {
        _chatResults = [];
        _userResults = [];
        _discoverResults = [];
      });
      return;
    }
    _runLocalSearch(); // instant for users + my chats
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!_publicLoaded) _loadPublicChats();
    });
  }

  void _runLocalSearch() {
    if (!mounted) return;
    final q = _query;
    if (q.isEmpty) {
      setState(() {
        _chatResults = [];
        _userResults = [];
        _discoverResults = [];
      });
      return;
    }

    // ── 1. Chats I'm already in (direct + groups + channels) ──
    final scoredChats = <MapEntry<int, Map<String, dynamic>>>[];
    final usersWithChat = <String>{};
    final seenDirectUsers = <String>{};

    for (final c in _myChats) {
      final type = (c['type'] as String?) ?? 'direct';
      if (type == 'direct' || type == 'bot') {
        final parts = List<String>.from(c['participants'] ?? const []);
        final other = parts.firstWhere((id) => id != _myUid, orElse: () => '');
        if (other.isEmpty) continue;
        usersWithChat.add(other);
        if (!seenDirectUsers.add(other)) continue;
        final u = _usersById[other];
        if (u == null) continue;
        final s = _scoreUser(q, u);
        if (s == 0) continue;
        scoredChats.add(MapEntry(s, {
          'id': c['id'],
          'type': 'direct',
          'name': u['display_name'] ?? u['username'] ?? 'Chat',
          'avatar': u['avatar_url'],
          'otherUserId': other,
          'email': u['email'],
          'subtitle': u['username'] != null && '${u['username']}'.isNotEmpty
              ? '@${u['username']}'
              : '${c['last_message'] ?? ''}',
          'last': _ms(c),
        }));
      } else {
        final name = (c['name'] ?? c['title'] ?? '').toString();
        final s = _score(q, [name]);
        if (s == 0) continue;
        final members = c['member_count'] ?? (c['participants'] as List?)?.length ?? 0;
        scoredChats.add(MapEntry(s, {
          'id': c['id'],
          'type': type,
          'name': name.isEmpty ? 'Unknown' : name,
          'avatar': c['avatar_url'],
          'otherUserId': null,
          'subtitle': '$members ${type == 'channel' ? 'subscriber' : 'member'}${members == 1 ? '' : 's'}',
          'last': _ms(c),
        }));
      }
    }
    scoredChats.sort((a, b) {
      final byScore = b.key.compareTo(a.key);
      return byScore != 0 ? byScore : (b.value['last'] as int).compareTo(a.value['last'] as int);
    });

    // ── 2. People (username OR name) I don't have a chat with yet ──
    final scoredUsers = <MapEntry<int, Map<String, dynamic>>>[];
    for (final u in _allUsers) {
      final id = u['id'] as String;
      if (id == _myUid || usersWithChat.contains(id)) continue;
      final s = _scoreUser(q, u, respectDiscoverability: true);
      if (s > 0) scoredUsers.add(MapEntry(s, u));
    }
    scoredUsers.sort((a, b) {
      final byScore = b.key.compareTo(a.key);
      if (byScore != 0) return byScore;
      return '${a.value['display_name'] ?? a.value['username'] ?? ''}'
          .toLowerCase()
          .compareTo('${b.value['display_name'] ?? b.value['username'] ?? ''}'.toLowerCase());
    });

    // ── 3. Groups / channels I'm not in yet ──
    final myChatIds = _myChats.map((c) => c['id']).toSet();
    final scoredPublic = <MapEntry<int, Map<String, dynamic>>>[];
    for (final c in _publicChats) {
      if (myChatIds.contains(c['id'])) continue;
      if (List.from(c['participants'] ?? const []).contains(_myUid)) continue;
      if (c['is_private'] == true) continue;
      final s = _score(q, [c['name'], c['username']]);
      if (s > 0) scoredPublic.add(MapEntry(s, c));
    }
    scoredPublic.sort((a, b) => b.key.compareTo(a.key));

    setState(() {
      _chatResults = scoredChats.take(30).map((e) => e.value).toList();
      _userResults = scoredUsers.take(30).map((e) => e.value).toList();
      _discoverResults = scoredPublic.take(20).map((e) => e.value).toList();
    });
  }

  // ═══════════════════════════════════════════════════════════════════════
  // ACTIONS
  // ═══════════════════════════════════════════════════════════════════════
  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _openDirect({
    required String chatId,
    required String name,
    required String? avatar,
    required String otherUserId,
  }) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          chatId: chatId,
          chatName: name,
          chatAvatar: avatar,
          otherUserId: otherUserId,
        ),
      ),
    );
  }

  Future<void> _openGroup(String id, String name, String? avatar) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupChatScreen(chatId: id, chatName: name, chatAvatar: avatar),
      ),
    );
  }

  Future<void> _openChannel(String id, String name) async {
    await Navigator.pushNamed(
      context,
      '/channel',
      arguments: {'channelId': id, 'channelName': name},
    );
  }

  /// Tap on a chat/group/channel I'm already in.
  Future<void> _openExisting(Map<String, dynamic> item) async {
    HapticFeedback.selectionClick();
    _addRecentSearch(_searchController.text);
    final type = item['type'] as String;
    final id = item['id'] as String;
    final name = item['name'] as String;
    final avatar = item['avatar'] as String?;
    if (type == 'channel') {
      await _openChannel(id, name);
    } else if (type == 'group') {
      await _openGroup(id, name, avatar);
    } else {
      await _openDirect(
        chatId: id,
        name: name,
        avatar: avatar,
        otherUserId: item['otherUserId'] as String,
      );
    }
  }

  Future<void> _startChat(Map<String, dynamic> user) async {
    if (_myUid.isEmpty) {
      _toast('Could not start chat');
      return;
    }
    HapticFeedback.selectionClick();
    _addRecentSearch(_searchController.text);

    final targetUserId = user['id'] as String;
    final name = (user['display_name'] ?? user['username'] ?? 'Chat').toString();
    final avatar = user['avatar_url'] as String?;

    try {
      // Reuse an existing direct chat (uses the already-loaded list, no index)
      for (final c in _myChats) {
        if ((c['type'] ?? 'direct') != 'direct') continue;
        final parts = List<String>.from(c['participants'] ?? const []);
        if (parts.contains(targetUserId)) {
          if (!mounted) return;
          await _openDirect(
            chatId: c['id'] as String,
            name: name,
            avatar: avatar,
            otherUserId: targetUserId,
          );
          return;
        }
      }

      final firestore = FirebaseFirestore.instance;
      final chatRef = firestore.collection('chats').doc();
      await chatRef.set({
        'id': chatRef.id,
        'name': null,
        'type': 'direct',
        'participants': [_myUid, targetUserId],
        'participants_data': {
          _myUid: {'role': 'member', 'joined_at': FieldValue.serverTimestamp()},
          targetUserId: {'role': 'member', 'joined_at': FieldValue.serverTimestamp()},
        },
        'created_by': _myUid,
        'created_at': FieldValue.serverTimestamp(),
        'updated_at': FieldValue.serverTimestamp(),
        'last_message_at': FieldValue.serverTimestamp(),
      });

      if (!mounted) return;
      await _openDirect(
        chatId: chatRef.id,
        name: name,
        avatar: avatar,
        otherUserId: targetUserId,
      );
    } catch (e) {
      debugPrint('Start chat error: $e');
      _toast('Could not start chat');
    }
  }

  Future<void> _join(Map<String, dynamic> item, {required bool isGroup}) async {
    if (_myUid.isEmpty) return;
    HapticFeedback.selectionClick();
    final id = item['id'] as String;
    final name = (item['name'] ?? (isGroup ? 'group' : 'channel')).toString();
    final avatar = item['avatar_url'] as String?;

    try {
      final firestore = FirebaseFirestore.instance;
      await firestore.collection('chats').doc(id).update({
        'participants': FieldValue.arrayUnion([_myUid]),
        'participants_data.$_myUid': {
          'role': isGroup ? 'member' : 'subscriber',
          'joined_at': FieldValue.serverTimestamp(),
        },
        'member_count': FieldValue.increment(1),
      });

      if (isGroup) {
        await firestore.collection('chats').doc(id).collection('messages').add({
          'type': 'system',
          'content': 'A new member joined',
          'created_at': FieldValue.serverTimestamp(),
        });
      }

      if (!mounted) return;
      _toast(isGroup ? 'Joined $name' : 'Subscribed to $name');
      _addRecentSearch(_searchController.text);
      if (isGroup) {
        await _openGroup(id, name, avatar);
      } else {
        await _openChannel(id, name);
      }
    } catch (e) {
      debugPrint('Join error: $e');
      _toast(isGroup ? 'Could not join' : 'Could not subscribe');
    }
  }

  void _viewPublicProfile(Map<String, dynamic> user) {
    _addRecentSearch(_searchController.text);
    Navigator.pushNamed(
      context,
      '/public_profile',
      arguments: {
        'userId': user['id'],
        'username': user['username'],
        'display_name': user['display_name'],
        'avatar_url': user['avatar_url'],
        'avatarUrl': user['avatar_url'],
        'bio': user['bio'],
      },
    );
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _chatResults = [];
      _userResults = [];
      _discoverResults = [];
    });
  }

  bool _isUserOnline(String userId) => _onlineStatus[userId] ?? false;

  // ═══════════════════════════════════════════════════════════════════════
  // BUILD (Telegram Style)
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackgroundColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: theme.colorScheme.onSurface),
          onPressed: () => Navigator.pop(context),
        ),
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Container(
            height: 40,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1A1A1A) : const Color(0xFFF1F1F1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              autofocus: true,
              textInputAction: TextInputAction.search,
              style: TextStyle(
                color: theme.colorScheme.onSurface,
                fontSize: 16,
              ),
              onChanged: _onSearchChanged,
              onSubmitted: (v) => _addRecentSearch(v),
              decoration: InputDecoration(
                hintText: 'Search chats, people, groups, channels',
                hintStyle: TextStyle(
                  color: theme.colorScheme.onSurface.withOpacity(0.5),
                  fontSize: 16,
                ),
                prefixIcon: Icon(Icons.search,
                    size: 20,
                    color: theme.colorScheme.onSurface.withOpacity(0.5)),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: Icon(Icons.close,
                            size: 18,
                            color: theme.colorScheme.onSurface.withOpacity(0.5)),
                        onPressed: _clearSearch,
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: _buildBody(theme),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    final hasQuery = _query.isNotEmpty;

    // Empty state (no query)
    if (!hasQuery) return _buildEmptyState(theme);

    // Users stream failed (e.g. no network / permission) and nothing loaded
    if (_usersFailed && !_usersLoaded) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.error_outline,
                  size: 48, color: theme.colorScheme.error.withOpacity(0.7)),
              const SizedBox(height: 16),
              Text(
                'Search failed. Try again.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withOpacity(0.6),
                ),
              ),
              const SizedBox(height: 20),
              TextButton.icon(
                onPressed: () {
                  _subscribe();
                  _publicLoaded = false;
                  _loadPublicChats();
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final nothing = _chatResults.isEmpty &&
        _userResults.isEmpty &&
        _discoverResults.isEmpty;

    // Still loading the very first data
    if (nothing && (!_usersLoaded || _publicLoading)) {
      return Center(
        child: CircularProgressIndicator(color: theme.colorScheme.primary),
      );
    }

    // No results
    if (nothing) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.person_search_outlined,
                  size: 60,
                  color: theme.colorScheme.onSurface.withOpacity(0.2)),
              const SizedBox(height: 16),
              Text(
                'No results found',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                'Try a different name or username',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withOpacity(0.5),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Results
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (_chatResults.isNotEmpty) ...[
          _sectionHeader(theme, 'YOUR CHATS'),
          ..._chatResults.map((c) => _chatTile(theme, c)),
        ],
        if (_userResults.isNotEmpty) ...[
          _sectionHeader(theme, 'PEOPLE'),
          ..._userResults.map((u) => _userTile(theme, u)),
        ],
        if (_discoverResults.isNotEmpty) ...[
          _sectionHeader(theme, 'GROUPS & CHANNELS'),
          ..._discoverResults.map((c) =>
              _discoverTile(theme, c, isGroup: c['type'] != 'channel')),
        ],
        if (_publicLoading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
      ],
    );
  }

  Widget _sectionHeader(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurface.withOpacity(0.55),
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  Widget _avatar(ThemeData theme, String? url, String fallbackText,
      {IconData? icon, bool online = false}) {
    final hasUrl = url != null && url.isNotEmpty;
    return Stack(
      children: [
        CircleAvatar(
          radius: 24,
          backgroundColor: theme.colorScheme.primary.withOpacity(0.15),
          backgroundImage: hasUrl ? NetworkImage(url) : null,
          child: hasUrl
              ? null
              : (icon != null
                  ? Icon(icon, color: theme.colorScheme.primary, size: 24)
                  : Text(
                      fallbackText.isNotEmpty ? fallbackText[0].toUpperCase() : '?',
                      style: TextStyle(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                        fontSize: 18,
                      ),
                    )),
        ),
        if (online)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: const Color(0xFF4FAE4F),
                shape: BoxShape.circle,
                border: Border.all(color: theme.scaffoldBackgroundColor, width: 2),
              ),
            ),
          ),
      ],
    );
  }

  /// A chat / group / channel I already have — tap to enter.
  Widget _chatTile(ThemeData theme, Map<String, dynamic> item) {
    final type = item['type'] as String;
    final name = item['name'] as String;
    final isDirect = type == 'direct';
    final otherId = item['otherUserId'] as String?;

    return ListTile(
      onTap: () => _openExisting(item),
      leading: _avatar(
        theme,
        item['avatar'] as String?,
        name,
        icon: isDirect ? null : (type == 'channel' ? Icons.campaign : Icons.group),
        online: isDirect && otherId != null && _isUserOnline(otherId),
      ),
      title: isDirect
          ? VerifiedUsername(
              username: name,
              email: item['email'] as String?,
              style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15),
              badgeSize: 14,
              spacing: 4,
            )
          : Row(
              children: [
                Icon(
                  type == 'channel' ? Icons.campaign : Icons.group,
                  size: 15,
                  color: theme.colorScheme.onSurface.withOpacity(0.55),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15),
                  ),
                ),
              ],
            ),
      subtitle: Text(
        item['subtitle'] as String? ?? '',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: theme.colorScheme.onSurface.withOpacity(0.55),
          fontSize: 13,
        ),
      ),
    );
  }

  /// A person I have no chat with yet — tap to start one.
  Widget _userTile(ThemeData theme, Map<String, dynamic> user) {
    final userId = user['id'] as String? ?? '';
    final username = user['username'] as String? ?? '';
    final displayName = (user['display_name'] as String?)?.trim().isNotEmpty == true
        ? user['display_name'] as String
        : (username.isNotEmpty ? username : 'Unknown');
    final bio = user['bio'] as String?;
    final email = user['email'] as String?;

    final sub = username.isNotEmpty
        ? (bio != null && bio.isNotEmpty ? '@$username • $bio' : '@$username')
        : (bio ?? '');

    return ListTile(
      onTap: () => _startChat(user),
      leading: _avatar(theme, user['avatar_url'] as String?, displayName,
          online: _isUserOnline(userId)),
      title: VerifiedUsername(
        username: displayName,
        email: email,
        style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15),
        badgeSize: 14,
        spacing: 4,
      ),
      subtitle: Text(
        sub,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: theme.colorScheme.onSurface.withOpacity(0.55),
          fontSize: 13,
        ),
      ),

    );
  }

  /// A group / channel I'm not in yet — Join / Subscribe.
  Widget _discoverTile(ThemeData theme, Map<String, dynamic> item,
      {required bool isGroup}) {
    final name = (item['name'] ?? 'Unknown').toString();
    final description = (item['description'] ?? '').toString();
    final memberCount =
        item['member_count'] ?? (item['participants'] as List?)?.length ?? 0;
    final noun = isGroup ? 'member' : 'subscriber';
    final countText = '$memberCount $noun${memberCount == 1 ? '' : 's'}';

    return ListTile(
      leading: _avatar(theme, item['avatar_url'] as String?, name,
          icon: isGroup ? Icons.group : Icons.campaign),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withOpacity(0.15),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              isGroup ? 'GROUP' : 'CHANNEL',
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary,
                letterSpacing: 0.5,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      subtitle: Text(
        description.isNotEmpty ? '$countText • $description' : countText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: theme.colorScheme.onSurface.withOpacity(0.55),
          fontSize: 13,
        ),
      ),
      trailing: TextButton(
        onPressed: () => _join(item, isGroup: isGroup),
        style: TextButton.styleFrom(
          foregroundColor: theme.colorScheme.primary,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        child: Text(isGroup ? 'Join' : 'Subscribe'),
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      children: [
        if (_recentSearches.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'RECENT',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface.withOpacity(0.55),
                    letterSpacing: 0.6,
                  ),
                ),
                TextButton(
                  onPressed: _clearRecentSearches,
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.primary,
                    textStyle: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  child: const Text('Clear all'),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _recentSearches.map((search) {
              return GestureDetector(
                onTap: () {
                  _searchController.text = search;
                  _searchController.selection = TextSelection.fromPosition(
                      TextPosition(offset: search.length));
                  _onSearchChanged(search);
                },
                onLongPress: () => _removeRecentSearch(search),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurface.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.history,
                          size: 14,
                          color: theme.colorScheme.onSurface.withOpacity(0.45)),
                      const SizedBox(width: 6),
                      Text(
                        search,
                        style: TextStyle(
                          color: theme.colorScheme.onSurface.withOpacity(0.75),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 32),
        ],
        Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                Icon(Icons.search,
                    size: 60,
                    color: theme.colorScheme.onSurface.withOpacity(0.15)),
                const SizedBox(height: 16),
                Text(
                  'Search your chats, people, groups and channels',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface.withOpacity(0.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
