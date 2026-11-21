import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../utils/verified_badge.dart';
import '../../services/cloudinary_service.dart';
import 'luma_premium_screen.dart';
import 'luma_star_screen.dart';

const String _cloudName = 'dn2mwp1lc';
const String _uploadPreset = 'aura_chat';

const List<String> _emojiOptions = [
  '😀', '😎', '🥳', '😍', '🤩', '😇', '🤓', '😜',
  '🥰', '😴', '🤠', '👻', '👽', '🤖', '💀', '🎃',
  '🐶', '🐱', '🦊', '🐼', '🦁', '🐯', '🐸', '🐵',
  '🦄', '🐙', '🦋', '🐢', '🔥', '⭐', '🌈', '🌸',
  '🍕', '🍔', '🍩', '⚽', '🎮', '🎧', '🚀', '💎',
];

const List<Color> _emojiBackgrounds = [
  Color(0xFF6C63FF),
  Color(0xFFFF6B6B),
  Color(0xFF2EC4B6),
  Color(0xFFFFB703),
  Color(0xFF3A86FF),
  Color(0xFFFB5607),
  Color(0xFF8338EC),
  Color(0xFF222222),
];

bool _isVideoUrl(String? url) {
  if (url == null) return false;
  final u = url.toLowerCase().split('?').first;
  return u.endsWith('.mp4') || u.endsWith('.mov') || u.endsWith('.webm');
}

class AppLocalizations {
  static String currentLanguage = 'en';

  static final Map<String, Map<String, String>> _translations = {
    'en': {
      'settings': 'Settings',
      'account': 'Account',
      'security_change_number': 'Security, change number',
      'privacy': 'Privacy',
      'block_contacts': 'Block contacts, disappearing messages',
      'avatar': 'Avatar',
      'create_edit_photo': 'Photo, emoji, GIF or video',
      'chats': 'Chats',
      'theme_wallpapers': 'Theme, wallpapers, chat history',
      'notifications': 'Notifications',
      'message_group_call_tones': 'Message, group & call tones',
      'storage_and_data': 'Storage and Data',
      'network_usage': 'Network usage, auto-download',
      'app_language': 'App Language',
      'english_default': 'English (device default)',
      'help': 'Help',
      'help_center': 'Help center, contact us, privacy policy',
      'invite_friends': 'Invite Friends',
      'log_out': 'Log Out',
      'version': 'Luma Chat v1.0.0',
      'select_language': 'Select Language',
      'cancel': 'Cancel',
      'preferences': 'Preferences',
      'save': 'Save',
    },
    // Keep your existing es/fr/ha/yo/ig maps here (you can delete the
    // phone_* keys from them, they are no longer used)
  };

  static String get(String key) {
    return _translations[currentLanguage]?[key] ??
        _translations['en']?[key] ??
        key;
  }

  static List<Map<String, String>> get supportedLanguages => [
        {'code': 'en', 'name': 'English'},
        {'code': 'es', 'name': 'Español'},
        {'code': 'fr', 'name': 'Français'},
        {'code': 'ha', 'name': 'Hausa'},
        {'code': 'yo', 'name': 'Yorùbá'},
        {'code': 'ig', 'name': 'Igbo'},
      ];
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  File? _newProfileImage;
  Uint8List? _newEmojiBytes;
  bool _isUploading = false;
  bool _isPremium = false;
  String? _emojiStatusUrl;
  List<_CustomEmoji>? _customEmojis;

  @override
  void initState() {
    super.initState();
    _loadLanguage();
    _loadUserFlags();
  }

  // Reads premium flag + current emoji status from the user's Firestore doc
  Future<void> _loadUserFlags() async {
    try {
      final auth = Provider.of<LumaAuthProvider>(context, listen: false);
      final userId = auth.user?.uid ?? auth.mockUserId;
      if (userId == null) return;
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();
      final data = doc.data();
      if (!mounted) return;
      setState(() {
        _isPremium = data?['is_premium'] == true;
        _emojiStatusUrl = data?['emoji_status_url'] as String?;
      });
    } catch (_) {}
  }

  Future<void> _loadLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLang = prefs.getString('app_language');
    if (savedLang != null && mounted) {
      setState(() => AppLocalizations.currentLanguage = savedLang);
    }
  }

  // =========================================================================
  // AVATAR: options sheet (gallery / camera / emoji / GIF / video)
  // =========================================================================
  void _showAvatarOptions() {
    if (_isUploading) return;
    final theme = Theme.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFF1F1F1F)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: theme.dividerColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            _avatarOption(ctx, Icons.photo_library_outlined,
                'Choose from gallery', _openGallery),
            _avatarOption(ctx, Icons.photo_camera_outlined, 'Take a photo',
                _takePhoto),
            _avatarOption(ctx, Icons.emoji_emotions_outlined, 'Use an emoji',
                _pickEmojiAvatar),
            _avatarOption(ctx, Icons.workspace_premium_outlined,
                'Use a premium emoji ⭐', _useCustomEmojiAsAvatar),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _avatarOption(BuildContext sheetCtx, IconData icon, String label,
      Future<void> Function() action) {
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      onTap: () {
        Navigator.pop(sheetCtx);
        action();
      },
    );
  }

  Future<void> _takePhoto() => _pickImageFrom(ImageSource.camera);

  Future<void> _pickImageFrom(ImageSource source) async {
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    if (picked == null) return;
    final file = File(picked.path);
    setState(() {
      _newProfileImage = file;
      _newEmojiBytes = null;
    });
    await _uploadAvatar(
      bytes: await file.readAsBytes(),
      avatarType: 'photo',
    );
  }

  // Custom in-app gallery (photo_manager): photos, GIFs and videos
  Future<void> _openGallery() async {
    final asset = await Navigator.push<AssetEntity>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const _AvatarGalleryScreen(),
      ),
    );
    if (asset == null || !mounted) return;

    setState(() {
      _newProfileImage = null;
      _newEmojiBytes = null;
    });

    try {
      if (asset.type == AssetType.video) {
        if (asset.duration > 10) {
          _toast('Video must be 10 seconds or shorter');
          return;
        }
        final file = await asset.originFile;
        if (file == null) {
          _toast('Could not read that video');
          return;
        }
        final bytes = await file.readAsBytes();
        if (bytes.length > 15 * 1024 * 1024) {
          _toast('Video is too large (max 15 MB)');
          return;
        }
        await _uploadAvatar(bytes: bytes, avatarType: 'video', isVideo: true);
        return;
      }

      final mime = (await asset.mimeTypeAsync) ?? '';
      final title = (asset.title ?? '').toLowerCase();
      final isGif = mime == 'image/gif' || title.endsWith('.gif');

      if (isGif) {
        // Original bytes, otherwise the animation is lost
        final bytes = await asset.originBytes;
        if (bytes == null) {
          _toast('Could not read that GIF');
          return;
        }
        if (bytes.length > 8 * 1024 * 1024) {
          _toast('GIF is too large (max 8 MB)');
          return;
        }
        await _uploadAvatar(bytes: bytes, avatarType: 'gif');
      } else {
        final thumb = await asset.thumbnailDataWithSize(
          const ThumbnailSize(512, 512),
          quality: 85,
        );
        if (thumb == null) {
          _toast('Could not read that photo');
          return;
        }
        if (mounted) setState(() => _newEmojiBytes = thumb); // instant preview
        await _uploadAvatar(bytes: thumb, avatarType: 'photo');
      }
    } catch (e) {
      _toast('Failed to load media: $e');
    }
  }

  // =========================================================================
  // PREMIUM CUSTOM EMOJIS (Telegram-style)
  // =========================================================================
  Future<bool> _ensurePremium() async {
    if (_isPremium) return true;
    _toast('Premium emojis are a Luma Premium feature');
    if (!mounted) return false;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LumaPremiumScreen()),
    );
    await _loadUserFlags(); // refresh after returning from premium screen
    return _isPremium;
  }

  Future<List<_CustomEmoji>> _fetchCustomEmojis() async {
    if (_customEmojis != null) return _customEmojis!;
    final snap = await FirebaseFirestore.instance
        .collection('custom_emojis')
        .orderBy('order')
        .get();
    _customEmojis = snap.docs
        .map((d) {
          final m = d.data();
          return _CustomEmoji(
            id: d.id,
            name: (m['name'] ?? '') as String,
            url: (m['url'] ?? '') as String,
            pack: (m['pack'] ?? 'Emojis') as String,
          );
        })
        .where((e) => e.url.isNotEmpty)
        .toList();
    return _customEmojis!;
  }

  /// Returns a _CustomEmoji, the string 'remove', or null if dismissed.
  Future<Object?> _showCustomEmojiPicker(
      {required String title, bool allowRemove = false}) {
    final theme = Theme.of(context);
    return showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFF1F1F1F)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.65,
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.dividerColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600)),
                    ),
                    if (allowRemove)
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, 'remove'),
                        child: const Text('Remove',
                            style: TextStyle(color: Colors.red)),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: FutureBuilder<List<_CustomEmoji>>(
                  future: _fetchCustomEmojis(),
                  builder: (_, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final list = snap.data ?? [];
                    if (snap.hasError || list.isEmpty) {
                      return const Center(
                          child: Text('No premium emojis available yet'));
                    }
                    final packs = <String, List<_CustomEmoji>>{};
                    for (final e in list) {
                      packs.putIfAbsent(e.pack, () => []).add(e);
                    }
                    return ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: packs.entries.expand((entry) {
                        return [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                            child: Text(
                              entry.key.toUpperCase(),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.6,
                                color: theme.colorScheme.onSurface
                                    .withOpacity(0.55),
                              ),
                            ),
                          ),
                          GridView.count(
                            crossAxisCount: 6,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            children: entry.value
                                .map((e) => InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () => Navigator.pop(ctx, e),
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: CustomEmojiView(url: e.url),
                                      ),
                                    ))
                                .toList(),
                          ),
                        ];
                      }).toList(),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _setEmojiStatus() async {
    if (!await _ensurePremium()) return;
    final picked = await _showCustomEmojiPicker(
      title: 'Emoji Status',
      allowRemove: _emojiStatusUrl != null,
    );
    if (picked == null) return;

    try {
      final auth = Provider.of<LumaAuthProvider>(context, listen: false);
      final userId = auth.user?.uid ?? auth.mockUserId;
      if (userId == null) return;

      final remove = picked == 'remove';
      await FirebaseFirestore.instance.collection('users').doc(userId).set({
        'emoji_status_url':
            remove ? FieldValue.delete() : (picked as _CustomEmoji).url,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (!mounted) return;
      setState(() =>
          _emojiStatusUrl = remove ? null : (picked as _CustomEmoji).url);
      _toast(remove ? 'Emoji status removed' : 'Emoji status set');
    } catch (e) {
      _toast('Failed: $e');
    }
  }

  Future<void> _useCustomEmojiAsAvatar() async {
    if (!await _ensurePremium()) return;
    final picked = await _showCustomEmojiPicker(title: 'Premium emoji avatar');
    if (picked is! _CustomEmoji) return;

    try {
      setState(() => _isUploading = true);
      final res = await http.get(Uri.parse(picked.url));
      if (res.statusCode != 200) throw Exception('Download failed');
      final u = picked.url.toLowerCase().split('?').first;
      final animated = u.endsWith('.gif') || u.endsWith('.webp');
      setState(() {
        _newProfileImage = null;
        _newEmojiBytes = animated ? null : res.bodyBytes;
      });
      await _uploadAvatar(
        bytes: res.bodyBytes,
        avatarType: animated ? 'gif' : 'emoji',
      );
    } catch (e) {
      if (mounted) setState(() => _isUploading = false);
      _toast('Failed: $e');
    }
  }

  // Emoji avatar: pick emoji + background, render to PNG, upload.
  Future<void> _pickEmojiAvatar() async {
    final theme = Theme.of(context);
    String emoji = _emojiOptions.first;
    Color bg = _emojiBackgrounds.first;

    final result = await showModalBottomSheet<_EmojiChoice>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFF1F1F1F)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  child: Text(emoji, style: const TextStyle(fontSize: 52)),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: _emojiBackgrounds.map((c) {
                      final selected = c == bg;
                      return GestureDetector(
                        onTap: () => setSheet(() => bg = c),
                        child: Container(
                          width: 32,
                          height: 32,
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected
                                  ? theme.colorScheme.primary
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 220,
                  child: GridView.count(
                    crossAxisCount: 8,
                    children: _emojiOptions.map((e) {
                      return InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => setSheet(() => emoji = e),
                        child: Center(
                          child:
                              Text(e, style: const TextStyle(fontSize: 26)),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () =>
                        Navigator.pop(ctx, _EmojiChoice(emoji, bg)),
                    child: Text(AppLocalizations.get('save')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (result == null) return;
    final bytes = await _renderEmoji(result.emoji, result.background);
    setState(() {
      _newEmojiBytes = bytes;
      _newProfileImage = null;
    });
    await _uploadAvatar(bytes: bytes, avatarType: 'emoji');
  }

  Future<Uint8List> _renderEmoji(String emoji, Color bg) async {
    const s = 512.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(const Rect.fromLTWH(0, 0, s, s), Paint()..color = bg);
    final tp = TextPainter(
      text: TextSpan(text: emoji, style: const TextStyle(fontSize: 300)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((s - tp.width) / 2, (s - tp.height) / 2));
    final img = await recorder.endRecording().toImage(512, 512);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  // =========================================================================
  // AVATAR: one upload path for photo / emoji / gif / video
  // =========================================================================
  Future<void> _uploadAvatar({
    required Uint8List bytes,
    required String avatarType,
    bool isVideo = false,
  }) async {
    setState(() => _isUploading = true);
    try {
      final authProvider =
          Provider.of<LumaAuthProvider>(context, listen: false);
      final userId = authProvider.user?.uid ?? authProvider.mockUserId;
      if (userId == null) {
        if (mounted) setState(() => _isUploading = false);
        return;
      }

      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();
      final currentAvatarUrl = userDoc.data()?['avatar_url'] as String?;
      if (currentAvatarUrl != null && currentAvatarUrl.isNotEmpty) {
        try {
          await CloudinaryService.deleteFile(currentAvatarUrl);
        } catch (_) {}
      }

      final resource = isVideo ? 'video' : 'image';
      final ext = {
        'photo': 'jpg',
        'emoji': 'png',
        'gif': 'gif',
        'video': 'mp4',
      }[avatarType]!;
      final stamp = DateTime.now().millisecondsSinceEpoch;

      final uri = Uri.parse(
        'https://api.cloudinary.com/v1_1/$_cloudName/$resource/upload',
      );
      final request = http.MultipartRequest('POST', uri)
        ..fields['upload_preset'] = _uploadPreset
        ..fields['public_id'] = 'luma_profiles/$userId/profile_$stamp'
        ..files.add(http.MultipartFile.fromBytes('file', bytes,
            filename: 'profile_$stamp.$ext'));

      final response = await request.send();
      final responseData = await response.stream.bytesToString();
      final jsonData = jsonDecode(responseData);

      if (response.statusCode != 200) {
        throw Exception(
            'Cloudinary error: ${jsonData['error']?['message'] ?? responseData}');
      }

      var publicUrl = jsonData['secure_url'] as String;
      if (isVideo && !_isVideoUrl(publicUrl)) publicUrl = '$publicUrl.mp4';

      await FirebaseFirestore.instance.collection('users').doc(userId).set({
        'avatar_url': publicUrl,
        'avatar_type': avatarType,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await authProvider.updateProfile(photoUrl: publicUrl);

      if (!mounted) return;
      setState(() => _isUploading = false);
      _toast('${AppLocalizations.get('avatar')} updated!');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _newProfileImage = null;
        _newEmojiBytes = null;
      });
      debugPrint('Avatar upload error: $e');
      _toast('Failed to upload: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  // =========================================================================
  // BACKUP
  // =========================================================================
  Future<void> _backupChats() async {
    try {
      final authProvider =
          Provider.of<LumaAuthProvider>(context, listen: false);
      final userId = authProvider.user?.uid ?? authProvider.mockUserId;
      final userEmail = authProvider.user?.email;

      if (userId == null) {
        _showBackupError('Not authenticated');
        return;
      }

      if (mounted) setState(() => _isUploading = true);

      final chatsSnapshot = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: userId)
          .get();

      final backupData = <Map<String, dynamic>>[];

      for (final chatDoc in chatsSnapshot.docs) {
        final chatId = chatDoc.id;
        final messagesSnapshot = await FirebaseFirestore.instance
            .collection('chats')
            .doc(chatId)
            .collection('messages')
            .orderBy('created_at')
            .get();

        final messages = messagesSnapshot.docs.map((m) {
          final data = m.data();
          final ts = data['created_at'] ?? data['timestamp'];
          return {
            'id': m.id,
            'sender_id': data['sender_id'],
            'text': data['text'],
            'created_at':
                ts is Timestamp ? ts.toDate().toIso8601String() : null,
            'type': data['type'] ?? 'text',
            'media_url': data['media_url'],
          };
        }).toList();

        backupData.add({
          'chat_id': chatId,
          'participants': chatDoc.data()['participants'],
          'messages': messages,
        });
      }

      final jsonString = jsonEncode({
        'exported_at': DateTime.now().toIso8601String(),
        'user_id': userId,
        'chats': backupData,
      });

      final tempDir = Directory.systemTemp;
      final fileName =
          'luma_backup_${DateTime.now().millisecondsSinceEpoch}.json';
      final file = File('${tempDir.path}/$fileName');
      await file.writeAsString(jsonString);

      if (mounted) setState(() => _isUploading = false);

      final emailBody = Uri.encodeComponent(
        'Luma Chat Backup\n\n'
        'Exported: ${DateTime.now().toIso8601String()}\n'
        'Chats backed up: ${backupData.length}\n\n'
        'Please attach the backup file from:\n${file.path}\n\n'
        'To restore: Save this email and use Restore in Luma Chat settings.',
      );

      final emailSubject = Uri.encodeComponent(
          'Luma Chat Backup - ${DateTime.now().toLocal()}');
      final emailUri = Uri.parse(
          'mailto:${userEmail ?? ''}?subject=$emailSubject&body=$emailBody');

      if (await canLaunchUrl(emailUri)) {
        await launchUrl(emailUri);
      } else {
        if (!mounted) return;
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Backup Ready'),
            content: Text(
              'Chat backup saved locally.\n\nFile: ${file.path}\n\n'
              '${backupData.length} chats backed up.\n\n'
              'Please manually email this file to yourself for safekeeping.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _isUploading = false);
      _showBackupError('Backup failed: $e');
    }
  }

  void _showBackupError(String message) => _toast(message);

  void _showLanguagePicker() {
    final theme = Theme.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFF1F1F1F)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: theme.dividerColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    AppLocalizations.get('select_language'),
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              ...AppLocalizations.supportedLanguages.map((lang) {
                final isSelected =
                    AppLocalizations.currentLanguage == lang['code'];
                return ListTile(
                  leading: Icon(
                    isSelected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: isSelected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface.withOpacity(0.4),
                  ),
                  title: Text(
                    lang['name']!,
                    style: TextStyle(
                      color: isSelected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  onTap: () async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString('app_language', lang['code']!);
                    if (!mounted) return;
                    setState(() {
                      AppLocalizations.currentLanguage = lang['code']!;
                    });
                    Navigator.pop(context);
                  },
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // LOGOUT: wipe LOCAL data only (never Firebase), then go to splash
  // =========================================================================
  Future<void> _clearLocalData() async {
    // 1. Local session / mock id / cached user data
    final prefs = await SharedPreferences.getInstance();
    final keepLang = prefs.getString('app_language');
    await prefs.clear();
    if (keepLang != null) await prefs.setString('app_language', keepLang);

    // 2. Cached images
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    // 3. Temp files (backups, picked images/videos)
    try {
      final tmp = Directory.systemTemp;
      if (await tmp.exists()) {
        await for (final entity in tmp.list()) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _logOut() async {
    final authProvider = Provider.of<LumaAuthProvider>(context, listen: false);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: Theme.of(ctx).brightness == Brightness.dark
            ? const Color(0xFF1F2C34)
            : Colors.white,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.red.withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.logout, color: Colors.red, size: 32),
              ),
              const SizedBox(height: 16),
              Text(
                AppLocalizations.get('log_out'),
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Are you sure you want to log out of Luma Chat? '
                'Data saved on this phone will be cleared. Your account '
                'and chats stay safe on the server.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color:
                      Theme.of(ctx).colorScheme.onSurface.withOpacity(0.6),
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: Theme.of(ctx).dividerColor),
                        ),
                      ),
                      child: Text(
                        AppLocalizations.get('cancel'),
                        style: const TextStyle(
                            color: Colors.grey, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Log Out',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true) return;

    try {
      await authProvider.signOut(); // ends the session only, deletes nothing in Firebase
      await _clearLocalData(); // wipes local storage, mock id session, caches
      if (!mounted) return;

      // Always land on splash, clear the whole stack
      Navigator.pushNamedAndRemoveUntil(
        context,
        '/splash', // ⚠️ must match your splash route name
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      _toast('Failed to log out. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final authProvider = Provider.of<LumaAuthProvider>(context);
    final username = authProvider.userName ?? 'Unknown';
    final displayName = authProvider.displayName ?? username;
    final email = authProvider.email ?? '';
    final avatar = authProvider.userPhotoUrl;
    final userVerified = isVerified(email);

    final currentLang = AppLocalizations.supportedLanguages.firstWhere(
      (l) => l['code'] == AppLocalizations.currentLanguage,
      orElse: () => {'code': 'en', 'name': 'English'},
    );

    final countryCode = Localizations.localeOf(context).countryCode;
    final premiumPriceText = countryCode == 'NG' ? '₦2,000/mo' : '\$4.99/mo';

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      AppLocalizations.get('settings'),
                      style: theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.search), onPressed: () {}),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  // ── Profile Header ──
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: _isUploading ? null : _showAvatarOptions,
                          child: Stack(
                            children: [
                              _buildAvatar(theme, avatar, _newProfileImage,
                                  _newEmojiBytes),
                              Positioned(
                                bottom: 0,
                                right: 0,
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: theme.scaffoldBackgroundColor,
                                      width: 2,
                                    ),
                                  ),
                                  child: _isUploading
                                      ? const SizedBox(
                                          width: 12,
                                          height: 12,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(Icons.camera_alt,
                                          size: 12, color: Colors.white),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayName,
                                      style:
                                          theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 17,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (userVerified) ...[
                                    const SizedBox(width: 6),
                                    const VerifiedBadge(
                                        size: 14, showTooltip: false),
                                  ],
                                  if (_emojiStatusUrl != null &&
                                      _emojiStatusUrl!.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    GestureDetector(
                                      onTap: _setEmojiStatus,
                                      child: CustomEmojiView(
                                          url: _emojiStatusUrl!, size: 20),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '@$username',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurface
                                      .withOpacity(0.55),
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                email,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurface
                                      .withOpacity(0.45),
                                  fontSize: 13,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.qr_code,
                              color:
                                  theme.colorScheme.onSurface.withOpacity(0.7)),
                          onPressed: () {},
                        ),
                      ],
                    ),
                  ),

                  // ── LUMA PREMIUM (glass) ──
                  _glassCard(
                    theme: theme,
                    margin:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    padding: const EdgeInsets.all(16),
                    borderRadius: 16,
                    borderColor: const Color(0xFFD4A73A).withOpacity(0.6),
                    gradientColors: const [
                      Color(0xFF2B2B2B),
                      Color(0xFF1A1A1A)
                    ],
                    child: Row(
                      children: [
                        const Icon(Icons.stars,
                            color: Color(0xFFD4A73A), size: 32),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Luma Premium',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16),
                              ),
                              Text(
                                'Get exclusive features • $premiumPriceText',
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right, color: Colors.white54),
                      ],
                    ),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const LumaPremiumScreen()),
                    ),
                  ),

                  Divider(height: 0.5, color: theme.dividerColor),

                  // ── ACCOUNT ──
                  _sectionTitle(theme, AppLocalizations.get('account')),
                  _tile(
                    theme,
                    icon: Icons.key_outlined,
                    title: AppLocalizations.get('account'),
                    subtitle: AppLocalizations.get('security_change_number'),
                    onTap: () =>
                        Navigator.pushNamed(context, '/account_settings'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.emoji_emotions_outlined,
                    title: 'Emoji Status',
                    subtitle: _isPremium
                        ? 'Show a premium emoji next to your name'
                        : 'Premium • show an emoji next to your name',
                    onTap: _setEmojiStatus,
                  ),
                  _tile(
                    theme,
                    icon: Icons.lock_outline,
                    title: AppLocalizations.get('privacy'),
                    subtitle: AppLocalizations.get('block_contacts'),
                    onTap: () =>
                        Navigator.pushNamed(context, '/privacy_settings'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.face_outlined,
                    title: AppLocalizations.get('avatar'),
                    subtitle: AppLocalizations.get('create_edit_photo'),
                    onTap: _showAvatarOptions,
                  ),

                  Divider(height: 0.5, color: theme.dividerColor),

                  // ── PREFERENCES ──
                  _sectionTitle(theme, AppLocalizations.get('preferences')),
                  _tile(
                    theme,
                    icon: Icons.chat_bubble_outline,
                    title: AppLocalizations.get('chats'),
                    subtitle: AppLocalizations.get('theme_wallpapers'),
                    onTap: () => Navigator.pushNamed(context, '/appearance'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.notifications_none,
                    title: AppLocalizations.get('notifications'),
                    subtitle: AppLocalizations.get('message_group_call_tones'),
                    onTap: () =>
                        Navigator.pushNamed(context, '/notifications_settings'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.storage_outlined,
                    title: AppLocalizations.get('storage_and_data'),
                    subtitle: AppLocalizations.get('network_usage'),
                    onTap: () => Navigator.pushNamed(context, '/data_storage'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.language_outlined,
                    title: AppLocalizations.get('app_language'),
                    subtitle: currentLang['name']!,
                    onTap: _showLanguagePicker,
                  ),
                  _tile(
                    theme,
                    icon: Icons.auto_awesome_outlined,
                    title: 'Luma Star',
                    subtitle: 'Unlock exclusive perks',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const LumaStarScreen()),
                    ),
                  ),
                  _tile(
                    theme,
                    icon: Icons.backup_outlined,
                    title: 'Backup Chats',
                    subtitle: 'Export chat history to email',
                    onTap: _backupChats,
                  ),
                  _tile(
                    theme,
                    icon: Icons.restore_outlined,
                    title: 'Restore Chats',
                    subtitle: 'Import chat history from backup',
                    onTap: () =>
                        Navigator.pushNamed(context, '/restore_chats'),
                  ),

                  Divider(height: 0.5, color: theme.dividerColor),

                  // ── HELP ──
                  _sectionTitle(theme, AppLocalizations.get('help')),
                  _tile(
                    theme,
                    icon: Icons.help_outline,
                    title: AppLocalizations.get('help'),
                    subtitle: AppLocalizations.get('help_center'),
                    onTap: () => _toast('Help center coming soon'),
                  ),
                  _tile(
                    theme,
                    icon: Icons.people_outline,
                    title: AppLocalizations.get('invite_friends'),
                    onTap: () =>
                        Navigator.pushNamed(context, '/invite_friends'),
                  ),

                  Divider(height: 0.5, color: theme.dividerColor),

                  ListTile(
                    leading: Icon(Icons.logout, color: theme.colorScheme.error),
                    title: Text(
                      AppLocalizations.get('log_out'),
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontWeight: FontWeight.w500,
                        fontSize: 15,
                      ),
                    ),
                    onTap: _logOut,
                  ),

                  const SizedBox(height: 32),

                  Center(
                    child: Text(
                      AppLocalizations.get('version'),
                      style: TextStyle(
                        color: theme.colorScheme.onSurface.withOpacity(0.3),
                        fontSize: 12,
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glassCard({
    required ThemeData theme,
    required Widget child,
    EdgeInsets margin = EdgeInsets.zero,
    EdgeInsets padding = const EdgeInsets.all(16),
    double borderRadius = 16,
    Color? borderColor,
    List<Color>? gradientColors,
    VoidCallback? onTap,
  }) {
    final card = Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: borderColor ?? theme.dividerColor.withOpacity(0.4),
        ),
        gradient: LinearGradient(
          colors: gradientColors ??
              [
                theme.colorScheme.surface.withOpacity(0.85),
                theme.colorScheme.surface.withOpacity(0.55),
              ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );

    if (onTap == null) return card;
    return InkWell(
      borderRadius: BorderRadius.circular(borderRadius),
      onTap: onTap,
      child: card,
    );
  }

  Widget _buildAvatar(ThemeData theme, String? avatarUrl, File? localFile,
      Uint8List? emojiBytes) {
    const size = 72.0;

    Widget placeholder() => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: theme.colorScheme.primary.withOpacity(0.15),
          ),
          child:
              Icon(Icons.person, color: theme.colorScheme.primary, size: 34),
        );

    if (localFile != null) {
      return ClipOval(
        child: Image.file(localFile,
            width: size, height: size, fit: BoxFit.cover),
      );
    }

    if (emojiBytes != null) {
      return ClipOval(
        child: Image.memory(emojiBytes,
            width: size, height: size, fit: BoxFit.cover),
      );
    }

    if (avatarUrl == null || avatarUrl.isEmpty) return placeholder();

    // Video avatar: muted, looping, plays inside the circle
    if (_isVideoUrl(avatarUrl)) {
      return ClipOval(
        child: SizedBox(
          width: size,
          height: size,
          child: _VideoAvatar(url: avatarUrl, fallback: placeholder()),
        ),
      );
    }

    // Photo / emoji / GIF (Image.network animates GIFs automatically)
    return ClipOval(
      child: Image.network(
        avatarUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) return child;
          return Container(
            width: size,
            height: size,
            color: theme.colorScheme.primary.withOpacity(0.15),
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        },
        errorBuilder: (_, __, ___) => placeholder(),
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurface.withOpacity(0.55),
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  Widget _tile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading:
          Icon(icon, color: theme.colorScheme.onSurface.withOpacity(0.75)),
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      subtitle: subtitle != null
          ? Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13,
                  color: theme.colorScheme.onSurface.withOpacity(0.5),
                ),
              ),
            )
          : null,
      trailing: Icon(
        Icons.chevron_right,
        color: theme.colorScheme.onSurface.withOpacity(0.35),
        size: 20,
      ),
      onTap: onTap,
    );
  }
}

class _EmojiChoice {
  final String emoji;
  final Color background;
  const _EmojiChoice(this.emoji, this.background);
}

/// Muted, looping, circle-cropped video for profile pictures.
/// Reuse this widget anywhere else you show avatars (chat list, profile…).
class _VideoAvatar extends StatefulWidget {
  final String url;
  final Widget fallback;
  const _VideoAvatar({required this.url, required this.fallback});

  @override
  State<_VideoAvatar> createState() => _VideoAvatarState();
}

class _VideoAvatarState extends State<_VideoAvatar> {
  VideoPlayerController? _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(covariant _VideoAvatar old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _controller?.dispose();
      _controller = null;
      _failed = false;
      _init();
    }
  }

  Future<void> _init() async {
    try {
      final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
      await c.initialize();
      await c.setLooping(true);
      await c.setVolume(0);
      await c.play();
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() => _controller = c);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (_failed || c == null || !c.value.isInitialized) return widget.fallback;
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: c.value.size.width,
        height: c.value.size.height,
        child: VideoPlayer(c),
      ),
    );
  }
}


// ===========================================================================
// CUSTOM GALLERY (photo_manager): Photos tab + Videos tab, paginated grid
// ===========================================================================
class _AvatarGalleryScreen extends StatefulWidget {
  const _AvatarGalleryScreen();

  @override
  State<_AvatarGalleryScreen> createState() => _AvatarGalleryScreenState();
}

class _AvatarGalleryScreenState extends State<_AvatarGalleryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  bool? _granted;

  @override
  void initState() {
    super.initState();
    _requestAccess();
  }

  Future<void> _requestAccess() async {
    final ps = await PhotoManager.requestPermissionExtend();
    if (mounted) setState(() => _granted = ps.hasAccess);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose avatar'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        bottom: _granted == true
            ? TabBar(
                controller: _tabs,
                tabs: const [Tab(text: 'Photos & GIFs'), Tab(text: 'Videos')],
              )
            : null,
      ),
      body: _granted == null
          ? const Center(child: CircularProgressIndicator())
          : _granted == false
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.lock_outline, size: 40),
                        const SizedBox(height: 12),
                        const Text(
                          'Allow access to your photos and videos to pick an avatar.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: PhotoManager.openSetting,
                          child: const Text('Open settings'),
                        ),
                        TextButton(
                          onPressed: _requestAccess,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : TabBarView(
                  controller: _tabs,
                  children: const [
                    _AssetGrid(type: RequestType.image),
                    _AssetGrid(type: RequestType.video),
                  ],
                ),
    );
  }
}

class _AssetGrid extends StatefulWidget {
  final RequestType type;
  const _AssetGrid({required this.type});

  @override
  State<_AssetGrid> createState() => _AssetGridState();
}

class _AssetGridState extends State<_AssetGrid>
    with AutomaticKeepAliveClientMixin {
  static const _pageSize = 60;
  final _scroll = ScrollController();
  final List<AssetEntity> _assets = [];
  AssetPathEntity? _path;
  int _page = 0;
  bool _loading = false;
  bool _hasMore = true;
  bool _ready = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) {
        _loadMore();
      }
    });
    _init();
  }

  Future<void> _init() async {
    final paths = await PhotoManager.getAssetPathList(
      onlyAll: true,
      type: widget.type,
    );
    if (paths.isEmpty) {
      if (mounted) setState(() {
        _hasMore = false;
        _ready = true;
      });
      return;
    }
    _path = paths.first;
    await _loadMore();
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore || _path == null) return;
    _loading = true;
    final list = await _path!.getAssetListPaged(page: _page, size: _pageSize);
    if (list.length < _pageSize) _hasMore = false;
    _page++;
    if (mounted) setState(() => _assets.addAll(list));
    _loading = false;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!_ready) return const Center(child: CircularProgressIndicator());
    if (_assets.isEmpty) {
      return Center(
        child: Text(widget.type == RequestType.video
            ? 'No videos found'
            : 'No photos found'),
      );
    }
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(2),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount: _assets.length,
      itemBuilder: (_, i) => _AssetTile(
        key: ValueKey(_assets[i].id),
        asset: _assets[i],
        onTap: () => Navigator.pop(context, _assets[i]),
      ),
    );
  }
}

class _AssetTile extends StatefulWidget {
  final AssetEntity asset;
  final VoidCallback onTap;
  const _AssetTile({super.key, required this.asset, required this.onTap});

  @override
  State<_AssetTile> createState() => _AssetTileState();
}

class _AssetTileState extends State<_AssetTile> {
  late final Future<Uint8List?> _thumb =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize.square(250));

  String _fmt(int seconds) {
    final m = seconds ~/ 60;
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.asset.type == AssetType.video;
    final tooLong = isVideo && widget.asset.duration > 10;
    return GestureDetector(
      onTap: widget.onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List?>(
            future: _thumb,
            builder: (_, snap) {
              if (snap.data == null) {
                return Container(color: Colors.grey.withOpacity(0.2));
              }
              return Image.memory(snap.data!, fit: BoxFit.cover);
            },
          ),
          if (tooLong) Container(color: Colors.black.withOpacity(0.5)),
          if (isVideo)
            Positioned(
              right: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  _fmt(widget.asset.duration),
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ),
        ],
      ),
    );
  }
}


class _CustomEmoji {
  final String id;
  final String name;
  final String url;
  final String pack;
  const _CustomEmoji(
      {required this.id,
      required this.name,
      required this.url,
      required this.pack});
}

/// Renders a premium custom emoji. GIF / animated WebP / PNG all work and
/// animate automatically. Reuse this in chat bubbles, names, bios, etc.
class CustomEmojiView extends StatelessWidget {
  final String url;
  final double size;
  const CustomEmojiView({super.key, required this.url, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return Image.network(
      url,
      width: size,
      height: size,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => SizedBox(
        width: size,
        height: size,
        child: const Icon(Icons.broken_image_outlined, size: 16),
      ),
    );
  }
}
