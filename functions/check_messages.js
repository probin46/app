const admin = require('firebase-admin');

// Authenticate using the secret we saved in GitHub
const serviceAccount = JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);

admin.initializeApp({
  credential: admin.credential.cert(serviceAccount)
});

const db = admin.firestore();
const messaging = admin.messaging();

async function checkAndSend() {
  console.log("Checking for new messages...");
  
  // Find messages that haven't been processed yet
  const snap = await db.collectionGroup('messages')
    .where('sent_to_fcm', '==', false)
    .limit(20) // Process 20 at a time
    .get();

  if (snap.empty) {
    console.log("No new messages to process.");
    return;
  }

  for (const doc of snap.docs) {
    const message = doc.data();
    const chatId = doc.ref.parent.parent.id;
    const senderId = message.sender_id;

    if (!senderId) {
      await doc.ref.update({ sent_to_fcm: true });
      continue; 
    }

    try {
      // 1. Get Chat Info
      const chatDoc = await db.collection('chats').doc(chatId).get();
      if (!chatDoc.exists) continue;
      
      const chatData = chatDoc.data();
      const recipients = (chatData.participants || []).filter(id => id !== senderId);
      if (recipients.length === 0) continue;

      // 2. Get Sender Info
      const senderDoc = await db.collection('users').doc(senderId).get();
      const senderData = senderDoc.data() || {};
      const senderName = senderData.username || senderData.display_name || 'Someone';
      const senderAvatar = senderData.avatar_url || '';

      const isGroup = chatData.type === 'group';
      const isChannel = chatData.type === 'channel';
      const chatName = chatData.name || 'Luma Chat';
      
      const title = (isGroup || isChannel) ? chatName : senderName;
      const body = message.text || 'Sent a message';
      const tokens = [];

      // 3. Get Receiver Tokens
      for (const uid of recipients) {
        const userDoc = await db.collection('users').doc(uid).get();
        if (!userDoc.exists) continue;
        
        const mutedChats = userDoc.data().muted_for || [];
        if (mutedChats.includes(chatId)) continue;

        const devices = await db.collection('users').doc(uid).collection('devices').get();
        devices.forEach(d => {
          const t = d.data().token;
          if (t) tokens.push(t);
        });
      }

      // 4. Send Notification
      if (tokens.length > 0) {
        await messaging.sendEachForMulticast({
          tokens: tokens,
          notification: { title, body },
          data: {
            kind: 'message',
            chatId: chatId,
            senderId: senderId,
            senderName: senderName,
            senderAvatar: senderAvatar,
            chatTitle: chatName,
            isGroup: isGroup ? 'true' : 'false',
            isChannel: isChannel ? 'true' : 'false',
            body: body,
          },
          android: { 
            priority: 'high',
            notification: {
              channelId: 'luma_messages',
              sound: 'default',
            }
          }
        });
        console.log(`Sent to ${tokens.length} devices for chat ${chatId}`);
      }

      // 5. Mark as processed
      await doc.ref.update({ sent_to_fcm: true });

    } catch (e) {
      console.error(`Error processing message ${doc.id}:`, e);
    }
  }
}

checkAndSend().catch(console.error);
