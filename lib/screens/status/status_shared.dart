import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart' show LumaAuthProvider;

// ════════════════════════════════════════════════════════════════════════════
// CONSTANTS
// ════════════════════════════════════════════════════════════════════════════

const kAccent = Color(0xFF3390EC);
const kGiphyKey = '7tXB3cisPGymcszQX85JFOY6kp3Gz47T';

const kStatusGradients = <List<Color>>[
  [Color(0xFF3390EC), Color(0xFF2B7CD3)],
  [Color(0xFFE0954A), Color(0xFFC97A2F)],
  [Color(0xFF8B7BB8), Color(0xFF6E5FA0)],
  [Color(0xFF4FAE4F), Color(0xFF3D8B3D)],
  [Color(0xFFE53935), Color(0xFFC62828)],
];

const kTextBgs = <List<Color>>[
  ...kStatusGradients,
  [Color(0xFF00897B), Color(0xFF00695C)],
  [Color(0xFFF06292), Color(0xFFAD1457)],
  [Color(0xFFFFB300), Color(0xFFF57C00)],
];

const kFontNames = ['Classic', 'Bold', 'Serif', 'Mono'];

const kInks = <Color>[
  Colors.white,
  Colors.black,
  Color(0xFFE53935),
  Color(0xFFFFB300),
  Color(0xFF4FAE4F),
  Color(0xFF3390EC),
  Color(0xFFE040FB),
];

const kEmojis = [
  '😀', '😂', '😍', '😎', '🥳', '😢', '😡', '🙏', '👍', '🔥', '❤️', '✨',
  '🎉', '💯', '🌟', '🌈', '☀️', '🌙', '🍕', '☕', '🎵', '📍', '🚀', '🌸',
  '🐶', '🐱', '🦋', '🍀', '💪', '👀', '🤩', '😜', '🥰', '😴', '🤔', '🙌',
  '💖', '🏆', '🎂', '🍾', '✅', '🙈',
];

const kStickers = <IconData>[
  Icons.star,
  Icons.favorite,
  Icons.bolt,
  Icons.location_on,
  Icons.thumb_up_alt,
  Icons.emoji_nature,
  Icons.local_fire_department,
  Icons.celebration,
  Icons.wb_sunny,
  Icons.music_note,
  Icons.pets,
  Icons.cake,
];

final kFilters = <(String, List<double>?)>[
  ('Original', null),
  ('Warm', [1.1, 0, 0, 0, 10, 0, 1, 0, 0, 0, 0, 0, 0.9, 0, -10, 0, 0, 0, 1, 0]),
  ('Cool', [0.9, 0, 0, 0, -5, 0, 1, 0, 0, 0, 0, 0, 1.15, 0, 12, 0, 0, 0, 1, 0]),
  ('B&W', [0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0, 0, 0, 1, 0]),
  ('Fade', [0.9, 0, 0, 0, 25, 0, 0.9, 0, 0, 25, 0, 0, 0.9, 0, 25, 0, 0, 0, 1, 0]),
  ('Vivid', [1.25, -0.1, -0.1, 0, 0, -0.1, 1.25, -0.1, 0, 0, -0.1, -0.1, 1.25, 0, 0, 0, 0, 0, 1, 0]),
];

const sheetShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
);

// ════════════════════════════════════════════════════════════════════════════
// HELPERS
// ════════════════════════════════════════════════════════════════════════════

double clampD(double v, double lo, double hi) => math.min(math.max(v, lo), hi);

Color sheetBg(BuildContext c) => Theme.of(c).brightness == Brightness.dark
    ? const Color(0xFF1F1F1F)
    : Colors.white;

Widget grabHandle(BuildContext c) => Center(
      child: Container(
        width: 36,
        height: 4,
        margin: const EdgeInsets.only(top: 8, bottom: 8),
        decoration: BoxDecoration(
          color: Theme.of(c).dividerColor,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );

String? currentUid(BuildContext context) {
  final auth = Provider.of<LumaAuthProvider>(context, listen: false);
  return auth.user?.uid ?? auth.mockUserId;
}

DateTime dt(dynamic v) => v is Timestamp ? v.toDate() : DateTime.now();

String timeAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  return '${d.inDays}d ago';
}

String fmtDuration(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

bool isExpired(Map<String, dynamic> m) {
  final e = m['expires_at'];
  if (e is Timestamp) return e.toDate().isBefore(DateTime.now());
  final c = m['created_at'];
  return c is Timestamp &&
      DateTime.now().difference(c.toDate()) > const Duration(hours: 24);
}

bool visibleTo(Map<String, dynamic> s, String uid) {
  final ids = List<String>.from(s['audience_ids'] ?? const []);
  switch (s['audience']) {
    case 'exclude':
      return !ids.contains(uid);
    case 'only':
      return ids.contains(uid);
    default:
      return true;
  }
}

List<Color> bgFor(Map<String, dynamic> item) {
  final raw = item['bg_colors'];
  if (raw is List && raw.length >= 2) {
    return [Color(raw[0] as int), Color(raw[1] as int)];
  }
  final idx = ((item['gradient_index'] ?? 0) as num).toInt();
  return kStatusGradients[
      math.min(math.max(idx, 0), kStatusGradients.length - 1)];
}

TextStyle textStyleFor(int font, double size) {
  final base = TextStyle(
    color: Colors.white,
    fontSize: size,
    height: 1.25,
    shadows: const [Shadow(blurRadius: 8, color: Colors.black26)],
  );
  switch (font) {
    case 1:
      return base.copyWith(fontWeight: FontWeight.w800);
    case 2:
      return base.copyWith(fontFamily: 'serif', fontStyle: FontStyle.italic);
    case 3:
      return base.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w600);
    default:
      return base.copyWith(fontWeight: FontWeight.w600);
  }
}

double sizeFor(int len) => len < 60 ? 34 : (len < 140 ? 26 : 20);

Widget avatarOf(String? url, String name, double radius) => CircleAvatar(
      radius: radius,
      backgroundColor: kAccent.withOpacity(0.2),
      backgroundImage: url != null ? NetworkImage(url) : null,
      child: url == null
          ? Text(
              name.isNotEmpty ? name[0].toUpperCase() : '?',
              style: TextStyle(
                color: kAccent,
                fontWeight: FontWeight.w600,
                fontSize: radius * 0.8,
              ),
            )
          : null,
    );

// ════════════════════════════════════════════════════════════════════════════
// MODELS
// ════════════════════════════════════════════════════════════════════════════

enum AudienceMode { contacts, exclude, only }

extension AudienceModeX on AudienceMode {
  String get key => name;

  String get label => switch (this) {
        AudienceMode.contacts => 'My contacts',
        AudienceMode.exclude => 'My contacts except…',
        AudienceMode.only => 'Only share with…',
      };

  IconData get icon => switch (this) {
        AudienceMode.contacts => Icons.people_outline,
        AudienceMode.exclude => Icons.person_off_outlined,
        AudienceMode.only => Icons.person_outline,
      };

  static AudienceMode fromKey(String? k) => AudienceMode.values
      .firstWhere((e) => e.name == k, orElse: () => AudienceMode.contacts);
}

class Audience {
  const Audience(this.mode, [this.ids = const []]);
  final AudienceMode mode;
  final List<String> ids;
}

class Contact {
  const Contact({required this.uid, required this.username, this.avatar});
  final String uid;
  final String username;
  final String? avatar;
}

class StatusGroup {
  StatusGroup({
    required this.userId,
    required this.username,
    required this.avatar,
    required this.isMine,
    this.email,
    this.verified = false,
    this.badgeStyle,
    required this.items,
  });
  final String userId;
  final String username;
  final String? avatar;
  final bool isMine;
  final String? email;
  final bool verified;
  final String? badgeStyle;
  final List<Map<String, dynamic>> items; // oldest → newest
}

class Draft {
  const Draft({
    required this.type,
    required this.audience,
    this.file,
    this.caption = '',
    this.bgColors,
    this.fontStyle = 0,
    this.overlays,
    this.music,
    this.musicTitle,
  });
  final String type; // image | video | text
  final Audience audience;
  final File? file;
  final String caption;
  final List<int>? bgColors;
  final int fontStyle;
  final List<Map<String, dynamic>>? overlays;
  final File? music;
  final String? musicTitle;
}

enum LayerKind { text, emoji, sticker, gif }

/// A movable item on top of media. Position is normalized (0..1) so the same
/// layer renders identically in the editor and the viewer.
class StatusLayer {
  StatusLayer({
    required this.kind,
    this.x = 0.5,
    this.y = 0.5,
    this.scale = 1,
    this.rotation = 0,
    this.text = '',
    this.color = Colors.white,
    this.bg = false,
    this.stickerIndex = 0,
    this.url,
  });

  final LayerKind kind;
  double x;
  double y;
  double scale;
  double rotation;
  String text;
  Color color;
  bool bg;
  int stickerIndex;
  String? url;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'x': x,
        'y': y,
        'scale': scale,
        'rotation': rotation,
        'text': text,
        'color': color.value,
        'bg': bg,
        'sticker': stickerIndex,
        'url': url,
      };

  factory StatusLayer.fromJson(Map<String, dynamic> m) => StatusLayer(
        kind: LayerKind.values.firstWhere((e) => e.name == m['kind'],
            orElse: () => LayerKind.text),
        x: ((m['x'] ?? 0.5) as num).toDouble(),
        y: ((m['y'] ?? 0.5) as num).toDouble(),
        scale: ((m['scale'] ?? 1) as num).toDouble(),
        rotation: ((m['rotation'] ?? 0) as num).toDouble(),
        text: (m['text'] ?? '').toString(),
        color: Color((m['color'] ?? 0xFFFFFFFF) as int),
        bg: m['bg'] == true,
        stickerIndex: ((m['sticker'] ?? 0) as num).toInt(),
        url: m['url'] as String?,
      );
}

class Stroke {
  Stroke(this.color, this.width) : points = [];
  final Color color;
  final double width;
  final List<Offset> points;
}

// ════════════════════════════════════════════════════════════════════════════
// GROUPING & CONTACTS
// ════════════════════════════════════════════════════════════════════════════

List<StatusGroup> buildGroups(List<Map<String, dynamic>> list,
    {required bool isMine, String? avatar}) {
  final byUser = <String, List<Map<String, dynamic>>>{};
  for (final s in list) {
    byUser.putIfAbsent(s['user_id'] as String, () => []).add(s);
  }
  final groups = <StatusGroup>[];
  byUser.forEach((userId, items) {
    items.sort((a, b) => dt(a['created_at']).compareTo(dt(b['created_at'])));
    final owner = (items.last['users'] as Map?) ?? const {};
    groups.add(StatusGroup(
      userId: userId,
      username: isMine ? 'You' : (owner['username'] ?? 'Unknown').toString(),
      avatar: isMine ? avatar : owner['avatar_url'] as String?,
      isMine: isMine,
      email: owner['email'] as String?,
      verified: owner['is_verified'] == true,
      badgeStyle: owner['verified_badge_style'] as String?,
      items: items,
    ));
  });
  groups.sort((a, b) =>
      dt(b.items.last['created_at']).compareTo(dt(a.items.last['created_at'])));
  return groups;
}

/// Status privacy exceptions can include saved contacts and people the user
/// already has a one-to-one chat with. Older contact documents may store the
/// account ID in a field rather than using it as the document ID.
Future<List<Contact>> loadContacts(String uid) async {
  final db = FirebaseFirestore.instance;
  final ids = <String>{};

  final saved = await db.collection('users').doc(uid).collection('contacts').get();
  for (final doc in saved.docs) {
    final data = doc.data();
    var id = (data['contact_user_id'] ?? data['uid'] ?? data['user_id'] ?? doc.id)
        .toString()
        .trim();
    if (id.startsWith('phone_') || id.isEmpty) {
      final phone = (data['phone_number'] ?? data['phone'])?.toString().trim();
      if (phone != null && phone.isNotEmpty) {
        for (final field in ['phone', 'phone_number']) {
          try {
            final match = await db.collection('users')
                .where(field, isEqualTo: phone)
                .limit(1)
                .get();
            if (match.docs.isNotEmpty) {
              id = match.docs.first.id;
              break;
            }
          } catch (_) {
            // Try the alternate phone field before skipping this contact.
          }
        }
      }
    }
    if (id.isNotEmpty && id != uid && !id.startsWith('phone_')) {
      ids.add(id);
    }
  }

  // Include direct-chat participants even when the user has not separately
  // saved them as contacts. Group and channel members are intentionally omitted.
  final chats = await db
      .collection('chats')
      .where('participants', arrayContains: uid)
      .limit(300)
      .get();
  for (final chat in chats.docs) {
    final data = chat.data();
    final type = (data['type'] ?? 'direct').toString().toLowerCase();
    if (type == 'group' || type == 'channel') continue;
    final participants = data['participants'];
    if (participants is List) {
      for (final participant in participants) {
        final id = participant.toString().trim();
        if (id.isNotEmpty && id != uid) ids.add(id);
      }
    }
  }

  final out = <Contact>[];
  final allIds = ids.toList();
  for (var i = 0; i < allIds.length; i += 10) {
    final batch = allIds.sublist(i, math.min(i + 10, allIds.length));
    final users = await db
        .collection('users')
        .where(FieldPath.documentId, whereIn: batch)
        .get();
    for (final d in users.docs) {
      final data = d.data();
      final name = (data['display_name'] ?? data['username'] ??
              data['name'] ?? 'Luma user')
          .toString()
          .trim();
      out.add(Contact(
        uid: d.id,
        username: name.isEmpty ? 'Luma user' : name,
        avatar: (data['avatar_url'] ?? data['photo_url'])?.toString(),
      ));
    }
  }

  out.sort(
      (a, b) => a.username.toLowerCase().compareTo(b.username.toLowerCase()));
  return out;
}

Future<List<String>?> pickContacts(BuildContext context, String uid,
        String title, List<String> selected) =>
    showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg(context),
      shape: sheetShape,
      builder: (_) =>
          ContactPickerSheet(uid: uid, title: title, selected: selected),
    );

Future<Audience?> chooseAudience(
    BuildContext context, String uid, Audience current) {
  return showModalBottomSheet<Audience>(
    context: context,
    backgroundColor: sheetBg(context),
    shape: sheetShape,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          grabHandle(ctx),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('Who can see this?',
                style: Theme.of(ctx)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
          ),
          for (final m in AudienceMode.values)
            ListTile(
              leading: Icon(m.icon, color: kAccent),
              title: Text(m.label),
              trailing: current.mode == m
                  ? const Icon(Icons.check_circle, color: kAccent)
                  : null,
              onTap: () async {
                if (m == AudienceMode.contacts) {
                  Navigator.pop(ctx, Audience(m));
                  return;
                }
                final ids = await pickContacts(ctx, uid, m.label,
                    current.mode == m ? current.ids : const []);
                if (ids != null && ctx.mounted) {
                  Navigator.pop(ctx, Audience(m, ids));
                }
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

class ContactPickerSheet extends StatefulWidget {
  const ContactPickerSheet({
    super.key,
    required this.uid,
    required this.title,
    required this.selected,
  });
  final String uid;
  final String title;
  final List<String> selected;

  @override
  State<ContactPickerSheet> createState() => _ContactPickerSheetState();
}

class _ContactPickerSheetState extends State<ContactPickerSheet> {
  late Future<List<Contact>> _future = loadContacts(widget.uid);
  late final Set<String> _sel = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            grabHandle(context),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.title,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, _sel.toList()),
                    child: Text('Done (${_sel.length})'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<Contact>>(
                future: _future,
                builder: (ctx, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(
                        child: CircularProgressIndicator(color: kAccent));
                  }
                  if (snap.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text("Couldn't load contacts.\n${snap.error}",
                                textAlign: TextAlign.center),
                            const SizedBox(height: 8),
                            TextButton(
                              onPressed: () => setState(
                                  () => _future = loadContacts(widget.uid)),
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  final list = snap.data ?? const <Contact>[];
                  if (list.isEmpty) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No contacts or direct chats found yet.\nStart a chat or save someone first.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    );
                  }
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final c = list[i];
                      return CheckboxListTile(
                        value: _sel.contains(c.uid),
                        activeColor: kAccent,
                        controlAffinity: ListTileControlAffinity.trailing,
                        secondary: avatarOf(c.avatar, c.username, 20),
                        title: Text(c.username),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _sel.add(c.uid);
                          } else {
                            _sel.remove(c.uid);
                          }
                        }),
                      );
                    },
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

// ════════════════════════════════════════════════════════════════════════════
// GIF SHEET (GIPHY)
// ════════════════════════════════════════════════════════════════════════════

String? gifUrl(Map<String, dynamic> item, String key) =>
    ((item['images'] as Map?)?[key] as Map?)?['url'] as String?;

class GifSheet extends StatefulWidget {
  const GifSheet({super.key});

  @override
  State<GifSheet> createState() => _GifSheetState();
}

class _GifSheetState extends State<GifSheet> {
  final _q = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch('');
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _fetch(String query) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final q = query.trim();
      final uri = q.isEmpty
          ? Uri.https('api.giphy.com', '/v1/gifs/trending',
              {'api_key': kGiphyKey, 'limit': '30', 'rating': 'pg'})
          : Uri.https('api.giphy.com', '/v1/gifs/search',
              {'api_key': kGiphyKey, 'q': q, 'limit': '30', 'rating': 'pg'});
      final res = await http.get(uri);
      if (res.statusCode != 200) throw Exception('GIPHY ${res.statusCode}');
      final data = ((jsonDecode(res.body) as Map)['data'] as List)
          .cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        _items = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        grabHandle(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: TextField(
            controller: _q,
            textInputAction: TextInputAction.search,
            onSubmitted: _fetch,
            decoration: InputDecoration(
              hintText: 'Search GIFs',
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: kAccent))
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text("Couldn't load GIFs\n$_error",
                            textAlign: TextAlign.center),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.all(8),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                      ),
                      itemCount: _items.length,
                      itemBuilder: (_, i) {
                        final preview =
                            gifUrl(_items[i], 'fixed_height_small');
                        final full = gifUrl(_items[i], 'fixed_height');
                        return GestureDetector(
                          onTap: full == null
                              ? null
                              : () => Navigator.pop(context, full),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(preview ?? '',
                                fit: BoxFit.cover),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// PAINTERS
// ════════════════════════════════════════════════════════════════════════════

class SegmentRingPainter extends CustomPainter {
  SegmentRingPainter(this.count, this.seen, this.color);
  final int count;
  final bool seen;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final n = math.max(count, 1);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = seen ? Colors.grey.withOpacity(0.6) : color;
    final rect = (Offset.zero & size).deflate(1.5);
    const gap = 0.08;
    final step = 2 * math.pi / n;
    for (var i = 0; i < n; i++) {
      canvas.drawArc(
          rect, -math.pi / 2 + i * step + gap / 2, step - gap, false, p);
    }
  }

  @override
  bool shouldRepaint(SegmentRingPainter o) =>
      o.count != count || o.seen != seen || o.color != color;
}

class StrokePainter extends CustomPainter {
  StrokePainter(this.strokes);
  final List<Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      if (s.points.length == 1) {
        canvas.drawCircle(s.points.first, s.width / 2, Paint()..color = s.color);
        continue;
      }
      final p = Paint()
        ..color = s.color
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
      for (final o in s.points.skip(1)) {
        path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(StrokePainter old) => true;
}

class CropPainter extends CustomPainter {
  CropPainter(this.r);
  final Rect r; // normalized 0..1

  @override
  void paint(Canvas canvas, Size s) {
    final px = Rect.fromLTRB(r.left * s.width, r.top * s.height,
        r.right * s.width, r.bottom * s.height);
    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & s),
      Path()..addRect(px),
    );
    canvas.drawPath(outside, Paint()..color = Colors.black54);
    canvas.drawRect(
      px,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    for (final p in [px.topLeft, px.topRight, px.bottomLeft, px.bottomRight]) {
      canvas.drawCircle(p, 7, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(CropPainter o) => o.r != r;
}

// ════════════════════════════════════════════════════════════════════════════
// LAYER VIEW (shared by editor and viewer)
// ════════════════════════════════════════════════════════════════════════════

class LayerView extends StatefulWidget {
  const LayerView({
    super.key,
    required this.layer,
    this.box,
    this.selected = false,
    this.onChanged,
    this.onTap,
    this.onDelete,
  });
  final StatusLayer layer;
  final Size? box;
  final bool selected;
  final VoidCallback? onChanged; // non-null = editable
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  State<LayerView> createState() => _LayerViewState();
}

class _LayerViewState extends State<LayerView> {
  double _baseScale = 1;
  double _baseRot = 0;

  Widget _content(StatusLayer l) {
    switch (l.kind) {
      case LayerKind.text:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: l.bg ? Colors.black54 : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            l.text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: l.color,
              fontSize: 28,
              fontWeight: FontWeight.w800,
              shadows: l.bg
                  ? null
                  : const [Shadow(blurRadius: 6, color: Colors.black54)],
            ),
          ),
        );
      case LayerKind.emoji:
        return Text(l.text, style: const TextStyle(fontSize: 56));
      case LayerKind.sticker:
        return Icon(
          kStickers[math.min(l.stickerIndex, kStickers.length - 1)],
          size: 110,
          color: l.color,
        );
      case LayerKind.gif:
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            l.url ?? '',
            width: 180,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) =>
                const Icon(Icons.broken_image, color: Colors.white54, size: 60),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.layer;
    final editable = widget.onChanged != null;

    Widget child = _content(l);
    if (editable && widget.selected) {
      child = DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white54),
          borderRadius: BorderRadius.circular(8),
        ),
        child: child,
      );
    }
    child = Transform.rotate(
      angle: l.rotation,
      child: Transform.scale(scale: l.scale, child: child),
    );

    if (editable) {
      child = GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onDelete,
        onScaleStart: (_) {
          _baseScale = l.scale;
          _baseRot = l.rotation;
        },
        onScaleUpdate: (d) {
          final b = widget.box ?? const Size(1, 1);
          l.x = clampD(l.x + d.focalPointDelta.dx / b.width, 0, 1);
          l.y = clampD(l.y + d.focalPointDelta.dy / b.height, 0, 1);
          l.scale = clampD(_baseScale * d.scale, 0.3, 5);
          l.rotation = _baseRot + d.rotation;
          widget.onChanged!();
        },
        child: child,
      );
    }

    return Align(
      alignment: Alignment(l.x * 2 - 1, l.y * 2 - 1),
      child: child,
    );
  }
}
