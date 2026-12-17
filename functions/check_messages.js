const admin = require('firebase-admin');

const serviceAccount = JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);
admin.initializeApp({
  credential: admin.credential.cert(serviceAccount),
});

const db = admin.firestore();
const messaging = admin.messaging();

// Anything older than 10 minutes is treated as stale and never sent.
const STALE_MS = 10 * 60 * 1000;

async function claimDoc(docRef) {
  // Atomic claim: only one run can flip sent_to_fcm true.
  try {
    const result = await db.runTransaction(async (tx) => {
      const snap = await tx.get(docRef);
      if (!snap.exists) return false;
      const data = snap.data();
      if (data.sent_to_fcm === true) return false;
      tx.update(docRef, { sent_to_fcm: true });
      return true;
    });
    return result === true;
  } catch (e) {
    console.error('claimDoc error:', e);
    return false;
  }
}

// A call that is more than a minute old is over. Never ring for it.
const CALL_STALE_MS = 60 * 1000;

function isStale(data, limitMs = STALE_MS) {
  const created = data.created_at;
  if (!created) return false;
  const ms = created._seconds ? created._seconds * 1000 : created.seconds ? created.seconds * 1000 : null;
  if (!ms) return false;
  return Date.now() - ms > limitMs;
}

// ─────────────────────────────────────────────────────────────
// 1. CHAT MESSAGES
// ─────────────────────────────────────────────────────────────
async function processChatMessages() {
  const chatsSnap = await db.collection('chats').get();
  if (chatsSnap.empty) return 0;

  let sent = 0;

  for (const chatDoc of chatsSnap.docs) {
    const chatId = chatDoc.id;

    // Process newest first so fresh messages go out before old ones.
    const messagesSnap = await chatDoc.ref
      .collection('messages')
      .where('sent_to_fcm', '==', false)
      .orderBy('created_at', 'desc')
      .limit(20)
      .get();

    if (messagesSnap.empty) continue;

    const chatData = chatDoc.data();
    const participants = chatData.participants || [];

    for (const doc of messagesSnap.docs) {
      const message = doc.data();

      // Skip stale or already-claimed messages immediately.
      if (isStale(message)) {
        await doc.ref.update({ sent_to_fcm: true }).catch(() => {});
        continue;
      }

      // Claim before sending. If another run grabbed it, skip.
      const claimed = await claimDoc(doc.ref);
      if (!claimed) continue;

      const senderId = message.sender_id;
      if (!senderId) continue;

      const recipients = participants.filter((id) => id !== senderId);
      if (recipients.length === 0) continue;

      try {
        const senderDoc = await db.collection('users').doc(senderId).get();
        const senderData = senderDoc.data() || {};
        const senderName =
          senderData.username || senderData.display_name || 'Someone';
        const senderAvatar = senderData.avatar_url || '';

        const isGroup = chatData.type === 'group';
        const isChannel = chatData.type === 'channel';
        const chatName = chatData.name || 'Luma Chat';

        const title = isGroup || isChannel ? chatName : senderName;
        const body =
          message.text ||
          (message.type === 'image'
            ? '📷 Photo'
            : message.type === 'video'
            ? '🎥 Video'
            : message.type === 'audio'
            ? '🎙️ Voice message'
            : 'Sent a message');

        // Gather recipient tokens
        const tokens = [];
        for (const uid of recipients) {
          const userDoc = await db.collection('users').doc(uid).get();
          if (!userDoc.exists) continue;

          const mutedChats = userDoc.data().muted_for || [];
          if (mutedChats.includes(chatId)) continue;

          const devices = await db
            .collection('users')
            .doc(uid)
            .collection('devices')
            .get();
          devices.forEach((d) => {
            const t = d.data().token;
            if (t) tokens.push(t);
          });
        }

        if (tokens.length > 0) {
          await messaging.sendEachForMulticast({
            tokens,
            notification: { title, body },
            data: {
              kind: 'message',
              chatId: chatId.toString(),
              senderId: senderId.toString(),
              senderName: senderName.toString(),
              senderAvatar: senderAvatar.toString(),
              chatTitle: chatName.toString(),
              isGroup: isGroup ? 'true' : 'false',
              isChannel: isChannel ? 'true' : 'false',
              body: body.toString(),
            },
            android: {
              priority: 'high',
              notification: {
                channelId: 'luma_messages',
                sound: 'default',
              },
            },
          });
          console.log(`Chat FCM sent: ${chatId} → ${tokens.length} devices`);
          sent++;
        }
      } catch (e) {
        console.error(`Error processing message ${doc.id}:`, e);
      }
    }
  }

  return sent;
}

// ─────────────────────────────────────────────────────────────
// 2. CALL SIGNALS
// ─────────────────────────────────────────────────────────────
async function processCallSignals() {
  const callsSnap = await db
    .collection('call_signals')
    .where('sent_to_fcm', '==', false)
    .limit(20)
    .get();

  if (callsSnap.empty) return 0;

  let sent = 0;

  for (const doc of callsSnap.docs) {
    const c = doc.data();

    // Old, or the caller already hung up: mark as handled and never send
    if (isStale(c, CALL_STALE_MS) || c.cancelled === true) {
      await doc.ref.update({ sent_to_fcm: true }).catch(() => {});
      continue;
    }

    const claimed = await claimDoc(doc.ref);
    if (!claimed) continue;

    const targetUid = c.target_user_id;
    if (!targetUid) continue;

    try {
      const devices = await db
        .collection('users')
        .doc(targetUid)
        .collection('devices')
        .get();
      const tokens = [];
      devices.forEach((d) => {
        const t = d.data().token;
        if (t) tokens.push(t);
      });

      if (tokens.length > 0) {
        await messaging.sendEachForMulticast({
          tokens,
          data: {
            type: 'call',
            call_id: (c.call_id || '').toString(),
            caller_id: (c.caller_id || '').toString(),
            caller_name: (c.caller_name || 'Unknown').toString(),
            caller_avatar: (c.caller_avatar || '').toString(),
            channel_name: (c.channel_name || '').toString(),
            is_video_call:
              c.is_video_call === true || c.is_video_call === 'true'
                ? 'true'
                : 'false',
          },
          android: {
            priority: 'high',
            ttl: 30000, // an undelivered call push expires after 30 seconds
          },
        });
        console.log(`Call FCM sent: ${targetUid} → ${tokens.length} devices`);
        sent++;
      }
    } catch (e) {
      console.error(`Call FCM error for ${doc.id}:`, e);
    }
  }

  return sent;
}

// ─────────────────────────────────────────────────────────────
// MAIN
// ─────────────────────────────────────────────────────────────
async function checkAndSend() {
  console.log('Checking for new messages & calls...');

  const chatSent = await processChatMessages();
  const callSent = await processCallSignals();

  console.log(`Done. Chats: ${chatSent}, Calls: ${callSent}`);
}

checkAndSend().catch((e) => {
  console.error('Fatal error:', e);
  process.exit(1);
});
