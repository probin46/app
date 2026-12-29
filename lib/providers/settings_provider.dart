import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/app_localizations.dart';

class SettingsProvider extends ChangeNotifier {
  final _prefs = SharedPreferences.getInstance();
  static const _secureStorage = FlutterSecureStorage();
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  // Security Settings
  bool _twoStepVerification = false;
  bool _appPasscode = false;
  bool _biometricLock = false;
  String _passcode = '';
  int _autoLockTimeout = 5;

  // Notification Settings
  bool _messageTones = true;
  bool _groupNotifications = true;
  bool _channelNotifications = true;
  bool _voiceVideoCalls = true;
  bool _inAppSounds = true;
  bool _inAppVibrate = true;
  bool _showPreview = true;

  // Call Ringtone
  String _callRingtone = 'system';
  String? _callRingtoneUri;

  // Privacy Settings
  bool _phoneNumberVisible = true;
  bool _lastSeenVisible = true;
  bool _profilePhotoVisible = true;
  bool _forwardedMessages = true;
  bool _addToGroups = true;
  bool _voiceVideoCallsVisible = true;
  bool _findByPhone = true;
  bool _findByUsername = true;

  // Theme
  ThemeMode _themeMode = ThemeMode.dark;
  String? _premiumThemeId;

  // Language
  String _language = 'en';

  // Data Storage
  bool _autoDownloadMedia = true;
  bool _autoDownloadDocuments = false;
  bool _saveToGallery = true;
  String? _defaultWallpaper;

  // =========================================================================
  // APP LOCK TRACKING
  // =========================================================================
  DateTime? _lastBackgroundTime;
  bool _isLocked = false;
  Timer? _foregroundTimer;

  bool get isLocked => _isLocked;

  void startForegroundTimer() {
    _foregroundTimer?.cancel();
    _prefs.then((prefs) => prefs.setBool('app_in_foreground', true));
    _foregroundTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      final prefs = await _prefs;
      await prefs.setInt(
          'last_foreground_time', DateTime.now().millisecondsSinceEpoch);
    });
    _prefs.then((prefs) => prefs.setInt(
        'last_foreground_time', DateTime.now().millisecondsSinceEpoch));
  }

  void stopForegroundTimer() {
    _prefs.then((prefs) => prefs.setBool('app_in_foreground', false));
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
  }

  Future<void> onAppBackground() async {
    stopForegroundTimer();

    if (!_appPasscode && !_biometricLock) return;

    final now = DateTime.now();
    _lastBackgroundTime = now;
    final prefs = await _prefs;
    await prefs.setInt('last_background_time', now.millisecondsSinceEpoch);
    await prefs.setBool('has_ever_backgrounded', true);

    if (_isLocked) {
      await prefs.setBool('app_is_locked', true);
    }
  }

  Future<bool> shouldShowLockScreen() async {
    if (!_appPasscode && !_biometricLock) return false;
    if (_isLocked) return true;

    final prefs = await _prefs;

    final wasLocked = prefs.getBool('app_is_locked') ?? false;
    if (wasLocked) {
      _isLocked = true;
      notifyListeners();
      return true;
    }

    final lastBg = prefs.getInt('last_background_time');
    final lastFg = prefs.getInt('last_foreground_time');
    final lastKnownTime = lastBg ?? lastFg;

    if (lastKnownTime == null) return false;

    final lastTime = DateTime.fromMillisecondsSinceEpoch(lastKnownTime);
    final now = DateTime.now();
    final diffMinutes = now.difference(lastTime).inMinutes;

    debugPrint(
        'App lock check: last = $lastTime, now = $now, diff = $diffMinutes min, timeout = $_autoLockTimeout min');

    if (diffMinutes >= _autoLockTimeout) {
      _isLocked = true;
      await prefs.setBool('app_is_locked', true);
      await prefs.remove('last_background_time');
      await prefs.remove('last_foreground_time');
      notifyListeners();
      return true;
    }

    await prefs.remove('last_background_time');
    _lastBackgroundTime = null;
    return false;
  }

  Future<void> unlock() async {
    _isLocked = false;
    final prefs = await _prefs;
    await prefs.remove('last_background_time');
    await prefs.remove('last_foreground_time');
    await prefs.setBool('app_is_locked', false);
    notifyListeners();
  }

  Future<void> lock() async {
    _isLocked = true;
    final prefs = await _prefs;
    await prefs.setBool('app_is_locked', true);
    notifyListeners();
  }
  // =========================================================================
  // END APP LOCK TRACKING
  // =========================================================================

  // Getters
  bool get twoStepVerification => _twoStepVerification;
  bool get appPasscode => _appPasscode;
  bool get biometricLock => _biometricLock;
  String get passcode => _passcode;
  int get autoLockTimeout => _autoLockTimeout;
  bool get passcodeLock => _appPasscode;

  bool get messageTones => _messageTones;
  bool get groupNotifications => _groupNotifications;
  bool get channelNotifications => _channelNotifications;
  bool get voiceVideoCalls => _voiceVideoCalls;
  bool get inAppSounds => _inAppSounds;
  bool get inAppVibrate => _inAppVibrate;
  bool get showPreview => _showPreview;

  String get callRingtone => _callRingtone;
  String? get callRingtoneUri => _callRingtoneUri;

  bool get phoneNumberVisible => _phoneNumberVisible;
  bool get lastSeenVisible => _lastSeenVisible;
  bool get profilePhotoVisible => _profilePhotoVisible;
  bool get forwardedMessages => _forwardedMessages;
  bool get addToGroups => _addToGroups;
  bool get voiceVideoCallsVisible => _voiceVideoCallsVisible;
  bool get findByPhone => _findByPhone;
  bool get findByUsername => _findByUsername;

  ThemeMode get themeMode => _themeMode;
  String? get premiumThemeId => _premiumThemeId;
  String get language => _language;

  bool get autoDownloadMedia => _autoDownloadMedia;
  bool get autoDownloadDocuments => _autoDownloadDocuments;
  bool get saveToGallery => _saveToGallery;
  String? get defaultWallpaper => _defaultWallpaper;

  SettingsProvider() {
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await _prefs;

    _twoStepVerification = prefs.getBool('two_step_verification') ?? false;
    _appPasscode = prefs.getBool('app_passcode') ?? false;
    _biometricLock = prefs.getBool('biometric_lock') ?? false;
    _passcode = await _secureStorage.read(key: 'app_lock_passcode') ?? '';
    if (_passcode.isEmpty) {
      // One-time migration from the previous plaintext preference value.
      final legacyPasscode = prefs.getString('passcode');
      if (legacyPasscode != null && legacyPasscode.isNotEmpty) {
        _passcode = legacyPasscode;
        await _secureStorage.write(key: 'app_lock_passcode', value: legacyPasscode);
        await prefs.remove('passcode');
      }
    }
    _autoLockTimeout = prefs.getInt('auto_lock_timeout') ?? 5;

    _isLocked = prefs.getBool('app_is_locked') ?? false;

    _messageTones = prefs.getBool('message_tones') ?? true;
    _groupNotifications = prefs.getBool('group_notifications') ?? true;
    _channelNotifications = prefs.getBool('channel_notifications') ?? true;
    _voiceVideoCalls = prefs.getBool('voice_video_calls') ?? true;
    _inAppSounds = prefs.getBool('in_app_sounds') ?? true;
    _inAppVibrate = prefs.getBool('in_app_vibrate') ?? true;
    _showPreview = prefs.getBool('show_preview') ?? true;

    _callRingtone = prefs.getString('call_ringtone') ?? 'system';
    _callRingtoneUri = prefs.getString('call_ringtone_uri');

    _phoneNumberVisible = prefs.getBool('phone_number_visible') ?? true;
    _lastSeenVisible = prefs.getBool('last_seen_visible') ?? true;
    _profilePhotoVisible = prefs.getBool('profile_photo_visible') ?? true;
    _forwardedMessages = prefs.getBool('forwarded_messages') ?? true;
    _addToGroups = prefs.getBool('add_to_groups') ?? true;
    _voiceVideoCallsVisible =
        prefs.getBool('voice_video_calls_visible') ?? true;
    _findByPhone = prefs.getBool('find_by_phone') ?? true;
    _findByUsername = prefs.getBool('find_by_username') ?? true;

    final themeString = prefs.getString('theme_mode') ?? 'dark';
    _themeMode = themeString == 'light'
        ? ThemeMode.light
        : themeString == 'system'
            ? ThemeMode.system
            : ThemeMode.dark;

    _language = prefs.getString('language') ?? 'en';
    AppLocalizations.currentLanguage = _language;

    _autoDownloadMedia = prefs.getBool('auto_download_media') ?? true;
    _autoDownloadDocuments =
        prefs.getBool('auto_download_documents') ?? false;
    _saveToGallery = prefs.getBool('save_to_gallery') ?? true;
    _defaultWallpaper = prefs.getString('default_wallpaper');
    _premiumThemeId = prefs.getString('premium_theme_id');

    notifyListeners();
    _syncFromFirebase();
  }

  String? _mockUserId;

  void setMockUserId(String? id) {
    if (_mockUserId == id) return;
    _mockUserId = id;
    if (_auth.currentUser == null) _watchSettingsForUser(id);
  }

  StreamSubscription<User?>? _authSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _settingsSubscription;

  void _watchSettingsForUser(String? userId) {
    _settingsSubscription?.cancel();
    if (userId == null || userId.isEmpty) return;
    _settingsSubscription = _firestore
        .collection('user_settings')
        .doc(userId)
        .snapshots()
        .listen((doc) {
      if (!doc.exists) return;
      final data = doc.data()!;
      _twoStepVerification = data['two_step_verification'] ?? _twoStepVerification;
      _appPasscode = data['app_passcode'] ?? _appPasscode;
      _biometricLock = data['biometric_lock'] ?? _biometricLock;
      final remoteTimeout = data['auto_lock_timeout'];
      if (remoteTimeout is num) _autoLockTimeout = remoteTimeout.toInt();

      _messageTones = data['message_tones'] ?? _messageTones;
      _groupNotifications = data['group_notifications'] ?? _groupNotifications;
      _channelNotifications = data['channel_notifications'] ?? _channelNotifications;
      _voiceVideoCalls = data['voice_video_calls'] ?? _voiceVideoCalls;
      _inAppSounds = data['in_app_sounds'] ?? _inAppSounds;
      _inAppVibrate = data['in_app_vibrate'] ?? _inAppVibrate;
      _showPreview = data['show_preview'] ?? _showPreview;
      _callRingtone = data['call_ringtone'] ?? _callRingtone;
      _callRingtoneUri = data['call_ringtone_uri'] as String? ?? _callRingtoneUri;

      _phoneNumberVisible = data['phone_number_visible'] ?? _phoneNumberVisible;
      _lastSeenVisible = data['last_seen_visible'] ?? _lastSeenVisible;
      _profilePhotoVisible = data['profile_photo_visible'] ?? _profilePhotoVisible;
      _forwardedMessages = data['forwarded_messages'] ?? _forwardedMessages;
      _addToGroups = data['add_to_groups'] ?? _addToGroups;
      _voiceVideoCallsVisible = data['voice_video_calls_visible'] ?? _voiceVideoCallsVisible;
      _findByPhone = data['find_by_phone'] ?? _findByPhone;
      _findByUsername = data['find_by_username'] ?? _findByUsername;

      final themeString = data['theme_mode'] ?? 'dark';
      _themeMode = themeString == 'light'
          ? ThemeMode.light
          : themeString == 'system' ? ThemeMode.system : ThemeMode.dark;
      _language = data['language'] ?? _language;
      AppLocalizations.currentLanguage = _language;
      _autoDownloadMedia = data['auto_download_media'] ?? _autoDownloadMedia;
      _autoDownloadDocuments = data['auto_download_documents'] ?? _autoDownloadDocuments;
      _saveToGallery = data['save_to_gallery'] ?? _saveToGallery;
      _defaultWallpaper = data['default_wallpaper'] as String? ?? _defaultWallpaper;
      _premiumThemeId = data['premium_theme_id'] as String? ?? _premiumThemeId;
      _cacheRemoteSettings(data);
      notifyListeners();
    }, onError: (Object error) {
      debugPrint('Settings realtime sync error: $error');
    });
  }

  Future<void> _cacheRemoteSettings(Map<String, dynamic> data) async {
    final prefs = await _prefs;
    const boolKeys = <String>[
      'two_step_verification', 'app_passcode', 'biometric_lock',
      'message_tones', 'group_notifications', 'channel_notifications',
      'voice_video_calls', 'in_app_sounds', 'in_app_vibrate', 'show_preview',
      'phone_number_visible', 'last_seen_visible', 'profile_photo_visible',
      'forwarded_messages', 'add_to_groups', 'voice_video_calls_visible',
      'find_by_phone', 'find_by_username', 'auto_download_media',
      'auto_download_documents', 'save_to_gallery',
    ];
    for (final key in boolKeys) {
      final value = data[key];
      if (value is bool) await prefs.setBool(key, value);
    }
    final timeout = data['auto_lock_timeout'];
    if (timeout is num) await prefs.setInt('auto_lock_timeout', timeout.toInt());
    final themeId = data['premium_theme_id'];
    if (themeId is String) await prefs.setString('premium_theme_id', themeId);
    final defaultWallpaper = data['default_wallpaper'];
    if (defaultWallpaper is String) await prefs.setString('default_wallpaper', defaultWallpaper);
    for (final key in const ['language']) {
      final value = data[key];
      if (value is String) await prefs.setString(key, value);
    }
    final ringtone = data['call_ringtone'];
    if (ringtone is String) await prefs.setString('call_ringtone', ringtone);
    final ringtoneUri = data['call_ringtone_uri'];
    if (ringtoneUri is String) {
      await prefs.setString('call_ringtone_uri', ringtoneUri);
    }
    final theme = data['theme_mode'];
    if (theme is String) await prefs.setString('theme_mode', theme);
  }

  Future<void> _syncFromFirebase() async {
    final prefs = await _prefs;
    _authSubscription ??= _auth.authStateChanges().listen((user) {
      _watchSettingsForUser(user?.uid ?? _mockUserId ?? prefs.getString('mock_user_id'));
    });
    _watchSettingsForUser(_auth.currentUser?.uid ?? _mockUserId ?? prefs.getString('mock_user_id'));
  }

  Future<void> _saveToFirebase() async {
    try {
      final userId = _auth.currentUser?.uid ?? _mockUserId;
      if (userId == null) return;

      await _firestore.collection('user_settings').doc(userId).set({
        'user_id': userId,
        'two_step_verification': _twoStepVerification,
        'app_passcode': _appPasscode,
        'biometric_lock': _biometricLock,
        'auto_lock_timeout': _autoLockTimeout,
        'phone_number_visible': _phoneNumberVisible,
        'last_seen_visible': _lastSeenVisible,
        'profile_photo_visible': _profilePhotoVisible,
        'forwarded_messages': _forwardedMessages,
        'add_to_groups': _addToGroups,
        'voice_video_calls_visible': _voiceVideoCallsVisible,
        'find_by_phone': _findByPhone,
        'find_by_username': _findByUsername,
        'auto_download_media': _autoDownloadMedia,
        'auto_download_documents': _autoDownloadDocuments,
        'save_to_gallery': _saveToGallery,
        'default_wallpaper': _defaultWallpaper,
        'theme_mode': _themeMode == ThemeMode.light
            ? 'light'
            : _themeMode == ThemeMode.system
                ? 'system'
                : 'dark',
        'language': _language,
        'message_tones': _messageTones,
        'group_notifications': _groupNotifications,
        'channel_notifications': _channelNotifications,
        'voice_video_calls': _voiceVideoCalls,
        'in_app_sounds': _inAppSounds,
        'in_app_vibrate': _inAppVibrate,
        'show_preview': _showPreview,
        'call_ringtone': _callRingtone,
        'call_ringtone_uri': _callRingtoneUri,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Save to Firebase error: $e');
    }
  }

  // ─── Privacy loader helper for privacy screen ───
  void applyPrivacySettings(Map<String, dynamic> d) {
    _phoneNumberVisible =
        d['phone_number_visible'] as bool? ?? _phoneNumberVisible;
    _lastSeenVisible =
        d['last_seen_visible'] as bool? ?? _lastSeenVisible;
    _profilePhotoVisible =
        d['profile_photo_visible'] as bool? ?? _profilePhotoVisible;
    _forwardedMessages =
        d['forwarded_messages'] as bool? ?? _forwardedMessages;
    _addToGroups = d['add_to_groups'] as bool? ?? _addToGroups;
    _voiceVideoCallsVisible =
        d['voice_video_calls_visible'] as bool? ??
            _voiceVideoCallsVisible;
    _findByPhone = d['find_by_phone'] as bool? ?? _findByPhone;
    _findByUsername =
        d['find_by_username'] as bool? ?? _findByUsername;
    _biometricLock = d['biometric_lock'] as bool? ?? _biometricLock;
    notifyListeners();
  }

  // ─── Security setters ───
  Future<void> setTwoStepVerification(bool value) async {
    _twoStepVerification = value;
    final prefs = await _prefs;
    await prefs.setBool('two_step_verification', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setAppPasscode(bool value) async {
    _appPasscode = value;
    final prefs = await _prefs;
    await prefs.setBool('app_passcode', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setBiometricLock(bool value) async {
    _biometricLock = value;
    final prefs = await _prefs;
    await prefs.setBool('biometric_lock', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setPasscode(String value) async {
    _passcode = value;
    await _secureStorage.write(key: 'app_lock_passcode', value: value);
    final prefs = await _prefs;
    await prefs.remove('passcode');
    notifyListeners();
  }

  Future<void> setAutoLockTimeout(int value) async {
    _autoLockTimeout = value;
    final prefs = await _prefs;
    await prefs.setInt('auto_lock_timeout', value);
    notifyListeners();
    await _saveToFirebase();
  }

  // ─── Notification setters ───
  Future<void> setMessageTones(bool value) async {
    _messageTones = value;
    final prefs = await _prefs;
    await prefs.setBool('message_tones', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setGroupNotifications(bool value) async {
    _groupNotifications = value;
    final prefs = await _prefs;
    await prefs.setBool('group_notifications', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setChannelNotifications(bool value) async {
    _channelNotifications = value;
    final prefs = await _prefs;
    await prefs.setBool('channel_notifications', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setVoiceVideoCalls(bool value) async {
    _voiceVideoCalls = value;
    final prefs = await _prefs;
    await prefs.setBool('voice_video_calls', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setInAppSounds(bool value) async {
    _inAppSounds = value;
    final prefs = await _prefs;
    await prefs.setBool('in_app_sounds', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setInAppVibrate(bool value) async {
    _inAppVibrate = value;
    final prefs = await _prefs;
    await prefs.setBool('in_app_vibrate', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setShowPreview(bool value) async {
    _showPreview = value;
    final prefs = await _prefs;
    await prefs.setBool('show_preview', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setCallRingtone(String ringtoneId) async {
    _callRingtone = ringtoneId;
    final prefs = await _prefs;
    await prefs.setString('call_ringtone', ringtoneId);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setCallRingtoneUri(String? uri) async {
    _callRingtoneUri = uri;
    final prefs = await _prefs;
    if (uri == null || uri.isEmpty) {
      await prefs.remove('call_ringtone_uri');
    } else {
      await prefs.setString('call_ringtone_uri', uri);
    }
    notifyListeners();
    await _saveToFirebase();
  }

  // ─── Privacy setters ───
  Future<void> setPhoneNumberVisible(bool value) async {
    _phoneNumberVisible = value;
    final prefs = await _prefs;
    await prefs.setBool('phone_number_visible', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setLastSeenVisible(bool value) async {
    _lastSeenVisible = value;
    final prefs = await _prefs;
    await prefs.setBool('last_seen_visible', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setProfilePhotoVisible(bool value) async {
    _profilePhotoVisible = value;
    final prefs = await _prefs;
    await prefs.setBool('profile_photo_visible', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setForwardedMessages(bool value) async {
    _forwardedMessages = value;
    final prefs = await _prefs;
    await prefs.setBool('forwarded_messages', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setAddToGroups(bool value) async {
    _addToGroups = value;
    final prefs = await _prefs;
    await prefs.setBool('add_to_groups', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setVoiceVideoCallsVisible(bool value) async {
    _voiceVideoCallsVisible = value;
    final prefs = await _prefs;
    await prefs.setBool('voice_video_calls_visible', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setFindByPhone(bool value) async {
    _findByPhone = value;
    final prefs = await _prefs;
    await prefs.setBool('find_by_phone', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setFindByUsername(bool value) async {
    _findByUsername = value;
    final prefs = await _prefs;
    await prefs.setBool('find_by_username', value);
    notifyListeners();
    await _saveToFirebase();
  }

  // ─── Theme ───
  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    final prefs = await _prefs;
    String modeString = 'dark';
    if (mode == ThemeMode.light) modeString = 'light';
    if (mode == ThemeMode.system) modeString = 'system';
    await prefs.setString('theme_mode', modeString);
    notifyListeners();
    _saveToFirebase();
  }

  // ─── Language ───
  Future<void> setLanguage(String lang) async {
    _language = lang;
    AppLocalizations.currentLanguage = lang;
    final prefs = await _prefs;
    await prefs.setString('language', lang);
    notifyListeners();
    _saveToFirebase();
  }

  // ─── Data storage setters ───
  Future<void> setAutoDownloadMedia(bool value) async {
    _autoDownloadMedia = value;
    final prefs = await _prefs;
    await prefs.setBool('auto_download_media', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setAutoDownloadDocuments(bool value) async {
    _autoDownloadDocuments = value;
    final prefs = await _prefs;
    await prefs.setBool('auto_download_documents', value);
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setDefaultWallpaper(String? value) async {
    _defaultWallpaper = value;
    final prefs = await _prefs;
    if (value == null || value.isEmpty) {
      await prefs.remove('default_wallpaper');
    } else {
      await prefs.setString('default_wallpaper', value);
    }
    notifyListeners();
    await _saveToFirebase();
  }

  Future<void> setSaveToGallery(bool value) async {
    _saveToGallery = value;
    final prefs = await _prefs;
    await prefs.setBool('save_to_gallery', value);
    notifyListeners();
    await _saveToFirebase();
  }

  // ─── Reset ───
  Future<void> resetSettings() async {
    final prefs = await _prefs;
    // Clear only app preference keys; preserve login/session and saved accounts.
    for (final key in prefs.getKeys().where((k) => k.startsWith('setting_') || const [
      'two_step_verification','app_passcode','biometric_lock','passcode','auto_lock_timeout',
      'message_tones','group_notifications','channel_notifications','voice_video_calls',
      'in_app_sounds','in_app_vibrate','show_preview','call_ringtone','call_ringtone_uri',
      'phone_number_visible','last_seen_visible','profile_photo_visible','forwarded_messages',
      'add_to_groups','voice_video_calls_visible','find_by_phone','find_by_username',
      'theme_mode','language','auto_download_media','auto_download_documents','save_to_gallery',
      'app_is_locked','last_background_time','last_foreground_time','has_ever_backgrounded',
    ].contains(k)).toList()) {
      await prefs.remove(key);
    }

    try {
      final userId = _auth.currentUser?.uid ?? _mockUserId;
      if (userId != null) {
        await _firestore
            .collection('user_settings')
            .doc(userId)
            .delete();
      }
    } catch (e) {
      debugPrint('Reset Firestore error: $e');
    }

    await _secureStorage.delete(key: 'app_lock_passcode');
    _twoStepVerification = false;
    _appPasscode = false;
    _biometricLock = false;
    _passcode = '';
    _autoLockTimeout = 5;
    _isLocked = false;

    _messageTones = true;
    _groupNotifications = true;
    _channelNotifications = true;
    _voiceVideoCalls = true;
    _inAppSounds = true;
    _inAppVibrate = true;
    _showPreview = true;
    _callRingtone = 'system';
    _callRingtoneUri = null;

    _phoneNumberVisible = true;
    _lastSeenVisible = true;
    _profilePhotoVisible = true;
    _forwardedMessages = true;
    _addToGroups = true;
    _voiceVideoCallsVisible = true;
    _findByPhone = true;
    _findByUsername = true;

    _themeMode = ThemeMode.dark;
    _language = 'en';
    AppLocalizations.currentLanguage = 'en';

    _autoDownloadMedia = true;
    _autoDownloadDocuments = false;
    _saveToGallery = true;

    notifyListeners();
  }

  @override
  void dispose() {
    _settingsSubscription?.cancel();
    _authSubscription?.cancel();
    _foregroundTimer?.cancel();
    super.dispose();
  }

}
