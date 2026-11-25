// Sends a push to every recipient whenever a message is created.
const { onDocumentCreated } = require('firebase-functions/v2/firestore');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { getMessaging } = require('firebase-admin/messaging');

initializeApp();
const db = getFirestore();

const BAD_TOKEN = [
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
];

function previewOf(m) {
  switch (m.type || m.media_type || 'text') {
    case 'image': return '📷 Photo';
    case 'video': return '🎬 Video';
    case 'audio': return m.file_name ? `🎵 ${m.file_name}` : '🎤 Voice message';
    case 'gif': return 'GIF';
    case 'sticker': return 'Sticker';
    case 'file': return `📎 ${m.file_name || 'File'}`;
    default: return (m.text || 'New message').replace(/\*\*|__|`|\|\|/g, '');
  }
}

exports.onNewMessage = onDocumentCreated('chats/{chatId}/messages/{msgId}', async (event) => {
  const snap = event.data;
  if (!snap) return;
  const msg = snap.data();
  const { chatId, msgId } = event.params;

  // Skip system rows, deleted posts and scheduled posts (they are not live yet).
  if (msg.type === 'system' || msg.deleted_for_everyone || msg.scheduled_at) return;

  const chatSnap = await db.collection('chats').doc(chatId).get();
  if (!chatSnap.exists) return;
  const chat = chatSnap.data();

  const senderId = msg.sender_id;
  const muted = new Set(chat.muted_for || []);
  const recipients = (chat.participants || []).filter((id) => id !== senderId && !muted.has(id));
  if (!recipients.length) return;

  // ⚠️ Adjust these two lines to match how your chats are stored.
  const isChannel = chat.type === 'channel' || chat.is_channel === true;
  const isGroup = !isChannel && (chat.type === 'group' || chat.is_group === true || (chat.participants || []).length > 2);

  const sender = (await db.collection('users').doc(senderId).get()).data() || {};
  const senderName = sender.display_name || 'Someone';
  const body = previewOf(msg);
  const chatTitle = chat.name || chat.title || chat.group_name || '';
  const silent = msg.is_silent === true;

  const data = {
    kind: 'message',
    chatId,
    msgId,
    senderId: String(senderId || ''),
    senderName,
    senderAvatar: sender.avatar_url || '',
    chatTitle,
    chatAvatar: chat.avatar_url || chat.photo_url || '',
    isChannel: String(isChannel),
    isGroup: String(isGroup),
    body: isGroup ? `${senderName}: ${body}` : body,
    msgType: String(msg.type || 'text'),
    silent: String(silent),
    ts: String(Date.now()),
  };

  const messages = [];
  const tokenOwners = [];

  // Cap fan-out in this simple version; for huge channels move to FCM topics.
  for (const uid of recipients.slice(0, 500)) {
    const userSnap = await db.collection('users').doc(uid).get();
    if (userSnap.exists && userSnap.data().notifications_enabled === false) continue;
    const devices = await db.collection('users').doc(uid).collection('devices').get();
    for (const d of devices.docs) {
      const { token, platform } = d.data();
      if (!token) continue;
      tokenOwners.push({ uid, token });
      if (platform === 'ios') {
        // iOS shows the alert itself, grouped by thread-id, with the Reply category.
        messages.push({
          token,
          data,
          notification: {
            title: isChannel || isGroup ? chatTitle : senderName,
            body: data.body,
          },
          apns: {
            headers: { 'apns-priority': silent ? '5' : '10' },
            payload: {
              aps: {
                'thread-id': chatId,
                category: 'luma_message',
                'mutable-content': 1,
                ...(silent ? {} : { sound: 'default' }),
              },
            },
          },
        });
      } else {
        // Android gets DATA ONLY so the app builds the grouped, replyable notification.
        messages.push({ token, data, android: { priority: 'high', ttl: 3600 * 1000 } });
      }
    }
  }

  for (let i = 0; i < messages.length; i += 500) {
    const batch = messages.slice(i, i + 500);
    const res = await getMessaging().sendEach(batch);
    await Promise.all(
      res.responses.map(async (r, idx) => {
        if (!r.success && r.error && BAD_TOKEN.includes(r.error.code)) {
          const { uid, token } = tokenOwners[i + idx];
          await db.collection('users').doc(uid).collection('devices').doc(token).delete().catch(() => {});
        }
      })
    );
  }
});
