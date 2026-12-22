import 'dart:math';
import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CallService {
  static String? _appId;

  static void initialize(String appId) {
    _appId = appId;
  }

  /// Enforce Owner call controls even when a call is started outside the
  /// standard /calls route (for example, from a chat or profile shortcut).
  static Future<void> _assertCallsAllowed() async {
    final flag = await FirebaseFirestore.instance
        .collection('app_remote_config')
        .doc('calls_enabled')
        .get();
    if (flag.exists && flag.data()?['enabled'] != true) {
      throw StateError('Calling has been disabled by Luma.');
    }
    var uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      final prefs = await SharedPreferences.getInstance();
      uid = prefs.getString('mock_user_id');
    }
    if (uid == null || uid.isEmpty) return;
    final user = await FirebaseFirestore.instance.collection('users').doc(uid).get();
    final data = user.data() ?? <String, dynamic>{};
    if (data['account_status'] == 'banned') {
      throw StateError('This account has been disabled.');
    }
    if (data['calling_restricted'] == true) {
      throw StateError('Calling is restricted for this account.');
    }
  }

  static String generateChannelName() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final random = Random();
    return List.generate(10, (_) => chars[random.nextInt(chars.length)]).join();
  }

  static Future<RtcEngine> createVideoClient(String channelName) async {
    await _assertCallsAllowed();
    if (_appId == null) throw Exception('CallService not initialized');
    await [Permission.microphone, Permission.camera].request();

    final engine = createAgoraRtcEngine();
    await engine.initialize(RtcEngineContext(
      appId: _appId!,
      channelProfile: ChannelProfileType.channelProfileCommunication,
    ));

    await engine.enableAudio();
    await engine.enableVideo();
    await engine.startPreview();

    await engine.setAudioProfile(
      profile: AudioProfileType.audioProfileDefault,
      scenario: AudioScenarioType.audioScenarioGameStreaming,
    );

    await engine.setVideoEncoderConfiguration(
      const VideoEncoderConfiguration(
        dimensions: VideoDimensions(width: 640, height: 360),
        frameRate: 15,
        bitrate: 0,
      ),
    );

    return engine;
  }

  static Future<RtcEngine> createVoiceClient(String channelName) async {
    await _assertCallsAllowed();
    if (_appId == null) throw Exception('CallService not initialized');
    await Permission.microphone.request();

    final engine = createAgoraRtcEngine();
    await engine.initialize(RtcEngineContext(
      appId: _appId!,
      channelProfile: ChannelProfileType.channelProfileCommunication,
    ));

    await engine.enableAudio();
    await engine.disableVideo();

    await engine.setAudioProfile(
      profile: AudioProfileType.audioProfileSpeechStandard,
      scenario: AudioScenarioType.audioScenarioGameStreaming,
    );

    return engine;
  }

  static Future<void> setSpeakerphone(RtcEngine engine, bool enabled) async {
    await engine.setEnableSpeakerphone(enabled);
  }

  static Future<void> joinChannel({
    required RtcEngine engine,
    required String channelName,
    required String token,
    required int uid,
    required bool isVideoCall,
  }) async {
    await _assertCallsAllowed();
    await engine.joinChannel(
      token: token,
      channelId: channelName,
      uid: uid,
      options: ChannelMediaOptions(
        channelProfile: ChannelProfileType.channelProfileCommunication,
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
        publishCameraTrack: isVideoCall,
        publishMicrophoneTrack: true,
        autoSubscribeAudio: true,
        autoSubscribeVideo: isVideoCall,
      ),
    );
  }

  // ✅ Correct for agora_rtc_engine 6.6.4
  // ScreenCaptureParameters2 uses: captureAudio, captureVideo, videoParams (ScreenVideoParameters)
  static Future<void> startScreenShare(RtcEngine engine) async {
    await engine.startScreenCapture(
      const ScreenCaptureParameters2(
        captureAudio: true,
        captureVideo: true,
        videoParams: ScreenVideoParameters(
          dimensions: VideoDimensions(width: 720, height: 1280),
          frameRate: 15,
        ),
      ),
    );
    await engine.updateChannelMediaOptions(
      const ChannelMediaOptions(
        publishScreenCaptureVideo: true,
        publishCameraTrack: false,
        publishMicrophoneTrack: true,
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
      ),
    );
  }

  static Future<void> stopScreenShare(RtcEngine engine, {required bool cameraOn}) async {
    await engine.stopScreenCapture();
    await engine.updateChannelMediaOptions(
      ChannelMediaOptions(
        publishScreenCaptureVideo: false,
        publishCameraTrack: cameraOn,
        publishMicrophoneTrack: true,
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
      ),
    );
  }

  static Future<void> leaveChannel(RtcEngine engine) async {
    await engine.leaveChannel();
    await engine.release();
  }
}
