import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../../providers/settings_provider.dart';

class NotificationsSettingsScreen extends StatefulWidget {
  const NotificationsSettingsScreen({super.key});

  @override
  State<NotificationsSettingsScreen> createState() =>
      _NotificationsSettingsScreenState();
}

class _NotificationsSettingsScreenState
    extends State<NotificationsSettingsScreen> {
  String _selectedRingtone = 'system';
  String? _selectedRingtoneUri;

  @override
  void initState() {
    super.initState();
    _loadRingtone();
  }

  Future<void> _loadRingtone() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _selectedRingtone = prefs.getString('call_ringtone') ?? 'system';
      _selectedRingtoneUri = prefs.getString('call_ringtone_uri');
    });
  }

  Future<void> _pickSystemRingtone() async {
    try {
      final uri = await const MethodChannel('com.lumachat.app/system_ringtone')
          .invokeMethod<String>('pickCallRingtone', {'uri': _selectedRingtoneUri});
      if (uri == null) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('call_ringtone', 'system');
      await prefs.setString('call_ringtone_uri', uri);
      if (mounted) {
        setState(() {
          _selectedRingtone = 'system';
          _selectedRingtoneUri = uri;
        });
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not open system sounds')),
      );
    }
  }

  Future<void> _requestNotificationPermission() async {
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
      criticalAlert: true,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          settings.authorizationStatus == AuthorizationStatus.authorized
              ? 'Notifications enabled'
              : 'Notifications permission denied. Enable in settings.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settingsProvider = Provider.of<SettingsProvider>(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Notifications'),
        backgroundColor: theme.scaffoldBackgroundColor,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _sectionTitle(theme, 'MESSAGE NOTIFICATIONS'),

          _toggleTile(
            theme,
            icon: Icons.message_outlined,
            title: 'Message Tones',
            subtitle: 'Play sound for new messages',
            value: settingsProvider.messageTones,
            onChanged: (v) => settingsProvider.setMessageTones(v),
          ),
          _toggleTile(
            theme,
            icon: Icons.group_outlined,
            title: 'Group Notifications',
            subtitle: 'Notifications for group messages',
            value: settingsProvider.groupNotifications,
            onChanged: (v) => settingsProvider.setGroupNotifications(v),
          ),
          _toggleTile(
            theme,
            icon: Icons.campaign_outlined,
            title: 'Channel Notifications',
            subtitle: 'Notifications for channel updates',
            value: settingsProvider.channelNotifications,
            onChanged: (v) =>
                settingsProvider.setChannelNotifications(v),
          ),

          Divider(height: 0.5, color: theme.dividerColor),

          _sectionTitle(theme, 'CALL NOTIFICATIONS'),
          _toggleTile(
            theme,
            icon: Icons.call_outlined,
            title: 'Voice & Video Calls',
            subtitle: 'Notifications for incoming calls',
            value: settingsProvider.voiceVideoCalls,
            onChanged: (v) => settingsProvider.setVoiceVideoCalls(v),
          ),
          _ringtoneTile(theme),

          Divider(height: 0.5, color: theme.dividerColor),

          _sectionTitle(theme, 'IN-APP NOTIFICATIONS'),
          _toggleTile(
            theme,
            icon: Icons.volume_up_outlined,
            title: 'In-App Sounds',
            subtitle: 'Play sounds while using the app',
            value: settingsProvider.inAppSounds,
            onChanged: (v) => settingsProvider.setInAppSounds(v),
          ),
          _toggleTile(
            theme,
            icon: Icons.vibration_outlined,
            title: 'In-App Vibrate',
            subtitle: 'Vibrate while using the app',
            value: settingsProvider.inAppVibrate,
            onChanged: (v) => settingsProvider.setInAppVibrate(v),
          ),
          _toggleTile(
            theme,
            icon: Icons.preview_outlined,
            title: 'Show Preview',
            subtitle: 'Show message preview in notifications',
            value: settingsProvider.showPreview,
            onChanged: (v) => settingsProvider.setShowPreview(v),
          ),

          Divider(height: 0.5, color: theme.dividerColor),

          ListTile(
            leading: Icon(
              Icons.settings_applications_outlined,
              color: theme.colorScheme.onSurface.withOpacity(0.75),
            ),
            title: const Text(
              'System Notification Settings',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
            ),
            subtitle: Text(
              'Open device notification settings',
              style: TextStyle(
                color: theme.colorScheme.onSurface.withOpacity(0.55),
                fontSize: 13,
              ),
            ),
            trailing: Icon(
              Icons.chevron_right,
              color: theme.colorScheme.onSurface.withOpacity(0.35),
              size: 20,
            ),
            onTap: _requestNotificationPermission,
          ),

          const SizedBox(height: 32),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // RINGTONE TILE
  // ═══════════════════════════════════════════════════════════════════════
  Widget _ringtoneTile(ThemeData theme) {
    return ListTile(
      leading: Icon(Icons.music_note_outlined, color: theme.colorScheme.onSurface.withOpacity(0.75)),
      title: const Text('Call Ringtone', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
      subtitle: const Text('Choose a ringtone from your phone'),
      trailing: Icon(Icons.chevron_right, color: theme.colorScheme.onSurface.withOpacity(0.35)),
      onTap: _pickSystemRingtone,
    );
  }

  // HELPERS
  // ═══════════════════════════════════════════════════════════════════════
  Widget _sectionTitle(ThemeData theme, String title) {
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

  Widget _toggleTile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      secondary: Icon(
        icon,
        color: theme.colorScheme.onSurface.withOpacity(0.75),
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 13,
          color: theme.colorScheme.onSurface.withOpacity(0.55),
        ),
      ),
      value: value,
      onChanged: onChanged,
      activeColor: theme.colorScheme.primary,
    );
  }
}
