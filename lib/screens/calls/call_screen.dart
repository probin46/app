import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart' show AuraAuthProvider;
import '../../services/call_notification_service.dart';
import '../../services/call_service.dart';
import '../../services/call_signaling_service.dart';

const Color _kAccent = Color(0xFF3390EC);
const Color _kDarkBg = Color(0xFF0E1621);
const Color _kDockBg = Color(0xFF182533);
const Color _kCircleBg = Color(0xFF243447);

class CallScreen extends StatefulWidget {
  final String? targetUserId;
  final String? targetUserName;
  final String? targetUserAvatar;
  final bool? isVideoCall;
  final CallSignal? incomingSignal;
  final String? channelName;
  final bool showOptions;

  const CallScreen.pick({super.key})
      : targetUserId = null,
        targetUserName = null,
        targetUserAvatar = null,
        isVideoCall = null,
        incomingSignal = null,
        channelName = null,
        showOptions = false;

  const CallScreen.options({super.key})
      : targetUserId = null,
        targetUserName = null,
        targetUserAvatar = null,
        isVideoCall = null,
        incomingSignal = null,
        channelName = null,
        showOptions = true;

  const CallScreen.outgoing({
    super.key,
    required this.targetUserId,
    required this.targetUserName,
    this.targetUserAvatar,
    required this.isVideoCall,
  })  : incomingSignal = null,
        channelName = null,
        showOptions = false;

  const CallScreen.incoming({
    super.key,
    required this.incomingSignal,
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
        showOptions = false;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> with WidgetsBindingObserver {
  CallState _callState = CallState.list;
  List<Map<String, dynamic>> _users = [];
  bool _loading = true;

  String? _callId;
  String? _channelName;
  Timer? _timeoutTimer;

  RtcEngine? _engine;
  bool _localUserJoined = false;
  int? _remoteUid;
  bool _initialized = false;
  bool _muted = false;
  bool _cameraOff = false;
  bool _speakerOn = true;
  bool _isVideoActive = false;
  bool _isScreenSharing = false;

  Timer? _durationTimer;
  int _callDurationSeconds = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (widget.showOptions) {
      _callState = CallState.options;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showCallOptions());
    } else if (widget.incomingSignal != null) {
      _callState = CallState.incoming;
      _startIncomingCallTimer();
    } else if (widget.targetUserId != null && widget.channelName == null) {
      _callState = CallState.outgoing;
      _isVideoActive = widget.isVideoCall ?? false;
      _startOutgoingCall();
    } else if (widget.channelName != null) {
      _callState = CallState.active;
      _isVideoActive = widget.isVideoCall ?? false;
      _initAgora();
    } else {
      _loadChatUsers();
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // OPTIONS & LIST (Luma styled)
  // ═══════════════════════════════════════════════════════════════════════
  void _showCallOptions() {
    final callCode = CallService.generateChannelName();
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
                  if (code.isEmpty) return;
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
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _startOutgoingCall() async {
    _callId = '${DateTime.now().millisecondsSinceEpoch}_${_randomString(6)}';
    _channelName = 'call_$_callId';

    await _sendCallInvitation();
    _listenForAnswer();

    _timeoutTimer = Timer(const Duration(seconds: 45), () {
      if (mounted && _callState == CallState.outgoing) {
        _cancelCall();
        _goBackToList('No answer');
      }
    });
  }

  String _randomString(int length) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final rand = DateTime.now().millisecondsSinceEpoch;
    return List.generate(length, (i) => chars[(rand + i) % chars.length]).join();
  }

  Future<void> _sendCallInvitation() async {
    final authProvider = Provider.of<AuraAuthProvider>(context, listen: false);
    final currentUserId = authProvider.currentUserId;
    if (currentUserId == null || widget.targetUserId == null) return;

    try {
      final profile = await FirebaseFirestore.instance.collection('users').doc(currentUserId).get();
      final data = profile.data();

      String callerName = data?['username'] ??
          data?['display_name'] ??
          data?['displayName'] ??
          data?['name'] ??
          authProvider.userName ??
          authProvider.displayName ??
          'Unknown';

      // 1. RTDB signal (works when receiver's app is open/background)
      await CallNotificationService.sendCallFCM(
        targetUserId: widget.targetUserId!,
        callId: _callId!,
        callerId: currentUserId,
        callerName: callerName,
        callerAvatar: data?['avatar_url'] ?? data?['avatar_base64'],
        channelName: _channelName!,
        isVideoCall: widget.isVideoCall!,
      );

      // 2. Firestore call doc (GitHub Action sends FCM push when app is closed)
      await FirebaseFirestore.instance.collection('call_signals').add({
        'type': 'incoming_call',
        'target_user_id': widget.targetUserId,
        'call_id': _callId,
        'caller_id': currentUserId,
        'caller_name': callerName,
        'caller_avatar': data?['avatar_url'] ?? '',
        'channel_name': _channelName,
        'is_video_call': widget.isVideoCall == true ? 'true' : 'false',
        'sent_to_fcm': false,
        'created_at': FieldValue.serverTimestamp(),
      });

      // 3. Also write a live badge to the user doc for instant listener fallback
      await FirebaseFirestore.instance.collection('users').doc(widget.targetUserId).set({
        'incoming_call': {
          'call_id': _callId,
          'caller_id': currentUserId,
          'caller_name': callerName,
          'caller_avatar': data?['avatar_url'] ?? '',
          'channel_name': _channelName,
          'is_video_call': widget.isVideoCall == true,
          'at': FieldValue.serverTimestamp(),
        }
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Error sending call invitation: $e');
    }
  }

  void _listenForAnswer() {
    CallSignalingService.onCallSignal.listen((signal) {
      if (signal.type == CallSignalType.answered && signal.callId == _callId) {
        _timeoutTimer?.cancel();

        if (signal.accepted == true && mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => CallScreen.active(
                channelName: _channelName!,
                isVideoCall: widget.isVideoCall!,
                targetUserId: widget.targetUserId!,
                targetUserName: widget.targetUserName!,
              ),
            ),
          );
        } else if (mounted) {
          _goBackToList('Call declined');
        }
      }
    });
  }

  Future<void> _cancelCall() async {
    _timeoutTimer?.cancel();
    if (widget.targetUserId != null && _callId != null) {
      await CallSignalingService.endCall(targetUserId: widget.targetUserId!, callId: _callId!);
    }
  }

  void _goBackToList(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const CallScreen.pick()));
    }
  }

  void _startIncomingCallTimer() {
    _timeoutTimer = Timer(const Duration(seconds: 45), () {
      if (mounted && _callState == CallState.incoming) _declineCall();
    });
  }

  Future<void> _acceptCall() async {
    _timeoutTimer?.cancel();
    final signal = widget.incomingSignal!;

    await CallSignalingService.answerCall(
      callerId: signal.callerId!,
      callId: signal.callId!,
      accepted: true,
      channelName: signal.channelName!,
    );

    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => CallScreen.active(
            channelName: signal.channelName!,
            isVideoCall: signal.isVideoCall ?? false,
            targetUserId: signal.callerId!,
            targetUserName: signal.callerName ?? 'Unknown',
          ),
        ),
      );
    }
  }

  Future<void> _declineCall() async {
    _timeoutTimer?.cancel();
    final signal = widget.incomingSignal!;

    await CallSignalingService.answerCall(
      callerId: signal.callerId!,
      callId: signal.callId!,
      accepted: false,
      channelName: signal.channelName!,
    );

    await _saveMissedCallLog(signal);

    if (mounted) Navigator.pop(context);
  }

  Future<void> _saveMissedCallLog(CallSignal signal) async {
    try {
      final authProvider = Provider.of<AuraAuthProvider>(context, listen: false);
      final currentUserId = authProvider.currentUserId;
      if (currentUserId == null) return;

      await FirebaseFirestore.instance.collection('call_logs').add({
        'caller_id': signal.callerId,
        'receiver_id': currentUserId,
        'call_type': signal.isVideoCall == true ? 'video' : 'voice',
        'duration_seconds': 0,
        'status': 'missed',
        'created_at': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('Error saving missed call log: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // AGORA + LUMA-STYLED ACTIVE CALL UI
  // ═══════════════════════════════════════════════════════════════════════
  Future<void> _initAgora() async {
    await [Permission.microphone, Permission.camera].request();

    String token = '';
    try {
      final response = await http.get(Uri.parse(
          'https://aurachat-backend-5utu.onrender.com/api/moderation/agora-token?channelName=${widget.channelName}'));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        token = data['token'] ?? '';
      }
    } catch (e) {
      debugPrint('Token fetch error: $e');
    }

    _engine = _isVideoActive
        ? await CallService.createVideoClient(widget.channelName!)
        : await CallService.createVoiceClient(widget.channelName!);

    _engine!.registerEventHandler(RtcEngineEventHandler(
      onJoinChannelSuccess: (connection, elapsed) {
        setState(() => _localUserJoined = true);
      },
      onUserJoined: (connection, remoteUid, elapsed) {
        setState(() => _remoteUid = remoteUid);
        _startDurationTimer();
      },
      onUserOffline: (connection, remoteUid, reason) {
        setState(() => _remoteUid = null);
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) _endCall();
        });
      },
    ));

    await _engine!.joinChannel(
      token: token,
      channelId: widget.channelName!,
      uid: 0,
      options: const ChannelMediaOptions(),
    );

    setState(() => _initialized = true);
  }

  Future<void> _switchToVideoCall() async {
    final cam = await Permission.camera.request();
    if (!cam.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera permission is required')),
        );
      }
      return;
    }
    try {
      await _engine?.enableVideo();
      await _engine?.startPreview();
      await _engine?.muteLocalVideoStream(false);
      if (mounted) {
        setState(() {
          _isVideoActive = true;
          _cameraOff = false;
        });
      }
    } catch (e) {
      debugPrint('Switch to video failed: $e');
    }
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Screen share error: $e')),
        );
      }
    }
  }

  void _startDurationTimer() {
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _callDurationSeconds++);
    });
  }

  String _formatDuration(int seconds) {
    final mins = seconds ~/ 60;
    final secs = seconds % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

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
    _speakerOn = !_speakerOn;
    CallService.setSpeakerphone(_engine!, _speakerOn);
    setState(() {});
  }

  Future<void> _saveCallLog() async {
    final authProvider = Provider.of<AuraAuthProvider>(context, listen: false);
    final currentUserId = authProvider.currentUserId;
    if (currentUserId == null || widget.targetUserId == null) return;

    await FirebaseFirestore.instance.collection('call_logs').add({
      'caller_id': currentUserId,
      'receiver_id': widget.targetUserId,
      'call_type': _isVideoActive ? 'video' : 'voice',
      'duration_seconds': _callDurationSeconds,
      'status': _callDurationSeconds > 0 ? 'connected' : 'missed',
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _endCall() async {
    _durationTimer?.cancel();
    await _saveCallLog();

    if (widget.targetUserId != null && _callId != null) {
      await CallSignalingService.endCall(targetUserId: widget.targetUserId!, callId: _callId!);
    }

    _engine?.leaveChannel();
    _engine?.release();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timeoutTimer?.cancel();
    _durationTimer?.cancel();
    _engine?.leaveChannel();
    _engine?.release();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _callState == CallState.active) {
      _engine?.muteLocalVideoStream(true);
    } else if (state == AppLifecycleState.resumed && _callState == CallState.active) {
      if (!_cameraOff) _engine?.muteLocalVideoStream(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kDarkBg,
      body: switch (_callState) {
        CallState.options => _buildCallOptionsPlaceholder(),
        CallState.list => _buildCallList(),
        CallState.outgoing => _buildOutgoingCall(),
        CallState.incoming => _buildIncomingCall(),
        CallState.active => _buildActiveCall(),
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

  // ─── Outgoing screen ───
  Widget _buildOutgoingCall() {
    final name = widget.targetUserName ?? 'Unknown';
    final avatar = widget.targetUserAvatar;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Row(
              children: [
                _roundIcon(Icons.keyboard_arrow_down, () => Navigator.pop(context)),
                const Spacer(),
                Text(widget.isVideoCall == true ? 'Video calling...' : 'Voice calling...',
                    style: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 15)),
                const Spacer(),
                const SizedBox(width: 48),
              ],
            ),
          ),
          const Spacer(flex: 2),
          _avatar(avatar, name, 52),
          const SizedBox(height: 24),
          Text(name, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 10),
          Text(widget.isVideoCall == true ? 'Video calling...' : 'Voice calling...',
              style: const TextStyle(color: Colors.white54, fontSize: 15)),
          const Spacer(flex: 3),
          Padding(
            padding: const EdgeInsets.only(bottom: 48),
            child: _redEndButton(
              label: 'Cancel',
              onTap: () {
                _cancelCall();
                _goBackToList('Call cancelled');
              },
            ),
          ),
        ],
      ),
    );
  }

  // ─── Incoming screen ───
  Widget _buildIncomingCall() {
    final signal = widget.incomingSignal!;
    final name = signal.callerName ?? signal.callerId ?? 'Unknown';
    return SafeArea(
      child: Column(
        children: [
          const Spacer(flex: 2),
          _avatar(signal.callerAvatar, name, 56),
          const SizedBox(height: 24),
          Text(name, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 10),
          Text(signal.isVideoCall == true ? 'Incoming video call...' : 'Incoming voice call...',
              style: const TextStyle(color: Colors.white54, fontSize: 15)),
          const Spacer(flex: 3),
          Padding(
            padding: const EdgeInsets.only(bottom: 48),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _redEndButton(label: 'Decline', onTap: _declineCall),
                const SizedBox(width: 64),
                Column(
                  children: [
                    GestureDetector(
                      onTap: _acceptCall,
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: const BoxDecoration(color: Colors.green, shape: BoxShape.circle),
                        child: Icon(signal.isVideoCall == true ? Icons.videocam : Icons.call,
                            color: Colors.white, size: 30),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text('Accept', style: TextStyle(color: Colors.white70, fontSize: 13)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Active call: Luma styled WhatsApp dock ───
  Widget _buildActiveCall() {
    final name = widget.targetUserName ?? 'Unknown';
    if (!_initialized) {
      return const Center(
        child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation(_kAccent)),
      );
    }
    return SafeArea(
      child: Stack(
        children: [
          // Video layer
          _isVideoActive && !_isScreenSharing
              ? (_remoteUid != null
                  ? AgoraVideoView(
                      controller: VideoViewController.remote(
                        rtcEngine: _engine!,
                        canvas: VideoCanvas(uid: _remoteUid),
                        connection: RtcConnection(channelId: widget.channelName!),
                      ),
                    )
                  : const Center(
                      child: Text('Waiting for remote user...', style: TextStyle(color: Colors.white))))
              : Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _avatar(null, name, 50),
                      const SizedBox(height: 16),
                      Text(name, style: const TextStyle(fontSize: 22, color: Colors.white, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      Text(
                        _remoteUid != null
                            ? 'Connected • ${_formatDuration(_callDurationSeconds)}'
                            : 'Connecting...',
                        style: const TextStyle(color: Colors.white54),
                      ),
                    ],
                  ),
                ),

          // Local preview (when video active)
          if (_isVideoActive && !_isScreenSharing)
            Positioned(
              top: 80,
              left: 16,
              child: SizedBox(
                width: 110,
                height: 150,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: _localUserJoined
                      ? (_cameraOff
                          ? Container(
                              color: Colors.black,
                              child: const Center(
                                  child: Icon(Icons.videocam_off, color: Colors.white54)))
                          : AgoraVideoView(
                              controller: VideoViewController(
                                  rtcEngine: _engine!, canvas: const VideoCanvas(uid: 0)),
                            ))
                      : const Center(
                          child: CircularProgressIndicator(
                              valueColor: AlwaysStoppedAnimation(_kAccent))),
                ),
              ),
            ),

          // Screen share indicator
          if (_isScreenSharing)
            Positioned(
              top: 88,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: _kDockBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _kAccent),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.screen_share, size: 15, color: _kAccent),
                      SizedBox(width: 6),
                      Text('Sharing screen', style: TextStyle(color: Colors.white, fontSize: 12)),
                    ],
                  ),
                ),
              ),
            ),

          // Top bar (WhatsApp-like)
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: Row(
              children: [
                _roundIcon(Icons.close_fullscreen, () => Navigator.pop(context)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      Text(
                        _remoteUid != null
                            ? 'Connected • ${_formatDuration(_callDurationSeconds)}'
                            : 'Connecting...',
                        style: const TextStyle(color: Colors.white60, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                _roundIcon(Icons.person_add_alt, () {}),
              ],
            ),
          ),

          // Bottom control dock (Luma dark)
          Positioned(
            left: 12,
            right: 12,
            bottom: 14,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
              decoration: BoxDecoration(
                color: _kDockBg,
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withOpacity(0.45),
                      blurRadius: 20,
                      offset: const Offset(0, 6)),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _dockButton(
                        icon: _speakerOn ? Icons.headset : Icons.headset_off,
                        label: 'Speaker',
                        active: _speakerOn,
                        onTap: _toggleSpeaker,
                      ),
                      _dockButton(
                        icon: _isVideoActive
                            ? (_cameraOff ? Icons.videocam_off : Icons.videocam)
                            : Icons.videocam,
                        label: 'Video',
                        active: _isVideoActive && !_cameraOff,
                        onTap: () {
                          if (!_isVideoActive) {
                            _switchToVideoCall();
                          } else {
                            _toggleCamera();
                          }
                        },
                      ),
                      _dockButton(
                        icon: _muted ? Icons.mic_off : Icons.mic,
                        label: 'Mute',
                        active: _muted,
                        onTap: _toggleMute,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _dockButton(
                        icon: Icons.more_horiz,
                        label: 'More',
                        onTap: () {},
                      ),
                      _dockButton(
                        icon: _isScreenSharing ? Icons.stop_screen_share : Icons.screen_share,
                        label: 'Share',
                        active: _isScreenSharing,
                        onTap: _toggleScreenShare,
                      ),
                      Column(
                        children: [
                          GestureDetector(
                            onTap: _endCall,
                            child: Container(
                              width: 56,
                              height: 56,
                              decoration: const BoxDecoration(
                                color: Color(0xFFE53935),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.call_end, color: Colors.white, size: 28),
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text('End', style: TextStyle(color: Colors.white70, fontSize: 12)),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dockButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return GestureDetector(
      onTap: onTap,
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
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _roundIcon(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: _kCircleBg,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }

  Widget _avatar(String? url, String name, double radius) {
    return Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _kAccent,
        image: url != null && url.isNotEmpty
            ? DecorationImage(image: NetworkImage(url), fit: BoxFit.cover)
            : null,
      ),
      child: (url == null || url.isEmpty)
          ? Center(
              child: Text(
                name.isNotEmpty ? name[0].toUpperCase() : '?',
                style: TextStyle(fontSize: radius * 0.6, color: Colors.white, fontWeight: FontWeight.bold),
              ),
            )
          : null,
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
