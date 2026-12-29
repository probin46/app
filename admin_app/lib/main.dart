import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;

const ownerEmail = 'nextechince@gmail.com';
const adminApi = 'https://luma-control-preview.vercel.app/api/admin';

Future<Map<String, dynamic>> adminRequest(Map<String, dynamic> body) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw StateError('Sign in required.');
  final token = await user.getIdToken(true);
  final response = await http.post(Uri.parse(adminApi), headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'}, body: jsonEncode(body)).timeout(const Duration(seconds: 25));
  final decoded = jsonDecode(response.body);
  final data = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
  if (response.statusCode < 200 || response.statusCode >= 300) throw Exception(data['error'] ?? 'Admin request failed (${response.statusCode}).');
  return data;
}

const firebaseOptions = FirebaseOptions(
  apiKey: 'AIzaSyAZFbGCXrbF0mP3-sHQiKf23lLfd-va5u0',
  appId: '1:162763403110:android:4a6cc9d38b387b663ea2a7',
  messagingSenderId: '162763403110',
  projectId: 'luma-chat-2b103',
  storageBucket: 'luma-chat-2b103.firebasestorage.app',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(options: firebaseOptions);
    runApp(const LumaAdminApp());
  } catch (error, stackTrace) {
    debugPrint('Luma Admin startup failed: $error');
    debugPrintStack(stackTrace: stackTrace);
    runApp(AdminStartupFailure(error: error.toString()));
  }
}

class AdminStartupFailure extends StatelessWidget {
  const AdminStartupFailure({super.key, required this.error});
  final String error;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: Scaffold(
      backgroundColor: const Color(0xff090b12),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off, size: 56, color: Colors.orangeAccent),
                const SizedBox(height: 18),
                const Text('Luma Admin could not connect',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                const Text(
                  'The app is still running. Check your internet connection and try again. If this continues, send this error to support.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70)),
                const SizedBox(height: 16),
                SelectableText(error,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: () => main(),
                  icon: const Icon(Icons.refresh),
                  label: const Text('RETRY')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class LumaAdminApp extends StatelessWidget {
  const LumaAdminApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Luma Admin',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true).copyWith(
      scaffoldBackgroundColor: const Color(0xff090b12),
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff8b72ff), brightness: Brightness.dark),
    ),
    home: const Gate(),
  );
}

class Gate extends StatelessWidget {
  const Gate({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: FirebaseAuth.instance.authStateChanges(),
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      final user = snapshot.data;
      if (user == null) return const OwnerAccessScreen();
      return OwnerClaimGate(user: user);
    },
  );
}

class OwnerClaimGate extends StatefulWidget {
  const OwnerClaimGate({super.key, required this.user});
  final User user;
  @override State<OwnerClaimGate> createState() => _OwnerClaimGateState();
}
class _OwnerClaimGateState extends State<OwnerClaimGate> {
  bool checking = true;
  bool allowed = false;
  @override void initState() { super.initState(); verify(); }
  Future<void> verify() async {
    try {
      final email = (widget.user.email ?? '').toLowerCase();
      if (email != ownerEmail) {
        allowed = false;
      } else {
        var result = await widget.user.getIdTokenResult(true);
        var claims = result.claims ?? {};
        if (claims['luma_admin'] != true || claims['luma_admin_role'] != 'owner') {
          await adminRequest({'action': 'bootstrap'});
          result = await widget.user.getIdTokenResult(true);
          claims = result.claims ?? {};
        }
        allowed = claims['luma_admin'] == true && claims['luma_admin_role'] == 'owner';
      }
    } catch (_) { allowed = false; }
    if (!allowed) await FirebaseAuth.instance.signOut();
    if (mounted) setState(() => checking = false);
  }
  @override Widget build(BuildContext context) {
    if (checking) return const Scaffold(body: Center(child:CircularProgressIndicator()));
    return allowed ? const AdminHome() : const OwnerAccessScreen();
  }
}

class OwnerAccessScreen extends StatefulWidget {
  const OwnerAccessScreen({super.key});
  @override State<OwnerAccessScreen> createState() => _OwnerAccessScreenState();
}
class _OwnerAccessScreenState extends State<OwnerAccessScreen> {
  final password = TextEditingController();
  bool busy = false;
  bool obscure = true;
  String? error;
  

  Future<void> submit() async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: ownerEmail, password: password.text);
      await adminRequest({'action': 'bootstrap'});
      await FirebaseAuth.instance.currentUser?.getIdToken(true);
    } on FirebaseAuthException catch (e) {
      setState(() => error = '${e.message ?? e.code} (${e.code})');
    } catch (e) {
      setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override void dispose() {
    password.dispose();
    super.dispose();
  }

  @override Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.admin_panel_settings, size: 64, color: Color(0xffb7a5ff)),
          const SizedBox(height: 18),
          const Text('Luma Admin', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text('Owner sign in',
            textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 24),
          const Text('Owner account', style: TextStyle(color: Colors.white60)),
          const SizedBox(height: 6),
          const Text(ownerEmail, style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 18),
          TextField(controller: password, obscureText: obscure,
            decoration: InputDecoration(labelText: 'Owner password', border: const OutlineInputBorder(),
              suffixIcon: IconButton(icon: Icon(obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => obscure = !obscure)))),
          const SizedBox(height: 14),
          if (error != null) Text(error!, style: const TextStyle(color: Colors.redAccent)),
          const SizedBox(height: 10),
          FilledButton(onPressed: busy ? null : submit,
            child: Text(busy ? 'PLEASE WAIT…' : 'SIGN IN')),
          const SizedBox(height: 12),
          const Text('Restricted to the platform Owner. Access is verified by the Luma Control server.',
            textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 11)),
        ]),
      ),
    ))),
  );
}

class AdminHome extends StatefulWidget {
  const AdminHome({super.key});
  @override State<AdminHome> createState() => _AdminHomeState();
}
class _AdminHomeState extends State<AdminHome> {
  String role = 'Checking…';
  Map<String, dynamic> metrics = {};
  bool loading = true;
  String? issue;
  final search = TextEditingController();
  @override void initState() { super.initState(); load(); }
  Future<void> load() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception('Owner is signed out. Please sign in again.');
      final token = await user.getIdTokenResult(true);
      final claims = token.claims ?? {};
      final r = claims['luma_admin_role']?.toString();
      if (r == null) throw Exception('No administrator role is assigned.');
      role = r;
      metrics = await adminRequest({'action': 'dashboard'});
    } catch (e) { issue = e.toString(); }
    if (mounted) setState(() => loading = false);
  }
  Future<void> action(String name, Map<String, dynamic> data) async {
    try {
      await adminRequest({'action': name, ...data});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Request completed.')));
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Action failed: $e')));
    }
  }
  void module(String key) {
    final target = TextEditingController();
    final detail = TextEditingController();
    final descriptions = <String,String>{
      'Users':'Search accounts, inspect account state, warnings, restrictions and ban history.',
      'Premium':'Review entitlement status and request time-limited admin grants or revocations.',
      'Official Status':'Publish view-only verified Luma Official updates to Stories and the official conversation.',
      'Moderation':'Review reports, handle appeals, restrict abusive accounts and audit decisions.',
      'Analytics':'Registration, engagement, Premium and platform usage metrics.',
      'App Control':'Feature flags, maintenance mode, supported versions and upload limits.',
      'Promotions':'Campaigns, referral rewards, promo codes and redemption monitoring.',
      'Support':'Support queue, assignment, escalation and resolution history.',
      'Devices & Sessions':'Review registered devices and revoke compromised sessions.',
      'Admin Accounts':'Owner-managed roles, suspension and access removal.',
      'Broadcast':'Targeted platform announcements and audience selection.',
      'Emergency Mode':'Publish urgent security or maintenance notices.',
      'Live Monitor':'Service health, delivery failures and error monitoring.',
      'Audit Log':'Immutable record of administrative actions.',
    };
    showModalBottomSheet(context:context, isScrollControlled:true, backgroundColor:const Color(0xff151927), builder:(ctx)=>Padding(
      padding: EdgeInsets.fromLTRB(22,22,22,MediaQuery.of(ctx).viewInsets.bottom+28),
      child: Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(key,style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
        const SizedBox(height:12), Text(descriptions[key] ?? 'Administration module'),
        const SizedBox(height:18),
        if (key == 'Users' || key == 'Premium' || key == 'Moderation' || key == 'Admin Accounts' || key == 'Devices & Sessions' || key == 'Promotions' || key == 'App Control')
          TextField(controller:target,decoration:const InputDecoration(labelText:'Target user UID / report ID',border:OutlineInputBorder())),
        if (key == 'Users' || key == 'Moderation' || key == 'Support' || key == 'Broadcast' || key == 'Official Status' || key == 'Emergency Mode')
          Padding(padding:const EdgeInsets.only(top:10),child:TextField(controller:detail,maxLines:3,decoration:InputDecoration(labelText:key == 'Broadcast' || key == 'Official Status' ? 'Message / content' : 'Reason / details',border:const OutlineInputBorder()))),
        if (key == 'Users') const SizedBox(height:10),
        if (key == 'Users') Wrap(spacing:8,runSpacing:8,children:[
          FilledButton(onPressed:()=>action('user_lookup',{'query':target.text.trim()}),child:const Text('Search')),
          OutlinedButton(onPressed:()=>action('users_list',{'limit':100}),child:const Text('Load users')),
          OutlinedButton(onPressed:()=>action('user_ban',{'uid':target.text.trim(),'reason':detail.text}),child:const Text('Ban')),
          OutlinedButton(onPressed:()=>action('user_unban',{'uid':target.text.trim(),'reason':detail.text}),child:const Text('Unban')),
          OutlinedButton(onPressed:()=>action('user_restrict',{'uid':target.text.trim(),'messaging':true,'calling':true,'groups':true,'reason':detail.text}),child:const Text('Restrict')),
          OutlinedButton(onPressed:()=>action('user_restrict',{'uid':target.text.trim(),'messaging':false,'calling':false,'groups':false,'reason':'Restrictions cleared'}),child:const Text('Clear restrictions')),
        ]),
        if (key == 'Premium') Wrap(spacing:8,runSpacing:8,children:[7,30,90,365].map((d)=>ActionChip(label:Text('Grant $d days'),onPressed:()=>action('premium_grant',{'uid':target.text.trim(),'days':d}))).toList()..add(ActionChip(label:const Text('Revoke admin grant'),onPressed:()=>action('premium_revoke_admin_grant',{'uid':target.text.trim()})))),
        if (key == 'Official Status') Wrap(spacing:8,children:[FilledButton(onPressed:()=>action('official_status_draft',{'body':detail.text}),child:const Text('Save draft')),FilledButton(onPressed:()=>action('official_status_publish',{'body':detail.text}),child:const Text('Publish status')),OutlinedButton(onPressed:()=>action('official_status_list',{}),child:const Text('View statuses'))]),
        if (key == 'Moderation') Wrap(spacing:8,children:[FilledButton(onPressed:()=>action('reports_list',{}),child:const Text('Load reports')),FilledButton(onPressed:()=>action('report_resolve',{'reportId':target.text.trim(),'resolution':detail.text}),child:const Text('Resolve report'))]),
        if (key == 'App Control') Wrap(spacing:8,children:[FilledButton(onPressed:()=>action('app_flag_set',{'key':target.text.trim(),'enabled':true}),child:const Text('Enable')),OutlinedButton(onPressed:()=>action('app_flag_set',{'key':target.text.trim(),'enabled':false}),child:const Text('Disable')),OutlinedButton(onPressed:()=>action('app_flags_list',{}),child:const Text('Load flags'))]),
        if (key == 'Broadcast') Wrap(spacing:8,children:[FilledButton(onPressed:()=>action('broadcast_draft',{'audience':'all','title':'Luma Official','body':detail.text}),child:const Text('Save draft')),FilledButton(onPressed:()=>action('broadcast_publish',{'audience':'all','title':'Luma Official','body':detail.text}),child:const Text('Publish now'))]),
        if (key == 'Support') Wrap(spacing:8,children:[FilledButton(onPressed:()=>action('support_tickets_list',{}),child:const Text('Load tickets')),FilledButton(onPressed:()=>action('support_ticket_update',{'ticketId':target.text.trim(),'status':'in_progress'}),child:const Text('Assign to me')),OutlinedButton(onPressed:()=>action('support_ticket_update',{'ticketId':target.text.trim(),'status':'resolved'}),child:const Text('Resolve'))]),
        if (key == 'Emergency Mode') Wrap(spacing:8,children:[FilledButton(onPressed:()=>action('emergency_draft',{'body':detail.text}),child:const Text('Save draft')),FilledButton(onPressed:()=>action('emergency_publish',{'body':detail.text}),child:const Text('Publish notice'))]),
        if (key == 'Admin Accounts' && role == 'owner') Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          FilledButton(onPressed:()=>action('admin_management_open',{}),child:const Text('Open administrator management')),
          const SizedBox(height:8),
          TextField(controller:detail,decoration:const InputDecoration(labelText:'Role: admin / moderator / support / analyst',border:OutlineInputBorder())),
          const SizedBox(height:8),
          FilledButton(onPressed:()=>action('admin_set_role',{'uid':target.text.trim(),'role':detail.text.trim().toLowerCase()}),child:const Text('Assign administrator role')),
          OutlinedButton(onPressed:()=>action('admin_suspend',{'uid':target.text.trim()}),child:const Text('Suspend administrator')),
          OutlinedButton(onPressed:()=>action('admin_remove',{'uid':target.text.trim()}),child:const Text('Remove administrator')),
        ]),
        if (key == 'Analytics' || key == 'Live Monitor') FilledButton(onPressed:()=>action('analytics_summary',{}),child:const Text('Load live analytics')),
        if (key == 'Promotions') Wrap(spacing:8,children:[
          FilledButton(onPressed:()=>action('promotion_create',{'code':target.text.trim(),'days':30,'max_uses':1}),child:const Text('Create 30-day code')),
          OutlinedButton(onPressed:()=>action('promotion_list',{}),child:const Text('Load promotion codes')),
          OutlinedButton(onPressed:()=>action('promotion_set_status',{'code':target.text.trim(),'status':'disabled'}),child:const Text('Disable code')),
        ]),
        if (key == 'Devices & Sessions') Wrap(spacing:8,children:[
          FilledButton(onPressed:()=>action('device_sessions_list',{'uid':target.text.trim()}),child:const Text('Load devices')),
          OutlinedButton(onPressed:()=>action('device_sessions_revoke',{'uid':target.text.trim()}),child:const Text('Revoke all sessions')),
        ]),
        if (key == 'Audit Log') FilledButton(onPressed:()=>action('audit_list',{}),child:const Text('Load audit log')),
        const SizedBox(height:10),
        const Text('Sensitive changes are executed and validated by the authenticated Luma Control server.',style:TextStyle(color:Colors.white38,fontSize:11)),
      ]),
    ));
  }
  @override Widget build(BuildContext context) {
    final modules = <(String,IconData)>[
      ('Users',Icons.people_alt),('Premium',Icons.workspace_premium),('Official Status',Icons.verified),
      ('Moderation',Icons.gavel),('Analytics',Icons.query_stats),('App Control',Icons.tune),
      ('Promotions',Icons.card_giftcard),('Support',Icons.support_agent),('Devices & Sessions',Icons.devices),
      ('Broadcast',Icons.campaign),('Emergency Mode',Icons.warning_amber),
      ('Live Monitor',Icons.monitor_heart),('Audit Log',Icons.receipt_long),
    ];
    return Scaffold(appBar:AppBar(title:const Text('Luma Admin'),actions:[IconButton(onPressed:()=>FirebaseAuth.instance.signOut(),icon:const Icon(Icons.logout))]),
      body:RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[
        Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xff33275e),Color(0xff17203a)]),borderRadius:BorderRadius.circular(20)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('PLATFORM OVERVIEW',style:TextStyle(letterSpacing:1.5,color:Colors.white70,fontSize:11)),
          const SizedBox(height:8),Text('Welcome, $role',style:const TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
          const SizedBox(height:5),Text(FirebaseAuth.instance.currentUser?.email ?? '',style:const TextStyle(color:Colors.white70)),
        ])),
        const SizedBox(height:16),
        if (loading) const Center(child:Padding(padding:EdgeInsets.all(20),child:CircularProgressIndicator())),
        if (issue != null) Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Dashboard data unavailable: $issue'),const SizedBox(height:8),TextButton.icon(onPressed:load,icon:const Icon(Icons.refresh),label:const Text('Retry'))]))),
        GridView.count(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisCount:2,childAspectRatio:1.75,crossAxisSpacing:10,mainAxisSpacing:10,children:[
          metric('Users',metrics['users']),metric('Premium',metrics['premium']),metric('Groups / Channels',metrics['communities']),metric('Reports',metrics['reports']),
        ]),
        const SizedBox(height:22),const Text('COMMAND MODULES',style:TextStyle(fontSize:12,letterSpacing:1.4,color:Colors.white60)),
        const SizedBox(height:12),
        GridView.builder(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),itemCount:modules.length,gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:2,mainAxisSpacing:10,crossAxisSpacing:10,childAspectRatio:1.4),itemBuilder:(ctx,i)=>InkWell(onTap:()=>module(modules[i].$1),borderRadius:BorderRadius.circular(16),child:Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.center,children:[Icon(modules[i].$2,color:const Color(0xffb7a5ff),size:26),const SizedBox(height:10),Text(modules[i].$1,style:const TextStyle(fontWeight:FontWeight.w700)),const SizedBox(height:3),const Text('Open module',style:TextStyle(color:Colors.white38,fontSize:11))]))))),
        const SizedBox(height:16),const Text('Owner account provisioning uses the allowlisted email and server-issued claims. No privileged service credentials are bundled.',style:TextStyle(color:Colors.white38,fontSize:11)),
      ])));
  }
  Widget metric(String label,dynamic value)=>Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.center,children:[Text(label,style:const TextStyle(color:Colors.white60,fontSize:12)),const SizedBox(height:5),Text(value?.toString() ?? '—',style:const TextStyle(fontSize:23,fontWeight:FontWeight.bold))])));
}
