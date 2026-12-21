const admin = require("firebase-admin");

function send(res, status, body) {
  res.setHeader("Cache-Control", "no-store");
  res.setHeader("Access-Control-Allow-Origin", "https://luma-chat-web-sage.vercel.app");
  res.setHeader("Access-Control-Allow-Headers", "Authorization, Content-Type");
  res.setHeader("Access-Control-Allow-Methods", "POST, OPTIONS");
  return res.status(status).json(body);
}

function getAdmin() {
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  if (!raw) throw new Error("FIREBASE_SERVICE_ACCOUNT_JSON is not configured");
  const credentials = JSON.parse(raw);
  if (credentials.project_id !== "luma-chat-2b103") {
    throw new Error("Firebase service account project mismatch");
  }
  const app = admin.apps[0] || admin.initializeApp({
    credential: admin.credential.cert(credentials),
    projectId: "luma-chat-2b103",
  });
  return { auth: admin.auth(app), db: admin.firestore(app), messaging: admin.messaging(app) };
}

function preview(message) {
  const type = String(message.type || message.media_type || "text").toLowerCase();
  if (type === "image") return "📷 Photo";
  if (type === "video") return "🎥 Video";
  if (type === "audio" || type === "voice") return "🎙️ Voice message";
  if (type === "file" || type === "document") return "📎 File";
  if (type === "location" || type === "live_location") return "📍 Location";
  if (type === "sticker") return "Sticker";
  return String(message.text || message.content || "New message").replace(/\*\*|__|`|\|\|/g, "").slice(0, 120);
}

module.exports = async function handler(req, res) {
  if (req.method === "OPTIONS") return send(res, 204, {});
  if (req.method !== "POST") return send(res, 405, { error: "Method not allowed" });

  try {
    const header = String(req.headers.authorization || "");
    const match = header.match(/^Bearer\s+(.+)$/i);
    if (!match) return send(res, 401, { error: "Authentication required" });

    const { auth, db, messaging } = getAdmin();
    const decoded = await auth.verifyIdToken(match[1], true);
    const uid = decoded.uid;
    const body = typeof req.body === "string" ? JSON.parse(req.body) : (req.body || {});
    const chatId = typeof body.chatId === "string" ? body.chatId.trim() : "";
    const messageId = typeof body.messageId === "string" ? body.messageId.trim() : "";
    if (!chatId || !messageId || chatId.length > 180 || messageId.length > 180) {
      return send(res, 400, { error: "Invalid message reference" });
    }

    const rateRef = db.collection("api_rate_limits").doc("notify_" + uid);
    const allowed = await db.runTransaction(async tx => {
      const snap = await tx.get(rateRef);
      const data = snap.data() || {};
      const now = Date.now();
      const start = Number(data.window_start || 0);
      const count = start > now - 60000 ? Number(data.count || 0) : 0;
      if (count >= 60) return false;
      tx.set(rateRef, { window_start: count === 0 ? now : start, count: count + 1, updated_at: admin.firestore.FieldValue.serverTimestamp() }, { merge: true });
      return true;
    });
    if (!allowed) return send(res, 429, { error: "Too many notification requests" });

    const chatRef = db.collection("chats").doc(chatId);
    const messageRef = chatRef.collection("messages").doc(messageId);
    const [chatSnap, messageSnap] = await Promise.all([chatRef.get(), messageRef.get()]);
    if (!chatSnap.exists || !messageSnap.exists) return send(res, 404, { error: "Message not found" });

    const chat = chatSnap.data() || {};
    const message = messageSnap.data() || {};
    const participants = Array.isArray(chat.participants) ? [...new Set(chat.participants.filter(v => typeof v === "string"))] : [];
    if (!participants.includes(uid) || message.sender_id !== uid) {
      return send(res, 403, { error: "Not allowed to notify for this message" });
    }
    if (message.type === "system" || message.system === true || message.is_silent === true ||
        message.sent_to_fcm === true || message.deleted_for_everyone === true || message.scheduled_at) {
      return send(res, 200, { ok: true, skipped: true });
    }

    const claimed = await db.runTransaction(async tx => {
      const snap = await tx.get(messageRef);
      if (!snap.exists) return false;
      const current = snap.data() || {};
      if (current.sent_to_fcm === true) return false;
      const claimedAt = current.notification_claimed_at && current.notification_claimed_at.toMillis
        ? current.notification_claimed_at.toMillis() : 0;
      if (current.notification_status === "sending" && Date.now() - claimedAt < 120000) return false;
      tx.update(messageRef, { notification_status: "sending", notification_claimed_at: admin.firestore.Timestamp.now() });
      return true;
    });
    if (!claimed) return send(res, 200, { ok: true, skipped: true });

    try {
      const senderSnap = await db.collection("users").doc(uid).get();
      const sender = senderSnap.data() || {};
      const senderName = String(message.sender_name || sender.username || sender.display_name || "Someone").slice(0, 80);
      const senderAvatar = String(message.sender_avatar || sender.avatar_url || "");
      const kind = String(chat.type || "private").toLowerCase();
      const isGroup = kind === "group" || chat.is_group === true;
      const isChannel = kind === "channel" || chat.is_channel === true;
      const chatTitle = String(chat.name || chat.title || chat.group_name || "Luma Chat").slice(0, 100);
      const bodyText = preview(message);
      const title = isGroup || isChannel ? chatTitle : senderName;
      const notificationBody = isGroup ? senderName + ": " + bodyText : bodyText;
      const owners = [];

      for (const recipientId of participants.filter(id => id !== uid)) {
        const [userSnap, devicesSnap, settingsSnap] = await Promise.all([
          db.collection("users").doc(recipientId).get(),
          db.collection("users").doc(recipientId).collection("devices").get(),
          db.collection("user_settings").doc(recipientId).get(),
        ]);
        if (!userSnap.exists) continue;
        const user = userSnap.data() || {};
        const settings = settingsSnap.data() || {};
        const muted = (Array.isArray(user.muted_for) && user.muted_for.includes(chatId)) ||
          (chat.participants_data && chat.participants_data[recipientId] && chat.participants_data[recipientId].is_muted === true);
        if (muted || user.notifications_enabled === false || settings.message_notifications === false ||
            (isGroup && settings.group_notifications === false) ||
            (isChannel && settings.channel_notifications === false)) continue;

        devicesSnap.forEach(doc => {
          const token = doc.data().token;
          if (typeof token === "string" && token.length > 20) owners.push({ token, uid: recipientId, deviceId: doc.id });
        });
        for (const token of [user.fcm_token, user.fcmToken]) {
          if (typeof token === "string" && token.length > 20) owners.push({ token, uid: recipientId, legacy: true });
        }
      }

      const unique = [...new Map(owners.map(item => [item.token, item])).values()];
      if (!unique.length) {
        await messageRef.update({ notification_status: "no_devices" });
        return send(res, 200, { ok: true, sent: 0, reason: "no_registered_devices" });
      }

      let sent = 0;
      for (let i = 0; i < unique.length; i += 500) {
        const batch = unique.slice(i, i + 500);
        const result = await messaging.sendEachForMulticast({
          tokens: batch.map(item => item.token),
          notification: { title, body: notificationBody },
          data: {
            kind: "message", chatId, messageId, msgId: messageId,
            senderId: uid, senderName, senderAvatar, chatTitle,
            isGroup: String(isGroup), isChannel: String(isChannel),
            body: notificationBody, msgType: String(message.type || "text"), ts: String(Date.now()),
          },
          android: { priority: "high", notification: { channelId: "luma_messages", sound: "default" } },
          apns: { payload: { aps: { alert: { title, body: notificationBody }, sound: "default" } } },
        });
        sent += result.successCount;
        const invalid = new Set(["messaging/invalid-registration-token", "messaging/registration-token-not-registered"]);
        const removals = [];
        result.responses.forEach((response, index) => {
          if (!response.success && response.error && invalid.has(response.error.code)) {
            const owner = batch[index];
            if (owner.deviceId) removals.push(db.collection("users").doc(owner.uid).collection("devices").doc(owner.deviceId).delete().catch(() => undefined));
            else if (owner.legacy) removals.push(db.collection("users").doc(owner.uid).set({
              fcm_token: admin.firestore.FieldValue.delete(),
              fcmToken: admin.firestore.FieldValue.delete(),
            }, { merge: true }).catch(() => undefined));
          }
        });
        await Promise.all(removals);
      }

      await messageRef.update({
        sent_to_fcm: true,
        notification_status: "sent",
        notification_sent_at: admin.firestore.FieldValue.serverTimestamp(),
        notification_sent_count: sent,
      });
      return send(res, 200, { ok: true, sent });
    } catch (error) {
      await messageRef.update({ notification_status: "failed", notification_error: "fcm_send_failed" }).catch(() => undefined);
      console.error("Luma FCM delivery failed", error);
      return send(res, 502, { error: "Notification delivery failed" });
    }
  } catch (error) {
    console.error("Luma notification API error", error);
    const message = error && error.message === "FIREBASE_SERVICE_ACCOUNT_JSON is not configured"
      ? "Notification service is not configured" : "Notification service unavailable";
    return send(res, 500, { error: message });
  }
};
