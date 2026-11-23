import 'dart:io';
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:video_player/video_player.dart';

import 'status_shared.dart';

// ════════════════════════════════════════════════════════════════════════════
// TOOL DEFINITIONS
// ════════════════════════════════════════════════════════════════════════════

enum EditTool { none, text, draw, crop, filter, adjust }

class ToolDef {
  ToolDef(this.label, this.icon, this.mode, this.onTap);
  final String label;
  final IconData icon;
  final EditTool? mode;
  final VoidCallback onTap;
}

// ════════════════════════════════════════════════════════════════════════════
// MEDIA EDITOR
// ════════════════════════════════════════════════════════════════════════════

class MediaEditorPage extends StatefulWidget {
  const MediaEditorPage({
    super.key,
    required this.file,
    required this.isVideo,
    required this.uid,
    required this.initialAudience,
  });

  final File file;
  final bool isVideo;
  final String uid;
  final Audience initialAudience;

  @override
  State<MediaEditorPage> createState() => _MediaEditorPageState();
}

class _MediaEditorPageState extends State<MediaEditorPage> {
  final _canvasKey = GlobalKey();
  final _captionCtrl = TextEditingController();
  final _layers = <StatusLayer>[];
  final _strokes = <Stroke>[];
  Stroke? _activeStroke;
  StatusLayer? _selected;
  EditTool _tool = EditTool.none;
  Color _ink = Colors.white;
  double _brush = 5;

  int _filter = 0;
  double _brightness = 0;
  double _contrast = 1;
  double _saturation = 1;
  double _blur = 0;
  bool _flip = false;
  int _turns = 0;

  Rect _crop = const Rect.fromLTWH(0, 0, 1, 1);
  double? _cropAspect;
  String _cropHandle = 'move';
  Size _board = const Size(1, 1);

  late Audience _audience = widget.initialAudience;
  VideoPlayerController? _vc;
  File? _music;
  String? _musicName;
  final AudioPlayer _preview = AudioPlayer();
  bool _previewing = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.isVideo) {
      _vc = VideoPlayerController.file(widget.file)
        ..initialize().then((_) {
          if (!mounted) return;
          _vc!.setLooping(true);
          _vc!.play();
          setState(() {});
        });
    }
  }

  @override
  void dispose() {
    _vc?.dispose();
    _captionCtrl.dispose();
    _preview.dispose();
    super.dispose();
  }

  // ── Tool state ────────────────────────────────────────────────────────────

  void _setTool(EditTool t) {
    setState(() {
      _tool = _tool == t ? EditTool.none : t;
      _selected = null;
    });
  }

  void _setAspect(double? a) {
    setState(() {
      _cropAspect = a;
      if (a == null) {
        _crop = const Rect.fromLTWH(0, 0, 1, 1);
        return;
      }
      // Largest centered rect with aspect a, in normalized space.
      var w = 1.0;
      var h = w * _board.width / (a * _board.height);
      if (h > 1) {
        h = 1;
        w = h * a * _board.height / _board.width;
      }
      _crop = Rect.fromLTWH((1 - w) / 2, (1 - h) / 2, w, h);
    });
  }

  void _addLayer(StatusLayer l) {
    setState(() {
      _layers.add(l);
      _selected = l;
    });
  }

  void _undo() {
    setState(() {
      if (_strokes.isNotEmpty) {
        _strokes.removeLast();
      } else if (_layers.isNotEmpty) {
        final removed = _layers.removeLast();
        if (_selected == removed) _selected = null;
      }
    });
  }

  // ── Pickers ───────────────────────────────────────────────────────────────

  Future<void> _addEmoji() async {
    final e = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: sheetBg(context),
      shape: sheetShape,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 300,
          child: Column(
            children: [
              grabHandle(ctx),
              Expanded(
                child: GridView.count(
                  crossAxisCount: 8,
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final e in kEmojis)
                      InkWell(
                        onTap: () => Navigator.pop(ctx, e),
                        child: Center(
                          child: Text(e, style: const TextStyle(fontSize: 26)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (e != null) {
      _addLayer(StatusLayer(kind: LayerKind.emoji, text: e));
    }
  }

  Future<void> _addSticker() async {
    final i = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: sheetBg(context),
      shape: sheetShape,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 260,
          child: Column(
            children: [
              grabHandle(ctx),
              Expanded(
                child: GridView.count(
                  crossAxisCount: 6,
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (var i = 0; i < kStickers.length; i++)
                      InkWell(
                        onTap: () => Navigator.pop(ctx, i),
                        child: Icon(kStickers[i], color: _ink, size: 36),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (i != null) {
      _addLayer(
          StatusLayer(kind: LayerKind.sticker, stickerIndex: i, color: _ink));
    }
  }

  Future<void> _addGif() async {
    final url = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg(context),
      shape: sheetShape,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: const GifSheet(),
      ),
    );
    if (url != null) {
      _addLayer(StatusLayer(kind: LayerKind.gif, url: url));
    }
  }

  Future<void> _pickMusic() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.audio);
    if (res == null || res.files.isEmpty) return;
    final path = res.files.first.path;
    if (path == null) return;
    await _preview.stop();
    setState(() {
      _music = File(path);
      _musicName = res.files.first.name;
      _previewing = false;
    });
  }

  Future<void> _togglePreview() async {
    final m = _music;
    if (m == null) return;
    try {
      if (_previewing) {
        await _preview.pause();
      } else {
        await _preview.play(DeviceFileSource(m.path));
      }
      setState(() => _previewing = !_previewing);
    } catch (_) {}
  }

  Future<void> _removeMusic() async {
    await _preview.stop();
    setState(() {
      _music = null;
      _musicName = null;
      _previewing = false;
    });
  }

  // ── Text ──────────────────────────────────────────────────────────────────

  Future<String?> _askText({String initial = ''}) async {
    final c = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'Type something'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    c.dispose();
    return result;
  }

  Future<void> _editText(StatusLayer l) async {
    final v = await _askText(initial: l.text);
    if (v == null || v.trim().isEmpty || !mounted) return;
    setState(() => l.text = v.trim());
  }

  // ── Board gestures ────────────────────────────────────────────────────────

  Future<void> _onBoardTap(TapUpDetails d) async {
    if (_tool == EditTool.text) {
      final t = await _askText();
      if (t == null || t.trim().isEmpty || !mounted) return;
      _addLayer(StatusLayer(
        kind: LayerKind.text,
        text: t.trim(),
        color: _ink,
        x: clampD(d.localPosition.dx / _board.width, 0, 1),
        y: clampD(d.localPosition.dy / _board.height, 0, 1),
      ));
    } else if (_tool == EditTool.none) {
      setState(() => _selected = null);
    }
  }

  void _onLayerTap(StatusLayer l) {
    if (_tool == EditTool.text && l.kind == LayerKind.text) {
      _editText(l);
      return;
    }
    setState(() => _selected = l);
  }

  void _onPanStart(DragStartDetails d) {
    if (_tool != EditTool.draw || widget.isVideo) return;
    setState(() {
      _activeStroke = Stroke(_ink, _brush)..points.add(d.localPosition);
      _strokes.add(_activeStroke!);
    });
  }

  void _onPanUpdate(DragUpdateDetails d) {
    final s = _activeStroke;
    if (s == null) return;
    setState(() => s.points.add(d.localPosition));
  }

  void _onPanEnd(DragEndDetails _) {
    _activeStroke = null;
  }

  // ── Crop ──────────────────────────────────────────────────────────────────

  String _cropHit(Offset p) {
    final r = Rect.fromLTRB(
      _crop.left * _board.width,
      _crop.top * _board.height,
      _crop.right * _board.width,
      _crop.bottom * _board.height,
    );
    bool near(Offset o) => (p - o).distance < 36;
    if (near(r.topLeft)) return 'tl';
    if (near(r.topRight)) return 'tr';
    if (near(r.bottomLeft)) return 'bl';
    if (near(r.bottomRight)) return 'br';
    return 'move';
  }

  void _onCropPan(DragUpdateDetails d) {
    final dx = d.delta.dx / _board.width;
    final dy = d.delta.dy / _board.height;
    var l = _crop.left, t = _crop.top, r = _crop.right, b = _crop.bottom;
    const minSize = 0.08;

    switch (_cropHandle) {
      case 'move':
        final w = r - l;
        final h = b - t;
        l = clampD(l + dx, 0, 1 - w);
        t = clampD(t + dy, 0, 1 - h);
        r = l + w;
        b = t + h;
        break;
      case 'tl':
        l = clampD(l + dx, 0, r - minSize);
        t = clampD(t + dy, 0, b - minSize);
        break;
      case 'tr':
        r = clampD(r + dx, l + minSize, 1);
        t = clampD(t + dy, 0, b - minSize);
        break;
      case 'bl':
        l = clampD(l + dx, 0, r - minSize);
        b = clampD(b + dy, t + minSize, 1);
        break;
      case 'br':
        r = clampD(r + dx, l + minSize, 1);
        b = clampD(b + dy, t + minSize, 1);
        break;
    }

    if (_cropAspect != null && _cropHandle != 'move') {
      final hN = ((r - l) * _board.width / _cropAspect!) / _board.height;
      if (_cropHandle.startsWith('t')) {
        t = clampD(b - hN, 0, b - minSize);
      } else {
        b = clampD(t + hN, t + minSize, 1);
      }
    }
    setState(() => _crop = Rect.fromLTRB(l, t, r, b));
  }

  Widget _cropOverlay() => Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _cropHandle = _cropHit(d.localPosition),
          onPanUpdate: _onCropPan,
          child: CustomPaint(painter: CropPainter(_crop)),
        ),
      );

  // ── Photo pipeline ────────────────────────────────────────────────────────

  List<double> get _satMatrix {
    final s = _saturation;
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    return [
      lr + (1 - lr) * s, lg - lg * s, lb - lb * s, 0, 0,
      lr - lr * s, lg + (1 - lg) * s, lb - lb * s, 0, 0,
      lr - lr * s, lg - lg * s, lb + (1 - lb) * s, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }

  List<double> get _contrastMatrix {
    final c = _contrast;
    final off = 128 * (1 - c) + _brightness;
    return [
      c, 0, 0, 0, off,
      0, c, 0, 0, off,
      0, 0, c, 0, off,
      0, 0, 0, 1, 0,
    ];
  }

  Widget _photo() {
    if (widget.isVideo) return VideoPlayer(_vc!);
    Widget p = Image.file(
      widget.file,
      fit: BoxFit.contain,
      width: double.infinity,
      height: double.infinity,
    );
    if (_blur > 0) {
      p = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: _blur, sigmaY: _blur),
        child: p,
      );
    }
    p = ColorFiltered(
        colorFilter: ColorFilter.matrix(_contrastMatrix), child: p);
    p = ColorFiltered(colorFilter: ColorFilter.matrix(_satMatrix), child: p);
    final fm = kFilters[_filter].$2;
    if (fm != null) {
      p = ColorFiltered(colorFilter: ColorFilter.matrix(fm), child: p);
    }
    if (_flip) {
      p = Transform(
        alignment: Alignment.center,
        transform: Matrix4.diagonal3Values(-1, 1, 1),
        child: p,
      );
    }
    return p;
  }

  // ── Board ─────────────────────────────────────────────────────────────────

  Widget _boardFor(Widget media) => LayoutBuilder(builder: (ctx, c) {
        _board = c.biggest;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: _onBoardTap,
          onPanStart: _onPanStart,
          onPanUpdate: _onPanUpdate,
          onPanEnd: _onPanEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              media,
              if (!widget.isVideo)
                CustomPaint(painter: StrokePainter(_strokes)),
              for (final l in _layers)
                LayerView(
                  layer: l,
                  box: _board,
                  selected: identical(l, _selected),
                  onChanged: () => setState(() {}),
                  onTap: () => _onLayerTap(l),
                  onDelete: () => setState(() {
                    _layers.remove(l);
                    if (_selected == l) _selected = null;
                  }),
                ),
              if (_tool == EditTool.crop && !widget.isVideo) _cropOverlay(),
            ],
          ),
        );
      });

  Widget _stage() {
    if (widget.isVideo) {
      final vc = _vc;
      if (vc == null || !vc.value.isInitialized) {
        return const Center(
            child: CircularProgressIndicator(color: Colors.white));
      }
      return Center(
        child: AspectRatio(
          aspectRatio: vc.value.aspectRatio,
          child: _boardFor(_photo()),
        ),
      );
    }
    return RepaintBoundary(
      key: _canvasKey,
      child: ColoredBox(
        color: Colors.black,
        child: RotatedBox(quarterTurns: _turns, child: _boardFor(_photo())),
      ),
    );
  }

  // ── Panels ────────────────────────────────────────────────────────────────

  Widget _panel() {
    if (_selected != null &&
        (_tool == EditTool.none || _tool == EditTool.text)) {
      return _selectedBar();
    }
    switch (_tool) {
      case EditTool.draw:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          _colorRow(_ink, (c) => setState(() => _ink = c)),
          Row(children: [
            const SizedBox(
                width: 76,
                child: Text('Size',
                    style: TextStyle(color: Colors.white70, fontSize: 12))),
            Expanded(
              child: Slider(
                value: _brush,
                min: 2,
                max: 16,
                onChanged: (v) => setState(() => _brush = v),
              ),
            ),
          ]),
        ]);
      case EditTool.filter:
        return SizedBox(
          height: 44,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            itemCount: kFilters.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ChoiceChip(
                label: Text(kFilters[i].$1),
                selected: _filter == i,
                onSelected: (_) => setState(() => _filter = i),
              ),
            ),
          ),
        );
      case EditTool.adjust:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          _slider('Bright', _brightness, -80, 80,
              (v) => setState(() => _brightness = v)),
          _slider('Contrast', _contrast, 0.5, 1.5,
              (v) => setState(() => _contrast = v)),
          _slider('Saturate', _saturation, 0, 2,
              (v) => setState(() => _saturation = v)),
          _slider('Blur', _blur, 0, 6, (v) => setState(() => _blur = v)),
        ]);
      case EditTool.crop:
        const aspects = <(String, double?)>[
          ('Free', null),
          ('1:1', 1.0),
          ('4:5', 0.8),
          ('16:9', 1.7778),
          ('9:16', 0.5625),
        ];
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(children: [
            for (final a in aspects)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(a.$1),
                  selected: _cropAspect == a.$2,
                  onSelected: (_) => _setAspect(a.$2),
                ),
              ),
            TextButton(
              onPressed: () => setState(() => _tool = EditTool.none),
              child: const Text('Done'),
            ),
          ]),
        );
      case EditTool.text:
        return const Padding(
          padding: EdgeInsets.all(6),
          child: Text('Tap the picture to add text. Tap a text to edit it.',
              style: TextStyle(color: Colors.white54, fontSize: 12)),
        );
      case EditTool.none:
        return const SizedBox.shrink();
    }
  }

  Widget _slider(String label, double v, double lo, double hi,
          ValueChanged<double> onChanged) =>
      Row(children: [
        SizedBox(
          width: 76,
          child: Text(label,
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ),
        Expanded(
          child: Slider(value: v, min: lo, max: hi, onChanged: onChanged),
        ),
      ]);

  Widget _colorRow(Color current, ValueChanged<Color> onPick) => SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (final c in kInks)
              GestureDetector(
                onTap: () => onPick(c),
                child: Container(
                  width: 28,
                  height: 28,
                  margin:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: current == c ? Colors.white : Colors.white24,
                      width: 2,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _selectedBar() {
    final l = _selected!;
    final canColor = l.kind == LayerKind.text || l.kind == LayerKind.sticker;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canColor) _colorRow(l.color, (c) => setState(() => l.color = c)),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            if (l.kind == LayerKind.text)
              IconButton(
                tooltip: 'Background',
                icon: Icon(
                  l.bg ? Icons.format_color_fill : Icons.format_color_reset,
                  color: Colors.white,
                ),
                onPressed: () => setState(() => l.bg = !l.bg),
              ),
            if (l.kind == LayerKind.text)
              IconButton(
                tooltip: 'Edit text',
                icon: const Icon(Icons.edit, color: Colors.white),
                onPressed: () => _editText(l),
              ),
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              onPressed: () => setState(() {
                _layers.remove(l);
                _selected = null;
              }),
            ),
          ],
        ),
      ],
    );
  }

  // ── Tool bar ──────────────────────────────────────────────────────────────

  Widget _toolBar() {
    final tools = <ToolDef>[
      if (!widget.isVideo)
        ToolDef(
            'Crop', Icons.crop, EditTool.crop, () => _setTool(EditTool.crop)),
      ToolDef('Text', Icons.text_fields, EditTool.text,
          () => _setTool(EditTool.text)),
      ToolDef('Emoji', Icons.emoji_emotions_outlined, null, _addEmoji),
      ToolDef('Sticker', Icons.star_outline, null, _addSticker),
      ToolDef('GIF', Icons.animation, null, _addGif),
      if (!widget.isVideo)
        ToolDef(
            'Draw', Icons.brush, EditTool.draw, () => _setTool(EditTool.draw)),
      if (!widget.isVideo)
        ToolDef('Filter', Icons.auto_awesome, EditTool.filter,
            () => _setTool(EditTool.filter)),
      if (!widget.isVideo)
        ToolDef('Adjust', Icons.tune, EditTool.adjust,
            () => _setTool(EditTool.adjust)),
      if (!widget.isVideo)
        ToolDef('Flip', Icons.flip, null, () => setState(() => _flip = !_flip)),
      if (!widget.isVideo)
        ToolDef('Rotate', Icons.rotate_right, null,
            () => setState(() => _turns = (_turns + 1) % 4)),
      ToolDef('Music', Icons.music_note, null, _pickMusic),
    ];
    return SizedBox(
      height: 64,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [for (final t in tools) _toolChip(t)],
      ),
    );
  }

  Widget _toolChip(ToolDef t) {
    final active = t.mode != null && _tool == t.mode;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: t.onTap,
      child: SizedBox(
        width: 62,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(t.icon, color: active ? kAccent : Colors.white, size: 24),
            const SizedBox(height: 4),
            Text(
              t.label,
              style: TextStyle(
                color: active ? kAccent : Colors.white70,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _musicRow() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
        child: Row(
          children: [
            const Icon(Icons.music_note, color: Colors.white70, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _musicName ?? '',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
            IconButton(
              icon: Icon(_previewing ? Icons.pause : Icons.play_arrow,
                  color: Colors.white),
              onPressed: _togglePreview,
            ),
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white54),
              onPressed: _removeMusic,
            ),
          ],
        ),
      );

  // ── Export ────────────────────────────────────────────────────────────────

  Future<File> _bake() async {
    setState(() {
      _tool = EditTool.none;
      _selected = null;
    });
    await WidgetsBinding.instance.endOfFrame;

    final boundary = _canvasKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 2.5);
    ui.Image out = img;

    final full = _crop.left == 0 &&
        _crop.top == 0 &&
        _crop.right == 1 &&
        _crop.bottom == 1;
    if (!full) {
      final src = Rect.fromLTWH(
        _crop.left * img.width,
        _crop.top * img.height,
        _crop.width * img.width,
        _crop.height * img.height,
      );
      final rec = ui.PictureRecorder();
      Canvas(rec).drawImageRect(
          img, src, Rect.fromLTWH(0, 0, src.width, src.height), Paint());
      out = await rec
          .endRecording()
          .toImage(src.width.round(), src.height.round());
    }

    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    final dir = await Directory.systemTemp.createTemp('status_');
    return File('${dir.path}/edit_${DateTime.now().millisecondsSinceEpoch}.png')
        .writeAsBytes(data!.buffer.asUint8List());
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final List<Map<String, dynamic>> overlays = widget.isVideo
          ? _layers.map((l) => l.toJson()).toList()
          : <Map<String, dynamic>>[];
      final file = widget.isVideo ? widget.file : await _bake();
      if (!mounted) return;
      Navigator.pop(
        context,
        Draft(
          type: widget.isVideo ? 'video' : 'image',
          file: file,
          caption: _captionCtrl.text.trim(),
          audience: _audience,
          overlays: overlays,
          music: _music,
          musicTitle: _musicName,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Couldn't prepare this media: $e")));
      }
    }
  }

  Future<void> _pickAudience() async {
    final a = await chooseAudience(context, widget.uid, _audience);
    if (a != null && mounted) setState(() => _audience = a);
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.undo, color: Colors.white),
                      onPressed: _undo,
                    ),
                  ],
                ),
                Expanded(child: _stage()),
                _panel(),
                _toolBar(),
                if (_music != null) _musicRow(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _captionCtrl,
                          maxLength: 200,
                          style: const TextStyle(color: Colors.white),
                          cursorColor: Colors.white,
                          decoration: InputDecoration(
                            hintText: 'Add a caption…',
                            hintStyle: const TextStyle(color: Colors.white54),
                            counterText: '',
                            filled: true,
                            fillColor: Colors.white12,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: _audience.mode.label,
                        icon: Icon(_audience.mode.icon, color: Colors.white),
                        onPressed: _pickAudience,
                      ),
                      CircleAvatar(
                        backgroundColor: kAccent,
                        child: IconButton(
                          icon: const Icon(Icons.send,
                              color: Colors.white, size: 20),
                          onPressed: _send,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_busy)
            const Positioned.fill(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// TEXT COMPOSER
// ════════════════════════════════════════════════════════════════════════════

class TextComposerPage extends StatefulWidget {
  const TextComposerPage({
    super.key,
    required this.uid,
    required this.initialAudience,
  });

  final String uid;
  final Audience initialAudience;

  @override
  State<TextComposerPage> createState() => _TextComposerPageState();
}

class _TextComposerPageState extends State<TextComposerPage> {
  final _ctrl = TextEditingController();
  int _bg = 0;
  int _font = 0;
  late Audience _audience = widget.initialAudience;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pickAudience() async {
    final a = await chooseAudience(context, widget.uid, _audience);
    if (a != null && mounted) setState(() => _audience = a);
  }

  void _send() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Write something first')));
      return;
    }
    Navigator.pop(
      context,
      Draft(
        type: 'text',
        caption: text,
        bgColors: kTextBgs[_bg].map((c) => c.value).toList(),
        fontStyle: _font,
        audience: _audience,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = _ctrl.text;
    return Scaffold(
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: kTextBgs[_bg],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () =>
                        setState(() => _font = (_font + 1) % kFontNames.length),
                    child: Text('Aa', style: textStyleFor(_font, 22)),
                  ),
                  IconButton(
                    tooltip: _audience.mode.label,
                    icon: Icon(_audience.mode.icon, color: Colors.white),
                    onPressed: _pickAudience,
                  ),
                ],
              ),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: TextField(
                      controller: _ctrl,
                      autofocus: true,
                      maxLines: null,
                      maxLength: 280,
                      textAlign: TextAlign.center,
                      cursorColor: Colors.white,
                      style: textStyleFor(_font, sizeFor(text.length)),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        counterText: '',
                        hintText: 'Type a status',
                        hintStyle: TextStyle(color: Colors.white60),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: 46,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: kTextBgs.length,
                  itemBuilder: (_, i) => GestureDetector(
                    onTap: () => setState(() => _bg = i),
                    child: Container(
                      width: 34,
                      height: 34,
                      margin:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(colors: kTextBgs[i]),
                        border: Border.all(
                          color: _bg == i ? Colors.white : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Text(kFontNames[_font],
                        style: const TextStyle(color: Colors.white70)),
                    const Spacer(),
                    FloatingActionButton(
                      heroTag: 'text_send',
                      backgroundColor: Colors.white,
                      onPressed: _send,
                      child: const Icon(Icons.send, color: Colors.black87),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
