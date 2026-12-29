import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/app_remote_config_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../services/premium_access.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../../services/ai_generation_service.dart';

class AIStudioScreen extends StatefulWidget {
  const AIStudioScreen({super.key});
  @override
  State<AIStudioScreen> createState() => _AIStudioScreenState();
}

class _AIStudioScreenState extends State<AIStudioScreen> {
  final _promptController = TextEditingController();
  final _detailsController = TextEditingController();
  String _tool = 'Rewrite';
  String _tone = 'Natural';
  String? _result;
  String? _error;
  bool _busy = false;

  static const _tools = <String, Map<String, dynamic>>{
    'Rewrite': {'icon': Icons.edit_note, 'hint': 'Paste text you want improved', 'instruction': 'Rewrite the supplied text to improve clarity, grammar, and flow while preserving its meaning.'},
    'Reply': {'icon': Icons.reply, 'hint': 'Paste the message you need to answer', 'instruction': 'Write a thoughtful, natural reply to the supplied message.'},
    'Caption': {'icon': Icons.photo_camera_outlined, 'hint': 'Describe the photo or moment', 'instruction': 'Create engaging social captions for the supplied description. Give three options.'},
    'Bio': {'icon': Icons.person_outline, 'hint': 'Tell us a little about yourself', 'instruction': 'Write three concise profile bio options based on the supplied details.'},
    'Brainstorm': {'icon': Icons.lightbulb_outline, 'hint': 'What are you working on?', 'instruction': 'Brainstorm practical, original ideas for the supplied topic. Organize them clearly.'},
    'Translate': {'icon': Icons.translate, 'hint': 'Paste text to translate', 'instruction': 'Translate the supplied text accurately. Preserve its tone and formatting.'},
    'Summarise': {'icon': Icons.summarize_outlined, 'hint': 'Paste a long message or text', 'instruction': 'Summarize the supplied text into its key points without inventing details.'},
    'Email': {'icon': Icons.mail_outline, 'hint': 'Describe the email you need', 'instruction': 'Draft a clear, polished email based on the supplied details.'},
  };

  @override
  void dispose() {
    _promptController.dispose();
    _detailsController.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final remote = Provider.of<AppRemoteConfigService>(context, listen: false);
    if (!remote.featureAllowed('ai_enabled') || remote.isBanned) {
      setState(() => _error = remote.isBanned ? 'This account is currently banned.' : 'Luma AI is temporarily disabled by Luma.');
      return;
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final userDoc = uid == null
        ? null
        : await FirebaseFirestore.instance.collection('users').doc(uid).get();
    if (!await hasVerifiedPremiumForCurrentUser(userDoc?.data())) {
      if (mounted) setState(() => _error = 'Luma AI Studio is included with verified Premium.');
      return;
    }
    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) {
      setState(() => _error = 'Add some text or describe what you need first.');
      return;
    }
    setState(() { _busy = true; _error = null; _result = null; });
    final instruction = _tools[_tool]!['instruction'] as String;
    final extra = _detailsController.text.trim();
    final request = '$instruction\n\nTone: $_tone.${extra.isEmpty ? '' : '\nAdditional instructions: $extra'}\n\nInput:\n$prompt';
    try {
      final answer = await AiGenerationService.generate(request,
        systemInstruction: 'You are Luma Studio, a careful writing and creativity assistant. Follow the selected task and tone. Do not claim to have performed external actions.',
      );
      if (!mounted) return;
      setState(() => _result = answer);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is AiGenerationException ? e.message : 'Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyResult() async {
    final result = _result;
    if (result == null || result.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: result));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied to clipboard')));
  }

  Future<void> _shareResult() async {
    final result = _result;
    if (result == null || result.isEmpty) return;
    await Share.share(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return Scaffold(
      appBar: AppBar(title: const Text('AI Studio'), elevation: 0, actions: [
        IconButton(tooltip: 'Clear', onPressed: _busy ? null : () => setState(() { _promptController.clear(); _detailsController.clear(); _result = null; _error = null; }), icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 28), children: [
        Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(gradient: LinearGradient(colors: [primary.withOpacity(.18), theme.colorScheme.surface]), borderRadius: BorderRadius.circular(20), border: Border.all(color: primary.withOpacity(.18))), child: Row(children: [
          Container(width: 48, height: 48, decoration: BoxDecoration(color: primary.withOpacity(.16), borderRadius: BorderRadius.circular(15)), child: Icon(Icons.auto_awesome, color: primary, size: 26)),
          const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Create with Luma AI', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)), const SizedBox(height: 4), Text('Writing, replies, captions, ideas and more.', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))]))
        ])),
        const SizedBox(height: 22),
        Text('Choose a tool', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: _tools.entries.map((entry) {
          final selected = _tool == entry.key;
          return ChoiceChip(avatar: Icon(entry.value['icon'] as IconData, size: 17, color: selected ? primary : theme.colorScheme.onSurfaceVariant), label: Text(entry.key), selected: selected, onSelected: _busy ? null : (_) => setState(() { _tool = entry.key; _result = null; _error = null; }),);
        }).toList()),
        const SizedBox(height: 20),
        Text('Your content', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        TextField(controller: _promptController, minLines: 5, maxLines: 9, textCapitalization: TextCapitalization.sentences, decoration: InputDecoration(hintText: _tools[_tool]!['hint'] as String, alignLabelWithHint: true, filled: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none), enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: theme.dividerColor.withOpacity(.35))), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: primary, width: 1.5)))),
        const SizedBox(height: 14),
        Row(children: [Expanded(child: DropdownButtonFormField<String>(value: _tone, decoration: const InputDecoration(labelText: 'Tone', border: OutlineInputBorder()), items: const ['Natural','Friendly','Professional','Casual','Confident','Funny','Formal'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: _busy ? null : (v) { if (v != null) setState(() => _tone = v); })), const SizedBox(width: 12), Expanded(child: TextField(controller: _detailsController, enabled: !_busy, decoration: const InputDecoration(labelText: 'Extra instructions', hintText: 'Optional', border: OutlineInputBorder()))) ]),
        const SizedBox(height: 16),
        FilledButton.icon(onPressed: _busy ? null : _generate, icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome), label: Text(_busy ? 'Creating…' : 'Generate with Luma AI'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)))),
        if (_error != null) ...[const SizedBox(height: 14), Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: theme.colorScheme.errorContainer, borderRadius: BorderRadius.circular(12)), child: Row(children: [Icon(Icons.error_outline, color: theme.colorScheme.onErrorContainer), const SizedBox(width: 10), Expanded(child: Text(_error!, style: TextStyle(color: theme.colorScheme.onErrorContainer))) ]))],
        if (_result != null) ...[
          const SizedBox(height: 24),
          Row(children: [Expanded(child: Text('Your result', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))), IconButton(tooltip: 'Copy', onPressed: _copyResult, icon: const Icon(Icons.copy_all_outlined)), IconButton(tooltip: 'Share', onPressed: _shareResult, icon: const Icon(Icons.share_outlined))]),
          Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest.withOpacity(.55), borderRadius: BorderRadius.circular(16), border: Border.all(color: theme.dividerColor.withOpacity(.35))), child: SelectableText(_result!, style: theme.textTheme.bodyLarge?.copyWith(height: 1.55))),
          const SizedBox(height: 10),
          OutlinedButton.icon(onPressed: _busy ? null : _generate, icon: const Icon(Icons.refresh), label: const Text('Try again')),
        ],
        const SizedBox(height: 20),
        Text('AI-generated content can contain mistakes. Review it before sharing.', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ])),
    );
  }
}