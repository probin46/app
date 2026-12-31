import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../services/status_service.dart';
import '../../utils/luma_toast.dart';
import 'status_shared.dart';

// ════════════════════════════════════════════════════════════════════════════
// HELPERS
// ════════════════════════════════════════════════════════════════════════════

List<StatusLayer> layersOf(Map<String, dynamic> item) {
  final raw = (item['overlays'] as List?) ?? const [];
  return [
    for (final m in raw)
      StatusLayer.fromJson(Map<String, dynamic>.from(m as Map)),
  ];
}

// ════════════════════════════════════════════════════════════════════════════
// STATUS VIEWER
// ════════════════════════════════════════════════════════════════════════════

class StatusViewer extends StatefulWidget {
  const StatusViewer({
    super.key,
    required this.groups,
    required this.initialIndex,
    required this.uid,
    required this.readReceipts,
    required this.onSeen,
    required this.onChanged,
  });

  final List<StatusGroup> groups;
  final int initialIndex;
  final String uid;
  final bool readReceipts;
  final void Function(String id) onSeen;
  final VoidCallback onChanged;

  @override
  State<StatusViewer> createState() => _StatusViewerState();
}

class _StatusViewerState extends State<StatusViewer>
    with SingleTickerProviderStateMixin {
  late final PageController _pager =
      PageController(initialPage: widget.initialIndex);
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );
  final FocusNode _replyFocus = FocusNode();
  final TextEditingController _reply = TextEditingController();
  final Set<String> _marked = {};
  final AudioPlayer _audio = AudioPlayer();
  VideoPlayerController? _video;
  bool _hasMusic = false;
  late int _gi = widget.initialIndex;
  int _si = 0;
  int _token = 0;
  bool _paused = false;

  StatusGroup get _group => widget.groups[_gi];
  Map<String, dynamic> get _item => _group.items[_si];

  @override
  void initState() {
    super.initState();
    _progress.addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });
    _replyFocus.addListener(() {
      if (_replyFocus.hasFocus) {
        _pause();
      } else {
        _resume();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _progress.dispose();
    _video?.dispose();
    _audio.dispose();
    _pager.dispose();
    _replyFocus.dispose();
    _reply.dispose();
    super.dispose();
  }

  // ── Playback ──────────────────────────────────────────────────────────────

  void _pause() {
    if (_paused) return;
    _paused = true;
    _progress.stop();
    _video?.pause();
    if (_hasMusic) _audio.pause();
    if (mounted) setState(() {});
  }

  void _resume() {
    if (!_paused || _replyFocus.hasFocus) return;
    _paused = false;
    _video?.play();
    if (_hasMusic) _audio.resume();
    if (!_progress.isCompleted) _progress.forward();
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final token = ++_token;
    final old = _video;
    _video = null;
    old?.dispose();

    _progress.stop();
    _progress.value = 0;
    _progress.duration = const Duration(seconds: 5);
    _paused = false;

    final item = _item;
    _markSeen(item);

    final music = item['music_url'];
    _hasMusic = music is String && music.isNotEmpty;
    await _audio.stop();
    if (_hasMusic) {
      unawaited(_audio.play(UrlSource(music as String)).catchError((_) {}));
    }

    if (item['type'] == 'video' && item['media_url'] is String) {
      _progress.duration = const Duration(seconds: 30);
      final c = VideoPlayerController.networkUrl(
          Uri.parse(item['media_url'] as String));
      _video = c;
      if (mounted) setState(() {});
      try {
        await c.initialize();
      } catch (_) {}
      if (!mounted || token != _token) return;
      if (c.value.duration > Duration.zero) {
        _progress.duration = c.value.duration;
      }
      await c.setVolume(_hasMusic ? 0 : 1);
      c.play();
    }

    if (!mounted || token != _token) return;
    setState(() {});
    _progress.forward(from: 0);
  }

  void _markSeen(Map<String, dynamic> item) {
    final id = item['id'] as String?;
    if (id == null || item['user_id'] == widget.uid || !_marked.add(id)) {
      return;
    }
    widget.onSeen(id);
    if (widget.readReceipts) {
      unawaited(StatusService.markAsViewed(id, widget.uid));
    }
  }

  void _next() {
    if (!mounted) return;
    if (_si < _group.items.length - 1) {
      setState(() => _si++);
      _load();
    } else if (_gi < widget.groups.length - 1) {
      _pager.nextPage(
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    } else {
      Navigator.pop(context);
    }
  }

  void _prev() {
    if (!mounted) return;
    if (_si > 0) {
      setState(() => _si--);
      _load();
    } else if (_gi > 0) {
      _pager.previousPage(
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    } else {
      _load();
    }
  }

  void _onPageChanged(int i) {
    setState(() {
      _gi = i;
      _si = 0;
    });
    _load();
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  bool _liked(Map<String, dynamic> item) =>
      ((item['likes'] as List?) ?? const []).contains(widget.uid);

  void _toggleLike() {
    final item = _item;
    final id = item['id'] as String;
    final likes = List<dynamic>.from((item['likes'] as List?) ?? const []);
    if (likes.contains(widget.uid)) {
      likes.remove(widget.uid);
    } else {
      likes.add(widget.uid);
    }
    setState(() => item['likes'] = likes);
    unawaited(StatusService.toggleLike(id, widget.uid));
  }

  Future<void> _sendReply() async {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    final id = _item['id'] as String;
    _reply.clear();
    _replyFocus.unfocus();
    final sent = await StatusService.replyToStatus(id, widget.uid, text);
    if (mounted) {
      if (sent) { LumaToast.success(context, 'Status reply sent to chat'); }
      else { LumaToast.error(context, 'Could not send status reply'); }
    }
  }

  Future<void> _showViewers() async {
    _pause();
    final views = await StatusService.getViews(_item['id'] as String);
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1F1F1F),
      shape: sheetShape,
      builder: (_) => ViewersSheet(views: views),
    );
    if (mounted) _resume();
  }

  Future<void> _delete() async {
    _pause();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete status?'),
        content: const Text('This removes it for everyone who can see it.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child:
                const Text('Delete', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true) {
      if (mounted) _resume();
      return;
    }
    await FirebaseFirestore.instance
        .collection('statuses')
        .doc(_item['id'] as String)
        .delete();
    widget.onChanged();
    if (mounted) Navigator.pop(context);
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final g = _group;
    final item = _item;
    final caption = (item['caption'] ?? '').toString();
    final isText = item['type'] == 'text';
    final showCaption = caption.isNotEmpty && !isText;
    final musicTitle = (item['music_title'] ?? '').toString();

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: PageView.builder(
              controller: _pager,
              itemCount: widget.groups.length,
              onPageChanged: _onPageChanged,
              itemBuilder: (_, gi) => gi == _gi
                  ? _itemView(item)
                  : const ColoredBox(color: Colors.black),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                _progressBars(),
                _header(g, item),
              ],
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (musicTitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text('♪ $musicTitle',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13)),
                    ),
                  if (showCaption)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          caption,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 16),
                        ),
                      ),
                    ),
                  _footer(g, item),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _itemView(Map<String, dynamic> item) {
    final Widget content;
    if (item['type'] == 'text') {
      content = _textBody(item);
    } else if (item['type'] == 'video') {
      content = _videoBody(item);
    } else {
      content = _imageBody(item);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => d.localPosition.dx < MediaQuery.of(context).size.width / 3
          ? _prev()
          : _next(),
      onLongPressStart: (_) => _pause(),
      onLongPressEnd: (_) => _resume(),
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 300) Navigator.pop(context);
      },
      child: SizedBox.expand(child: content),
    );
  }

  Widget _imageBody(Map<String, dynamic> item) {
    // Images are baked in the editor, so overlays are already in the file.
    return Image.network(
      item['media_url'] as String? ?? '',
      fit: BoxFit.contain,
      width: double.infinity,
      height: double.infinity,
      loadingBuilder: (c, child, p) => p == null
          ? child
          : const Center(
              child: CircularProgressIndicator(color: Colors.white)),
      errorBuilder: (_, __, ___) => const Center(
        child: Icon(Icons.broken_image, color: Colors.white30, size: 64),
      ),
    );
  }

  Widget _textBody(Map<String, dynamic> item) {
    final text = (item['caption'] ?? '').toString();
    return Container(
      padding: const EdgeInsets.all(28),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: bgFor(item),
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: textStyleFor(
            ((item['font_style'] ?? 0) as num).toInt(), sizeFor(text.length)),
      ),
    );
  }

  Widget _videoBody(Map<String, dynamic> item) {
    final vc = _video;
    if (vc == null || !vc.value.isInitialized) {
      return const Center(
          child: CircularProgressIndicator(color: Colors.white));
    }
    final layers = layersOf(item);
    return Center(
      child: AspectRatio(
        aspectRatio: vc.value.aspectRatio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            VideoPlayer(vc),
            for (final l in layers) LayerView(layer: l),
          ],
        ),
      ),
    );
  }

  Widget _progressBars() {
    final n = _group.items.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Row(
        children: [
          for (var i = 0; i < n; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: AnimatedBuilder(
                  animation: _progress,
                  builder: (_, __) =>
                      _bar(i < _si ? 1 : (i == _si ? _progress.value : 0)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _bar(double v) => ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: v,
          minHeight: 2.5,
          backgroundColor: Colors.white24,
          valueColor: const AlwaysStoppedAnimation(Colors.white),
        ),
      );

  Widget _header(StatusGroup g, Map<String, dynamic> item) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
      child: Row(
        children: [
          avatarOf(g.avatar, g.username, 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  g.isMine ? 'My status' : g.username,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 15),
                ),
                Text(
                  timeAgo(dt(item['created_at'])),
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
            ),
          ),
          if (g.isMine)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.white),
              onPressed: _delete,
            ),
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _footer(StatusGroup g, Map<String, dynamic> item) {
    final likes = ((item['likes'] as List?) ?? const []).length;
    if (g.isMine) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(
          children: [
            GestureDetector(
              onTap: _showViewers,
              child: Row(
                children: [
                  const Icon(Icons.remove_red_eye_outlined,
                      color: Colors.white, size: 20),
                  const SizedBox(width: 6),
                  Text('${item['view_count'] ?? 0}',
                      style: const TextStyle(color: Colors.white)),
                ],
              ),
            ),
            const SizedBox(width: 20),
            const Icon(Icons.favorite, color: Colors.white70, size: 18),
            const SizedBox(width: 6),
            Text('$likes', style: const TextStyle(color: Colors.white)),
          ],
        ),
      );
    }

    final liked = _liked(item);
    final isOfficial = (item['user_id'] ?? item['uid'] ?? '').toString() == StatusService.officialAccountId;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Row(
        children: [
          if (!isOfficial) Expanded(
            child: TextField(
              controller: _reply,
              focusNode: _replyFocus,
              style: const TextStyle(color: Colors.white),
              cursorColor: Colors.white,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendReply(),
              decoration: InputDecoration(
                hintText: 'Reply…',
                hintStyle: const TextStyle(color: Colors.white54),
                filled: true,
                fillColor: Colors.white12,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          IconButton(
            icon: Icon(liked ? Icons.favorite : Icons.favorite_border,
                color: liked ? Colors.redAccent : Colors.white),
            onPressed: _toggleLike,
          ),
        ],
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// VIEWERS SHEET
// ════════════════════════════════════════════════════════════════════════════

class ViewersSheet extends StatelessWidget {
  const ViewersSheet({super.key, required this.views});
  final List<dynamic> views;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            grabHandle(context),
            const SizedBox(height: 8),
            Text(
              'Viewed by ${views.length}',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: views.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No views yet',
                          style: TextStyle(color: Colors.white54)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: views.length,
                      itemBuilder: (_, i) {
                        final v = views[i] as Map;
                        final when = v['viewed_at'];
                        return ListTile(
                          leading: avatarOf(
                              v['avatar_url'] as String?,
                              (v['username'] ?? '?').toString(),
                              20),
                          title: Text(
                            (v['username'] ?? 'Unknown').toString(),
                            style: const TextStyle(color: Colors.white),
                          ),
                          subtitle: Text(
                            when is Timestamp ? timeAgo(when.toDate()) : '',
                            style: const TextStyle(color: Colors.white54),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
