import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:uuid/uuid.dart';
import '../services/premium_access.dart';

class ChatProvider extends ChangeNotifier {
  final firebase_auth.FirebaseAuth _auth = firebase_auth.FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  List<Map<String, dynamic>> _chats = [];
  List<Map<String, dynamic>> _contacts = [];
  List<String> _blockedUsers = [];
  bool _isLoading = false;
  String? _error;
  StreamSubscription? _chatsSubscription;
  String? _currentUserId;

  // OFFLINE: True when the current chat list came from the local cache
  // (i.e. Firestore couldn't reach the server). Used to show an "offline" banner.
  bool _isFromCache = false;
  bool get isFromCache => _isFromCache;

  List<Map<String, dynamic>> get chats => _chats;
  List<Map<String, dynamic>> get contacts => _contacts;
  List<String> get blockedUsers => _blockedUsers;
  bool get isLoading => _isLoading;
  String? get error => _error;

  ChatProvider() {
    _init();
  }

  Future<void> _init() async {
    _currentUserId = _auth.currentUser?.uid;
    if (_currentUserId != null) {
      await _loadBlockedUsers();
      await loadChats();
      _subscribeToChats();
    }
  }

  Future<void> setMockUser(String mockUserId) async {
    _currentUserId = mockUserId;
    await _loadBlockedUsers();
    await loadChats();
    _subscribeToChats();
    notifyListeners();
  }

  String? get currentUserId => _currentUserId;

  Future<void> _loadBlockedUsers() async {
    try {
      // OFFLINE: Try cache first so the app opens instantly with no network.
      // Then refresh from server in the background; ignore errors (we're offline).
      try {
        final cached = await _firestore
            .collection('users')
            .doc(_currentUserId)
            .get(const GetOptions(source: Source.cache));
        if (cached.exists) {
          _blockedUsers =
              List<String>.from(cached.data()?['blocked_users'] ?? []);
          notifyListeners();
        }
      } catch (_) {}

      final doc =
          await _firestore.collection('users').doc(_currentUserId).get();
      if (doc.exists) {
        final data = doc.data()!;
        _blockedUsers = List<String>.from(data['blocked_users'] ?? []);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Load blocked users error: $e');
    }
  }

  bool isBlocked(String userId) => _blockedUsers.contains(userId);

  Future<void> blockUser(String userId) async {
    if (_currentUserId == null) return;
    try {
      await _firestore.collection('users').doc(_currentUserId).set({
        'blocked_users': FieldValue.arrayUnion([userId]),
      }, SetOptions(merge: true));
      _blockedUsers.add(userId);
      notifyListeners();
    } catch (e) {
      _error = 'Failed to block user: $e';
      notifyListeners();
    }
  }

  Future<void> unblockUser(String userId) async {
    if (_currentUserId == null) return;
    try {
      await _firestore.collection('users').doc(_currentUserId).set({
        'blocked_users': FieldValue.arrayRemove([userId]),
      }, SetOptions(merge: true));
      _blockedUsers.remove(userId);
      notifyListeners();
    } catch (e) {
      _error = 'Failed to unblock user: $e';
      notifyListeners();
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // LOAD ALL CHATS: private + groups + channels
  // ═══════════════════════════════════════════════════════════════════════════
  Future<void> loadChats() async {
    _setLoading(true);
    _error = null;

    try {
      final userId = _currentUserId;
      if (userId == null) {
        _setLoading(false);
        return;
      }

      // FIX: Removed .orderBy('last_message_at') because Firestore silently
      // drops any doc whose orderBy field is still a pending serverTimestamp.
      // We sort client-side instead.
      //
      // OFFLINE: Try cache first. If the server is unreachable, this returns
      // cached chats instantly instead of throwing. We still get fresh data
      // when the stream (below) fires a server update.
      QuerySnapshot<Map<String, dynamic>> snapshot;
      try {
        snapshot = await _firestore
            .collection('chats')
            .where('participants', arrayContains: userId)
            .get(const GetOptions(source: Source.cache));
        // OFFLINE: If cache is empty, fall through to server attempt below.
        if (snapshot.docs.isEmpty) {
          snapshot = await _firestore
              .collection('chats')
              .where('participants', arrayContains: userId)
              .get();
          _isFromCache = false;
        } else {
          _isFromCache = true;
        }
      } catch (_) {
        // No cache available (first launch offline) -> try server, let it fail.
        snapshot = await _firestore
            .collection('chats')
            .where('participants', arrayContains: userId)
            .get();
        _isFromCache = false;
      }

      // Fire all unread-count queries in parallel (much faster than sequential)
      final unreadFutures = <String, Future<int>>{};
      for (final doc in snapshot.docs) {
        unreadFutures[doc.id] = _getUnreadCount(doc.id, userId);
      }

      final List<Map<String, dynamic>> formattedChats = [];

      for (final doc in snapshot.docs) {
        final chat = doc.data();
        final chatId = doc.id;
        final chatType = chat['type'] as String? ?? 'direct';

        // Skip chats the user deleted for themselves
        final deletedFor = List<String>.from(chat['deleted_for'] ?? []);
        if (deletedFor.contains(userId)) continue;

        final participants = List<String>.from(chat['participants'] ?? []);

        // Skip blocked DMs
        if (chatType == 'direct') {
          final otherUserId = participants.firstWhere(
            (id) => id != userId,
            orElse: () => '',
          );
          if (otherUserId.isNotEmpty &&
              _blockedUsers.contains(otherUserId)) {
            continue;
          }
        }

        // Skip archived
        final participantsData =
            chat['participants_data'] as Map<String, dynamic>? ?? {};
        final myData =
            participantsData[userId] as Map<String, dynamic>? ?? {};
        if (myData['is_archived'] == true) continue;

        // Await the pre-fired future — no new query
        final unreadCount = await unreadFutures[chatId]!;

        // Member count for groups/channels
        int participantsCount = 0;
        if (chatType == 'group' || chatType == 'channel') {
          participantsCount = participants.length;
        }

        final role = myData['role'] ?? 'member';

        // Read last_message_at with fallbacks:
        // 1) last_message_at if valid Timestamp/DateTime
        // 2) created_at if the above is null/future
        // 3) DateTime.now() as last resort so the chat lands at the top
        DateTime? lastMessageAt;
        final rawLastMessageAt = chat['last_message_at'];
        if (rawLastMessageAt is Timestamp) {
          lastMessageAt = rawLastMessageAt.toDate();
        } else if (rawLastMessageAt is DateTime) {
          lastMessageAt = rawLastMessageAt;
        }

        if (lastMessageAt == null ||
            lastMessageAt
                .isAfter(DateTime.now().add(const Duration(minutes: 1)))) {
          final createdAt = chat['created_at'];
          if (createdAt is Timestamp) {
            lastMessageAt = createdAt.toDate();
          } else if (createdAt is DateTime) {
            lastMessageAt = createdAt;
          } else {
            lastMessageAt = DateTime.now();
          }
        }

        formattedChats.add({
          ...chat,
          'id': chatId,
          'role': role,
          'is_pinned': myData.containsKey('is_pinned') ? myData['is_pinned'] == true : chat['is_pinned'] == true,
          'unread_count': unreadCount,
          'participants_count': participantsCount,
          'last_message_at': lastMessageAt,
        });
      }

      // Sort client-side: pinned first, then most recent
      formattedChats.sort((a, b) {
        final aPinned = a['is_pinned'] == true;
        final bPinned = b['is_pinned'] == true;
        if (aPinned != bPinned) return bPinned ? 1 : -1;

        final aTime = a['last_message_at'] as DateTime?;
        final bTime = b['last_message_at'] as DateTime?;
        if (aTime == null && bTime == null) return 0;
        if (aTime == null) return 1;
        if (bTime == null) return -1;
        return bTime.compareTo(aTime);
      });

      _chats = formattedChats;
      _setLoading(false);
    } catch (e) {
      // OFFLINE: If we already have cached chats, keep showing them instead
      // of replacing the list with an error.
      if (_chats.isNotEmpty) {
        _isFromCache = true;
        _setLoading(false);
        debugPrint('loadChats offline, keeping cache: $e');
        return;
      }
      _error = 'Failed to load chats: $e';
      debugPrint('loadChats error: $e');
      _setLoading(false);
    }
  }

  Future<int> _getUnreadCount(String chatId, String userId) async {
    try {
      // OFFLINE: unread-count aggregation isn't cached, so this returns 0
      // offline. Chat still renders with the last message; count refreshes
      // once the stream reconnects.
      final snapshot = await _firestore
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .where('is_read', isEqualTo: false)
          .where('sender_id', isNotEqualTo: userId)
          .count()
          .get();
      return snapshot.count ?? 0;
    } catch (e) {
      return 0;
    }
  }

  void _subscribeToChats() {
    final userId = _currentUserId;
    if (userId == null) return;

    _chatsSubscription?.cancel();
    _chatsSubscription = _firestore
        .collection('chats')
        .where('participants', arrayContains: userId)
        .snapshots()
        .listen((snapshot) {
      // OFFLINE: snapshot.metadata.isFromCache tells us we're showing
      // cached data. Surface it so UI can show an "offline" banner.
      _isFromCache = snapshot.metadata.isFromCache;

      // Debounce to let Firestore finish writing last_message_at
      Future.delayed(const Duration(milliseconds: 500), () => loadChats());
    });
  }

  Future<void> loadContacts() async {
    _setLoading(true);

    try {
      final userId = _currentUserId;
      if (userId == null) {
        _setLoading(false);
        return;
      }

      final snapshot = await _firestore
          .collection('users')
          .where('id', isNotEqualTo: userId)
          .orderBy('id')
          .orderBy('username')
          .get();

      _contacts = snapshot.docs.map((doc) => doc.data()).toList();
      _setLoading(false);
    } catch (e) {
      _error = 'Failed to load contacts: $e';
      _setLoading(false);
    }
  }

  Future<Map<String, dynamic>?> startDirectChat(String otherUserId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return null;

      if (_blockedUsers.contains(otherUserId)) {
        _error = 'You have blocked this user';
        notifyListeners();
        return null;
      }

      // Check if direct chat already exists between these two users
      final existingQuery = await _firestore
          .collection('chats')
          .where('type', isEqualTo: 'direct')
          .where('participants', arrayContains: userId)
          .get();

      for (final doc in existingQuery.docs) {
        final participants =
            List<String>.from(doc.data()['participants'] ?? []);
        if (participants.contains(otherUserId)) {
          await loadChats();
          return _chats.firstWhere(
            (chat) => chat['id'] == doc.id,
            orElse: () => {'id': doc.id, ...doc.data()},
          );
        }
      }

      // Fetch other user's profile
      final otherUserDoc =
          await _firestore.collection('users').doc(otherUserId).get();
      final otherUserData = otherUserDoc.data();
      final otherUserName = otherUserData?['username'] ??
          otherUserData?['display_name'] ??
          'Unknown';
      final otherUserAvatar = otherUserData?['avatar_url'];

      final chatId = const Uuid().v4();

      await _firestore.collection('chats').doc(chatId).set({
        'id': chatId,
        'type': 'direct',
        'participants': [userId, otherUserId],
        'participants_data': {
          userId: {
            'role': 'member',
            'joined_at': FieldValue.serverTimestamp()
          },
          otherUserId: {
            'role': 'member',
            'joined_at': FieldValue.serverTimestamp()
          },
        },
        'name': otherUserName,
        'avatar_url': otherUserAvatar,
        'created_at': FieldValue.serverTimestamp(),
        'last_message_at': FieldValue.serverTimestamp(),
        'last_message': 'Chat started',
      });

      await loadChats();

      return _chats.firstWhere(
        (chat) => chat['id'] == chatId,
        orElse: () => {'id': chatId},
      );
    } catch (e) {
      _error = 'Failed to start chat: $e';
      return null;
    }
  }

  Future<void> markMessagesAsRead(String chatId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      // OFFLINE: is_read is a local, immediate UI change. Firestore will
      // queue the batch and sync it when the network returns.
      final unreadSnapshot = await _firestore
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .where('is_read', isEqualTo: false)
          .where('sender_id', isNotEqualTo: userId)
          .get();

      final batch = _firestore.batch();
      for (final doc in unreadSnapshot.docs) {
        batch.update(doc.reference, {'is_read': true});
      }
      await batch.commit();

      final index = _chats.indexWhere((chat) => chat['id'] == chatId);
      if (index >= 0) {
        _chats[index]['unread_count'] = 0;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Mark as read error: $e');
    }
  }

  Future<void> deleteChat(String chatId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      await _firestore.collection('chats').doc(chatId).update({
        'deleted_for': FieldValue.arrayUnion([userId]),
      });

      _chats.removeWhere((chat) => chat['id'] == chatId);
      notifyListeners();
    } catch (e) {
      _error = 'Failed to delete chat: $e';
      notifyListeners();
    }
  }

  Future<void> togglePinChat(String chatId) async {
    try {
      final userId = _currentUserId;
      if (userId == null || userId.isEmpty) return;

      final chatsQuery = await _firestore
          .collection('chats')
          .where('participants', arrayContains: userId)
          .get();
      final chatRefs = chatsQuery.docs.map((doc) => doc.reference).toList();
      final targetRef = _firestore.collection('chats').doc(chatId);
      final userRef = _firestore.collection('users').doc(userId);

      await _firestore.runTransaction((tx) async {
        final userSnap = await tx.get(userRef);
        final targetSnap = await tx.get(targetRef);
        if (!targetSnap.exists) return;

        final userData = userSnap.data() ?? <String, dynamic>{};
        final premium = hasVerifiedPremium(userData);
        final limit = premium ? 10 : 5;
        final targetData = targetSnap.data() ?? <String, dynamic>{};
        final participantsData = targetData['participants_data'];
        final myData = participantsData is Map
            ? (participantsData[userId] is Map
                ? Map<String, dynamic>.from(participantsData[userId] as Map)
                : <String, dynamic>{})
            : <String, dynamic>{};
        final currentlyPinned = myData.containsKey('is_pinned')
            ? myData['is_pinned'] == true
            : targetData['is_pinned'] == true;

        if (!currentlyPinned) {
          var pinnedCount = 0;
          for (final ref in chatRefs) {
            if (ref.id == chatId) continue;
            final snap = await tx.get(ref);
            final data = snap.data() ?? <String, dynamic>{};
            final allParticipants = data['participants_data'];
            final mine = allParticipants is Map && allParticipants[userId] is Map
                ? allParticipants[userId] as Map
                : const <String, dynamic>{};
            final pinned = mine.containsKey('is_pinned')
                ? mine['is_pinned'] == true
                : data['is_pinned'] == true;
            if (pinned) pinnedCount++;
          }
          if (pinnedCount >= limit) {
            throw StateError('Your plan allows up to $limit pinned chats.');
          }
        }

        tx.update(targetRef, {
          'participants_data.$userId.is_pinned': !currentlyPinned,
        });
      });

      await loadChats();
    } catch (e) {
      _error = e is StateError
          ? e.message
          : 'Failed to pin/unpin chat: $e';
      notifyListeners();
    }
  }

  Future<bool> permanentlyDeleteChat(String chatId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) {
        _error = 'Not authenticated';
        notifyListeners();
        return false;
      }

      final chatDoc = await _firestore.collection('chats').doc(chatId).get();
      if (!chatDoc.exists) {
        _error = 'Chat not found';
        notifyListeners();
        return false;
      }

      final chatData = chatDoc.data()!;
      final myRole =
          (chatData['participants_data']?[userId]?['role'] ?? 'member')
              as String;

      if (myRole != 'owner') {
        _error = 'Only the owner can delete this group';
        notifyListeners();
        return false;
      }

      final messagesSnapshot = await _firestore
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .get();

      final batch = _firestore.batch();
      for (final doc in messagesSnapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();

      await _firestore.collection('chats').doc(chatId).delete();

      _chats.removeWhere((chat) => chat['id'] == chatId);
      notifyListeners();

      return true;
    } catch (e) {
      _error = 'Failed to delete group: $e';
      notifyListeners();
      return false;
    }
  }

  Future<void> archiveChat(String chatId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      await _firestore.collection('chats').doc(chatId).update({
        'participants_data.$userId.is_archived': true,
      });

      await loadChats();
    } catch (e) {
      _error = 'Failed to archive chat: $e';
    }
  }

  Future<void> unarchiveChat(String chatId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      await _firestore.collection('chats').doc(chatId).update({
        'participants_data.$userId.is_archived': false,
      });

      await loadChats();
    } catch (e) {
      _error = 'Failed to unarchive chat: $e';
    }
  }

  Future<void> leaveChat(String chatId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      final chatDoc = await _firestore.collection('chats').doc(chatId).get();
      if (!chatDoc.exists) return;

      final chatData = chatDoc.data()!;
      final isOwner = chatData['created_by'] == userId;

      if (isOwner) {
        _error =
            'Owner cannot leave. Transfer ownership or delete the group.';
        notifyListeners();
        return;
      }

      await _firestore.collection('chats').doc(chatId).update({
        'participants': FieldValue.arrayRemove([userId]),
        'participants_data.$userId': FieldValue.delete(),
        'member_count': FieldValue.increment(-1),
      });

      await _firestore
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .add({
        'type': 'system',
        'content': 'A member left',
        'created_at': FieldValue.serverTimestamp(),
      });

      await loadChats();
    } catch (e) {
      _error = 'Failed to leave chat: $e';
      notifyListeners();
    }
  }

  Future<void> kickMember(String chatId, String memberId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      final chatDoc = await _firestore.collection('chats').doc(chatId).get();
      if (!chatDoc.exists) return;

      final chatData = chatDoc.data()!;
      final myRole =
          (chatData['participants_data']?[userId]?['role'] ?? 'member')
              as String;

      if (myRole != 'owner' && myRole != 'admin') {
        _error = 'Only owners and admins can kick members';
        notifyListeners();
        return;
      }

      final memberRole =
          (chatData['participants_data']?[memberId]?['role'] ?? 'member')
              as String;
      if (memberRole == 'owner') {
        _error = 'Cannot kick the owner';
        notifyListeners();
        return;
      }
      if (myRole == 'admin' && memberRole == 'admin') {
        _error = 'Admins cannot kick other admins';
        notifyListeners();
        return;
      }

      await _firestore.collection('chats').doc(chatId).update({
        'participants': FieldValue.arrayRemove([memberId]),
        'participants_data.$memberId': FieldValue.delete(),
        'member_count': FieldValue.increment(-1),
      });

      final userDoc = await _firestore.collection('users').doc(memberId).get();
      final userName = userDoc.data()?['username'] ?? 'A member';
      await _firestore
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .add({
        'type': 'system',
        'content': '$userName was removed',
        'created_at': FieldValue.serverTimestamp(),
      });

      await loadChats();
    } catch (e) {
      _error = 'Failed to kick member: $e';
      notifyListeners();
    }
  }

  Future<void> banMember(String chatId, String memberId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      final chatDoc = await _firestore.collection('chats').doc(chatId).get();
      if (!chatDoc.exists) return;

      final chatData = chatDoc.data()!;
      final myRole =
          (chatData['participants_data']?[userId]?['role'] ?? 'member')
              as String;

      if (myRole != 'owner' && myRole != 'admin') {
        _error = 'Only owners and admins can ban members';
        notifyListeners();
        return;
      }

      final memberRole =
          (chatData['participants_data']?[memberId]?['role'] ?? 'member')
              as String;
      if (memberRole == 'owner') {
        _error = 'Cannot ban the owner';
        notifyListeners();
        return;
      }

      await _firestore.collection('chats').doc(chatId).update({
        'participants': FieldValue.arrayRemove([memberId]),
        'participants_data.$memberId': FieldValue.delete(),
        'banned_users': FieldValue.arrayUnion([memberId]),
        'member_count': FieldValue.increment(-1),
      });

      final userDoc = await _firestore.collection('users').doc(memberId).get();
      final userName = userDoc.data()?['username'] ?? 'A member';
      await _firestore
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .add({
        'type': 'system',
        'content': '$userName was banned',
        'created_at': FieldValue.serverTimestamp(),
      });

      await loadChats();
    } catch (e) {
      _error = 'Failed to ban member: $e';
      notifyListeners();
    }
  }

  Future<void> promoteToAdmin(String chatId, String memberId) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      final chatDoc = await _firestore.collection('chats').doc(chatId).get();
      if (!chatDoc.exists) return;

      final chatData = chatDoc.data()!;
      final myRole =
          (chatData['participants_data']?[userId]?['role'] ?? 'member')
              as String;

      if (myRole != 'owner') {
        _error = 'Only the owner can promote members';
        notifyListeners();
        return;
      }

      await _firestore.collection('chats').doc(chatId).update({
        'participants_data.$memberId.role': 'admin',
      });

      final userDoc = await _firestore.collection('users').doc(memberId).get();
      final userName = userDoc.data()?['username'] ?? 'A member';
      await _firestore
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .add({
        'type': 'system',
        'content': '$userName was promoted to admin',
        'created_at': FieldValue.serverTimestamp(),
      });

      await loadChats();
    } catch (e) {
      _error = 'Failed to promote member: $e';
      notifyListeners();
    }
  }

  Future<void> toggleSetting(
      String chatId, String settingKey, bool value) async {
    try {
      final userId = _currentUserId;
      if (userId == null) return;

      final chatDoc = await _firestore.collection('chats').doc(chatId).get();
      if (!chatDoc.exists) return;

      final chatData = chatDoc.data()!;
      final myRole =
          (chatData['participants_data']?[userId]?['role'] ?? 'member')
              as String;

      if (myRole != 'owner' && myRole != 'admin') {
        _error = 'Only owners and admins can change settings';
        notifyListeners();
        return;
      }

      await _firestore.collection('chats').doc(chatId).update({
        'settings.$settingKey': value,
      });

      await loadChats();
    } catch (e) {
      _error = 'Failed to update setting: $e';
      notifyListeners();
    }
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _chatsSubscription?.cancel();
    super.dispose();
  }
}
