const functions = require('firebase-functions');
const admin = require('firebase-admin');

admin.initializeApp();

const db = admin.firestore();
const messaging = admin.messaging();

exports.onNewMessage = functions.firestore
  .document('chats/{chatId}/messages/{messageId}')
  .onCreate(async (snap, context) => {
    const message = snap.data();
    const { chatId, messageId } = context.params;
    const senderId = message.sender_id;

    // Don't send if already sent, or no sender
    if (message.sent_to_fcm === true || !senderId) {
      return null;
    }

    try {
      const chatDoc = await db.collection('chats').doc(chatId).get();
      if (!chatDoc.exists) return null;

      const chatData = chatDoc.data();
      const participants = chatData.participants || [];
      const chatType = chatData.type || 'direct';
      const chatName = chatData.name || 'Luma Chat';
      
      // Find who should receive it
      const recipients = participants.filter(id => id !== senderId);
      if (recipients.length === 0) return null;

      const senderDoc = await db.collection('users').doc(senderId).get();
      const senderData = senderDoc.data() || {};
      const senderName = senderData.username || senderData.display_name || 'Someone';
      const senderAvatar = senderData.avatar_url || '';

      // Format the title and body based on chat type
      let title, body;
      const textBody = _formatMessageBody(message);

      if (chatType === 'direct') {
        title = senderName;
        body = textBody;
      } else if (chatType === 'group') {
        title = chatName;
        body = `${senderName}: ${textBody}`;
      } else if (chatType === 'channel') {
        title = chatName;
        body = textBody;
      } else {
        title = senderName;
        body = textBody;
      }

      const tokens = [];
      
      // Fetch each recipient's devices subcollection
      for (const userId of recipients) {
        // 1. Get user to check for mutes
        const userDoc = await db.collection('users').doc(userId).get();
        if (!userDoc.exists) continue;
        
        const userData = userDoc.data();
        const mutedChats = userData.muted_for || []; // From your main_app_screen.dart
        if (mutedChats.includes(chatId)) continue;

        // 2. Get their device tokens (from your luma_notifications.dart)
        const devicesSnap = await db.collection('users').doc(userId).collection('devices').get();
        devicesSnap.forEach(device => {
          const token = device.data().token;
          if (token) tokens.push(token);
        });
      }

      if (tokens.length === 0) return null;

      const sendPromises = tokens.map(async (token) => {
        try {
          await messaging.send({
            token: token,
            notification: { 
              title: title, 
              body: body 
            },
            data: {
              // These keys are exactly what your luma_notifications.dart expects
              kind: 'message',
              chatId: chatId, 
              messageId: messageId, 
              senderId: senderId, 
              senderName: senderName,
              senderAvatar: senderAvatar,
              chatTitle: chatName,
              isGroup: chatType === 'group' ? 'true' : 'false',
              isChannel: chatType === 'channel' ? 'true' : 'false',
              body: body,
              ts: Date.now().toString(),
            },
            android: {
              priority: 'high',
              notification: {
                channelId: 'luma_messages', // Matches your Dart channel
                sound: 'default',
                priority: 'high',
              },
            },
            apns: {
              payload: {
                aps: {
                  alert: { title, body },
                  badge: 1,
                  sound: 'default',
                },
              },
            },
          });
          return { success: true, token };
        } catch (error) {
          console.error('Failed to send to:', token, error.message);
          return { success: false, token, error: error.message };
        }
      });

      const results = await Promise.all(sendPromises);
      console.log(`Sent: ${results.filter(r => r.success).length}/${tokens.length} messages.`);

      // Mark as sent so it doesn't double fire
      await snap.ref.update({ sent_to_fcm: true });
      return null;

    } catch (error) {
      console.error('Error processing message notification:', error);
      return null;
    }
  });

// Helper to format media messages properly
function _formatMessageBody(message) {
  const type = message.type || 'text';
  const content = message.text || message.content || ''; // Your app uses 'text'
  
  switch (type) {
    case 'image': return '📷 Photo';
    case 'video': return '🎥 Video';
    case 'audio': 
    case 'voice': return '🎙️ Voice message';
    case 'file': 
    case 'document': return '📎 File';
    case 'location': return '📍 Location';
    case 'contact': return '👤 Contact';
    case 'poll': return '📊 Poll';
    default: 
      return content.length > 100 ? content.substring(0, 100) + '...' : content;
  }
}

// This part is fine as is, just updated the token grabbing logic to match your schema
exports.sendCustomNotification = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const { title, body, topic, userIds } = data;
  if (!title || !body) {
    throw new functions.https.HttpsError('invalid-argument', 'Title and body required');
  }
  
  const payload = {
    notification: { title, body },
    data: { type: 'custom', timestamp: Date.now().toString() },
  };
  
  if (topic) {
    await messaging.send({ topic, notification: payload.notification, data: payload.data });
    return { success: true, sentTo: 'topic', topic };
  }
  
  if (userIds?.length > 0) {
    const tokens = [];
    for (const id of userIds) {
      const devicesSnap = await db.collection('users').doc(id).collection('devices').get();
      devicesSnap.forEach(device => {
         const t = device.data().token;
         if (t) tokens.push(t);
      });
    }
    
    if (tokens.length === 0) return { success: false, error: 'No valid tokens' };
    
    const results = await Promise.all(tokens.map(token =>
      messaging.send({ token, notification: payload.notification, data: payload.data })
        .then(() => ({ success: true, token }))
        .catch(err => ({ success: false, token, error: err.message }))
    ));
    return { success: true, sentTo: results.filter(r => r.success).length, total: tokens.length };
  }
  
  throw new functions.https.HttpsError('invalid-argument', 'Topic or userIds required');
});
