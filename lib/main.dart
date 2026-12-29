import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_ios/local_auth_ios.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'themes/app_theme.dart';
import 'providers/auth_provider.dart' show LumaAuthProvider;
import 'providers/chat_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/bot_provider.dart';
import 'providers/moderation_provider.dart';
import 'screens/splash_screen.dart';
import 'screens/onboarding/terms_screen.dart';
import 'screens/auth/phone_entry_screen.dart';
import 'screens/auth/email_entry_screen.dart';
import 'screens/auth/passcode_setup_screen.dart';
import 'screens/auth/signin_passcode_screen.dart';
import 'screens/auth/setup_profile_screen.dart';
import 'screens/main_app_screen.dart';
import 'screens/chat/chat_screen.dart';
import 'screens/chat/group_chat_screen.dart'; // NEW GROUP SCREEN
import 'screens/bot/bot_store_screen.dart';
import 'screens/bot/bot_creator_screen.dart';
import 'screens/settings/privacy_settings_screen.dart';
import 'screens/settings/security_screen.dart';
import 'screens/settings/blocked_users_screen.dart';
import 'screens/settings/appearance_screen.dart';
import 'screens/settings/language_screen.dart';
import 'screens/settings/notifications_settings_screen.dart';
import 'screens/settings/data_storage_screen.dart';
import 'screens/settings/account_settings_screen.dart';
import 'screens/settings/bot_settings_screen.dart';
import 'screens/settings/restore_chats_screen.dart';
import 'screens/settings/settings_screen.dart';
import 'screens/settings/luma_premium_screen.dart'; // PREMIUM SCREEN
import 'screens/profile/profile_screen.dart';
import 'screens/profile/public_profile_screen.dart';
import 'screens/groups/create_group_screen.dart';
import 'screens/status/status_screen.dart';
import 'screens/status/create_status_screen.dart';
import 'screens/moderation/report_screen.dart';
import 'screens/moderation/appeal_screen.dart';
import 'screens/moderation/ban_guard.dart';
import 'screens/ai/ai_chatbot_screen.dart';
import 'screens/ai/ai_studio_screen.dart';
import 'screens/channel/channel_screen.dart';
import 'screens/channel/create_channel_screen.dart';
import 'screens/calls/call_screen.dart';
import 'screens/calls/incoming_call_screen.dart';
import 'screens/search/global_search_screen.dart';
import 'screens/contacts/contacts_screen.dart';
import 'screens/invite/invite_friends_screen.dart';
import 'screens/invite/invitation_screen.dart';
import 'screens/chat/sticker_pack_viewer.dart';
import 'screens/saved/saved_messages_screen.dart';
import 'screens/archive/archived_chats_screen.dart';
import 'services/notification_service.dart';
import 'services/push_notification_service.dart';
import 'services/call_notification_service.dart';
import 'services/online_status_service.dart';
import 'services/call_server.dart';
import 'services/call_service.dart';
import 'services/call_signaling_service.dart';
import 'services/luma_notifications.dart'; // NEW: grouped notifications + quick reply
import 'services/app_remote_config_service.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Grouped chat notifications with inline Reply. PushNotificationService owns the
/// plugin setup and hands chat messages to LumaNotifications.
const bool kEnableLumaNotifications = true;

// ═════════════════════════════════════════════════════════════════════════════
// BACKGROUND FCM HANDLER
// ═════════════════════════════════════════════════════════════════════════════
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    return;
  }

  final data = message.data;
  final type = data['type'] as String?;

  if (type == 'call_cancel') {
    try {
      await CallNotificationService().initialize();
      await CallNotificationService().cancelCallNotification();
    } catch (e) {
      debugPrint('Call cancel error: $e');
    }
    return;
  }

  if (type == 'call') {
    try {
      final callService = CallNotificationService();
      await callService.initialize();

      final signal = CallSignal(
        type: CallSignalType.incoming,
        callId: data['call_id']?.toString(),
        callerId: data['caller_id']?.toString(),
        callerName: data['caller_name']?.toString(),
        callerAvatar: data['caller_avatar']?.toString(),
        channelName: data['channel_name']?.toString(),
        isVideoCall: data['is_video_call']?.toString() == 'true',
      );

      await callService.showIncomingCallNotification(signal);
    } catch (e) {
      debugPrint('Background FCM handler error: $e');
    }
    return;
  }

  // Chat / group / channel messages → grouped notification with Reply
  if (kEnableLumaNotifications && data['kind'] == 'message') {
    try {
      await LumaNotifications.instance.showFromData(data);
    } catch (e) {
      debugPrint('Message notification error: $e');
    }
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// MAIN
// ═════════════════════════════════════════════════════════════════════════════
void main() async {
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
  };

  String? startupError;
  String? startupStack;

  try {
    WidgetsFlutterBinding.ensureInitialized();

    try {
      await Firebase.initializeApp();
    } catch (e) {
      debugPrint('⚠️ Firebase init failed: $e');
    }

    // 🟢 OFFLINE: keep every chat/message you have opened on the phone,
    // so the app opens and reads without internet (like WhatsApp/Telegram).
    try {
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: true,
        cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
      );
    } catch (e) {
      debugPrint('⚠️ Firestore offline cache setup failed (non-fatal): $e');
    }

    // Register the background FCM entry point before the first frame.
    try {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    } catch (e) {
      debugPrint('⚠️ FCM background handler failed: $e');
    }

    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);

    runApp(const LumaChatApp());
    // Notifications, permissions and call keep-alives must not hold the
    // native splash screen open. Start them after Flutter has rendered.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_initializeBackgroundServices());
    });
    return;
  } catch (e, stack) {
    startupError = e.toString();
    startupStack = stack.toString();
  }

  runApp(ErrorApp(error: startupError ?? 'Unknown error', stack: startupStack));
}

Future<void> _initializeBackgroundServices() async {
  try {
    await NotificationService.init();
    await NotificationService.requestPermission();
  } catch (e) {
    debugPrint('⚠️ NotificationService failed (non-fatal): $e');
  }

  try {
    await CallNotificationService().initialize();
  } catch (e) {
    debugPrint('⚠️ CallNotificationService failed (non-fatal): $e');
  }

  try {
    await PushNotificationService().initialize();
  } catch (e) {
    debugPrint('⚠️ PushNotificationService failed (non-fatal): $e');
  }

  try {
    ConnectivityService().initialize();
  } catch (e) {
    debugPrint('⚠️ ConnectivityService failed (non-fatal): $e');
  }

  try {
    CallServer.startKeepAlive();
  } catch (e) {
    debugPrint('⚠️ CallServer keep-alive failed (non-fatal): $e');
  }

  try {
    CallService.initialize(CallServer.appId);
  } catch (e) {
    debugPrint('⚠️ CallService failed (non-fatal): $e');
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// ERROR APP
// ═════════════════════════════════════════════════════════════════════════════
class ErrorApp extends StatelessWidget {
  final String error;
  final String? stack;

  const ErrorApp({super.key, required this.error, this.stack});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      home: Scaffold(
        backgroundColor: const Color(0xFF212121),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline, color: Colors.red, size: 64),
                const SizedBox(height: 24),
                const Text(
                  'Luma Chat Error',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'The app failed to start. Screenshot this and send it to support.',
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: 32),
                const Text(
                  'ERROR:',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.withOpacity(0.3)),
                  ),
                  child: Text(
                    error,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 14,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                if (stack != null) ...[
                  const SizedBox(height: 24),
                  const Text(
                    'STACK TRACE:',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.05),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      stack!,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 10,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// AUTH ROUTER (offline-first: the login check runs WHILE the splash shows)
// ═════════════════════════════════════════════════════════════════════════════
class AuthRouter extends StatefulWidget {
  const AuthRouter({super.key});

  @override
  State<AuthRouter> createState() => _AuthRouterState();
}

class _AuthRouterState extends State<AuthRouter> {
  Widget? _targetScreen;
  bool _splashDone = false;
  bool _launchHandled = false;

  @override
  void initState() {
    super.initState();
    // Splash shows for a short, fixed time; the login check runs in parallel
    // so a slow or missing network never delays opening the app.
    Future.delayed(const Duration(milliseconds: 2000), () {
      if (!mounted) return;
      setState(() => _splashDone = true);
      _maybeHandleLaunch();
    });
    _resolve();
  }

  Future<void> _resolve() async {
    Widget target;
    try {
      target = await _pickTarget();
    } catch (e) {
      debugPrint('AuthRouter error: $e');
      target = const PhoneEntryScreen();
    }
    if (!mounted) return;
    setState(() => _targetScreen = target);
    _maybeHandleLaunch();
  }

  /// A tapped notification that launched the app is opened once the splash is
  /// gone and the user is signed in.
  void _maybeHandleLaunch() {
    if (_launchHandled || !_splashDone || _targetScreen is! MainAppScreen) return;
    _launchHandled = true;
    if (!kEnableLumaNotifications) {
      CallNotificationService().handleLaunch();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      LumaNotifications.instance.handleInitialLaunch();
      CallNotificationService().handleLaunch(); // app was opened from a call notification
    });
  }

  Future<Widget> _pickTarget() async {
    final prefs = await SharedPreferences.getInstance();

    // 1. Signed in with Firebase (works offline, Firebase keeps the session on the phone)
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null) {
      if (mounted) {
        final chatProvider = Provider.of<ChatProvider>(context, listen: false);
        chatProvider.setMockUser(currentUser.uid);
      }
      final complete = await _isProfileComplete(prefs, currentUser.uid);
      return complete ? const MainAppScreen() : const SetupProfileScreen();
    }

    // 2. Cached user (offline login)
    final cachedUserId = prefs.getString('mock_user_id');
    if (cachedUserId != null && cachedUserId.isNotEmpty) {
      if (mounted) {
        final chatProvider = Provider.of<ChatProvider>(context, listen: false);
        chatProvider.setMockUser(cachedUserId);
      }
      final cachedUsername = prefs.getString('mock_username');
      final cachedName = prefs.getString('mock_display_name');
      final hasProfile = (cachedUsername?.isNotEmpty ?? false) && (cachedName?.isNotEmpty ?? false);
      return hasProfile ? const MainAppScreen() : const SetupProfileScreen();
    }

    // 3. Pending signup flow
    final pendingPhone = prefs.getString('pending_phone');
    final pendingEmail = prefs.getString('pending_email');
    if (pendingPhone == null) {
      return _RemoteFeatureGate(
        featureKey: 'new_signups_enabled',
        disabledMessage: 'New registrations are temporarily disabled.',
        child: const PhoneEntryScreen(),
      );
    }
    if (pendingEmail == null) {
      return _RemoteFeatureGate(
        featureKey: 'new_signups_enabled',
        disabledMessage: 'New registrations are temporarily disabled.',
        child: const EmailEntryScreen(),
      );
    }
    return _RemoteFeatureGate(
      featureKey: 'new_signups_enabled',
      disabledMessage: 'New registrations are temporarily disabled.',
      child: const PhoneEntryScreen(),
    );
  }

  bool _profileOk(Map<String, dynamic>? d) =>
      ((d?['username'] as String?)?.trim().isNotEmpty ?? false) &&
      ((d?['display_name'] as String?)?.trim().isNotEmpty ?? false);

  Future<void> _cacheProfile(SharedPreferences prefs, String uid, Map<String, dynamic> d) async {
    await prefs.setBool('profile_complete_$uid', true);
    await prefs.setString('mock_username', (d['username'] ?? '').toString());
    await prefs.setString('mock_display_name', (d['display_name'] ?? '').toString());
  }

  /// Order: saved flag (instant) → Firestore phone cache → server (4s) → old fallback.
  Future<bool> _isProfileComplete(SharedPreferences prefs, String uid) async {
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);

    if (prefs.getBool('profile_complete_$uid') == true) return true;

    try {
      final cached = await ref.get(const GetOptions(source: Source.cache));
      final d = cached.data();
      if (cached.exists && _profileOk(d)) {
        await _cacheProfile(prefs, uid, d!);
        return true;
      }
    } catch (_) {}

    try {
      final snap = await ref.get().timeout(const Duration(seconds: 4));
      final d = snap.data();
      final ok = snap.exists && _profileOk(d);
      if (ok) await _cacheProfile(prefs, uid, d!);
      return ok;
    } catch (_) {}

    final cachedUsername = prefs.getString('mock_username');
    final cachedName = prefs.getString('mock_display_name');
    return (cachedUsername?.isNotEmpty ?? false) && (cachedName?.isNotEmpty ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (!_splashDone) return const SplashScreen();

    if (_targetScreen == null) {
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: Center(child: CircularProgressIndicator(color: theme.colorScheme.primary)),
      );
    }
    return _targetScreen!;
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// CALL LISTENER
//
// Sits ABOVE the Navigator (it lives inside MaterialApp.builder), so it must
// open screens through the global navigatorKey, never Navigator.of(context).
// It subscribes to call signals as soon as a user id is available (also after
// an account switch), and shows a notification when the app is not in front.
// ═════════════════════════════════════════════════════════════════════════════
class CallListener extends StatefulWidget {
  final Widget child;
  const CallListener({super.key, required this.child});

  @override
  State<CallListener> createState() => _CallListenerState();
}

class _CallListenerState extends State<CallListener> {
  StreamSubscription<CallSignal>? _callSub;
  String? _registeredUid;

  @override
  void initState() {
    super.initState();
    // Tap / Accept on a call notification (also from a closed app) → open the call screen
    CallNotificationService().onIncomingCall =
        (signal, autoAccept) => _openIncoming(signal, autoAccept: autoAccept);
  }

  void _ensureListening(String userId) {
    CallSignalingService.startListening(userId); // restarts if the user changed
    _callSub ??= CallSignalingService.onCallSignal.listen(_onCallSignal);
    _registerPushFor(userId);
  }

  /// Makes sure THIS phone is on the push list of the account that is signed in now.
  /// This covers logins without a Firebase user and account switching (before this, the
  /// phone only registered at app start, so calls never reached a newly logged-in account).
  Future<void> _registerPushFor(String userId) async {
    if (_registeredUid == userId) return;
    final previous = _registeredUid;
    _registeredUid = userId;
    try {
      if (previous != null) {
        // The previous account must stop ringing on this phone
        final token = await FirebaseMessaging.instance.getToken();
        if (token != null) {
          FirebaseFirestore.instance
              .collection('users')
              .doc(previous)
              .collection('devices')
              .doc(token)
              .delete()
              .catchError((_) {});
        }
      }
      if (kEnableLumaNotifications) await LumaNotifications.instance.onLogin(userId);
    } catch (e) {
      debugPrint('Push registration error: $e');
    }
  }

  void _openIncoming(CallSignal signal, {bool autoAccept = false}) {
    final remote = Provider.of<AppRemoteConfigService>(context, listen: false);
    if (!remote.featureAllowed('calls_enabled') ||
        remote.callingRestricted || remote.isBanned) return;
    final id = signal.callId;
    if (id == null) return;
    if (!CallNotificationService.openedCallIds.add(id)) return; // already on screen
    final nav = navigatorKey.currentState;
    if (nav == null) {
      CallNotificationService.openedCallIds.remove(id);
      return;
    }
    nav.push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CallScreen.incoming(incomingSignal: signal, autoAccept: autoAccept),
      ),
    );
  }

  void _onCallSignal(CallSignal signal) {
    try {
      final remote = Provider.of<AppRemoteConfigService>(context, listen: false);
      if (!remote.featureAllowed('calls_enabled') ||
          remote.callingRestricted || remote.isBanned) return;
      if (signal.type == CallSignalType.incoming) {
        final inForeground =
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
        if (!inForeground) {
          CallNotificationService()
              .showIncomingCallNotification(signal)
              .catchError((e) => debugPrint('Call notification error: $e'));
        }
        _openIncoming(signal);
      } else if (signal.type == CallSignalType.ended) {
        // Caller hung up before we answered: stop the notification
        CallNotificationService().cancelCallNotification();
      }
    } catch (e) {
      debugPrint('Call signal handling error: $e');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    try {
      final authProvider = Provider.of<LumaAuthProvider>(context);
      final userId = authProvider.currentUserId;
      if (userId != null) {
        _ensureListening(userId);
      } else {
        _registeredUid = null; // logged out: register again at the next login
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _callSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ═════════════════════════════════════════════════════════════════════════════
// TELLS LumaNotifications WHICH CHAT IS OPEN (so no banner shows for it)
// Works for screens opened with pushNamed('/chat' | '/group_chat' | '/channel')
// ═════════════════════════════════════════════════════════════════════════════
class _ChatRouteObserver extends NavigatorObserver {
  static const _chatRoutes = {'/chat', '/group_chat', '/channel'};

  String? _idOf(Route<dynamic>? route) {
    final s = route?.settings;
    if (s == null || !_chatRoutes.contains(s.name)) return null;
    final a = s.arguments;
    if (a is Map) return (a['chatId'] ?? a['channelId'])?.toString();
    return null;
  }

  void _enter(String id) {
    if (!kEnableLumaNotifications) return;
    LumaNotifications.instance.activeChatId = id;
    LumaNotifications.instance.clearChat(id);
  }

  void _leaveTo(String? previousId) {
    if (!kEnableLumaNotifications) return;
    LumaNotifications.instance.activeChatId = previousId;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final id = _idOf(route);
    if (id != null) _enter(id);
  }

  void _leaving(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final id = _idOf(route);
    if (id == null) return;
    if (kEnableLumaNotifications) LumaNotifications.instance.markChatSeen(id);
    _leaveTo(_idOf(previousRoute));
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _leaving(route, previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _leaving(route, previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final id = _idOf(newRoute);
    if (id != null) {
      _enter(id);
    } else if (_idOf(oldRoute) != null) {
      _leaveTo(null);
    }
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// APP ROOT
// ═════════════════════════════════════════════════════════════════════════════
class LumaChatApp extends StatefulWidget {
  const LumaChatApp({super.key});

  @override
  State<LumaChatApp> createState() => _LumaChatAppState();
}

class _LumaChatAppState extends State<LumaChatApp> with WidgetsBindingObserver {
  StreamSubscription<User?>? _notifAuthSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        final authProvider = Provider.of<LumaAuthProvider>(context, listen: false);
        authProvider.listenToAuthChanges();
      } catch (e) {
        debugPrint('Auth listener error: $e');
      }

      try {
        final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);
        settingsProvider.startForegroundTimer();
      } catch (e) {
        debugPrint('Settings timer error: $e');
      }

      try {
        PushNotificationService().onChatOpen = (chatId) {
          navigatorKey.currentState?.pushNamed('/chat', arguments: {'chatId': chatId});
        };
      } catch (e) {
        debugPrint('Push onChatOpen error: $e');
      }

      if (kEnableLumaNotifications) {
        try {
          LumaNotifications.instance.onOpenChat = _openChatFromNotification;
          LumaNotifications.instance.resetBadge();
          // Registers this phone for push every time a user is signed in
          _notifAuthSub = FirebaseAuth.instance.authStateChanges().listen((user) {
            if (user != null) LumaNotifications.instance.onLogin(user.uid);
          });
        } catch (e) {
          debugPrint('LumaNotifications setup error: $e');
        }
      }
    });
  }

  /// Opens the right screen when a notification is tapped.
  void _openChatFromNotification(Map<String, dynamic> d) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    final chatId = d['chatId']?.toString() ?? '';
    if (chatId.isEmpty) return;

    if (d['isChannel']?.toString() == 'true') {
      nav.pushNamed('/channel', arguments: {
        'channelId': chatId,
        'channelName': d['chatTitle']?.toString() ?? 'Channel',
      });
    } else if (d['isGroup']?.toString() == 'true') {
      nav.pushNamed('/group_chat', arguments: {
        'chatId': chatId,
        'chatName': d['chatTitle']?.toString() ?? 'Group',
        'chatAvatar': d['chatAvatar'],
      });
    } else {
      nav.pushNamed('/chat', arguments: {'chatId': chatId});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notifAuthSub?.cancel();
    try {
      CallSignalingService.dispose();
    } catch (_) {}
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _handleBackground();
    } else if (state == AppLifecycleState.resumed) {
      _handleResume();
    }
  }

  void _handleBackground() async {
    try {
      CallServer.stopKeepAlive();
      OnlineStatusService.setOffline();
      final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);
      settingsProvider.stopForegroundTimer();
      settingsProvider.onAppBackground();
    } catch (e) {
      debugPrint('Background handler error: $e');
    }
  }

  void _handleResume() async {
    try {
      CallServer.startKeepAlive();
      await OnlineStatusService.setOnline();
      if (kEnableLumaNotifications) LumaNotifications.instance.resetBadge();
      final authProvider = Provider.of<LumaAuthProvider>(context, listen: false);
      authProvider.refreshSession();
      final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);
      settingsProvider.startForegroundTimer();
      await settingsProvider.shouldShowLockScreen();
    } catch (e) {
      debugPrint('Resume handler error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AppRemoteConfigService()..start()),
        ChangeNotifierProvider(create: (_) => LumaAuthProvider()),
        ChangeNotifierProvider(create: (_) => ChatProvider()),
        ChangeNotifierProxyProvider<LumaAuthProvider, SettingsProvider>(
          create: (_) => SettingsProvider(),
          update: (_, auth, settings) {
            settings ??= SettingsProvider();
            settings.setMockUserId(auth.mockUserId);
            return settings;
          },
        ),
        ChangeNotifierProvider(create: (_) => BotProvider()),
        ChangeNotifierProvider(create: (_) => ModerationProvider()),
      ],
      child: Consumer2<SettingsProvider, LumaAuthProvider>(
        builder: (context, settingsProvider, authProvider, _) {
          return MaterialApp(
            title: 'Luma Chat',
            debugShowCheckedModeBanner: false,
            navigatorKey: navigatorKey,
            navigatorObservers: [_ChatRouteObserver()],
            theme: AppTheme.withPremiumTheme(AppTheme.lightTheme, settingsProvider.premiumThemeId),
            darkTheme: AppTheme.withPremiumTheme(AppTheme.darkTheme, settingsProvider.premiumThemeId),
            themeMode: settingsProvider.themeMode,
            initialRoute: '/',
            builder: (context, child) {
              return Consumer<AppRemoteConfigService>(
                builder: (context, remote, _) {
                  remote.watchUser(authProvider.currentUserId);
                  final maintenanceMode = remote.isEnabled('maintenance_mode', defaultValue: false);
                  final banned = remote.isBanned;
                  final appContent = _LumaDeepLinkHandler(
                    currentUserId: authProvider.currentUserId,
                    child: _AppLockWrapper(
                      child: child ?? const SizedBox.shrink(),
                    ),
                  );
                  final broadcast = remote.latestBroadcast;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      if (banned)
                        BannedScreen(banStatus: remote.banStatus)
                      else if (maintenanceMode)
                        const Scaffold(
                          backgroundColor: Color(0xFF080808),
                          body: Center(child: Padding(padding: EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.build_circle_outlined, size: 54, color: Color(0xFFD6AD50)),
                            SizedBox(height: 18),
                            Text('Luma Chat is under maintenance', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
                            SizedBox(height: 8),
                            Text('We are making improvements. Please check back shortly.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                          ]))),
                        )
                      else
                        appContent,
                      if (broadcast != null && !maintenanceMode && !banned)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: SafeArea(
                            bottom: false,
                            child: Material(
                              color: const Color(0xFF263B68),
                              elevation: 8,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 11,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      (broadcast['title'] ?? 'Luma announcement').toString(),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      (broadcast['body'] ?? '').toString(),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (remote.isBanned)
                        Positioned.fill(
                          child: Material(
                            color: const Color(0xF20B1020),
                            child: SafeArea(
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(28),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      Icon(Icons.gpp_bad_outlined, color: Colors.redAccent, size: 54),
                                      SizedBox(height: 18),
                                      Text('Account disabled', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.bold)),
                                      SizedBox(height: 10),
                                      Text('This account has been disabled by Luma moderation. Contact support if you believe this is a mistake.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (remote.isEnabled('maintenance_mode'))
                        Positioned.fill(
                          child: Material(
                            color: const Color(0xF20B1020),
                            child: SafeArea(
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(28),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      Icon(Icons.construction_rounded,
                                          color: Color(0xFF9ABEFF), size: 54),
                                      SizedBox(height: 18),
                                      Text(
                                        'Luma is under maintenance',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 23,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      SizedBox(height: 10),
                                      Text(
                                        'We are making improvements. Please try again shortly.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: Colors.white70),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
            routes: {
              '/': (_) => const AuthRouter(),
              '/terms': (_) => const TermsScreen(),
              '/phone_entry': (_) => _RemoteFeatureGate(featureKey: 'new_signups_enabled', child: const PhoneEntryScreen(), disabledMessage: 'New registrations are temporarily disabled.'),
              '/email_entry': (_) => _RemoteFeatureGate(featureKey: 'new_signups_enabled', child: const EmailEntryScreen(), disabledMessage: 'New registrations are temporarily disabled.'),
              '/signin_passcode': (_) => const SigninPasscodeScreen(),
              '/passcode_setup': (_) => const PasscodeSetupScreen(),
              '/setup_profile': (_) => const SetupProfileScreen(),
              '/main': (_) => const MainAppScreen(),

              // 🟢 CHAT ROUTES
              '/chat': (_) => _RemoteFeatureGate(featureKey: 'messaging_enabled', restricted: (remote) => remote.messagingRestricted, disabledMessage: 'Messaging is unavailable for this account or has been disabled by Luma.', child: const ChatScreen()),
              '/group_chat': (context) {
                final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
                return _RemoteFeatureGate(
                  featureKey: 'messaging_enabled',
                  additionalFeatureKeys: const ['groups_enabled'],
                  restricted: (remote) => remote.messagingRestricted,
                  disabledMessage: 'Group and channel messaging is currently unavailable.',
                  child: GroupChatScreen(
                    chatId: args?['chatId'] ?? '',
                    chatName: args?['chatName'] ?? 'Group',
                    chatAvatar: args?['chatAvatar'],
                  ),
                );
              },

              '/bot_store': (_) => const BotStoreScreen(),
              '/bot_creator': (_) => const BotCreatorScreen(),
              '/privacy_settings': (_) => const PrivacySettingsScreen(),
              '/security': (_) => const SecurityScreen(),
              '/blocked_users': (_) => const BlockedUsersScreen(),
              '/appearance': (_) => const AppearanceScreen(),
              '/language': (_) => const LanguageScreen(),
              '/public_profile': (_) => const PublicProfileScreen(),
              '/profile': (_) => const ProfileScreen(),
              '/create_group': (_) => _RemoteFeatureGate(featureKey: 'groups_enabled', restricted: (remote) => remote.groupCreationRestricted, disabledMessage: 'Group creation is currently unavailable.', child: const CreateGroupScreen()),
              '/create_channel': (_) => _RemoteFeatureGate(featureKey: 'groups_enabled', restricted: (remote) => remote.groupCreationRestricted, disabledMessage: 'Channel creation is currently unavailable.', child: const CreateChannelScreen()),
              '/status': (_) => _RemoteFeatureGate(featureKey: 'status_enabled', disabledMessage: 'Luma Status is temporarily unavailable.', child: const StatusScreen()),
              '/create_status': (_) => _RemoteFeatureGate(featureKey: 'status_enabled', disabledMessage: 'Luma Status is temporarily unavailable.', child: const CreateStatusScreen()),
              '/report': (_) => const ReportScreen(),
              '/appeal': (_) => const AppealScreen(),
              '/ai_chatbot': (_) => _RemoteFeatureGate(featureKey: 'ai_enabled', disabledMessage: 'Luma AI is temporarily unavailable.', child: const AIChatbotScreen()),
              '/ai_studio': (_) => _RemoteFeatureGate(featureKey: 'ai_enabled', disabledMessage: 'Luma AI is temporarily unavailable.', child: const AIStudioScreen()),
              '/premium': (_) => const LumaPremiumScreen(), // NEW PREMIUM SCREEN
              '/channel': (context) {
                final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
                return _RemoteFeatureGate(
                  featureKey: 'messaging_enabled',
                  additionalFeatureKeys: const ['groups_enabled'],
                  restricted: (remote) => remote.messagingRestricted,
                  disabledMessage: 'Group and channel messaging is currently unavailable.',
                  child: ChannelChatScreen(
                    channelId: args?['channelId'] as String? ?? '',
                    channelName: args?['channelName'] as String? ?? 'Channel',
                  ),
                );
              },
              '/calls': (_) => _RemoteFeatureGate(featureKey: 'calls_enabled', restricted: (remote) => remote.callingRestricted, disabledMessage: 'Calling is currently unavailable.', child: const CallScreen.pick()),
              '/global_search': (_) => const GlobalSearchScreen(),
              '/contacts': (_) => const ContactsScreen(),
              '/settings': (_) => const SettingsScreen(),
              '/notifications_settings': (_) => const NotificationsSettingsScreen(),
              '/data_storage': (_) => const DataStorageScreen(),
              '/account_settings': (_) => const AccountSettingsScreen(),
              '/bot_settings': (_) => const BotSettingsScreen(),
              '/invite_friends': (_) => const InviteFriendsScreen(),
              '/saved_messages': (_) => const SavedMessagesScreen(),
              '/archived_chats': (_) => const ArchivedChatsScreen(),
              '/restore_chats': (_) => const RestoreChatsScreen(),
            },
          );
        },
      ),
    );
  }
}


/// Enforces Owner-controlled feature switches and per-user restrictions at
/// navigation boundaries, including screens opened from notifications.
class _RemoteFeatureGate extends StatelessWidget {
  const _RemoteFeatureGate({
    required this.featureKey,
    required this.child,
    this.restricted,
    this.additionalFeatureKeys = const [],
    this.disabledMessage = 'This feature is temporarily unavailable.',
  });

  final String featureKey;
  final List<String> additionalFeatureKeys;
  final Widget child;
  final bool Function(AppRemoteConfigService)? restricted;
  final String disabledMessage;

  @override
  Widget build(BuildContext context) {
    return Consumer<AppRemoteConfigService>(
      builder: (context, remote, _) {
        final blocked = !remote.featureAllowed(featureKey) ||
            additionalFeatureKeys.any((key) => !remote.featureAllowed(key)) ||
            remote.isBanned ||
            (restricted?.call(remote) ?? false);
        if (!blocked) return child;
        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline_rounded, size: 48),
                  const SizedBox(height: 16),
                  Text(disabledMessage, textAlign: TextAlign.center),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// PUBLIC LINKS: group invitations, channel invitations and user profiles
// ═════════════════════════════════════════════════════════════════════════════
class _LumaDeepLinkHandler extends StatefulWidget {
  final String? currentUserId;
  final Widget child;

  const _LumaDeepLinkHandler({
    required this.currentUserId,
    required this.child,
  });

  @override
  State<_LumaDeepLinkHandler> createState() => _LumaDeepLinkHandlerState();
}

class _LumaDeepLinkHandlerState extends State<_LumaDeepLinkHandler> {
  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSubscription;
  Uri? _pendingUri;
  String? _lastHandledLink;

  @override
  void initState() {
    super.initState();
    _listenForLinks();
  }

  Future<void> _listenForLinks() async {
    _linkSubscription = _appLinks.uriLinkStream.listen(
      _receiveLink,
      onError: (Object error) =>
          debugPrint('Luma link listener error: $error'),
    );

    if (kIsWeb) {
      _receiveLink(Uri.base);
      return;
    }

    try {
      final initial = await _appLinks.getInitialLink();
      if (initial != null) _receiveLink(initial);
    } catch (error) {
      debugPrint('Could not read initial Luma link: $error');
    }
  }

  @override
  void didUpdateWidget(covariant _LumaDeepLinkHandler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentUserId != widget.currentUserId &&
        widget.currentUserId != null &&
        _pendingUri != null) {
      _openPendingLink();
    }
  }

  void _receiveLink(Uri uri) {
    final pathSegments =
        uri.pathSegments.where((part) => part.isNotEmpty).toList();
    // aurachat://group/code stores "group" as the URI host, not a path segment.
    final segments = uri.scheme == 'aurachat' && uri.host.isNotEmpty
        ? [uri.host, ...pathSegments]
        : pathSegments;
    // The generated Android build manifest also supports luma://invite/...
    // so the web fallback's "Open in app" action works on release builds.
    final isSupportedPath = segments.length >= 2 &&
        const {'join', 'group', 'channel', 'user', 'sticker-pack'}.contains(segments.first);
    final hasJoinQuery = uri.queryParameters['join']?.trim().isNotEmpty == true;
    if (!isSupportedPath && !hasJoinQuery) return;

    _pendingUri = uri;
    if (widget.currentUserId != null) _openPendingLink();
  }

  void _openPendingLink() {
    final uri = _pendingUri;
    if (uri == null || widget.currentUserId == null) return;
    final key = uri.toString();
    if (_lastHandledLink == key) return;

    final pathSegments =
        uri.pathSegments.where((part) => part.isNotEmpty).toList();
    final segments = uri.scheme == 'aurachat' && uri.host.isNotEmpty
        ? [uri.host, ...pathSegments]
        : pathSegments;
    final queryCode = uri.queryParameters['join']?.trim();
    final kind = segments.isNotEmpty ? segments.first : '';
    final value = segments.length > 1 ? segments[1].trim() : '';
    final code = kind == 'join' || kind == 'group' || kind == 'channel'
        ? value
        : queryCode ?? '';

    if (kind == 'sticker-pack' && value.isNotEmpty) {
      _lastHandledLink = key;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder: (_) => StickerPackViewerScreen(
              packId: value,
              uid: widget.currentUserId!,
              onSend: (_, __) {},
            ),
          ),
        );
      });
      return;
    }

    if (code.isNotEmpty) {
      _lastHandledLink = key;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder: (_) => InvitationScreen(inviteCode: code),
          ),
        );
      });
      return;
    }

    if (kind == 'user' && value.isNotEmpty) {
      _lastHandledLink = key;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        navigatorKey.currentState?.pushNamed(
          '/public_profile',
          arguments: {'userId': value},
        );
      });
    }
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ═════════════════════════════════════════════════════════════════════════════
// APP LOCK WRAPPER
// ═════════════════════════════════════════════════════════════════════════════
class _AppLockWrapper extends StatefulWidget {
  final Widget child;
  const _AppLockWrapper({required this.child});

  @override
  State<_AppLockWrapper> createState() => _AppLockWrapperState();
}

class _AppLockWrapperState extends State<_AppLockWrapper> {
  @override
  Widget build(BuildContext context) {
    final settingsProvider = Provider.of<SettingsProvider>(context);
    if (settingsProvider.isLocked) {
      return LockScreen(onUnlocked: settingsProvider.unlock);
    }

    final app = CallListener(child: widget.child);

    final currentUser = FirebaseAuth.instance.currentUser;
    final userId = currentUser?.uid;

    if (userId == null) return app;

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance.collection('users').doc(userId).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return app;
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) return app;

        final userData = snapshot.data?.data() as Map<String, dynamic>?;
        if (userData == null) return app;

        final isBanned = userData['is_banned'] == true;
        final bannedUntil = userData['banned_until'] as Timestamp?;

        if (isBanned && bannedUntil != null) {
          final banExpiry = bannedUntil.toDate();
          if (DateTime.now().isAfter(banExpiry)) {
            FirebaseFirestore.instance.collection('users').doc(userId).update({
              'is_banned': false, 'banned_until': null, 'ban_reason': null, 'ban_report_id': null, 'ban_level': null,
            }).catchError((_) {});
            return app;
          }
        }

        if (isBanned) {
          final banStatus = {
            'is_banned': true, 'banned_until': bannedUntil?.toDate(), 'ban_reason': userData['ban_reason'],
            'ban_level': userData['ban_level'], 'ban_report_id': userData['ban_report_id'],
          };
          return BannedScreen(banStatus: banStatus);
        }

        return app;
      },
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// LOCK SCREEN
// ═════════════════════════════════════════════════════════════════════════════
class LockScreen extends StatefulWidget {
  final VoidCallback onUnlocked;
  const LockScreen({super.key, required this.onUnlocked});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  bool _isAuthenticating = false;
  bool _showPasscode = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _attemptAutoAuth());
  }

  Future<void> _attemptAutoAuth() async {
    if (_isAuthenticating) return;
    _isAuthenticating = true;

    final settingsProvider = Provider.of<SettingsProvider>(context, listen: false);

    if (settingsProvider.biometricLock) {
      final localAuth = LocalAuthentication();
      try {
        final didAuth = await localAuth.authenticate(
          localizedReason: 'Unlock Luma Chat',
          authMessages: const [
            AndroidAuthMessages(signInTitle: 'Biometric Authentication', cancelButton: 'Cancel'),
            IOSAuthMessages(cancelButton: 'Cancel'),
          ],
          options: const AuthenticationOptions(biometricOnly: false, stickyAuth: true, useErrorDialogs: true),
        );

        if (didAuth && mounted) {
          widget.onUnlocked();
          return;
        }
      } catch (e) {
        debugPrint('Biometric auth failed: $e');
      }
    }

    if (settingsProvider.appPasscode && mounted) {
      setState(() => _showPasscode = true);
    }
    _isAuthenticating = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: _showPasscode
              ? _PasscodeEntry(
                  correctPasscode: Provider.of<SettingsProvider>(context, listen: false).passcode,
                  onUnlocked: widget.onUnlocked,
                  onCancel: () => setState(() => _showPasscode = false),
                )
              : _buildPrompt(theme),
        ),
      ),
    );
  }

  Widget _buildPrompt(ThemeData theme) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(color: theme.colorScheme.primary.withOpacity(0.15), shape: BoxShape.circle),
          child: Icon(Icons.lock_outline, size: 48, color: theme.colorScheme.primary),
        ),
        const SizedBox(height: 32),
        Text('Luma is Locked', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Text('Authentication required to continue', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.5))),
        const SizedBox(height: 48),
        GestureDetector(
          onTap: () {
            final sp = Provider.of<SettingsProvider>(context, listen: false);
            if (sp.appPasscode) setState(() => _showPasscode = true);
            else _attemptAutoAuth();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
            decoration: BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(30)),
            child: const Text('Enter Passcode', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
          ),
        ),
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// PASSCODE ENTRY (app lock)
// ═════════════════════════════════════════════════════════════════════════════
class _PasscodeEntry extends StatefulWidget {
  final String correctPasscode;
  final VoidCallback onUnlocked;
  final VoidCallback onCancel;

  const _PasscodeEntry({required this.correctPasscode, required this.onUnlocked, required this.onCancel});

  @override
  State<_PasscodeEntry> createState() => _PasscodeEntryState();
}

class _PasscodeEntryState extends State<_PasscodeEntry> {
  String _entered = '';
  String _error = '';

  void _onDigit(String d) {
    if (_entered.length < 6) {
      setState(() { _entered += d; _error = ''; });
      if (_entered.length == 6) _verify();
    }
  }

  void _onBackspace() {
    if (_entered.isNotEmpty) {
      setState(() { _entered = _entered.substring(0, _entered.length - 1); _error = ''; });
    }
  }

  void _verify() {
    if (_entered == widget.correctPasscode) widget.onUnlocked();
    else setState(() { _error = 'Incorrect passcode'; _entered = ''; });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.pin_outlined, size: 32, color: theme.colorScheme.primary),
          const SizedBox(height: 24),
          Text('Enter Passcode', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 32),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(6, (i) {
              final filled = i < _entered.length;
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 8),
                width: 16, height: 16,
                decoration: BoxDecoration(shape: BoxShape.circle, color: filled ? theme.colorScheme.primary : theme.dividerColor),
              );
            }),
          ),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(_error, style: const TextStyle(color: Colors.redAccent, fontSize: 14)),
          ],
          const SizedBox(height: 40),
          SizedBox(
            width: 300,
            child: GridView.count(
              shrinkWrap: true, crossAxisCount: 3, childAspectRatio: 1.2,
              physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 16, crossAxisSpacing: 16,
              children: [
                for (var i = 1; i <= 9; i++) _digit(i.toString()),
                _action(Icons.fingerprint, () {
                  final sp = Provider.of<SettingsProvider>(context, listen: false);
                  if (sp.biometricLock) _tryBiometric();
                }),
                _digit('0'),
                _action(Icons.backspace_outlined, _onBackspace),
              ],
            ),
          ),
          const SizedBox(height: 24),
          TextButton(onPressed: widget.onCancel, child: const Text('Cancel')),
        ],
      ),
    );
  }

  Future<void> _tryBiometric() async {
    final localAuth = LocalAuthentication();
    try {
      final ok = await localAuth.authenticate(localizedReason: 'Unlock Luma Chat', options: const AuthenticationOptions(biometricOnly: false, stickyAuth: true));
      if (ok && mounted) widget.onUnlocked();
    } catch (e) {
      debugPrint('Biometric retry failed: $e');
    }
  }

  Widget _digit(String d) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: () => _onDigit(d),
      child: Container(
        decoration: BoxDecoration(color: theme.brightness == Brightness.dark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.04), borderRadius: BorderRadius.circular(20), border: Border.all(color: theme.dividerColor)),
        child: Center(child: Text(d, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w500))),
      ),
    );
  }

  Widget _action(IconData icon, VoidCallback onTap) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(color: theme.brightness == Brightness.dark ? Colors.white.withOpacity(0.04) : Colors.black.withOpacity(0.02), borderRadius: BorderRadius.circular(20), border: Border.all(color: theme.dividerColor)),
        child: Center(child: Icon(icon, color: theme.colorScheme.onSurface.withOpacity(0.6), size: 24)),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// CONNECTIVITY SERVICE (Background Only)
// ═════════════════════════════════════════════════════════════════════════════
class ConnectivityService {
  static final ConnectivityService _i = ConnectivityService._();
  factory ConnectivityService() => _i;
  ConnectivityService._();

  StreamSubscription<ConnectivityResult>? _sub;
  final ValueNotifier<bool> isOnline = ValueNotifier(true);

  void initialize() {
    _sub?.cancel();
    _sub = Connectivity().onConnectivityChanged.listen((result) {
      isOnline.value = result != ConnectivityResult.none;
    });
    _checkNow();
  }

  Future<void> _checkNow() async {
    try {
      final result = await Connectivity().checkConnectivity();
      isOnline.value = result != ConnectivityResult.none;
    } catch (_) {}
  }

  Future<bool> checkOnline() async {
    try {
      final result = await Connectivity().checkConnectivity();
      return result != ConnectivityResult.none;
    } catch (_) {
      return true;
    }
  }

  void dispose() {
    _sub?.cancel();
    isOnline.dispose();
  }
}
