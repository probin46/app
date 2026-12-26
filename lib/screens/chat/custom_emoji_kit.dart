// Dedicated Telegram-style inline custom emoji packs.
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../../services/cloudinary_service.dart';
import 'rich_composer.dart';

final RegExp _customEmojiToken = RegExp(r'\[\[lumaemoji:[^\]]+\]\]');
final RegExp _customEmojiOnly = RegExp(r'^(?:\s*\[\[lumaemoji:[^\]]+\]\]\s*)+

class CustomEmojiPanel extends StatefulWidget {
  final String uid, ownerName;
  final void Function(String token, String url) onSelected;
  const CustomEmojiPanel({super.key, required this.uid, required this.ownerName, required this.onSelected});
  @override State<CustomEmojiPanel> createState() => _CustomEmojiPanelState();
}
class _CustomEmojiPanelState extends State<CustomEmojiPanel> {
  final _search = TextEditingController();
  bool _busy = false;
  @override void dispose() { _search.dispose(); super.dispose(); }

  Future<void> _addPack() async {
    final c = TextEditingController();
    final id = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Add emoji pack'), content: TextField(controller: c, decoration: const InputDecoration(hintText: 'Paste pack link or ID')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim().split('/').last), child: const Text('Add'))]));
    c.dispose(); if (id == null || id.isEmpty) return;
    try {
      if (!(await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).get()).exists) throw 'Pack not found';
      await FirebaseFirestore.instance.collection('user_settings').doc(widget.uid)
        .set({'custom_emoji_pack_ids': FieldValue.arrayUnion([id])}, SetOptions(merge: true));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not add pack: $e'))); }
  }

  Future<void> _createPack() async {
    final c = TextEditingController(text: 'My Emoji Pack');
    final title = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Create emoji pack'), content: TextField(controller: c, maxLength: 40),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Create'))]));
    c.dispose(); if (title == null || title.isEmpty) return;
    final id = const Uuid().v4();
    await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).set({
      'title': title, 'owner_id': widget.uid, 'owner_name': widget.ownerName,
      'created_at': FieldValue.serverTimestamp(), 'items': []});
    await FirebaseFirestore.instance.collection('user_settings').doc(widget.uid)
      .set({'custom_emoji_pack_ids': FieldValue.arrayUnion([id])}, SetOptions(merge: true));
    await _addEmoji(id);
  }

  Future<void> _addEmoji(String packId) async {
    if (_busy) return;
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 90, maxWidth: 512, maxHeight: 512);
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final url = await CloudinaryService.uploadImage(File(file.path), 'luma/custom-emojis');
      if (url == null || url.isEmpty) throw 'Upload failed';
      final item = {'id': const Uuid().v4(), 'url': url, 'name': file.name};
      await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(packId)
        .update({'items': FieldValue.arrayUnion([item]), 'updated_at': FieldValue.serverTimestamp()});
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not add emoji: $e'))); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override Widget build(BuildContext context) {
    if (widget.uid.isEmpty) return const Center(child: Text('Sign in to use custom emojis'));
    return StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
      stream: FirebaseFirestore.instance.collection('user_settings').doc(widget.uid).snapshots(),
      builder: (context, settings) {
        final raw = settings.data?.data()?['custom_emoji_pack_ids'];
        final ids = raw is List ? raw.map((e) => e.toString()).toSet().toList() : <String>[];
        return Column(children: [
          Padding(padding: const EdgeInsets.all(10), child: Row(children: [
            Expanded(child: TextField(controller: _search, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: 'Search packs', prefixIcon: const Icon(Icons.search), filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none)))),
            IconButton(onPressed: _addPack, icon: const Icon(Icons.person_add_alt_1)),
            IconButton(onPressed: _createPack, icon: const Icon(Icons.add_circle_outline)),
          ])),
          if (_busy) const LinearProgressIndicator(),
          Expanded(child: ids.isEmpty ? Center(child: TextButton.icon(onPressed: _createPack,
            icon: const Icon(Icons.add), label: const Text('Create your first custom emoji pack')))
          : ListView(children: ids.map((id) => StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
            stream: FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).snapshots(),
            builder: (context, snap) {
              final d = snap.data?.data(); if (d == null) return const SizedBox.shrink();
              final title = (d['title'] ?? 'Emoji pack').toString();
              if (_search.text.isNotEmpty && !title.toLowerCase().contains(_search.text.toLowerCase())) return const SizedBox.shrink();
              final items = (d['items'] is List ? d['items'] as List : const []).whereType<Map>().toList();
              final mine = d['owner_id'] == widget.uid;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.fromLTRB(12,8,4,0), child: Row(children: [
                  Expanded(child: Text('$title · ${items.length}', style: const TextStyle(fontWeight: FontWeight.w700))),
                  IconButton(onPressed: () { Clipboard.setData(ClipboardData(text: 'https://luma-chat-web-telex5.vercel.app/emoji-pack/$id')); },
                    icon: const Icon(Icons.link, size: 19)),
                  if (mine) IconButton(onPressed: () => _addEmoji(id), icon: const Icon(Icons.add)),
                ])),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Wrap(spacing: 8, runSpacing: 8,
                  children: items.map((e) {
                    final item = Map<String,dynamic>.from(e);
                    final token = '[[lumaemoji:$id:${item['id']}]]'; final url = (item['url'] ?? '').toString();
                    return GestureDetector(onTap: () { FormattedInputController.registerCustomEmoji(token, url); widget.onSelected(token, url); },
                      child: SizedBox(width: 58, height: 58, child: Image.network(url, fit: BoxFit.contain,
                        errorBuilder: (_,__,___) => const Icon(Icons.broken_image))));
                  }).toList())),
                const Divider(height: 16),
              ]);
            })).toList())),
        ]);
      });
  }
}

/// Resolves persisted custom emoji tokens into image spans. A token on its own
/// is rendered as a large, bubble-free emoji; inline tokens remain text-sized.
class CustomEmojiMessageText extends StatelessWidget {
  final String text;
  final Map<String, dynamic> assets;
  final TextStyle style;
  const CustomEmojiMessageText({super.key, required this.text, required this.assets, required this.style});

  Widget _render(Map<String, dynamic> resolved) {
    final spans = <InlineSpan>[];
    final onlyEmoji = _customEmojiOnly.hasMatch(text.trim());
    final size = onlyEmoji ? 88.0 : (style.fontSize ?? 15.0) * 1.9;
    var cursor = 0;
    for (final match in _customEmojiToken.allMatches(text)) {
      if (match.start > cursor) spans.add(TextSpan(text: text.substring(cursor, match.start), style: style));
      final token = match.group(0)!;
      final url = (assets[token] ?? resolved[token] ?? FormattedInputController.customEmojiUrls[token])?.toString();
      if (url != null && url.isNotEmpty) {
        spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Image.network(url, width: size, height: size, fit: BoxFit.contain,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) => wasSynchronouslyLoaded || frame != null ? child : SizedBox(width: size, height: size, child: const Center(child: CircularProgressIndicator(strokeWidth: 1.5))),
            errorBuilder: (_, __, ___) => SizedBox(width: size, height: size, child: const Icon(Icons.emoji_emotions_outlined, size: 22))),
        )));
      } else {
        // Never expose internal pack/item IDs in the visible message if an asset
        // is temporarily unavailable.
        spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle,
          child: SizedBox(width: size, height: size, child: const Center(child: Icon(Icons.auto_awesome, size: 22)))));
      }
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
    return RichText(text: TextSpan(style: style, children: spans));
  }

  @override
  Widget build(BuildContext context) {
    final needsLookup = _customEmojiToken.allMatches(text).any((m) =>
      assets[m.group(0)] == null && FormattedInputController.customEmojiUrls[m.group(0)] == null);
    if (!needsLookup) return _render(const {});
    return FutureBuilder<Map<String, String>>(
      future: resolveCustomEmojiAssetsForText(text),
      builder: (context, snapshot) => _render(snapshot.data ?? const {}),
    );
  }
}

Future<Map<String, String>> resolveCustomEmojiAssetsForText(String text) async {
  final assets = customEmojiAssetsForText(text);
  final re = RegExp(r'\[\[lumaemoji:([^:\]]+):([^\]]+)\]\]');
  final missing = <String, Set<String>>{};
  for (final match in re.allMatches(text)) {
    final token = match.group(0)!;
    if (assets.containsKey(token)) continue;
    missing.putIfAbsent(match.group(1)!, () => <String>{}).add(match.group(2)!);
  }
  for (final entry in missing.entries) {
    try {
      final snap = await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(entry.key).get();
      final items = snap.data()?['items'];
      if (items is! List) continue;
      for (final raw in items.whereType<Map>()) {
        final item = Map<String, dynamic>.from(raw);
        final id = item['id']?.toString();
        final url = item['url']?.toString();
        if (id != null && entry.value.contains(id) && url != null && url.isNotEmpty) {
          assets['[[lumaemoji:${entry.key}:$id]]'] = url;
          FormattedInputController.registerCustomEmoji('[[lumaemoji:${entry.key}:$id]]', url);
        }
      }
    } catch (_) {}
  }
  return assets;
}

Map<String, String> customEmojiAssetsForText(String text) {
  final assets = <String, String>{};
  for (final match in _customEmojiToken.allMatches(text)) {
    final token = match.group(0)!;
    final url = FormattedInputController.customEmojiUrls[token];
    if (url != null && url.isNotEmpty) assets[token] = url;
  }
  return assets;
}

List<InlineSpan> customEmojiInputSpans(String text, TextStyle style) {
  final spans = <InlineSpan>[];
  final onlyEmoji = _customEmojiOnly.hasMatch(text.trim());
  final size = onlyEmoji ? 52.0 : (style.fontSize ?? 15.0) * 1.8;
  var cursor = 0;
  for (final match in _customEmojiToken.allMatches(text)) {
    if (match.start > cursor) spans.add(TextSpan(text: text.substring(cursor, match.start), style: style));
    final token = match.group(0)!;
    final url = FormattedInputController.customEmojiUrls[token];
    if (url == null) {
      spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: SizedBox(width: size, height: size, child: Icon(Icons.auto_awesome, size: onlyEmoji ? 30 : 18, color: style.color?.withOpacity(0.55)))));
    } else {
      spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Image.network(
        url, width: size, height: size, fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => SizedBox(width: size, height: size),
      )));
    }
    cursor = match.end;
  }
  if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
  return spans;
});

class CustomEmojiPanel extends StatefulWidget {
  final String uid, ownerName;
  final void Function(String token, String url) onSelected;
  const CustomEmojiPanel({super.key, required this.uid, required this.ownerName, required this.onSelected});
  @override State<CustomEmojiPanel> createState() => _CustomEmojiPanelState();
}
class _CustomEmojiPanelState extends State<CustomEmojiPanel> {
  final _search = TextEditingController();
  bool _busy = false;
  @override void dispose() { _search.dispose(); super.dispose(); }

  Future<void> _addPack() async {
    final c = TextEditingController();
    final id = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Add emoji pack'), content: TextField(controller: c, decoration: const InputDecoration(hintText: 'Paste pack link or ID')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim().split('/').last), child: const Text('Add'))]));
    c.dispose(); if (id == null || id.isEmpty) return;
    try {
      if (!(await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).get()).exists) throw 'Pack not found';
      await FirebaseFirestore.instance.collection('user_settings').doc(widget.uid)
        .set({'custom_emoji_pack_ids': FieldValue.arrayUnion([id])}, SetOptions(merge: true));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not add pack: $e'))); }
  }

  Future<void> _createPack() async {
    final c = TextEditingController(text: 'My Emoji Pack');
    final title = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Create emoji pack'), content: TextField(controller: c, maxLength: 40),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Create'))]));
    c.dispose(); if (title == null || title.isEmpty) return;
    final id = const Uuid().v4();
    await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).set({
      'title': title, 'owner_id': widget.uid, 'owner_name': widget.ownerName,
      'created_at': FieldValue.serverTimestamp(), 'items': []});
    await FirebaseFirestore.instance.collection('user_settings').doc(widget.uid)
      .set({'custom_emoji_pack_ids': FieldValue.arrayUnion([id])}, SetOptions(merge: true));
    await _addEmoji(id);
  }

  Future<void> _addEmoji(String packId) async {
    if (_busy) return;
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 90, maxWidth: 512, maxHeight: 512);
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final url = await CloudinaryService.uploadImage(File(file.path), 'luma/custom-emojis');
      if (url == null || url.isEmpty) throw 'Upload failed';
      final item = {'id': const Uuid().v4(), 'url': url, 'name': file.name};
      await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(packId)
        .update({'items': FieldValue.arrayUnion([item]), 'updated_at': FieldValue.serverTimestamp()});
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not add emoji: $e'))); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override Widget build(BuildContext context) {
    if (widget.uid.isEmpty) return const Center(child: Text('Sign in to use custom emojis'));
    return StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
      stream: FirebaseFirestore.instance.collection('user_settings').doc(widget.uid).snapshots(),
      builder: (context, settings) {
        final raw = settings.data?.data()?['custom_emoji_pack_ids'];
        final ids = raw is List ? raw.map((e) => e.toString()).toSet().toList() : <String>[];
        return Column(children: [
          Padding(padding: const EdgeInsets.all(10), child: Row(children: [
            Expanded(child: TextField(controller: _search, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: 'Search packs', prefixIcon: const Icon(Icons.search), filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none)))),
            IconButton(onPressed: _addPack, icon: const Icon(Icons.person_add_alt_1)),
            IconButton(onPressed: _createPack, icon: const Icon(Icons.add_circle_outline)),
          ])),
          if (_busy) const LinearProgressIndicator(),
          Expanded(child: ids.isEmpty ? Center(child: TextButton.icon(onPressed: _createPack,
            icon: const Icon(Icons.add), label: const Text('Create your first custom emoji pack')))
          : ListView(children: ids.map((id) => StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
            stream: FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).snapshots(),
            builder: (context, snap) {
              final d = snap.data?.data(); if (d == null) return const SizedBox.shrink();
              final title = (d['title'] ?? 'Emoji pack').toString();
              if (_search.text.isNotEmpty && !title.toLowerCase().contains(_search.text.toLowerCase())) return const SizedBox.shrink();
              final items = (d['items'] is List ? d['items'] as List : const []).whereType<Map>().toList();
              final mine = d['owner_id'] == widget.uid;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.fromLTRB(12,8,4,0), child: Row(children: [
                  Expanded(child: Text('$title · ${items.length}', style: const TextStyle(fontWeight: FontWeight.w700))),
                  IconButton(onPressed: () { Clipboard.setData(ClipboardData(text: 'https://luma-chat-web-telex5.vercel.app/emoji-pack/$id')); },
                    icon: const Icon(Icons.link, size: 19)),
                  if (mine) IconButton(onPressed: () => _addEmoji(id), icon: const Icon(Icons.add)),
                ])),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Wrap(spacing: 8, runSpacing: 8,
                  children: items.map((e) {
                    final item = Map<String,dynamic>.from(e);
                    final token = '[[lumaemoji:$id:${item['id']}]]'; final url = (item['url'] ?? '').toString();
                    return GestureDetector(onTap: () { FormattedInputController.registerCustomEmoji(token, url); widget.onSelected(token, url); },
                      child: SizedBox(width: 58, height: 58, child: Image.network(url, fit: BoxFit.contain,
                        errorBuilder: (_,__,___) => const Icon(Icons.broken_image))));
                  }).toList())),
                const Divider(height: 16),
              ]);
            })).toList())),
        ]);
      });
  }
}

/// Resolves persisted custom emoji tokens into image spans. A token on its own
/// is rendered as a large, bubble-free emoji; inline tokens remain text-sized.
class CustomEmojiMessageText extends StatelessWidget {
  final String text;
  final Map<String, dynamic> assets;
  final TextStyle style;
  const CustomEmojiMessageText({super.key, required this.text, required this.assets, required this.style});

  Widget _render(Map<String, dynamic> resolved) {
    final spans = <InlineSpan>[];
    final onlyEmoji = _customEmojiOnly.hasMatch(text.trim());
    final size = onlyEmoji ? 88.0 : (style.fontSize ?? 15.0) * 1.9;
    var cursor = 0;
    for (final match in _customEmojiToken.allMatches(text)) {
      if (match.start > cursor) spans.add(TextSpan(text: text.substring(cursor, match.start), style: style));
      final token = match.group(0)!;
      final url = (assets[token] ?? resolved[token] ?? FormattedInputController.customEmojiUrls[token])?.toString();
      if (url != null && url.isNotEmpty) {
        spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Image.network(url, width: size, height: size, fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => SizedBox(width: size, height: size, child: const Icon(Icons.emoji_emotions_outlined, size: 22))),
        )));
      } else {
        // Never expose internal pack/item IDs in the visible message if an asset
        // is temporarily unavailable.
        spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle,
          child: SizedBox(width: size, height: size, child: const Center(child: Icon(Icons.auto_awesome, size: 22)))));
      }
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
    return RichText(text: TextSpan(style: style, children: spans));
  }

  @override
  Widget build(BuildContext context) {
    final needsLookup = _customEmojiToken.allMatches(text).any((m) =>
      assets[m.group(0)] == null && FormattedInputController.customEmojiUrls[m.group(0)] == null);
    if (!needsLookup) return _render(const {});
    return FutureBuilder<Map<String, String>>(
      future: resolveCustomEmojiAssetsForText(text),
      builder: (context, snapshot) => _render(snapshot.data ?? const {}),
    );
  }
}

Future<Map<String, String>> resolveCustomEmojiAssetsForText(String text) async {
  final assets = customEmojiAssetsForText(text);
  final re = RegExp(r'\[\[lumaemoji:([^:\]]+):([^\]]+)\]\]');
  final missing = <String, Set<String>>{};
  for (final match in re.allMatches(text)) {
    final token = match.group(0)!;
    if (assets.containsKey(token)) continue;
    missing.putIfAbsent(match.group(1)!, () => <String>{}).add(match.group(2)!);
  }
  for (final entry in missing.entries) {
    try {
      final snap = await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(entry.key).get();
      final items = snap.data()?['items'];
      if (items is! List) continue;
      for (final raw in items.whereType<Map>()) {
        final item = Map<String, dynamic>.from(raw);
        final id = item['id']?.toString();
        final url = item['url']?.toString();
        if (id != null && entry.value.contains(id) && url != null && url.isNotEmpty) {
          assets['[[lumaemoji:${entry.key}:$id]]'] = url;
          FormattedInputController.registerCustomEmoji('[[lumaemoji:${entry.key}:$id]]', url);
        }
      }
    } catch (_) {}
  }
  return assets;
}

Map<String, String> customEmojiAssetsForText(String text) {
  final assets = <String, String>{};
  for (final match in _customEmojiToken.allMatches(text)) {
    final token = match.group(0)!;
    final url = FormattedInputController.customEmojiUrls[token];
    if (url != null && url.isNotEmpty) assets[token] = url;
  }
  return assets;
}

List<InlineSpan> customEmojiInputSpans(String text, TextStyle style) {
  final spans = <InlineSpan>[];
  final onlyEmoji = _customEmojiOnly.hasMatch(text.trim());
  final size = onlyEmoji ? 52.0 : (style.fontSize ?? 15.0) * 1.8;
  var cursor = 0;
  for (final match in _customEmojiToken.allMatches(text)) {
    if (match.start > cursor) spans.add(TextSpan(text: text.substring(cursor, match.start), style: style));
    final token = match.group(0)!;
    final url = FormattedInputController.customEmojiUrls[token];
    if (url == null) {
      spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: SizedBox(width: size, height: size, child: Icon(Icons.auto_awesome, size: onlyEmoji ? 30 : 18, color: style.color?.withOpacity(0.55)))));
    } else {
      spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Image.network(
        url, width: size, height: size, fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => SizedBox(width: size, height: size),
      )));
    }
    cursor = match.end;
  }
  if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
  return spans;
}