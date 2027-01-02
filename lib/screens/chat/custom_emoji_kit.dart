// Dedicated Telegram-style inline custom emoji packs.
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../../services/cloudinary_service.dart';
import 'rich_composer.dart';
import 'luma_animated_emoji.dart';
import '../../widgets/custom_emoji_picker.dart' show kLumaCustomEmojiPacks;

final RegExp _customEmojiToken = RegExp(r'\[\[lumaemoji:[^\]]+\]\]');
final RegExp _customEmojiOnly = RegExp(r'^(?:\s*\[\[lumaemoji:[^\]]+\]\]\s*)+$');
bool isCustomEmojiOnlyText(String text) => _customEmojiOnly.hasMatch(text.trim());

class CustomEmojiPanel extends StatefulWidget {
  final String uid, ownerName;
  final void Function(String token, String url) onSelected;
  const CustomEmojiPanel({super.key, required this.uid, required this.ownerName, required this.onSelected});
  @override State<CustomEmojiPanel> createState() => _CustomEmojiPanelState();
}
class _CustomEmojiPanelState extends State<CustomEmojiPanel> {
  final _search = TextEditingController();
  bool _busy = false;
  String _selectedBuiltInPack = 'Viral Reactions';
  @override void dispose() { _search.dispose(); super.dispose(); }

  Future<void> _addPack() async {
    final c = TextEditingController();
    final id = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Add emoji pack'),
      content: TextField(controller: c, decoration: const InputDecoration(hintText: 'Paste pack link or ID')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim().split('/').last), child: const Text('Add')),
      ],
    ));
    c.dispose();
    if (id == null || id.isEmpty) return;
    try {
      if (!(await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).get()).exists) {
        throw Exception('Pack not found');
      }
      await FirebaseFirestore.instance.collection('user_settings').doc(widget.uid)
        .set({'custom_emoji_pack_ids': FieldValue.arrayUnion([id])}, SetOptions(merge: true));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not add pack: $e')));
    }
  }

  Future<void> _createPack() async {
    final c = TextEditingController(text: 'My Emoji Pack');
    final title = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Create emoji pack'),
      content: TextField(controller: c, maxLength: 40),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Create')),
      ],
    ));
    c.dispose();
    if (title == null || title.isEmpty) return;
    final id = const Uuid().v4();
    await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).set({
      'title': title, 'owner_id': widget.uid, 'owner_name': widget.ownerName,
      'created_at': FieldValue.serverTimestamp(), 'items': [],
    });
    await FirebaseFirestore.instance.collection('user_settings').doc(widget.uid)
      .set({'custom_emoji_pack_ids': FieldValue.arrayUnion([id])}, SetOptions(merge: true));
    await _addEmoji(id);
  }

  Future<void> _showBuiltInEmojiActions(String emoji) async {
    if (!mounted) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(emoji, style: const TextStyle(fontSize: 48)),
            const SizedBox(height: 10),
            ListTile(
              leading: const Icon(Icons.send_rounded),
              title: const Text('Send custom emoji'),
              onTap: () => Navigator.pop(ctx, 'send'),
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_add_outlined),
              title: const Text('Save to favourites'),
              onTap: () => Navigator.pop(ctx, 'save'),
            ),
          ]),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'send') {
      widget.onSelected(lumaEmojiToken(emoji), '');
    } else if (action == 'save') {
      await FirebaseFirestore.instance.collection('user_settings').doc(widget.uid)
        .set({'custom_emoji_favorites': FieldValue.arrayUnion([emoji])}, SetOptions(merge: true));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Added to custom emoji favourites')),
      );
    }
  }

  Future<void> _showCommunityEmojiActions({
    required String token,
    required String url,
    required String packId,
    required String packTitle,
  }) async {
    if (!mounted) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 64, height: 64,
              child: Image.network(url, fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(Icons.emoji_emotions_outlined, size: 36))),
            const SizedBox(height: 8),
            Text(packTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.send_rounded),
              title: const Text('Send custom emoji'),
              onTap: () => Navigator.pop(ctx, 'send'),
            ),
            ListTile(
              leading: const Icon(Icons.link_rounded),
              title: const Text('Copy emoji pack link'),
              onTap: () => Navigator.pop(ctx, 'copy'),
            ),
          ]),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'send') {
      FormattedInputController.registerCustomEmoji(token, url);
      widget.onSelected(token, url);
    } else if (action == 'copy') {
      await Clipboard.setData(ClipboardData(
        text: 'https://luma-chat-web-git-flutter-web-port-telex5.vercel.app/emoji-pack/' + packId,
      ));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Emoji pack link copied')),
      );
    }
  }

  Future<void> _addEmoji(String packId) async {
    if (_busy) return;
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 90, maxWidth: 512, maxHeight: 512);
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final url = await CloudinaryService.uploadImage(File(file.path), 'luma/custom-emojis');
      if (url == null || url.isEmpty) throw Exception('Upload failed');
      final item = {'id': const Uuid().v4(), 'url': url, 'name': file.name};
      await FirebaseFirestore.instance.collection('custom_emoji_packs').doc(packId)
        .update({'items': FieldValue.arrayUnion([item]), 'updated_at': FieldValue.serverTimestamp()});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not add emoji: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override Widget build(BuildContext context) {
    if (widget.uid.isEmpty) return const Center(child: Text('Sign in to use custom emojis'));
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('user_settings').doc(widget.uid).snapshots(),
      builder: (context, settings) {
        final raw = settings.data?.data()?['custom_emoji_pack_ids'];
        final ids = raw is List ? raw.map((e) => e.toString()).toSet().toList() : <String>[];
        return Column(children: [
          Padding(padding: const EdgeInsets.all(10), child: Row(children: [
            Expanded(child: TextField(
              controller: _search, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: 'Search packs', prefixIcon: const Icon(Icons.search), filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none)),
            )),
            IconButton(onPressed: _addPack, icon: const Icon(Icons.person_add_alt_1)),
            IconButton(onPressed: _createPack, icon: const Icon(Icons.add_circle_outline)),
          ])),
          if (_busy) const LinearProgressIndicator(),
          Expanded(child: ListView(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(children: [
                const Expanded(child: Text('LUMA EMOJI PACKS', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.8))),
                Text('FREE', style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 10, fontWeight: FontWeight.w800)),
              ]),
            ),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: kLumaCustomEmojiPacks.keys.map((name) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: ChoiceChip(
                    label: Text(name),
                    selected: _selectedBuiltInPack == name,
                    onSelected: (_) => setState(() => _selectedBuiltInPack = name),
                    visualDensity: VisualDensity.compact,
                  ),
                )).toList(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, childAspectRatio: 1),
                itemCount: (kLumaCustomEmojiPacks[_selectedBuiltInPack] ?? const <String>[]).length,
                itemBuilder: (context, index) {
                  final emoji = kLumaCustomEmojiPacks[_selectedBuiltInPack]![index];
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _showBuiltInEmojiActions(emoji),
                    child: Center(child: LumaAnimatedEmoji(id: lumaEmojiId(emoji), size: 34)),
                  );
                },
              ),
            ),
            const Divider(height: 20),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: const Text('COMMUNITY PACKS', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.8)),
            ),
            if (ids.isEmpty)
              Center(child: TextButton.icon(onPressed: _createPack, icon: const Icon(Icons.add), label: const Text('Create your first custom emoji pack')))
            else
              ...ids.map((id) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance.collection('custom_emoji_packs').doc(id).snapshots(),
                builder: (context, snap) {
                  final d = snap.data?.data();
                  if (d == null) return const SizedBox.shrink();
                  final title = (d['title'] ?? 'Emoji pack').toString();
                  if (_search.text.isNotEmpty && !title.toLowerCase().contains(_search.text.toLowerCase())) return const SizedBox.shrink();
                  final items = (d['items'] is List ? d['items'] as List : const []).whereType<Map>().toList();
                  final mine = d['owner_id'] == widget.uid;
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(padding: const EdgeInsets.fromLTRB(12, 8, 4, 0), child: Row(children: [
                      Expanded(child: Text(title + ' · ' + items.length.toString(), style: const TextStyle(fontWeight: FontWeight.w700))),
                      IconButton(onPressed: () => Clipboard.setData(ClipboardData(text: 'https://luma-chat-web-telex5.vercel.app/emoji-pack/' + id)), icon: const Icon(Icons.link, size: 19)),
                      if (mine) IconButton(onPressed: () => _addEmoji(id), icon: const Icon(Icons.add)),
                    ])),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Wrap(spacing: 8, runSpacing: 8,
                      children: items.map((e) {
                        final item = Map<String, dynamic>.from(e);
                        final token = '[[lumaemoji:' + id + ':' + item['id'].toString() + ']]';
                        final url = (item['url'] ?? '').toString();
                        return GestureDetector(
                          onTap: () => _showCommunityEmojiActions(
                            token: token, url: url, packId: id, packTitle: title,
                          ),
                          child: SizedBox(width: 58, height: 58, child: Image.network(url, fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(Icons.broken_image))),
                        );
                      }).toList(),
                    )),
                    const Divider(height: 16),
                  ]);
                },
              )),
          ])),
        ]);
      },
    );
  }
}

class CustomEmojiMessageText extends StatelessWidget {
  final String text;
  final Map<String, dynamic> assets;
  final TextStyle style;
  const CustomEmojiMessageText({super.key, required this.text, required this.assets, required this.style});

  Widget _render(Map<String, String> resolved) {
    final spans = <InlineSpan>[];
    final size = isCustomEmojiOnlyText(text) ? 88.0 : (style.fontSize ?? 15.0) * 1.9;
    var cursor = 0;
    for (final match in _customEmojiToken.allMatches(text)) {
      if (match.start > cursor) spans.add(TextSpan(text: text.substring(cursor, match.start), style: style));
      final token = match.group(0)!;
      final payload = token.substring(12, token.length - 2).split(':');
      final isLuma = payload.length == 2 && payload.first == 'luma';
      final url = (assets[token] ?? resolved[token] ?? FormattedInputController.customEmojiUrls[token])?.toString();
      spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: isLuma
          ? LumaAnimatedEmoji(id: payload[1], size: size)
          : url == null || url.isEmpty
            ? SizedBox(width: size, height: size, child: const Icon(Icons.auto_awesome, size: 22))
            : Image.network(url, width: size, height: size, fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => SizedBox(width: size, height: size, child: const Icon(Icons.emoji_emotions_outlined, size: 22))),
      )));
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
    return RichText(text: TextSpan(style: style, children: spans));
  }

  @override Widget build(BuildContext context) {
    final needsLookup = _customEmojiToken.allMatches(text).any((m) =>
      !m.group(0)!.startsWith('[[lumaemoji:luma:') && assets[m.group(0)] == null && FormattedInputController.customEmojiUrls[m.group(0)] == null);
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
          final token = '[[lumaemoji:' + entry.key + ':' + id + ']]';
          assets[token] = url;
          FormattedInputController.registerCustomEmoji(token, url);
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
  final size = isCustomEmojiOnlyText(text) ? 52.0 : (style.fontSize ?? 15.0) * 1.8;
  var cursor = 0;
  for (final match in _customEmojiToken.allMatches(text)) {
    if (match.start > cursor) spans.add(TextSpan(text: text.substring(cursor, match.start), style: style));
    final token = match.group(0)!;
    final payload = token.substring(12, token.length - 2).split(':');
    final url = FormattedInputController.customEmojiUrls[token];
    spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: payload.length == 2 && payload.first == 'luma'
      ? LumaAnimatedEmoji(id: payload[1], size: size)
      : url == null || url.isEmpty
        ? SizedBox(width: size, height: size, child: const Icon(Icons.auto_awesome, size: 18))
        : Image.network(url, width: size, height: size, fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => SizedBox(width: size, height: size))));
  return spans;
}
).firstMatch(token);
      final isLuma = parts?.group(1) == 'luma';
      final url = (assets[token] ?? resolved[token] ?? FormattedInputController.customEmojiUrls[token])?.toString();
      spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: isLuma
          ? LumaAnimatedEmoji(id: parts!.group(2)!, size: size)
          : url == null || url.isEmpty
            ? SizedBox(width: size, height: size, child: const Icon(Icons.auto_awesome, size: 22))
            : Image.network(url, width: size, height: size, fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => SizedBox(width: size, height: size, child: const Icon(Icons.emoji_emotions_outlined, size: 22))),
      )));
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
    return RichText(text: TextSpan(style: style, children: spans));
  }

  @override Widget build(BuildContext context) {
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
          final token = '[[lumaemoji:' + entry.key + ':' + id + ']]';
          assets[token] = url;
          FormattedInputController.registerCustomEmoji(token, url);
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
  final size = isCustomEmojiOnlyText(text) ? 52.0 : (style.fontSize ?? 15.0) * 1.8;
  var cursor = 0;
  for (final match in _customEmojiToken.allMatches(text)) {
    if (match.start > cursor) spans.add(TextSpan(text: text.substring(cursor, match.start), style: style));
    final token = match.group(0)!;
    final url = FormattedInputController.customEmojiUrls[token];
    spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: url == null || url.isEmpty
      ? SizedBox(width: size, height: size, child: const Icon(Icons.auto_awesome, size: 18))
      : Image.network(url, width: size, height: size, fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => SizedBox(width: size, height: size))));
    cursor = match.end;
  }
  if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
  return spans;
}
).firstMatch(token);
    final url = FormattedInputController.customEmojiUrls[token];
    spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: parts?.group(1) == 'luma'
      ? LumaAnimatedEmoji(id: parts!.group(2)!, size: size)
      : url == null || url.isEmpty
        ? SizedBox(width: size, height: size, child: const Icon(Icons.auto_awesome, size: 18))
        : Image.network(url, width: size, height: size, fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => SizedBox(width: size, height: size))));
    cursor = match.end;
  }
  if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
  return spans;
}
).firstMatch(token);
      final isLuma = parts?.group(1) == 'luma';
      final url = (assets[token] ?? resolved[token] ?? FormattedInputController.customEmojiUrls[token])?.toString();
      spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: isLuma
          ? LumaAnimatedEmoji(id: parts!.group(2)!, size: size)
          : url == null || url.isEmpty
            ? SizedBox(width: size, height: size, child: const Icon(Icons.auto_awesome, size: 22))
            : Image.network(url, width: size, height: size, fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => SizedBox(width: size, height: size, child: const Icon(Icons.emoji_emotions_outlined, size: 22))),
      )));
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
    return RichText(text: TextSpan(style: style, children: spans));
  }

  @override Widget build(BuildContext context) {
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
          final token = '[[lumaemoji:' + entry.key + ':' + id + ']]';
          assets[token] = url;
          FormattedInputController.registerCustomEmoji(token, url);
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
  final size = isCustomEmojiOnlyText(text) ? 52.0 : (style.fontSize ?? 15.0) * 1.8;
  var cursor = 0;
  for (final match in _customEmojiToken.allMatches(text)) {
    if (match.start > cursor) spans.add(TextSpan(text: text.substring(cursor, match.start), style: style));
    final token = match.group(0)!;
    final url = FormattedInputController.customEmojiUrls[token];
    spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: url == null || url.isEmpty
      ? SizedBox(width: size, height: size, child: const Icon(Icons.auto_awesome, size: 18))
      : Image.network(url, width: size, height: size, fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => SizedBox(width: size, height: size))));
    cursor = match.end;
  }
  if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor), style: style));
  return spans;
}
