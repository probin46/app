// lib/services/luma_notifications.dart
//
// Telegram-style notifications for Luma Chat:
//  • one conversation notification per chat (messages stack up inside it)
//  • one summary notification that groups all chats ("5 new messages from 3 chats")
//  • inline Reply with suggested-reply chips + "Mark as read"
//  • silent channel posts, muted chats, no banner while you're inside that chat

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const String _kMsgChannel = 'luma_messages';
const String _kSilentChannel = 'luma_silent';
const String _kGroupKey = 'luma.messages';
const String _kIosCategory = 'luma_message';
const String _kUidKey = 'luma_current_uid';
const Color _kAccent = Color(0xFF3390EC);

// ─── Background entry point (the FCM handler lives in main.dart) ───
@pragma('vm:entry-point')
void lumaNotificationTapBackground(NotificationResponse r) {
  LumaNotifications.instance.handleResponse(r, background: true);
}

// ═══════════════════════════════════════════════════════════════════════════
// SMART (SUGGESTED) REPLIES: on-device, instant, works with the app closed
// ═══════════════════════════════════════════════════════════════════════════
class SmartReplies {
  static List<String> suggest(String raw, {int max = 3}) {
    final t = raw.toLowerCase().trim();
    final out = <String>[];
    void add(List<String> l) {
      for (final s in l) {
        if (!out.contains(s) && out.length < max) out.add(s);
      }
    }

    bool has(String pattern) => RegExp(pattern).hasMatch(t);

    if (has(r'\b(thanks|thank you|thx|appreciate)\b')) add(["You're welcome", '🙏', 'Anytime']);
    if (has(r'\b(happy birthday|congrat)')) add(['Thank you! 🎉', 'Thanks a lot 🙏', '❤️']);
    if (has(r'\b(love you|miss you)\b')) add(['Love you too ❤️', 'Miss you too', '❤️']);
    if (has(r'\b(sorry|my bad|apolog)')) add(["It's okay", 'No worries', "Don't worry about it"]);
    if (has(r'\b(good night|gn|sleep well)\b')) add(['Good night 🌙', 'Sleep well', 'Sweet dreams']);
    if (has(r'\b(how are you|how r u|wassup|what.?s up)\b')) add(["I'm good, you?", 'All good 👍', 'Not bad']);
    if (has(r'\b(hi|hello|hey|good (morning|afternoon|evening))\b')) add(['Hey! 👋', 'Hello', 'Hi, how are you?']);
    if (has(r'\b(where (are|r) you|where you at|wya)\b')) add(['On my way', 'Be there soon', 'Still at home']);
    if (has(r'\b(call me|can you call|are you free)\b')) add(['Calling you now', "Can't talk now", 'Give me 5 min']);
    if (has(r'\b(when|what time)\b') && t.contains('?')) add(['Around 5?', 'Later today', "I'll let you know"]);
    if (t.endsWith('?')) add(['Yes', 'No', 'Maybe later']);
    add(['👍', 'OK', 'Thanks']);
    return out;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SERVICE
// ═══════════════════════════════════════════════════════════════════════════
class LumaNotifications {
  LumaNotifications._();
  static final LumaNotifications instance = LumaNotifications._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  StreamSubscription<String>? _tokenSub;

  /// Set this from the chat screen you are currently inside, so no banner shows for it.
  String? activeChatId;

  /// Called when the user taps a notification. Push your chat screen here (see main.dart).
  void Function(Map<String, dynamic> data)? onOpenChat;
  bool _launchReady = false;
  Map<String, dynamic>? _pending;

  Future<void> attach() async {
    await _createChannels();
    _ready = true;
  }

  static List<DarwinNotificationCategory> get iosCategories => [
        DarwinNotificationCategory(
          _kIosCategory,
          actions: [
            DarwinNotificationAction.text('reply', 'Reply', buttonTitle: 'Send', placeholder: 'Message'),
            DarwinNotificationAction.plain('mark_read', 'Mark as read'),
          ],
        ),
      ];

  static bool isLuma(NotificationResponse r) {
    if (r.actionId == 'reply' || r.actionId == 'mark_read') return true;
    try {
      final m = jsonDecode(r.payload ?? '{}');
      return m is Map && m['luma'] == 1;
    } catch (_) {
      return false;
    }
  }

  Future<void> _createChannels() async {
    final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await a?.createNotificationChannel(const AndroidNotificationChannel(
      _kMsgChannel,
      'Messages',
      description: 'New message notifications',
      importance: Importance.high,
    ));
    await a?.createNotificationChannel(const AndroidNotificationChannel(
      _kSilentChannel,
      'Silent messages',
      description: 'Channel posts sent without sound',
      importance: Importance.low,
    ));
  }

  Future<void> ensurePlugin() async {
    if (_ready) return;
    await _plugin.initialize(
      InitializationSettings(
        android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          notificationCategories: iosCategories,
        ),
      ),
      onDidReceiveBackgroundNotificationResponse: lumaNotificationTapBackground,
    );
    await _createChannels();
    _ready = true;
  }

  Future<void> _ensureFirebase() async {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
  }

  Future<void> onLogin(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUidKey, uid); 
    await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    final token = await FirebaseMessaging.instance.getToken();
    if (token != null) await _saveToken(uid, token);
    await _tokenSub?.cancel();
    _tokenSub = FirebaseMessaging.instance.onTokenRefresh.listen((t) => _saveToken(uid, t));
  }

  Future<void> _saveToken(String uid, String token) async {
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).collection('devices').doc(token).set({
        'token': token,
        'platform': Platform.isIOS ? 'ios' : 'android',
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  Future<void> onLogout(String? uid) async {
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (uid != null && token != null) {
        await FirebaseFirestore.instance.collection('users').doc(uid).collection('devices').doc(token).delete();
      }
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
    await _plugin.cancelAll();
    await setBadge(0);
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys().where((k) => k.startsWith('notif_')).toList()) {
      await prefs.remove(k);
    }
    await prefs.remove(_kUidKey);
  }

  Future<void> showFromData(Map<String, dynamic> data) async {
    final chatId = data['chatId']?.toString() ?? '';
    if (chatId.isEmpty || (data['kind'] ?? 'message') != 'message') return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final isChannel = data['isChannel'] == true || data['isChannel']?.toString() == 'true';
    final isGroup = data['isGroup'] == true || data['isGroup']?.toString() == 'true';
    if (isChannel && prefs.getBool('channel_notifications') == false) return;
    if (isGroup && prefs.getBool('group_notifications') == false) return;
    if (activeChatId == chatId) return;

    // FCM can arrive after the recipient has already opened the conversation.
    // Re-check the authoritative message document immediately before showing it.
    final messageId = (data['messageId'] ?? data['message_id'] ?? '').toString();
    final uid = FirebaseAuth.instance.currentUser?.uid ?? prefs.getString(_kUidKey);
    if (messageId.isNotEmpty && uid != null) {
      try {
        final snapshot = await FirebaseFirestore.instance
            .collection('chats').doc(chatId).collection('messages').doc(messageId).get();
        if (!snapshot.exists) return;
        final message = snapshot.data() ?? const <String, dynamic>{};
        final readBy = message['read_by'];
        if (message['is_read'] == true ||
            (readBy is List && readBy.map((e) => e.toString()).contains(uid))) return;
      } catch (_) {
        // Do not show a notification if its current read state cannot be verified.
        return;
      }
    }
    await ensurePlugin();

    final badge = int.tryParse(data['badge']?.toString() ?? '');
    if (badge != null) setBadge(badge);

    final hist = _readHist(prefs, chatId);
    final notificationMessageId = (data['messageId'] ?? data['message_id'] ?? data['msgId'] ?? '').toString();
    // FCM can deliver the same event more than once. Never re-alert for an ID
    // that is already in this device's notification history.
    if (notificationMessageId.isNotEmpty && hist.any((item) => item['messageId']?.toString() == notificationMessageId)) return;
    hist.add({
      'messageId': notificationMessageId,
      't': (data['body'] ?? 'New message').toString(),
      'name': (data['senderName'] ?? 'Someone').toString(),
      'uid': (data['senderId'] ?? '').toString(),
      'ts': int.tryParse(data['ts']?.toString() ?? '') ?? DateTime.now().millisecondsSinceEpoch,
      'me': false,
    });
    await _post(prefs, chatId, Map<String, dynamic>.from(data), hist, quiet: false);
  }

  Future<void> _post(
    SharedPreferences prefs,
    String chatId,
    Map<String, dynamic> info,
    List<Map<String, dynamic>> hist, {
    required bool quiet,
  }) async {
    while (hist.length > 8) {
      hist.removeAt(0);
    }
    await prefs.setString('notif_hist_$chatId', jsonEncode(hist));

    final isChannel = info['isChannel']?.toString() == 'true';
    final isGroup = info['isGroup']?.toString() == 'true';
    final appForeground = prefs.getBool('app_in_foreground') ?? false;
    final inAppSoundsEnabled = prefs.getBool('in_app_sounds') ?? true;
    final inAppVibrateEnabled = prefs.getBool('in_app_vibrate') ?? true;
    final silent = info['silent']?.toString() == 'true' ||
        prefs.getBool('message_tones') == false ||
        (appForeground && !inAppSoundsEnabled);
    final vibrationEnabled = !appForeground || inAppVibrateEnabled;
    final showPreview = prefs.getBool('show_preview') ?? true;
    final shared = isChannel || isGroup;
    final title = (shared ? info['chatTitle'] : info['senderName'])?.toString() ?? 'Luma Chat';
    await prefs.setString('notif_title_$chatId', title);
    final chats = prefs.getStringList('notif_chats') ?? <String>[];
    if (!chats.contains(chatId)) {
      chats.add(chatId);
      await prefs.setStringList('notif_chats', chats);
    }

    final lastIncoming = hist.lastWhere((h) => h['me'] != true, orElse: () => hist.last);
    final avatarPath = await _avatar((shared ? info['chatAvatar'] : info['senderAvatar'])?.toString());

    // Respect the preview privacy switch in both the collapsed notification
    // and Android's expanded MessagingStyle transcript.
    final messages = hist.map((h) {
      final isMe = h['me'] == true;
      return Message(
        showPreview ? (h['t'] ?? '').toString() : 'New message',
        DateTime.fromMillisecondsSinceEpoch((h['ts'] as num?)?.toInt() ?? 0),
        isMe ? null : Person(name: (h['name'] ?? '').toString(), key: (h['uid'] ?? '').toString()),
      );
    }).toList();

    final style = MessagingStyleInformation(
      const Person(name: 'You', key: 'me'),
      conversationTitle: shared ? title : null,
      groupConversation: shared,
      messages: messages,
    );

    final suggestions = showPreview
        ? SmartReplies.suggest((lastIncoming['t'] ?? '').toString())
        : <String>[];
    final actions = <AndroidNotificationAction>[
      if (!isChannel)
        AndroidNotificationAction(
          'reply',
          'Reply',
          allowGeneratedReplies: true,
          cancelNotification: false,
          showsUserInterface: false,
          inputs: [
            AndroidNotificationActionInput(label: 'Reply', choices: suggestions, allowFreeFormInput: true),
          ],
        ),
      const AndroidNotificationAction('mark_read', 'Mark as read', cancelNotification: true, showsUserInterface: false),
    ];

    final android = AndroidNotificationDetails(
      silent ? _kSilentChannel : _kMsgChannel,
      silent ? 'Silent messages' : 'Messages',
      importance: silent ? Importance.low : Importance.high,
      priority: silent ? Priority.low : Priority.high,
      category: AndroidNotificationCategory.message,
      groupKey: _kGroupKey,
      styleInformation: style,
      largeIcon: avatarPath != null ? FilePathAndroidBitmap(avatarPath) : null,
      actions: actions,
      onlyAlertOnce: quiet,
      playSound: !silent && !quiet,
      enableVibration: vibrationEnabled && !quiet,
      autoCancel: true,
      color: _kAccent,
      when: (hist.last['ts'] as num?)?.toInt(),
      showWhen: true,
    );
    final ios = DarwinNotificationDetails(
      threadIdentifier: chatId,
      categoryIdentifier: _kIosCategory,
      presentAlert: true,
      presentBadge: true,
      presentSound: !silent && !quiet,
    );

    await _plugin.show(
      _idFor(chatId),
      title,
      showPreview ? (lastIncoming['t'] ?? '').toString() : 'New message',
      NotificationDetails(android: android, iOS: ios),
      payload: jsonEncode({
        'luma': 1,
        'chatId': chatId,
        'isChannel': isChannel,
        'isGroup': isGroup,
        'chatTitle': info['chatTitle'],
        'chatAvatar': info['chatAvatar'],
        'senderId': info['senderId'],
        'senderName': info['senderName'],
        'senderAvatar': info['senderAvatar'],
      }),
    );
    await _updateSummary();
  }

  Future<void> _updateSummary() async {
    if (!Platform.isAndroid) return; 
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final chats = prefs.getStringList('notif_chats') ?? <String>[];
    var total = 0;
    final lines = <String>[];
    for (final id in chats) {
      final incoming = _readHist(prefs, id).where((e) => e['me'] != true).toList();
      if (incoming.isEmpty) continue;
      total += incoming.length;
      lines.add('${prefs.getString('notif_title_$id') ?? 'Chat'}: ${incoming.last['t']}');
    }
    if (total == 0) {
      await _plugin.cancel(0);
      return;
    }
    final shown = lines.length;
    await _plugin.show(
      0,
      'Luma Chat',
      '$total new message${total == 1 ? '' : 's'} from $shown chat${shown == 1 ? '' : 's'}',
      NotificationDetails(
        android: AndroidNotificationDetails(
          _kMsgChannel,
          'Messages',
          importance: Importance.high,
          priority: Priority.high,
          groupKey: _kGroupKey,
          setAsGroupSummary: true,
          groupAlertBehavior: GroupAlertBehavior.children,
          number: total,
          onlyAlertOnce: true,
          autoCancel: true,
          color: _kAccent,
          styleInformation: InboxStyleInformation(
            lines.take(6).toList(),
            contentTitle: '$total new message${total == 1 ? '' : 's'}',
            summaryText: '$shown chat${shown == 1 ? '' : 's'}',
          ),
        ),
      ),
    );
  }

  Future<void> handleResponse(NotificationResponse r, {required bool background}) async {
    Map<String, dynamic> info = {};
    try {
      info = jsonDecode(r.payload ?? '{}') as Map<String, dynamic>;
    } catch (_) {}
    final chatId = info['chatId']?.toString();
    if (chatId == null || chatId.isEmpty) return;

    switch (r.actionId) {
      case 'reply':
        final text = (r.input ?? '').trim();
        if (text.isNotEmpty) await _quickReply(chatId, info, text);
        break;
      case 'mark_read':
        await _markRead(chatId, info);
        await clearChat(chatId);
        break;
      default:
        openFromData(info); 
    }
  }

  Future<void> _quickReply(String chatId, Map<String, dynamic> info, String text) async {
    await _ensureFirebase();
    await ensurePlugin();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final uid = prefs.getString(_kUidKey);
    if (uid == null) return;
    try {
      if (FirebaseAuth.instance.currentUser == null) {
        await FirebaseAuth.instance.authStateChanges().first.timeout(const Duration(seconds: 6), onTimeout: () => null);
      }
      final db = FirebaseFirestore.instance;
      final id = const Uuid().v4();
      await db.collection('chats').doc(chatId).collection('messages').doc(id).set({
        'id': id,
        'sender_id': uid,
        'text': text,
        'type': 'text',
        'media_type': 'text',
        'created_at': FieldValue.serverTimestamp(),
        'is_read': false,
        'read_by': [uid],
        'delivered_to': [uid],
        'sent_to_fcm': true,
      });
      await db.collection('chats').doc(chatId).update({
        'last_message': text,
        'last_message_at': FieldValue.serverTimestamp(),
        'last_message_sender_id': uid,
      });
      await _markRead(chatId, info);

      final hist = _readHist(prefs, chatId);
      hist.add({'t': text, 'name': 'You', 'uid': uid, 'ts': DateTime.now().millisecondsSinceEpoch, 'me': true});
      await _post(prefs, chatId, info, hist, quiet: true);
    } catch (_) {
      await _plugin.show(
        _idFor(chatId),
        'Message not sent',
        'Tap to open the chat and try again',
        const NotificationDetails(
          android: AndroidNotificationDetails(_kMsgChannel, 'Messages', importance: Importance.high, priority: Priority.high),
        ),
        payload: jsonEncode(info),
      );
    }
  }

  Future<void> _markRead(String chatId, Map<String, dynamic> info) async {
    try {
      await _ensureFirebase();
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final uid = prefs.getString(_kUidKey);
      if (uid == null) return;
      if (info['isChannel'] == true || info['isChannel']?.toString() == 'true') {
        await prefs.setInt('chlr_$chatId', DateTime.now().millisecondsSinceEpoch);
        return;
      }
      final snap = await FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .orderBy('created_at', descending: true)
          .limit(30)
          .get();
      final batch = FirebaseFirestore.instance.batch();
      for (final d in snap.docs) {
        final m = d.data();
        final readBy = (m['read_by'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
        if (m['sender_id'] != uid && !readBy.contains(uid)) {
          batch.update(d.reference, {'read_by': FieldValue.arrayUnion([uid])});
        }
      }
      await batch.commit();
    } catch (_) {}
  }

  Future<void> clearChat(String chatId) async {
    await ensurePlugin();
    await _plugin.cancel(_idFor(chatId));
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    await prefs.remove('notif_hist_$chatId');
    await prefs.remove('notif_title_$chatId');
    final chats = prefs.getStringList('notif_chats') ?? <String>[];
    chats.remove(chatId);
    await prefs.setStringList('notif_chats', chats);
    await _updateSummary();
  }

  Future<void> handleInitialLaunch() async {
    _launchReady = true;
    final p = _pending;
    if (p != null) {
      _pending = null;
      openFromData(p); 
      return;
    }
    final m = await FirebaseMessaging.instance.getInitialMessage();
    if (m != null && m.data['kind'] == 'message') {
      openFromData(m.data);
      return;
    }
    final d = await _plugin.getNotificationAppLaunchDetails();
    final r = d?.notificationResponse;
    if (d?.didNotificationLaunchApp == true && r != null && (r.actionId == null || r.actionId!.isEmpty) && isLuma(r)) {
      try {
        openFromData(jsonDecode(r.payload!) as Map<String, dynamic>);
      } catch (_) {}
    }
  }

  void openFromData(Map<String, dynamic> data) {
    final chatId = data['chatId']?.toString();
    if (chatId == null || chatId.isEmpty) {
      return; // Safely exit if chatId is missing
    }
    clearChat(chatId);
    final cb = onOpenChat;
    if (cb == null || !_launchReady) {
      _pending = Map<String, dynamic>.from(data);
      return;
    }
    cb(Map<String, dynamic>.from(data));
  }

  Future<void> setBadge(int count) async {
    return;
  }

  Future<void> resetBadge() async {
    await setBadge(0);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final uid = FirebaseAuth.instance.currentUser?.uid ?? prefs.getString(_kUidKey);
      if (uid != null) {
        await FirebaseFirestore.instance.collection('users').doc(uid).set({'badge_count': 0}, SetOptions(merge: true));
      }
    } catch (_) {}
  }

  Future<void> markChatSeen(String chatId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = FirebaseAuth.instance.currentUser?.uid ?? prefs.getString(_kUidKey);
      if (uid == null) return;
      await FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .update(<String, dynamic>{'unread_counts.$uid': 0});
      // Opening a conversation means its pending notification is no longer relevant.
      await clearChat(chatId);
    } catch (_) {}
  }

  int _idFor(String chatId) => (chatId.hashCode & 0x7fffffff) + 1; 

  List<Map<String, dynamic>> _readHist(SharedPreferences prefs, String chatId) {
    try {
      final raw = prefs.getString('notif_hist_$chatId');
      if (raw == null) return <Map<String, dynamic>>[];
      return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<String?> _avatar(String? url) async {
    if (url == null || url.isEmpty) return null;
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/na_${url.hashCode.abs()}.jpg');
      if (await f.exists()) return f.path;
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        await f.writeAsBytes(res.bodyBytes);
        return f.path;
      }
    } catch (_) {}
    return null;
  }
}
