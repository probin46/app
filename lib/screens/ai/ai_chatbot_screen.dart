import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../services/premium_access.dart';
import '../../services/ai_generation_service.dart';

class AIChatbotScreen extends StatefulWidget {
  const AIChatbotScreen({super.key});
  @override
  State<AIChatbotScreen> createState() => _AIChatbotScreenState();
}

class _AIChatbotScreenState extends State<AIChatbotScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  final List<Map<String, dynamic>> _messages = [];
  bool _isLoading = false;

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(_scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  Future<void> _sendMessage() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final userDoc = uid == null
        ? null
        : await FirebaseFirestore.instance.collection('users').doc(uid).get();
    if (!await hasVerifiedPremiumForCurrentUser(userDoc?.data())) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Luma AI Chat is included with verified Premium.')),
        );
      }
      return;
    }
    final text = _messageController.text.trim();
    if (text.isEmpty || _isLoading) return;
    setState(() {
      _messages.add({'role': 'user', 'content': text, 'timestamp': DateTime.now()});
      _isLoading = true;
    });
    _messageController.clear();
    _scrollToBottom();
    try {
      final history = _messages.length > 13 ? _messages.sublist(_messages.length - 13) : _messages;
      final conversation = history.map((m) => '${m['role'] == 'user' ? 'User' : 'Luma AI'}: ${m['content']}').join('\n\n');
      final answer = await AiGenerationService.generate(conversation,
        systemInstruction: 'You are Luma AI, the helpful assistant inside Luma Chat. Maintain context across this conversation. Answer clearly and honestly. If you are unsure, say so.',
      );
      if (!mounted) return;
      setState(() => _messages.add({'role': 'assistant', 'content': answer, 'timestamp': DateTime.now()}));
    } catch (e) {
      if (!mounted) return;
      final message = e is AiGenerationException ? e.message : 'Luma AI could not respond. Please try again.';
      setState(() => _messages.add({'role': 'assistant', 'content': message, 'timestamp': DateTime.now(), 'isError': true}));
    } finally {
      if (mounted) { setState(() => _isLoading = false); _scrollToBottom(); }
    }
  }

  String _formatTime(DateTime time) => '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Row(children: [
        CircleAvatar(radius: 18, backgroundColor: theme.colorScheme.primary.withOpacity(.14), child: Icon(Icons.auto_awesome, color: theme.colorScheme.primary, size: 19)),
        const SizedBox(width: 10),
        const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Luma AI'), Text('Your chat assistant', style: TextStyle(fontSize: 11, color: Colors.grey))]),
      ]), actions: [IconButton(tooltip: 'New conversation', onPressed: _isLoading ? null : () => setState(_messages.clear), icon: const Icon(Icons.add_comment_outlined))]),
      body: Column(children: [
        Expanded(child: _messages.isEmpty ? Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.auto_awesome, size: 58, color: theme.colorScheme.primary.withOpacity(.45)), const SizedBox(height: 16),
          Text('Ask Luma AI anything', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)), const SizedBox(height: 8),
          Text('Get help writing, brainstorming, learning, translating and more.', textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ]))) : ListView.builder(controller: _scrollController, padding: const EdgeInsets.all(16), itemCount: _messages.length, itemBuilder: (context, index) {
          final message = _messages[index];
          final isUser = message['role'] == 'user';
          final isError = message['isError'] == true;
          return Align(alignment: isUser ? Alignment.centerRight : Alignment.centerLeft, child: Container(
            margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(13),
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .84),
            decoration: BoxDecoration(color: isUser ? theme.colorScheme.primary : (isError ? theme.colorScheme.errorContainer : theme.colorScheme.surfaceContainerHighest), borderRadius: BorderRadius.circular(17).copyWith(bottomRight: isUser ? const Radius.circular(4) : null, bottomLeft: !isUser ? const Radius.circular(4) : null)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SelectableText(message['content'] as String, style: TextStyle(color: isUser ? theme.colorScheme.onPrimary : (isError ? theme.colorScheme.onErrorContainer : theme.colorScheme.onSurface), height: 1.45)),
              const SizedBox(height: 5), Align(alignment: Alignment.bottomRight, child: Text(_formatTime(message['timestamp'] as DateTime), style: TextStyle(fontSize: 10, color: isUser ? theme.colorScheme.onPrimary.withOpacity(.7) : theme.colorScheme.onSurfaceVariant))),
            ]),
          ));
        })),
        if (_isLoading) const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 10), child: Row(children: [SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 10), Text('Luma AI is thinking…', style: TextStyle(fontSize: 12, color: Colors.grey))])),
        Container(padding: const EdgeInsets.fromLTRB(12, 10, 12, 10), decoration: BoxDecoration(color: theme.colorScheme.surface, border: Border(top: BorderSide(color: theme.dividerColor.withOpacity(.25)))), child: SafeArea(top: false, child: Row(children: [
          Expanded(child: TextField(controller: _messageController, enabled: !_isLoading, minLines: 1, maxLines: 5, textCapitalization: TextCapitalization.sentences, textInputAction: TextInputAction.send, onSubmitted: (_) => _sendMessage(), decoration: InputDecoration(hintText: 'Message Luma AI…', filled: true, fillColor: theme.colorScheme.surfaceContainerHighest, contentPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 12), border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)))),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: _isLoading ? null : _sendMessage, tooltip: 'Send message', icon: const Icon(Icons.arrow_upward_rounded)),
        ]))),
      ]),
    );
  }
}