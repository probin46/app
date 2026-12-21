const admin = require('firebase-admin');
const { onDocumentCreated } = require('firebase-functions/v2/firestore');
const { onCall, HttpsError } = require('firebase-functions/v2/https');

admin.initializeApp();
const db = admin.firestore();
const messaging = admin.messaging();

const BAD_TOKEN = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
]);

function previewOf(message) {
  const type = String(message.type || message.media_type || 'text').toLowerCase();
  if (type === 'image') return '📷 Photo';
  if (type === 'video') return '🎥 Video';
  if (type === 'audio' || type === 'voice') return '🎙️ Voice message';
  if (type === 'file' || type === 'document') return '📎 ' + String(message.file_name || 'File');
  if (type === 'location' || type === 'live_location') return '📍 Location';
  if (type === 'sticker') return 'Sticker';
  return String(message.text || message.content || 'New message').replace(/\*\*|__|`|\|\|/g, '').slice(0, 120);
}

async function sendMessagePush(chatId, messageId, message) {
  if (!message || message.type === 'system' || message.system === true ||
      message.deleted_for_everyone === true || message.is_silent === true ||
      message.sent_to_fcm === true || message.scheduled_at) return { sent: 0 };

  const chatRef = db.collection('chats').doc(chatId);
  const chatSnap = await chatRef.get();
  if (!chatSnap.exists) return { sent: 0 };
  const chat = chatSnap.data() || {};
  const senderId = String(message.sender_id || '');
  const participants = Array.isArray(chat.participants) ? [...new Set(chat.participants.filter(x => typeof x === 'string'))] : [];
  if (!senderId || !participants.includes(senderId)) return { sent: 0 };

  const messageRef = chatRef.collection('messages').doc(messageId);
  const claimed = await db.runTransaction(async tx => {
    const current = await tx.get(messageRef);
    if (!current.exists) return false;
    const data = current.data() || {};
    if (data.sent_to_fcm === true) return false;
    const claimedAt = data.notification_claimed_at && data.notification_claimed_at.toMillis
      ? data.notification_claimed_at.toMillis() : 0;
    if (data.notification_status === 'sending' && Date.now() - claimedAt < 120000) return false;
    tx.update(messageRef, {
      notification_status: 'sending',
      notification_claimed_at: admin.firestore.Timestamp.now(),
    });
    return true;
  });
  if (!claimed) return { sent: 0, skipped: true };

  const senderSnap = await db.collection('users').doc(senderId).get();
  const sender = senderSnap.data() || {};
  const senderName = String(message.sender_name || sender.username || sender.display_name || 'Someone').slice(0, 80);
  const senderAvatar = String(message.sender_avatar || sender.avatar_url || '');
  const chatType = String(chat.type || 'private').toLowerCase();
  const isChannel = chatType === 'channel' || chat.is_channel === true;
  const isGroup = chatType === 'group' || chat.is_group === true;
  const chatTitle = String(chat.name || chat.title || chat.group_name || 'Luma Chat').slice(0, 100);
  const preview = previewOf(message);
  const body = isGroup ? senderName + ': ' + preview : preview;

  const tokenOwners = [];
  for (const recipientId of participants) {
    if (recipientId === senderId) continue;
    const [userSnap, devicesSnap, settingsSnap] = await Promise.all([
      db.collection('users').doc(recipientId).get(),
      db.collection('users').doc(recipientId).collection('devices').get(),
      db.collection('user_settings').doc(recipientId).get(),
    ]);
    if (!userSnap.exists) continue;
    const user = userSnap.data() || {};
    const settings = settingsSnap.data() || {};
    const muted = (Array.isArray(user.muted_for) && user.muted_for.includes(chatId)) ||
      (chat.participants_data && chat.participants_data[recipientId] && chat.participants_data[recipientId].is_muted === true);
    if (muted || user.notifications_enabled === false || settings.message_notifications === false ||
        (isGroup && settings.group_notifications === false) ||
        (isChannel && settings.channel_notifications === false)) continue;

    const found = new Set();
    devicesSnap.forEach(device => {
      const token = device.data().token;
      if (typeof token === 'string' && token.length > 20) {
        found.add(token);
        tokenOwners.push({ token, uid: recipientId, deviceId: device.id });
      }
    });
    for (const legacy of [user.fcm_token, user.fcmToken]) {
      if (typeof legacy === 'string' && legacy.length > 20 && !found.has(legacy)) {
        found.add(legacy);
        tokenOwners.push({ token: legacy, uid: recipientId, legacy: true });
      }
    }
  }

  const unique = [...new Map(tokenOwners.map(x => [x.token, x])).values()];
  if (!unique.length) {
    await db.collection('chats').doc(chatId).collection('messages').doc(messageId)
      .update({ notification_status: 'no_devices' }).catch(() => {});
    return { sent: 0 };
  }

  let sent = 0;
  for (let i = 0; i < unique.length; i += 500) {
    const owners = unique.slice(i, i + 500);
    const payload = {
      kind: 'message',
      chatId,
      messageId,
      msgId: messageId,
      senderId,
      senderName,
      senderAvatar,
      chatTitle,
      chatAvatar: String(chat.avatar_url || chat.photo_url || ''),
      isGroup: String(isGroup),
      isChannel: String(isChannel),
      body,
      msgType: String(message.type || 'text'),
      silent: String(message.is_silent === true),
      ts: String(Date.now()),
    };
    const result = await messaging.sendEachForMulticast({
      tokens: owners.map(x => x.token),
      // Include a notification for iOS and data for the app's grouped notification handler.
      notification: { title: isGroup || isChannel ? chatTitle : senderName, body },
      data: payload,
      android: { priority: 'high', notification: { channelId: 'luma_messages', sound: 'default' } },
      apns: { payload: { aps: { alert: { title: isGroup || isChannel ? chatTitle : senderName, body }, sound: 'default' } } },
    });
    sent += result.successCount;
    const cleanup = [];
    result.responses.forEach((response, index) => {
      if (!response.success && response.error && BAD_TOKEN.has(response.error.code)) {
        const owner = owners[index];
        if (owner.legacy) {
          cleanup.push(db.collection('users').doc(owner.uid).set({
            ...(owner.token === 'never-match' ? {} : { fcm_token: admin.firestore.FieldValue.delete(), fcmToken: admin.firestore.FieldValue.delete() }),
          }, { merge: true }).catch(() => {}));
        } else {
          cleanup.push(db.collection('users').doc(owner.uid).collection('devices').doc(owner.deviceId).delete().catch(() => {}));
        }
      }
    });
    await Promise.all(cleanup);
  }

  await db.collection('chats').doc(chatId).collection('messages').doc(messageId).update({
    sent_to_fcm: true,
    notification_status: 'sent',
    notification_sent_at: admin.firestore.FieldValue.serverTimestamp(),
    notification_sent_count: sent,
  }).catch(() => {});
  return { sent };
}

// Handles mobile messages even when the app uses its legacy local/mock session.
// It runs on the trusted Firestore server after a message document is created.
exports.onNewMessage = onDocumentCreated('chats/{chatId}/messages/{messageId}', async event => {
  const snap = event.data;
  if (!snap) return;
  try {
    await sendMessagePush(event.params.chatId, event.params.messageId, snap.data());
  } catch (error) {
    console.error('Luma message notification failed', event.params.chatId, event.params.messageId, error);
    await snap.ref.update({ notification_status: 'failed' }).catch(() => {});
  }
});

// Retain the existing authenticated custom-notification callable.
exports.sendCustomNotification = onCall(async request => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Login required');
  const { title, body, topic, userIds } = request.data || {};
  if (!title || !body) throw new HttpsError('invalid-argument', 'Title and body required');
  const data = { type: 'custom', timestamp: Date.now().toString() };
  if (topic) {
    await messaging.send({ topic, notification: { title, body }, data });
    return { success: true, sentTo: 'topic', topic };
  }
  if (Array.isArray(userIds) && userIds.length) {
    const tokens = [];
    for (const id of userIds.slice(0, 500)) {
      const devices = await db.collection('users').doc(String(id)).collection('devices').get();
      devices.forEach(device => {
        const token = device.data().token;
        if (typeof token === 'string' && token.length > 20) tokens.push(token);
      });
    }
    if (!tokens.length) return { success: false, error: 'No valid tokens' };
    const result = await messaging.sendEachForMulticast({ tokens: [...new Set(tokens)].slice(0, 500), notification: { title, body }, data });
    return { success: true, sentTo: result.successCount, total: result.responses.length };
  }
  throw new HttpsError('invalid-argument', 'Topic or userIds required');
});
