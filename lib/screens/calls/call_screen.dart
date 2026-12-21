import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart' show AuraAuthProvider;
import '../../services/call_notification_service.dart';
import '../../services/call_server.dart';
import '../../services/call_service.dart';
import '../../services/call_signaling_service.dart';
import '../../utils/luma_toast.dart';

const Color _kAccent = Color(0xFF3390EC);
const Color _kDarkBg = Color(0xFF0E1621);
const Color _kDockBg = Color(0xFF182533);
const Color _kCircleBg = Color(0xFF243447);

class CallScreen extends StatefulWidget {
  static final ValueNotifier<Map<String, dynamic>?> minimizedCall = ValueNotifier(null);
  final String? targetUserId;
  final String? targetUserName;
  final String? targetUserAvatar;
  final bool? isVideoCall;
  final CallSignal? incomingSignal;
  final String? channelName;
  final bool showOptions;

  /// Opened from the notification's Accept button: answer as soon as the screen is up.
  final bool autoAccept;

  const CallScreen.pick({super.key})
      : targetUserId = null,
        targetUserName = null,
        targetUserAvatar = null,
        isVideoCall = null,
        incomingSignal = null,
        channelName = null,
        autoAccept = false,
        showOptions = false;

  const CallScreen.options({super.key})
      : targetUserId = null,
        targetUserName = null,
        targetUserAvatar = null,
        isVideoCall = null,
        incomingSignal = null,
        channelName = null,
        autoAccept = false,
        showOptions = true;

  const CallScreen.outgoing({
    super.key,
    required this.targetUserId,
    required this.targetUserName,
    this.targetUserAvatar,
    required this.isVideoCall,
  })  : incomingSignal = null,
        channelName = null,
        autoAccept = false,
        showOptions = false;

  const CallScreen.incoming({
    super.key,
    required this.incomingSignal,
    this.autoAccept = false,
  })  : targetUserId = null,
        targetUserName = null,
        targetUserAvatar = null,
        isVideoCall = null,
        channelName = null,
        showOptions = false;

  const CallScreen.active({
    super.key,
    required this.channelName,
    required this.isVideoCall,
    required this.targetUserId,
    required this.targetUserName,
  })  : targetUserAvatar = null,
        incomingSignal = null,
        autoAccept = false,
        showOptions = false;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

/// Where the call is, as the user sees it:
/// Calling → Ringing → Connecting → 00:00 (connected) → Call ended
enum _Phase { calling, ringing, connecting, connected, ended }

const List<List<Color>> _kGradients = [
  [Color(0xFF1B3A5C), Color(0xFF0E1621)],
  [Color(0xFF3B2A5E), Color(0xFF12101F)],
  [Color(0xFF14504A), Color(0xFF0A1A1A)],
  [Color(0xFF5C2A3A), Color(0xFF1A0E14)],
  [Color(0xFF3F4A1E), Color(0xFF12140A)],
];

class _CallScreenState extends State<CallScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  CallState _callState = CallState.list;
  List<Map<String, dynamic>> _users = [];
  bool _loading = true;

  // ── call identity ──
  String? _callId;
  String? _channelName;
  String? _myId;
  String? _peerId;
  String _peerName = 'Unknown';
  String? _peerAvatar;
  ImageProvider? _peerImage;
  bool _isCaller = false;
  bool _isGroup = false;

  // ── call progress ──
  _Phase _phase = _Phase.calling;
  String? _endedReason;
  bool _ending = false;
  bool _engineReleased = false;
  bool _reconnecting = false;
  bool _closed = false;
  bool _isMinimized = false;
  Route<dynamic>? _callRoute;
  bool _tokenFailed = false;
  String? _tokenError; // why the token could not be fetched
  String? _serverHint; // "Waking up the call server…"
  bool _poorNetwork = false;
  String? _endedDetail; // technical reason shown under "Couldn't connect"
  String? _lastAgoraError;
  int _dots = 0;

  Timer? _timeoutTimer; // ringing timeout (caller)
  Timer? _connectTimer; // "accepted but never connected" timeout
  Timer? _durationTimer;
  Timer? _dotsTimer;
  Timer? _hideControlsTimer;
  StreamSubscription<CallSignal>? _signalSub;
  StreamSubscription<String>? _acceptSub;
  late final AnimationController _pulse;

  // ── Agora ──
  RtcEngine? _engine;
  bool _localUserJoined = false;
  final Set<int> _remoteUids = {};
  bool _initialized = false;
  bool _muted = false;
  bool _cameraOff = false;
  bool _speakerOn = false;
  bool _isVideoActive = false;
  bool _isScreenSharing = false;
  bool _remoteMuted = false;
  bool _remoteVideoOn = false;

  int _callDurationSeconds = 0;

  // ── video UI ──
  bool _controlsVisible = true;
  bool _swapped = false;
  Offset? _pip;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _callRoute = ModalRoute.of(context);
    });
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))
      ..repeat();
    CallServer.warmUp();

    if (widget.showOptions) {
      _callState = CallState.options;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showCallOptions());
    } else if (widget.incomingSignal != null) {
      final s = widget.incomingSignal!;
      _callState = CallState.incoming;
      _peerId = s.callerId;
      _peerName = s.callerName ?? s.callerId ?? 'Unknown';
      _callId = s.callId;
      _setPeerAvatar(s.callerAvatar);
      _startDotsTimer();
      _listenForSignals();
      _startIncomingCallTimer();
      // "Accept" pressed on the notification while this screen is already open
      _acceptSub = CallNotificationService.acceptRequests.listen((id) {
        if (id == _callId) _acceptCall();
      });
      if (widget.autoAccept) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _acceptCall());
      }
    } else if (widget.targetUserId != null && widget.channelName == null) {
      _callState = CallState.outgoing;
      _isCaller = true;
      _peerId = widget.targetUserId;
      _peerName = widget.targetUserName ?? 'Unknown';
      _setPeerAvatar(widget.targetUserAvatar);
      _isVideoActive = widget.isVideoCall ?? false;
      _speakerOn = _isVideoActive;
      _loadPeerProfile();
      _startOutgoingCall();
    } else if (widget.channelName != null) {
      _callState = CallState.active;
      _channelName = widget.channelName;
      _peerId = widget.targetUserId;
      _peerName = widget.targetUserName ?? 'Unknown';
      _isGroup = widget.targetUserId == 'group_call' || widget.targetUserId == 'unknown';
      _isVideoActive = widget.isVideoCall ?? false;
      _speakerOn = _isVideoActive;
      _phase = _Phase.connecting;
      _startDotsTimer();
      if (!_isGroup) _startConnectTimeout(90);
      _loadPeerProfile();
      unawaited(_initAgora());
    } else {
      _loadChatUsers();
    }
  }

  String get _displayName => _isGroup ? 'Group Call' : _peerName;

  void _setPeerAvatar(String? raw) {
    _peerAvatar = raw;
    _peerImage = _avatarProvider(raw);
  }

  ImageProvider? _avatarProvider(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final lower = raw.toLowerCase().split('?').first;
    // Video avatars can't be drawn as an image
    if (lower.endsWith('.mp4') || lower.endsWith('.mov') || lower.endsWith('.webm')) return null;
    if (raw.startsWith('http')) return NetworkImage(raw);
    try {
      final b64 = raw.contains(',') ? raw.split(',').last : raw;
      return MemoryImage(base64Decode(b64));
    } catch (_) {
      return null;
    }
  }

  /// Calls started from a chat or from "accept" only know the id, so fetch the photo.
  Future<void> _loadPeerProfile() async {
    final id = _peerId;
    if (id == null || _isGroup || _peerImage != null) return;
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(id).get();
      final d = doc.data();
      if (d == null || !mounted) return;
      setState(() {
        _setPeerAvatar((d['avatar_url'] ?? d['avatar_base64']) as String?);
        if (_peerName == 'Unknown') {
          _peerName = (d['username'] ?? d['display_name'] ?? 'Unknown').toString();
        }
      });
    } catch (_) {}
  }

  // ═══════════════════════════════════════════════════════════════════════
  // OPTIONS & LIST (Luma styled)
  // ═══════════════════════════════════════════════════════════════════════
  void _showCallOptions() {
    final callCode = (Random.secure().nextInt(900000) + 100000).toString();
    final joinLink = 'https://luma-chat-web-telex5.vercel.app/?join=$callCode';
    showModalBottomSheet(
      context: context,
      backgroundColor: _kDockBg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => Container(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.05),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _kAccent.withOpacity(0.3)),
              ),
              child: Column(
                children: [
                  Text('Share this code to join',
                      style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 13)),
                  const SizedBox(height: 8),
                  SelectableText(callCode,
                      style: const TextStyle(
                        color: _kAccent,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                      )),
                  const SizedBox(height: 10),
                  SelectableText(joinLink,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => Clipboard.setData(ClipboardData(text: joinLink)),
                        icon: const Icon(Icons.link, size: 16),
                        label: const Text('Copy link'),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        onPressed: () => Share.share(
                          'Join my Luma Chat call. Code: $callCode\n$joinLink',
                          subject: 'Join my Luma Chat call',
                        ),
                        icon: const Icon(Icons.share, size: 16),
                        label: const Text('Share'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),
            _buildOptionTile(
              icon: Icons.contacts,
              label: 'Call from Contacts',
              onTap: () {
                Navigator.pop(context);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const CallScreen.pick()),
                );
              },
            ),
            const SizedBox(height: 12),
            _buildOptionTile(
              icon: Icons.call,
              label: 'Start Voice Call',
              color: Colors.green,
              onTap: () {
                Navigator.pop(context);
                _startGroupCall(callCode, false);
              },
            ),
            const SizedBox(height: 12),
            _buildOptionTile(
              icon: Icons.videocam,
              label: 'Start Video Call',
              color: _kAccent,
              onTap: () {
                Navigator.pop(context);
                _startGroupCall(callCode, true);
              },
            ),
            const SizedBox(height: 12),
            _buildOptionTile(
              icon: Icons.dialpad,
              label: 'Join by Code',
              color: Colors.orange,
              onTap: () {
                Navigator.pop(context);
                _showJoinByCodeDialog();
              },
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildOptionTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color color = _kAccent,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withOpacity(0.3)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: color.withOpacity(0.2), shape: BoxShape.circle),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(label,
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w500)),
            ),
            Icon(Icons.arrow_forward_ios, color: Colors.white.withOpacity(0.3), size: 16),
          ],
        ),
      ),
    );
  }

  void _startGroupCall(String code, bool isVideo) {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen.active(
          channelName: code,
          isVideoCall: isVideo,
          targetUserId: 'group_call',
          targetUserName: 'Group Call',
        ),
      ),
    );
  }

  void _showJoinByCodeDialog() {
    final codeController = TextEditingController();
    bool isVideo = false;
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: _kDockBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: const Text('Join Call by Code',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: codeController,
                  style: const TextStyle(color: Colors.white, fontSize: 18, letterSpacing: 4),
                  textAlign: TextAlign.center,
                  decoration: InputDecoration(
                    hintText: 'ENTER CODE',
                    hintStyle: TextStyle(color: Colors.white.withOpacity(0.2), letterSpacing: 4),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.05),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  ),
                  textCapitalization: TextCapitalization.characters,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setDialogState(() => isVideo = false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            color: !isVideo ? _kAccent.withOpacity(0.3) : Colors.white.withOpacity(0.05),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: !isVideo ? _kAccent : Colors.white.withOpacity(0.1)),
                          ),
                          child: Column(children: [
                            Icon(Icons.call, color: !isVideo ? _kAccent : Colors.white54),
                            const SizedBox(height: 4),
                            Text('Voice',
                                style: TextStyle(
                                    color: !isVideo ? _kAccent : Colors.white54, fontSize: 12)),
                          ]),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setDialogState(() => isVideo = true),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            color: isVideo ? _kAccent.withOpacity(0.3) : Colors.white.withOpacity(0.05),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: isVideo ? _kAccent : Colors.white.withOpacity(0.1)),
                          ),
                          child: Column(children: [
                            Icon(Icons.videocam, color: isVideo ? _kAccent : Colors.white54),
                            const SizedBox(height: 4),
                            Text('Video',
                                style: TextStyle(
                                    color: isVideo ? _kAccent : Colors.white54, fontSize: 12)),
                          ]),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('Cancel', style: TextStyle(color: Colors.white.withOpacity(0.5))),
              ),
              ElevatedButton(
                onPressed: () {
                  final code = codeController.text.trim();
                  if (!RegExp(r'^\d{6}$').hasMatch(code)) {
                    LumaToast.warning(context, 'Enter the 6-digit call code');
                    return;
                  }
                  Navigator.pop(context);
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CallScreen.active(
                        channelName: code,
                        isVideoCall: isVideo,
                        targetUserId: 'unknown',
                        targetUserName: 'Call Room',
                      ),
                    ),
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kAccent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Join', style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _loadChatUsers() async {
    final authProvider = Provider.of<AuraAuthProvider>(context, listen: false);
    final currentUserId = authProvider.currentUserId;
    if (currentUserId == null) {
      setState(() => _loading = false);
      return;
    }

    try {
      final chatsSnapshot = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: currentUserId)
          .get();

      final Set<String> chatUserIds = {};
      for (final chat in chatsSnapshot.docs) {
        final participants = List<String>.from(chat.data()['participants'] ?? []);
        for (final pid in participants) {
          if (pid != currentUserId) chatUserIds.add(pid);
        }
      }

      if (chatUserIds.isEmpty) {
        setState(() => _loading = false);
        return;
      }

      final List<Map<String, dynamic>> users = [];
      final ids = chatUserIds.toList();
      for (int i = 0; i < ids.length; i += 10) {
        final batch = ids.sublist(i, i + 10 > ids.length ? ids.length : i + 10);
        final profiles = await FirebaseFirestore.instance
            .collection('users')
            .where(FieldPath.documentId, whereIn: batch)
            .get();

        users.addAll(profiles.docs.map((doc) {
          final data = doc.data();
          return {
            'id': doc.id,
            'username': data['username'] ?? data['display_name'] ?? data['displayName'] ?? data['name'] ?? 'Unknown',
            'avatar_url': data['avatar_url'] ?? data['avatar_base64'],
            'bio': data['bio'] ?? '',
            'status': data['status'] ?? 'offline',
            ...data,
          };
        }));
      }

      setState(() {
        _users = users;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Error loading chat users: $e');
      setState(() => _loading = false);
    }
  }

  void _startCall(Map<String, dynamic> user, bool isVideo) {
    final name = user['username'] ?? user['display_name'] ?? user['name'] ?? 'Unknown';
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen.outgoing(
          targetUserId: user['id'],
          targetUserName: name,
          targetUserAvatar: user['avatar_url'],
          isVideoCall: isVideo,
        ),
      ),
    );
  }

  void _viewProfile(Map<String, dynamic> user) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kDockBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => _buildProfileSheet(user),
    );
  }

  Widget _buildProfileSheet(Map<String, dynamic> user) {
    final name = user['username'] ?? user['display_name'] ?? user['name'] ?? 'Unknown';
    return Container(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              image: user['avatar_url'] != null
                  ? DecorationImage(image: NetworkImage(user['avatar_url']), fit: BoxFit.cover)
                  : null,
              color: _kAccent,
            ),
            child: user['avatar_url'] == null
                ? Center(
                    child: Text(name[0].toUpperCase(),
                        style: const TextStyle(fontSize: 40, color: Colors.white)))
                : null,
          ),
          const SizedBox(height: 16),
          Text(name,
              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Text(user['bio'] ?? 'No bio available',
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 14)),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildProfileActionButton(
                icon: Icons.videocam,
                color: _kAccent,
                label: 'Video',
                onTap: () {
                  Navigator.pop(context);
                  _startCall(user, true);
                },
              ),
              const SizedBox(width: 24),
              _buildProfileActionButton(
                icon: Icons.call,
                color: Colors.green,
                label: 'Voice',
                onTap: () {
                  Navigator.pop(context);
                  _startCall(user, false);
                },
              ),
              const SizedBox(width: 24),
              _buildProfileActionButton(
                icon: Icons.message,
                color: Colors.blue,
                label: 'Message',
                onTap: () {
                  Navigator.pop(context);
                  Navigator.pushNamed(context, '/chat', arguments: {
                    'userId': user['id'],
                    'username': name,
                    'avatar': user['avatar_url'],
                  });
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProfileActionButton({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                color: color.withOpacity(0.2), shape: BoxShape.circle, border: Border.all(color: color)),
            child: Icon(icon, color: color, size: 28),
          ),
          const SizedBox(height: 8),
          Text(label, style: TextStyle(color: color, fontSize: 12)),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // SIGNALING
  //
  // How it works now: the CALLER joins the Agora room straight away and waits
  // in it (like WhatsApp). When the other person accepts, they join the same
  // room. "Remote user joined" is what flips the screen to Connected, so the
  // call no longer depends on a single "answered" message arriving.
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _startOutgoingCall() async {
    final auth = Provider.of<AuraAuthProvider>(context, listen: false);
    _myId = auth.currentUserId;
    _callId = '${DateTime.now().millisecondsSinceEpoch}_${_randomString(6)}';
    _channelName = 'call_$_callId';
    _phase = _Phase.calling;
    _startDotsTimer();
    _listenForSignals();

    // Join the room while the invitation is being delivered
    final joining = _initAgora();
    final delivered = await _sendCallInvitation();
    if (!mounted || _ending) return;

    if (!delivered) {
      _endWith("Couldn't place the call");
      return;
    }

    if (_phase == _Phase.calling) setState(() => _phase = _Phase.ringing);

    _timeoutTimer = Timer(const Duration(seconds: 55), () {
      if (mounted && !_ending && _phase != _Phase.connected && _phase != _Phase.connecting) {
        _endWith('No answer');
      }
    });
    await joining;
  }

  String _randomString(int length) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final rand = Random();
    return List.generate(length, (_) => chars[rand.nextInt(chars.length)]).join();
  }

  /// Asks the server to send (or cancel) the call push right away. Best effort.
  Future<void> _pingCallServer(String action) async {
    final id = _callId;
    if (id == null) return;
    await CallServer.notify(id, action);
  }

  /// Caller gave up before it was answered: remove the notification on the other phone.
  void _cancelCallPush() {
    final id = _callId;
    if (id == null || !_isCaller) return;
    unawaited(FirebaseFirestore.instance
        .collection('call_signals')
        .doc(id)
        .set({'cancelled': true, 'cancelled_at': FieldValue.serverTimestamp()},
            SetOptions(merge: true))
        .timeout(const Duration(seconds: 8))
        .catchError((_) {}));
    unawaited(_pingCallServer('cancel'));
  }

  /// Every delivery route runs at the same time and each has a timeout. Network
  /// writes can hang forever without a connection, so nothing here may block the
  /// call screen. Returns true as soon as ANY route works.
  Future<bool> _sendCallInvitation() async {
    final auth = Provider.of<AuraAuthProvider>(context, listen: false);
    final currentUserId = auth.currentUserId;
    final targetId = widget.targetUserId;
    if (currentUserId == null || targetId == null) return false;

    Map<String, dynamic>? data;
    try {
      final profile = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUserId)
          .get()
          .timeout(const Duration(seconds: 4));
      data = profile.data();
    } catch (e) {
      debugPrint('Caller profile error: $e');
    }

    final String callerName = (data?['username'] ??
            data?['display_name'] ??
            data?['displayName'] ??
            data?['name'] ??
            auth.userName ??
            auth.displayName ??
            'Unknown')
        .toString();
    final callerAvatar = (data?['avatar_url'] ?? auth.userPhotoUrl)?.toString();
    final isVideo = widget.isVideoCall == true;

    final done = Completer<bool>();
    var pending = 3;
    void finish(bool ok) {
      if (ok && !done.isCompleted) done.complete(true);
      pending--;
      if (pending == 0 && !done.isCompleted) done.complete(false);
    }

    // 1. Realtime Database signal
    CallNotificationService.sendCallFCM(
      targetUserId: targetId,
      callId: _callId!,
      callerId: currentUserId,
      callerName: callerName,
      callerAvatar: callerAvatar,
      channelName: _channelName!,
      isVideoCall: isVideo,
    ).timeout(const Duration(seconds: 8)).then(
      (ok) {
        debugPrint('Call route RTDB: $ok');
        finish(ok);
      },
      onError: (e) {
        debugPrint('Call route RTDB failed: $e');
        finish(false);
      },
    );

    // 2. Firestore doc (push sender picks this up when the app is closed)
    FirebaseFirestore.instance.collection('call_signals').doc(_callId!).set({
      'type': 'incoming_call',
      'target_user_id': targetId,
      'call_id': _callId,
      'caller_id': currentUserId,
      'caller_name': callerName,
      'caller_avatar': callerAvatar ?? '',
      'channel_name': _channelName,
      'is_video_call': isVideo ? 'true' : 'false',
      'sent_to_fcm': false,
      'created_at': FieldValue.serverTimestamp(),
    }).timeout(const Duration(seconds: 8)).then(
      (_) {
        debugPrint('Call route call_signals: ok');
        // Tell the server to send the push NOW (no waiting for a scheduled check)
        unawaited(_pingCallServer('ring'));
        finish(true);
      },
      onError: (e) {
        debugPrint('Call route call_signals failed: $e');
        finish(false);
      },
    );

    // 3. Badge on the user doc (the receiver's open app listens to it)
    FirebaseFirestore.instance.collection('users').doc(targetId).set({
      'incoming_call': {
        'call_id': _callId,
        'caller_id': currentUserId,
        'caller_name': callerName,
        'caller_avatar': callerAvatar ?? '',
        'channel_name': _channelName,
        'is_video_call': isVideo,
        'at': FieldValue.serverTimestamp(),
      }
    }, SetOptions(merge: true)).timeout(const Duration(seconds: 8)).then(
      (_) {
        debugPrint('Call route badge: ok');
        finish(true);
      },
      onError: (e) {
        debugPrint('Call route badge failed: $e');
        finish(false);
      },
    );

    return done.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
  }

  void _listenForSignals() {
    _signalSub?.cancel();
    _signalSub = CallSignalingService.onCallSignal.listen((signal) {
      if (!mounted || _ending || signal.callId == null || signal.callId != _callId) return;

      if (signal.type == CallSignalType.ended) {
        if (_callState == CallState.incoming) {
          // Caller hung up while it was still ringing
          _ending = true;
          _timeoutTimer?.cancel();
          unawaited(_saveMissedCallLog(widget.incomingSignal!));
          _closeCallScreen();
        } else {
          _endWith(_phase == _Phase.connected ? 'Call ended' : 'Call cancelled', notifyPeer: false);
        }
        return;
      }
      if (signal.type != CallSignalType.answered) return;

      if (signal.accepted == true) {
        _timeoutTimer?.cancel();
        if (_phase == _Phase.calling || _phase == _Phase.ringing) {
          setState(() => _phase = _Phase.connecting);
        }
        _startConnectTimeout(90);
      } else {
        _endWith('Call declined');
      }
    });
  }

  void _startConnectTimeout([int seconds = 35]) {
    _connectTimer?.cancel();
    _connectTimer = Timer(Duration(seconds: seconds), () {
      if (mounted && !_ending && _phase != _Phase.connected) {
        _endWith("Couldn't connect",
            detail: _tokenFailed
                ? 'Token problem (${_tokenError ?? 'no token'})'
                : (_lastAgoraError ?? 'The other phone never joined'));
      }
    });
  }

  void _startIncomingCallTimer() {
    _timeoutTimer = Timer(const Duration(seconds: 45), () {
      if (mounted && _callState == CallState.incoming && !_ending) _declineCall();
    });
  }

  Future<void> _acceptCall() async {
    if (_ending || _callState != CallState.incoming) return;
    _timeoutTimer?.cancel();
    final signal = widget.incomingSignal!;

    // Become the active call in this same screen (keeps the call id so hang-up reaches the caller)
    setState(() {
      _callState = CallState.active;
      _phase = _Phase.connecting;
      _callId = signal.callId;
      _channelName = signal.channelName;
      _isVideoActive = signal.isVideoCall ?? false;
      _speakerOn = _isVideoActive;
    });
    _startConnectTimeout(90);
    unawaited(_loadPeerProfile());
    unawaited(_initAgora());

    unawaited(CallSignalingService.answerCall(
      callerId: signal.callerId!,
      callId: signal.callId!,
      accepted: true,
      channelName: signal.channelName!,
    ).timeout(const Duration(seconds: 8)).catchError((e) {
      debugPrint('answerCall failed: $e');
    }));
    try {
      CallNotificationService().cancelCallNotification();
    } catch (_) {}
  }

  Future<void> _declineCall() async {
    if (_ending) return;
    _ending = true;
    _timeoutTimer?.cancel();
    final signal = widget.incomingSignal!;

    unawaited(CallSignalingService.answerCall(
      callerId: signal.callerId!,
      callId: signal.callId!,
      accepted: false,
      channelName: signal.channelName!,
    ).timeout(const Duration(seconds: 8)).catchError((_) {}));
    unawaited(_saveMissedCallLog(signal));
    try {
      CallNotificationService().cancelCallNotification();
    } catch (_) {}
    _closeCallScreen();
  }

  Future<void> _saveMissedCallLog(CallSignal signal) async {
    try {
      final authProvider = Provider.of<AuraAuthProvider>(context, listen: false);
      final currentUserId = authProvider.currentUserId;
      if (currentUserId == null) return;

      await FirebaseFirestore.instance.collection('call_logs').add({
        'participants': [signal.callerId, currentUserId],
        'caller_id': signal.callerId,
        'receiver_id': currentUserId,
        'call_type': signal.isVideoCall == true ? 'video' : 'voice',
        'duration_seconds': 0,
        'status': 'missed',
        'other_user_name': signal.callerName ?? 'Unknown',
        'other_user_avatar': signal.callerAvatar,
        'peer_name': signal.callerName ?? 'Unknown',
        'peer_avatar': signal.callerAvatar,
        'created_at': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Error saving missed call log: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // AGORA
  // ═══════════════════════════════════════════════════════════════════════
  Future<String> _fetchToken(String channel) async {
    final r = await CallServer.fetchToken(channel, onProgress: (hint) {
      if (mounted && !_ending) setState(() => _serverHint = hint);
    });
    if (mounted && _serverHint != null) setState(() => _serverHint = null);
    _tokenError = r.error;
    return r.token;
  }

  Future<void> _initAgora() async {
    try {
      final perms = await [
        Permission.microphone,
        if (_isVideoActive) Permission.camera,
      ].request();
      if (perms[Permission.microphone]?.isGranted != true) {
        _endWith('Microphone permission is required');
        return;
      }

      final channel = _channelName!;
      final token = await _fetchToken(channel);
      _tokenFailed = token.isEmpty && CallServer.needsToken;
      if (!mounted || _ending) return;

      final engine = _isVideoActive
          ? await CallService.createVideoClient(channel)
          : await CallService.createVoiceClient(channel);
      if (!mounted || _ending) {
        try {
          await engine.leaveChannel();
          await engine.release();
        } catch (_) {}
        return;
      }
      _engine = engine;
      if (!_isVideoActive) {
        // Voice client has video disabled. Enable it (camera stays off, nothing is published)
        // so the other person switching to video can be received.
        try {
          await engine.enableVideo();
        } catch (_) {}
      }

      engine.registerEventHandler(RtcEngineEventHandler(
        onJoinChannelSuccess: (connection, elapsed) {
          if (mounted) setState(() => _localUserJoined = true);
        },
        onUserJoined: (connection, remoteUid, elapsed) {
          if (!mounted || _ending) return;
          _remoteUids.add(remoteUid);
          _onRemoteJoined();
        },
        onUserOffline: (connection, remoteUid, reason) {
          if (!mounted || _ending) return;
          setState(() {
            _remoteUids.remove(remoteUid);
            if (_remoteUids.isEmpty) {
              _remoteMuted = false;
              _remoteVideoOn = false;
            }
          });
          // 1-to-1: the other person left, so the call is over. Group calls stay open.
          if (!_isGroup && _remoteUids.isEmpty) {
            Future.delayed(const Duration(milliseconds: 800), () {
              if (mounted && !_ending && _remoteUids.isEmpty) _endWith('Call ended');
            });
          }
        },
        onConnectionStateChanged: (connection, state, reason) {
          if (!mounted || _ending) return;
          if (state == ConnectionStateType.connectionStateReconnecting) {
            setState(() => _reconnecting = true);
          } else if (state == ConnectionStateType.connectionStateConnected) {
            setState(() => _reconnecting = false);
          } else if (state == ConnectionStateType.connectionStateFailed) {
            final wantsToken = reason.name.toLowerCase().contains('token');
            _endWith("Couldn't connect",
                detail: _tokenFailed
                    ? 'Token problem (${_tokenError ?? 'no token'})'
                    : (wantsToken && !CallServer.needsToken)
                        ? 'Agora wants a token: fill in appCertificate in call_server.dart (or set tokenUrl)'
                        : 'Agora: ${reason.name}');
          }
        },
        onError: (err, msg) {
          _lastAgoraError = '$err $msg';
          debugPrint('Agora error: $err $msg');
        },
        onNetworkQuality: (connection, remoteUid, txQuality, rxQuality) {
          if (!mounted || remoteUid != 0) return; // 0 = my own connection
          bool weak(QualityType q) =>
              q == QualityType.qualityPoor ||
              q == QualityType.qualityBad ||
              q == QualityType.qualityVbad ||
              q == QualityType.qualityDown;
          final poor = weak(txQuality) || weak(rxQuality);
          if (poor != _poorNetwork) setState(() => _poorNetwork = poor);
        },
        onTokenPrivilegeWillExpire: (connection, token) async {
          final fresh = await _fetchToken(channel);
          if (fresh.isNotEmpty) {
            try {
              await _engine?.renewToken(fresh);
            } catch (_) {}
          }
        },
        onRemoteAudioStateChanged: (connection, remoteUid, state, reason, elapsed) {
          if (!mounted) return;
          if (reason == RemoteAudioStateReason.remoteAudioReasonRemoteMuted) {
            setState(() => _remoteMuted = true);
          } else if (reason == RemoteAudioStateReason.remoteAudioReasonRemoteUnmuted) {
            setState(() => _remoteMuted = false);
          }
        },
        onRemoteVideoStateChanged: (connection, remoteUid, state, reason, elapsed) async {
          if (!mounted || _ending) return;
          if (state == RemoteVideoState.remoteVideoStateDecoding) {
            // Other person turned their camera on while we were voice-only
            if (!_isVideoActive) {
              try {
                await _engine?.enableVideo();
              } catch (_) {}
            }
            if (mounted) setState(() => _remoteVideoOn = true);
          } else if (state == RemoteVideoState.remoteVideoStateStopped) {
            if (mounted) setState(() => _remoteVideoOn = false);
          }
        },
      ));

      await engine.joinChannel(
        token: token,
        channelId: channel,
        uid: 0,
        options: ChannelMediaOptions(
          channelProfile: ChannelProfileType.channelProfileCommunication,
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishMicrophoneTrack: true,
          publishCameraTrack: _isVideoActive,
          autoSubscribeAudio: true,
          autoSubscribeVideo: true,
        ),
      );

      try {
        CallService.setSpeakerphone(engine, _speakerOn);
      } catch (_) {}
      if (mounted) setState(() => _initialized = true);
      // Joined: from here the other person has 35 seconds to show up
      if (_phase == _Phase.connecting && !_isGroup) _startConnectTimeout();
    } catch (e) {
      debugPrint('Agora init failed: $e');
      _endWith("Couldn't connect", detail: e.toString());
    }
  }

  void _onRemoteJoined() {
    _timeoutTimer?.cancel();
    _connectTimer?.cancel();
    setState(() {
      _phase = _Phase.connected;
      _reconnecting = false;
    });
    _startDurationTimer();
    HapticFeedback.mediumImpact();
    _scheduleHideControls();
  }

  void _startDurationTimer() {
    if (_durationTimer != null) return;
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _callDurationSeconds++);
        if (CallScreen.minimizedCall.value != null) _publishMinimizedCall();
      }
    });
  }

  void _startDotsTimer() {
    _dotsTimer?.cancel();
    _dotsTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || _phase == _Phase.ended) return;
      if (_phase == _Phase.connected && !_reconnecting) return;
      setState(() => _dots = (_dots + 1) % 4);
    });
  }

  String get _dotsText => '.' * _dots + ' ' * (3 - _dots);

  String get _statusText {
    if (_isGroup && _localUserJoined && _remoteUids.isEmpty && _phase != _Phase.ended) {
      return 'Waiting for others$_dotsText';
    }
    switch (_phase) {
      case _Phase.ended:
        return _endedReason ?? 'Call ended';
      case _Phase.connected:
        return _reconnecting ? 'Reconnecting$_dotsText' : _formatDuration(_callDurationSeconds);
      case _Phase.calling:
        return 'Calling$_dotsText';
      case _Phase.ringing:
        return 'Ringing$_dotsText';
      case _Phase.connecting:
        return 'Connecting$_dotsText';
    }
  }

  String _formatDuration(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  // ── in-call actions ──
  void _toggleMute() {
    _muted = !_muted;
    _engine?.muteLocalAudioStream(_muted);
    setState(() {});
  }

  void _toggleCamera() {
    _cameraOff = !_cameraOff;
    _engine?.muteLocalVideoStream(_cameraOff);
    setState(() {});
  }

  void _toggleSpeaker() {
    final e = _engine;
    if (e == null) return;
    _speakerOn = !_speakerOn;
    CallService.setSpeakerphone(e, _speakerOn);
    setState(() {});
  }

  Future<void> _flipCamera() async {
    try {
      await _engine?.switchCamera();
    } catch (e) {
      debugPrint('Flip camera failed: $e');
    }
  }

  Future<void> _switchToVideoCall() async {
    final cam = await Permission.camera.request();
    if (!cam.isGranted) {
      if (mounted) {
        LumaToast.error(context, 'Camera permission is required');
      }
      return;
    }
    try {
      await _engine?.enableVideo();
      await _engine?.startPreview();
      await _engine?.updateChannelMediaOptions(const ChannelMediaOptions(publishCameraTrack: true));
      await _engine?.muteLocalVideoStream(false);
      if (mounted) {
        setState(() {
          _isVideoActive = true;
          _cameraOff = false;
          _speakerOn = true;
        });
        CallService.setSpeakerphone(_engine!, true);
        _scheduleHideControls();
      }
    } catch (e) {
      debugPrint('Switch to video failed: $e');
    }
  }

  Future<void> _switchToVoiceCall() async {
    try {
      await _engine?.muteLocalVideoStream(true);
      await _engine?.updateChannelMediaOptions(const ChannelMediaOptions(publishCameraTrack: false));
      await _engine?.stopPreview();
    } catch (e) {
      debugPrint('Switch to voice failed: $e');
    }
    if (mounted) setState(() => _isVideoActive = false);
  }

  Future<void> _toggleScreenShare() async {
    if (_engine == null) return;
    try {
      if (!_isScreenSharing) {
        await CallService.startScreenShare(_engine!);
        setState(() => _isScreenSharing = true);
      } else {
        await CallService.stopScreenShare(_engine!, cameraOn: _isVideoActive && !_cameraOff);
        setState(() => _isScreenSharing = false);
      }
    } catch (e) {
      debugPrint('Screen share failed: $e');
      if (mounted) {
        LumaToast.error(context, "Couldn't share screen");
      }
    }
  }

  void _openChat() {
    if (_peerId == null) return;
    Navigator.pushNamed(context, '/chat', arguments: {
      'userId': _peerId,
      'username': _peerName,
      'avatar': _peerAvatar,
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHideControls();
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    if (!(_showVideoLayout && _phase == _Phase.connected)) return;
    _hideControlsTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _showVideoLayout && _phase == _Phase.connected) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  // ── ending ──
  Future<void> _saveCallLog() async {
    if (!_isCaller || _isGroup || _myId == null || widget.targetUserId == null) return;
    final connected = _callDurationSeconds > 0;
    final kind = _isVideoActive ? 'video' : 'voice';
    try {
      await FirebaseFirestore.instance.collection('call_logs').add({
        'participants': [_myId, widget.targetUserId],
        'caller_id': _myId,
        'receiver_id': widget.targetUserId,
        'call_type': kind,
        'duration_seconds': _callDurationSeconds,
        'status': connected ? 'connected' : 'missed',
        'other_user_name': _peerName,
        'other_user_avatar': _peerAvatar,
        'peer_name': _peerName,
        'peer_avatar': _peerAvatar,
        'created_at': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Save call log failed: $e');
    }
    await _postCallMessageToChat(
      text: connected
          ? '📞 ${kind == 'video' ? 'Video' : 'Voice'} call • ${_formatDuration(_callDurationSeconds)}'
          : '📞 Missed $kind call',
      kind: kind,
      connected: connected,
    );
  }

  /// Puts "Missed voice call" / "Voice call • 02:15" into the chat between the two people.
  Future<void> _postCallMessageToChat({
    required String text,
    required String kind,
    required bool connected,
  }) async {
    final me = _myId;
    final peer = widget.targetUserId;
    if (me == null || peer == null) return;
    try {
      final chats = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: me)
          .get()
          .timeout(const Duration(seconds: 8));

      String? chatId;
      for (final d in chats.docs) {
        final p = d.data()['participants'];
        if (p is List && p.length == 2 && p.contains(peer)) {
          chatId = d.id;
          break;
        }
      }
      if (chatId == null) {
        debugPrint('Call message: no chat found with $peer');
        return;
      }

      await FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .add({
        'sender_id': me,
        'text': text,
        'type': 'text',
        'is_call_log': true,
        'call_type': kind,
        'call_status': connected ? 'connected' : 'missed',
        'duration_seconds': _callDurationSeconds,
        'created_at': FieldValue.serverTimestamp(),
        'timestamp': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Call message failed: $e');
    }
  }

  Future<void> _releaseEngine() async {
    if (_engineReleased) return;
    _engineReleased = true;
    final e = _engine;
    _engine = null;
    if (e == null) return;
    try {
      await e.leaveChannel().timeout(const Duration(seconds: 3));
    } catch (_) {}
    try {
      await e.release().timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  /// One exit for every way a call can finish (hang up, cancel, declined,
  /// no answer, failed). The reason shows on screen, network work runs in the
  /// background with timeouts, and the screen ALWAYS closes. It never waits on
  /// the network (that is what used to leave it stuck).
  Future<void> _endWith(String reason, {bool notifyPeer = true, String? detail}) async {
    if (_ending) return;
    _ending = true;
    CallScreen.minimizedCall.value = null;
    _timeoutTimer?.cancel();
    _connectTimer?.cancel();
    _durationTimer?.cancel();
    _hideControlsTimer?.cancel();
    if (mounted) {
      setState(() {
        _phase = _Phase.ended;
        _endedReason = reason;
        _endedDetail = detail;
      });
    }

    if (notifyPeer && _peerId != null && _callId != null) {
      unawaited(CallSignalingService.endCall(targetUserId: _peerId!, callId: _callId!)
          .timeout(const Duration(seconds: 8))
          .catchError((_) {}));
    }
    if (_isCaller && _callDurationSeconds == 0) _cancelCallPush();
    unawaited(_saveCallLog());
    unawaited(_releaseEngine());
    try {
      CallNotificationService().cancelCallNotification();
    } catch (_) {}

    // Leave the reason on screen a little longer when something went wrong
    final failed = detail != null;
    await Future.delayed(Duration(milliseconds: failed ? 2500 : 900));
    _closeCallScreen(reason);
  }

  void _closeCallScreen([String? reason]) {
    if (!mounted || _closed) return;
    _closed = true;
    if (reason != null && reason != 'Call ended' && reason != 'Call cancelled') {
      final isError = reason.contains("Couldn't") || reason.contains('permission');
      if (isError) {
        LumaToast.error(context, reason);
      } else {
        LumaToast.info(context, reason);
      }
    }
    final nav = Navigator.of(context);
    if (_isMinimized && _callRoute != null) {
      nav.removeRoute(_callRoute!);
    } else if (nav.canPop()) {
      nav.pop();
    }
  }

  void _publishMinimizedCall() {
    CallScreen.minimizedCall.value = {
      'name': _displayName, 'avatar': _peerAvatar,
      'duration': _callDurationSeconds,
      'status': _phase == _Phase.connected ? 'Connected' : _statusText,
    };
  }

  void _minimizeCall() {
    if (_ending || (_callState != CallState.outgoing && _callState != CallState.active)) return;
    if (_peerId == null || _isGroup) return;
    _isMinimized = true;
    _publishMinimizedCall();
    Navigator.pushNamed(context, '/main');
  }

  Future<bool> _onBackPressed() async {
    if (_ending) {
      _closeCallScreen();
      return false;
    }
    if (_callState == CallState.outgoing || _callState == CallState.active) {
      _minimizeCall();
      return false;
    }
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timeoutTimer?.cancel();
    _connectTimer?.cancel();
    _durationTimer?.cancel();
    _dotsTimer?.cancel();
    _hideControlsTimer?.cancel();
    _signalSub?.cancel();
    _acceptSub?.cancel();
    final id = _callId;
    if (id != null) CallNotificationService.openedCallIds.remove(id);
    _pulse.dispose();
    unawaited(_releaseEngine());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_phase != _Phase.connected || !_isVideoActive) return;
    if (state == AppLifecycleState.paused) {
      _engine?.muteLocalVideoStream(true);
    } else if (state == AppLifecycleState.resumed && !_cameraOff) {
      _engine?.muteLocalVideoStream(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kDarkBg,
      body: switch (_callState) {
        CallState.options => _buildCallOptionsPlaceholder(),
        CallState.list => _buildCallList(),
        CallState.outgoing => _buildCallUi(),
        CallState.incoming => _buildIncomingCall(),
        CallState.active => _buildCallUi(),
      },
    );
  }

  Widget _buildCallOptionsPlaceholder() => const Center(
        child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation(_kAccent)),
      );

  Widget _buildCallList() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation(_kAccent)),
      );
    }

    if (_users.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.chat_bubble_outline, size: 64, color: Colors.white24),
            const SizedBox(height: 16),
            const Text('No contacts yet',
                style: TextStyle(color: Colors.white54, fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('Start a chat first to call someone',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 14)),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => Navigator.pushNamed(context, '/contacts'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _kAccent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              ),
              child: const Text('Find People to Chat'),
            ),
          ],
        ),
      );
    }

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
                const Expanded(
                  child: Text('New Call',
                      style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _users.length,
              itemBuilder: (context, index) => _buildUserTile(_users[index]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserTile(Map<String, dynamic> user) {
    final bool isOnline = user['status'] == 'online';
    final name = user['username'] ?? user['display_name'] ?? user['name'] ?? 'Unknown';
    return InkWell(
      onTap: () => _viewProfile(user),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Stack(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    image: user['avatar_url'] != null
                        ? DecorationImage(image: NetworkImage(user['avatar_url']), fit: BoxFit.cover)
                        : null,
                    color: _kAccent,
                  ),
                  child: user['avatar_url'] == null
                      ? Center(
                          child: Text(name[0].toUpperCase(),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)))
                      : null,
                ),
                Positioned(
                  right: 2,
                  bottom: 2,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isOnline ? Colors.green : Colors.grey,
                      border: Border.all(color: _kDarkBg, width: 2),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(isOnline ? 'Online' : 'Offline',
                      style: TextStyle(color: isOnline ? Colors.green : Colors.grey, fontSize: 13)),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.videocam, color: _kAccent),
                  onPressed: () => _startCall(user, true),
                ),
                IconButton(
                  icon: const Icon(Icons.call, color: Colors.green),
                  onPressed: () => _startCall(user, false),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // CALL UI (WhatsApp + Telegram style)
  // ═══════════════════════════════════════════════════════════════════════
  bool get _showVideoLayout =>
      _engine != null &&
      _initialized &&
      !_isScreenSharing &&
      _phase != _Phase.ended &&
      ((_isVideoActive && (_localUserJoined || _remoteUids.isNotEmpty)) ||
          (_remoteVideoOn && _remoteUids.isNotEmpty));

  bool get _barsVisible =>
      !(_showVideoLayout && _phase == _Phase.connected) || _controlsVisible;

  Widget _buildCallUi() {
    final video = _showVideoLayout;
    final size = MediaQuery.of(context).size;
    return WillPopScope(
      onWillPop: _onBackPressed,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildBackground(),
          if (video) _buildVideoLayer(size) else _buildVoiceLayer(),
          SafeArea(
            child: Column(
              children: [
                _fadeBar(_buildTopBar(video)),
                const Spacer(),
                _fadeBar(_buildControls()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fadeBar(Widget child) {
    return AnimatedOpacity(
      opacity: _barsVisible ? 1 : 0,
      duration: const Duration(milliseconds: 200),
      child: IgnorePointer(ignoring: !_barsVisible, child: child),
    );
  }

  Widget _buildBackground() {
    final sum = _peerName.codeUnits.fold<int>(0, (a, b) => a + b);
    final g = _kGradients[sum % _kGradients.length];
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: g,
            ),
          ),
        ),
        if (_peerImage != null) ...[
          Opacity(
            opacity: 0.55,
            child: Image(
              image: _peerImage!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
          BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
            child: Container(color: Colors.black.withOpacity(0.35)),
          ),
        ],
      ],
    );
  }

  Widget _buildTopBar(bool video) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: Row(
        children: [
          _roundIcon(Icons.keyboard_arrow_down, _minimizeCall),
          const SizedBox(width: 10),
          Expanded(
            child: video
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
                      ),
                      Text(_statusText,
                          style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                  )
                : Center(
                    child: Text(
                      _isVideoActive ? 'Luma video call' : 'Luma voice call',
                      style: const TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                  ),
          ),
          if (_isGroup && _channelName != null)
            _roundIcon(Icons.copy, () {
              Clipboard.setData(ClipboardData(text: _channelName!));
              LumaToast.success(context, 'Call code copied');
            })
          else
            const SizedBox(width: 42),
        ],
      ),
    );
  }

  // ── Voice layout: big avatar, name, live status ──
  Widget _buildVoiceLayer() {
    final pulsing = _phase != _Phase.connected && _phase != _Phase.ended;
    return Align(
      alignment: const Alignment(0, -0.28),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _pulsingAvatar(_peerImage, _displayName, 64, pulsing: pulsing),
            const SizedBox(height: 24),
            Text(
              _displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white),
            ),
            const SizedBox(height: 10),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: Text(
                _statusText,
                key: ValueKey('$_phase$_reconnecting'),
                style: TextStyle(
                  fontSize: 17,
                  color: _phase == _Phase.ended
                      ? const Color(0xFFFF8A80)
                      : Colors.white.withOpacity(0.75),
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (_serverHint != null && _phase != _Phase.connected && _phase != _Phase.ended) ...[
              const SizedBox(height: 8),
              Text(_serverHint!,
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
            ],
            if (_poorNetwork && _phase == _Phase.connected) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFB020).withOpacity(0.16),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.network_check_rounded, size: 14, color: Color(0xFFFFC857)),
                    SizedBox(width: 6),
                    Text('Poor connection',
                        style: TextStyle(color: Color(0xFFFFC857), fontSize: 12)),
                  ],
                ),
              ),
            ],
            if (_phase == _Phase.ended && _endedDetail != null) ...[
              const SizedBox(height: 8),
              Text(
                _endedDetail!,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white38, fontSize: 12),
              ),
            ],
            if (_isGroup && _channelName != null) ...[
              const SizedBox(height: 10),
              Text('Code: $_channelName',
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
              const SizedBox(height: 4),
              Text('${_remoteUids.length + 1} in call',
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
            ],
            if (_remoteMuted && _phase == _Phase.connected) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.mic_off, size: 14, color: Colors.white70),
                    SizedBox(width: 6),
                    Text('Muted', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── Video layout: remote full screen, draggable self view, tap to hide controls ──
  Widget _buildVideoLayer(Size size) {
    final engine = _engine;
    if (engine == null) return const SizedBox.shrink();
    final remote = _remoteUids.toList();

    Widget local() => _cameraOff
        ? Container(
            color: Colors.black,
            child: const Center(child: Icon(Icons.videocam_off, color: Colors.white54, size: 36)),
          )
        : AgoraVideoView(
            controller: VideoViewController(
              rtcEngine: engine,
              canvas: const VideoCanvas(uid: 0),
            ),
          );

    Widget remoteView(int uid) => AgoraVideoView(
          controller: VideoViewController.remote(
            rtcEngine: engine,
            canvas: VideoCanvas(uid: uid),
            connection: RtcConnection(channelId: _channelName ?? ''),
          ),
        );

    final showPip = _isVideoActive && remote.isNotEmpty;
    Widget main;
    if (remote.isEmpty) {
      main = local();
    } else if (remote.length > 1) {
      final rows = (remote.length + 1) ~/ 2;
      main = GridView.count(
        crossAxisCount: 2,
        padding: EdgeInsets.zero,
        childAspectRatio: size.width / (size.height / rows),
        children: remote.map(remoteView).toList(),
      );
    } else {
      main = (_swapped && _isVideoActive) ? local() : remoteView(remote.first);
    }

    const pipW = 108.0;
    const pipH = 152.0;
    _pip ??= Offset(size.width - pipW - 16, 96);
    final pip = Offset(
      _pip!.dx.clamp(8.0, max(8.0, size.width - pipW - 8)).toDouble(),
      _pip!.dy.clamp(70.0, max(70.0, size.height - pipH - 200)).toDouble(),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: main),
        // darken top & bottom so text and buttons stay readable
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withOpacity(0.45),
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black.withOpacity(0.55),
                  ],
                  stops: const [0, 0.22, 0.7, 1],
                ),
              ),
            ),
          ),
        ),
        // not yet connected: show who we are calling over our own preview
        if (remote.isEmpty)
          Align(
            alignment: const Alignment(0, -0.45),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _avatar(_peerImage, _displayName, 44),
                const SizedBox(height: 14),
                Text(_displayName,
                    style: const TextStyle(
                        fontSize: 24, fontWeight: FontWeight.w700, color: Colors.white)),
                const SizedBox(height: 6),
                Text(_statusText, style: const TextStyle(color: Colors.white70, fontSize: 16)),
              ],
            ),
          ),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _toggleControls,
          ),
        ),
        if (showPip)
          Positioned(
            left: pip.dx,
            top: pip.dy,
            child: GestureDetector(
              onPanUpdate: (d) => setState(() => _pip = pip + d.delta),
              onTap: () => setState(() => _swapped = !_swapped),
              child: Container(
                width: pipW,
                height: pipH,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white24, width: 1.5),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: AbsorbPointer(
                    child: (_swapped && remote.length == 1) ? remoteView(remote.first) : local(),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ── Bottom controls: frosted panel, WhatsApp order, Telegram look ──
  Widget _buildControls() {
    final videoOn = _isVideoActive && !_cameraOff;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
            color: Colors.white.withOpacity(0.10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _ctl(icon: Icons.more_horiz, label: 'More', onTap: _showMoreSheet),
                _ctl(
                  icon: videoOn
                      ? Icons.videocam
                      : (_isVideoActive ? Icons.videocam_off : Icons.videocam_outlined),
                  label: 'Video',
                  active: videoOn,
                  onTap: () => _isVideoActive ? _toggleCamera() : _switchToVideoCall(),
                ),
                _ctl(
                  icon: _speakerOn ? Icons.volume_up : Icons.volume_down,
                  label: 'Speaker',
                  active: _speakerOn,
                  onTap: _toggleSpeaker,
                ),
                _ctl(
                  icon: _muted ? Icons.mic_off : Icons.mic,
                  label: 'Mute',
                  active: _muted,
                  onTap: _toggleMute,
                ),
                _endCtl(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _ctl({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: active ? Colors.white : Colors.white.withOpacity(0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(icon,
                color: active ? const Color(0xFF111B26) : Colors.white, size: 26),
          ),
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _endCtl() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_ending) {
          _closeCallScreen();
        } else {
          _endWith(_phase == _Phase.connected ? 'Call ended' : 'Call cancelled');
        }
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: const BoxDecoration(color: Color(0xFFE53935), shape: BoxShape.circle),
            child: const Icon(Icons.call_end, color: Colors.white, size: 26),
          ),
          const SizedBox(height: 6),
          Text(_phase == _Phase.connected ? 'End' : 'Cancel',
              style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      ),
    );
  }

  void _showMoreSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kDockBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 22),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 24,
                runSpacing: 20,
                children: [
                  if (_isVideoActive)
                    _sheetAction(ctx, Icons.cameraswitch, 'Flip camera', _flipCamera),
                  _sheetAction(
                    ctx,
                    _isScreenSharing ? Icons.stop_screen_share : Icons.screen_share,
                    _isScreenSharing ? 'Stop sharing' : 'Share screen',
                    _toggleScreenShare,
                    active: _isScreenSharing,
                  ),
                  if (!_isGroup && _peerId != null)
                    _sheetAction(ctx, Icons.chat_bubble_outline, 'Message', _openChat),
                  if (_isGroup && _channelName != null)
                    _sheetAction(ctx, Icons.copy, 'Copy code', () {
                      Clipboard.setData(ClipboardData(text: _channelName!));
                      LumaToast.success(context, 'Call code copied');
                    }),
                  if (_isVideoActive)
                    _sheetAction(ctx, Icons.call, 'Voice only', _switchToVoiceCall),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetAction(BuildContext ctx, IconData icon, String label, VoidCallback onTap,
      {bool active = false}) {
    return GestureDetector(
      onTap: () {
        Navigator.pop(ctx);
        onTap();
      },
      child: SizedBox(
        width: 76,
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: active ? _kAccent : _kCircleBg,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: Colors.white, size: 26),
            ),
            const SizedBox(height: 8),
            Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  // ─── Incoming screen (before accepting) ───
  Widget _buildIncomingCall() {
    final signal = widget.incomingSignal!;
    final isVideo = signal.isVideoCall == true;
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildBackground(),
        SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 28),
              Text(isVideo ? 'Luma video call' : 'Luma voice call',
                  style: const TextStyle(color: Colors.white70, fontSize: 14)),
              const Spacer(),
              _pulsingAvatar(_peerImage, _peerName, 64, pulsing: true),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  _peerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                isVideo ? 'Incoming video call$_dotsText' : 'Incoming voice call$_dotsText',
                style: const TextStyle(color: Colors.white70, fontSize: 17),
              ),
              const Spacer(flex: 2),
              Padding(
                padding: const EdgeInsets.only(bottom: 56),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _redEndButton(label: 'Decline', onTap: _declineCall),
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, child) => Transform.scale(
                        scale: 1 + 0.07 * sin(_pulse.value * 2 * pi),
                        child: child,
                      ),
                      child: Column(
                        children: [
                          GestureDetector(
                            onTap: _acceptCall,
                            child: Container(
                              width: 68,
                              height: 68,
                              decoration: const BoxDecoration(
                                  color: Color(0xFF2EB85C), shape: BoxShape.circle),
                              child: Icon(isVideo ? Icons.videocam : Icons.call,
                                  color: Colors.white, size: 30),
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text('Accept',
                              style: TextStyle(color: Colors.white70, fontSize: 13)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _roundIcon(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.14),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }

  /// Avatar with Telegram-style expanding rings while the call is not connected yet.
  Widget _pulsingAvatar(ImageProvider? image, String name, double radius,
      {required bool pulsing}) {
    final box = radius * 2 * 2.0;
    return SizedBox(
      width: box,
      height: box,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (pulsing)
            for (var i = 0; i < 3; i++)
              AnimatedBuilder(
                animation: _pulse,
                builder: (_, __) {
                  final t = (_pulse.value + i / 3) % 1.0;
                  final d = radius * 2 * (1 + t * 0.9);
                  return Opacity(
                    opacity: (1 - t) * 0.35,
                    child: Container(
                      width: d,
                      height: d,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withOpacity(0.12),
                        border: Border.all(color: Colors.white54, width: 1.5),
                      ),
                    ),
                  );
                },
              ),
          _avatar(image, name, radius),
        ],
      ),
    );
  }

  Widget _avatar(ImageProvider? image, String name, double radius) {
    final initial = Center(
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: TextStyle(fontSize: radius * 0.8, color: Colors.white, fontWeight: FontWeight.bold),
      ),
    );
    return Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _kAccent,
        border: Border.all(color: Colors.white24, width: 2),
      ),
      child: ClipOval(
        child: image == null
            ? initial
            : Image(
                image: image,
                width: radius * 2,
                height: radius * 2,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => initial,
              ),
      ),
    );
  }

  Widget _redEndButton({required String label, required VoidCallback onTap}) {
    return Column(
      children: [
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: 68,
            height: 68,
            decoration: const BoxDecoration(color: Color(0xFFE53935), shape: BoxShape.circle),
            child: const Icon(Icons.call_end, color: Colors.white, size: 30),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13)),
      ],
    );
  }
}

enum CallState { options, list, outgoing, incoming, active }
).hasMatch(code)) {
                    LumaToast.warning(context, 'Enter the 6-digit call code');
                    return;
                  }
                  Navigator.pop(context);
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CallScreen.active(
                        channelName: code,
                        isVideoCall: isVideo,
                        targetUserId: 'unknown',
                        targetUserName: 'Call Room',
                      ),
                    ),
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kAccent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Join', style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _loadChatUsers() async {
    final authProvider = Provider.of<AuraAuthProvider>(context, listen: false);
    final currentUserId = authProvider.currentUserId;
    if (currentUserId == null) {
      setState(() => _loading = false);
      return;
    }

    try {
      final chatsSnapshot = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: currentUserId)
          .get();

      final Set<String> chatUserIds = {};
      for (final chat in chatsSnapshot.docs) {
        final participants = List<String>.from(chat.data()['participants'] ?? []);
        for (final pid in participants) {
          if (pid != currentUserId) chatUserIds.add(pid);
        }
      }

      if (chatUserIds.isEmpty) {
        setState(() => _loading = false);
        return;
      }

      final List<Map<String, dynamic>> users = [];
      final ids = chatUserIds.toList();
      for (int i = 0; i < ids.length; i += 10) {
        final batch = ids.sublist(i, i + 10 > ids.length ? ids.length : i + 10);
        final profiles = await FirebaseFirestore.instance
            .collection('users')
            .where(FieldPath.documentId, whereIn: batch)
            .get();

        users.addAll(profiles.docs.map((doc) {
          final data = doc.data();
          return {
            'id': doc.id,
            'username': data['username'] ?? data['display_name'] ?? data['displayName'] ?? data['name'] ?? 'Unknown',
            'avatar_url': data['avatar_url'] ?? data['avatar_base64'],
            'bio': data['bio'] ?? '',
            'status': data['status'] ?? 'offline',
            ...data,
          };
        }));
      }

      setState(() {
        _users = users;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Error loading chat users: $e');
      setState(() => _loading = false);
    }
  }

  void _startCall(Map<String, dynamic> user, bool isVideo) {
    final name = user['username'] ?? user['display_name'] ?? user['name'] ?? 'Unknown';
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen.outgoing(
          targetUserId: user['id'],
          targetUserName: name,
          targetUserAvatar: user['avatar_url'],
          isVideoCall: isVideo,
        ),
      ),
    );
  }

  void _viewProfile(Map<String, dynamic> user) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kDockBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => _buildProfileSheet(user),
    );
  }

  Widget _buildProfileSheet(Map<String, dynamic> user) {
    final name = user['username'] ?? user['display_name'] ?? user['name'] ?? 'Unknown';
    return Container(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              image: user['avatar_url'] != null
                  ? DecorationImage(image: NetworkImage(user['avatar_url']), fit: BoxFit.cover)
                  : null,
              color: _kAccent,
            ),
            child: user['avatar_url'] == null
                ? Center(
                    child: Text(name[0].toUpperCase(),
                        style: const TextStyle(fontSize: 40, color: Colors.white)))
                : null,
          ),
          const SizedBox(height: 16),
          Text(name,
              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Text(user['bio'] ?? 'No bio available',
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 14)),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildProfileActionButton(
                icon: Icons.videocam,
                color: _kAccent,
                label: 'Video',
                onTap: () {
                  Navigator.pop(context);
                  _startCall(user, true);
                },
              ),
              const SizedBox(width: 24),
              _buildProfileActionButton(
                icon: Icons.call,
                color: Colors.green,
                label: 'Voice',
                onTap: () {
                  Navigator.pop(context);
                  _startCall(user, false);
                },
              ),
              const SizedBox(width: 24),
              _buildProfileActionButton(
                icon: Icons.message,
                color: Colors.blue,
                label: 'Message',
                onTap: () {
                  Navigator.pop(context);
                  Navigator.pushNamed(context, '/chat', arguments: {
                    'userId': user['id'],
                    'username': name,
                    'avatar': user['avatar_url'],
                  });
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProfileActionButton({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                color: color.withOpacity(0.2), shape: BoxShape.circle, border: Border.all(color: color)),
            child: Icon(icon, color: color, size: 28),
          ),
          const SizedBox(height: 8),
          Text(label, style: TextStyle(color: color, fontSize: 12)),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // SIGNALING
  //
  // How it works now: the CALLER joins the Agora room straight away and waits
  // in it (like WhatsApp). When the other person accepts, they join the same
  // room. "Remote user joined" is what flips the screen to Connected, so the
  // call no longer depends on a single "answered" message arriving.
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _startOutgoingCall() async {
    final auth = Provider.of<AuraAuthProvider>(context, listen: false);
    _myId = auth.currentUserId;
    _callId = '${DateTime.now().millisecondsSinceEpoch}_${_randomString(6)}';
    _channelName = 'call_$_callId';
    _phase = _Phase.calling;
    _startDotsTimer();
    _listenForSignals();

    // Join the room while the invitation is being delivered
    final joining = _initAgora();
    final delivered = await _sendCallInvitation();
    if (!mounted || _ending) return;

    if (!delivered) {
      _endWith("Couldn't place the call");
      return;
    }

    if (_phase == _Phase.calling) setState(() => _phase = _Phase.ringing);

    _timeoutTimer = Timer(const Duration(seconds: 55), () {
      if (mounted && !_ending && _phase != _Phase.connected && _phase != _Phase.connecting) {
        _endWith('No answer');
      }
    });
    await joining;
  }

  String _randomString(int length) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final rand = Random();
    return List.generate(length, (_) => chars[rand.nextInt(chars.length)]).join();
  }

  /// Asks the server to send (or cancel) the call push right away. Best effort.
  Future<void> _pingCallServer(String action) async {
    final id = _callId;
    if (id == null) return;
    await CallServer.notify(id, action);
  }

  /// Caller gave up before it was answered: remove the notification on the other phone.
  void _cancelCallPush() {
    final id = _callId;
    if (id == null || !_isCaller) return;
    unawaited(FirebaseFirestore.instance
        .collection('call_signals')
        .doc(id)
        .set({'cancelled': true, 'cancelled_at': FieldValue.serverTimestamp()},
            SetOptions(merge: true))
        .timeout(const Duration(seconds: 8))
        .catchError((_) {}));
    unawaited(_pingCallServer('cancel'));
  }

  /// Every delivery route runs at the same time and each has a timeout. Network
  /// writes can hang forever without a connection, so nothing here may block the
  /// call screen. Returns true as soon as ANY route works.
  Future<bool> _sendCallInvitation() async {
    final auth = Provider.of<AuraAuthProvider>(context, listen: false);
    final currentUserId = auth.currentUserId;
    final targetId = widget.targetUserId;
    if (currentUserId == null || targetId == null) return false;

    Map<String, dynamic>? data;
    try {
      final profile = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUserId)
          .get()
          .timeout(const Duration(seconds: 4));
      data = profile.data();
    } catch (e) {
      debugPrint('Caller profile error: $e');
    }

    final String callerName = (data?['username'] ??
            data?['display_name'] ??
            data?['displayName'] ??
            data?['name'] ??
            auth.userName ??
            auth.displayName ??
            'Unknown')
        .toString();
    final callerAvatar = (data?['avatar_url'] ?? auth.userPhotoUrl)?.toString();
    final isVideo = widget.isVideoCall == true;

    final done = Completer<bool>();
    var pending = 3;
    void finish(bool ok) {
      if (ok && !done.isCompleted) done.complete(true);
      pending--;
      if (pending == 0 && !done.isCompleted) done.complete(false);
    }

    // 1. Realtime Database signal
    CallNotificationService.sendCallFCM(
      targetUserId: targetId,
      callId: _callId!,
      callerId: currentUserId,
      callerName: callerName,
      callerAvatar: callerAvatar,
      channelName: _channelName!,
      isVideoCall: isVideo,
    ).timeout(const Duration(seconds: 8)).then(
      (ok) {
        debugPrint('Call route RTDB: $ok');
        finish(ok);
      },
      onError: (e) {
        debugPrint('Call route RTDB failed: $e');
        finish(false);
      },
    );

    // 2. Firestore doc (push sender picks this up when the app is closed)
    FirebaseFirestore.instance.collection('call_signals').doc(_callId!).set({
      'type': 'incoming_call',
      'target_user_id': targetId,
      'call_id': _callId,
      'caller_id': currentUserId,
      'caller_name': callerName,
      'caller_avatar': callerAvatar ?? '',
      'channel_name': _channelName,
      'is_video_call': isVideo ? 'true' : 'false',
      'sent_to_fcm': false,
      'created_at': FieldValue.serverTimestamp(),
    }).timeout(const Duration(seconds: 8)).then(
      (_) {
        debugPrint('Call route call_signals: ok');
        // Tell the server to send the push NOW (no waiting for a scheduled check)
        unawaited(_pingCallServer('ring'));
        finish(true);
      },
      onError: (e) {
        debugPrint('Call route call_signals failed: $e');
        finish(false);
      },
    );

    // 3. Badge on the user doc (the receiver's open app listens to it)
    FirebaseFirestore.instance.collection('users').doc(targetId).set({
      'incoming_call': {
        'call_id': _callId,
        'caller_id': currentUserId,
        'caller_name': callerName,
        'caller_avatar': callerAvatar ?? '',
        'channel_name': _channelName,
        'is_video_call': isVideo,
        'at': FieldValue.serverTimestamp(),
      }
    }, SetOptions(merge: true)).timeout(const Duration(seconds: 8)).then(
      (_) {
        debugPrint('Call route badge: ok');
        finish(true);
      },
      onError: (e) {
        debugPrint('Call route badge failed: $e');
        finish(false);
      },
    );

    return done.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
  }

  void _listenForSignals() {
    _signalSub?.cancel();
    _signalSub = CallSignalingService.onCallSignal.listen((signal) {
      if (!mounted || _ending || signal.callId == null || signal.callId != _callId) return;

      if (signal.type == CallSignalType.ended) {
        if (_callState == CallState.incoming) {
          // Caller hung up while it was still ringing
          _ending = true;
          _timeoutTimer?.cancel();
          unawaited(_saveMissedCallLog(widget.incomingSignal!));
          _closeCallScreen();
        } else {
          _endWith(_phase == _Phase.connected ? 'Call ended' : 'Call cancelled', notifyPeer: false);
        }
        return;
      }
      if (signal.type != CallSignalType.answered) return;

      if (signal.accepted == true) {
        _timeoutTimer?.cancel();
        if (_phase == _Phase.calling || _phase == _Phase.ringing) {
          setState(() => _phase = _Phase.connecting);
        }
        _startConnectTimeout(90);
      } else {
        _endWith('Call declined');
      }
    });
  }

  void _startConnectTimeout([int seconds = 35]) {
    _connectTimer?.cancel();
    _connectTimer = Timer(Duration(seconds: seconds), () {
      if (mounted && !_ending && _phase != _Phase.connected) {
        _endWith("Couldn't connect",
            detail: _tokenFailed
                ? 'Token problem (${_tokenError ?? 'no token'})'
                : (_lastAgoraError ?? 'The other phone never joined'));
      }
    });
  }

  void _startIncomingCallTimer() {
    _timeoutTimer = Timer(const Duration(seconds: 45), () {
      if (mounted && _callState == CallState.incoming && !_ending) _declineCall();
    });
  }

  Future<void> _acceptCall() async {
    if (_ending || _callState != CallState.incoming) return;
    _timeoutTimer?.cancel();
    final signal = widget.incomingSignal!;

    // Become the active call in this same screen (keeps the call id so hang-up reaches the caller)
    setState(() {
      _callState = CallState.active;
      _phase = _Phase.connecting;
      _callId = signal.callId;
      _channelName = signal.channelName;
      _isVideoActive = signal.isVideoCall ?? false;
      _speakerOn = _isVideoActive;
    });
    _startConnectTimeout(90);
    unawaited(_loadPeerProfile());
    unawaited(_initAgora());

    unawaited(CallSignalingService.answerCall(
      callerId: signal.callerId!,
      callId: signal.callId!,
      accepted: true,
      channelName: signal.channelName!,
    ).timeout(const Duration(seconds: 8)).catchError((e) {
      debugPrint('answerCall failed: $e');
    }));
    try {
      CallNotificationService().cancelCallNotification();
    } catch (_) {}
  }

  Future<void> _declineCall() async {
    if (_ending) return;
    _ending = true;
    _timeoutTimer?.cancel();
    final signal = widget.incomingSignal!;

    unawaited(CallSignalingService.answerCall(
      callerId: signal.callerId!,
      callId: signal.callId!,
      accepted: false,
      channelName: signal.channelName!,
    ).timeout(const Duration(seconds: 8)).catchError((_) {}));
    unawaited(_saveMissedCallLog(signal));
    try {
      CallNotificationService().cancelCallNotification();
    } catch (_) {}
    _closeCallScreen();
  }

  Future<void> _saveMissedCallLog(CallSignal signal) async {
    try {
      final authProvider = Provider.of<AuraAuthProvider>(context, listen: false);
      final currentUserId = authProvider.currentUserId;
      if (currentUserId == null) return;

      await FirebaseFirestore.instance.collection('call_logs').add({
        'participants': [signal.callerId, currentUserId],
        'caller_id': signal.callerId,
        'receiver_id': currentUserId,
        'call_type': signal.isVideoCall == true ? 'video' : 'voice',
        'duration_seconds': 0,
        'status': 'missed',
        'created_at': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Error saving missed call log: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // AGORA
  // ═══════════════════════════════════════════════════════════════════════
  Future<String> _fetchToken(String channel) async {
    final r = await CallServer.fetchToken(channel, onProgress: (hint) {
      if (mounted && !_ending) setState(() => _serverHint = hint);
    });
    if (mounted && _serverHint != null) setState(() => _serverHint = null);
    _tokenError = r.error;
    return r.token;
  }

  Future<void> _initAgora() async {
    try {
      final perms = await [
        Permission.microphone,
        if (_isVideoActive) Permission.camera,
      ].request();
      if (perms[Permission.microphone]?.isGranted != true) {
        _endWith('Microphone permission is required');
        return;
      }

      final channel = _channelName!;
      final token = await _fetchToken(channel);
      _tokenFailed = token.isEmpty && CallServer.needsToken;
      if (!mounted || _ending) return;

      final engine = _isVideoActive
          ? await CallService.createVideoClient(channel)
          : await CallService.createVoiceClient(channel);
      if (!mounted || _ending) {
        try {
          await engine.leaveChannel();
          await engine.release();
        } catch (_) {}
        return;
      }
      _engine = engine;
      if (!_isVideoActive) {
        // Voice client has video disabled. Enable it (camera stays off, nothing is published)
        // so the other person switching to video can be received.
        try {
          await engine.enableVideo();
        } catch (_) {}
      }

      engine.registerEventHandler(RtcEngineEventHandler(
        onJoinChannelSuccess: (connection, elapsed) {
          if (mounted) setState(() => _localUserJoined = true);
        },
        onUserJoined: (connection, remoteUid, elapsed) {
          if (!mounted || _ending) return;
          _remoteUids.add(remoteUid);
          _onRemoteJoined();
        },
        onUserOffline: (connection, remoteUid, reason) {
          if (!mounted || _ending) return;
          setState(() {
            _remoteUids.remove(remoteUid);
            if (_remoteUids.isEmpty) {
              _remoteMuted = false;
              _remoteVideoOn = false;
            }
          });
          // 1-to-1: the other person left, so the call is over. Group calls stay open.
          if (!_isGroup && _remoteUids.isEmpty) {
            Future.delayed(const Duration(milliseconds: 800), () {
              if (mounted && !_ending && _remoteUids.isEmpty) _endWith('Call ended');
            });
          }
        },
        onConnectionStateChanged: (connection, state, reason) {
          if (!mounted || _ending) return;
          if (state == ConnectionStateType.connectionStateReconnecting) {
            setState(() => _reconnecting = true);
          } else if (state == ConnectionStateType.connectionStateConnected) {
            setState(() => _reconnecting = false);
          } else if (state == ConnectionStateType.connectionStateFailed) {
            final wantsToken = reason.name.toLowerCase().contains('token');
            _endWith("Couldn't connect",
                detail: _tokenFailed
                    ? 'Token problem (${_tokenError ?? 'no token'})'
                    : (wantsToken && !CallServer.needsToken)
                        ? 'Agora wants a token: fill in appCertificate in call_server.dart (or set tokenUrl)'
                        : 'Agora: ${reason.name}');
          }
        },
        onError: (err, msg) {
          _lastAgoraError = '$err $msg';
          debugPrint('Agora error: $err $msg');
        },
        onNetworkQuality: (connection, remoteUid, txQuality, rxQuality) {
          if (!mounted || remoteUid != 0) return; // 0 = my own connection
          bool weak(QualityType q) =>
              q == QualityType.qualityPoor ||
              q == QualityType.qualityBad ||
              q == QualityType.qualityVbad ||
              q == QualityType.qualityDown;
          final poor = weak(txQuality) || weak(rxQuality);
          if (poor != _poorNetwork) setState(() => _poorNetwork = poor);
        },
        onTokenPrivilegeWillExpire: (connection, token) async {
          final fresh = await _fetchToken(channel);
          if (fresh.isNotEmpty) {
            try {
              await _engine?.renewToken(fresh);
            } catch (_) {}
          }
        },
        onRemoteAudioStateChanged: (connection, remoteUid, state, reason, elapsed) {
          if (!mounted) return;
          if (reason == RemoteAudioStateReason.remoteAudioReasonRemoteMuted) {
            setState(() => _remoteMuted = true);
          } else if (reason == RemoteAudioStateReason.remoteAudioReasonRemoteUnmuted) {
            setState(() => _remoteMuted = false);
          }
        },
        onRemoteVideoStateChanged: (connection, remoteUid, state, reason, elapsed) async {
          if (!mounted || _ending) return;
          if (state == RemoteVideoState.remoteVideoStateDecoding) {
            // Other person turned their camera on while we were voice-only
            if (!_isVideoActive) {
              try {
                await _engine?.enableVideo();
              } catch (_) {}
            }
            if (mounted) setState(() => _remoteVideoOn = true);
          } else if (state == RemoteVideoState.remoteVideoStateStopped) {
            if (mounted) setState(() => _remoteVideoOn = false);
          }
        },
      ));

      await engine.joinChannel(
        token: token,
        channelId: channel,
        uid: 0,
        options: ChannelMediaOptions(
          channelProfile: ChannelProfileType.channelProfileCommunication,
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishMicrophoneTrack: true,
          publishCameraTrack: _isVideoActive,
          autoSubscribeAudio: true,
          autoSubscribeVideo: true,
        ),
      );

      try {
        CallService.setSpeakerphone(engine, _speakerOn);
      } catch (_) {}
      if (mounted) setState(() => _initialized = true);
      // Joined: from here the other person has 35 seconds to show up
      if (_phase == _Phase.connecting && !_isGroup) _startConnectTimeout();
    } catch (e) {
      debugPrint('Agora init failed: $e');
      _endWith("Couldn't connect", detail: e.toString());
    }
  }

  void _onRemoteJoined() {
    _timeoutTimer?.cancel();
    _connectTimer?.cancel();
    setState(() {
      _phase = _Phase.connected;
      _reconnecting = false;
    });
    _startDurationTimer();
    HapticFeedback.mediumImpact();
    _scheduleHideControls();
  }

  void _startDurationTimer() {
    if (_durationTimer != null) return;
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _callDurationSeconds++);
        if (CallScreen.minimizedCall.value != null) _publishMinimizedCall();
      }
    });
  }

  void _startDotsTimer() {
    _dotsTimer?.cancel();
    _dotsTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || _phase == _Phase.ended) return;
      if (_phase == _Phase.connected && !_reconnecting) return;
      setState(() => _dots = (_dots + 1) % 4);
    });
  }

  String get _dotsText => '.' * _dots + ' ' * (3 - _dots);

  String get _statusText {
    if (_isGroup && _localUserJoined && _remoteUids.isEmpty && _phase != _Phase.ended) {
      return 'Waiting for others$_dotsText';
    }
    switch (_phase) {
      case _Phase.ended:
        return _endedReason ?? 'Call ended';
      case _Phase.connected:
        return _reconnecting ? 'Reconnecting$_dotsText' : _formatDuration(_callDurationSeconds);
      case _Phase.calling:
        return 'Calling$_dotsText';
      case _Phase.ringing:
        return 'Ringing$_dotsText';
      case _Phase.connecting:
        return 'Connecting$_dotsText';
    }
  }

  String _formatDuration(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  // ── in-call actions ──
  void _toggleMute() {
    _muted = !_muted;
    _engine?.muteLocalAudioStream(_muted);
    setState(() {});
  }

  void _toggleCamera() {
    _cameraOff = !_cameraOff;
    _engine?.muteLocalVideoStream(_cameraOff);
    setState(() {});
  }

  void _toggleSpeaker() {
    final e = _engine;
    if (e == null) return;
    _speakerOn = !_speakerOn;
    CallService.setSpeakerphone(e, _speakerOn);
    setState(() {});
  }

  Future<void> _flipCamera() async {
    try {
      await _engine?.switchCamera();
    } catch (e) {
      debugPrint('Flip camera failed: $e');
    }
  }

  Future<void> _switchToVideoCall() async {
    final cam = await Permission.camera.request();
    if (!cam.isGranted) {
      if (mounted) {
        LumaToast.error(context, 'Camera permission is required');
      }
      return;
    }
    try {
      await _engine?.enableVideo();
      await _engine?.startPreview();
      await _engine?.updateChannelMediaOptions(const ChannelMediaOptions(publishCameraTrack: true));
      await _engine?.muteLocalVideoStream(false);
      if (mounted) {
        setState(() {
          _isVideoActive = true;
          _cameraOff = false;
          _speakerOn = true;
        });
        CallService.setSpeakerphone(_engine!, true);
        _scheduleHideControls();
      }
    } catch (e) {
      debugPrint('Switch to video failed: $e');
    }
  }

  Future<void> _switchToVoiceCall() async {
    try {
      await _engine?.muteLocalVideoStream(true);
      await _engine?.updateChannelMediaOptions(const ChannelMediaOptions(publishCameraTrack: false));
      await _engine?.stopPreview();
    } catch (e) {
      debugPrint('Switch to voice failed: $e');
    }
    if (mounted) setState(() => _isVideoActive = false);
  }

  Future<void> _toggleScreenShare() async {
    if (_engine == null) return;
    try {
      if (!_isScreenSharing) {
        await CallService.startScreenShare(_engine!);
        setState(() => _isScreenSharing = true);
      } else {
        await CallService.stopScreenShare(_engine!, cameraOn: _isVideoActive && !_cameraOff);
        setState(() => _isScreenSharing = false);
      }
    } catch (e) {
      debugPrint('Screen share failed: $e');
      if (mounted) {
        LumaToast.error(context, "Couldn't share screen");
      }
    }
  }

  void _openChat() {
    if (_peerId == null) return;
    Navigator.pushNamed(context, '/chat', arguments: {
      'userId': _peerId,
      'username': _peerName,
      'avatar': _peerAvatar,
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHideControls();
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    if (!(_showVideoLayout && _phase == _Phase.connected)) return;
    _hideControlsTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _showVideoLayout && _phase == _Phase.connected) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  // ── ending ──
  Future<void> _saveCallLog() async {
    if (!_isCaller || _isGroup || _myId == null || widget.targetUserId == null) return;
    final connected = _callDurationSeconds > 0;
    final kind = _isVideoActive ? 'video' : 'voice';
    try {
      await FirebaseFirestore.instance.collection('call_logs').add({
        'participants': [_myId, widget.targetUserId],
        'caller_id': _myId,
        'receiver_id': widget.targetUserId,
        'call_type': kind,
        'duration_seconds': _callDurationSeconds,
        'status': connected ? 'connected' : 'missed',
        'created_at': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Save call log failed: $e');
    }
    await _postCallMessageToChat(
      text: connected
          ? '📞 ${kind == 'video' ? 'Video' : 'Voice'} call • ${_formatDuration(_callDurationSeconds)}'
          : '📞 Missed $kind call',
      kind: kind,
      connected: connected,
    );
  }

  /// Puts "Missed voice call" / "Voice call • 02:15" into the chat between the two people.
  Future<void> _postCallMessageToChat({
    required String text,
    required String kind,
    required bool connected,
  }) async {
    final me = _myId;
    final peer = widget.targetUserId;
    if (me == null || peer == null) return;
    try {
      final chats = await FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: me)
          .get()
          .timeout(const Duration(seconds: 8));

      String? chatId;
      for (final d in chats.docs) {
        final p = d.data()['participants'];
        if (p is List && p.length == 2 && p.contains(peer)) {
          chatId = d.id;
          break;
        }
      }
      if (chatId == null) {
        debugPrint('Call message: no chat found with $peer');
        return;
      }

      await FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .add({
        'sender_id': me,
        'text': text,
        'type': 'text',
        'is_call_log': true,
        'call_type': kind,
        'call_status': connected ? 'connected' : 'missed',
        'duration_seconds': _callDurationSeconds,
        'created_at': FieldValue.serverTimestamp(),
        'timestamp': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Call message failed: $e');
    }
  }

  Future<void> _releaseEngine() async {
    if (_engineReleased) return;
    _engineReleased = true;
    final e = _engine;
    _engine = null;
    if (e == null) return;
    try {
      await e.leaveChannel().timeout(const Duration(seconds: 3));
    } catch (_) {}
    try {
      await e.release().timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  /// One exit for every way a call can finish (hang up, cancel, declined,
  /// no answer, failed). The reason shows on screen, network work runs in the
  /// background with timeouts, and the screen ALWAYS closes. It never waits on
  /// the network (that is what used to leave it stuck).
  Future<void> _endWith(String reason, {bool notifyPeer = true, String? detail}) async {
    if (_ending) return;
    _ending = true;
    CallScreen.minimizedCall.value = null;
    _timeoutTimer?.cancel();
    _connectTimer?.cancel();
    _durationTimer?.cancel();
    _hideControlsTimer?.cancel();
    if (mounted) {
      setState(() {
        _phase = _Phase.ended;
        _endedReason = reason;
        _endedDetail = detail;
      });
    }

    if (notifyPeer && _peerId != null && _callId != null) {
      unawaited(CallSignalingService.endCall(targetUserId: _peerId!, callId: _callId!)
          .timeout(const Duration(seconds: 8))
          .catchError((_) {}));
    }
    if (_isCaller && _callDurationSeconds == 0) _cancelCallPush();
    unawaited(_saveCallLog());
    unawaited(_releaseEngine());
    try {
      CallNotificationService().cancelCallNotification();
    } catch (_) {}

    // Leave the reason on screen a little longer when something went wrong
    final failed = detail != null;
    await Future.delayed(Duration(milliseconds: failed ? 2500 : 900));
    _closeCallScreen(reason);
  }

  void _closeCallScreen([String? reason]) {
    if (!mounted || _closed) return;
    _closed = true;
    if (reason != null && reason != 'Call ended' && reason != 'Call cancelled') {
      final isError = reason.contains("Couldn't") || reason.contains('permission');
      if (isError) {
        LumaToast.error(context, reason);
      } else {
        LumaToast.info(context, reason);
      }
    }
    final nav = Navigator.of(context);
    if (_isMinimized && _callRoute != null) {
      nav.removeRoute(_callRoute!);
    } else if (nav.canPop()) {
      nav.pop();
    }
  }

  void _publishMinimizedCall() {
    CallScreen.minimizedCall.value = {
      'name': _displayName, 'avatar': _peerAvatar,
      'duration': _callDurationSeconds,
      'status': _phase == _Phase.connected ? 'Connected' : _statusText,
    };
  }

  void _minimizeCall() {
    if (_ending || (_callState != CallState.outgoing && _callState != CallState.active)) return;
    if (_peerId == null || _isGroup) return;
    _isMinimized = true;
    _publishMinimizedCall();
    Navigator.pushNamed(context, '/main');
  }

  Future<bool> _onBackPressed() async {
    if (_ending) {
      _closeCallScreen();
      return false;
    }
    if (_callState == CallState.outgoing || _callState == CallState.active) {
      _minimizeCall();
      return false;
    }
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timeoutTimer?.cancel();
    _connectTimer?.cancel();
    _durationTimer?.cancel();
    _dotsTimer?.cancel();
    _hideControlsTimer?.cancel();
    _signalSub?.cancel();
    _acceptSub?.cancel();
    final id = _callId;
    if (id != null) CallNotificationService.openedCallIds.remove(id);
    _pulse.dispose();
    unawaited(_releaseEngine());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_phase != _Phase.connected || !_isVideoActive) return;
    if (state == AppLifecycleState.paused) {
      _engine?.muteLocalVideoStream(true);
    } else if (state == AppLifecycleState.resumed && !_cameraOff) {
      _engine?.muteLocalVideoStream(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kDarkBg,
      body: switch (_callState) {
        CallState.options => _buildCallOptionsPlaceholder(),
        CallState.list => _buildCallList(),
        CallState.outgoing => _buildCallUi(),
        CallState.incoming => _buildIncomingCall(),
        CallState.active => _buildCallUi(),
      },
    );
  }

  Widget _buildCallOptionsPlaceholder() => const Center(
        child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation(_kAccent)),
      );

  Widget _buildCallList() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation(_kAccent)),
      );
    }

    if (_users.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.chat_bubble_outline, size: 64, color: Colors.white24),
            const SizedBox(height: 16),
            const Text('No contacts yet',
                style: TextStyle(color: Colors.white54, fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('Start a chat first to call someone',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 14)),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => Navigator.pushNamed(context, '/contacts'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _kAccent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              ),
              child: const Text('Find People to Chat'),
            ),
          ],
        ),
      );
    }

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
                const Expanded(
                  child: Text('New Call',
                      style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _users.length,
              itemBuilder: (context, index) => _buildUserTile(_users[index]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserTile(Map<String, dynamic> user) {
    final bool isOnline = user['status'] == 'online';
    final name = user['username'] ?? user['display_name'] ?? user['name'] ?? 'Unknown';
    return InkWell(
      onTap: () => _viewProfile(user),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Stack(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    image: user['avatar_url'] != null
                        ? DecorationImage(image: NetworkImage(user['avatar_url']), fit: BoxFit.cover)
                        : null,
                    color: _kAccent,
                  ),
                  child: user['avatar_url'] == null
                      ? Center(
                          child: Text(name[0].toUpperCase(),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)))
                      : null,
                ),
                Positioned(
                  right: 2,
                  bottom: 2,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isOnline ? Colors.green : Colors.grey,
                      border: Border.all(color: _kDarkBg, width: 2),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(isOnline ? 'Online' : 'Offline',
                      style: TextStyle(color: isOnline ? Colors.green : Colors.grey, fontSize: 13)),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.videocam, color: _kAccent),
                  onPressed: () => _startCall(user, true),
                ),
                IconButton(
                  icon: const Icon(Icons.call, color: Colors.green),
                  onPressed: () => _startCall(user, false),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // CALL UI (WhatsApp + Telegram style)
  // ═══════════════════════════════════════════════════════════════════════
  bool get _showVideoLayout =>
      _engine != null &&
      _initialized &&
      !_isScreenSharing &&
      _phase != _Phase.ended &&
      ((_isVideoActive && (_localUserJoined || _remoteUids.isNotEmpty)) ||
          (_remoteVideoOn && _remoteUids.isNotEmpty));

  bool get _barsVisible =>
      !(_showVideoLayout && _phase == _Phase.connected) || _controlsVisible;

  Widget _buildCallUi() {
    final video = _showVideoLayout;
    final size = MediaQuery.of(context).size;
    return WillPopScope(
      onWillPop: _onBackPressed,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildBackground(),
          if (video) _buildVideoLayer(size) else _buildVoiceLayer(),
          SafeArea(
            child: Column(
              children: [
                _fadeBar(_buildTopBar(video)),
                const Spacer(),
                _fadeBar(_buildControls()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fadeBar(Widget child) {
    return AnimatedOpacity(
      opacity: _barsVisible ? 1 : 0,
      duration: const Duration(milliseconds: 200),
      child: IgnorePointer(ignoring: !_barsVisible, child: child),
    );
  }

  Widget _buildBackground() {
    final sum = _peerName.codeUnits.fold<int>(0, (a, b) => a + b);
    final g = _kGradients[sum % _kGradients.length];
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: g,
            ),
          ),
        ),
        if (_peerImage != null) ...[
          Opacity(
            opacity: 0.55,
            child: Image(
              image: _peerImage!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
          BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
            child: Container(color: Colors.black.withOpacity(0.35)),
          ),
        ],
      ],
    );
  }

  Widget _buildTopBar(bool video) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: Row(
        children: [
          _roundIcon(Icons.keyboard_arrow_down, _minimizeCall),
          const SizedBox(width: 10),
          Expanded(
            child: video
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
                      ),
                      Text(_statusText,
                          style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                  )
                : Center(
                    child: Text(
                      _isVideoActive ? 'Luma video call' : 'Luma voice call',
                      style: const TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                  ),
          ),
          if (_isGroup && _channelName != null)
            _roundIcon(Icons.copy, () {
              Clipboard.setData(ClipboardData(text: _channelName!));
              LumaToast.success(context, 'Call code copied');
            })
          else
            const SizedBox(width: 42),
        ],
      ),
    );
  }

  // ── Voice layout: big avatar, name, live status ──
  Widget _buildVoiceLayer() {
    final pulsing = _phase != _Phase.connected && _phase != _Phase.ended;
    return Align(
      alignment: const Alignment(0, -0.28),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _pulsingAvatar(_peerImage, _displayName, 64, pulsing: pulsing),
            const SizedBox(height: 24),
            Text(
              _displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white),
            ),
            const SizedBox(height: 10),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: Text(
                _statusText,
                key: ValueKey('$_phase$_reconnecting'),
                style: TextStyle(
                  fontSize: 17,
                  color: _phase == _Phase.ended
                      ? const Color(0xFFFF8A80)
                      : Colors.white.withOpacity(0.75),
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (_serverHint != null && _phase != _Phase.connected && _phase != _Phase.ended) ...[
              const SizedBox(height: 8),
              Text(_serverHint!,
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
            ],
            if (_poorNetwork && _phase == _Phase.connected) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFB020).withOpacity(0.16),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.network_check_rounded, size: 14, color: Color(0xFFFFC857)),
                    SizedBox(width: 6),
                    Text('Poor connection',
                        style: TextStyle(color: Color(0xFFFFC857), fontSize: 12)),
                  ],
                ),
              ),
            ],
            if (_phase == _Phase.ended && _endedDetail != null) ...[
              const SizedBox(height: 8),
              Text(
                _endedDetail!,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white38, fontSize: 12),
              ),
            ],
            if (_isGroup && _channelName != null) ...[
              const SizedBox(height: 10),
              Text('Code: $_channelName',
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
              const SizedBox(height: 4),
              Text('${_remoteUids.length + 1} in call',
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
            ],
            if (_remoteMuted && _phase == _Phase.connected) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.mic_off, size: 14, color: Colors.white70),
                    SizedBox(width: 6),
                    Text('Muted', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── Video layout: remote full screen, draggable self view, tap to hide controls ──
  Widget _buildVideoLayer(Size size) {
    final engine = _engine;
    if (engine == null) return const SizedBox.shrink();
    final remote = _remoteUids.toList();

    Widget local() => _cameraOff
        ? Container(
            color: Colors.black,
            child: const Center(child: Icon(Icons.videocam_off, color: Colors.white54, size: 36)),
          )
        : AgoraVideoView(
            controller: VideoViewController(
              rtcEngine: engine,
              canvas: const VideoCanvas(uid: 0),
            ),
          );

    Widget remoteView(int uid) => AgoraVideoView(
          controller: VideoViewController.remote(
            rtcEngine: engine,
            canvas: VideoCanvas(uid: uid),
            connection: RtcConnection(channelId: _channelName ?? ''),
          ),
        );

    final showPip = _isVideoActive && remote.isNotEmpty;
    Widget main;
    if (remote.isEmpty) {
      main = local();
    } else if (remote.length > 1) {
      final rows = (remote.length + 1) ~/ 2;
      main = GridView.count(
        crossAxisCount: 2,
        padding: EdgeInsets.zero,
        childAspectRatio: size.width / (size.height / rows),
        children: remote.map(remoteView).toList(),
      );
    } else {
      main = (_swapped && _isVideoActive) ? local() : remoteView(remote.first);
    }

    const pipW = 108.0;
    const pipH = 152.0;
    _pip ??= Offset(size.width - pipW - 16, 96);
    final pip = Offset(
      _pip!.dx.clamp(8.0, max(8.0, size.width - pipW - 8)).toDouble(),
      _pip!.dy.clamp(70.0, max(70.0, size.height - pipH - 200)).toDouble(),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: main),
        // darken top & bottom so text and buttons stay readable
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withOpacity(0.45),
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black.withOpacity(0.55),
                  ],
                  stops: const [0, 0.22, 0.7, 1],
                ),
              ),
            ),
          ),
        ),
        // not yet connected: show who we are calling over our own preview
        if (remote.isEmpty)
          Align(
            alignment: const Alignment(0, -0.45),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _avatar(_peerImage, _displayName, 44),
                const SizedBox(height: 14),
                Text(_displayName,
                    style: const TextStyle(
                        fontSize: 24, fontWeight: FontWeight.w700, color: Colors.white)),
                const SizedBox(height: 6),
                Text(_statusText, style: const TextStyle(color: Colors.white70, fontSize: 16)),
              ],
            ),
          ),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _toggleControls,
          ),
        ),
        if (showPip)
          Positioned(
            left: pip.dx,
            top: pip.dy,
            child: GestureDetector(
              onPanUpdate: (d) => setState(() => _pip = pip + d.delta),
              onTap: () => setState(() => _swapped = !_swapped),
              child: Container(
                width: pipW,
                height: pipH,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white24, width: 1.5),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: AbsorbPointer(
                    child: (_swapped && remote.length == 1) ? remoteView(remote.first) : local(),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ── Bottom controls: frosted panel, WhatsApp order, Telegram look ──
  Widget _buildControls() {
    final videoOn = _isVideoActive && !_cameraOff;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
            color: Colors.white.withOpacity(0.10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _ctl(icon: Icons.more_horiz, label: 'More', onTap: _showMoreSheet),
                _ctl(
                  icon: videoOn
                      ? Icons.videocam
                      : (_isVideoActive ? Icons.videocam_off : Icons.videocam_outlined),
                  label: 'Video',
                  active: videoOn,
                  onTap: () => _isVideoActive ? _toggleCamera() : _switchToVideoCall(),
                ),
                _ctl(
                  icon: _speakerOn ? Icons.volume_up : Icons.volume_down,
                  label: 'Speaker',
                  active: _speakerOn,
                  onTap: _toggleSpeaker,
                ),
                _ctl(
                  icon: _muted ? Icons.mic_off : Icons.mic,
                  label: 'Mute',
                  active: _muted,
                  onTap: _toggleMute,
                ),
                _endCtl(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _ctl({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: active ? Colors.white : Colors.white.withOpacity(0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(icon,
                color: active ? const Color(0xFF111B26) : Colors.white, size: 26),
          ),
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _endCtl() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_ending) {
          _closeCallScreen();
        } else {
          _endWith(_phase == _Phase.connected ? 'Call ended' : 'Call cancelled');
        }
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: const BoxDecoration(color: Color(0xFFE53935), shape: BoxShape.circle),
            child: const Icon(Icons.call_end, color: Colors.white, size: 26),
          ),
          const SizedBox(height: 6),
          Text(_phase == _Phase.connected ? 'End' : 'Cancel',
              style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      ),
    );
  }

  void _showMoreSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kDockBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 22),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 24,
                runSpacing: 20,
                children: [
                  if (_isVideoActive)
                    _sheetAction(ctx, Icons.cameraswitch, 'Flip camera', _flipCamera),
                  _sheetAction(
                    ctx,
                    _isScreenSharing ? Icons.stop_screen_share : Icons.screen_share,
                    _isScreenSharing ? 'Stop sharing' : 'Share screen',
                    _toggleScreenShare,
                    active: _isScreenSharing,
                  ),
                  if (!_isGroup && _peerId != null)
                    _sheetAction(ctx, Icons.chat_bubble_outline, 'Message', _openChat),
                  if (_isGroup && _channelName != null)
                    _sheetAction(ctx, Icons.copy, 'Copy code', () {
                      Clipboard.setData(ClipboardData(text: _channelName!));
                      LumaToast.success(context, 'Call code copied');
                    }),
                  if (_isVideoActive)
                    _sheetAction(ctx, Icons.call, 'Voice only', _switchToVoiceCall),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetAction(BuildContext ctx, IconData icon, String label, VoidCallback onTap,
      {bool active = false}) {
    return GestureDetector(
      onTap: () {
        Navigator.pop(ctx);
        onTap();
      },
      child: SizedBox(
        width: 76,
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: active ? _kAccent : _kCircleBg,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: Colors.white, size: 26),
            ),
            const SizedBox(height: 8),
            Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  // ─── Incoming screen (before accepting) ───
  Widget _buildIncomingCall() {
    final signal = widget.incomingSignal!;
    final isVideo = signal.isVideoCall == true;
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildBackground(),
        SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 28),
              Text(isVideo ? 'Luma video call' : 'Luma voice call',
                  style: const TextStyle(color: Colors.white70, fontSize: 14)),
              const Spacer(),
              _pulsingAvatar(_peerImage, _peerName, 64, pulsing: true),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  _peerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                isVideo ? 'Incoming video call$_dotsText' : 'Incoming voice call$_dotsText',
                style: const TextStyle(color: Colors.white70, fontSize: 17),
              ),
              const Spacer(flex: 2),
              Padding(
                padding: const EdgeInsets.only(bottom: 56),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _redEndButton(label: 'Decline', onTap: _declineCall),
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, child) => Transform.scale(
                        scale: 1 + 0.07 * sin(_pulse.value * 2 * pi),
                        child: child,
                      ),
                      child: Column(
                        children: [
                          GestureDetector(
                            onTap: _acceptCall,
                            child: Container(
                              width: 68,
                              height: 68,
                              decoration: const BoxDecoration(
                                  color: Color(0xFF2EB85C), shape: BoxShape.circle),
                              child: Icon(isVideo ? Icons.videocam : Icons.call,
                                  color: Colors.white, size: 30),
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text('Accept',
                              style: TextStyle(color: Colors.white70, fontSize: 13)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _roundIcon(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.14),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }

  /// Avatar with Telegram-style expanding rings while the call is not connected yet.
  Widget _pulsingAvatar(ImageProvider? image, String name, double radius,
      {required bool pulsing}) {
    final box = radius * 2 * 2.0;
    return SizedBox(
      width: box,
      height: box,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (pulsing)
            for (var i = 0; i < 3; i++)
              AnimatedBuilder(
                animation: _pulse,
                builder: (_, __) {
                  final t = (_pulse.value + i / 3) % 1.0;
                  final d = radius * 2 * (1 + t * 0.9);
                  return Opacity(
                    opacity: (1 - t) * 0.35,
                    child: Container(
                      width: d,
                      height: d,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withOpacity(0.12),
                        border: Border.all(color: Colors.white54, width: 1.5),
                      ),
                    ),
                  );
                },
              ),
          _avatar(image, name, radius),
        ],
      ),
    );
  }

  Widget _avatar(ImageProvider? image, String name, double radius) {
    final initial = Center(
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: TextStyle(fontSize: radius * 0.8, color: Colors.white, fontWeight: FontWeight.bold),
      ),
    );
    return Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _kAccent,
        border: Border.all(color: Colors.white24, width: 2),
      ),
      child: ClipOval(
        child: image == null
            ? initial
            : Image(
                image: image,
                width: radius * 2,
                height: radius * 2,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => initial,
              ),
      ),
    );
  }

  Widget _redEndButton({required String label, required VoidCallback onTap}) {
    return Column(
      children: [
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: 68,
            height: 68,
            decoration: const BoxDecoration(color: Color(0xFFE53935), shape: BoxShape.circle),
            child: const Icon(Icons.call_end, color: Colors.white, size: 30),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13)),
      ],
    );
  }
}

enum CallState { options, list, outgoing, incoming, active }
