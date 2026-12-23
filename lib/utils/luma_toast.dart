// lib/utils/luma_toast.dart
//
// Styled toasts with vibration. Use instead of SnackBar everywhere:
//   LumaToast.success(context, 'Saved');
//   LumaToast.error(context, 'Could not send');
//   LumaToast.info(context, 'Chat archived', actionLabel: 'Undo', onAction: () {...});

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum LumaToastType { success, error, warning, info }

class LumaToast {
  static OverlayEntry? _entry;

  static void success(BuildContext c, String m, {String? actionLabel, VoidCallback? onAction}) =>
      show(c, m, type: LumaToastType.success, actionLabel: actionLabel, onAction: onAction);
  static void error(BuildContext c, String m, {String? actionLabel, VoidCallback? onAction}) =>
      show(c, friendlyError(m), type: LumaToastType.error, actionLabel: actionLabel, onAction: onAction);
  static void warning(BuildContext c, String m, {String? actionLabel, VoidCallback? onAction}) =>
      show(c, m, type: LumaToastType.warning, actionLabel: actionLabel, onAction: onAction);
  static void info(BuildContext c, String m, {String? actionLabel, VoidCallback? onAction}) =>
      show(c, m, type: LumaToastType.info, actionLabel: actionLabel, onAction: onAction);

  /// Converts SDK/internal exception text into a short, user-safe message.
  /// Error details belong in diagnostic logs, never in user-facing toasts.
  static String friendlyError(String raw) {
    final value = raw.trim();
    final lower = value.toLowerCase();
    if (lower.contains('permission-denied') || lower.contains('permission_denied')) {
      return 'You don’t have permission to do that.';
    }
    if (lower.contains('unauthenticated') || lower.contains('user-not-found') || lower.contains('requires-recent-login')) {
      return 'Please sign in again and try once more.';
    }
    if (lower.contains('network-request-failed') || lower.contains('unavailable') || lower.contains('socketexception') || lower.contains('failed host lookup')) {
      return 'Connection problem. Check your internet and try again.';
    }
    if (lower.contains('deadline-exceeded') || lower.contains('timeout')) {
      return 'That took too long. Please try again.';
    }
    if (lower.contains('firebaseexception') || lower.contains('firebase error:') ||
        lower.contains('cloud_firestore/') || lower.contains('firebase_auth/') ||
        lower.contains('firebase_storage/') || lower.contains('firebase_')) {
      return 'Something went wrong. Please try again.';
    }
    return value.isEmpty ? 'Something went wrong. Please try again.' : value;
  }

  static void show(
    BuildContext context,
    String message, {
    LumaToastType type = LumaToastType.info,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(milliseconds: 2800),
  }) {
    _buzz(type);
    OverlayState? overlay;
    try {
      overlay = Overlay.of(context, rootOverlay: true);
    } catch (_) {
      return;
    }
    _entry?.remove();
    _entry = null;

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ToastView(
        message: type == LumaToastType.error ? friendlyError(message) : message,
        type: type,
        duration: duration,
        actionLabel: actionLabel,
        onAction: onAction,
        onDone: () {
          if (entry.mounted) entry.remove();
          if (_entry == entry) _entry = null;
        },
      ),
    );
    _entry = entry;
    overlay.insert(entry);
  }

  static Future<void> _buzz(LumaToastType type) async {
    try {
      switch (type) {
        case LumaToastType.success:
          await HapticFeedback.mediumImpact();
          break;
        case LumaToastType.error:
          await HapticFeedback.vibrate();
          await Future.delayed(const Duration(milliseconds: 110));
          await HapticFeedback.heavyImpact();
          break;
        case LumaToastType.warning:
          await HapticFeedback.heavyImpact();
          break;
        case LumaToastType.info:
          await HapticFeedback.lightImpact();
          break;
      }
    } catch (_) {}
  }
}

class _ToastView extends StatefulWidget {
  final String message;
  final LumaToastType type;
  final Duration duration;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback onDone;

  const _ToastView({
    required this.message,
    required this.type,
    required this.duration,
    required this.onDone,
    this.actionLabel,
    this.onAction,
  });

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 320), reverseDuration: const Duration(milliseconds: 220));
  Timer? _timer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
    _timer = Timer(widget.duration, _close);
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    if (mounted) await _c.reverse();
    widget.onDone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  Color get _color {
    switch (widget.type) {
      case LumaToastType.success:
        return const Color(0xFF22C55E);
      case LumaToastType.error:
        return const Color(0xFFEF4444);
      case LumaToastType.warning:
        return const Color(0xFFF59E0B);
      case LumaToastType.info:
        return const Color(0xFF3390EC);
    }
  }

  IconData get _icon {
    switch (widget.type) {
      case LumaToastType.success:
        return Icons.check_rounded;
      case LumaToastType.error:
        return Icons.priority_high_rounded;
      case LumaToastType.warning:
        return Icons.warning_amber_rounded;
      case LumaToastType.info:
        return Icons.info_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottom = MediaQuery.of(context).padding.bottom + 76;
    final color = _color;

    return Positioned(
      bottom: bottom,
      left: 18,
      right: 18,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = Curves.easeOutBack.transform(_c.value.clamp(0.0, 1.0));
          return Opacity(
            opacity: _c.value.clamp(0.0, 1.0),
            child: Transform.translate(offset: Offset(0, 36 * (1 - t)), child: child),
          );
        },
        child: Material(
          color: Colors.transparent,
          child: GestureDetector(
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) < -100) _close();
            },
            onTap: _close,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xF21B1B22) : const Color(0xFAFFFFFF),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: color.withOpacity(0.45), width: 1),
                boxShadow: [
                  BoxShadow(color: color.withOpacity(0.25), blurRadius: 18, offset: const Offset(0, 6)),
                  BoxShadow(color: Colors.black.withOpacity(0.18), blurRadius: 10, offset: const Offset(0, 3)),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [color, Color.lerp(color, Colors.black, 0.25)!],
                      ),
                    ),
                    child: Icon(_icon, color: Colors.white, size: 16),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      widget.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : const Color(0xFF16161A),
                      ),
                    ),
                  ),
                  if (widget.actionLabel != null) ...[
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () {
                        widget.onAction?.call();
                        _close();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(color: color.withOpacity(0.16), borderRadius: BorderRadius.circular(12)),
                        child: Text(widget.actionLabel!, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 13)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
