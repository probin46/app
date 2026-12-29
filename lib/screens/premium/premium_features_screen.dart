import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/ai_generation_service.dart';
import '../../services/premium_access.dart';
import '../ai/ai_chatbot_screen.dart';
import '../settings/settings_screen.dart';

class PremiumFeaturesScreen extends StatefulWidget {
  const PremiumFeaturesScreen({super.key});

  @override
  State<PremiumFeaturesScreen> createState() => _PremiumFeaturesScreenState();
}

class _PremiumFeaturesScreenState extends State<PremiumFeaturesScreen> {
  final _auth = FirebaseAuth.instance;
  bool _loading = true;
  bool _premium = false;
  Map<String, dynamic> _user = {};

  static const _ai = <String>[
    'AI Assistant', 'Voice transcription', 'Message translation',
    'AI chat summaries', 'Smart replies', 'AI wallpaper creator'
  ];
  static const _social = <String>[
    'Animated profiles', 'Exclusive themes', 'Profile analytics',
    'Luma Identity', 'Exclusive reactions', 'Premium Stories'
  ];
  static const _power = <String>[
    'Larger file limits', 'Multiple accounts', 'Advanced privacy',
    'Luma Memories', 'Advanced search', 'Priority support'
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  DocumentReference<Map<String, dynamic>>? get _userRef {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return null;
    return FirebaseFirestore.instance.collection('users').doc(uid);
  }

  Future<void> _load() async {
    final ref = _userRef;
    if (ref == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final snap = await ref.get();
      final data = snap.data() ?? <String, dynamic>{};
      final verified = await hasVerifiedPremiumForCurrentUser(data, forceRefresh: true);
      if (!mounted) return;
      setState(() {
        _user = data;
        _premium = verified;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<bool> _guard() async {
    final ref = _userRef;
    if (ref != null) {
      try {
        final snapshot = await ref.get();
        final verified = await hasVerifiedPremiumForCurrentUser(
          snapshot.data(),
          forceRefresh: true,
        );
        if (mounted) setState(() => _premium = verified);
        if (verified) return true;
      } catch (_) {}
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This feature requires verified Luma Premium.')),
      );
    }
    return false;
  }

  Future<void> _save(Map<String, dynamic> values) async {
    final ref = _userRef;
    if (ref == null) return;
    await ref.set({...values, 'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    if (!mounted) return;
    setState(() => _user.addAll(values));
  }

  Future<void> _aiTool(String title, String instruction, {required String feature}) async {
    if (!await _guard()) return;
    final input = TextEditingController();
    final details = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: input, minLines: 3, maxLines: 7,
              decoration: const InputDecoration(hintText: 'Enter text or describe what you need')),
            const SizedBox(height: 10),
            TextField(controller: details,
              decoration: const InputDecoration(hintText: 'Optional instructions or target language')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Generate')),
        ],
      ),
    );
    if (accepted != true || input.text.trim().isEmpty) {
      input.dispose();
      details.dispose();
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      final answer = await AiGenerationService.generate(
        '$instruction\n\nAdditional instructions: ${details.text.trim()}\n\nInput:\n${input.text.trim()}',
        feature: feature,
        systemInstruction: 'You are Luma AI, a reliable assistant inside Luma Chat. Follow the requested task accurately and do not invent facts.',
      );
      if (feature == 'ai_wallpaper_creator') {
        final match = RegExp(r'grad:[0-9A-Fa-f]{8},[0-9A-Fa-f]{8}').firstMatch(answer);
        final uid = _auth.currentUser?.uid;
        if (match == null || uid == null) {
          throw const AiGenerationException('Luma AI could not create a valid wallpaper gradient. Try another description.');
        }
        await FirebaseFirestore.instance.collection('user_settings').doc(uid).set({
          'default_wallpaper': match.group(0),
          'ai_wallpaper_created_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
      await _save({
        'premium_last_tool': title,
        'premium_last_tool_at': FieldValue.serverTimestamp(),
      });
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(width: 480, child: SingleChildScrollView(child: SelectableText(answer))),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e is AiGenerationException ? e.message : 'Luma AI could not complete this request.')),
      );
    } finally {
      input.dispose();
      details.dispose();
      if (mounted) setState(() => _loading = false);
    }
  }



  Future<void> _summarizeChatHistory() async {
    if (!await _guard()) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    if (mounted) setState(() => _loading = true);
    try {
      final chats = await FirebaseFirestore.instance.collection('chats')
          .where('participants', arrayContains: uid).limit(80).get();
      if (!mounted) return;
      if (chats.docs.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No chats were found to summarize.')));
        return;
      }
      final selected = await showDialog<QueryDocumentSnapshot<Map<String, dynamic>>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Choose a conversation'),
          content: SizedBox(
            width: 420,
            height: 420,
            child: ListView.builder(
              itemCount: chats.docs.length,
              itemBuilder: (context, index) {
                final chat = chats.docs[index];
                final data = chat.data();
                final title = (data['name'] ?? data['title'] ?? data['chat_name'] ?? 'Chat').toString();
                return ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.forum_outlined)),
                  title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${(data['participants'] as List?)?.length ?? 0} participants'),
                  onTap: () => Navigator.pop(dialogContext, chat),
                );
              },
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel'))],
        ),
      );
      if (selected == null) return;
      final messages = await selected.reference.collection('messages')
          .orderBy('created_at', descending: true).limit(150).get();
      final ordered = messages.docs.reversed.toList();
      final transcript = ordered.map((doc) {
        final data = doc.data();
        final sender = (data['sender_name'] ?? data['senderName'] ?? data['sender_id'] ?? 'Member').toString();
        final body = (data['text'] ?? data['content'] ?? data['message'] ?? data['caption'] ?? '').toString().trim();
        final kind = (data['type'] ?? data['media_type'] ?? 'text').toString();
        if (body.isEmpty) return '$sender: [$kind attachment]';
        return '$sender: $body';
      }).join('\n');
      if (transcript.trim().isEmpty) throw const AiGenerationException('This conversation has no messages to summarize.');
      final summaryInput = transcript.length > 26000
          ? transcript.substring(transcript.length - 26000)
          : transcript;
      if (mounted) setState(() => _loading = true);
      final summary = await AiGenerationService.generate(
        'Summarize this real Luma Chat conversation from oldest to newest. Include the main topics, decisions, plans, unresolved questions, action items and important dates. Distinguish confirmed facts from suggestions. Do not invent details.\n\nConversation:\n$summaryInput',
        feature: 'ai_chat_summaries',
        systemInstruction: 'You are Luma AI. Summarize only the conversation provided, using clear headings and concise bullet points.',
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Conversation summary'),
          content: SizedBox(width: 480, child: SingleChildScrollView(child: SelectableText(summary))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
            FilledButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: summary));
                Navigator.pop(context);
                ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Summary copied.')));
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copy summary'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error is AiGenerationException ? error.message : 'Could not summarize this conversation.')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createAiWallpaper() async {
    if (!await _guard()) return;
    final controller = TextEditingController();
    final description = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create an AI wallpaper'),
        content: TextField(controller: controller, autofocus: true, minLines: 2, maxLines: 5,
          decoration: const InputDecoration(hintText: 'Describe a calm, beautiful wallpaper for your chats…')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Generate image')),
        ],
      ),
    );
    controller.dispose();
    if (description == null || description.isEmpty) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    if (mounted) setState(() => _loading = true);
    try {
      final bytes = await AiGenerationService.generateWallpaperImage(description);
      final ref = FirebaseStorage.instance.ref()
          .child('users/$uid/premium_wallpapers/${DateTime.now().microsecondsSinceEpoch}.png');
      await ref.putData(bytes, SettableMetadata(contentType: 'image/png'));
      final url = await ref.getDownloadURL();
      await FirebaseFirestore.instance.collection('user_settings').doc(uid).set({
        'default_wallpaper': url,
        'premium_ai_wallpaper_url': url,
        'premium_ai_wallpaper_prompt': description,
        'premium_ai_wallpaper_created_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await _save({'premium_ai_wallpaper_url': url});
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Your AI wallpaper is ready'),
          content: SizedBox(width: 320, height: 440,
            child: ClipRRect(borderRadius: BorderRadius.circular(14),
              child: Image.network(url, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Center(child: Text('Wallpaper saved.'))))),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error is AiGenerationException ? error.message : 'Could not save the generated wallpaper.')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }


  Future<void> _transcribe() async {
    if (!await _guard()) return;
    final picked = await FilePicker.platform.pickFiles(type: FileType.audio, withData: true);
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.first;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not read this audio file.')),
      );
      return;
    }
    if (bytes.length > 20 * 1024 * 1024) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose an audio file no larger than 20MB.')),
      );
      return;
    }
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    if (mounted) setState(() => _loading = true);
    Reference? temporaryAudio;
    try {
      final extension = (file.extension ?? 'm4a').toLowerCase();
      final mime = extension == 'wav' ? 'audio/wav'
          : extension == 'mp3' ? 'audio/mpeg'
          : extension == 'ogg' ? 'audio/ogg' : 'audio/mp4';
      temporaryAudio = FirebaseStorage.instance.ref()
          .child('users/$uid/transcription_temp/${DateTime.now().microsecondsSinceEpoch}.$extension');
      await temporaryAudio.putData(bytes, SettableMetadata(contentType: mime));
      final url = await temporaryAudio.getDownloadURL();
      final transcript = await AiGenerationService.transcribeAudioUrl(url);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Voice transcription'),
          content: SingleChildScrollView(child: SelectableText(transcript)),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error is AiGenerationException ? error.message : 'Transcription failed.')),
      );
    } finally {
      if (temporaryAudio != null) {
        try { await temporaryAudio.delete(); } catch (_) {}
      }
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggle(String key, String title) async {
    if (!await _guard()) return;
    final next = _user[key] != true;
    await _save({key: next});
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$title ${next ? 'enabled' : 'disabled'}')),
    );
  }

  Future<void> _chooseTheme() async {
    if (!await _guard()) return;
    const themes = {'Midnight Gold': 'midnight_gold', 'Ocean Glass': 'ocean_glass', 'Aurora': 'aurora', 'Rose Quartz': 'rose_quartz'};
    const wallpapers = {'midnight_gold': 'grad:FF15110A,FF302514', 'ocean_glass': 'grad:FF0B2330,FF145064', 'aurora': 'grad:FF14252C,FF45305C', 'rose_quartz': 'grad:FF351F2B,FF694052'};
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Exclusive themes'),
        children: themes.entries.map((e) => SimpleDialogOption(
          onPressed: () => Navigator.pop(context, e.value), child: Text(e.key),
        )).toList(),
      ),
    );
    if (selected != null) {
      final uid = _auth.currentUser?.uid;
      if (uid != null) {
        await FirebaseFirestore.instance.collection('user_settings').doc(uid).set({
          'premium_theme_id': selected,
          'default_wallpaper': wallpapers[selected],
        }, SetOptions(merge: true));
      }
      await _save({'premium_theme_id': selected});
    }
  }


  Future<void> _identity() async {
    if (!await _guard()) return;
    final controller = TextEditingController(text: (_user['luma_identity'] ?? '').toString());
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Luma Identity'),
        content: TextField(
          controller: controller,
          maxLength: 24,
          autocorrect: false,
          textCapitalization: TextCapitalization.none,
          decoration: const InputDecoration(prefixText: 'luma.me/', hintText: 'youridentity'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Claim identity')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.trim().isEmpty) return;
    final identity = value.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9](?:[a-z0-9._]{1,22}[a-z0-9])$').hasMatch(identity)) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Use 3–24 lowercase letters, numbers, dots or underscores.')),
      );
      return;
    }
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    final db = FirebaseFirestore.instance;
    final userRef = db.collection('users').doc(uid);
    final newClaim = db.collection('luma_identities').doc(identity);
    final previous = (_user['luma_identity'] ?? '').toString().trim().toLowerCase();
    final oldClaim = previous.isEmpty ? null : db.collection('luma_identities').doc(previous);
    try {
      await db.runTransaction((transaction) async {
        final claimed = await transaction.get(newClaim);
        final old = oldClaim == null || previous == identity
            ? null
            : await transaction.get(oldClaim);
        if (claimed.exists && claimed.data()?['uid'] != uid) {
          throw StateError('That Luma Identity is already taken.');
        }
        if (!claimed.exists) {
          transaction.set(newClaim, {
            'uid': uid,
            'identity': identity,
            'created_at': FieldValue.serverTimestamp(),
          });
        }
        if (old != null && old.exists && old.data()?['uid'] == uid) {
          transaction.delete(oldClaim!);
        }
        transaction.update(userRef, {
          'luma_identity': identity,
          'updated_at': FieldValue.serverTimestamp(),
        });
      });
      if (!mounted) return;
      setState(() => _user['luma_identity'] = identity);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Your identity is now luma.me/$identity')),
      );
    } catch (error) {
      if (!mounted) return;
      final message = error is StateError
          ? error.message.toString()
          : 'Could not claim this identity. Please try again.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _memory() async {
    if (!await _guard()) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    final memories = FirebaseFirestore.instance.collection('users').doc(uid)
        .collection('luma_memories');
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Luma Memories'),
        content: SizedBox(
          width: 480,
          height: 340,
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: memories.orderBy('created_at', descending: true).limit(40).snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) return const Center(child: Text('Could not load memories.'));
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) return const Center(child: Text('Your saved memories will appear here.'));
              return ListView.builder(
                itemCount: docs.length,
                itemBuilder: (context, index) {
                  final doc = docs[index];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text((doc.data()['text'] ?? '').toString()),
                    trailing: IconButton(
                      tooltip: 'Delete memory',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => doc.reference.delete(),
                    ),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(dialogContext);
              _addMemory();
            },
            icon: const Icon(Icons.add),
            label: const Text('Save memory'),
          ),
        ],
      ),
    );
  }

  Future<void> _addMemory() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save a Luma Memory'),
        content: TextField(controller: controller, minLines: 2, maxLines: 5,
          decoration: const InputDecoration(hintText: 'Write a moment, thought or note…')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Save memory')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty) return;
    await FirebaseFirestore.instance.collection('users').doc(uid)
        .collection('luma_memories').add({
      'text': value, 'created_at': FieldValue.serverTimestamp(),
    });
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Memory saved.')));
  }

  Future<void> _prioritySupport() async {
    if (!await _guard()) return;
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Priority support'),
        content: TextField(controller: controller, minLines: 2, maxLines: 5,
          decoration: const InputDecoration(hintText: 'How can Luma support help?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Send')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    await FirebaseFirestore.instance.collection('support_tickets').add({
      'uid': uid, 'message': value, 'priority': 'premium',
      'status': 'open', 'created_at': FieldValue.serverTimestamp(),
    });
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Priority support request sent.')));
  }


  Future<void> _analytics() async {
    if (!await _guard()) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    final snap = await FirebaseFirestore.instance.collection('users').doc(uid)
        .collection('profile_views')
        .orderBy('viewed_at', descending: true)
        .limit(20)
        .get();
    if (!mounted) return;
    final recentViews = snap.docs.map((doc) {
      final data = doc.data();
      final viewedAt = data['viewed_at'];
      final when = viewedAt is Timestamp
          ? viewedAt.toDate().toLocal().toString().substring(0, 16)
          : 'Recently';
      final username = (data['viewer_username'] ?? '').toString().trim();
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: const CircleAvatar(child: Icon(Icons.visibility_outlined, size: 18)),
        title: Text((data['viewer_name'] ?? (username.isNotEmpty ? username : 'Luma user')).toString()),
        subtitle: Text([
          if (username.isNotEmpty) '@$username',
          when,
        ].join(' · ')),
      );
    }).toList();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Profile analytics'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Recent unique profile visitors (up to 20 shown):'),
              const SizedBox(height: 8),
              if (recentViews.isEmpty)
                const Text('Your profile views will appear here when someone opens your public profile.')
              else
                Flexible(child: ListView(shrinkWrap: true, children: recentViews)),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ),
    );
  }

  Future<void> _advancedPrivacy() async {
    if (!await _guard()) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    final ref = FirebaseFirestore.instance.collection('user_settings').doc(uid);
    final snapshot = await ref.get();
    final data = snapshot.data() ?? <String, dynamic>{};
    bool hideLastSeen = data['last_seen_visible'] == false;
    bool hidePhone = data['phone_number_visible'] == false;
    bool hideProfilePhoto = data['profile_photo_visible'] == false;
    bool disableForwarding = data['forwarded_messages'] == false;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Advanced privacy shield'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hide last seen'),
              value: hideLastSeen,
              onChanged: (value) => setDialogState(() => hideLastSeen = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hide phone number'),
              value: hidePhone,
              onChanged: (value) => setDialogState(() => hidePhone = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hide profile photo'),
              value: hideProfilePhoto,
              onChanged: (value) => setDialogState(() => hideProfilePhoto = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Disable message forwarding'),
              value: disableForwarding,
              onChanged: (value) => setDialogState(() => disableForwarding = value),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                await ref.set({
                  'last_seen_visible': !hideLastSeen,
                  'phone_number_visible': !hidePhone,
                  'profile_photo_visible': !hideProfilePhoto,
                  'forwarded_messages': !disableForwarding,
                  'premium_privacy_mode': true,
                }, SetOptions(merge: true));
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Advanced privacy preferences saved.')),
                );
              },
              child: const Text('Save privacy settings'),
            ),
          ],
        ),
      ),
    );
  }


  Future<void> _advancedSearch() async {
    if (!await _guard()) return;
    final controller = TextEditingController();
    final query = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Search your Luma chats'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Search messages, captions or file names',
            prefixIcon: Icon(Icons.search),
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Search')),
        ],
      ),
    );
    controller.dispose();
    if (query == null || query.trim().isEmpty) return;

    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    if (mounted) setState(() => _loading = true);
    try {
      final chats = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: uid)
          .limit(60)
          .get();
      final needle = query.toLowerCase();
      final matches = <Map<String, dynamic>>[];
      for (var start = 0; start < chats.docs.length; start += 6) {
        final batch = chats.docs.skip(start).take(6);
        final results = await Future.wait(batch.map((chat) async {
          try {
            final messages = await chat.reference
                .collection('messages')
                .orderBy('created_at', descending: true)
                .limit(100)
                .get();
            final chatData = chat.data();
            final chatName = (chatData['name'] ?? chatData['title'] ?? 'Chat').toString();
            return messages.docs.where((message) {
              final data = message.data();
              final searchable = [
                data['text'], data['message'], data['content'],
                data['caption'], data['file_name'], data['fileName'],
              ].whereType<Object>().join(' ').toLowerCase();
              return searchable.contains(needle);
            }).map((message) {
              final data = message.data();
              final text = [
                data['text'], data['message'], data['content'],
                data['caption'], data['file_name'], data['fileName'],
              ].whereType<Object>().join(' ').trim();
              return <String, dynamic>{
                'chat': chatName,
                'text': text.isEmpty ? 'Matching attachment' : text,
                'created_at': data['created_at'],
              };
            }).toList();
          } catch (_) {
            return <Map<String, dynamic>>[];
          }
        }));
        for (final group in results) {
          matches.addAll(group);
          if (matches.length >= 100) break;
        }
        if (matches.length >= 100) break;
      }

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Search results (${matches.length})'),
          content: SizedBox(
            width: 520,
            height: 420,
            child: matches.isEmpty
                ? const Center(child: Text('No matching messages found in your recent chats.'))
                : ListView.separated(
                    itemCount: matches.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final item = matches[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item['chat'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(item['text'].toString(), maxLines: 3, overflow: TextOverflow.ellipsis),
                        leading: const Icon(Icons.message_outlined),
                      );
                    },
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not search your chats. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _run(String name) async {
    switch (name) {
      case 'AI Assistant':
        if (await _guard() && mounted) {
          Navigator.push(context, MaterialPageRoute(builder: (_) => const AIChatbotScreen()));
        }
        return;
      case 'Voice transcription': return _transcribe();
      case 'Message translation': return _aiTool(name, 'Translate the input into the requested target language. Preserve meaning and tone.', feature: 'message_translation');
      case 'AI chat summaries': return _summarizeChatHistory();
      case 'Smart replies': return _aiTool(name, 'Write three short, natural reply suggestions to the supplied message. Return only the suggestions.', feature: 'smart_replies');
      case 'AI wallpaper creator': return _createAiWallpaper();
      case 'Animated profiles': return _toggle('animated_profile_enabled', name);
      case 'Exclusive themes': return _chooseTheme();
      case 'Profile analytics': return _analytics();
      case 'Luma Identity': return _identity();
      case 'Exclusive reactions': return _toggle('premium_reactions_enabled', name);
      case 'Premium Stories': return _toggle('premium_stories_enabled', name);
      case 'Larger file limits': return _toggle('premium_large_files_enabled', name);
      case 'Multiple accounts':
        if (await _guard() && mounted) {
          Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
        }
        return;
      case 'Advanced privacy': return _advancedPrivacy();
      case 'Luma Memories': return _memory();
      case 'Advanced search': return _advancedSearch();
      case 'Priority support': return _prioritySupport();
    }
  }

  Widget _section(String title, List<String> items, IconData icon) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ...items.map((name) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(child: Icon(_icon(name))),
            title: Text(name),
            subtitle: Text(_description(name), maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: _loading ? null : () => _run(name),
          )),
        ]),
      ),
    );
  }

  IconData _icon(String name) {
    switch (name) {
      case 'AI Assistant': return Icons.auto_awesome;
      case 'Voice transcription': return Icons.mic;
      case 'Message translation': return Icons.translate;
      case 'AI chat summaries': return Icons.summarize;
      case 'Smart replies': return Icons.reply;
      case 'AI wallpaper creator': return Icons.wallpaper;
      case 'Animated profiles': return Icons.animation;
      case 'Exclusive themes': return Icons.palette;
      case 'Profile analytics': return Icons.analytics;
      case 'Luma Identity': return Icons.badge;
      case 'Exclusive reactions': return Icons.celebration;
      case 'Premium Stories': return Icons.auto_awesome_motion;
      case 'Larger file limits': return Icons.cloud_upload;
      case 'Multiple accounts': return Icons.devices;
      case 'Advanced privacy': return Icons.shield;
      case 'Luma Memories': return Icons.photo_library;
      case 'Advanced search': return Icons.search;
      default: return Icons.support_agent;
    }
  }

  String _description(String name) {
    const descriptions = {
      'AI Assistant': 'Open Luma AI from the Premium toolkit for help, writing and ideas.',
      'Voice transcription': 'Turn supported audio files and voice messages into selectable text.',
      'Message translation': 'Translate selected chat messages into natural English with Luma AI.',
      'AI chat summaries': 'Summarise recent chat messages and catch up on key plans and decisions.',
      'Smart replies': 'Generate three short replies from a selected message in the chat.',
      'AI wallpaper creator': 'Create and apply a custom gradient as your default wallpaper across chats.',
      'Animated profiles': 'Allow GIF profile photos on Android and Flutter Web.',
      'Exclusive themes': 'Apply a Premium colour and wallpaper theme across chats.',
      'Profile analytics': 'See unique visitors who opened your public profile, with recent visit times.',
      'Luma Identity': 'Claim a unique 3–24 character handle shown on your public profile.',
      'Exclusive reactions': 'Enable Premium reaction preferences.',
      'Premium Stories': 'Enable Premium story preferences.',
      'Larger file limits': 'Enable the Premium file-limit entitlement.',
      'Multiple accounts': 'Save and switch between up to five accounts.',
      'Advanced privacy': 'Control last seen, phone number, profile photo and forwarding.',
      'Luma Memories': 'Save personal moments and notes.',
      'Advanced search': 'Search recent messages, captions and file names across your chats.',
      'Priority support': 'Send a priority support request.',
    };
    return descriptions[name] ?? 'Premium feature';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (!_premium) return Scaffold(
      appBar: AppBar(title: const Text('Premium features')),
      body: const Center(child: Text('Verified Luma Premium is required.')),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Luma Premium features')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(colors: [Color(0xFF282116), Color(0xFF111111)]),
            border: Border.all(color: const Color(0xFFD6AD50)),
          ),
          child: const Row(children: [
            Icon(Icons.workspace_premium, color: Color(0xFFD6AD50), size: 34),
            SizedBox(width: 12),
            Expanded(child: Text('Your Premium toolkit', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold))),
          ]),
        ),
        const SizedBox(height: 12),
        _section('AI features', _ai, Icons.auto_awesome),
        _section('Social & personalisation', _social, Icons.palette),
        _section('Power features', _power, Icons.bolt),
      ]),
    );
  }
}
