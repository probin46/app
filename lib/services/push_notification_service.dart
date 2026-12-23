import 'dart:async';
import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'call_notification_service.dart';
import 'call_signaling_service.dart';
import 'luma_notifications.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  print('Background message: ${message.messageId}');

  final data = message.data;
  final type = data['type'] as String?;

  if (type == 'call' || type == 'incoming_call') {
    if (!await PushNotificationService()._notificationsAllowed(data)) return;
    final callService = CallNotificationService();
    await callService.initialize();

    final signal = CallSignal(
      type: CallSignalType.incoming,
      callId: data['call_id'],
      callerId: data['caller_id'],
      callerName: data['caller_name'],
      callerAvatar: data['caller_avatar'],
      channelName: data['channel_name'],
      isVideoCall: data['is_video_call'] == 'true',
    );

    await callService.showIncomingCallNotification(signal);
    return;
  }

  if (data['kind'] == 'message') {
    if (!await PushNotificationService()._notificationsAllowed(data)) return;
    await LumaNotifications.instance.showFromData(data);
  }
}

class PushNotificationService {
  static final PushNotificationService _instance = PushNotificationService._internal();
  factory PushNotificationService() => _instance;
  PushNotificationService._internal();

  final FirebaseMessaging _fcm = FirebaseMessaging.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();

  StreamSubscription<RemoteMessage>? _foregroundSub;
  StreamSubscription<RemoteMessage>? _openedAppSub;

  Function(String chatId)? onChatOpen;
  Function()? onNotificationTap;

  Future<void> initialize() async {
    await _requestPermission();
    // Call service first, so OUR plugin initialisation below is the last one
    // and its callbacks (call actions + chat Reply) are the ones that stay active.
    await CallNotificationService().initialize();
    await _setupLocalNotifications();
    await _getAndSaveToken();

    _fcm.onTokenRefresh.listen(_saveTokenToFirestore);

    _foregroundSub = FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
    _openedAppSub = FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);

    final initialMessage = await _fcm.getInitialMessage();
    if (initialMessage != null) {
      _handleNotificationTap(initialMessage);
    }
  }

  Future<void> _requestPermission() async {
    final settings = await _fcm.requestPermission(
      alert: true, badge: true, sound: true,
      provisional: false, criticalAlert: true,
      announcement: false, carPlay: false,
    );
    print('Push notification permission: ${settings.authorizationStatus}');
  }

  Future<void> _setupLocalNotifications() async {
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    final iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
      notificationCategories: LumaNotifications.iosCategories, // Reply + Mark as read on iOS
    );

    final initSettings = InitializationSettings(android: androidSettings, iOS: iosSettings);

    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (response) {
        // Chat message notifications (tap, Reply, Mark as read) → LumaNotifications
        if (LumaNotifications.isLuma(response)) {
          LumaNotifications.instance.handleResponse(response, background: false);
          return;
        }
        // Everything else keeps working exactly as before
        if (response.notificationResponseType == NotificationResponseType.selectedNotificationAction) {
          CallNotificationService().handleNotificationResponse(response);
          return;
        }
        final payload = response.payload;
        if (payload != null) _handlePayload(payload);
      },
      // Reply / Mark as read pressed while the app is closed
      onDidReceiveBackgroundNotificationResponse: lumaNotificationTapBackground,
    );

    await LumaNotifications.instance.attach();
  }

  Future<void> _getAndSaveToken() async {
    final token = await _fcm.getToken();
    if (token != null) await _saveTokenToFirestore(token);
  }

  Future<void> _saveTokenToFirestore(String token) async {
    String? userId = _auth.currentUser?.uid;
    if (userId == null) {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getString('mock_user_id');
    }

    if (userId == null) {
      print('No user ID available - cannot save FCM token');
      return;
    }

    // ✅ FIX: Save to the 'devices' subcollection so GitHub can find it
    await _firestore.collection('users').doc(userId).collection('devices').doc(token).set({
      'token': token,
      'platform': 'android',
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    print('FCM token saved to devices subcollection for user: $userId');
  }

  Future<bool> _notificationsAllowed(Map<String, dynamic> data) async {
    String? uid = _auth.currentUser?.uid;
    if (uid == null) {
      final prefs = await SharedPreferences.getInstance();
      uid = prefs.getString('mock_user_id');
    }
    if (uid == null || uid.isEmpty) return true;
    try {
      final settingsSnapshot = await _firestore.collection('user_settings').doc(uid).get();
      final settings = settingsSnapshot.data() ?? const <String, dynamic>{};
      final type = (data['type'] ?? '').toString().toLowerCase();
      if ((type == 'call' || type == 'incoming_call') && settings['voice_video_calls'] == false) return false;

      final kind = (data['chat_type'] ?? data['chatType'] ?? data['conversation_type'] ?? '').toString().toLowerCase();
      final isChannel = data['is_channel'] == true || data['isChannel']?.toString() == 'true' || kind == 'channel';
      final isGroup = data['is_group'] == true || data['isGroup']?.toString() == 'true' || kind == 'group';
      if (settings['message_notifications'] == false) return false;
      if (isChannel && settings['channel_notifications'] == false) return false;
      if (isGroup && settings['group_notifications'] == false) return false;

      final chatId = (data['chatId'] ?? data['chat_id'] ?? '').toString();
      if (chatId.isEmpty) return true;
      final mutedChats = settings['muted_chats'];
      if (mutedChats is List && mutedChats.map((e) => e.toString()).contains(chatId)) return false;

      final chatSnapshot = await _firestore.collection('chats').doc(chatId).get();
      final chatData = chatSnapshot.data() ?? const <String, dynamic>{};
      final mutedFor = chatData['muted_for'];
      if (mutedFor is List && mutedFor.map((e) => e.toString()).contains(uid)) return false;
      final participantsData = chatData['participants_data'];
      if (participantsData is Map && participantsData[uid] is Map &&
          (participantsData[uid] as Map)['is_muted'] == true) return false;

      final messageId = (data['messageId'] ?? data['message_id'] ?? '').toString();
      if (messageId.isNotEmpty) {
        final messageSnapshot = await _firestore.collection('chats').doc(chatId)
            .collection('messages').doc(messageId).get();
        if (messageSnapshot.exists) {
          final message = messageSnapshot.data() ?? const <String, dynamic>{};
          final readBy = message['read_by'];
          if (readBy is List && readBy.map((e) => e.toString()).contains(uid)) return false;
          // is_read is authoritative for one-to-one chats; read_by is authoritative
          // for groups/channels. Honor either field for every conversation type.
          if (message['is_read'] == true) return false;
        }
      }
      return true;
    } catch (error) {
      print('Could not read notification preferences or message state: $error');
      // If Firestore cannot confirm that the message is still unread, fail closed
      // rather than displaying a stale notification.
      return false;
    }
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    final data = message.data;
    final notification = message.notification;
    final type = data['type'] as String?;

    if (type == 'call') {
      if (!await _notificationsAllowed(data)) return;
      final signal = CallSignal(
        type: CallSignalType.incoming,
        callId: data['call_id'],
        callerId: data['caller_id'],
        callerName: data['caller_name'],
        callerAvatar: data['caller_avatar'],
        channelName: data['channel_name'],
        isVideoCall: data['is_video_call'] == 'true',
      );
      await CallNotificationService().showIncomingCallNotification(signal);
      return;
    }

    // Chat / group / channel message → grouped notification (hidden for the open chat)
    if (data['kind'] == 'message') {
      if (!await _notificationsAllowed(data)) return;
      final chatId = (data['chatId'] ?? '').toString();
      if (LumaNotifications.instance.activeChatId == chatId) return;
      _incrementUnreadCount(chatId);
      await LumaNotifications.instance.showFromData(Map<String, dynamic>.from(data));
      return;
    }

    _showLocalNotification(
      title: notification?.title ?? 'New Message',
      body: notification?.body ?? '',
      payload: jsonEncode(data),
    );

    _incrementUnreadCount(data['chatId'] ?? '');
  }

  void _handleNotificationTap(RemoteMessage message) {
    final data = message.data;
    final type = data['type'] as String?;

    // ✅ DEBUG: See exactly what Firebase gives us on tap
    print('Notification Tapped! Data: $data'); 

    if (type == 'call') return;

    if (data['kind'] == 'message') {
      LumaNotifications.instance.openFromData(Map<String, dynamic>.from(data));
      onNotificationTap?.call();
      return;
    }

    final chatId = data['chatId'];
    if (chatId != null && onChatOpen != null) {
      onChatOpen!(chatId);
    }
    onNotificationTap?.call();
  }

  void _handlePayload(String payload) {
    try {
      final data = jsonDecode(payload);
      final chatId = data['chatId'];
      if (chatId != null && onChatOpen != null) {
        onChatOpen!(chatId);
      }
    } catch (e) {
      print('Error handling notification payload: $e');
    }
  }

  Future<void> _showLocalNotification({
    required String title,
    required String body,
    String? payload,
  }) async {
    const androidDetails = AndroidNotificationDetails(
      'luma_messages',
      'Luma Chat Messages',
      channelDescription: 'Chat message notifications',
      importance: Importance.high,
      priority: Priority.high,
      showWhen: true,
      enableVibration: true,
      playSound: true,
      icon: '@mipmap/ic_launcher',
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true, presentBadge: true, presentSound: true,
    );

    const details = NotificationDetails(android: androidDetails, iOS: iosDetails);

    await _localNotifications.show(
      DateTime.now().millisecond,
      title, body, details,
      payload: payload,
    );
  }

  Future<void> _incrementUnreadCount(String chatId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'unread_$chatId';
    final current = prefs.getInt(key) ?? 0;
    await prefs.setInt(key, current + 1);
  }

  Future<int> getUnreadCount(String chatId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('unread_$chatId') ?? 0;
  }

  Future<void> clearUnreadCount(String chatId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('unread_$chatId');
  }

  Future<void> subscribeToTopic(String topic) async {
    await _fcm.subscribeToTopic(topic);
  }

  Future<void> unsubscribeFromTopic(String topic) async {
    await _fcm.unsubscribeFromTopic(topic);
  }

  void dispose() {
    _foregroundSub?.cancel();
    _openedAppSub?.cancel();
  }
}
