// ignore_for_file: deprecated_member_use
// sticker_pack_viewer.dart — put next to group_chat_screen.dart
import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

const Color _kAccent = Color(0xFF3390EC);

/// Full view of one sticker pack: every sticker in a grid, video (animated)
/// stickers are flagged, add/remove the pack, and rename / delete for your own pack.
/// Pops with `true` after a sticker is sent.
class StickerPackViewerScreen extends StatefulWidget {
  final String packId;
  final String uid;
  final void Function(String url, String? packId) onSend;
  const StickerPackViewerScreen({super.key, required this.packId, required this.uid, required this.onSend});

  @override
  State<StickerPackViewerScreen> createState() => _StickerPackViewerScreenState();
}

class _StickerPackViewerScreenState extends State<StickerPackViewerScreen> {
  Map<String, dynamic>? _pack;
  bool _loaded = false;
  List<String> _myIds = [];
  bool _busy = false;
  final List<StreamSubscription> _subs = [];

  String get _myPackId => 'my_${widget.uid}';
  bool get _isMine => widget.packId == _myPackId || _pack?['owner_id'] == widget.uid;
  bool get _added => _myIds.contains(widget.packId);

  List<Map<String, dynamic>> get _stickers {
    final raw = _pack?['stickers'];
    if (raw is! List) return [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  @override
  void initState() {
    super.initState();
    final fs = FirebaseFirestore.instance;
    _subs.add(fs.collection('sticker_packs').doc(widget.packId).snapshots().listen((d) {
      if (!mounted) return;
      setState(() {
        _pack = d.exists ? d.data() : null;
        _loaded = true;
      });
    }, onError: (_) {
      if (mounted) setState(() => _loaded = true);
    }));
    _subs.add(fs.collection('user_settings').doc(widget.uid).snapshots().listen((d) {
      final raw = d.data()?['sticker_pack_ids'];
      if (!mounted) return;
      setState(() => _myIds = raw is List ? raw.map((e) => e.toString()).toList() : []);
    }, onError: (_) {}));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _snack(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<bool?> _confirm(String title, String body, String action) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action, style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
  }

  Future<void> _toggleAdd() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FirebaseFirestore.instance.collection('user_settings').doc(widget.uid).set({
        'sticker_pack_ids': _added ? FieldValue.arrayRemove([widget.packId]) : FieldValue.arrayUnion([widget.packId]),
      }, SetOptions(merge: true));
    } catch (e) {
      _snack('Failed: $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _rename() async {
    final ctrl = TextEditingController(text: (_pack?['title'] ?? '').toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pack name'),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 40),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    final name = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true || name.isEmpty) return;
    try {
      await FirebaseFirestore.instance.collection('sticker_packs').doc(widget.packId).update({'title': name});
    } catch (e) {
      _snack('Failed: $e');
    }
  }

  Future<void> _deleteSticker(Map<String, dynamic> s) async {
    final ok = await _confirm('Delete sticker?', 'It will be removed from this pack.', 'Delete');
    if (ok != true) return;
    try {
      await FirebaseFirestore.instance.collection('sticker_packs').doc(widget.packId).update({
        'stickers': FieldValue.arrayRemove([s]),
      });
    } catch (e) {
      _snack('Failed: $e');
    }
  }

  Future<void> _deletePack() async {
    final ok = await _confirm('Delete pack?', 'All stickers in this pack will be removed.', 'Delete');
    if (ok != true) return;
    try {
      final fs = FirebaseFirestore.instance;
      await fs.collection('sticker_packs').doc(widget.packId).delete();
      await fs.collection('user_settings').doc(widget.uid).set({
        'sticker_pack_ids': FieldValue.arrayRemove([widget.packId]),
      }, SetOptions(merge: true));
      if (mounted) Navigator.pop(context, false);
    } catch (e) {
      _snack('Failed: $e');
    }
  }

  void _preview(String url) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(24),
        child: GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: CachedNetworkImage(imageUrl: url, fit: BoxFit.contain),
        ),
      ),
    );
  }

  void _send(String url) {
    widget.onSend(url, widget.packId);
    Navigator.pop(context, true);
  }

  Widget _tile(Map<String, dynamic> s, Color card) {
    final url = (s['url'] ?? '').toString();
    final animated = s['animated'] == true;
    final emoji = (s['emoji'] ?? '').toString();
    return GestureDetector(
      onTap: () => _send(url),
      onLongPress: _isMine ? () => _deleteSticker(s) : () => _preview(url),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(12))),
          Padding(
            padding: const EdgeInsets.all(6),
            child: CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.contain,
              placeholder: (_, __) => const SizedBox.shrink(),
              errorWidget: (_, __, ___) => const Icon(Icons.broken_image, color: Colors.grey),
            ),
          ),
          if (animated)
            Positioned(
              left: 4,
              top: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                child: const Text('VIDEO', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800)),
              ),
            ),
          if (emoji.isNotEmpty)
            Positioned(right: 4, bottom: 4, child: Text(emoji, style: const TextStyle(fontSize: 14))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0E1621) : const Color(0xFFF1F1F4);
    final card = isDark ? const Color(0xFF17212B) : Colors.white;
    final dim = Theme.of(context).colorScheme.onSurface.withOpacity(0.6);
    final list = _stickers;
    final title = (_pack?['title'] ?? 'Sticker pack').toString();
    final owner = (_pack?['owner_name'] ?? '').toString();
    final videos = list.where((s) => s['animated'] == true).length;

    Widget body;
    if (!_loaded) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_pack == null) {
      body = const Center(child: Text('This pack no longer exists'));
    } else if (list.isEmpty) {
      body = const Center(child: Text('No stickers in this pack yet'));
    } else {
      body = GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, crossAxisSpacing: 8, mainAxisSpacing: 8),
        itemCount: list.length,
        itemBuilder: (_, i) => _tile(list[i], card),
      );
    }

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: card,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            Text(
              '${list.length} sticker${list.length == 1 ? '' : 's'}${videos > 0 ? ' · $videos video' : ''}${owner.isNotEmpty ? ' · $owner' : ''}',
              style: TextStyle(fontSize: 12, color: dim),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Share pack link',
            icon: const Icon(Icons.share_outlined),
            onPressed: () {
              final link = 'https://luma-chat-web-telex5.vercel.app/sticker-pack/${widget.packId}';
              Share.share('Add my Luma sticker pack “$title”: $link', subject: title);
            },
          ),
          if (_isMine)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (v) {
                if (v == 'rename') _rename();
                if (v == 'delete') _deletePack();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Rename pack')),
                PopupMenuItem(value: 'delete', child: Text('Delete pack', style: TextStyle(color: Colors.red))),
              ],
            ),
        ],
      ),
      body: body,
      bottomNavigationBar: (_pack != null && !_isMine)
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _added ? Colors.red.withOpacity(0.12) : _kAccent,
                      foregroundColor: _added ? Colors.red : Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: _busy ? null : _toggleAdd,
                    child: Text(
                      _added ? 'Remove pack' : 'Add ${list.length} stickers',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
  }
}
