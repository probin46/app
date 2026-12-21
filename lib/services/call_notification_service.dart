import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'call_signaling_service.dart';

/// Incoming call notifications.
///
/// What it does:
///  • rings with the phone ringtone, loops until answered, and disappears by itself after 45s
///  • full-screen call UI over the lock screen (needs the manifest permission, see the notes)
///  • Accept button → opens the call screen and answers straight away
///  • Decline button → declines without opening the app screen
///  • tapping the notification itself opens the incoming call screen
///  • works from a closed app (see [handleLaunch])
class CallNotificationService {
  static final CallNotificationService _instance = CallNotificationService._internal();
  factory CallNotificationService() => _instance;
  CallNotificationService._internal();

  /// New channel id. Android never lets an app change the sound of an existing channel,
  /// so the old 'aura_call_channel' (one short beep) is replaced by this one (ringtone).
  static const String callChannelId = 'luma_calls_v3';
  String _activeCallChannelId = callChannelId;
  static const int _notificationId = 9999;
  static const int _freshSeconds = 60;

  /// Call ids that already have a call screen open (stops two screens for one call).
  static final Set<String> openedCallIds = {};

  /// "Accept" was pressed on the notification while that call's screen is already open.
  static final StreamController<String> _acceptRequests = StreamController<String>.broadcast();
  static Stream<String> get acceptRequests => _acceptRequests.stream;

  final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  /// Set by main.dart (CallListener). Opens the incoming call screen.
  void Function(CallSignal signal, bool autoAccept)? onIncomingCall;

  Future<void> initialize({Function(CallSignal)? onIncomingCallCallback}) async {
    if (_initialized) return;

    // The plugin must be initialised in every isolate that shows a notification
    // (including the background one that receives the push while the app is closed).
    // PushNotificationService initialises it again later with the tap callbacks, and
    // that last initialisation is the one that stays active in the main isolate.
    try {
      await _notifications.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
    } catch (e) {
      debugPrint('Call notifications plugin init: $e');
    }

    final prefs = await SharedPreferences.getInstance();
    final selectedRingtone = prefs.getString('call_ringtone_uri');
    final suffix = selectedRingtone == null ? 'system' : selectedRingtone.hashCode.toUnsigned(32).toRadixString(16);
    _activeCallChannelId = 'luma_calls_$suffix';
    await _notifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(AndroidNotificationChannel(
          _activeCallChannelId,
          'Luma Calls',
          description: 'Incoming voice and video calls',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          sound: selectedRingtone == null
              ? const UriAndroidNotificationSound('content://settings/system/ringtone')
              : UriAndroidNotificationSound(selectedRingtone),
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        ));

    _initialized = true;
    debugPrint('CallNotificationService initialized');
  }

  /// Sends the call invitation over Realtime Database. Returns false instead of throwing.
  static Future<bool> sendCallFCM({
    required String targetUserId,
    required String callId,
    required String callerId,
    required String callerName,
    String? callerAvatar,
    required String channelName,
    required bool isVideoCall,
  }) async {
    try {
      await CallSignalingService.sendCallInvitation(
        targetUserId: targetUserId,
        callId: callId,
        callerId: callerId,
        callerName: callerName,
        callerAvatar: callerAvatar,
        channelName: channelName,
        isVideoCall: isVideoCall,
      );
      debugPrint('Call invitation sent to $targetUserId');
      return true;
    } catch (e) {
      debugPrint('Error sending call FCM: $e');
      return false;
    }
  }

  Future<void> refreshRingtone() async {
    _initialized = false;
    await initialize();
  }

  Future<void> showIncomingCallNotification(CallSignal signal) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (prefs.getBool('voice_video_calls') == false) return;
    await initialize();

    final androidDetails = AndroidNotificationDetails(
      _activeCallChannelId,
      'Luma Calls',
      channelDescription: 'Incoming voice and video calls',
      importance: Importance.max,
      priority: Priority.max,
      fullScreenIntent: true,
      category: AndroidNotificationCategory.call,
      visibility: NotificationVisibility.public,
      ongoing: true,
      autoCancel: false,
      timeoutAfter: 45000, // disappears by itself if nobody answers
      playSound: true,
      audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
      additionalFlags: Int32List.fromList(<int>[4]), // FLAG_INSISTENT: ringtone keeps repeating
      icon: '@mipmap/ic_launcher',
      actions: const [
        AndroidNotificationAction(
          'decline_call',
          'Decline',
          showsUserInterface: true,
          cancelNotification: true,
        ),
        AndroidNotificationAction(
          'accept_call',
          'Accept',
          showsUserInterface: true,
          cancelNotification: true,
        ),
      ],
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    final details = NotificationDetails(android: androidDetails, iOS: iosDetails);

    final payload = jsonEncode({
      'type': 'incoming_call',
      'call_id': signal.callId,
      'caller_id': signal.callerId,
      'caller_name': signal.callerName,
      'caller_avatar': signal.callerAvatar,
      'channel_name': signal.channelName,
      'is_video_call': signal.isVideoCall == true,
      'received_at': DateTime.now().millisecondsSinceEpoch,
    });

    await _notifications.show(
      _notificationId,
      signal.isVideoCall == true ? 'Incoming video call' : 'Incoming voice call',
      signal.callerName ?? 'Unknown',
      details,
      payload: payload,
    );
  }

  Future<void> cancelCallNotification() async {
    try {
      await _notifications.cancel(_notificationId);
    } catch (_) {}
  }

  /// True for a payload that is one of OUR call notifications.
  static bool isCallPayload(String? payload) {
    if (payload == null) return false;
    try {
      final d = jsonDecode(payload);
      return d is Map && d['type'] == 'incoming_call';
    } catch (_) {
      return false;
    }
  }

  /// Tap on the notification, or on its Accept / Decline button.
  Future<void> handleNotificationResponse(NotificationResponse response) async {
    final payload = response.payload;
    if (!isCallPayload(payload)) return;

    try {
      final data = jsonDecode(payload!) as Map<String, dynamic>;

      // A notification that is more than a minute old is for a call that is long over
      final receivedAt = (data['received_at'] as num?)?.toInt();
      if (receivedAt != null &&
          DateTime.now().millisecondsSinceEpoch - receivedAt > _freshSeconds * 1000) {
        await cancelCallNotification();
        return;
      }

      final signal = CallSignal(
        type: CallSignalType.incoming,
        callId: data['call_id']?.toString(),
        callerId: data['caller_id']?.toString(),
        callerName: data['caller_name']?.toString(),
        callerAvatar: data['caller_avatar']?.toString(),
        channelName: data['channel_name']?.toString(),
        isVideoCall: data['is_video_call'] == true,
      );
      final actionId = response.actionId;

      if (actionId == 'decline_call') {
        await cancelCallNotification();
        if (signal.callerId != null && signal.callId != null) {
          await CallSignalingService.answerCall(
            callerId: signal.callerId!,
            callId: signal.callId!,
            accepted: false,
            channelName: signal.channelName ?? '',
          ).timeout(const Duration(seconds: 8)).catchError((_) {});
        }
        return;
      }

      final accept = actionId == 'accept_call';
      if (accept && signal.callId != null) _acceptRequests.add(signal.callId!);
      onIncomingCall?.call(signal, accept);
    } catch (e) {
      debugPrint('Error handling call notification response: $e');
    }
  }

  /// The app was opened by tapping a call notification (it was closed).
  /// Call this once the app is ready (main.dart does, after the splash).
  Future<void> handleLaunch() async {
    try {
      final details = await _notifications.getNotificationAppLaunchDetails();
      final r = details?.notificationResponse;
      if (details?.didNotificationLaunchApp == true && r != null) {
        await handleNotificationResponse(r);
      }
    } catch (e) {
      debugPrint('Call launch details error: $e');
    }
  }
}
