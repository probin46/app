import 'dart:convert';
import 'dart:math';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../utils/luma_toast.dart';
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});
  @override State<DevicesScreen> createState()=>_DevicesScreenState();
}
class _DevicesScreenState extends State<DevicesScreen> {
  static const _api='https://luma-control-preview.vercel.app/api/device';
  bool _loading=true,_scanning=false,_handled=false;
  final _devices=<Map<String,dynamic>>[];
  final _scanner=MobileScannerController();
  @override void initState(){super.initState();_start();}
  Future<void> _start() async { await _registerCurrentDevice(); await _load(); }
  Future<void> _registerCurrentDevice() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var id = prefs.getString('luma_device_id');
      if (id == null || id.isEmpty) {
        id = 'luma_' + DateTime.now().microsecondsSinceEpoch.toRadixString(36) + Random.secure().nextInt(0x7fffffff).toRadixString(36);
        await prefs.setString('luma_device_id', id);
      }
      final token = await _token();
      final r = await http.post(Uri.parse(_api), headers: {'Authorization':'Bearer $token','Content-Type':'application/json'},
        body: jsonEncode({'action':'register','device_id':id,'device_name':kIsWeb?'Luma Chat browser':'Luma Chat phone','platform':kIsWeb?'web':'mobile'}));
      if (r.statusCode != 200) { final d=jsonDecode(r.body) as Map<String,dynamic>; throw Exception(d['error'] ?? 'Could not register this device.'); }
    } catch (e) { if (mounted) LumaToast.error(context, e.toString().replaceFirst('Exception: ','')); }
  }
  @override void dispose(){_scanner.dispose();super.dispose();}
  Future<String> _token() async {
    final user=FirebaseAuth.instance.currentUser;
    if(user==null)throw Exception('Sign in with your Luma account first.');
    final token=await user.getIdToken();
    if(token==null||token.isEmpty)throw Exception('Could not verify your Luma account.');
    return token;
  }
  Future<void> _load() async {
    if(mounted)setState(()=>_loading=true);
    try{
      final token=await _token();
      final r=await http.get(Uri.parse('$_api?action=list'),headers:{'Authorization':'Bearer $token'}).timeout(const Duration(seconds:15));
      final d=jsonDecode(r.body) as Map<String,dynamic>;
      if(r.statusCode!=200)throw Exception(d['error']??'Could not load devices.');
      if(!mounted)return;
      setState(()=>_devices..clear()..addAll((d['devices'] as List? ?? []).whereType<Map>().map((x)=>Map<String,dynamic>.from(x))));
    }catch(e){if(mounted)LumaToast.error(context,e.toString().replaceFirst('Exception: ',''));}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  Future<void> _revoke(Map<String,dynamic> device) async {
    final id=device['device_id']?.toString()??'';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Remove device?'),
      content:Text('Remove ${device['device_name']??'this device'} from your linked devices?'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Remove'))]));
    if(ok!=true||id.isEmpty)return;
    try{
      final token=await _token();
      final r=await http.post(Uri.parse(_api),headers:{'Authorization':'Bearer $token','Content-Type':'application/json'},body:jsonEncode({'action':'revoke','device_id':id}));
      final d=jsonDecode(r.body) as Map<String,dynamic>;
      if(r.statusCode!=200)throw Exception(d['error']??'Could not remove device.');
      if(mounted)LumaToast.success(context,'Device removed');
      await _load();
    }catch(e){if(mounted)LumaToast.error(context,e.toString().replaceFirst('Exception: ',''));}
  }
  Future<void> _detect(BarcodeCapture capture) async {
    if(_handled)return;
    final raw=capture.barcodes.map((b)=>b.rawValue).firstWhere((v)=>v!=null&&v.trim().isNotEmpty,orElse:()=>null);
    if(raw==null)return;
    final uri=Uri.tryParse(raw.trim());
    if(uri==null||uri.scheme!='luma-device'||uri.host!='link'||uri.pathSegments.isEmpty)return;
    final id=uri.pathSegments.first,secret=uri.queryParameters['secret'];
    if(secret==null||secret.isEmpty)return;
    _handled=true;
    try{
      final token=await _token();
      final r=await http.post(Uri.parse(_api),headers:{'Authorization':'Bearer $token','Content-Type':'application/json'},
        body:jsonEncode({'action':'approve','session_id':id,'secret':secret,'device_name':'Luma Chat phone','platform':'mobile'})).timeout(const Duration(seconds:15));
      final d=jsonDecode(r.body) as Map<String,dynamic>;
      if(r.statusCode!=200)throw Exception(d['error']??'Could not link this device.');
      if(!mounted)return;
      setState(()=>_scanning=false);
      LumaToast.success(context,'Browser approved. You can now use Luma Chat on it.');
      await _load();
    }catch(e){_handled=false;if(mounted)LumaToast.error(context,e.toString().replaceFirst('Exception: ',''));}
  }
  String _date(dynamic value){final d=DateTime.tryParse(value?.toString()??'');return d==null?'Not available':d.toLocal().toString().substring(0,16);}
  @override Widget build(BuildContext context){
    final theme=Theme.of(context);
    return Scaffold(appBar:AppBar(title:const Text('Devices')),
      body:_scanning?Stack(children:[
        MobileScanner(controller:_scanner,onDetect:_detect),
        Positioned(left:16,right:16,bottom:24,child:FilledButton.icon(onPressed:()=>setState(()=>_scanning=false),icon:const Icon(Icons.close),label:const Text('Cancel scanning'))),
      ]):RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(16),children:[
        Card(child:ListTile(leading:const Icon(Icons.qr_code_scanner_rounded),title:const Text('Link a device'),subtitle:const Text('Scan the QR code shown on your Luma Chat website.'),trailing:const Icon(Icons.chevron_right),onTap:()=>setState(()=>_scanning=true))),
        const SizedBox(height:18),
        Text('Connected devices',style:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.bold)),
        const SizedBox(height:8),
        if(_loading)const Padding(padding:EdgeInsets.all(28),child:Center(child:CircularProgressIndicator()))
        else if(_devices.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Text('No linked devices yet.',textAlign:TextAlign.center))
        else ..._devices.map((device){
          final platform=(device['platform']??'unknown').toString();
          final revoked=device['revoked']==true;
          return Card(child:ListTile(
            leading:Icon(platform=='web'?Icons.language_rounded:Icons.smartphone_rounded),
            title:Text((device['device_name']??'Unknown device').toString()),
            subtitle:Text('${platform.toUpperCase()} • Last active: ${_date(device['last_seen'])}\nLocation: not shared',maxLines:2,overflow:TextOverflow.ellipsis),
            isThreeLine:true,
            trailing:revoked?const Text('Removed'):IconButton(tooltip:'Remove device',icon:const Icon(Icons.logout_rounded,color:Colors.redAccent),onPressed:()=>_revoke(device))));
        }),
        const SizedBox(height:12),
        Text('Location is private by default. A device location is shown only when that device explicitly shares it.',style:theme.textTheme.bodySmall?.copyWith(color:theme.hintColor)),
      ])));
  }
}
