// ignore_for_file: deprecated_member_use
// sticker_kit.dart — put next to chat_screen.dart
// Sticker panel (trending + my pack + added packs), sticker sheet, create flow,
// and the photo/video sticker editor. Uses sticker_pack_viewer.dart for "View all".
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../services/cloudinary_service.dart';
import 'sticker_pack_viewer.dart';

const Color _kStkAccent = Color(0xFF3390EC);

/// Cloudinary video -> animated GIF sticker (512px, 15fps, trimmed).
String stickerGifUrl(String url, double start, double end) {
  const k = '/upload/';
  final dot = url.lastIndexOf('.');
  final base = (dot > url.lastIndexOf('/')) ? url.substring(0, dot) : url;
  final t = 'so_${start.toStringAsFixed(1)},eo_${end.toStringAsFixed(1)},w_512,h_512,c_fill,fps_15';
  final i = base.indexOf(k);
  if (i < 0) return '$base.gif';
  return '${base.substring(0, i + k.length)}$t/${base.substring(i + k.length)}.gif';
}

bool _isVideoPath(String p) {
  final l = p.toLowerCase();
  return l.endsWith('.mp4') || l.endsWith('.mov') || l.endsWith('.webm') || l.endsWith('.3gp') || l.endsWith('.mkv');
}

class StickerEdit {
  final File file;
  final bool isVideo;
  final double start;
  final double end;
  final String emoji;
  const StickerEdit({required this.file, required this.isVideo, this.start = 0, this.end = 0, this.emoji = ''});
}

// ═══════════════════════════════════════════════════════════════════════════
// PANEL (replaces the old GIPHY-only sticker tab)
// ═══════════════════════════════════════════════════════════════════════════
class StickerPanel extends StatefulWidget {
  final String uid;
  final String ownerName;
  final Widget trending; // GIPHY stickers panel
  final void Function(String url, String? packId) onSend;
  const StickerPanel({
    super.key,
    required this.uid,
    required this.ownerName,
    required this.trending,
    required this.onSend,
  });

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  int _tab = 0; // 0 = trending, 1.. = packs
  List<String> _ids = [];
  final Map<String, Map<String, dynamic>> _packs = {};
  final Map<String, StreamSubscription> _subs = {};
  StreamSubscription? _idsSub;

  String get _mine => 'my_${widget.uid}';
  List<String> get _packIds => [_mine, ..._ids.where((e) => e != _mine)];

  @override
  void initState() {
    super.initState();
    _onIds(const []);
    if (widget.uid.isEmpty) return;
    _idsSub = FirebaseFirestore.instance.collection('user_settings').doc(widget.uid).snapshots().listen((d) {
      final raw = d.data()?['sticker_pack_ids'];
      _onIds(raw is List ? raw.map((e) => e.toString()).toList() : <String>[]);
    }, onError: (_) {});
  }

  void _onIds(List<String> ids) {
    _ids = ids;
    final all = {_mine, ...ids};
    for (final id in all) {
      _subs.putIfAbsent(id, () {
        return FirebaseFirestore.instance.collection('sticker_packs').doc(id).snapshots().listen((d) {
          if (!mounted) return;
          setState(() {
            if (d.exists && d.data() != null) {
              _packs[id] = d.data()!;
            } else {
              _packs.remove(id);
            }
          });
        }, onError: (_) {});
      });
    }
    for (final id in _subs.keys.toList()) {
      if (!all.contains(id)) {
        _subs.remove(id)?.cancel();
        _packs.remove(id);
      }
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _idsSub?.cancel();
    for (final s in _subs.values) {
      s.cancel();
    }
    super.dispose();
  }

  List<Map<String, dynamic>> _stickersOf(String id) {
    final raw = _packs[id]?['stickers'];
    if (raw is! List) return [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> _create() => createSticker(context, uid: widget.uid, ownerName: widget.ownerName);

  void _openViewer(String id) {
    Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => StickerPackViewerScreen(packId: id, uid: widget.uid, onSend: widget.onSend)),
    );
  }

  Future<void> _deleteSticker(String id, Map<String, dynamic> s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete sticker?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    await FirebaseFirestore.instance.collection('sticker_packs').doc(id).update({'stickers': FieldValue.arrayRemove([s])});
  }

  Widget _tabBtn(Widget child, bool on, VoidCallback onTap, {VoidCallback? onLongPress}) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: 40,
        height: 40,
        margin: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(color: on ? Colors.grey.withOpacity(0.25) : Colors.transparent, borderRadius: BorderRadius.circular(10)),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }

  Widget _packThumb(String id, bool on, Color c) {
    final list = _stickersOf(id);
    if (list.isEmpty) {
      return Icon(id == _mine ? Icons.person_outline : Icons.emoji_emotions_outlined, color: on ? _kStkAccent : c);
    }
    return Padding(
      padding: const EdgeInsets.all(4),
      child: CachedNetworkImage(
        imageUrl: (list.first['url'] ?? '').toString(),
        fit: BoxFit.contain,
        errorWidget: (_, __, ___) => const SizedBox.shrink(),
      ),
    );
  }

  Widget _packBody(String id) {
    final list = _stickersOf(id);
    final mine = id == _mine;
    final on = Theme.of(context).colorScheme.onSurface;
    final title = (_packs[id]?['title'] ?? (mine ? 'My Stickers' : 'Sticker pack')).toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 2),
          child: Row(children: [
            Expanded(
              child: Text('$title · ${list.length}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on.withOpacity(0.6))),
            ),
            GestureDetector(
              onTap: () => _openViewer(id),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Text('View all', style: TextStyle(fontSize: 13, color: _kStkAccent, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, crossAxisSpacing: 6, mainAxisSpacing: 6),
            itemCount: list.length + (mine ? 1 : 0),
            itemBuilder: (_, i) {
              if (mine && i == 0) {
                return GestureDetector(
                  onTap: _create,
                  child: Container(
                    decoration: BoxDecoration(
                      color: _kStkAccent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _kStkAccent.withOpacity(0.5)),
                    ),
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_photo_alternate_outlined, color: _kStkAccent),
                        SizedBox(height: 4),
                        Text('Create', style: TextStyle(color: _kStkAccent, fontSize: 12, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                );
              }
              final s = list[i - (mine ? 1 : 0)];
              final url = (s['url'] ?? '').toString();
              return GestureDetector(
                onTap: () => widget.onSend(url, id), // tap = send
                onLongPress: mine ? () => _deleteSticker(id, s) : () => _openViewer(id),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CachedNetworkImage(
                      imageUrl: url,
                      fit: BoxFit.contain,
                      placeholder: (_, __) => Container(color: Colors.grey.withOpacity(0.12)),
                      errorWidget: (_, __, ___) => const Icon(Icons.broken_image, color: Colors.grey),
                    ),
                    if (s['animated'] == true)
                      Positioned(
                        left: 2,
                        top: 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(5)),
                          child: const Text('VIDEO', style: TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.w800)),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final on = Theme.of(context).colorScheme.onSurface;
    final ids = _packIds;
    final idx = (_tab - 1).clamp(0, math.max(0, ids.length - 1)).toInt();
    final body = _tab == 0 ? widget.trending : _packBody(ids[idx]);
    return Column(
      children: [
        SizedBox(
          height: 50,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
            children: [
              _tabBtn(Icon(Icons.local_fire_department_outlined, color: _tab == 0 ? _kStkAccent : on.withOpacity(0.6)), _tab == 0,
                  () => setState(() => _tab = 0)),
              for (var i = 0; i < ids.length; i++)
                _tabBtn(_packThumb(ids[i], _tab == i + 1, on.withOpacity(0.6)), _tab == i + 1, () => setState(() => _tab = i + 1),
                    onLongPress: () => _openViewer(ids[i])),
              _tabBtn(const Icon(Icons.add_circle_outline, color: _kStkAccent), false, _create),
            ],
          ),
        ),
        Expanded(child: body),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// STICKER SHEET (tap a sticker in the chat)
// ═══════════════════════════════════════════════════════════════════════════
Future<void> showStickerSheet(
  BuildContext context, {
  required String url,
  String? packId,
  required String uid,
  required void Function(String url, String? packId) onSend,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (_) => _StickerSheet(url: url, packId: packId, uid: uid, onSend: onSend),
  );
}

class _StickerSheet extends StatelessWidget {
  final String url;
  final String? packId;
  final String uid;
  final void Function(String url, String? packId) onSend;
  const _StickerSheet({required this.url, required this.packId, required this.uid, required this.onSend});

  Future<void> _toggle(bool added) async {
    final ref = FirebaseFirestore.instance.collection('user_settings').doc(uid);
    await ref.set({
      'sticker_pack_ids': added ? FieldValue.arrayRemove([packId]) : FieldValue.arrayUnion([packId]),
    }, SetOptions(merge: true));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF17212B) : Colors.white;
    final pid = packId;
    return Container(
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(22)),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(height: 4, width: 40, decoration: BoxDecoration(color: Colors.grey[400], borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 14),
            SizedBox(height: 170, child: CachedNetworkImage(imageUrl: url, fit: BoxFit.contain)),
            const SizedBox(height: 10),
            if (pid != null)
              StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance.collection('sticker_packs').doc(pid).snapshots(),
                builder: (_, ps) {
                  final data = ps.data?.data();
                  final title = (data?['title'] ?? 'Sticker pack').toString();
                  final count = (data?['stickers'] as List?)?.length ?? 0;
                  return Text('$title · $count stickers', style: const TextStyle(fontWeight: FontWeight.w700));
                },
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kStkAccent,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                ),
                onPressed: () {
                  onSend(url, pid);
                  Navigator.pop(context);
                },
                child: const Text('Send', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
            if (pid != null) ...[
              const SizedBox(height: 8),
              StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance.collection('user_settings').doc(uid).snapshots(),
                builder: (_, us) {
                  final raw = us.data?.data()?['sticker_pack_ids'];
                  final added = raw is List && raw.map((e) => e.toString()).contains(pid);
                  final mine = pid == 'my_$uid';
                  return Row(
                    children: [
                      if (!mine)
                        Expanded(
                          child: TextButton(
                            onPressed: () => _toggle(added),
                            child: Text(added ? 'Remove pack' : 'Add pack',
                                style: TextStyle(color: added ? Colors.red : _kStkAccent, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      Expanded(
                        child: TextButton(
                          onPressed: () async {
                            final sent = await Navigator.push<bool>(
                              context,
                              MaterialPageRoute(builder: (_) => StickerPackViewerScreen(packId: pid, uid: uid, onSend: onSend)),
                            );
                            if (sent == true && context.mounted) Navigator.pop(context);
                          },
                          child: const Text('View all', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// CREATE FLOW (pick photo/video -> editor -> upload -> My Stickers)
// ═══════════════════════════════════════════════════════════════════════════
Future<void> createSticker(BuildContext context, {required String uid, required String ownerName}) async {
  if (uid.isEmpty) return;
  final entity = await showModalBottomSheet<AssetEntity>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _StickerGalleryPicker(),
  );
  if (entity == null || !context.mounted) return;
  final file = await entity.file;
  if (file == null || !context.mounted) return;
  final res = await Navigator.push<StickerEdit>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => StickerEditorScreen(file: file, isVideo: entity.type == AssetType.video),
    ),
  );
  if (res == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Creating sticker…'), duration: Duration(seconds: 30)));
  try {
    String? url;
    if (res.isVideo) {
      final up = await CloudinaryService.uploadVideo(res.file, 'luma/stickers');
      if (up != null) url = stickerGifUrl(up, res.start, res.end);
    } else {
      url = await CloudinaryService.uploadImage(res.file, 'luma/stickers');
    }
    if (url == null) throw 'upload failed';
    final fs = FirebaseFirestore.instance;
    final nameController = TextEditingController(text: 'My Pack');
    final packName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Name your pack'),
        content: TextField(controller: nameController, autofocus: true, maxLength: 40,
          decoration: const InputDecoration(hintText: 'e.g. Viral Reactions')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, nameController.text.trim()),
            child: const Text('Create pack')),
        ],
      ),
    );
    final title = packName?.trim() ?? '';
    nameController.dispose();
    if (title.isEmpty) {
      messenger.hideCurrentSnackBar();
      return;
    }
    final packId = const Uuid().v4();
    await fs.collection('sticker_packs').doc(packId).set({
      'title': title,
      'owner_id': uid,
      'owner_name': ownerName,
      'created_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
      'stickers': [
        {'url': url, 'emoji': res.emoji, 'animated': res.isVideo},
      ],
    });
    await fs.collection('user_settings').doc(uid).set({
      'sticker_pack_ids': FieldValue.arrayUnion([packId]),
    }, SetOptions(merge: true));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Sticker added to $title')));
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Could not create sticker: $e')));
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// STICKER EDITOR (photo: square crop + emoji; video: pick up to 3s)
// ═══════════════════════════════════════════════════════════════════════════
class _EmojiMark {
  String e;
  Offset pos; // 0..1 inside the square
  double size;
  _EmojiMark(this.e, this.pos, this.size);
}

class StickerEditorScreen extends StatefulWidget {
  final File file;
  final bool isVideo;
  const StickerEditorScreen({super.key, required this.file, required this.isVideo});

  @override
  State<StickerEditorScreen> createState() => _StickerEditorScreenState();
}

class _StickerEditorScreenState extends State<StickerEditorScreen> {
  static const double _maxVideo = 3.0;
  static const List<String> _emojis = ['😀', '😂', '😍', '😎', '🥳', '😢', '😡', '👍', '❤️', '🔥'];

  final GlobalKey _boundary = GlobalKey();
  final TransformationController _tc = TransformationController();
  final List<_EmojiMark> _marks = [];
  String _emoji = '😀';
  VideoPlayerController? _vc;
  double _dur = 0;
  double _start = 0;
  double _end = _maxVideo;
  bool _ready = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.isVideo) {
      _initVideo();
    } else {
      _ready = true;
    }
  }

  Future<void> _initVideo() async {
    final c = VideoPlayerController.file(widget.file);
    try {
      await c.initialize();
      await c.setLooping(true);
    } catch (_) {
      c.dispose();
      if (mounted) setState(() => _ready = true);
      return;
    }
    if (!mounted) {
      c.dispose();
      return;
    }
    c.addListener(_loopTick);
    setState(() {
      _vc = c;
      _dur = c.value.duration.inMilliseconds / 1000.0;
      _end = math.min(_maxVideo, _dur);
      _ready = true;
    });
    c.play();
  }

  void _loopTick() {
    final c = _vc;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.position.inMilliseconds / 1000.0 >= _end) {
      c.seekTo(Duration(milliseconds: (_start * 1000).round()));
    }
  }

  @override
  void dispose() {
    _tc.dispose();
    _vc?.removeListener(_loopTick);
    _vc?.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (widget.isVideo) {
        if (!mounted) return;
        Navigator.pop(context, StickerEdit(file: widget.file, isVideo: true, start: _start, end: _end, emoji: _emoji));
        return;
      }
      final rb = _boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (rb == null || rb.size.width <= 0) throw 'nothing to save';
      final image = await rb.toImage(pixelRatio: 512 / rb.size.width);
      final bd = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) throw 'encode failed';
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/sticker_${DateTime.now().microsecondsSinceEpoch}.png');
      await f.writeAsBytes(bd.buffer.asUint8List());
      if (!mounted) return;
      Navigator.pop(context, StickerEdit(file: f, isVideo: false, emoji: _emoji));
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
      }
    }
  }

  Widget _photoStage() {
    return LayoutBuilder(builder: (ctx, c) {
      final s = math.min(c.maxWidth, c.maxHeight);
      return Center(
        child: SizedBox(
          width: s,
          height: s,
          child: RepaintBoundary(
            key: _boundary,
            child: ClipRect(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: InteractiveViewer(
                      transformationController: _tc,
                      minScale: 1,
                      maxScale: 5,
                      child: Image.file(widget.file, fit: BoxFit.cover),
                    ),
                  ),
                  for (final m in List<_EmojiMark>.from(_marks))
                    Positioned(
                      left: m.pos.dx * s - m.size / 2,
                      top: m.pos.dy * s - m.size / 2,
                      child: GestureDetector(
                        onPanUpdate: (d) => setState(() {
                          m.pos = Offset(
                            (m.pos.dx + d.delta.dx / s).clamp(0.0, 1.0).toDouble(),
                            (m.pos.dy + d.delta.dy / s).clamp(0.0, 1.0).toDouble(),
                          );
                        }),
                        onLongPress: () => setState(() => _marks.remove(m)),
                        child: Text(m.e, style: TextStyle(fontSize: m.size)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _videoStage() {
    final c = _vc;
    if (c == null) {
      return const Center(child: Text('Could not open this video', style: TextStyle(color: Colors.white70)));
    }
    return Center(
      child: AspectRatio(
        aspectRatio: c.value.aspectRatio == 0 ? 1 : c.value.aspectRatio,
        child: VideoPlayer(c),
      ),
    );
  }

  Widget _videoTrim() {
    final maxV = math.max(_dur, 0.5);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Pick up to 3 seconds · ${(_end - _start).toStringAsFixed(1)}s',
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
          RangeSlider(
            values: RangeValues(_start.clamp(0.0, maxV).toDouble(), _end.clamp(0.0, maxV).toDouble()),
            min: 0,
            max: maxV,
            activeColor: _kStkAccent,
            onChanged: (v) {
              var s = v.start;
              var e = v.end;
              if (e - s < 0.5) return;
              if (e - s > _maxVideo) {
                if (s != _start) {
                  e = s + _maxVideo;
                } else {
                  s = e - _maxVideo;
                }
              }
              setState(() {
                _start = s;
                _end = e;
              });
              _vc?.seekTo(Duration(milliseconds: (_start * 1000).round()));
            },
          ),
        ],
      ),
    );
  }

  Widget _emojiBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final e in _emojis)
                    GestureDetector(
                      onTap: () => setState(() => _emoji = e),
                      child: Container(
                        width: 40,
                        margin: const EdgeInsets.only(right: 6),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _emoji == e ? _kStkAccent.withOpacity(0.35) : const Color(0xFF2A2A2C),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(e, style: const TextStyle(fontSize: 20)),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (!widget.isVideo)
            IconButton(
              tooltip: 'Add emoji',
              icon: const Icon(Icons.add_circle, color: _kStkAccent),
              onPressed: () => setState(() => _marks.add(_EmojiMark(_emoji, const Offset(0.5, 0.5), 64))),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.isVideo ? 'Video sticker' : 'Photo sticker', style: const TextStyle(fontSize: 17)),
        actions: [
          _saving
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _kStkAccent)),
                )
              : IconButton(icon: const Icon(Icons.check, color: _kStkAccent, size: 28), onPressed: _ready ? _done : null),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: !_ready
                  ? const Center(child: CircularProgressIndicator(color: Colors.white))
                  : (widget.isVideo ? _videoStage() : _photoStage()),
            ),
            if (widget.isVideo) _videoTrim(),
            _emojiBar(),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                widget.isVideo
                    ? 'Saved as an animated sticker'
                    : 'Pinch to zoom · drag emoji · long-press an emoji to remove it',
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// STICKER GIF: plays a sticker animation N times, then holds the last frame
// ═══════════════════════════════════════════════════════════════════════════
final Map<String, Uint8List> _stickerBytesCache = {};

class StickerGif extends StatefulWidget {
  final String url;
  final double size;
  final int loops;
  const StickerGif({super.key, required this.url, this.size = 150, this.loops = 5});

  @override
  State<StickerGif> createState() => _StickerGifState();
}

class _StickerGifState extends State<StickerGif> {
  ui.Codec? _codec;
  ui.Image? _frame;
  Timer? _timer;
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      var bytes = _stickerBytesCache[widget.url];
      if (bytes == null) {
        final res = await http.get(Uri.parse(widget.url)).timeout(const Duration(seconds: 20));
        if (res.statusCode != 200) return;
        bytes = res.bodyBytes;
        _stickerBytesCache[widget.url] = bytes;
      }
      final codec = await ui.instantiateImageCodec(bytes);
      if (!mounted) {
        codec.dispose();
        return;
      }
      _codec = codec;
      _step();
    } catch (_) {}
  }

  Future<void> _step() async {
    final codec = _codec;
    if (codec == null || !mounted) return;
    final total = codec.frameCount * widget.loops;
    final fi = await codec.getNextFrame();
    if (!mounted) return;
    _shown++;
    setState(() => _frame = fi.image);
    if (_shown >= total) return; // hold the last frame
    _timer = Timer(
      fi.duration <= Duration.zero ? const Duration(milliseconds: 80) : fi.duration,
      _step,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _codec?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = _frame;
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: f == null
          ? CachedNetworkImage(imageUrl: widget.url, fit: BoxFit.contain)
          : RawImage(image: f, fit: BoxFit.contain),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// CUSTOM GALLERY PICKER for sticker creation (photos + videos)
// ═══════════════════════════════════════════════════════════════════════════
class _StickerGalleryPicker extends StatefulWidget {
  const _StickerGalleryPicker();

  @override
  State<_StickerGalleryPicker> createState() => _StickerGalleryPickerState();
}

class _StickerGalleryPickerState extends State<_StickerGalleryPicker> {
  final List<AssetEntity> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final ps = await PhotoManager.requestPermissionExtend();
      if (!ps.hasAccess) throw 'no access';
      final paths = await PhotoManager.getAssetPathList(type: RequestType.common, onlyAll: true);
      if (paths.isNotEmpty) {
        _items.addAll(await paths.first.getAssetListPaged(page: 0, size: 150));
      }
      if (mounted) setState(() => _loading = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Allow access to your photos and videos';
        });
      }
    }
  }

  Widget _thumb(AssetEntity e) {
    return GestureDetector(
      onTap: () => Navigator.pop(context, e),
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List?>(
            future: e.thumbnailDataWithSize(const ThumbnailSize(240, 240)),
            builder: (_, snap) {
              final d = snap.data;
              if (d == null) return Container(color: Colors.grey.withOpacity(0.25));
              return Image.memory(d, fit: BoxFit.cover, gaplessPlayback: true);
            },
          ),
          if (e.type == AssetType.video)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                child: Text(
                  '${(e.duration ~/ 60).toString().padLeft(2, '0')}:${(e.duration % 60).toString().padLeft(2, '0')}',
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF17212B) : Colors.white;
    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error!),
          TextButton(onPressed: () => PhotoManager.openSetting(), child: const Text('Open settings')),
        ]),
      );
    } else if (_items.isEmpty) {
      body = const Center(child: Text('No photos or videos'));
    } else {
      body = GridView.builder(
        padding: const EdgeInsets.all(2),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 2, mainAxisSpacing: 2),
        itemCount: _items.length,
        itemBuilder: (_, i) => _thumb(_items[i]),
      );
    }
    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: BoxDecoration(color: bg, borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: Column(
        children: [
          Container(
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            height: 4,
            width: 40,
            decoration: BoxDecoration(color: Colors.grey[400], borderRadius: BorderRadius.circular(2)),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('New sticker: choose a photo or video', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
