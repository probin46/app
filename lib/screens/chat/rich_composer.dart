// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

class FormattedInputController extends TextEditingController {
  static final Map<String, String> customEmojiUrls = <String, String>{};
  static void registerCustomEmoji(String token, String url) {
    if (token.isNotEmpty && url.isNotEmpty) customEmojiUrls[token] = url;
  }

  static final RegExp _token = RegExp(r'\[\[lumaemoji:[^\]]+\]\]');
  static final RegExp _format = RegExp(
    r'(\*\*)(.+?)(\*\*)|(__)(.+?)(__)|(~~)(.+?)(~~)|(\+\+)(.+?)(\+\+)|(\x60)(.+?)(\x60)|(\|\|)(.+?)(\|\|)',
    dotAll: true,
  );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    final hidden = base.copyWith(color: Colors.transparent, fontSize: 0.01, letterSpacing: 0, backgroundColor: Colors.transparent);
    final source = text;
    final onlyEmoji = RegExp(r'^\s*\[\[lumaemoji:[^\]]+\]\]\s*$').hasMatch(source.trim());
    final emojiSize = onlyEmoji ? 70.0 : 36.0;
    final spans = <InlineSpan>[];

    void addPlain(String value, TextStyle paint) {
      var cursor = 0;
      for (final match in _token.allMatches(value)) {
        if (match.start > cursor) spans.add(TextSpan(text: value.substring(cursor, match.start), style: paint));
        final url = customEmojiUrls[match.group(0)];
        if (url == null || url.isEmpty) {
          spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: SizedBox(width: emojiSize, height: emojiSize, child: const Center(child: Icon(Icons.auto_awesome, size: 18)))));
        } else {
          spans.add(WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Image.network(url, width: emojiSize, height: emojiSize, fit: BoxFit.contain,
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) => wasSynchronouslyLoaded || frame != null ? child : SizedBox(width: emojiSize, height: emojiSize, child: const Center(child: CircularProgressIndicator(strokeWidth: 1.5))),
              errorBuilder: (_, __, ___) => SizedBox(width: emojiSize, height: emojiSize)),
          ));
        }
        cursor = match.end;
      }
      if (cursor < value.length) spans.add(TextSpan(text: value.substring(cursor), style: paint));
    }

    var last = 0;
    for (final match in _format.allMatches(source)) {
      if (match.start > last) addPlain(source.substring(last, match.start), base);
      for (var group = 0; group < 6; group++) {
        final marker = match.group(1 + group * 3);
        if (marker == null) continue;
        spans.add(TextSpan(text: marker, style: hidden));
        addPlain(match.group(2 + group * 3)!, _styleFor(marker, base));
        spans.add(TextSpan(text: match.group(3 + group * 3)!, style: hidden));
        break;
      }
      last = match.end;
    }
    if (last < source.length) addPlain(source.substring(last), base);
    return TextSpan(style: base, children: spans);
  }

  static TextStyle _styleFor(String marker, TextStyle base) {
    switch (marker) {
      case '**': return base.copyWith(fontWeight: FontWeight.w700);
      case '__': return base.copyWith(fontStyle: FontStyle.italic);
      case '~~': return base.copyWith(decoration: TextDecoration.lineThrough);
      case '++': return base.copyWith(decoration: TextDecoration.underline);
      case '\u0060': return base.copyWith(fontFamily: 'monospace', backgroundColor: Colors.grey.withOpacity(0.25));
      case '||': return base.copyWith(color: Colors.transparent, backgroundColor: Colors.grey.withOpacity(0.6));
      default: return base;
    }
  }
}

class LumaSelectionToolbar extends StatelessWidget {
  final EditableTextState state;
  final void Function(String open) onFormat;
  const LumaSelectionToolbar({super.key, required this.state, required this.onFormat});

  @override
  Widget build(BuildContext context) {
    void format(String marker) {
      state.hideToolbar();
      onFormat(marker);
    }
    final items = <ContextMenuButtonItem>[
      ContextMenuButtonItem(label: 'Bold', onPressed: () => format('**')),
      ContextMenuButtonItem(label: 'Italic', onPressed: () => format('__')),
      ContextMenuButtonItem(label: 'Underline', onPressed: () => format('++')),
      ContextMenuButtonItem(label: 'Strike', onPressed: () => format('~~')),
      ContextMenuButtonItem(label: 'Mono', onPressed: () => format(String.fromCharCode(96))),
      ContextMenuButtonItem(label: 'Spoiler', onPressed: () => format('||')),
      ...state.contextMenuButtonItems,
    ];
    return AdaptiveTextSelectionToolbar.buttonItems(anchors: state.contextMenuAnchors, buttonItems: items);
  }
}
