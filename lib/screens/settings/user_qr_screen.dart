import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as flutter_contacts;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../utils/luma_toast.dart';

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
    final raw = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .firstWhere((value) => value != null && value.trim().isNotEmpty,
            orElse: () => null);
    if (raw == null) return;

    var uid = raw.trim();
    if (uid.startsWith('luma://user/')) {
      uid = uid.substring('luma://user/'.length);
    } else {
      return;
    }

    final auth = context.read<LumaAuthProvider>();
    final myUid = auth.user?.uid ?? auth.mockUserId;
    if (myUid == null || uid == myUid) {
      if (mounted) LumaToast.warning(context, 'Scan another Luma user QR code');
      return;
    }

    _handled = true;
    try {
      final userDoc =
          await FirebaseFirestore.instance.collection('users').doc(uid).get();
      if (!userDoc.exists) {
        throw Exception('This QR code does not belong to a Luma user.');
      }
      final data = userDoc.data() ?? <String, dynamic>{};
      final displayName =
          (data['display_name'] ?? data['username'] ?? 'Luma user').toString();
      final phone = (data['phone'] ?? data['phone_number'] ?? '').toString();

      await FirebaseFirestore.instance
          .collection('users')
          .doc(myUid)
          .collection('contacts')
          .doc(uid)
          .set({
        'display_name': displayName,
        'contact_user_id': uid,
        'avatar_url': data['avatar_url'],
        if (phone.isNotEmpty) 'phone_number': phone,
        'created_at': FieldValue.serverTimestamp(),
        'source': 'qr_code',
      }, SetOptions(merge: true));

      // Also save to the phone address book when the QR profile exposes a number.
      if (phone.isNotEmpty) {
        final permission = await Permission.contacts.request();
        if (permission.isGranted) {
          final contact = flutter_contacts.Contact()
            ..name.first = displayName
            ..phones = [flutter_contacts.Phone(phone)];
          await contact.insert();
        }
      }

      if (!mounted) return;
      LumaToast.success(context, 'Added $displayName to your Luma contacts');
      Navigator.pop(context, true);
    } catch (error) {
      _handled = false;
      if (mounted) {
        LumaToast.error(
          context,
          error.toString().replaceFirst('Exception: ', ''),
        );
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
          : Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Let someone scan this code to add you to their Luma contacts.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15),
                    ),
                    const SizedBox(height: 24),
                    if (uid.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: QrImageView(
                          data: 'luma://user/$uid',
                          version: QrVersions.auto,
                          size: 230,
                          backgroundColor: Colors.white,
                        ),
                      )
                    else
                      const Text('Sign in to create your personal QR code'),
                    const SizedBox(height: 18),
                    Text(
                      user?.displayName ?? 'Your Luma account',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: uid.isEmpty
                          ? null
                          : () => setState(() {
                                _scanning = true;
                                _handled = false;
                              }),
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('Scan someone’s QR code'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
