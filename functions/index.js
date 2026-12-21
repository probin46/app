const functions = require('firebase-functions');
const admin = require('firebase-admin');

admin.initializeApp();

const db = admin.firestore();
const messaging = admin.messaging();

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
