import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:video_player/video_player.dart';

import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../services/status_service.dart';
import '../../services/app_localizations.dart';

// ════════════════════════════════════════════════════════════════════════════
// CONSTANTS & HELPERS
// ════════════════════════════════════════════════════════════════════════════

const _kAccent = Color(0xFF3390EC);
const _kStatusGradients = <List<Color>>[
  [Color(0xFF3390EC), Color(0xFF2B7CD3)],
  [Color(0xFFE0954A), Color(0xFFC97A2F)],
  [Color(0xFF8B7BB8), Color(0xFF6E5FA0)],
  [Color(0xFF4FAE4F), Color(0xFF3D8B3D)],
  [Color(0xFFE53935), Color(0xFFC62828)],
];
const _kTextBgs = <List<Color>>[
  ..._kStatusGradients,
  [Color(0xFF00897B), Color(0xFF00695C)],
  [Color(0xFFF06292), Color(0xFFAD1457)],
  [Color(0xFFFFB300), Color(0xFFF57C00)],
];
const _kFontNames = ['Classic', 'Bold', 'Serif', 'Mono'];
const _sheetShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
);

Color _sheetBg(BuildContext c) => Theme.of(c).brightness == Brightness.dark
    ? const Color(0xFF1F1F1F)
    : Colors.white;

Widget _grabHandle(BuildContext c) => Center(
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

String? _currentUid(BuildContext context) {
  final auth = Provider.of<LumaAuthProvider>(context, listen: false);
  return auth.user?.uid ?? auth.mockUserId;
}

DateTime _dt(dynamic v) => v is Timestamp ? v.toDate() : DateTime.now();

String _timeAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  return '${d.inDays}d ago';
}

String _fmt(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

bool _isExpired(Map<String, dynamic> m) {
  final e = m['expires_at'];
  if (e is Timestamp) return e.toDate().isBefore(DateTime.now());
  final c = m['created_at'];
  return c is Timestamp &&
      DateTime.now().difference(c.toDate()) > const Duration(hours: 24);
}

bool _visibleTo(Map<String, dynamic> s, String uid) {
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

List<Color> _bgFor(Map<String, dynamic> item) {
  final raw = item['bg_colors'];
  if (raw is List && raw.length >= 2) {
    return [Color(raw[0] as int), Color(raw[1] as int)];
  }
  final i = ((item['gradient_index'] ?? 0) as num).toInt()
      .clamp(0, _kStatusGradients.length - 1);
  return _kStatusGradients[i];
}

TextStyle _textStyleFor(int font, double size) {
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

double _sizeFor(int len) => len < 60 ? 34 : (len < 140 ? 26 : 20);

Widget _avatarOf(String? url, String name, double radius) => CircleAvatar(
      radius: radius,
      backgroundColor: _kAccent.withOpacity(0.2),
      backgroundImage: url != null ? NetworkImage(url) : null,
      child: url == null
          ? Text(
              name.isNotEmpty ? name[0].toUpperCase() : '?',
              style: TextStyle(
                color: _kAccent,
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

class _Contact {
  const _Contact({required this.uid, required this.username, this.avatar});
  final String uid;
  final String username;
  final String? avatar;
}

class _StatusGroup {
  _StatusGroup({
    required this.userId,
    required this.username,
    required this.avatar,
    required this.isMine,
    required this.items,
  });
  final String userId;
  final String username;
  final String? avatar;
  final bool isMine;
  final List<Map<String, dynamic>> items; // oldest → newest
}

class _Draft {
  const _Draft({
    required this.type,
    required this.audience,
    this.file,
    this.caption = '',
    this.bgColors,
    this.fontStyle = 0,
  });
  final String type; // image | video | text
  final Audience audience;
  final File? file;
  final String caption;
  final List<int>? bgColors;
  final int fontStyle;
}

List<_StatusGroup> _buildGroups(List<Map<String, dynamic>> list,
    {required bool isMine, String? avatar}) {
  final byUser = <String, List<Map<String, dynamic>>>{};
  for (final s in list) {
    byUser.putIfAbsent(s['user_id'] as String, () => []).add(s);
  }
  final groups = <_StatusGroup>[];
  byUser.forEach((userId, items) {
    items.sort((a, b) => _dt(a['created_at']).compareTo(_dt(b['created_at'])));
    final owner = (items.last['users'] as Map?) ?? const {};
    groups.add(_StatusGroup(
      userId: userId,
      username: isMine ? 'You' : (owner['username'] ?? 'Unknown').toString(),
      avatar: isMine ? avatar : owner['avatar_url'] as String?,
      isMine: isMine,
      items: items,
    ));
  });
  groups.sort((a, b) => _dt(b.items.last['created_at'])
      .compareTo(_dt(a.items.last['created_at'])));
  return groups;
}

Future<List<_Contact>> _loadContacts(String uid) async {
  final snap = await FirebaseFirestore.instance
      .collection('users')
      .doc(uid)
      .collection('contacts')
      .get();
  return [
    for (final d in snap.docs)
      _Contact(
        uid: (d.data()['uid'] ?? d.id).toString(),
        username: (d.data()['username'] ?? 'Unknown').toString(),
        avatar: d.data()['avatar_url'] as String?,
      ),
  ];
}

Future<List<String>?> _pickContacts(BuildContext context, String uid,
        String title, List<String> selected) =>
    showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _sheetBg(context),
      shape: _sheetShape,
      builder: (_) =>
          _ContactPickerSheet(uid: uid, title: title, selected: selected),
    );

Future<Audience?> _chooseAudience(
    BuildContext context, String uid, Audience current) {
  return showModalBottomSheet<Audience>(
    context: context,
    backgroundColor: _sheetBg(context),
    shape: _sheetShape,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _grabHandle(ctx),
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
              leading: Icon(m.icon, color: _kAccent),
              title: Text(m.label),
              trailing: current.mode == m
                  ? const Icon(Icons.check_circle, color: _kAccent)
                  : null,
              onTap: () async {
                if (m == AudienceMode.contacts) {
                  Navigator.pop(ctx, Audience(m));
                  return;
                }
                final ids = await _pickContacts(ctx, uid, m.label,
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

// ════════════════════════════════════════════════════════════════════════════
// STATUS SCREEN
// ════════════════════════════════════════════════════════════════════════════

class StatusScreen extends StatefulWidget {
  const StatusScreen({super.key});

  @override
  State<StatusScreen> createState() => _StatusScreenState();
}

class _StatusScreenState extends State<StatusScreen> {
  _StatusGroup? _mine;
  List<_StatusGroup> _recent = [];
  List<_StatusGroup> _viewed = [];
  final Set<String> _seenIds = {};
  bool _loading = true;
  bool _busy = false;
  Audience _defaultAudience = const Audience(AudienceMode.contacts);
  bool _readReceipts = true;

  List<_StatusGroup> get _allGroups => [..._recent, ..._viewed];

  @override
  void initState() {
    super.initState();
    unawaited(StatusService.deleteExpiredStatuses());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPrefs();
      _loadAll();
    });
  }

  // ── Data ──────────────────────────────────────────────────────────────────

  Future<void> _loadPrefs() async {
    final uid = _currentUid(context);
    if (uid == null) return;
    final doc =
        await FirebaseFirestore.instance.collection('users').doc(uid).get();
    if (!mounted) return;
    final d = doc.data() ?? {};
    setState(() {
      _defaultAudience = Audience(
        AudienceModeX.fromKey(d['status_audience'] as String?),
        List<String>.from(d['status_audience_ids'] ?? const []),
      );
      _readReceipts = d['status_read_receipts'] as bool? ?? true;
    });
  }

  Future<void> _loadAll() async {
    final uid = _currentUid(context);
    if (uid == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final mineRaw = List<Map<String, dynamic>>.from(
          await StatusService.getMyStatuses(uid))
          .where((s) => !_isExpired(s))
          .toList();
      final othersRaw = List<Map<String, dynamic>>.from(
          await StatusService.getContactStatuses(uid))
          .where((s) =>
              !_isExpired(s) && s['user_id'] != uid && _visibleTo(s, uid))
          .toList();
      final profile = (await FirebaseFirestore.instance
              .collection('users')
              .doc(uid)
              .get())
          .data() ??
          {};

      final mineGroups = _buildGroups(mineRaw,
          isMine: true, avatar: profile['avatar_url'] as String?);
      final others = _buildGroups(othersRaw, isMine: false);

      final recent = <_StatusGroup>[];
      final viewed = <_StatusGroup>[];
      for (final g in others) {
        (_isSeen(g, uid) ? viewed : recent).add(g);
      }

      if (!mounted) return;
      setState(() {
        _mine = mineGroups.isEmpty ? null : mineGroups.first;
        _recent = recent;
        _viewed = viewed;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
      _snack('Could not load statuses');
    }
  }

  bool _isSeen(_StatusGroup g, String uid) => g.items.every((s) =>
      _seenIds.contains(s['id']) ||
      ((s['viewed_by'] as List?)?.contains(uid) ?? false));

  Future<void> _publish(_Draft d) async {
    final uid = _currentUid(context);
    if (uid == null) return;
    setState(() => _busy = true);
    try {
      String? url;
      if (d.file != null) {
        url = await StatusService.uploadStatusMedia(d.file!, uid, d.type);
        if (url == null) throw Exception('upload failed');
      }
      await FirebaseFirestore.instance.collection('statuses').add({
        'user_id': uid,
        'type': d.type,
        'media_url': url,
        'caption': d.caption,
        'bg_colors': d.bgColors,
        'font_style': d.fontStyle,
        'gradient_index': 0,
        'created_at': FieldValue.serverTimestamp(),
        'expires_at':
            Timestamp.fromDate(DateTime.now().add(const Duration(hours: 24))),
        'view_count': 0,
        'likes': <String>[],
        'viewed_by': <String>[],
        'audience': d.audience.mode.key,
        'audience_ids': d.audience.ids,
      });
      await _loadAll();
    } catch (_) {
      _snack("Couldn't post your status. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  // ── Navigation ────────────────────────────────────────────────────────────

  void _openViewer(List<_StatusGroup> groups, int index) {
    final uid = _currentUid(context);
    if (uid == null) return;
    Navigator.push(
      context,
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, __, ___) => _StatusViewer(
          groups: groups,
          initialIndex: index,
          uid: uid,
          readReceipts: _readReceipts,
          onSeen: (id) => _seenIds.add(id),
          onChanged: _loadAll,
        ),
        transitionsBuilder: (_, a, __, c) =>
            FadeTransition(opacity: a, child: c),
      ),
    ).then((_) {
      if (mounted) {
        setState(() {});
        _loadAll();
      }
    });
  }

  void _showCreateOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _sheetBg(context),
      shape: _sheetShape,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _grabHandle(ctx),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _actionBubble(Icons.photo_camera_outlined, 'Camera', () {
                    Navigator.pop(ctx);
                    _pickFromCamera();
                  }),
                  _actionBubble(Icons.photo_library_outlined, 'Gallery', () {
                    Navigator.pop(ctx);
                    _pickFromGallery();
                  }),
                  _actionBubble(Icons.text_fields, 'Text', () {
                    Navigator.pop(ctx);
                    _openTextComposer();
                  }),
                ],
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionBubble(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: _kAccent.withOpacity(0.15),
              child: Icon(icon, color: _kAccent, size: 26),
            ),
            const SizedBox(height: 8),
            Text(label,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  void _showPrivacySheet() {
    final uid = _currentUid(context);
    if (uid == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _sheetBg(context),
      shape: _sheetShape,
      builder: (_) => _PrivacySheet(
        uid: uid,
        audience: _defaultAudience,
        readReceipts: _readReceipts,
        onChanged: (a, rr) => setState(() {
          _defaultAudience = a;
          _readReceipts = rr;
        }),
      ),
    );
  }

  // ── Create flows ──────────────────────────────────────────────────────────

  Future<void> _pickFromCamera() async {
    final x = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      imageQuality: 92,
    );
    if (x != null) await _editAndPost(File(x.path), isVideo: false);
  }

  Future<void> _pickFromGallery() async {
    final perm = await PhotoManager.requestPermissionExtend();
    if (!perm.isAuth) {
      _snack('Allow photo access to pick media');
      return;
    }
    if (!mounted) return;
    final h = MediaQuery.of(context).size.height * 0.9;
    final asset = await showModalBottomSheet<AssetEntity>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _sheetBg(context),
      shape: _sheetShape,
      builder: (_) => SizedBox(height: h, child: const _GalleryPicker()),
    );
    if (asset == null) return;
    final isVideo = asset.type == AssetType.video;
    if (isVideo && asset.videoDuration.inSeconds > 60) {
      _snack('Videos must be 60 seconds or shorter');
      return;
    }
    final file = await asset.file;
    if (file == null) {
      _snack("Couldn't open that file");
      return;
    }
    if (!mounted) return;
    await _editAndPost(file, isVideo: isVideo);
  }

  Future<void> _editAndPost(File file, {required bool isVideo}) async {
    final uid = _currentUid(context);
    if (uid == null) return;
    final draft = await Navigator.push<_Draft>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _MediaEditorPage(
          file: file,
          isVideo: isVideo,
          uid: uid,
          initialAudience: _defaultAudience,
        ),
      ),
    );
    if (draft != null) await _publish(draft);
  }

  Future<void> _openTextComposer() async {
    final uid = _currentUid(context);
    if (uid == null) return;
    final draft = await Navigator.push<_Draft>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _TextComposerPage(
          uid: uid,
          initialAudience: _defaultAudience,
        ),
      ),
    );
    if (draft != null) await _publish(draft);
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final empty =
        _mine == null && _recent.isEmpty && _viewed.isEmpty;

    return Stack(
      children: [
        Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          body: SafeArea(
            bottom: false,
            child: RefreshIndicator(
              onRefresh: _loadAll,
              color: _kAccent,
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(child: _header(theme)),
                  SliverToBoxAdapter(child: _myRow(theme)),
                  if (_recent.isNotEmpty)
                    ..._section(theme, 'Recent updates', _recent, 0),
                  if (_viewed.isNotEmpty)
                    ..._section(
                        theme, 'Viewed updates', _viewed, _recent.length),
                  if (empty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _loading
                          ? const Center(
                              child: CircularProgressIndicator(color: _kAccent))
                          : _emptyState(theme),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 96)),
                ],
              ),
            ),
          ),
          floatingActionButton: FloatingActionButton(
            backgroundColor: _kAccent,
            foregroundColor: Colors.white,
            onPressed: _showCreateOptions,
            child: const Icon(Icons.camera_alt_outlined),
          ),
        ),
        if (_busy)
          const Positioned.fill(
            child: ColoredBox(
              color: Colors.black38,
              child: Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            ),
          ),
      ],
    );
  }

  Widget _header(ThemeData theme) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                AppLocalizations.get('status') ?? 'Status',
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.search),
              onPressed: () => Navigator.pushNamed(context, '/global_search'),
            ),
            IconButton(
              icon: const Icon(Icons.more_vert),
              onPressed: _showPrivacySheet,
            ),
          ],
        ),
      );

  Widget _myRow(ThemeData theme) {
    final mine = _mine;
    final count = mine?.items.length ?? 0;
    final subtitle = mine == null
        ? 'Tap to add a status update'
        : '${_timeAgo(_dt(mine.items.last['created_at']))} • '
            '$count update${count == 1 ? '' : 's'}';

    return InkWell(
      onTap: () => mine == null ? _showCreateOptions() : _openViewer([mine], 0),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            SizedBox(
              width: 58,
              height: 58,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (mine != null)
                    CustomPaint(
                      size: const Size(58, 58),
                      painter: _SegmentRingPainter(count, false, _kAccent),
                    ),
                  _avatarOf(mine?.avatar, 'Me', 24.5),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onTap: _showCreateOptions,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: _kAccent,
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: theme.scaffoldBackgroundColor, width: 2),
                        ),
                        child: const Icon(Icons.add,
                            size: 14, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('My status',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withOpacity(0.5))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _section(
      ThemeData theme, String title, List<_StatusGroup> groups, int offset) {
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.6,
              color: theme.colorScheme.onSurface.withOpacity(0.5),
            ),
          ),
        ),
      ),
      SliverList.builder(
        itemCount: groups.length,
        itemBuilder: (_, i) => _groupTile(theme, groups[i], offset + i),
      ),
    ];
  }

  Widget _groupTile(ThemeData theme, _StatusGroup g, int index) {
    final uid = _currentUid(context) ?? '';
    final seen = _isSeen(g, uid);
    final last = g.items.last;
    return InkWell(
      onTap: () => _openViewer(_allGroups, index),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 58,
              height: 58,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size(58, 58),
                    painter:
                        _SegmentRingPainter(g.items.length, seen, _kAccent),
                  ),
                  _avatarOf(g.avatar, g.username, 24.5),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(g.username,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(_timeAgo(_dt(last['created_at'])),
                      style: TextStyle(
                          fontSize: 12.5,
                          color: theme.colorScheme.onSurface
                              .withOpacity(0.5))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _previewThumb(last),
          ],
        ),
      ),
    );
  }

  Widget _previewThumb(Map<String, dynamic> item) {
    if (item['type'] == 'text') {
      final text = (item['caption'] ?? '').toString();
      return Container(
        width: 46,
        height: 46,
        padding: const EdgeInsets.all(5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: _bgFor(item)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          text.length > 40 ? '${text.substring(0, 40)}…' : text,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
              color: Colors.white, fontSize: 8, fontWeight: FontWeight.w600),
        ),
      );
    }
    if (item['type'] == 'video') {
      return Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: Colors.black26,
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.play_circle_fill, color: Colors.white70),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        item['media_url'] as String? ?? '',
        width: 46,
        height: 46,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          width: 46,
          height: 46,
          color: Colors.white10,
          child: const Icon(Icons.image_outlined, color: Colors.white38),
        ),
      ),
    );
  }

  Widget _emptyState(ThemeData theme) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.donut_large_outlined,
                  size: 72,
                  color: theme.colorScheme.onSurface.withOpacity(0.15)),
              const SizedBox(height: 16),
              Text('No status updates',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(
                'Share photos, videos or text with your contacts. '
                'Updates disappear after 24 hours.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withOpacity(0.5)),
              ),
            ],
          ),
        ),
      );
}

// ════════════════════════════════════════════════════════════════════════════
// SEGMENTED RING (WhatsApp-style, one arc per update)
// ════════════════════════════════════════════════════════════════════════════

class _SegmentRingPainter extends CustomPainter {
  _SegmentRingPainter(this.count, this.seen, this.color);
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
    final sweep = step - gap;
    for (var i = 0; i < n; i++) {
      canvas.drawArc(rect, -math.pi / 2 + i * step + gap / 2, sweep, false, p);
    }
  }

  @override
  bool shouldRepaint(_SegmentRingPainter o) =>
      o.count != count || o.seen != seen || o.color != color;
}

// ════════════════════════════════════════════════════════════════════════════
// GALLERY PICKER (photo_manager)
// ════════════════════════════════════════════════════════════════════════════

class _GalleryPicker extends StatefulWidget {
  const _GalleryPicker();

  @override
  State<_GalleryPicker> createState() => _GalleryPickerState();
}

class _GalleryPickerState extends State<_GalleryPicker> {
  List<AssetPathEntity> _paths = [];
  AssetPathEntity? _album;
  List<AssetEntity> _assets = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final paths = await PhotoManager.getAssetPathList(
        type: RequestType.common, onlyAll: false);
    if (!mounted) return;
    _paths = paths;
    _album = paths.isEmpty ? null : paths.first;
    await _loadAssets();
  }

  Future<void> _loadAssets() async {
    final album = _album;
    if (album == null) {
      setState(() {
        _assets = [];
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    final list = await album.getAssetListPaged(page: 0, size: 200);
    if (!mounted) return;
    setState(() {
      _assets = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        _grabHandle(context),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<AssetPathEntity>(
                    value: _album,
                    items: [
                      for (final p in _paths)
                        DropdownMenuItem(value: p, child: Text(p.name)),
                    ],
                    onChanged: (p) {
                      if (p == null) return;
                      setState(() => _album = p);
                      _loadAssets();
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: _kAccent))
              : _assets.isEmpty
                  ? Center(
                      child: Text('No photos or videos',
                          style: theme.textTheme.bodyMedium))
                  : GridView.builder(
                      padding: const EdgeInsets.all(2),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 4,
                        mainAxisSpacing: 2,
                        crossAxisSpacing: 2,
                      ),
                      itemCount: _assets.length,
                      itemBuilder: (_, i) => _GalleryTile(
                        asset: _assets[i],
                        onTap: () => Navigator.pop(context, _assets[i]),
                      ),
                    ),
        ),
      ],
    );
  }
}

class _GalleryTile extends StatefulWidget {
  const _GalleryTile({required this.asset, required this.onTap});
  final AssetEntity asset;
  final VoidCallback onTap;

  @override
  State<_GalleryTile> createState() => _GalleryTileState();
}

class _GalleryTileState extends State<_GalleryTile> {
  late final Future<Uint8List?> _thumb =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize(240, 240));

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.asset.type == AssetType.video;
    return GestureDetector(
      onTap: widget.onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List?>(
            future: _thumb,
            builder: (_, s) => s.data == null
                ? const ColoredBox(color: Colors.white10)
                : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
          ),
          if (isVideo)
            Positioned(
              left: 4,
              bottom: 4,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.play_arrow, size: 14, color: Colors.white),
                  Text(
                    _fmt(widget.asset.videoDuration),
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// MEDIA EDITOR (fullscreen modal)
// ════════════════════════════════════════════════════════════════════════════

enum _EditTool { none, text, draw, filter }

class _TextOverlay {
  _TextOverlay(this.text, this.pos, this.color);
  String text;
  Offset pos;
  Color color;
}

class _Stroke {
  _Stroke(this.color, this.width) : points = [];
  final Color color;
  final double width;
  final List<Offset> points;
}

class _StrokePainter extends CustomPainter {
  _StrokePainter(this.strokes);
  final List<_Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      if (s.points.length == 1) {
        canvas.drawCircle(
            s.points.first, s.width / 2, Paint()..color = s.color);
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
  bool shouldRepaint(covariant _StrokePainter old) => true;
}

class _MediaEditorPage extends StatefulWidget {
  const _MediaEditorPage({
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
  State<_MediaEditorPage> createState() => _MediaEditorPageState();
}

class _MediaEditorPageState extends State<_MediaEditorPage> {
  static const _inks = [
    Colors.white,
    Colors.black,
    Color(0xFFE53935),
    Color(0xFFFFB300),
    Color(0xFF4FAE4F),
    Color(0xFF3390EC),
    Color(0xFFE040FB),
  ];

  static final List<(String, List<double>?)> _filters = [
    ('Original', null),
    ('Warm', [1.1, 0, 0, 0, 10, 0, 1, 0, 0, 0, 0, 0, 0.9, 0, -10, 0, 0, 0, 1, 0]),
    ('Cool', [0.9, 0, 0, 0, -5, 0, 1, 0, 0, 0, 0, 0, 1.15, 0, 12, 0, 0, 0, 1, 0]),
    ('B&W', [0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0, 0, 0, 1, 0]),
    ('Fade', [0.9, 0, 0, 0, 25, 0, 0.9, 0, 0, 25, 0, 0, 0.9, 0, 25, 0, 0, 0, 1, 0]),
    ('Vivid', [1.25, -0.1, -0.1, 0, 0, -0.1, 1.25, -0.1, 0, 0, -0.1, -0.1, 1.25, 0, 0, 0, 0, 0, 1, 0]),
  ];

  final _canvasKey = GlobalKey();
  final _captionCtrl = TextEditingController();
  final _texts = <_TextOverlay>[];
  final _strokes = <_Stroke>[];
  _Stroke? _activeStroke;
  _EditTool _tool = _EditTool.none;
  int _filter = 0;
  int _turns = 0;
  Color _ink = Colors.white;
  late Audience _audience = widget.initialAudience;
  VideoPlayerController? _vc;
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
    super.dispose();
  }

  // ── Gestures ──────────────────────────────────────────────────────────────

  void _onPanStart(DragStartDetails d) {
    if (_tool != _EditTool.draw) return;
    setState(() {
      _activeStroke = _Stroke(_ink, 5)..points.add(d.localPosition);
      _strokes.add(_activeStroke!);
    });
  }

  void _onPanUpdate(DragUpdateDetails d) {
    if (_activeStroke == null) return;
    setState(() => _activeStroke!.points.add(d.localPosition));
  }

  void _onPanEnd(DragEndDetails _) => _activeStroke = null;

  Future<void> _onTapDown(TapDownDetails d) async {
    if (_tool != _EditTool.text) return;
    final t = await _askText();
    if (t == null || t.trim().isEmpty) return;
    setState(() => _texts.add(
        _TextOverlay(t.trim(), d.localPosition - const Offset(40, 12), _ink)));
  }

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

  void _undo() => setState(() {
        if (_strokes.isNotEmpty) {
          _strokes.removeLast();
        } else if (_texts.isNotEmpty) {
          _texts.removeLast();
        }
      });

  // ── Export ────────────────────────────────────────────────────────────────

  Future<File> _bakeIfEdited() async {
    final edited = _turns != 0 ||
        _filter != 0 ||
        _texts.isNotEmpty ||
        _strokes.isNotEmpty;
    if (!edited) return widget.file;
    final boundary = _canvasKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.5);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    final dir = await Directory.systemTemp.createTemp('status_');
    return File('${dir.path}/edit_${DateTime.now().millisecondsSinceEpoch}.png')
        .writeAsBytes(bytes);
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final file = widget.isVideo ? widget.file : await _bakeIfEdited();
      if (!mounted) return;
      Navigator.pop(
        context,
        _Draft(
          type: widget.isVideo ? 'video' : 'image',
          file: file,
          caption: _captionCtrl.text.trim(),
          audience: _audience,
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Couldn't prepare this media")));
      }
    }
  }

  Future<void> _pickAudience() async {
    final a = await _chooseAudience(context, widget.uid, _audience);
    if (a != null && mounted) setState(() => _audience = a);
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                _topBar(),
                Expanded(
                    child: widget.isVideo ? _videoView() : _canvas()),
                if (!widget.isVideo) _toolPanel(),
                _bottomBar(),
              ],
            ),
          ),
          if (_busy)
            const Positioned.fill(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                    child: CircularProgressIndicator(color: Colors.white)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _topBar() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
            const Spacer(),
            if (!widget.isVideo) ...[
              IconButton(
                icon: const Icon(Icons.undo, color: Colors.white),
                onPressed: _undo,
              ),
              IconButton(
                icon: const Icon(Icons.rotate_right, color: Colors.white),
                onPressed: () => setState(() => _turns = (_turns + 1) % 4),
              ),
            ],
          ],
        ),
      );

  Widget _canvas() {
    final matrix = _filters[_filter].$2;
    Widget photo = Image.file(
      widget.file,
      fit: BoxFit.contain,
      width: double.infinity,
      height: double.infinity,
    );
    if (matrix != null) {
      photo = ColorFiltered(colorFilter: ColorFilter.matrix(matrix), child: photo);
    }
    return RepaintBoundary(
      key: _canvasKey,
      child: ColoredBox(
        color: Colors.black,
        child: RotatedBox(
          quarterTurns: _turns,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: _onTapDown,
            onPanStart: _onPanStart,
            onPanUpdate: _onPanUpdate,
            onPanEnd: _onPanEnd,
            child: Stack(
              fit: StackFit.expand,
              children: [
                photo,
                CustomPaint(painter: _StrokePainter(_strokes)),
                for (final t in _texts)
                  Positioned(
                    left: t.pos.dx,
                    top: t.pos.dy,
                    child: GestureDetector(
                      onPanUpdate: _tool == _EditTool.none
                          ? (d) => setState(() => t.pos += d.delta)
                          : null,
                      onTap: _tool == _EditTool.text
                          ? () async {
                              final v = await _askText(initial: t.text);
                              if (v != null && mounted) {
                                setState(() => t.text = v);
                              }
                            }
                          : null,
                      onLongPress: () =>
                          setState(() => _texts.remove(t)),
                      child: Text(
                        t.text,
                        style: TextStyle(
                          color: t.color,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          shadows: const [
                            Shadow(blurRadius: 6, color: Colors.black54)
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _videoView() {
    final vc = _vc;
    if (vc == null || !vc.value.isInitialized) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    return GestureDetector(
      onTap: () => vc.value.isPlaying ? vc.pause() : vc.play(),
      child: Center(
        child: AspectRatio(
          aspectRatio: vc.value.aspectRatio,
          child: VideoPlayer(vc),
        ),
      ),
    );
  }

  Widget _toolPanel() => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_tool == _EditTool.draw) _inkRow(),
          if (_tool == _EditTool.filter) _filterRow(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _toolBtn(Icons.text_fields, _EditTool.text),
              _toolBtn(Icons.brush, _EditTool.draw),
              _toolBtn(Icons.auto_awesome, _EditTool.filter),
            ],
          ),
        ],
      );

  Widget _toolBtn(IconData icon, _EditTool t) {
    final on = _tool == t;
    return IconButton(
      icon: Icon(icon, color: on ? _kAccent : Colors.white),
      onPressed: () => setState(() => _tool = on ? _EditTool.none : t),
    );
  }

  Widget _inkRow() => SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (final c in _inks)
              GestureDetector(
                onTap: () => setState(() => _ink = c),
                child: Container(
                  width: 28,
                  height: 28,
                  margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _ink == c ? Colors.white : Colors.white24,
                      width: 2,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _filterRow() => SizedBox(
        height: 44,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          itemCount: _filters.length,
          itemBuilder: (_, i) {
            final on = _filter == i;
            return GestureDetector(
              onTap: () => setState(() => _filter = i),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: on ? Colors.white : Colors.white12,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  _filters[i].$1,
                  style: TextStyle(
                    color: on ? Colors.black : Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            );
          },
        ),
      );

  Widget _bottomBar() => Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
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
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
              backgroundColor: _kAccent,
              child: IconButton(
                icon: const Icon(Icons.send, color: Colors.white, size: 20),
                onPressed: _send,
              ),
            ),
          ],
        ),
      );
}

// ════════════════════════════════════════════════════════════════════════════
// TEXT COMPOSER (fullscreen modal)
// ════════════════════════════════════════════════════════════════════════════

class _TextComposerPage extends StatefulWidget {
  const _TextComposerPage({required this.uid, required this.initialAudience});
  final String uid;
  final Audience initialAudience;

  @override
  State<_TextComposerPage> createState() => _TextComposerPageState();
}

class _TextComposerPageState extends State<_TextComposerPage> {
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
    final a = await _chooseAudience(context, widget.uid, _audience);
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
      _Draft(
        type: 'text',
        caption: text,
        bgColors: _kTextBgs[_bg].map((c) => c.value).toList(),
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
            colors: _kTextBgs[_bg],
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
                        setState(() => _font = (_font + 1) % _kFontNames.length),
                    child: Text('Aa',
                        style: _textStyleFor(_font, 22)
                            .copyWith(shadows: const [])),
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
                      style: _textStyleFor(_font, _sizeFor(text.length)),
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
                  itemCount: _kTextBgs.length,
                  itemBuilder: (_, i) => GestureDetector(
                    onTap: () => setState(() => _bg = i),
                    child: Container(
                      width: 34,
                      height: 34,
                      margin: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(colors: _kTextBgs[i]),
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
                    Text(_kFontNames[_font],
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

// ════════════════════════════════════════════════════════════════════════════
// CONTACT PICKER
// ════════════════════════════════════════════════════════════════════════════

class _ContactPickerSheet extends StatefulWidget {
  const _ContactPickerSheet({
    required this.uid,
    required this.title,
    required this.selected,
  });
  final String uid;
  final String title;
  final List<String> selected;

  @override
  State<_ContactPickerSheet> createState() => _ContactPickerSheetState();
}

class _ContactPickerSheetState extends State<_ContactPickerSheet> {
  late final Future<List<_Contact>> _contacts = _loadContacts(widget.uid);
  late final Set<String> _sel = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            _grabHandle(context),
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
              child: FutureBuilder<List<_Contact>>(
                future: _contacts,
                builder: (ctx, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(
                        child: CircularProgressIndicator(color: _kAccent));
                  }
                  final list = snap.data ?? [];
                  if (list.isEmpty) {
                    return const Center(child: Text('No contacts yet'));
                  }
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final c = list[i];
                      return CheckboxListTile(
                        value: _sel.contains(c.uid),
                        activeColor: _kAccent,
                        controlAffinity: ListTileControlAffinity.trailing,
                        secondary: _avatarOf(c.avatar, c.username, 20),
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
// PRIVACY SHEET (opened from ⋮ — status only)
// ════════════════════════════════════════════════════════════════════════════

class _PrivacySheet extends StatefulWidget {
  const _PrivacySheet({
    required this.uid,
    required this.audience,
    required this.readReceipts,
    required this.onChanged,
  });
  final String uid;
  final Audience audience;
  final bool readReceipts;
  final void Function(Audience, bool) onChanged;

  @override
  State<_PrivacySheet> createState() => _PrivacySheetState();
}

class _PrivacySheetState extends State<_PrivacySheet> {
  late Audience _a = widget.audience;
  late bool _rr = widget.readReceipts;

  Future<void> _save() => FirebaseFirestore.instance
      .collection('users')
      .doc(widget.uid)
      .set({
    'status_audience': _a.mode.key,
    'status_audience_ids': _a.ids,
    'status_read_receipts': _rr,
  }, SetOptions(merge: true));

  Future<void> _setMode(AudienceMode m) async {
    List<String> ids = const [];
    if (m != AudienceMode.contacts) {
      final picked = await _pickContacts(
          context, widget.uid, m.label, _a.mode == m ? _a.ids : const []);
      if (picked == null) return;
      ids = picked;
    }
    setState(() => _a = Audience(m, ids));
    widget.onChanged(_a, _rr);
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.6,
      color: theme.colorScheme.onSurface.withOpacity(0.5),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _grabHandle(context),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Text('Status privacy',
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
              child: Text('WHO CAN SEE MY UPDATES', style: label),
            ),
            for (final m in AudienceMode.values)
              ListTile(
                leading: Icon(m.icon, color: _kAccent),
                title: Text(m.label),
                subtitle: m == _a.mode && m != AudienceMode.contacts
                    ? Text('${_a.ids.length} selected')
                    : null,
                trailing: m == _a.mode
                    ? const Icon(Icons.check_circle, color: _kAccent)
                    : null,
                onTap: () => _setMode(m),
              ),
            const Divider(),
            SwitchListTile(
              value: _rr,
              activeColor: _kAccent,
              title: const Text('Read receipts'),
              subtitle: const Text(
                  "If off, people won't see when you view their updates."),
              onChanged: (v) {
                setState(() => _rr = v);
                widget.onChanged(_a, _rr);
                _save();
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text(
                'Updates disappear after 24 hours. Only the people you choose '
                'can see them.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// STATUS VIEWER (stories-style, swipe between people)
// ════════════════════════════════════════════════════════════════════════════

class _StatusViewer extends StatefulWidget {
  const _StatusViewer({
    required this.groups,
    required this.initialIndex,
    required this.uid,
    required this.readReceipts,
    required this.onSeen,
    required this.onChanged,
  });
  final List<_StatusGroup> groups;
  final int initialIndex;
  final String uid;
  final bool readReceipts;
  final void Function(String id) onSeen;
  final VoidCallback onChanged;

  @override
  State<_StatusViewer> createState() => _StatusViewerState();
}

class _StatusViewerState extends State<_StatusViewer>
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
  VideoPlayerController? _video;
  late int _gi = widget.initialIndex;
  int _si = 0;
  int _token = 0;
  bool _paused = false;

  _StatusGroup get _group => widget.groups[_gi];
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
    if (mounted) setState(() {});
  }

  void _resume() {
    if (!_paused || _replyFocus.hasFocus) return;
    _paused = false;
    _video?.play();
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
    await StatusService.replyToStatus(id, widget.uid, text);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Reply sent')));
    }
  }

  Future<void> _showViewers() async {
    _pause();
    final views = await StatusService.getViews(_item['id'] as String);
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1F1F1F),
      shape: _sheetShape,
      builder: (_) => _ViewersSheet(views: views),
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
            child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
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
      content = _videoBody();
    } else {
      content = Image.network(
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

  Widget _textBody(Map<String, dynamic> item) {
    final text = (item['caption'] ?? '').toString();
    return Container(
      padding: const EdgeInsets.all(28),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: _bgFor(item),
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: _textStyleFor(
            ((item['font_style'] ?? 0) as num).toInt(), _sizeFor(text.length)),
      ),
    );
  }

  Widget _videoBody() {
    final vc = _video;
    if (vc == null || !vc.value.isInitialized) {
      return const Center(
          child: CircularProgressIndicator(color: Colors.white));
    }
    return Center(
      child: AspectRatio(
        aspectRatio: vc.value.aspectRatio,
        child: VideoPlayer(vc),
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
                  builder: (_, __) => _bar(
                      i < _si ? 1 : (i == _si ? _progress.value : 0)),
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

  Widget _header(_StatusGroup g, Map<String, dynamic> item) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
      child: Row(
        children: [
          _avatarOf(g.avatar, g.username, 18),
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
                  _timeAgo(_dt(item['created_at'])),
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

  Widget _footer(_StatusGroup g, Map<String, dynamic> item) {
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Row(
        children: [
          Expanded(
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

class _ViewersSheet extends StatelessWidget {
  const _ViewersSheet({required this.views});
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
            _grabHandle(context),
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
                          leading: _avatarOf(
                              v['avatar_url'] as String?,
                              (v['username'] ?? '?').toString(),
                              20),
                          title: Text(
                            (v['username'] ?? 'Unknown').toString(),
                            style: const TextStyle(color: Colors.white),
                          ),
                          subtitle: Text(
                            when is Timestamp
                                ? _timeAgo(when.toDate())
                                : '',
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
