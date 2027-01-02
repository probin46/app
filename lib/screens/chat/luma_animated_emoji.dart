import 'dart:math' as math;
import 'package:flutter/material.dart';

String lumaEmojiId(String source) =>
    'e' + source.runes.fold<int>(17, (v, r) => (v * 31 + r) & 0x7fffffff).toRadixString(36);
String lumaEmojiToken(String source) => '[[lumaemoji:luma:${lumaEmojiId(source)}]]';

/// Original animated Luma reaction artwork. It is drawn locally, so it works
/// offline and renders identically in the picker, composer and message bubble.
class LumaAnimatedEmoji extends StatefulWidget {
  final String id;
  final double size;
  const LumaAnimatedEmoji({super.key, required this.id, this.size = 34});
  @override State<LumaAnimatedEmoji> createState() => _LumaAnimatedEmojiState();
}
class _LumaAnimatedEmojiState extends State<LumaAnimatedEmoji> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500))..repeat();
  @override void dispose() { _controller.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (_, __) => CustomPaint(
      size: Size.square(widget.size),
      painter: _LumaEmojiPainter(widget.id, _controller.value),
    ),
  );
}

class _LumaEmojiPainter extends CustomPainter {
  final String id; final double t;
  _LumaEmojiPainter(this.id, this.t);
  @override void paint(Canvas canvas, Size size) {
    final n = int.tryParse(id.replaceFirst('e', ''), radix: 36) ?? id.hashCode.abs();
    final kind = n % 8;
    final s = size.width / 64;
    canvas.save(); canvas.scale(s);
    final pulse = 1 + .045 * math.sin(t * math.pi * 2);
    canvas.translate(32, 32); canvas.scale(pulse); canvas.translate(-32, -32);
    final colors = <List<Color>>[
      [const Color(0xFFFFC857), const Color(0xFFFF7B54)],
      [const Color(0xFF8B7CFF), const Color(0xFF5436C8)],
      [const Color(0xFFFF79A8), const Color(0xFFCA3979)],
      [const Color(0xFF69D7D0), const Color(0xFF258D9B)],
      [const Color(0xFF9BE15D), const Color(0xFF36A66A)],
      [const Color(0xFF70A7FF), const Color(0xFF3859C8)],
      [const Color(0xFFFFA45B), const Color(0xFFDB4B42)],
      [const Color(0xFFE3A7FF), const Color(0xFF8750C9)],
    ][kind];
    final paint = Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors).createShader(const Rect.fromLTWH(4,4,56,56));
    canvas.drawCircle(const Offset(32,32), 27, paint);
    canvas.drawCircle(const Offset(32,32), 27, Paint()..color = Colors.white.withOpacity(.55)..style = PaintingStyle.stroke..strokeWidth = 2);
    final white = Paint()..color = const Color(0xFFFFF9F0);
    final dark = Paint()..color = const Color(0xFF30213D)..strokeWidth = 3.2..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
    final blink = (t > .46 && t < .54) ? .16 : 1.0;
    for (final x in [22.0, 42.0]) {
      canvas.drawOval(Rect.fromCenter(center: Offset(x, 27), width: 6, height: 9 * blink), white);
      canvas.drawCircle(Offset(x, 28), 2.5, Paint()..color = const Color(0xFF30213D));
    }
    final mouth = Path();
    if (kind == 1 || kind == 5) {
      mouth.moveTo(23, 42); mouth.quadraticBezierTo(32, 51, 41, 42);
    } else if (kind == 2 || kind == 6) {
      mouth.moveTo(25, 43); mouth.quadraticBezierTo(32, 35, 39, 43);
    } else {
      mouth.moveTo(24, 40); mouth.quadraticBezierTo(32, 49, 40, 40);
    }
    canvas.drawPath(mouth, dark);
    if (kind == 0 || kind == 2) {
      final heart = Paint()..color = const Color(0xFFFFE8F0);
      canvas.drawCircle(const Offset(13,14), 5, heart); canvas.drawCircle(const Offset(20,14), 5, heart);
      final p = Path()..moveTo(8,17)..lineTo(16.5,27)..lineTo(25,17)..close(); canvas.drawPath(p, heart);
    } else if (kind == 3 || kind == 4) {
      canvas.drawCircle(const Offset(12,30), 4, Paint()..color = const Color(0xFFB9FFF1));
      canvas.drawCircle(const Offset(52,30), 4, Paint()..color = const Color(0xFFB9FFF1));
    } else if (kind == 7) {
      final star = Paint()..color = const Color(0xFFFFF0A6);
      for (final p in [const Offset(12,12), const Offset(52,16), const Offset(49,50)]) {
        canvas.drawCircle(Offset(p.dx, p.dy + math.sin(t*math.pi*2)*2), 3, star);
      }
    }
    canvas.restore();
  }
  @override bool shouldRepaint(covariant _LumaEmojiPainter old) => old.t != t || old.id != id;
}
