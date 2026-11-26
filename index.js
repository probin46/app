// Luma Chat push functions
//  • onNewMessage        → push for every new (non-scheduled) message
//  • onMessageUpdated    → push when a scheduled post is "Sent now"
//  • sendDueScheduledPosts (every minute) → push when a scheduled post comes due
const { onDocumentCreated, onDocumentUpdated } = require('firebase-functions/v2/firestore');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue, Timestamp } = require('firebase-admin/firestore');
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

async function sendMessagePush(chatId, msgId, msg, { ignoreSchedule = false } = {}) {
  if (msg.type === 'system' || msg.deleted_for_everyone) return;
  if (!ignoreSchedule && msg.scheduled_at) return;

  const chatSnap = await db.collection('chats').doc(chatId).get();
  if (!chatSnap.exists) return;
  const chat = chatSnap.data();

  const senderId = msg.sender_id;
  const muted = new Set(chat.muted_for || []);
  const recipients = (chat.participants || []).filter((id) => id !== senderId && !muted.has(id));
  // ⚠️ Adjust these two lines to match how your chats are stored.
  const isChannel = chat.type === 'channel' || chat.is_channel === true;
  const isGroup = !isChannel && (chat.type === 'group' || chat.is_group === true || (chat.participants || []).length > 2);

  // Unread badges in the chat list: one counter per member on the chat itself
  // (not for channels, they use each phone's own read pointer).
  if (!isChannel) {
    const counters = {};
    for (const id of chat.participants || []) {
      if (id !== senderId) counters[`unread_counts.${id}`] = FieldValue.increment(1);
    }
    if (Object.keys(counters).length) await chatSnap.ref.update(counters).catch(() => {});
  }

  if (!recipients.length) return;

  const sender = (await db.collection('users').doc(senderId).get()).data() || {};
  const senderName = sender.display_name || 'Someone';
  const body = previewOf(msg);
  const chatTitle = chat.name || chat.title || chat.group_name || '';
  const silent = msg.is_silent === true;

  const baseData = {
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
    const userRef = db.collection('users').doc(uid);
    const userSnap = await userRef.get();
    if (userSnap.exists && userSnap.data().notifications_enabled === false) continue;

    // Running unread total for the app icon badge
    await userRef.set({ badge_count: FieldValue.increment(1) }, { merge: true });
    const badge = ((await userRef.get()).data() || {}).badge_count || 1;
    const data = { ...baseData, badge: String(badge) };

    const devices = await userRef.collection('devices').get();
    const found = new Map(); // token -> platform
    for (const d of devices.docs) {
      const x = d.data();
      if (x.token) found.set(x.token, x.platform || 'android');
    }
    // Older installs only saved a single `fcmToken` on the user document
    const legacy = userSnap.exists ? userSnap.data().fcmToken : null;
    if (legacy && !found.has(legacy)) found.set(legacy, userSnap.data().platform || 'android');

    for (const [token, platform] of found) {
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
                badge,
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
}

// ─── New message ───
exports.onNewMessage = onDocumentCreated('chats/{chatId}/messages/{msgId}', async (event) => {
  const snap = event.data;
  if (!snap) return;
  const msg = snap.data();
  const { chatId, msgId } = event.params;

  // Scheduled post: remember it, the scheduler below pushes it when it is due.
  if (msg.scheduled_at && msg.scheduled_at.toMillis() > Date.now()) {
    await db.collection('scheduled_pushes').doc(`${chatId}_${msgId}`).set({ chatId, msgId, due: msg.scheduled_at });
    return;
  }
  await sendMessagePush(chatId, msgId, msg);
});

// ─── Scheduled post sent early with "Send now" ───
exports.onMessageUpdated = onDocumentUpdated('chats/{chatId}/messages/{msgId}', async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  if (!before || !after) return;
  if (before.scheduled_at && !after.scheduled_at && !after.deleted_for_everyone) {
    const { chatId, msgId } = event.params;
    await db.collection('scheduled_pushes').doc(`${chatId}_${msgId}`).delete().catch(() => {});
    await sendMessagePush(chatId, msgId, after);
  }
});

// ─── Scheduled posts that came due (checked every minute) ───
exports.sendDueScheduledPosts = onSchedule('every 1 minutes', async () => {
  const due = await db.collection('scheduled_pushes').where('due', '<=', Timestamp.now()).limit(100).get();
  for (const d of due.docs) {
    const { chatId, msgId } = d.data();
    try {
      const msgSnap = await db.collection('chats').doc(chatId).collection('messages').doc(msgId).get();
      const msg = msgSnap.exists ? msgSnap.data() : null;
      // Skip posts that were deleted, or already sent early with "Send now"
      if (msg && !msg.deleted_for_everyone && msg.scheduled_at) {
        await sendMessagePush(chatId, msgId, msg, { ignoreSchedule: true });
        await db.collection('chats').doc(chatId).update({
          last_message: previewOf(msg),
          last_message_at: FieldValue.serverTimestamp(),
          last_message_sender_id: msg.sender_id,
        }).catch(() => {});
      }
    } catch (e) {
      console.error('scheduled push failed', chatId, msgId, e);
    }
    await d.ref.delete();
  }
});
