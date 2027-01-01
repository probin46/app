import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';
class DeviceLinkWebScreen extends StatefulWidget {
  const DeviceLinkWebScreen({super.key});
  @override State<DeviceLinkWebScreen> createState() => _DeviceLinkWebScreenState();
}
class _DeviceLinkWebScreenState extends State<DeviceLinkWebScreen> {
  static const _api = 'https://luma-control-preview.vercel.app/api/device';
  Timer? _timer; String? _id, _secret, _error; DateTime? _expires;
  bool _loading = true, _busy = false, _linked = false;
  @override void initState() { super.initState(); _create(); }
  @override void dispose() { _timer?.cancel(); super.dispose(); }
  Future<void> _create() async {
    _timer?.cancel();
    if (mounted) setState(() { _loading=true; _error=null; _id=null; _secret=null; });
    try {
      final r=await http.post(Uri.parse(_api),headers:{'Content-Type':'application/json'},body:jsonEncode({'action':'create'})).timeout(const Duration(seconds:15));
      final d=jsonDecode(r.body) as Map<String,dynamic>;
      if(r.statusCode!=200||d['ok']!=true) throw Exception(d['error']??'Could not create QR code.');
      if(!mounted)return;
      setState((){_id=d['session_id']?.toString();_secret=d['secret']?.toString();_expires=DateTime.tryParse(d['expires_at']?.toString()??'');_loading=false;});
      if(_id==null||_secret==null)throw Exception('Invalid link response.');
      _timer=Timer.periodic(const Duration(seconds:2),(_)=>_poll());
    } catch(e){if(mounted)setState(()=>_error=e.toString().replaceFirst('Exception: ',''));}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  Future<void> _poll() async {
    if(_busy||_linked||_id==null||_secret==null)return;
    if(_expires!=null&&DateTime.now().isAfter(_expires!)){_timer?.cancel();if(mounted)setState(()=>_error='QR code expired. Generate a new one.');return;}
    _busy=true;
    try{
      final uri=Uri.parse(_api).replace(queryParameters:{'action':'poll','id':_id!,'secret':_secret!});
      final r=await http.get(uri).timeout(const Duration(seconds:12));final d=jsonDecode(r.body) as Map<String,dynamic>;
      if(d['status']=='approved'&&d['custom_token'] is String){_linked=true;_timer?.cancel();await FirebaseAuth.instance.signInWithCustomToken(d['custom_token'] as String);if(mounted)Navigator.pushNamedAndRemoveUntil(context,'/',(_)=>false);}
      else if(r.statusCode==410||d['status']=='expired'){_timer?.cancel();if(mounted)setState(()=>_error='QR code expired. Generate a new one.');}
    }catch(e){debugPrint('Luma link poll: $e');}finally{_busy=false;}
  }
  @override Widget build(BuildContext context){
    final theme=Theme.of(context);final qr=_id==null||_secret==null?null:'luma-device://link/$_id?secret=$_secret';
    return Scaffold(appBar:AppBar(title:const Text('Link a device')),body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:520),child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
      const Icon(Icons.devices_other_rounded,size:42),const SizedBox(height:16),
      Text('Link this browser to Luma Chat',style:theme.textTheme.titleLarge?.copyWith(fontWeight:FontWeight.bold),textAlign:TextAlign.center),const SizedBox(height:8),
      Text('Open Luma Chat on your phone, go to Settings → Devices → Link a device, then scan this code.',textAlign:TextAlign.center,style:theme.textTheme.bodyMedium?.copyWith(color:theme.colorScheme.onSurface.withOpacity(.65))),const SizedBox(height:28),
      if(_loading)const CircularProgressIndicator()
      else if(_error!=null)...[Text(_error!,textAlign:TextAlign.center,style:const TextStyle(color:Colors.redAccent)),const SizedBox(height:14),FilledButton.icon(onPressed:_create,icon:const Icon(Icons.refresh),label:const Text('Generate new QR code'))]
      else if(qr!=null)...[Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(20)),child:QrImageView(data:qr,size:240,backgroundColor:Colors.white)),const SizedBox(height:16),const Row(mainAxisAlignment:MainAxisAlignment.center,children:[SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)),SizedBox(width:10),Text('Waiting for approval on your phone…')]),if(_expires!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text('Expires at \${TimeOfDay.fromDateTime(_expires!).format(context)}',style:theme.textTheme.bodySmall?.copyWith(color:theme.hintColor))),TextButton(onPressed:_create,child:const Text('Refresh QR code'))]
    ])))));
  }
}
