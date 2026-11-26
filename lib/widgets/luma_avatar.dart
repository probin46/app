// lib/widgets/luma_avatar.dart
//
// One avatar widget for photos, GIFs AND video profile pictures (with a poster
// frame, so video avatars are never black). Optional story ring for users who
// posted a status. Images are cached on the phone, so they also show offline.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

bool lumaIsVideoUrl(String? url) {
  if (url == null) return false;
  final u = url.toLowerCase().split('?').first;
  return u.endsWith('.mp4') || u.endsWith('.mov') || u.endsWith('.webm') || u.endsWith('.m4v');
}

/// Cloudinary can turn a video URL into a still frame by swapping the extension.
String lumaVideoPoster(String url) {
  final q = url.indexOf('?');
  final base = q == -1 ? url : url.substring(0, q);
  return base.replaceFirst(RegExp(r'\.(mp4|mov|webm|m4v)$', caseSensitive: false), '.jpg');
}

class LumaAvatar extends StatelessWidget {
  final String? url;
  final double radius;
  final IconData fallbackIcon;
  final bool showRing;

  const LumaAvatar({
    super.key,
    required this.url,
    this.radius = 24,
    this.fallbackIcon = Icons.person,
    this.showRing = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final size = radius * 2;
    const ringExtra = 9.0; // ring + gap, kept INSIDE the outer size so lists don't shift
    final inner = showRing ? size - ringExtra : size;

    final placeholder = Container(
      width: inner,
      height: inner,
      decoration: BoxDecoration(shape: BoxShape.circle, color: primary.withOpacity(0.15)),
      child: Icon(fallbackIcon, color: primary, size: inner * 0.48),
    );

    Widget picture;
    if (url == null || url!.isEmpty) {
      picture = placeholder;
    } else if (lumaIsVideoUrl(url)) {
      picture = SizedBox(width: inner, height: inner, child: ClipOval(child: _VideoAvatar(url: url!, size: inner, fallback: placeholder)));
    } else {
      picture = ClipOval(
        child: CachedNetworkImage(
          imageUrl: url!,
          width: inner,
          height: inner,
          fit: BoxFit.cover,
          placeholder: (_, __) => placeholder,
          errorWidget: (_, __, ___) => placeholder,
        ),
      );
    }

    if (!showRing) return SizedBox(width: size, height: size, child: Center(child: picture));

    return SizedBox(
      width: size,
      height: size,
      child: Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [primary, Color.lerp(primary, const Color(0xFFB45CFF), 0.6)!],
          ),
        ),
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(shape: BoxShape.circle, color: theme.scaffoldBackgroundColor),
          child: picture,
        ),
      ),
    );
  }
}

class _VideoAvatar extends StatefulWidget {
  final String url;
  final double size;
  final Widget fallback;
  const _VideoAvatar({required this.url, required this.size, required this.fallback});

  @override
  State<_VideoAvatar> createState() => _VideoAvatarState();
}

class _VideoAvatarState extends State<_VideoAvatar> {
  // Playing many videos at once is heavy: only the first few animate, the rest stay on their poster frame.
  static int _active = 0;
  static const int _maxActive = 4;

  VideoPlayerController? _c;
  bool _counted = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    if (_active < _maxActive) {
      _counted = true;
      _active++;
      _init();
    }
  }

  Future<void> _init() async {
    try {
      final c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
      await c.initialize();
      if (!mounted) {
        c.dispose();
        return;
      }
      await c.setLooping(true);
      await c.setVolume(0);
      await c.play();
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() {
        _c = c;
        _ready = true;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _c?.dispose();
    if (_counted) _active--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Stack(
      fit: StackFit.expand,
      children: [
        CachedNetworkImage(
          imageUrl: lumaVideoPoster(widget.url),
          fit: BoxFit.cover,
          placeholder: (_, __) => widget.fallback,
          errorWidget: (_, __, ___) => widget.fallback,
        ),
        if (_ready && c != null && c.value.isInitialized)
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
          ),
      ],
    );
  }
}
