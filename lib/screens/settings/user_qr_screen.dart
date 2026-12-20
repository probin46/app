import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../chat/chat_screen.dart';

class UserQrScreen extends StatefulWidget {
  const UserQrScreen({super.key});

  @override
  State<UserQrScreen> createState() => _UserQrScreenState();
}

class _UserQrScreenState extends State<UserQrScreen> {
  bool _scanning = false;
  bool _handled = false;
  final MobileScannerController _scanner = MobileScannerController();

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handled) return;
    final raw = capture.barcodes.map((b) => b.rawValue).firstWhere(
      (v) => v != null && v.trim().isNotEmpty, orElse: () => null);
    if (raw == null) return;
    var uid = raw.trim();
    if (uid.startsWith('luma://user/')) uid = uid.substring('luma://user/'.length);
    if (uid.isEmpty) return;
    final me = context.read<LumaAuthProvider>().user?.uid ??
        context.read<LumaAuthProvider>().mockUserId;
    if (me == null || uid == me) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Scan another Luma user QR code')));
      return;
    }
    _handled = true;
    try {
      final user = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      if (!user.exists) throw Exception('This QR code is not a Luma user');
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(otherUserId: uid,
          chatName: (user.data()?['display_name'] ?? user.data()?['username'] ?? 'Luma user').toString(),
          chatAvatar: user.data()?['avatar_url']?.toString()),
      ));
      if (mounted) setState(() { _handled = false; _scanning = false; });
    } catch (e) {
      _handled = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
        setState(() => _scanning = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<LumaAuthProvider>();
    final uid = auth.user?.uid ?? auth.mockUserId ?? '';
    final user = auth.user;
    return Scaffold(
      appBar: AppBar(title: Text(_scanning ? 'Scan a Luma QR' : 'My Luma QR')),
      body: _scanning
        ? MobileScanner(controller: _scanner, onDetect: _onDetect)
        : Center(child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Text('Let someone scan this code to open a chat with you.',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 15)),
              const SizedBox(height: 24),
              if (uid.isNotEmpty) Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
                child: QrImageView(data: 'luma://user/$uid', version: QrVersions.auto,
                  size: 230, backgroundColor: Colors.white),
              ) else const Text('Sign in to create your personal QR code'),
              const SizedBox(height: 18),
              Text(user?.displayName ?? 'Your Luma account',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 24),
              FilledButton.icon(onPressed: uid.isEmpty ? null : () => setState(() { _scanning = true; _handled = false; }),
                icon: const Icon(Icons.qr_code_scanner), label: const Text('Scan someone’s QR code')),
            ]),
          )),
    );
  }
}
