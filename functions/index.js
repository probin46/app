const admin = require('firebase-admin');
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
  return String(message.text || message.content || 'New message')
    .replace(/\[\[lumaemoji:[^\]]*\]\]/g, '✨')
    .replace(/\*\*|__|`|\|\|/g, '').slice(0, 120);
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
  const claim = await db.runTransaction(async tx => {
    const current = await tx.get(messageRef);
    if (!current.exists) return null;
    const data = current.data() || {};
    if (data.sent_to_fcm === true) return null;
    const claimedAt = data.notification_claimed_at && data.notification_claimed_at.toMillis
      ? data.notification_claimed_at.toMillis() : 0;
    if (data.notification_status === 'sending' && Date.now() - claimedAt < 120000) return null;
    tx.update(messageRef, {
      notification_status: 'sending',
      notification_claimed_at: admin.firestore.Timestamp.now(),
    });
    return {
      message: data,
      readBy: Array.isArray(data.read_by) ? data.read_by.map(String) : [],
      isRead: data.is_read === true,
    };
  });
  if (!claim) return { sent: 0, skipped: true };
  // Use the committed message snapshot, not a possibly stale trigger payload.
  message = claim.message;
  const alreadyReadBy = new Set(claim.readBy);

  const [senderSnap, senderSettingsSnap] = await Promise.all([
    db.collection('users').doc(senderId).get(),
    db.collection('user_settings').doc(senderId).get(),
  ]);
  const sender = senderSnap.data() || {};
  const senderPrivacy = senderSettingsSnap.data() || {};
  const senderName = String(message.sender_name || sender.username || sender.display_name || 'Someone').slice(0, 80);
  const senderAvatar = senderPrivacy.profile_photo_visible === false ? '' : String(message.sender_avatar || sender.avatar_url || '');
  const chatType = String(chat.type || 'private').toLowerCase();
  const isChannel = chatType === 'channel' || chat.is_channel === true;
  const isGroup = chatType === 'group' || chat.is_group === true;
  const chatTitle = String(chat.name || chat.title || chat.group_name || 'Luma Chat').slice(0, 100);
  const preview = previewOf(message);
  const body = isGroup ? senderName + ': ' + preview : preview;

  const tokenOwners = [];
  for (const recipientId of participants) {
    if (recipientId === senderId || alreadyReadBy.has(recipientId) || claim.isRead) continue;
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

    const safeBody = settings.show_preview === false
      ? (isGroup || isChannel ? 'New activity' : 'New message')
      : body;
    const soundEnabled = settings.message_tones !== false;
    const found = new Set();
    devicesSnap.forEach(device => {
      const token = device.data().token;
      if (typeof token === 'string' && token.length > 20) {
        found.add(token);
        tokenOwners.push({ token, uid: recipientId, deviceId: device.id, safeBody, soundEnabled });
      }
    });
    for (const legacy of [user.fcm_token, user.fcmToken]) {
      if (typeof legacy === 'string' && legacy.length > 20 && !found.has(legacy)) {
        found.add(legacy);
        tokenOwners.push({ token: legacy, uid: recipientId, legacy: true, safeBody, soundEnabled });
      }
    }
  }

  const unique = [...new Map(tokenOwners.map(x => [x.token, x])).values()];
  if (!unique.length) {
    await db.collection('chats').doc(chatId).collection('messages').doc(messageId)
      .update({
        sent_to_fcm: true,
        notification_status: alreadyReadBy.size || claim.isRead ? 'read_before_notification' : 'no_devices',
      }).catch(() => {});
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
    // Group only recipients with identical privacy and sound preferences.
    const groups = new Map();
    for (const owner of owners) {
      const key = JSON.stringify([owner.safeBody || body, owner.soundEnabled !== false]);
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(owner);
    }
    let resultResponses = [];
    for (const [key, groupOwners] of groups) {
      const [recipientBody, soundEnabled] = JSON.parse(key);
      const result = await messaging.sendEachForMulticast({
        tokens: groupOwners.map(x => x.token),
        notification: { title: isGroup || isChannel ? chatTitle : senderName, body: recipientBody },
        data: { ...payload, body: recipientBody },
        android: { priority: 'high', notification: { channelId: 'luma_messages', ...(soundEnabled ? { sound: 'default' } : {}) } },
        apns: { payload: { aps: { alert: { title: isGroup || isChannel ? chatTitle : senderName, body: recipientBody }, ...(soundEnabled ? { sound: 'default' } : {}) } } },
      });
      sent += result.successCount;
      result.responses.forEach((response, index) => resultResponses.push({response, owner: groupOwners[index]}));
    }
    const result = { responses: resultResponses.map(x => x.response) };
    const cleanup = [];
    resultResponses.forEach(({response, owner}) => {
      if (!response.success && response.error && BAD_TOKEN.has(response.error.code)) {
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


// ─────────────────────────────────────────────────────────────────────────────
// Luma Admin: privileged operations are server-side only.
// No service-account credentials or admin secrets are shipped in the APK.
// ─────────────────────────────────────────────────────────────────────────────
const { onCall: onAdminCall, HttpsError: AdminHttpsError } = require('firebase-functions/v2/https');
const OWNER_EMAIL = 'support.lumachat@gmail.com';

const crypto = require('crypto');
const { defineSecret } = require('firebase-functions/params');
const OWNER_SETUP_CODE = defineSecret('LUMA_ADMIN_OWNER_SETUP_CODE');

function passwordDigest(password, salt) {
  return crypto.scryptSync(password, salt, 64).toString('hex');
}
function safeEqual(a, b) {
  const left = Buffer.from(String(a));
  const right = Buffer.from(String(b));
  return left.length === right.length && crypto.timingSafeEqual(left, right);
}
function validateOwnerEmail(email) {
  if (String(email || '').trim().toLowerCase() !== OWNER_EMAIL) {
    throw new AdminHttpsError('permission-denied', 'Only the allowlisted Owner email can use this setup.');
  }
}
async function ownerAuthUser() {
  try {
    return await admin.auth().getUserByEmail(OWNER_EMAIL);
  } catch (error) {
    if (error.code !== 'auth/user-not-found') throw error;
    return admin.auth().createUser({ email: OWNER_EMAIL, emailVerified: true, disabled: false });
  }
}
async function issueOwnerToken(user) {
  await admin.auth().setCustomUserClaims(user.uid, {
    ...(user.customClaims || {}), luma_admin: true, luma_admin_role: 'owner'
  });
  await db.collection('admin_accounts').doc(user.uid).set({
    uid: user.uid, email: OWNER_EMAIL, role: 'owner', status: 'active',
    updated_at: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
  const customToken = await admin.auth().createCustomToken(user.uid);
  return { success: true, customToken, role: 'owner' };
}

exports.adminOwnerSetup = onAdminCall({ secrets: [OWNER_SETUP_CODE] }, async request => {
  const data = request.data || {};
  validateOwnerEmail(data.email);
  const password = String(data.password || '');
  const suppliedCode = String(data.setupCode || '');
  if (password.length < 12 || password.length > 256) {
    throw new AdminHttpsError('invalid-argument', 'Choose an Owner password with at least 12 characters.');
  }
  const expectedCode = OWNER_SETUP_CODE.value();
  if (!expectedCode || !safeEqual(suppliedCode, expectedCode)) {
    throw new AdminHttpsError('permission-denied', 'The one-time Owner setup authorization is invalid.');
  }
  const credentialRef = db.collection('admin_security').doc('owner_credentials');
  const result = await db.runTransaction(async tx => {
    const current = await tx.get(credentialRef);
    if (current.exists) throw new AdminHttpsError('already-exists', 'Owner setup has already been completed.');
    const salt = crypto.randomBytes(32).toString('hex');
    const hash = passwordDigest(password, salt);
    tx.create(credentialRef, {
      email: OWNER_EMAIL, salt, hash, algorithm: 'scrypt', status: 'active',
      created_at: admin.firestore.FieldValue.serverTimestamp(),
    });
    return true;
  });
  if (!result) throw new AdminHttpsError('internal', 'Owner setup could not be completed.');
  const user = await ownerAuthUser();
  const response = await issueOwnerToken(user);
  await writeAdminAudit({ uid: user.uid, email: OWNER_EMAIL, role: 'owner' }, 'owner_password_setup', user.uid);
  return response;
});

exports.adminOwnerLogin = onAdminCall(async request => {
  const data = request.data || {};
  validateOwnerEmail(data.email);
  const password = String(data.password || '');
  if (!password || password.length > 256) throw new AdminHttpsError('invalid-argument', 'Owner password is required.');
  const credentialRef = db.collection('admin_security').doc('owner_credentials');
  const credential = await credentialRef.get();
  if (!credential.exists || credential.data().status !== 'active') {
    throw new AdminHttpsError('failed-precondition', 'Owner setup has not been completed.');
  }
  const saved = credential.data();
  const candidate = passwordDigest(password, saved.salt);
  if (!safeEqual(candidate, saved.hash)) {
    throw new AdminHttpsError('permission-denied', 'Incorrect Owner email or password.');
  }
  const user = await ownerAuthUser();
  const response = await issueOwnerToken(user);
  await writeAdminAudit({ uid: user.uid, email: OWNER_EMAIL, role: 'owner' }, 'owner_login', user.uid);
  return response;
});
const ADMIN_ROLES = new Set(['owner', 'admin', 'moderator', 'support', 'analyst']);

async function requireAdmin(request, allowed = ['owner']) {
  if (!request.auth) throw new AdminHttpsError('unauthenticated', 'Sign in required.');
  const role = request.auth.token.luma_admin_role;
  if (!ADMIN_ROLES.has(role) || !allowed.includes(role)) {
    throw new AdminHttpsError('permission-denied', 'Administrator permission required.');
  }
  const account = await db.collection('admin_accounts').doc(request.auth.uid).get();
  const saved = account.exists ? account.data() || {} : {};
  if (saved.status !== 'active' || saved.role !== role) {
    throw new AdminHttpsError('permission-denied', 'Administrator access is inactive or has changed. Sign in again.');
  }
  return { uid: request.auth.uid, role, email: String(request.auth.token.email || '') };
}

async function writeAdminAudit(actor, action, target, details = {}) {
  await db.collection('admin_audit_log').add({
    actor_uid: actor.uid, actor_email: actor.email, actor_role: actor.role,
    action, target: String(target || ''), details,
    created_at: admin.firestore.FieldValue.serverTimestamp(),
  });
}

exports.adminBootstrapOwner = onAdminCall(async request => {
  if (!request.auth) throw new AdminHttpsError('unauthenticated', 'Sign in required.');
  const email = String(request.auth.token.email || '').toLowerCase();
  if (email !== OWNER_EMAIL || request.auth.token.email_verified !== true) {
    throw new AdminHttpsError('permission-denied', 'Verified owner email required.');
  }
  const owners = await db.collection('admin_accounts').where('role', '==', 'owner').limit(1).get();
  if (!owners.empty && !owners.docs.some(doc => doc.id === request.auth.uid)) {
    throw new AdminHttpsError('already-exists', 'An Owner is already provisioned.');
  }
  const user = await admin.auth().getUser(request.auth.uid);
  await admin.auth().setCustomUserClaims(request.auth.uid, {
    ...(user.customClaims || {}), luma_admin: true, luma_admin_role: 'owner'
  });
  await db.collection('admin_accounts').doc(request.auth.uid).set({
    uid: request.auth.uid, email, role: 'owner', status: 'active',
    provisioned_at: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
  await db.collection('admin_audit_log').add({
    actor_uid: request.auth.uid, actor_email: email, actor_role: 'owner',
    action: 'owner_bootstrap', target: request.auth.uid,
    created_at: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { success: true, role: 'owner' };
});

exports.adminDashboard = onAdminCall(async request => {
  const actor = await requireAdmin(request);
  const counts = await Promise.all([
    db.collection('users').count().get(),
    db.collection('users').where('luma_premium', '==', true).count().get(),
    db.collection('chats').where('type', 'in', ['group', 'channel']).count().get(),
    db.collection('reports').where('status', '==', 'open').count().get(),
  ]);
  await writeAdminAudit(actor, 'dashboard_view', '');
  return {
    users: counts[0].data().count,
    premium: counts[1].data().count,
    communities: counts[2].data().count,
    reports: counts[3].data().count,
  };
});

exports.adminAction = onAdminCall(async request => {
  const actor = await requireAdmin(request);
  const data = request.data || {};
  const action = String(data.action || '');
  if (action === 'users_list') {
    if (!['owner', 'admin', 'support', 'moderator'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Not permitted.');
    const limit = Math.min(100, Math.max(1, Number(data.limit) || 50));
    const snap = await db.collection('users').orderBy('created_at', 'desc').limit(limit).get().catch(async () => db.collection('users').limit(limit).get());
    await writeAdminAudit(actor, 'users_list', '', { count: snap.size });
    return { users: snap.docs.map(doc => ({ uid: doc.id, ...doc.data() })) };
  }
  if (action === 'reports_list') {
    if (!['owner', 'admin', 'moderator'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Moderation permission required.');
    const snap = await db.collection('reports').where('status', '==', 'open').limit(100).get();
    await writeAdminAudit(actor, 'reports_list', '', { count: snap.size });
    return { reports: snap.docs.map(doc => ({ id: doc.id, ...doc.data() })) };
  }
  if (action === 'audit_list') {
    if (actor.role !== 'owner') throw new AdminHttpsError('permission-denied', 'Owner only.');
    const snap = await db.collection('admin_audit_log').orderBy('created_at', 'desc').limit(100).get();
    return { entries: snap.docs.map(doc => ({ id: doc.id, ...doc.data(), created_at: doc.data().created_at && doc.data().created_at.toDate ? doc.data().created_at.toDate().toISOString() : null })) };
  }
  if (action === 'user_lookup') {
    if (!['owner', 'admin', 'support', 'moderator'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Not permitted.');
    const query = String(data.query || '').trim().slice(0, 128);
    if (!query) throw new AdminHttpsError('invalid-argument', 'Search query required.');
    let snap = await db.collection('users').doc(query).get();
    if (!snap.exists) {
      const byEmail = await db.collection('users').where('email', '==', query.toLowerCase()).limit(5).get();
      snap = byEmail.docs[0] || snap;
    }
    await writeAdminAudit(actor, 'user_lookup', query);
    return snap.exists ? { found: true, uid: snap.id, profile: snap.data() } : { found: false };
  }
  if (action === 'official_status_draft') {
    if (!['owner', 'admin'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Not permitted.');
    const ref = await db.collection('official_statuses').add({
      status: 'draft', publisher: 'Luma Official', placement: ['stories', 'official_chat'],
      interaction: 'view_only', body: String(data.body || '').slice(0, 2000),
      created_by: actor.uid, created_at: admin.firestore.FieldValue.serverTimestamp(),
    });
    await writeAdminAudit(actor, 'official_status_draft_created', ref.id);
    return { success: true, draft_id: ref.id };
  }
  if (action === 'emergency_draft') {
    if (!['owner', 'admin'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Not permitted.');
    const ref = await db.collection('admin_emergency_drafts').add({
      status: 'draft', body: String(data.body || '').slice(0, 2000),
      created_by: actor.uid, created_at: admin.firestore.FieldValue.serverTimestamp(),
    });
    await writeAdminAudit(actor, 'emergency_draft_created', ref.id);
    return { success: true, draft_id: ref.id };
  }
  if (action === 'premium_grant_request' || action === 'premium_grant' || action === 'premium_revoke_admin_grant') {
    if (!['owner', 'admin'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Not permitted.');
    const uid = String(data.uid || '');
    if (!uid) throw new AdminHttpsError('invalid-argument', 'Target user UID required.');
    const target = await admin.auth().getUser(uid);
    if (target.email?.toLowerCase() === OWNER_EMAIL) throw new AdminHttpsError('permission-denied', 'Owner account is protected.');
    if (action === 'premium_revoke_admin_grant') {
      const claims = { ...(target.customClaims || {}) };
      delete claims.luma_admin_premium_expires_at;
      await admin.auth().setCustomUserClaims(uid, claims);
      await db.collection('users').doc(uid).set({
        admin_premium_expires_at: admin.firestore.FieldValue.delete(),
        admin_premium_grant_source: admin.firestore.FieldValue.delete(),
        admin_premium_granted_by: admin.firestore.FieldValue.delete(),
      }, { merge: true });
      await admin.auth().revokeRefreshTokens(uid);
      await writeAdminAudit(actor, 'premium_admin_grant_revoked', uid);
      return { success: true };
    }
    const days = Number(data.days);
    if (![7, 30, 90, 365].includes(days)) throw new AdminHttpsError('invalid-argument', 'Unsupported grant duration.');
    const expiryMs = Date.now() + days * 86400000;
    const claims = { ...(target.customClaims || {}), luma_admin_premium_expires_at: Math.floor(expiryMs / 1000) };
    await admin.auth().setCustomUserClaims(uid, claims);
    await db.collection('users').doc(uid).set({
      admin_premium_expires_at: admin.firestore.Timestamp.fromMillis(expiryMs),
      admin_premium_grant_source: 'admin_grant',
      admin_premium_granted_by: actor.uid,
    }, { merge: true });
    await writeAdminAudit(actor, 'premium_admin_grant', uid, { days, expires_at_ms: expiryMs });
    return { success: true, uid, days, expires_at_ms: expiryMs };
  }
  if (action === 'admin_management_open') {
    if (actor.role !== 'owner') throw new AdminHttpsError('permission-denied', 'Owner only.');
    return { success: true };
  }
  if (action === 'admin_set_role') {
    if (actor.role !== 'owner') throw new AdminHttpsError('permission-denied', 'Owner only.');
    const uid = String(data.uid || '');
    const role = String(data.role || '');
    if (!uid || !['admin', 'moderator', 'support', 'analyst'].includes(role)) {
      throw new AdminHttpsError('invalid-argument', 'Valid UID and non-owner role required.');
    }
    const target = await admin.auth().getUser(uid);
    if (target.email?.toLowerCase() === OWNER_EMAIL) throw new AdminHttpsError('permission-denied', 'Owner identity cannot be reassigned.');
    await admin.auth().setCustomUserClaims(uid, { ...(target.customClaims || {}), luma_admin: true, luma_admin_role: role });
    await db.collection('admin_accounts').doc(uid).set({
      uid, email: target.email || '', role, status: 'active',
      updated_at: admin.firestore.FieldValue.serverTimestamp(), updated_by: actor.uid,
    }, { merge: true });
    await writeAdminAudit(actor, 'admin_role_assigned', uid, { role });
    return { success: true, uid, role };
  }
  if (action === 'admin_suspend' || action === 'admin_remove') {
    if (actor.role !== 'owner') throw new AdminHttpsError('permission-denied', 'Owner only.');
    const uid = String(data.uid || '');
    if (!uid || uid === actor.uid) throw new AdminHttpsError('invalid-argument', 'A different administrator UID is required.');
    const target = await admin.auth().getUser(uid);
    if (target.email?.toLowerCase() === OWNER_EMAIL || target.customClaims?.luma_admin_role === 'owner') {
      throw new AdminHttpsError('permission-denied', 'The Owner cannot be suspended or removed.');
    }
    const claims = { ...(target.customClaims || {}) };
    delete claims.luma_admin; delete claims.luma_admin_role;
    await admin.auth().setCustomUserClaims(uid, claims);
    await admin.auth().revokeRefreshTokens(uid);
    await db.collection('admin_accounts').doc(uid).set({
      status: action === 'admin_suspend' ? 'suspended' : 'removed',
      role: admin.firestore.FieldValue.delete(),
      updated_at: admin.firestore.FieldValue.serverTimestamp(), updated_by: actor.uid,
    }, { merge: true });
    await writeAdminAudit(actor, action, uid);
    return { success: true };
  }
  if (action === 'user_ban' || action === 'user_unban') {
    if (!['owner', 'admin', 'moderator'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Moderation permission required.');
    const uid = String(data.uid || '');
    if (!uid) throw new AdminHttpsError('invalid-argument', 'User UID required.');
    const target = await admin.auth().getUser(uid);
    if (target.email?.toLowerCase() === OWNER_EMAIL || target.customClaims?.luma_admin_role === 'owner') {
      throw new AdminHttpsError('permission-denied', 'Owner account is protected.');
    }
    const banned = action === 'user_ban';
    await admin.auth().updateUser(uid, { disabled: banned });
    await admin.auth().revokeRefreshTokens(uid);
    await db.collection('users').doc(uid).set({
      account_status: banned ? 'banned' : 'active',
      moderation_reason: String(data.reason || '').slice(0, 500),
      moderation_actor: actor.uid,
      moderation_updated_at: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    await writeAdminAudit(actor, action, uid, { reason: String(data.reason || '').slice(0, 300) });
    return { success: true };
  }
  if (action === 'user_restrict') {
    if (!['owner', 'admin', 'moderator'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Moderation permission required.');
    const uid = String(data.uid || '');
    if (!uid) throw new AdminHttpsError('invalid-argument', 'User UID required.');
    await db.collection('users').doc(uid).set({
      messaging_restricted: data.messaging === true,
      calling_restricted: data.calling === true,
      group_creation_restricted: data.groups === true,
      moderation_reason: String(data.reason || '').slice(0, 500),
      moderation_actor: actor.uid,
      moderation_updated_at: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    await writeAdminAudit(actor, 'user_restrict', uid);
    return { success: true };
  }
  if (action === 'report_resolve') {
    if (!['owner', 'admin', 'moderator'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Moderation permission required.');
    const reportId = String(data.reportId || '');
    if (!reportId) throw new AdminHttpsError('invalid-argument', 'Report ID required.');
    await db.collection('reports').doc(reportId).set({
      status: 'resolved', resolution: String(data.resolution || '').slice(0, 500),
      resolved_by: actor.uid, resolved_at: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    await writeAdminAudit(actor, 'report_resolved', reportId);
    return { success: true };
  }
  if (action === 'app_flag_set') {
    if (!['owner', 'admin'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'App control permission required.');
    const key = String(data.key || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 80);
    if (!key) throw new AdminHttpsError('invalid-argument', 'Feature key required.');
    await db.collection('app_remote_config').doc(key).set({
      enabled: data.enabled === true, updated_by: actor.uid,
      updated_at: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    await writeAdminAudit(actor, 'app_flag_set', key, { enabled: data.enabled === true });
    return { success: true };
  }
  if (action === 'broadcast_draft') {
    if (!['owner', 'admin'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Broadcast permission required.');
    const ref = await db.collection('admin_broadcasts').add({
      status: 'draft', audience: String(data.audience || 'all'),
      title: String(data.title || '').slice(0, 120), body: String(data.body || '').slice(0, 2000),
      created_by: actor.uid, created_at: admin.firestore.FieldValue.serverTimestamp(),
    });
    await writeAdminAudit(actor, 'broadcast_draft_created', ref.id);
    return { success: true, draft_id: ref.id };
  }
  if (action === 'support_ticket_update') {
    if (!['owner', 'admin', 'support'].includes(actor.role)) throw new AdminHttpsError('permission-denied', 'Support permission required.');
    const ticketId = String(data.ticketId || '');
    const status = String(data.status || '');
    if (!ticketId || !['pending', 'in_progress', 'resolved', 'escalated'].includes(status)) {
      throw new AdminHttpsError('invalid-argument', 'Ticket ID and valid status required.');
    }
    await db.collection('support_tickets').doc(ticketId).set({
      status, assigned_to: actor.uid, updated_at: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    await writeAdminAudit(actor, 'support_ticket_update', ticketId, { status });
    return { success: true };
  }
  throw new AdminHttpsError('failed-precondition', 'This operation is not enabled yet.');
});


// Server-authoritative call invitation: check recipient privacy and account restrictions
// before writing either supported incoming-call signal.
exports.sendCallInvitation = onCall(async request => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Login required.');
  const callerId = request.auth.uid;
  const data = request.data || {};
  const targetUserId = String(data.targetUserId || '');
  const callId = String(data.callId || '');
  const channelName = String(data.channelName || '');
  const callerName = String(data.callerName || 'Luma user').slice(0, 80);
  const callerAvatar = typeof data.callerAvatar === 'string' ? data.callerAvatar.slice(0, 500) : null;
  const isVideoCall = data.isVideoCall === true;
  if (!targetUserId || targetUserId === callerId || !callId || !channelName ||
      targetUserId.length > 160 || callId.length > 160 || channelName.length > 160) {
    throw new HttpsError('invalid-argument', 'Invalid call invitation.');
  }
  const [callerSnap, targetSnap, privacySnap, flagSnap] = await Promise.all([
    db.collection('users').doc(callerId).get(),
    db.collection('users').doc(targetUserId).get(),
    db.collection('user_settings').doc(targetUserId).get(),
    db.collection('app_remote_config').doc('calls_enabled').get(),
  ]);
  if (!callerSnap.exists || !targetSnap.exists) throw new HttpsError('not-found', 'User not found.');
  const caller = callerSnap.data() || {};
  const target = targetSnap.data() || {};
  const privacy = privacySnap.data() || {};
  if (flagSnap.exists && flagSnap.data().enabled !== true) throw new HttpsError('failed-precondition', 'Calling is currently disabled.');
  if (caller.account_status === 'banned' || caller.calling_restricted === true) throw new HttpsError('permission-denied', 'Your account cannot make calls.');
  if (target.account_status === 'banned' || target.calling_restricted === true || privacy.voice_video_calls_visible === false) {
    throw new HttpsError('permission-denied', 'This user is not accepting calls.');
  }
  const signal = {
    type: 'incoming_call', call_id: callId, caller_id: callerId,
    caller_name: callerName, caller_avatar: callerAvatar, channel_name: channelName,
    is_video_call: isVideoCall, timestamp: new Date().toISOString(),
  };
  await Promise.all([
    admin.database().ref('call_signals/' + targetUserId).push().set(signal),
    db.collection('users').doc(targetUserId).set({
      incoming_call: {
        call_id: callId, caller_id: callerId, caller_name: callerName,
        caller_avatar: callerAvatar, channel_name: channelName, is_video_call: isVideoCall,
        at: admin.firestore.FieldValue.serverTimestamp(),
      },
    }, { merge: true }),
  ]);
  return { success: true };
});


// Forwarding is performed by Admin SDK only after checking every original sender's
// privacy preference. Clients cannot turn a denied forward into a successful copy.
exports.forwardMessages = onCall(async request => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Login required.');
  const uid = request.auth.uid;
  const data = request.data || {};
  const sourceChatId = String(data.sourceChatId || '');
  const messageIds = Array.isArray(data.messageIds) ? [...new Set(data.messageIds.map(String))].slice(0, 30) : [];
  const targetChatIds = Array.isArray(data.targetChatIds) ? [...new Set(data.targetChatIds.map(String))].slice(0, 10) : [];
  if (!sourceChatId || !messageIds.length || !targetChatIds.length ||
      [...messageIds, ...targetChatIds, sourceChatId].some(x => !x || x.length > 180)) {
    throw new HttpsError('invalid-argument', 'Invalid forwarding request.');
  }
  const sourceChatRef = db.collection('chats').doc(sourceChatId);
  const sourceChatSnap = await sourceChatRef.get();
  if (!sourceChatSnap.exists) throw new HttpsError('not-found', 'Source chat not found.');
  const sourceChat = sourceChatSnap.data() || {};
  const sourceParticipants = Array.isArray(sourceChat.participants) ? sourceChat.participants : [];
  if (!sourceParticipants.includes(uid)) throw new HttpsError('permission-denied', 'You are not a member of this chat.');
  const sourceSnaps = await Promise.all(messageIds.map(id => sourceChatRef.collection('messages').doc(id).get()));
  if (sourceSnaps.some(s => !s.exists)) throw new HttpsError('not-found', 'A message is no longer available.');
  const originals = sourceSnaps.map(s => ({ id: s.id, data: s.data() || {} }));
  if (originals.some(x => x.data.type === 'system' || x.data.view_once === true ||
      x.data.deleted_for_everyone === true || x.data._failed === true)) {
    throw new HttpsError('permission-denied', 'One or more messages cannot be forwarded.');
  }
  const senderIds = [...new Set(originals.map(x => String(x.data.sender_id || '')).filter(Boolean))];
  const settings = await Promise.all(senderIds.map(id => db.collection('user_settings').doc(id).get()));
  if (settings.some(s => s.data()?.forwarded_messages === false)) {
    throw new HttpsError('permission-denied', 'A sender does not allow this message to be forwarded.');
  }
  const targets = await Promise.all(targetChatIds.map(id => db.collection('chats').doc(id).get()));
  if (targets.some(s => !s.exists || !(Array.isArray(s.data()?.participants) && s.data().participants.includes(uid)))) {
    throw new HttpsError('permission-denied', 'You are not a member of every destination chat.');
  }
  const writes = [];
  const batch = db.batch();
  const lastOriginal = originals[originals.length - 1].data;
  const preview = previewOf(lastOriginal);
  for (let i = 0; i < targets.length; i++) {
    const targetRef = targets[i].ref;
    const targetData = targets[i].data() || {};
    const members = Array.isArray(targetData.admins) ? targetData.admins : [];
    const isAdmin = members.includes(uid) || targetData.created_by === uid ||
      (targetData.participants_data?.[uid]?.role === 'admin');
    if (targetData.type === 'group' && targetData.restrict_forwarding === true && !isAdmin) {
      throw new HttpsError('permission-denied', 'Forwarding is restricted in one of the destination groups.');
    }
    for (const original of originals) {
      const newRef = targetRef.collection('messages').doc();
      const payload = { ...original.data };
      for (const key of ['id', 'sender_id', 'created_at', 'updated_at', 'read_by', 'delivered_to',
        'is_read', 'sent_to_fcm', 'notification_status', 'notification_claimed_at',
        'notification_sent_at', 'notification_sent_count', 'deleted_for_everyone',
        'deleted_for', 'reactions', 'pinned', 'view_once', '_uploading', '_failed']) delete payload[key];
      payload.forwarded_from = original.data.forwarded_from || original.data.sender_name || 'Original sender';
      payload.forwarded_from_id = original.data.forwarded_from_id || original.data.sender_id || null;
      batch.set(newRef, {
        ...payload, id: newRef.id, sender_id: uid,
        created_at: admin.firestore.FieldValue.serverTimestamp(),
        is_read: false, read_by: [uid], delivered_to: [uid], sent_to_fcm: false,
      });
      writes.push({ chatId: targetRef.id, messageId: newRef.id });
    }
    batch.set(targetRef, {
      last_message: preview, last_message_at: admin.firestore.FieldValue.serverTimestamp(),
      last_message_sender_id: uid,
    }, { merge: true });
  }
  await batch.commit();
  return { success: true, forwarded: writes };
});
