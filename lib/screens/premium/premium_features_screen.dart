import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../services/ai_generation_service.dart';
import '../../services/account_manager.dart';
import '../../services/premium_access.dart';
import '../ai/ai_chatbot_screen.dart';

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
      final verified = await hasVerifiedPremiumForCurrentUser(data);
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
    if (_premium) return true;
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
    if (accepted != true || input.text.trim().isEmpty) return;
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
    if (mounted) setState(() => _loading = true);
    try {
      final mime = file.extension?.toLowerCase() == 'wav' ? 'audio/wav'
          : file.extension?.toLowerCase() == 'mp3' ? 'audio/mpeg' : 'audio/mp4';
      final transcript = await AiGenerationService.transcribeAudio(bytes, mimeType: mime);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Voice transcription'),
          content: SelectableText(transcript),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e is AiGenerationException ? e.message : 'Transcription failed.')),
      );
    } finally {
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
        content: TextField(controller: controller, maxLength: 24,
          decoration: const InputDecoration(prefixText: 'luma.me/', hintText: 'youridentity')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty) return;
    if (!RegExp(r'^[a-zA-Z0-9_.]{3,24}$').hasMatch(value)) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Use 3–24 letters, numbers, dots or underscores.')));
      return;
    }
    await _save({'luma_identity': value, 'username': value});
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

  Future<void> _manageAccounts() async {
    if (!await _guard()) return;
    final current = _auth.currentUser;
    if (current != null) {
      await AccountManager.upsert(
        SavedAccount(
          uid: current.uid,
          name: current.displayName ?? current.email ?? 'Luma account',
          email: current.email ?? '',
          photoUrl: current.photoURL,
        ),
        premium: true,
      );
    }
    final accounts = await AccountManager.load();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Multiple accounts'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${accounts.length} of ${AccountManager.premiumAccountLimit} Premium accounts saved'),
            const SizedBox(height: 10),
            ...accounts.map((account) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(child: Text(account.name.isEmpty ? 'L' : account.name[0].toUpperCase())),
              title: Text(account.name),
              subtitle: Text(account.email),
              trailing: account.uid == current?.uid
                  ? const Chip(label: Text('Active'))
                  : IconButton(
                      tooltip: 'Remove account',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await AccountManager.remove(account.uid);
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                        _manageAccounts();
                      },
                    ),
            )),
            const SizedBox(height: 8),
            const Text('To switch accounts, sign out and sign in with the saved account credentials.',
              style: TextStyle(fontSize: 12)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
          FilledButton.icon(
            onPressed: accounts.length >= AccountManager.premiumAccountLimit
                ? null
                : () async {
                    Navigator.pop(dialogContext);
                    await _addAnotherAccount();
                  },
            icon: const Icon(Icons.add),
            label: const Text('Add account'),
          ),
        ],
      ),
    );
  }

  Future<void> _addAnotherAccount() async {
    final current = _auth.currentUser;
    if (current != null) {
      await AccountManager.upsert(
        SavedAccount(
          uid: current.uid,
          name: current.displayName ?? current.email ?? 'Luma account',
          email: current.email ?? '',
          photoUrl: current.photoURL,
        ),
        premium: true,
      );
    }
    await _auth.signOut();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
  }

  Future<void> _analytics() async {
    if (!await _guard()) return;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    final snap = await FirebaseFirestore.instance.collection('users').doc(uid)
        .collection('profile_views').get();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Profile analytics'),
        content: Text('Recorded profile views: ${snap.size}\n\nAnalytics will grow as profile-view tracking is enabled across Luma.'),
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

  Future<void> _run(String name) async {
    switch (name) {
      case 'AI Assistant':
        if (await _guard() && mounted) {
          Navigator.push(context, MaterialPageRoute(builder: (_) => const AIChatbotScreen()));
        }
        return;
      case 'Voice transcription': return _transcribe();
      case 'Message translation': return _aiTool(name, 'Translate the input into the requested target language. Preserve meaning and tone.', feature: 'message_translation');
      case 'AI chat summaries': return _aiTool(name, 'Summarise the supplied conversation. Highlight key decisions, tasks and important details.', feature: 'ai_chat_summaries');
      case 'Smart replies': return _aiTool(name, 'Write three short, natural reply suggestions to the supplied message. Return only the suggestions.', feature: 'smart_replies');
      case 'AI wallpaper creator': return _aiTool(name, 'Create a tasteful two-colour chat wallpaper gradient inspired by the description. Return exactly one line in this format, using two 8-digit ARGB hex colours: grad:FF112233,FF445566. Do not include any other text.', feature: 'ai_wallpaper_creator');
      case 'Animated profiles': return _toggle('animated_profile_enabled', name);
      case 'Exclusive themes': return _chooseTheme();
      case 'Profile analytics': return _analytics();
      case 'Luma Identity': return _identity();
      case 'Exclusive reactions': return _toggle('premium_reactions_enabled', name);
      case 'Premium Stories': return _toggle('premium_stories_enabled', name);
      case 'Larger file limits': return _toggle('premium_large_files_enabled', name);
      case 'Multiple accounts': return _manageAccounts();
      case 'Advanced privacy': return _advancedPrivacy();
      case 'Luma Memories': return _memory();
      case 'Advanced search': return _aiTool(name, 'Search the supplied exported chat text or pasted messages. Return the most relevant matches and explain why they match the query.', feature: 'advanced_search');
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
      'AI Assistant': 'Chat with Luma AI.',
      'Voice transcription': 'Convert an audio file into text.',
      'Message translation': 'Translate text into another language.',
      'AI chat summaries': 'Summarise a conversation or pasted messages.',
      'Smart replies': 'Generate three context-aware reply suggestions.',
      'AI wallpaper creator': 'Create an original wallpaper design prompt.',
      'Animated profiles': 'Enable animated profile media.',
      'Exclusive themes': 'Choose a Premium theme style.',
      'Profile analytics': 'View recorded profile engagement.',
      'Luma Identity': 'Set your unique Luma identity.',
      'Exclusive reactions': 'Enable Premium reaction preferences.',
      'Premium Stories': 'Enable Premium story preferences.',
      'Larger file limits': 'Enable the Premium file-limit entitlement.',
      'Multiple accounts': 'Manage additional signed-in accounts.',
      'Advanced privacy': 'Enable additional privacy preferences.',
      'Luma Memories': 'Save personal moments and notes.',
      'Advanced search': 'Find content in pasted or exported chat text.',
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
