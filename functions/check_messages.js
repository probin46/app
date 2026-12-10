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
  
  // 1. Get all chats
  const chatsSnap = await db.collection('chats').get();
  
  if (chatsSnap.empty) {
    console.log("No chats found.");
    return;
  }

  let sentCount = 0;

  for (const chatDoc of chatsSnap.docs) {
    const chatId = chatDoc.id;
    
    // 2. Look for unsent messages in this specific chat
    const messagesSnap = await chatDoc.ref.collection('messages')
      .where('sent_to_fcm', '==', false)
      .limit(10)
      .get();

    if (messagesSnap.empty) continue;

    for (const doc of messagesSnap.docs) {
      const message = doc.data();
      const senderId = message.sender_id;

      if (!senderId) {
        await doc.ref.update({ sent_to_fcm: true });
        continue; 
      }

      try {
        const chatData = chatDoc.data();
        const recipients = (chatData.participants || []).filter(id => id !== senderId);
        if (recipients.length === 0) continue;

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

        // Get tokens for all recipients
        for (const uid of recipients) {
          const userDoc = await db.collection('users').doc(uid).get();
          if (!userDoc.exists) continue;
          
          const mutedChats = userDoc.data().muted_for || [];
          if (mutedChats.includes(chatId)) continue;

          // Look in the 'devices' subcollection
          const devices = await db.collection('users').doc(uid).collection('devices').get();
          devices.forEach(d => {
            const t = d.data().token;
            if (t) tokens.push(t);
          });
        }

        if (tokens.length > 0) {
          await messaging.sendEachForMulticast({
            tokens: tokens,
            notification: { title, body },
            data: {
              // ALL DATA MUST BE STRINGS for FCM to pass it correctly
              kind: 'message',
              chatId: chatId.toString(),
              senderId: senderId.toString(),
              senderName: senderName.toString(),
              senderAvatar: (senderAvatar || '').toString(),
              chatTitle: chatName.toString(),
              isGroup: isGroup ? 'true' : 'false',
              isChannel: isChannel ? 'true' : 'false',
              body: (body || '').toString(),
            },
            android: { 
              priority: 'high',
              notification: {
                channelId: 'luma_messages', // Matches your Flutter code
                sound: 'default',
              }
            }
          });
          console.log(`Sent notification to ${tokens.length} devices for chat ${chatId}`);
          sentCount++;
        }

        // Mark as processed so we don't send it again
        await doc.ref.update({ sent_to_fcm: true });

      } catch (e) {
        console.error(`Error processing message ${doc.id}:`, e);
      }
    }
  }
  
  if (sentCount === 0) {
    console.log("No new messages to notify.");
  } else {
    console.log(`Finished. Processed ${sentCount} messages.`);
  }
}

checkAndSend().catch(console.error);
