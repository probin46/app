import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../services/app_remote_config_service.dart';
import '../../services/cloudinary_service.dart';
import '../../widgets/luma_gallery_picker.dart';
import '../../utils/luma_toast.dart';
import '../../services/account_manager.dart';
import '../../services/premium_access.dart';

class SetupProfileScreen extends StatefulWidget {
  const SetupProfileScreen({super.key});

  @override
  State<SetupProfileScreen> createState() => _SetupProfileScreenState();
}

class _SetupProfileScreenState extends State<SetupProfileScreen> {
  final _nameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _bioController = TextEditingController();
  bool _isLoading = false;
  String? _usernameError;
  File? _profileImage;
  final ImagePicker _picker = ImagePicker();

  String? _setupUserId;
  String? _existingUsername;
  bool _isExistingUser = false;
  bool _hasCompleteProfile = false;
  String? _existingAvatarUrl;

  @override
  void initState() {
    super.initState();
    _prepareProfile();
  }

  // FIX: read from FirebaseAuth directly, not provider
  // The mock-account flow is the app's active identity. FirebaseAuth may still
  // hold a previous account while a second account is being created.
  String? get _userId =>
      _setupUserId ??
      Provider.of<LumaAuthProvider>(context, listen: false).currentUserId ??
      FirebaseAuth.instance.currentUser?.uid;

  Future<void> _prepareProfile() async {
    // During Add account, the pending identity is authoritative. The provider
    // may still contain the previously active account while auth state settles.
    final prefs = await SharedPreferences.getInstance();
    final pendingUid = prefs.getString('pending_mock_user_id');
    final addingAccount = prefs.getBool('account_add_in_progress') == true;
    if (mounted) {
      setState(() {
        _setupUserId = (addingAccount && pendingUid != null && pendingUid.isNotEmpty)
            ? pendingUid
            : (pendingUid != null && pendingUid.isNotEmpty ? pendingUid : null);
      });
    }
    await _loadExistingProfile();
    if (!mounted || !addingAccount || !_hasCompleteProfile) return;

    // Logging into an already-created account should not show profile setup.
    final uid = _setupUserId;
    if (uid == null) return;
    final profile = await FirebaseFirestore.instance.collection('users').doc(uid).get();
    final data = profile.data() ?? <String, dynamic>{};
    await AccountManager.upsert(
      SavedAccount(
        uid: uid,
        name: (data['display_name'] ?? data['username'] ?? 'Account').toString(),
        email: (data['email'] ?? '').toString(),
        photoUrl: (data['avatar_url'] ?? data['avatar_base64'])?.toString(),
        phone: (data['phone'] ?? '').toString(),
        username: (data['username'] ?? '').toString(),
        bio: (data['bio'] ?? '').toString(),
      ),
      // The added account keeps its own entitlement. AccountManager checks
      // whether an existing saved Premium account unlocks the device limit.
      premium: await hasVerifiedPremiumForCurrentUser(data, expectedUid: uid),
    );
    await prefs.remove('account_add_in_progress');
    await prefs.remove('account_add_limit');
    await prefs.remove('pending_mock_user_id');
    await prefs.remove('pending_mock_phone');
    await prefs.remove('pending_mock_username');
    await prefs.remove('pending_mock_display_name');
    await prefs.remove('pending_mock_bio');
    await prefs.remove('pending_mock_avatar');
    await prefs.remove('pending_mock_email');
    _proceedToApp();
  }

  Future<void> _loadExistingProfile() async {
    final userId = _userId;
    if (userId == null) return;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();

      if (doc.exists && mounted) {
        final data = doc.data()!;
        final username = data['username'] as String?;
        final displayName = data['display_name'] as String?;
        final bio = data['bio'] as String?;
        final avatarUrl = data['avatar_url'] as String?;

        setState(() {
          _isExistingUser = true;
          _hasCompleteProfile = username != null &&
              username.isNotEmpty &&
              displayName != null &&
              displayName.isNotEmpty;
          _existingUsername = username;
          _existingAvatarUrl = avatarUrl;
          _nameController.text = displayName ?? '';
          _usernameController.text = username ?? '';
          _bioController.text = bio ?? '';
        });
      }
    } catch (e) {
      debugPrint('Load existing profile error: $e');
    }
  }

  void _proceedToApp() {
    if (mounted) Navigator.pushReplacementNamed(context, '/main');
  }

  void _validateUsername(String value) {
    if (value.isEmpty) {
      setState(() => _usernameError = null);
      return;
    }
    if (value.length < 3) {
      setState(() => _usernameError = 'Username too short');
      return;
    }
    if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(value)) {
      setState(() => _usernameError = 'Only letters, numbers, _');
      return;
    }
    setState(() => _usernameError = null);
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      File? selected;
      if (source == ImageSource.gallery) {
        final asset = await showLumaGalleryPicker(
          context,
          title: 'Choose profile photo',
        );
        if (asset != null) selected = await asset.originFile;
      } else {
        final pickedFile = await _picker.pickImage(
          source: source,
          maxWidth: 512,
          maxHeight: 512,
          imageQuality: 85,
        );
        if (pickedFile != null) selected = File(pickedFile.path);
      }
      if (selected != null && mounted) {
        setState(() => _profileImage = selected);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LumaToast.friendlyError('Could not update your profile photo. $e'))),
      );
    }
  }

  void _showImagePickerOptions() {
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
              ListTile(
                leading: Icon(Icons.camera_alt_outlined,
                    color: theme.colorScheme.primary),
                title: const Text('Take photo'),
                onTap: () {
                  Navigator.pop(context);
                  _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Icon(Icons.photo_library_outlined,
                    color: theme.colorScheme.primary),
                title: const Text('Choose from gallery'),
                onTap: () {
                  Navigator.pop(context);
                  _pickImage(ImageSource.gallery);
                },
              ),
              if (_profileImage != null)
                ListTile(
                  leading: Icon(Icons.delete_outline,
                      color: theme.colorScheme.error),
                  title: Text(
                    'Remove photo',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    setState(() => _profileImage = null);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<String?> _uploadProfileImage(String userId) async {
    if (_profileImage == null) return null;

    try {
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();
      final currentAvatarUrl = userDoc.data()?['avatar_url'] as String?;

      if (currentAvatarUrl != null && currentAvatarUrl.isNotEmpty) {
        await CloudinaryService.deleteFile(currentAvatarUrl);
      }

      final imageUrl = await CloudinaryService.uploadImage(
        _profileImage!,
        'luma/profiles/$userId',
      );

      if (imageUrl == null) throw Exception('Failed to upload image');

      await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .set({
        'avatar_url': imageUrl,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      return imageUrl;
    } catch (e) {
      debugPrint('Error uploading profile image: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LumaToast.friendlyError('Photo upload failed. $e'))),
        );
      }
      return null;
    }
  }

  Future<bool> _isUsernameTaken(String username) async {
    if (_isExistingUser &&
        _existingUsername != null &&
        _existingUsername == username) {
      return false;
    }
    try {
      final query = await FirebaseFirestore.instance
          .collection('users')
          .where('username', isEqualTo: username)
          .limit(1)
          .get();
      return query.docs.isNotEmpty;
    } catch (e) {
      debugPrint('Username check error: $e');
      rethrow;
    }
  }

  Future<void> _completeSetup() async {
    if (_nameController.text.trim().isEmpty) {
      _showError('Please enter your name');
      return;
    }
    if (_usernameError != null || _usernameController.text.trim().isEmpty) {
      _showError('Please enter a username');
      return;
    }

    setState(() => _isLoading = true);

    try {
      final userId = _userId;
      if (userId == null) {
        throw Exception('Not authenticated. Please log in again.');
      }
      final remote = Provider.of<AppRemoteConfigService>(context, listen: false);
      final existingProfile = await FirebaseFirestore.instance.collection('users').doc(userId).get();
      if (!existingProfile.exists && !remote.featureAllowed('new_signups_enabled')) {
        setState(() => _isLoading = false);
        _showError('New account registration is temporarily disabled by Luma.');
        return;
      }

      final username = _usernameController.text.trim();
      final taken = await _isUsernameTaken(username);
      if (taken) {
        setState(() {
          _isLoading = false;
          _usernameError = 'Username already taken';
        });
        return;
      }

      String? photoUrl;
      if (_profileImage != null) {
        photoUrl = await _uploadProfileImage(userId);
        if (photoUrl == null) {
          if (!mounted) return;
          setState(() => _isLoading = false);
          _showError('Image upload failed. Try again.');
          return;
        }
      }

      // Save to Firestore
      final updates = <String, dynamic>{
        'uid': userId,
        'username': username,
        'display_name': _nameController.text.trim(),
        'bio': _bioController.text.trim(),
        'updated_at': FieldValue.serverTimestamp(),
      };
      if (photoUrl != null) updates['avatar_url'] = photoUrl;

      await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .set(updates, SetOptions(merge: true));

      try {
        // Add Luma Official as a saved contact without creating a chat thread.
        // This keeps the official account out of the chat list until it messages the user.
        if (userId != 'nCG15DmSpYaYmmZa4l8oIuAcoJC3') {
          await FirebaseFirestore.instance
              .collection('users')
              .doc(userId)
              .collection('contacts')
              .doc('nCG15DmSpYaYmmZa4l8oIuAcoJC3')
              .set({
            'contact_user_id': 'nCG15DmSpYaYmmZa4l8oIuAcoJC3',
            'display_name': 'Luma Official',
            'username': 'lumaofficial',
            'is_official': true,
            'saved_at': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }
      } catch (e) {
        // Contact shortcut is non-blocking; profile creation must still succeed.
        debugPrint('Luma Official contact save warning: $e');
      }

      // Try to update the provider too, but don't fail if it errors
      try {
        final authProvider =
            Provider.of<LumaAuthProvider>(context, listen: false);
        authProvider.setMockUserId(userId);
        await authProvider.setupProfile(
          username: username,
          displayName: _nameController.text.trim(),
          bio: _bioController.text.trim().isNotEmpty
              ? _bioController.text.trim()
              : null,
          photoUrl: photoUrl,
          email: authProvider.email ?? FirebaseAuth.instance.currentUser?.email,
        );
      } catch (e) {
        debugPrint('Provider update warning (non-fatal): $e');
      }

      // Persist the newly-created account without replacing any account already saved.
      // The Premium limit is captured before leaving the original account's session.
      final accountPrefs = await SharedPreferences.getInstance();
      final accountDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();
      final canStoreMultiple = await hasVerifiedPremiumForCurrentUser(accountDoc.data(), expectedUid: userId);
      final accountSaved = await AccountManager.upsert(
        SavedAccount(
          uid: userId,
          name: _nameController.text.trim(),
          email: accountDoc.data()?['email']?.toString() ?? '',
          photoUrl: photoUrl ?? accountDoc.data()?['avatar_url']?.toString(),
          phone: accountDoc.data()?['phone']?.toString() ?? Provider.of<LumaAuthProvider>(context, listen: false).phoneNumber,
          username: username,
          bio: _bioController.text.trim(),
        ),
        premium: canStoreMultiple,
      );
      if (!accountSaved) {
        throw Exception('Could not save this account to the account switcher.');
      }
      await accountPrefs.remove('account_add_in_progress');
      await accountPrefs.remove('account_add_limit');
      await accountPrefs.remove('pending_mock_user_id');
      await accountPrefs.remove('pending_mock_phone');
      await accountPrefs.remove('pending_mock_username');
      await accountPrefs.remove('pending_mock_display_name');
      await accountPrefs.remove('pending_mock_bio');
      await accountPrefs.remove('pending_mock_avatar');
      await accountPrefs.remove('pending_mock_email');

      if (!mounted) return;
      setState(() => _isLoading = false);
      Navigator.pushReplacementNamed(context, '/main');
    } catch (e, stackTrace) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      debugPrint('COMPLETE SETUP ERROR: $e');
      debugPrint('STACK: $stackTrace');
      _showError('Error: $e');
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _usernameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final page = dark ? const Color(0xFF080B12) : const Color(0xFFF4F6FA);
    final card = dark ? const Color(0xFF141A25) : Colors.white;
    final text = dark ? Colors.white : const Color(0xFF172033);
    final muted = dark ? Colors.white60 : const Color(0xFF687386);

    return Scaffold(
      backgroundColor: page,
      body: Stack(
        children: [
          Positioned(
            top: -120,
            right: -90,
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  theme.colorScheme.primary.withOpacity(dark ? .24 : .12),
                  theme.colorScheme.primary.withOpacity(0),
                ]),
              ),
            ),
          ),
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          gradient: LinearGradient(
                            colors: [theme.colorScheme.primary, const Color(0xFF8056E8)],
                          ),
                        ),
                        child: const Icon(Icons.chat_bubble_rounded, color: Colors.white),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Luma Chat', style: TextStyle(
                            color: text, fontSize: 17, fontWeight: FontWeight.w800,
                          )),
                          Text('YOUR PROFILE', style: TextStyle(
                            color: muted, fontSize: 10, letterSpacing: 1.5,
                            fontWeight: FontWeight.w700,
                          )),
                        ],
                      ),
                      const Spacer(),
                      if (_hasCompleteProfile)
                        TextButton(
                          onPressed: _isLoading ? null : _proceedToApp,
                          child: const Text('Skip'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 30),
                  Text(
                    _hasCompleteProfile ? 'Make it yours.' : 'Let’s get you set up.',
                    style: TextStyle(color: text, fontSize: 29, height: 1.12, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _hasCompleteProfile
                        ? 'Update the details people see on your profile.'
                        : 'Choose how people will recognize you on Luma Chat.',
                    style: TextStyle(color: muted, fontSize: 14, height: 1.45),
                  ),
                  const SizedBox(height: 24),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
                    decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: theme.dividerColor.withOpacity(.35)),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withOpacity(dark ? .18 : .05), blurRadius: 26, offset: const Offset(0, 12)),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: GestureDetector(
                            onTap: _showImagePickerOptions,
                            child: Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: LinearGradient(colors: [
                                      theme.colorScheme.primary,
                                      const Color(0xFF9A6BFF),
                                    ]),
                                  ),
                                  child: Container(
                                    width: 112,
                                    height: 112,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: page,
                                      image: _profileImage != null
                                          ? DecorationImage(image: FileImage(_profileImage!), fit: BoxFit.cover)
                                          : (_existingAvatarUrl != null && _existingAvatarUrl!.isNotEmpty)
                                              ? DecorationImage(image: NetworkImage(_existingAvatarUrl!), fit: BoxFit.cover)
                                              : null,
                                    ),
                                    child: _profileImage == null &&
                                            (_existingAvatarUrl == null || _existingAvatarUrl!.isEmpty)
                                        ? Icon(Icons.person_rounded, size: 48, color: muted)
                                        : null,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  Icon(Icons.add_a_photo_outlined, size: 15, color: theme.colorScheme.primary),
                                  const SizedBox(width: 6),
                                  Text('Add profile photo', style: TextStyle(
                                    color: theme.colorScheme.primary, fontSize: 13, fontWeight: FontWeight.w700,
                                  )),
                                ]),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 26),
                        _buildField(
                          theme,
                          label: 'DISPLAY NAME',
                          hint: 'What should we call you?',
                          icon: Icons.person_outline_rounded,
                          controller: _nameController,
                        ),
                        const SizedBox(height: 18),
                        _buildField(
                          theme,
                          label: 'USERNAME',
                          hint: 'Choose a unique username',
                          icon: Icons.alternate_email_rounded,
                          controller: _usernameController,
                          onChanged: _validateUsername,
                          errorText: _usernameError,
                          prefix: const Text('@', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(height: 18),
                        _buildField(
                          theme,
                          label: 'BIO',
                          hint: 'A little about you (optional)',
                          icon: Icons.edit_note_rounded,
                          controller: _bioController,
                          maxLines: 3,
                        ),
                        const SizedBox(height: 26),
                        SizedBox(
                          width: double.infinity,
                          height: 54,
                          child: FilledButton(
                            onPressed: _isLoading ? null : _completeSetup,
                            style: FilledButton.styleFrom(
                              backgroundColor: theme.colorScheme.primary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                            child: _isLoading
                                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : Text(
                                    _hasCompleteProfile ? 'Save changes' : 'Create my profile',
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                  ),
                          ),
                        ),
                        if (_hasCompleteProfile) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: OutlinedButton(
                              onPressed: _isLoading ? null : _proceedToApp,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: text,
                                side: BorderSide(color: theme.dividerColor),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              child: const Text('Back to Luma Chat'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: Text('Your profile details can be changed anytime in Settings.',
                      textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildField(
    ThemeData theme, {
    required String label,
    required String hint,
    required IconData icon,
    required TextEditingController controller,
    int maxLines = 1,
    Function(String)? onChanged,
    String? errorText,
    Widget? prefix,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w500,
            color: theme.colorScheme.onSurface.withOpacity(0.7),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          maxLines: maxLines,
          onChanged: onChanged,
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontSize: 16,
          ),
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: prefix == null
                ? Icon(icon, color: theme.colorScheme.primary)
                : Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: prefix),
            prefixIconConstraints: const BoxConstraints(minWidth: 46),
            filled: true,
            fillColor: theme.brightness == Brightness.dark
                ? const Color(0xFF0D121C)
                : const Color(0xFFF5F7FB),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide.none),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: theme.dividerColor.withOpacity(.35))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5)),
            errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: Colors.redAccent)),
            focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: Colors.redAccent, width: 1.5)),
            errorText: errorText,
          ),
        ),
      ],
    );
  }
}
