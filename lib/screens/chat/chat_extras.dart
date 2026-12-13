// ignore_for_file: deprecated_member_use
// Put this file next to chat_screen.dart (same folder).
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

const Color _acc = Color(0xFF3390EC);

// ═══════════════════════════════════════════════════════════════════════════
// TELEGRAM-STYLE TOAST
// ═══════════════════════════════════════════════════════════════════════════
class LumaToast {
  static OverlayEntry? _entry;
  static GlobalKey<_ToastViewState>? _key;
  static Timer? _timer;

  static void show(
    BuildContext context,
    String message, {
    IconData? icon,
    Color? iconColor,
    String? actionLabel,
    VoidCallback? onAction,
    bool loading = false,
    Duration duration = const Duration(seconds: 3),
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _removeNow();
    final key = GlobalKey<_ToastViewState>();
    _key = key;
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ToastView(
        key: key,
        message: message,
        icon: icon,
        iconColor: iconColor,
        actionLabel: actionLabel,
        onAction: onAction,
        loading: loading,
        onDismissed: () {
          if (identical(_entry, entry)) _removeNow();
        },
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    _timer = Timer(loading ? const Duration(seconds: 40) : duration, hide);
  }

  static void hide() {
    _timer?.cancel();
    final s = _key?.currentState;
    if (s != null) {
      s.dismiss();
    } else {
      _removeNow();
    }
  }

  static void _removeNow() {
    _timer?.cancel();
    try {
      _entry?.remove();
    } catch (_) {}
    _entry = null;
    _key = null;
  }
}

class _ToastView extends StatefulWidget {
  final String message;
  final IconData? icon;
  final Color? iconColor;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool loading;
  final VoidCallback onDismissed;
  const _ToastView({
    super.key,
    required this.message,
    this.icon,
    this.iconColor,
    this.actionLabel,
    this.onAction,
    required this.loading,
    required this.onDismissed,
  });

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
  }

  Future<void> dismiss() async {
    if (_closing) return;
    _closing = true;
    try {
      await _c.reverse();
    } catch (_) {}
    widget.onDismissed();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final curve = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn);
    return Positioned(
      left: 16,
      right: 16,
      bottom: mq.viewInsets.bottom + mq.padding.bottom + 84,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, 0.6), end: Offset.zero).animate(curve),
        child: FadeTransition(
          opacity: curve,
          child: Center(
            child: Material(
              color: const Color(0xEB1C1C1E),
              elevation: 6,
              borderRadius: BorderRadius.circular(16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.loading)
                        const Padding(
                          padding: EdgeInsets.only(right: 12),
                          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)),
                        )
                      else if (widget.icon != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Icon(widget.icon, size: 21, color: widget.iconColor ?? Colors.white),
                        ),
                      Flexible(
                        child: Text(widget.message, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.25)),
                      ),
                      if (widget.actionLabel != null)
                        GestureDetector(
                          onTap: () {
                            widget.onAction?.call();
                            dismiss();
                          },
                          child: Padding(
                            padding: const EdgeInsets.only(left: 16),
                            child: Text(widget.actionLabel!, style: const TextStyle(color: Color(0xFF6AB3F3), fontWeight: FontWeight.w700, fontSize: 14)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// MEDIA DRAFT + PREVIEW SCREEN (shown before sending photos / videos)
// ═══════════════════════════════════════════════════════════════════════════
class MediaDraft {
  String path;
  final bool isVideo;
  String caption;
  bool viewOnce;
  bool spoiler;
  int? width;
  int? height;
  int size;

  MediaDraft({
    required this.path,
    required this.isVideo,
    this.caption = '',
    this.viewOnce = false,
    this.spoiler = false,
    this.width,
    this.height,
    this.size = 0,
  });

  static Future<MediaDraft> fromFile(String path, {required bool isVideo}) async {
    final f = File(path);
    final size = await f.length();
    int? w;
    int? h;
    if (!isVideo) {
      try {
        final img = await decodeImageFromList(await f.readAsBytes());
        w = img.width;
        h = img.height;
        img.dispose();
      } catch (_) {}
    }
    return MediaDraft(path: path, isVideo: isVideo, width: w, height: h, size: size);
  }
}

class EditedImage {
  final String path;
  final int width;
  final int height;
  final int size;
  const EditedImage({required this.path, required this.width, required this.height, required this.size});
}

class MediaPreviewScreen extends StatefulWidget {
  final List<MediaDraft> drafts;
  final String recipient;
  const MediaPreviewScreen({super.key, required this.drafts, required this.recipient});

  @override
  State<MediaPreviewScreen> createState() => _MediaPreviewScreenState();
}

class _MediaPreviewScreenState extends State<MediaPreviewScreen> {
  late final List<MediaDraft> _d = List<MediaDraft>.from(widget.drafts);
  final _pc = PageController();
  final _cap = TextEditingController();
  int _i = 0;

  MediaDraft get _cur => _d[_i];

  @override
  void initState() {
    super.initState();
    _cap.text = _d.first.caption;
    for (final d in _d) {
      if (!d.isVideo && d.width == null) {
        MediaDraft.fromFile(d.path, isVideo: false).then((x) {
          d.width = x.width;
          d.height = x.height;
        });
      }
    }
  }

  @override
  void dispose() {
    _pc.dispose();
    _cap.dispose();
    super.dispose();
  }

  void _onPage(int i) {
    _cur.caption = _cap.text;
    setState(() {
      _i = i;
      _cap.text = _d[i].caption;
      _cap.selection = TextSelection.collapsed(offset: _cap.text.length);
    });
  }

  Future<void> _edit() async {
    final d = _cur;
    if (d.isVideo) return;
    d.caption = _cap.text;
    final r = await Navigator.push<EditedImage>(
      context,
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => PhotoEditorScreen(path: d.path)),
    );
    if (r == null || !mounted) return;
    setState(() {
      d.path = r.path;
      d.width = r.width;
      d.height = r.height;
      d.size = r.size;
    });
  }

  void _remove() {
    if (_d.length <= 1) return;
    setState(() {
      _d.removeAt(_i);
      _i = math.min(_i, _d.length - 1);
      _cap.text = _d[_i].caption;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pc.hasClients) _pc.jumpToPage(_i);
    });
  }

  void _send() {
    _cur.caption = _cap.text;
    for (final d in _d) {
      d.caption = d.caption.trim();
    }
    Navigator.pop(context, _d);
  }

  Widget _chip(IconData icon, String label, bool on, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: on ? _acc : Colors.white12,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }

  Widget _thumb(int i) {
    final d = _d[i];
    final sel = i == _i;
    return GestureDetector(
      onTap: () => _pc.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
      child: Container(
        width: 54,
        height: 54,
        margin: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: sel ? _acc : Colors.transparent, width: 2.5),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: d.isVideo
              ? Container(color: Colors.black54, child: const Icon(Icons.play_circle_fill, color: Colors.white, size: 24))
              : Image.file(File(d.path), fit: BoxFit.cover, cacheWidth: 160),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _cur;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(children: [
                IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
                Expanded(
                  child: Text(
                    _d.length > 1 ? '${_i + 1} of ${_d.length}' : (d.isVideo ? 'Video' : 'Photo'),
                    style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
                  ),
                ),
                if (!d.isVideo)
                  IconButton(tooltip: 'Edit', icon: const Icon(Icons.tune_rounded, color: Colors.white), onPressed: _edit),
                if (_d.length > 1) IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline, color: Colors.white), onPressed: _remove),
              ]),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pc,
                itemCount: _d.length,
                onPageChanged: _onPage,
                itemBuilder: (_, i) {
                  final x = _d[i];
                  if (x.isVideo) return _VideoPage(key: ValueKey('v_${x.path}'), draft: x);
                  return InteractiveViewer(
                    maxScale: 5,
                    child: Center(child: Image.file(File(x.path), key: ValueKey(x.path), fit: BoxFit.contain)),
                  );
                },
              ),
            ),
            if (_d.length > 1)
              SizedBox(
                height: 62,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  itemCount: _d.length,
                  itemBuilder: (_, i) => _thumb(i),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  if (!d.isVideo) _chip(Icons.tune_rounded, 'Edit', false, _edit),
                  _chip(Icons.filter_1, 'View once', d.viewOnce, () => setState(() => d.viewOnce = !d.viewOnce)),
                  _chip(Icons.blur_on, 'Spoiler', d.spoiler, () => setState(() => d.spoiler = !d.spoiler)),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(color: const Color(0xFF1F2C34), borderRadius: BorderRadius.circular(24)),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      controller: _cap,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(color: Colors.white, fontSize: 15.5),
                      decoration: const InputDecoration(
                        hintText: 'Add a caption…',
                        hintStyle: TextStyle(color: Colors.white38),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding: EdgeInsets.symmetric(vertical: 13),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: _send,
                  child: Stack(clipBehavior: Clip.none, children: [
                    Container(
                      width: 50,
                      height: 50,
                      decoration: const BoxDecoration(color: _acc, shape: BoxShape.circle),
                      child: const Icon(Icons.send, color: Colors.white, size: 22),
                    ),
                    if (_d.length > 1)
                      Positioned(
                        top: -4,
                        right: -4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                          child: Text('${_d.length}', style: const TextStyle(color: _acc, fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ),
                  ]),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('Sending to ${widget.recipient}', style: const TextStyle(color: Colors.white38, fontSize: 11.5)),
            ),
          ],
        ),
      ),
    );
  }
}

class _VideoPage extends StatefulWidget {
  final MediaDraft draft;
  const _VideoPage({super.key, required this.draft});

  @override
  State<_VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<_VideoPage> {
  late final VideoPlayerController _c = VideoPlayerController.file(File(widget.draft.path));
  bool _ready = false;
  bool _error = false;

  void _t() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _c.addListener(_t);
    _c.initialize().then((_) {
      if (!mounted) return;
      widget.draft.width = _c.value.size.width.round();
      widget.draft.height = _c.value.size.height.round();
      _c.setLooping(true);
      setState(() => _ready = true);
    }).catchError((_) {
      if (mounted) setState(() => _error = true);
    });
  }

  @override
  void dispose() {
    _c.removeListener(_t);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error) return const Center(child: Text('Could not load video', style: TextStyle(color: Colors.white70)));
    if (!_ready) return const Center(child: CircularProgressIndicator(color: Colors.white));
    final playing = _c.value.isPlaying;
    return GestureDetector(
      onTap: () => playing ? _c.pause() : _c.play(),
      child: Center(
        child: AspectRatio(
          aspectRatio: _c.value.aspectRatio == 0 ? 16 / 9 : _c.value.aspectRatio,
          child: Stack(alignment: Alignment.center, children: [
            VideoPlayer(_c),
            if (!playing)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                child: const Icon(Icons.play_arrow, color: Colors.white, size: 40),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: VideoProgressIndicator(_c, allowScrubbing: true, colors: const VideoProgressColors(playedColor: _acc)),
            ),
          ]),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// FULL SCREEN VIDEO (downloaded videos, view-once videos)
// ═══════════════════════════════════════════════════════════════════════════
class FullVideoScreen extends StatefulWidget {
  final String path;
  const FullVideoScreen({super.key, required this.path});

  @override
  State<FullVideoScreen> createState() => _FullVideoScreenState();
}

class _FullVideoScreenState extends State<FullVideoScreen> {
  late final VideoPlayerController _c = VideoPlayerController.file(File(widget.path));
  bool _ready = false;

  void _t() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _c.addListener(_t);
    _c.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      _c.play();
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _c.removeListener(_t);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        leading: IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
      ),
      body: !_ready
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : GestureDetector(
              onTap: () => _c.value.isPlaying ? _c.pause() : _c.play(),
              child: Center(
                child: AspectRatio(
                  aspectRatio: _c.value.aspectRatio == 0 ? 16 / 9 : _c.value.aspectRatio,
                  child: Stack(alignment: Alignment.center, children: [
                    VideoPlayer(_c),
                    if (!_c.value.isPlaying)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                        child: const Icon(Icons.play_arrow, color: Colors.white, size: 44),
                      ),
                    Positioned(left: 0, right: 0, bottom: 0, child: VideoProgressIndicator(_c, allowScrubbing: true, colors: const VideoProgressColors(playedColor: _acc))),
                  ]),
                ),
              ),
            ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// PHOTO EDITOR (crop / rotate / draw / text) - no extra packages needed
// ═══════════════════════════════════════════════════════════════════════════
enum _EdMode { none, crop, draw }

class _Stroke {
  final Color color;
  final double width;
  final List<Offset> pts = [];
  _Stroke(this.color, this.width);
}

class _TextItem {
  String text;
  Color color;
  Offset pos;
  _TextItem(this.text, this.color, this.pos);
}

const List<Color> _palette = [
  Colors.white,
  Colors.black,
  Color(0xFFFF3B30),
  Color(0xFFFF9500),
  Color(0xFFFFCC00),
  Color(0xFF34C759),
  Color(0xFF3390EC),
  Color(0xFFAF52DE),
  Color(0xFFFF2D92),
];

class PhotoEditorScreen extends StatefulWidget {
  final String path;
  const PhotoEditorScreen({super.key, required this.path});

  @override
  State<PhotoEditorScreen> createState() => _PhotoEditorScreenState();
}

class _PhotoEditorScreenState extends State<PhotoEditorScreen> {
  final GlobalKey _boundary = GlobalKey();
  final TransformationController _tc = TransformationController();
  _EdMode _mode = _EdMode.none;
  int _turns = 0;
  double? _ratio;
  double _imgW = 1;
  double _imgH = 1;
  bool _loaded = false;
  bool _saving = false;
  final List<_Stroke> _strokes = [];
  final List<_TextItem> _texts = [];
  final List<String> _ops = [];
  Color _color = const Color(0xFFFF3B30);
  double _width = 6;
  bool _enhance = false;
  static const List<double> _enhanceM = [1.2,0,0,0,-25.5, 0,1.2,0,0,-25.5, 0,0,1.2,0,-25.5, 0,0,0,1,0];
  static const List<double> _idM = [1,0,0,0,0, 0,1,0,0,0, 0,0,1,0,0, 0,0,0,1,0];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final img = await decodeImageFromList(await File(widget.path).readAsBytes());
      _imgW = img.width.toDouble();
      _imgH = img.height.toDouble();
      img.dispose();
    } catch (_) {}
    if (mounted) setState(() => _loaded = true);
  }

  Offset _norm(Offset p, Size s) => Offset((p.dx / s.width).clamp(0.0, 1.0), (p.dy / s.height).clamp(0.0, 1.0));

  void _undo() {
    if (_ops.isEmpty) return;
    final o = _ops.removeLast();
    setState(() {
      if (o == 's' && _strokes.isNotEmpty) _strokes.removeLast();
      if (o == 't' && _texts.isNotEmpty) _texts.removeLast();
    });
  }

  void _rotate() {
    setState(() {
      _turns = (_turns + 1) % 4;
      _tc.value = Matrix4.identity();
    });
  }

  void _setRatio(double? r) {
    setState(() {
      _ratio = r;
      _tc.value = Matrix4.identity();
    });
  }

  Future<void> _textDialog({_TextItem? existing}) async {
    final ctrl = TextEditingController(text: existing?.text ?? '');
    Color col = existing?.color ?? _color;
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: const Color(0xFF1F2C34),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              minLines: 1,
              maxLines: 4,
              style: TextStyle(color: col, fontSize: 22, fontWeight: FontWeight.bold),
              decoration: const InputDecoration(border: InputBorder.none, hintText: 'Type text', hintStyle: TextStyle(color: Colors.white38), filled: false),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in _palette)
                GestureDetector(
                  onTap: () => setD(() => col = c),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(color: col == c ? Colors.white : Colors.white24, width: col == c ? 3 : 1),
                    ),
                  ),
                ),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Done')),
          ],
        ),
      ),
    );
    if (res == null) return;
    setState(() {
      if (existing != null) {
        if (res.isEmpty) {
          _texts.remove(existing);
        } else {
          existing.text = res;
          existing.color = col;
        }
      } else if (res.isNotEmpty) {
        _texts.add(_TextItem(res, col, const Offset(0.18, 0.4)));
        _ops.add('t');
        _color = col;
      }
    });
  }

  bool get _edited => _strokes.isNotEmpty || _texts.isNotEmpty || _turns % 4 != 0 || _ratio != null || _enhance || !_tc.value.isIdentity();

  Future<void> _done() async {
    if (!_edited) {
      Navigator.pop(context);
      return;
    }
    setState(() => _saving = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final ro = _boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final baseW = _turns.isOdd ? _imgH : _imgW;
      final pr = (math.min(2048.0, baseW) / ro.size.width).clamp(1.0, 4.0).toDouble();
      final img = await ro.toImage(pixelRatio: pr);
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) throw Exception('encode failed');
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/edit_${DateTime.now().millisecondsSinceEpoch}.png');
      await f.writeAsBytes(bd.buffer.asUint8List(), flush: true);
      final res = EditedImage(path: f.path, width: img.width, height: img.height, size: await f.length());
      if (mounted) Navigator.pop(context, res);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        LumaToast.show(context, 'Could not save edits', icon: Icons.error_outline);
      }
    }
  }

  Widget _canvas() {
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(
        key: _boundary,
        child: ClipRect(
          child: LayoutBuilder(builder: (ctx, cons) {
            final size = Size(cons.maxWidth, cons.maxHeight);
            return Stack(fit: StackFit.expand, children: [
              Container(color: Colors.black),
              InteractiveViewer(
                transformationController: _tc,
                minScale: 1,
                maxScale: 6,
                panEnabled: _mode == _EdMode.crop,
                scaleEnabled: _mode == _EdMode.crop,
                child: ColorFiltered(
                  colorFilter: ColorFilter.matrix(_enhance ? _enhanceM : _idM),
                  child: RotatedBox(quarterTurns: _turns, child: Image.file(File(widget.path), fit: BoxFit.cover)),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: _mode != _EdMode.draw,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (d) {
                      final s = _Stroke(_color, _width)..pts.add(_norm(d.localPosition, size));
                      setState(() {
                        _strokes.add(s);
                        _ops.add('s');
                      });
                    },
                    onPanUpdate: (d) {
                      if (_strokes.isEmpty) return;
                      setState(() => _strokes.last.pts.add(_norm(d.localPosition, size)));
                    },
                    child: CustomPaint(painter: _StrokePainter(List<_Stroke>.from(_strokes)), size: Size.infinite),
                  ),
                ),
              ),
              for (final t in _texts)
                Positioned(
                  left: t.pos.dx * size.width,
                  top: t.pos.dy * size.height,
                  child: IgnorePointer(
                    ignoring: _mode == _EdMode.draw,
                    child: GestureDetector(
                      onPanUpdate: (d) => setState(() {
                        t.pos = Offset(
                          (t.pos.dx + d.delta.dx / size.width).clamp(0.0, 0.92).toDouble(),
                          (t.pos.dy + d.delta.dy / size.height).clamp(0.0, 0.95).toDouble(),
                        );
                      }),
                      onTap: () => _textDialog(existing: t),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: size.width * 0.8),
                        child: Text(
                          t.text,
                          style: TextStyle(
                            color: t.color,
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ]);
          }),
        ),
      ),
      if (_mode == _EdMode.crop) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _GridPainter()))),
    ]);
  }

  Future<void> _pickSticker() async {
    const stickers = ['😀','😂','😍','🥰','😎','🤩','😭','😡','👍','👎','👏','🙏','🔥','❤️','💯','✨','🎉','🎂','🌟','💀','🤡','👑','🚀','🌈','🍀','🌹','🐶','🐱','🦄','🍕','☕','⚽','🏆','💎','📸','🎵','💬','❓','❗','✅','❌'];
    final e = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      builder: (ctx) => SafeArea(
        child: GridView.count(
          crossAxisCount: 7,
          padding: const EdgeInsets.all(12),
          children: [
            for (final x in stickers)
              GestureDetector(
                onTap: () => Navigator.pop(ctx, x),
                child: Center(child: Text(x, style: const TextStyle(fontSize: 34))),
              ),
          ],
        ),
      ),
    );
    if (e == null || !mounted) return;
    setState(() {
      _texts.add(_TextItem(e, Colors.white, const Offset(0.35, 0.35)));
      _ops.add('t');
    });
  }

  Widget _tool(IconData icon, String label, bool on, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: on ? _acc : Colors.white, size: 26),
          const SizedBox(height: 3),
          Text(label, style: TextStyle(color: on ? _acc : Colors.white70, fontSize: 11, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }

  Widget _ratioChip(String label, double? r) {
    final on = _ratio == r;
    return GestureDetector(
      onTap: () => _setRatio(r),
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(color: on ? _acc : Colors.white12, borderRadius: BorderRadius.circular(18)),
        child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final base = _loaded ? (_turns.isOdd ? _imgH / _imgW : _imgW / _imgH) : 1.0;
    final canvasRatio = _ratio ?? base;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          Container(
            height: 56,
            color: const Color(0xFF1C1C1E),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
              const Spacer(),
              IconButton(
                tooltip: 'Undo',
                icon: Icon(Icons.undo, color: _ops.isEmpty ? Colors.white30 : Colors.white),
                onPressed: _ops.isEmpty ? null : _undo,
              ),
              _saving
                  ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: _acc)))
                  : IconButton(
                      tooltip: 'Done',
                      icon: const Icon(Icons.check, color: _acc, size: 28),
                      onPressed: _done,
                    ),
            ]),
          ),
          Expanded(
            child: Center(
              child: _loaded
                  ? AspectRatio(aspectRatio: canvasRatio, child: _canvas())
                  : const CircularProgressIndicator(color: Colors.white),
            ),
          ),
          if (_mode == _EdMode.crop)
            SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                children: [
                  _ratioChip('Original', null),
                  _ratioChip('1:1', 1),
                  _ratioChip('4:3', 4 / 3),
                  _ratioChip('3:4', 3 / 4),
                  _ratioChip('16:9', 16 / 9),
                  _ratioChip('9:16', 9 / 16),
                ],
              ),
            ),
          if (_mode == _EdMode.draw)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Column(children: [
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (final c in _palette)
                    GestureDetector(
                      onTap: () => setState(() => _color = c),
                      child: Container(
                        width: 28,
                        height: 28,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(color: _color == c ? Colors.white : Colors.white24, width: _color == c ? 3 : 1),
                        ),
                      ),
                    ),
                ]),
                Slider(
                  value: _width,
                  min: 2,
                  max: 24,
                  activeColor: _acc,
                  onChanged: (v) => setState(() => _width = v),
                ),
              ]),
            ),
          Container(
            color: const Color(0xFF1C1C1E),
            padding: const EdgeInsets.only(top: 6, bottom: 12),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              _tool(Icons.crop_rounded, 'Crop', _mode == _EdMode.crop, () => setState(() => _mode = _mode == _EdMode.crop ? _EdMode.none : _EdMode.crop)),
              _tool(Icons.brush_rounded, 'Draw', _mode == _EdMode.draw, () => setState(() => _mode = _mode == _EdMode.draw ? _EdMode.none : _EdMode.draw)),
              _tool(Icons.auto_fix_high, 'Enhance', _enhance, () => setState(() => _enhance = !_enhance)),
              _tool(Icons.text_fields_rounded, 'Text', false, () => _textDialog()),
              _tool(Icons.emoji_emotions_outlined, 'Stickers', false, _pickSticker),
              _tool(Icons.rotate_90_degrees_ccw_rounded, 'Rotate', false, _rotate),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _StrokePainter extends CustomPainter {
  final List<_Stroke> strokes;
  _StrokePainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      final paint = Paint()
        ..color = s.color
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (s.pts.length == 1) {
        canvas.drawCircle(Offset(s.pts.first.dx * size.width, s.pts.first.dy * size.height), s.width / 2, paint..style = PaintingStyle.fill);
        continue;
      }
      final path = Path();
      for (var i = 0; i < s.pts.length; i++) {
        final p = Offset(s.pts[i].dx * size.width, s.pts[i].dy * size.height);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePainter old) => true;
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(size.width * i / 3, 0), Offset(size.width * i / 3, size.height), p);
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), p);
    }
    canvas.drawRect(Offset.zero & size, p..style = PaintingStyle.stroke..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}


// ═══════════════════════════════════════════════════════════════════════════
// TELEGRAM-STYLE MEDIA VIEWER (dark bar, title + time, forward, ⋮ menu)
// ═══════════════════════════════════════════════════════════════════════════
enum _ViewerAction { edit, share, save, delete }

class MediaViewerScreen extends StatefulWidget {
  final List<String> paths;
  final int initialIndex;
  final String title;
  final String subtitle;
  final void Function(String path)? onEdit;
  final void Function(String path)? onShare;
  final void Function(String path)? onForward;
  final Future<void> Function(String path)? onSave;
  final void Function(String path)? onDelete;

  const MediaViewerScreen({
    super.key,
    required this.paths,
    this.initialIndex = 0,
    required this.title,
    required this.subtitle,
    this.onEdit,
    this.onShare,
    this.onForward,
    this.onSave,
    this.onDelete,
  });

  @override
  State<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<MediaViewerScreen> {
  late final PageController _pc = PageController(initialPage: widget.initialIndex);
  late int _i = widget.initialIndex;
  bool _chrome = true;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  void _onMenu(_ViewerAction a) {
    final path = widget.paths[_i];
    switch (a) {
      case _ViewerAction.edit:
        widget.onEdit?.call(path);
        break;
      case _ViewerAction.share:
        widget.onShare?.call(path);
        break;
      case _ViewerAction.save:
        widget.onSave?.call(path);
        LumaToast.show(context, 'Saved to gallery', icon: Icons.check_circle_outline);
        break;
      case _ViewerAction.delete:
        widget.onDelete?.call(path);
        if (widget.paths.length <= 1) Navigator.pop(context);
        break;
    }
  }

  Widget _menuItem(IconData icon, String label, {Color? color}) {
    return Row(children: [
      Icon(icon, size: 20, color: color ?? Colors.white),
      const SizedBox(width: 14),
      Text(label, style: TextStyle(color: color ?? Colors.white, fontSize: 15)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.paths.length;
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: _chrome
          ? AppBar(
              backgroundColor: const Color(0xB31C1C1E),
              elevation: 0,
              titleSpacing: 0,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(widget.title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                  Text(
                    count > 1 ? '${_i + 1} of $count · ${widget.subtitle}' : widget.subtitle,
                    style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                  ),
                ],
              ),
              actions: [
                if (widget.onForward != null)
                  IconButton(
                    tooltip: 'Forward',
                    icon: const Icon(Icons.redo_rounded, color: Colors.white),
                    onPressed: () => widget.onForward!.call(widget.paths[_i]),
                  ),
                PopupMenuButton<_ViewerAction>(
                  color: const Color(0xFF1C1C1E),
                  icon: const Icon(Icons.more_vert, color: Colors.white),
                  onSelected: _onMenu,
                  itemBuilder: (_) => [
                    if (widget.onEdit != null)
                      PopupMenuItem(value: _ViewerAction.edit, child: _menuItem(Icons.edit_outlined, 'Edit')),
                    if (widget.onShare != null)
                      PopupMenuItem(value: _ViewerAction.share, child: _menuItem(Icons.share_outlined, 'Share')),
                    if (widget.onSave != null)
                      PopupMenuItem(value: _ViewerAction.save, child: _menuItem(Icons.download_outlined, 'Save to Gallery')),
                    if (widget.onDelete != null) ...[
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: _ViewerAction.delete,
                        child: _menuItem(Icons.delete_outline, 'Delete', color: const Color(0xFFFF3B30)),
                      ),
                    ],
                  ],
                ),
              ],
            )
          : null,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _chrome = !_chrome),
        child: PageView.builder(
          controller: _pc,
          itemCount: count,
          onPageChanged: (i) => setState(() => _i = i),
          itemBuilder: (_, i) => InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: Center(child: Image.file(File(widget.paths[i]), fit: BoxFit.contain)),
          ),
        ),
      ),
    );
  }
}
