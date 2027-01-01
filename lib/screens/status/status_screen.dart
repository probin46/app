import 'dart:async';
import 'dart:typed_data';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../services/app_localizations.dart';
import '../../services/status_service.dart';
import '../../services/premium_access.dart';
import '../../services/app_remote_config_service.dart';
import '../../utils/luma_toast.dart';
import '../../utils/verified_badge.dart';
import 'status_editor.dart';
import 'status_shared.dart';
import 'status_viewer.dart';

/// Same user lookup the chat screen uses (works for mock / phone logins too).
String? _resolveUid(BuildContext context) {
  try {
    final a = Provider.of<LumaAuthProvider>(context, listen: false);
    final u = a.user?.uid ?? a.mockUserId;
    if (u != null && u.toString().isNotEmpty) return u.toString();
  } catch (_) {}
  return FirebaseAuth.instance.currentUser?.uid;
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
  StatusGroup? _mine;
  List<StatusGroup> _recent = [];
  List<StatusGroup> _viewed = [];
  final Set<String> _seenIds = {};
  bool _loading = true;
  bool _busy = false;
  bool _searching = false;
  bool _readReceipts = true;
  String _query = '';
  final _searchCtrl = TextEditingController();
  StreamSubscription? _liveSub;
  Timer? _liveDebounce;
  Audience _defaultAudience = const Audience(AudienceMode.contacts);

  List<StatusGroup> get _allGroups => [..._recent, ..._viewed];

  List<StatusGroup> get _shownAll {
    if (_query.isEmpty) return _allGroups;
    final q = _query.toLowerCase();
    return _allGroups.where((g) {
      if (g.username.toLowerCase().contains(q)) return true;
      return g.items
          .any((s) => (s['caption'] ?? '').toString().toLowerCase().contains(q));
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    unawaited(StatusService.deleteExpiredStatuses());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPrefs();
      _loadAll();
      // Reload automatically when anyone posts / deletes a status.
      var first = true;
      _liveSub = StatusService.watchRecent().listen((_) {
        if (first) {
          first = false;
          return;
        }
        _liveDebounce?.cancel();
        _liveDebounce = Timer(const Duration(milliseconds: 600), () {
          if (mounted) _loadAll();
        });
      }, onError: (_) {});
    });
  }

  @override
  void dispose() {
    _liveSub?.cancel();
    _liveDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Widget _officialStatusTile(ThemeData theme, Map<String, dynamic> item) {
    final body = (item['body'] ?? '').toString();
    final rawTime = item['published_at'] ?? item['created_at'];
    final time = rawTime is Timestamp ? timeAgo(rawTime.toDate()) : 'Just now';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: const LinearGradient(
          colors: [Color(0xFF182D49), Color(0xFF242044)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: const Color(0xFF4779B8).withOpacity(0.55)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFF4B83C5).withOpacity(0.2),
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(Icons.campaign_rounded, color: Color(0xFF9CCBFF)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Expanded(child: Text('Luma Official',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                  const Icon(Icons.verified_rounded, color: Color(0xFF80B9FF), size: 16),
                ]),
                const SizedBox(height: 3),
                Text(time, style: TextStyle(
                  fontSize: 11, color: theme.colorScheme.onSurface.withOpacity(0.55))),
                const SizedBox(height: 9),
                Text(body, style: const TextStyle(fontSize: 13, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Data ──────────────────────────────────────────────────────────────────

  Future<void> _loadPrefs() async {
    final uid = _resolveUid(context);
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
    final uid = _resolveUid(context);
    if (uid == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final mineRaw = List<Map<String, dynamic>>.from(
              await StatusService.getMyStatuses(uid))
          .where((s) => !isExpired(s))
          .toList();
      final othersRaw = List<Map<String, dynamic>>.from(
              await StatusService.getContactStatuses(uid))
          .where((s) =>
              !isExpired(s) && s['user_id'] != uid && visibleTo(s, uid))
          .toList();
      final profile = (await FirebaseFirestore.instance
                  .collection('users')
                  .doc(uid)
                  .get())
              .data() ??
          {};

      final mineGroups = buildGroups(mineRaw,
          isMine: true, avatar: profile['avatar_url'] as String?);
      final others = buildGroups(othersRaw, isMine: false);

      final recent = <StatusGroup>[];
      final viewed = <StatusGroup>[];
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
    } catch (e) {
      debugPrint('[STATUS] load failed: $e');
      if (mounted) setState(() => _loading = false);
      StatusToast.error(context, 'Could not load statuses: $e'); // ✅ Using LumaToast
    }
  }

  bool _isSeen(StatusGroup g, String uid) => g.items.every((s) =>
      _seenIds.contains(s['id']) ||
      ((s['viewed_by'] as List?)?.contains(uid) ?? false));

  Future<void> _publish(Draft d) async {
    final remote = Provider.of<AppRemoteConfigService>(context, listen: false);
    if ((d.file != null || d.music != null) &&
        !remote.featureAllowed('media_uploads_enabled')) {
      StatusToast.warning(context, 'Media uploads are temporarily disabled by Luma.');
      return;
    }
    final uid = _resolveUid(context);
    if (d.music != null) {
      if (uid == null) return;
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      final premium = await hasVerifiedPremiumForCurrentUser(userDoc.data());
      if (!premium || userDoc.data()?['premium_stories_enabled'] != true) {
        StatusToast.warning(context, 'Enable Premium Stories to add music to your status.');
        return;
      }
    }
    if (uid == null) return;
    setState(() => _busy = true);
    try {
      String? url;
      String? publicId;
      if (d.file != null) {
        final up = await StatusService.uploadStatusMedia(d.file!, uid, d.type);
        url = up['url'];
        publicId = up['public_id'];
      }
      String? musicUrl;
      String? musicId;
      if (d.music != null) {
        final up =
            await StatusService.uploadStatusMedia(d.music!, uid, 'audio');
        musicUrl = up['url'];
        musicId = up['public_id'];
      }
      await StatusService.createStatus(
        userId: uid,
        type: d.type,
        mediaUrl: url,
        cloudinaryPublicId: publicId,
        caption: d.caption,
        bgColors: d.bgColors,
        fontStyle: d.fontStyle,
        overlays: d.overlays ?? const [],
        musicUrl: musicUrl,
        musicTitle: d.musicTitle,
        musicPublicId: musicId,
        audience: uid == (remote.officialStatusAccountUid ?? StatusService.officialAccountId) ? 'all' : d.audience.mode.key,
        audienceIds: d.audience.ids,
      );
      await _loadAll();
      if (mounted) StatusToast.success(context, 'Status posted successfully!'); // ✅
    } catch (e) {
      debugPrint('[STATUS] publish failed: $e');
      if (mounted) StatusToast.error(context, "Couldn't post: $e"); // ✅
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Navigation ────────────────────────────────────────────────────────────

  void _openViewer(List<StatusGroup> list, StatusGroup g) {
    final uid = _resolveUid(context);
    final index = list.indexOf(g);
    if (uid == null || index < 0) return;
    Navigator.push(
      context,
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, __, ___) => StatusViewer(
          groups: list,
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
      backgroundColor: sheetBg(context),
      shape: sheetShape,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              grabHandle(ctx),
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
              backgroundColor: kAccent.withOpacity(0.15),
              child: Icon(icon, color: kAccent, size: 26),
            ),
            const SizedBox(height: 8),
            Text(label,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  void _showPrivacySheet() {
    final uid = _resolveUid(context);
    if (uid == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg(context),
      shape: sheetShape,
      builder: (_) => PrivacySheet(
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
      StatusToast.warning(context, 'Allow photo access to pick media'); // ✅
      return;
    }
    if (!mounted) return;
    final h = MediaQuery.of(context).size.height * 0.9;
    final asset = await showModalBottomSheet<AssetEntity>(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg(context),
      shape: sheetShape,
      builder: (_) => SizedBox(height: h, child: const GalleryPicker()),
    );
    if (asset == null) return;
    final isVideo = asset.type == AssetType.video;
    if (isVideo && asset.videoDuration.inSeconds > 60) {
      StatusToast.warning(context, 'Videos must be 60 seconds or shorter'); // ✅
      return;
    }
    final file = await asset.file;
    if (file == null) {
      StatusToast.error(context, "Couldn't open that file"); // ✅
      return;
    }
    if (!mounted) return;
    await _editAndPost(file, isVideo: isVideo);
  }

  Future<void> _editAndPost(File file, {required bool isVideo}) async {
    final uid = _resolveUid(context);
    if (uid == null) return;
    final draft = await Navigator.push<Draft>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MediaEditorPage(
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
    final uid = _resolveUid(context);
    if (uid == null) return;
    final draft = await Navigator.push<Draft>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => TextComposerPage(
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
    final officialStatuses = context.watch<AppRemoteConfigService>().officialStatuses;
    final searching = _searching && _query.isNotEmpty;
    final shown = _shownAll;
    final empty = _mine == null && _allGroups.isEmpty;

    return Stack(
      children: [
        Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          body: SafeArea(
            bottom: false,
            child: RefreshIndicator(
              onRefresh: _loadAll,
              color: kAccent,
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(child: _header(theme)),
                  if (!_searching)
                    SliverToBoxAdapter(child: _myRow(theme)),
                  if (!_searching && officialStatuses.isNotEmpty) ...[
                    _sliverLabel(theme, 'Luma Official'),
                    SliverList.builder(
                      itemCount: officialStatuses.length,
                      itemBuilder: (_, i) => _officialStatusTile(theme, officialStatuses[i]),
                    ),
                  ],
                  if (searching) ...[
                    if (shown.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Text('No updates match "$_query"',
                              style: theme.textTheme.bodyMedium),
                        ),
                      )
                    else ...[
                      _sliverLabel(theme, 'Results'),
                      SliverList.builder(
                        itemCount: shown.length,
                        itemBuilder: (_, i) =>
                            _groupTile(theme, shown[i], shown),
                      ),
                    ],
                  ] else ...[
                    if (_recent.isNotEmpty) ...[
                      _sliverLabel(theme, 'Recent updates'),
                      SliverList.builder(
                        itemCount: _recent.length,
                        itemBuilder: (_, i) =>
                            _groupTile(theme, _recent[i], _allGroups),
                      ),
                    ],
                    if (_viewed.isNotEmpty) ...[
                      _sliverLabel(theme, 'Viewed updates'),
                      SliverList.builder(
                        itemCount: _viewed.length,
                        itemBuilder: (_, i) =>
                            _groupTile(theme, _viewed[i], _allGroups),
                      ),
                    ],
                    if (empty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _loading
                            ? const Center(
                                child:
                                    CircularProgressIndicator(color: kAccent))
                            : _emptyState(theme),
                      ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 96)),
                ],
              ),
            ),
          ),
          floatingActionButton: FloatingActionButton(
            backgroundColor: kAccent,
            foregroundColor: Colors.white,
            onPressed: context.watch<AppRemoteConfigService>().featureAllowed('status_enabled') && !context.watch<AppRemoteConfigService>().isBanned ? _showCreateOptions : null,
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

  Widget _sliverLabel(ThemeData theme, String text) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(
            text.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.6,
              color: theme.colorScheme.onSurface.withOpacity(0.5),
            ),
          ),
        ),
      );

  Widget _header(ThemeData theme) {
    if (_searching) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 8, 4),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () {
                _searchCtrl.clear();
                setState(() {
                  _searching = false;
                  _query = '';
                });
              },
            ),
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (v) => setState(() => _query = v.trim()),
                decoration: const InputDecoration(
                  hintText: 'Search by name or caption',
                  border: InputBorder.none,
                ),
              ),
            ),
            if (_query.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _query = '');
                },
              ),
          ],
        ),
      );
    }
    return Padding(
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
            onPressed: () => setState(() => _searching = true),
          ),
          IconButton(
            icon: const Icon(Icons.more_vert),
            onPressed: _showPrivacySheet,
          ),
        ],
      ),
    );
  }

  Widget _myRow(ThemeData theme) {
    final mine = _mine;
    final count = mine?.items.length ?? 0;
    final subtitle = mine == null
        ? 'Tap to add a status update'
        : '${timeAgo(dt(mine.items.last['created_at']))} • '
            '$count update${count == 1 ? '' : 's'}';

    return InkWell(
      onTap: () {
        if (mine == null) {
          _showCreateOptions();
        } else {
          _openViewer([mine], mine);
        }
      },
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
                      painter: SegmentRingPainter(count, false, kAccent),
                    ),
                  avatarOf(mine?.avatar, 'Me', 24.5),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onTap: _showCreateOptions,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: kAccent,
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
                      style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600, fontSize: 15)),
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

  Widget _groupTile(ThemeData theme, StatusGroup g, List<StatusGroup> list) {
    final uid = _resolveUid(context) ?? '';
    final seen = _isSeen(g, uid);
    final last = g.items.last;
    return InkWell(
      onTap: () => _openViewer(list, g),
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
                        SegmentRingPainter(g.items.length, seen, kAccent),
                  ),
                  avatarOf(g.avatar, g.username, 24.5),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  VerifiedUsername(
                    username: g.username,
                    email: g.email,
                    verified: g.verified,
                    badgeStyle: g.badgeStyle,
                    badgeSize: 14,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(timeAgo(dt(last['created_at'])),
                      style: TextStyle(
                          fontSize: 12.5,
                          color: theme.colorScheme.onSurface.withOpacity(0.5))),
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
          gradient: LinearGradient(colors: bgFor(item)),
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
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () => _showCreateOptions(),
                icon: const Icon(Icons.add_a_photo_outlined),
                label: const Text('Add status'),
                style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: Colors.white),
              ),
            ],
          ),
        ),
      );
}

// ════════════════════════════════════════════════════════════════════════════
// GALLERY PICKER
// ════════════════════════════════════════════════════════════════════════════

class GalleryPicker extends StatefulWidget {
  const GalleryPicker({super.key});

  @override
  State<GalleryPicker> createState() => _GalleryPickerState();
}

class _GalleryPickerState extends State<GalleryPicker> {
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
    return Column(
      children: [
        grabHandle(context),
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
              ? const Center(child: CircularProgressIndicator(color: kAccent))
              : _assets.isEmpty
                  ? const Center(child: Text('No photos or videos'))
                  : GridView.builder(
                      padding: const EdgeInsets.all(2),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 4,
                        mainAxisSpacing: 2,
                        crossAxisSpacing: 2,
                      ),
                      itemCount: _assets.length,
                      itemBuilder: (_, i) => GalleryTile(
                        asset: _assets[i],
                        onTap: () => Navigator.pop(context, _assets[i]),
                      ),
                    ),
        ),
      ],
    );
  }
}

class GalleryTile extends StatefulWidget {
  const GalleryTile({super.key, required this.asset, required this.onTap});
  final AssetEntity asset;
  final VoidCallback onTap;

  @override
  State<GalleryTile> createState() => _GalleryTileState();
}

class _GalleryTileState extends State<GalleryTile> {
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
                    fmtDuration(widget.asset.videoDuration),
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
// PRIVACY SHEET (opened from the ⋮ menu)
// ════════════════════════════════════════════════════════════════════════════

class PrivacySheet extends StatefulWidget {
  const PrivacySheet({
    super.key,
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
  State<PrivacySheet> createState() => _PrivacySheetState();
}

class _PrivacySheetState extends State<PrivacySheet> {
  late Audience _a = widget.audience;
  late bool _rr = widget.readReceipts;
  List<Map<String, dynamic>> _contacts = [];
  bool _loadingContacts = false;

  @override
  void initState() {
    super.initState();
    _fetchContacts();
  }

  Future<void> _fetchContacts() async {
    setState(() => _loadingContacts = true);
    try {
      // ✅ Uses the new method from StatusService
      final list = await StatusService.getMyContacts(widget.uid);
      if (mounted) {
        setState(() {
          _contacts = list;
          _loadingContacts = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadingContacts = false);
    }
  }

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
      // ✅ Show a custom picker using the loaded contacts
      final picked = await _showContactPicker(m.label, _a.mode == m ? _a.ids : const []);
      if (picked == null) return;
      ids = picked;
    }
    setState(() => _a = Audience(m, ids));
    widget.onChanged(_a, _rr);
    await _save();
  }

  Future<List<String>?> _showContactPicker(String title, List<String> initialSelected) async {
    if (_loadingContacts) {
      StatusToast.info(context, 'Loading contacts...');
      return null;
    }
    if (_contacts.isEmpty) {
      StatusToast.warning(context, 'No Luma contacts found. Add contacts first.');
      return null;
    }

    final Set<String> selected = {...initialSelected};

    return showDialog<List<String>>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(title),
              content: SizedBox(
                width: double.maxFinite,
                height: 400,
                child: ListView.builder(
                  itemCount: _contacts.length,
                  itemBuilder: (_, i) {
                    final c = _contacts[i];
                    final id = c['id'] as String;
                    final isSelected = selected.contains(id);
                    return CheckboxListTile(
                      title: Text(c['name']),
                      value: isSelected,
                      activeColor: kAccent,
                      onChanged: (val) {
                        setDialogState(() {
                          if (val == true) {
                            selected.add(id);
                          } else {
                            selected.remove(id);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, selected.toList()),
                  child: const Text('Done', style: TextStyle(color: kAccent, fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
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
            grabHandle(context),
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
                leading: Icon(m.icon, color: kAccent),
                title: Text(m.label),
                subtitle: m == _a.mode && m != AudienceMode.contacts
                    ? Text('${_a.ids.length} selected')
                    : null,
                trailing: m == _a.mode
                    ? const Icon(Icons.check_circle, color: kAccent)
                    : null,
                onTap: () => _setMode(m),
              ),
            const Divider(),
            SwitchListTile(
              value: _rr,
              activeColor: kAccent,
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


// Status feedback delegates to the app-wide Luma toast.
class StatusToast {
  static void success(BuildContext context, String message) => LumaToast.success(context, message);
  static void error(BuildContext context, String message) => LumaToast.error(context, message);
  static void warning(BuildContext context, String message) => LumaToast.warning(context, message);
  static void info(BuildContext context, String message) => LumaToast.info(context, message);
}
