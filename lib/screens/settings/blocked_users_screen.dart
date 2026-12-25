import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../utils/luma_toast.dart';

class BlockedUsersScreen extends StatelessWidget {
  const BlockedUsersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uid = Provider.of<AuraAuthProvider>(context, listen: false).currentUserId;

    if (uid == null || uid.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Blocked Users')),
        body: const Center(child: Text('Sign in to manage blocked users.')),
      );
    }

    final userRef = FirebaseFirestore.instance.collection('users').doc(uid);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Blocked Users'),
        backgroundColor: theme.scaffoldBackgroundColor,
        elevation: 0,
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: userRef.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Could not load blocked users.'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final ids = (snapshot.data?.data()?['blocked_users'] as List? ?? const [])
              .map((value) => value.toString())
              .where((value) => value.isNotEmpty)
              .toSet()
              .toList();

          if (ids.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.block, size: 64, color: theme.colorScheme.onSurface.withOpacity(0.18)),
                    const SizedBox(height: 16),
                    Text('No blocked users', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text('People you block will appear here. You can unblock them at any time.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.55))),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            itemCount: ids.length,
            separatorBuilder: (_, __) => Divider(height: 1, color: theme.dividerColor),
            itemBuilder: (context, index) {
              final blockedId = ids[index];
              return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: FirebaseFirestore.instance.collection('users').doc(blockedId).get(),
                builder: (context, userSnapshot) {
                  final data = userSnapshot.data?.data() ?? const <String, dynamic>{};
                  final name = (data['display_name'] ?? data['name'] ?? data['username'] ?? 'Luma user').toString();
                  final avatar = data['avatar_url']?.toString() ?? '';
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.primary.withOpacity(0.12),
                      backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
                      child: avatar.isEmpty ? Icon(Icons.person, color: theme.colorScheme.primary) : null,
                    ),
                    title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(data['username'] == null ? 'Blocked account' : '@${data['username']}'),
                    trailing: TextButton(
                      onPressed: () async {
                        try {
                          await userRef.set({
                            'blocked_users': FieldValue.arrayRemove([blockedId]),
                            'updated_at': FieldValue.serverTimestamp(),
                          }, SetOptions(merge: true));
                          if (context.mounted) LumaToast.success(context, 'User unblocked');
                        } catch (_) {
                          if (context.mounted) LumaToast.error(context, 'Could not unblock user');
                        }
                      },
                      child: const Text('Unblock'),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
