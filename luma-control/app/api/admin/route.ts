import { NextRequest, NextResponse } from "next/server";
import { cert, getApps, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, getFirestore, Timestamp } from "firebase-admin/firestore";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const OWNER_EMAIL = "nextechince@gmail.com";
const PROJECT_ID = "luma-chat-2b103";
const FEATURE_FLAG_KEYS = new Set([
  "maintenance_mode", "messaging_enabled", "calls_enabled", "groups_enabled",
  "status_enabled", "ai_enabled", "media_uploads_enabled", "new_signups_enabled"
]);

function services() {
  if (!getApps().length) {
    const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
    if (!raw) throw new Error("FIREBASE_SERVICE_ACCOUNT_JSON is not configured in Vercel.");
    const credentials = JSON.parse(raw);
    if (credentials.project_id !== PROJECT_ID) throw new Error("The Firebase service account belongs to the wrong project.");
    initializeApp({ credential: cert(credentials), projectId: PROJECT_ID });
  }
  return { auth: getAuth(), db: getFirestore() };
}

function jsonError(message: string, status: number) {
  return NextResponse.json({ error: message }, { status });
}

async function actorFor(request: NextRequest) {
  const header = request.headers.get("authorization") || "";
  const token = header.startsWith("Bearer ") ? header.slice(7) : "";
  if (!token) throw Object.assign(new Error("Sign in required."), { status: 401 });
  const { auth, db } = services();
  const decoded = await auth.verifyIdToken(token, true);
  const role = String(decoded.luma_admin_role || "");
  if (role === "owner" && (String(decoded.email || "").toLowerCase() !== OWNER_EMAIL || decoded.email_verified !== true)) {
    throw Object.assign(new Error("The verified Owner identity is required."), { status: 403 });
  }
  if (!decoded.luma_admin || !["owner", "admin", "moderator", "support", "analyst"].includes(role)) {
    throw Object.assign(new Error("Administrator permission required."), { status: 403 });
  }
  const account = await db.collection("admin_accounts").doc(decoded.uid).get();
  const saved = account.exists ? account.data() || {} : {};
  if (saved.status !== "active" || saved.role !== role) {
    throw Object.assign(new Error("Administrator access is inactive or has changed. Sign in again."), { status: 403 });
  }
  return { auth, db, actor: { uid: decoded.uid, role, email: String(decoded.email || "") } };
}

async function audit(db: FirebaseFirestore.Firestore, actor: {uid:string;role:string;email:string}, action: string, target = "", details: Record<string, unknown> = {}) {
  await db.collection("admin_audit_log").add({
    actor_uid: actor.uid, actor_email: actor.email, actor_role: actor.role,
    action, target: String(target || ""), details, created_at: FieldValue.serverTimestamp()
  });
}

function premiumDetails(data: Record<string, unknown>) {
  const asDate = (value: unknown): Date | null => {
    if (value && typeof value === "object" && "toDate" in value && typeof (value as {toDate?:unknown}).toDate === "function") {
      const date = (value as {toDate:()=>Date}).toDate();
      return Number.isNaN(date.getTime()) ? null : date;
    }
    if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
    if (typeof value === "number") {
      const date = new Date(value < 1e12 ? value * 1000 : value);
      return Number.isNaN(date.getTime()) ? null : date;
    }
    if (typeof value === "string" && value.trim()) {
      const date = new Date(value);
      return Number.isNaN(date.getTime()) ? null : date;
    }
    return null;
  };
  const now = Date.now();
  const paidExpiry = asDate(data.premium_expires_at);
  const adminExpiry = asDate(data.admin_premium_expires_at);
  const paidActive = data.is_premium === true && data.premium_verified === true && !!paidExpiry && paidExpiry.getTime() > now;
  const adminActive = data.admin_premium_grant_source === "admin_grant" && !!adminExpiry && adminExpiry.getTime() > now;
  const activeExpiry = [paidActive ? paidExpiry : null, adminActive ? adminExpiry : null]
    .filter((value): value is Date => value !== null)
    .sort((left, right) => right.getTime() - left.getTime())[0] || null;
  const latestExpiry = [paidExpiry, adminExpiry].filter((value): value is Date => value !== null)
    .sort((left, right) => right.getTime() - left.getTime())[0] || null;
  const active = paidActive || adminActive;
  const expiry = activeExpiry || latestExpiry;
  return {
    premium_active: active,
    premium_status: active ? "Active" : expiry && expiry.getTime() <= now ? "Expired" : "Not Premium",
    premium_source: paidActive && adminActive ? "Paid + Admin grant" : paidActive ? "Paid subscription" : adminActive ? "Admin grant" : "—",
    premium_expires_at: expiry?.toISOString() || null,
    premium_days_remaining: active && expiry ? Math.max(0, Math.ceil((expiry.getTime() - now) / 86400000)) : 0,
  };
}

const allowed = (role: string, roles: string[]) => roles.includes(role);
const fail = (message: string, status = 400): never => { throw Object.assign(new Error(message), { status }); };

async function handleAction(db: FirebaseFirestore.Firestore, auth: ReturnType<typeof getAuth>, actor: {uid:string;role:string;email:string}, data: Record<string, unknown>) {
  const action = String(data.action || "");
  const role = actor.role;
  if (action === "dashboard") {
    const counts = await Promise.all([
      db.collection("users").count().get(),
      db.collection("users").where("luma_premium", "==", true).count().get(),
      db.collection("chats").where("type", "in", ["group", "channel"]).count().get(),
      db.collection("reports").where("status", "==", "open").count().get(),
      db.collection("users").where("account_status", "==", "banned").count().get(),
      db.collection("support_tickets").count().get(),
      db.collection("admin_accounts").where("status", "==", "active").count().get()
    ]);
    const activitySnap = await db.collection("admin_audit_log").where("created_at", ">=", Timestamp.fromMillis(Date.now() - 7 * 86400000)).orderBy("created_at", "desc").limit(500).get();
    const activityDays = Array.from({length:7}, (_,i) => { const date = new Date(); date.setHours(0,0,0,0); date.setDate(date.getDate() - (6-i)); return { day: date.toLocaleDateString("en-US",{weekday:"short"}), key: date.toISOString().slice(0,10), count: 0 }; });
    for (const doc of activitySnap.docs) { const value = doc.data().created_at?.toDate?.(); if (value) { const item = activityDays.find(day => day.key === value.toISOString().slice(0,10)); if (item) item.count++; } }
    const recent = activitySnap.docs.slice(0,6).map(doc => { const data = doc.data(); return { id:doc.id, action:String(data.action||"Admin action"), actor_email:String(data.actor_email||""), actor_role:String(data.actor_role||""), target:String(data.target||""), created_at:data.created_at?.toDate?.().toISOString?.() || null }; });
    await audit(db, actor, "dashboard_view");
    return { users: counts[0].data().count, active: counts[0].data().count - counts[4].data().count, premium: counts[1].data().count, communities: counts[2].data().count, reports: counts[3].data().count, banned: counts[4].data().count, tickets: counts[5].data().count, admins: counts[6].data().count, activity: activityDays, recent_activity: recent };
  }
  if (action === "users_list") {
    if (!allowed(role, ["owner","admin","support","moderator"])) fail("Not permitted.",403);
    const limit = Math.min(100, Math.max(1, Number(data.limit) || 50));
    let snap;
    try { snap = await db.collection("users").orderBy("created_at","desc").limit(limit).get(); }
    catch { snap = await db.collection("users").limit(limit).get(); }
    await audit(db, actor, action, "", { count: snap.size });
    return { users: snap.docs.map(doc => {
      const profile = doc.data();
      const canViewPhone = allowed(role, ["owner","admin"]);
      return {
        uid: doc.id,
        ...profile,
        phone_number: canViewPhone ? (profile.phone_number || profile.phone || profile.mobile_number || null) : null,
        ...premiumDetails(profile)
      };
    }) };
  }
  if (action === "communities_list") {
    if (!allowed(role, ["owner","admin","moderator","support"])) fail("Not permitted.",403);
    const type = String(data.communityType || "").trim().toLowerCase();
    if (!["group","channel"].includes(type)) fail("Choose a group or channel.");
    const limit = Math.min(100, Math.max(1, Number(data.limit) || 50));
    const source = await db.collection("chats").limit(Math.min(500, limit * 5)).get();
    const matches = source.docs.filter(doc => {
      const item = doc.data();
      const actual = String(item.type || item.chat_type || item.kind || "").toLowerCase();
      return actual === type || (type === "group" && item.is_group === true) || (type === "channel" && item.is_channel === true);
    }).slice(0, limit);
    await audit(db, actor, action, "", { type, count: matches.length });
    return { communities: matches.map(doc => {
      const item = doc.data();
      const members = Array.isArray(item.participants) ? item.participants.length
        : Array.isArray(item.member_ids) ? item.member_ids.length
        : Number(item.member_count || item.members_count || 0);
      return {
        id: doc.id,
        type,
        name: item.name || item.title || item.group_name || item.channel_name || "Unnamed",
        description: item.description || item.bio || "",
        owner_uid: item.owner_uid || item.created_by || item.creator_uid || null,
        creator_uid: item.creator_uid || item.created_by || null,
        member_count: members,
        is_public: item.is_public ?? item.public ?? null,
        username: item.username || item.public_username || null,
        invite_link: item.invite_link || item.link || null,
        photo_url: item.photo_url || item.avatar_url || item.image_url || null,
        created_at: item.created_at || item.timestamp || null,
        status: item.status || (item.is_active === false ? "inactive" : "active")
      };
    }) };
  }
  }
  if (action === "report_create") {
    if (!allowed(role, ["owner","admin","moderator"])) fail("Moderation permission required.",403);
    const targetType = String(data.targetType || "").trim().toLowerCase();
    const targetId = String(data.targetId || "").trim().slice(0,128);
    const reason = String(data.reason || "").trim().slice(0,160);
    const details = String(data.details || "").trim().slice(0,2000);
    if (!["user","group","channel"].includes(targetType)) fail("Choose a user, group or channel.");
    if (!targetId || !reason) fail("Target ID and report reason are required.");
    let targetName = "";
    if (targetType === "user") {
      const target = await db.collection("users").doc(targetId).get();
      if (!target.exists) fail("User not found.",404);
      const profile = target.data() || {};
      targetName = String(profile.display_name || profile.username || profile.email || targetId);
    } else {
      const target = await db.collection("chats").doc(targetId).get();
      if (!target.exists) fail("Group or channel not found.",404);
      const profile = target.data() || {};
      const actualType = String(profile.type || "").toLowerCase();
      if (actualType !== targetType) fail("The selected ID does not belong to a " + targetType + ".",400);
      targetName = String(profile.name || profile.title || targetId);
    }
    const ref = await db.collection("reports").add({
      type: targetType,
      target_type: targetType,
      target_id: targetId,
      target_name: targetName,
      ...(targetType === "user" ? { reported_uid: targetId } : {}),
      reason,
      description: details,
      reporter_uid: actor.uid,
      reporter_email: actor.email,
      reporter_role: actor.role,
      source: "luma_control_admin",
      status: "open",
      created_at: FieldValue.serverTimestamp()
    });
    await audit(db, actor, "report_created", targetId, { target_type: targetType, reason });
    return { success: true, report_id: ref.id, target_type: targetType, target_id: targetId, status: "open" };
  }
  if (action === "reports_list") {
    if (!allowed(role, ["owner","admin","moderator"])) fail("Moderation permission required.",403);
    const snap = await db.collection("reports").where("status","==","open").limit(100).get();
    await audit(db, actor, action, "", { count: snap.size });
    return { reports: snap.docs.map(doc => ({ id: doc.id, ...doc.data() })) };
  }
  if (action === "audit_list") {
    if (role !== "owner") fail("Owner only.",403);
    const snap = await db.collection("admin_audit_log").orderBy("created_at","desc").limit(100).get();
    return { entries: snap.docs.map(doc => ({ id: doc.id, ...doc.data(), created_at: doc.data().created_at?.toDate?.().toISOString?.() || null })) };
  }
  if (action === "user_lookup") {
    if (!allowed(role, ["owner","admin","support","moderator"])) fail("Not permitted.",403);
    const query = String(data.query || "").trim().slice(0,128);
    if (!query) fail("Search query required.");
    let snap = await db.collection("users").doc(query).get();
    if (!snap.exists) {
      const byEmail = await db.collection("users").where("email","==",query.toLowerCase()).limit(5).get();
      snap = byEmail.docs[0] || snap;
    }
    await audit(db, actor, action, query);
    return snap.exists ? { found: true, uid: snap.id, profile: { uid: snap.id, ...(snap.data() || {}), phone_number: allowed(role, ["owner","admin"]) ? ((snap.data() || {}).phone_number || (snap.data() || {}).phone || (snap.data() || {}).mobile_number || null) : null, ...premiumDetails(snap.data() || {}) } } : { found: false };
  }
  if (action === "officiality_set") {
    if (!allowed(role, ["owner","admin"])) fail("Owner or admin permission required.",403);
    const uid = String(data.uid || "").trim().slice(0,128);
    const enabled = data.enabled === true;
    if (!uid) fail("User UID is required.");
    const userRef = db.collection("users").doc(uid);
    const user = await userRef.get();
    if (!user.exists) fail("User not found.",404);
    await userRef.set({
      is_official: enabled,
      official_granted_by: enabled ? actor.uid : null,
      official_granted_at: enabled ? FieldValue.serverTimestamp() : null,
    }, { merge: true });
    await audit(db, actor, "officiality_" + (enabled ? "granted" : "revoked"), uid);
    return { success: true, uid, is_official: enabled };
  }
  if (action === "official_status_account_set") {
    if (!allowed(role, ["owner","admin"])) fail("Not permitted.",403);
    const uid = String(data.uid || "").trim().slice(0,128);
    if (!uid) fail("Account UID is required.");
    const target = await db.collection("users").doc(uid).get();
    if (!target.exists) fail("User account not found.",404);
    await db.collection("app_remote_config").doc("official_status_account_uid").set({
      value: uid, enabled: true, updated_by: actor.uid, updated_at: FieldValue.serverTimestamp()
    }, { merge: true });
    await audit(db, actor, "official_status_account_set", uid);
    return { success: true, official_status_account_uid: uid };
  }
  if (action === "official_status_publish") {
    if (!allowed(role, ["owner","admin"])) fail("Not permitted.",403);
    const body = String(data.body || "").trim().slice(0,2000);
    if (!body) fail("Status content is required.");
    const ref = await db.collection("official_statuses").add({
      status: "published",
      publisher: "Luma Official",
      placement: ["stories", "official_chat"],
      interaction: "view_only",
      type: "text",
      body,
      created_by: actor.uid,
      created_at: FieldValue.serverTimestamp(),
      published_at: FieldValue.serverTimestamp(),
      expires_at: Timestamp.fromMillis(Date.now() + 24 * 60 * 60 * 1000)
    });
    await audit(db, actor, "official_status_published", ref.id);
    return { success: true, status_id: ref.id, status: "published" };
  }
  if (action === "official_status_list") {
    if (!allowed(role, ["owner","admin","moderator"])) fail("Not permitted.",403);
    const snap = await db.collection("official_statuses").orderBy("created_at","desc").limit(50).get();
    return { statuses: snap.docs.map(doc => ({ id: doc.id, ...doc.data(), created_at: doc.data().created_at?.toDate?.().toISOString?.() || null })) };
  }
  if (action === "official_status_draft" || action === "emergency_draft") {
    if (!allowed(role, ["owner","admin"])) fail("Not permitted.",403);
    const collection = action === "official_status_draft" ? "official_statuses" : "admin_emergency_drafts";
    const record = action === "official_status_draft"
      ? { status:"draft", publisher:"Luma Official", placement:["stories","official_chat"], interaction:"view_only", body:String(data.body||"").slice(0,2000), created_by:actor.uid, created_at:FieldValue.serverTimestamp() }
      : { status:"draft", body:String(data.body||"").slice(0,2000), created_by:actor.uid, created_at:FieldValue.serverTimestamp() };
    if (!String(data.body||"").trim()) fail("Content is required.");
    const ref = await db.collection(collection).add(record);
    await audit(db, actor, action + "_created", ref.id);
    return { success:true, draft_id:ref.id };
  }
  if (["premium_grant","premium_revoke_admin_grant","premium_grant_request"].includes(action)) {
    if (!allowed(role, ["owner","admin"])) fail("Not permitted.",403);
    const uid = String(data.uid||"");
    if (!uid) fail("Target user UID required.");
    const target = await auth.getUser(uid);
    if (target.email?.toLowerCase() === OWNER_EMAIL) fail("Owner account is protected.",403);
    if (action === "premium_revoke_admin_grant") {
      const claims = { ...(target.customClaims || {}) }; delete claims.luma_admin_premium_expires_at;
      await auth.setCustomUserClaims(uid, claims);
      await db.collection("users").doc(uid).set({ admin_premium_expires_at:FieldValue.delete(), admin_premium_grant_source:FieldValue.delete(), admin_premium_granted_by:FieldValue.delete() },{merge:true});
      await audit(db,actor,action,uid); return {success:true};
    }
    const days = Number(data.days);
    if (![7,30,90,365].includes(days)) fail("Unsupported grant duration.");
    const expiryMs = Date.now() + days * 86400000;
    await auth.setCustomUserClaims(uid,{...(target.customClaims||{}),luma_admin_premium_expires_at:Math.floor(expiryMs/1000)});
    await db.collection("users").doc(uid).set({admin_premium_expires_at:Timestamp.fromMillis(expiryMs),admin_premium_grant_source:"admin_grant",admin_premium_granted_by:actor.uid},{merge:true});
    // Do not revoke refresh tokens on grant: doing so can sign out the active
    // app session before it can refresh and receive the new Premium claim.
    await audit(db,actor,action,uid,{days,expires_at_ms:expiryMs}); return {success:true,uid,days,expires_at_ms:expiryMs};
  }
  if (action === "admin_accounts_list") {
    if(role!=="owner") fail("Owner only.",403);
    const snap=await db.collection("admin_accounts").limit(100).get();
    return { admins:snap.docs.map(doc=>({uid:doc.id,...doc.data()})) };
  }
  if (action === "admin_management_open") { if(role!=="owner") fail("Owner only.",403); return {success:true}; }
  if (action === "admin_set_role") {
    if(role!=="owner") fail("Owner only.",403);
    const uid=String(data.uid||""), newRole=String(data.role||"");
    if(!uid || !["admin","moderator","support","analyst"].includes(newRole)) fail("Valid UID and non-owner role required.");
    const target=await auth.getUser(uid); if(target.email?.toLowerCase()===OWNER_EMAIL) fail("Owner identity cannot be reassigned.",403);
    await auth.setCustomUserClaims(uid,{...(target.customClaims||{}),luma_admin:true,luma_admin_role:newRole});
    await db.collection("admin_accounts").doc(uid).set({uid,email:target.email||"",role:newRole,status:"active",updated_at:FieldValue.serverTimestamp(),updated_by:actor.uid},{merge:true});
    await audit(db,actor,"admin_role_assigned",uid,{role:newRole}); return {success:true,uid,role:newRole};
  }
  if (action === "admin_suspend" || action === "admin_remove") {
    if(role!=="owner") fail("Owner only.",403);
    const uid=String(data.uid||""); if(!uid||uid===actor.uid) fail("A different administrator UID is required.");
    const target=await auth.getUser(uid);
    if(target.email?.toLowerCase()===OWNER_EMAIL || target.customClaims?.luma_admin_role==="owner") fail("The Owner cannot be suspended or removed.",403);
    const claims={...(target.customClaims||{})}; delete claims.luma_admin; delete claims.luma_admin_role;
    await auth.setCustomUserClaims(uid,claims); await auth.revokeRefreshTokens(uid);
    await db.collection("admin_accounts").doc(uid).set({status:action==="admin_suspend"?"suspended":"removed",role:FieldValue.delete(),updated_at:FieldValue.serverTimestamp(),updated_by:actor.uid},{merge:true});
    await audit(db,actor,action,uid); return {success:true};
  }
  if (action === "user_ban" || action === "user_unban") {
    if(!allowed(role,["owner","admin","moderator"])) fail("Moderation permission required.",403);
    const uid=String(data.uid||""); if(!uid) fail("User UID required.");
    const target=await auth.getUser(uid);
    if(target.email?.toLowerCase()===OWNER_EMAIL || target.customClaims?.luma_admin_role==="owner") fail("Owner account is protected.",403);
    const banned=action==="user_ban";
    // Keep Firebase Authentication enabled so the user can receive the ban
    // screen and can sign back in after an unban. Enforcement is performed by
    // the live app config and Firestore account_status field.
    if (!banned) await auth.updateUser(uid,{disabled:false});
    await db.collection("users").doc(uid).set({
      account_status:banned?"banned":"active",
      moderation_reason:banned?String(data.reason||"Violation of Luma Chat rules").slice(0,500):FieldValue.delete(),
      moderation_actor:actor.uid,
      moderation_updated_at:FieldValue.serverTimestamp()
    },{merge:true});
    await audit(db,actor,action,uid,{reason:String(data.reason||"").slice(0,300)}); return {success:true};
  }
  if (action === "user_restrict") {
    if(!allowed(role,["owner","admin","moderator"])) fail("Moderation permission required.",403);
    const uid=String(data.uid||""); if(!uid) fail("User UID required.");
    const target=await auth.getUser(uid);
    if(target.email?.toLowerCase()===OWNER_EMAIL || target.customClaims?.luma_admin_role==="owner") fail("Owner account is protected.",403);
    await db.collection("users").doc(uid).set({messaging_restricted:data.messaging===true,calling_restricted:data.calling===true,group_creation_restricted:data.groups===true,moderation_reason:String(data.reason||"").slice(0,500),moderation_actor:actor.uid,moderation_updated_at:FieldValue.serverTimestamp()},{merge:true});
    await audit(db,actor,action,uid); return {success:true};
  }
  if (action === "report_resolve") {
    if(!allowed(role,["owner","admin","moderator"])) fail("Moderation permission required.",403);
    const reportId=String(data.reportId||""); if(!reportId) fail("Report ID required.");
    const ref=db.collection("reports").doc(reportId); const snap=await ref.get(); if(!snap.exists) fail("Report not found.",404);
    await ref.set({status:"resolved",resolution:String(data.resolution||"").slice(0,500),resolved_by:actor.uid,resolved_at:FieldValue.serverTimestamp()},{merge:true});
    await audit(db,actor,"report_resolved",reportId); return {success:true};
  }
  if (action === "app_flags_list") {
    if(!allowed(role,["owner","admin"])) fail("App control permission required.",403);
    const snap=await db.collection("app_remote_config").get();
    return { flags:snap.docs.map(doc=>({id:doc.id,...doc.data()})) };
  }
  if (action === "support_tickets_list") {
    if(!allowed(role,["owner","admin","support"])) fail("Support permission required.",403);
    const snap=await db.collection("support_tickets").orderBy("created_at","desc").limit(100).get();
    return { tickets:snap.docs.map(doc=>({id:doc.id,...doc.data()})) };
  }
  if (action === "app_flag_set") {
    if(!allowed(role,["owner","admin"])) fail("App control permission required.",403);
    const key=String(data.key||"").replace(/[^a-zA-Z0-9_-]/g,"").slice(0,80); if(!FEATURE_FLAG_KEYS.has(key)) fail("Unknown app feature control.");
    await db.collection("app_remote_config").doc(key).set({enabled:data.enabled===true,updated_by:actor.uid,updated_at:FieldValue.serverTimestamp()},{merge:true});
    await audit(db,actor,action,key,{enabled:data.enabled===true}); return {success:true};
  }
  if (action === "broadcast_publish") {
    if(!allowed(role,["owner","admin"])) fail("Broadcast permission required.",403);
    const title=String(data.title||"").trim(), body=String(data.body||"").trim();
    if(!title||!body) fail("Announcement title and message are required.");
    const ref=await db.collection("admin_broadcasts").add({
      status:"published",
      audience:String(data.audience||"all"),
      title:title.slice(0,120),
      body:body.slice(0,2000),
      created_by:actor.uid,
      created_at:FieldValue.serverTimestamp(),
      published_at:FieldValue.serverTimestamp(),
      expires_at:Timestamp.fromMillis(Date.now() + 24 * 60 * 60 * 1000)
    });
    await audit(db,actor,"broadcast_published",ref.id);
    return {success:true,broadcast_id:ref.id,status:"published"};
  }
  if (action === "broadcast_draft") {
    if(!allowed(role,["owner","admin"])) fail("Broadcast permission required.",403);
    const title=String(data.title||"").trim(), body=String(data.body||"").trim();
    if(!title||!body) fail("Announcement title and message are required.");
    const ref=await db.collection("admin_broadcasts").add({status:"draft",audience:String(data.audience||"all"),title:title.slice(0,120),body:body.slice(0,2000),created_by:actor.uid,created_at:FieldValue.serverTimestamp()});
    await audit(db,actor,"broadcast_draft_created",ref.id); return {success:true,draft_id:ref.id};
  }
  if (action === "analytics_summary") {
    if (!allowed(role, ["owner","admin","analyst"])) fail("Analytics permission required.",403);
    const [users, banned, premium, chats, messages, reports, tickets] = await Promise.all([
      db.collection("users").count().get(),
      db.collection("users").where("account_status","==","banned").count().get(),
      db.collection("users").where("is_premium","==",true).count().get(),
      db.collection("chats").count().get(),
      db.collectionGroup("messages").count().get(),
      db.collection("reports").count().get(),
      db.collection("support_tickets").count().get()
    ]);
    await audit(db,actor,action);
    return {users:users.data().count,banned:banned.data().count,premium:premium.data().count,chats:chats.data().count,messages:messages.data().count,reports:reports.data().count,tickets:tickets.data().count};
  }
  if (action === "emergency_publish") {
    if (!allowed(role, ["owner","admin"])) fail("Owner or Admin permission required.",403);
    const body = String(data.body || "").trim().slice(0,2000);
    if (!body) fail("Emergency notice content is required.");
    const ref = await db.collection("admin_emergency_notices").add({
      status:"published", body, publisher:"Luma Official", created_by:actor.uid,
      created_at:FieldValue.serverTimestamp(), published_at:FieldValue.serverTimestamp(),
      expires_at:Timestamp.fromMillis(Date.now()+24*60*60*1000)
    });
    await audit(db,actor,action,ref.id);
    return {success:true,notice_id:ref.id,status:"published"};
  }
  if (action === "device_sessions_list") {
    if (!allowed(role, ["owner","admin","support"])) fail("Device management permission required.",403);
    const uid = String(data.uid || "").trim();
    if (!uid) fail("Target user UID required.");
    const snap = await db.collection("users").doc(uid).collection("devices").limit(100).get();
    await audit(db,actor,action,uid,{count:snap.size});
    return {devices:snap.docs.map(doc=>({id:doc.id,...doc.data()}))};
  }
  if (action === "device_sessions_revoke") {
    if (!allowed(role, ["owner","admin"])) fail("Device management permission required.",403);
    const uid = String(data.uid || "").trim();
    if (!uid) fail("Target user UID required.");
    await auth.revokeRefreshTokens(uid);
    await audit(db,actor,action,uid);
    return {success:true,uid,revoked:true};
  }
  if (action === "promotion_create") {
    if (!allowed(role, ["owner","admin"])) fail("Promotion permission required.",403);
    const code = String(data.code || "").trim().toUpperCase().replace(/[^A-Z0-9_-]/g,"").slice(0,32);
    const days = Number(data.days);
    const maxUses = Math.max(1,Math.min(100000,Number(data.max_uses)||1));
    if (!code || ![7,30,90,365].includes(days)) fail("A valid code and duration are required.");
    const ref = db.collection("admin_promotions").doc(code);
    await db.runTransaction(async tx => {
      const existing = await tx.get(ref);
      if (existing.exists) fail("That promotion code already exists.",409);
      tx.create(ref,{code,days,max_uses:maxUses,used_count:0,status:"active",created_by:actor.uid,created_at:FieldValue.serverTimestamp()});
    });
    await audit(db,actor,action,code,{days,max_uses:maxUses});
    return {success:true,code,days,max_uses:maxUses};
  }
  if (action === "promotion_list") {
    if (!allowed(role, ["owner","admin","analyst"])) fail("Promotion permission required.",403);
    const snap = await db.collection("admin_promotions").orderBy("created_at","desc").limit(100).get();
    return {promotions:snap.docs.map(doc=>({id:doc.id,...doc.data()}))};
  }
  if (action === "promotion_set_status") {
    if (!allowed(role, ["owner","admin"])) fail("Promotion permission required.",403);
    const code=String(data.code||"").trim().toUpperCase();
    const status=String(data.status||"");
    if(!code || !["active","disabled"].includes(status)) fail("Promotion code and valid status required.");
    const ref=db.collection("admin_promotions").doc(code);
    const snap=await ref.get(); if(!snap.exists) fail("Promotion not found.",404);
    await ref.set({status,updated_by:actor.uid,updated_at:FieldValue.serverTimestamp()},{merge:true});
    await audit(db,actor,action,code,{status}); return {success:true,code,status};
  }
  if (action === "support_ticket_update") {
    if(!allowed(role,["owner","admin","support"])) fail("Support permission required.",403);
    const ticketId=String(data.ticketId||""), status=String(data.status||"");
    if(!ticketId||!["pending","in_progress","resolved","escalated"].includes(status)) fail("Ticket ID and valid status required.");
    await db.collection("support_tickets").doc(ticketId).set({status,assigned_to:actor.uid,updated_at:FieldValue.serverTimestamp()},{merge:true});
    await audit(db,actor,action,ticketId,{status}); return {success:true};
  }
  fail("This operation is not enabled yet.",501);
}

export async function POST(request: NextRequest) {
  try {
    const data = await request.json() as Record<string, unknown>;
    const action = String(data.action || "");
    if (action === "bootstrap") {
      const header = request.headers.get("authorization") || "";
      const token = header.startsWith("Bearer ") ? header.slice(7) : "";
      if (!token) return jsonError("Sign in required.",401);
      const {auth,db} = services();
      const decoded = await auth.verifyIdToken(token,true);
      if(String(decoded.email||"").toLowerCase()!==OWNER_EMAIL || decoded.email_verified!==true) return jsonError("Verified Owner email required.",403);
      const owners = await db.collection("admin_accounts").where("role","==","owner").limit(2).get();
      if(!owners.empty && !owners.docs.some(doc=>doc.id===decoded.uid)) return jsonError("An Owner is already provisioned.",409);
      const ownerLock = db.collection("admin_system").doc("owner");
      try {
        await db.runTransaction(async transaction => {
          const lock = await transaction.get(ownerLock);
          if (lock.exists && lock.data()?.uid !== decoded.uid) throw Object.assign(new Error("An Owner is already provisioned."), { status: 409 });
          if (!lock.exists) transaction.create(ownerLock, { uid: decoded.uid, email: OWNER_EMAIL, created_at: FieldValue.serverTimestamp() });
        });
      } catch (lockError) {
        const status = Number((lockError as {status?:number}).status || 0);
        if (status === 409) return jsonError("An Owner is already provisioned.",409);
        throw lockError;
      }
      const user = await auth.getUser(decoded.uid);
      await auth.setCustomUserClaims(decoded.uid,{...(user.customClaims||{}),luma_admin:true,luma_admin_role:"owner"});
      await db.collection("admin_accounts").doc(decoded.uid).set({uid:decoded.uid,email:OWNER_EMAIL,role:"owner",status:"active",provisioned_at:FieldValue.serverTimestamp()},{merge:true});
      await db.collection("admin_audit_log").add({actor_uid:decoded.uid,actor_email:OWNER_EMAIL,actor_role:"owner",action:"owner_bootstrap",target:decoded.uid,created_at:FieldValue.serverTimestamp()});
      return NextResponse.json({success:true,role:"owner"},{headers:{"Cache-Control":"no-store"}});
    }
    const {auth,db,actor} = await actorFor(request);
    if(action==="dashboard") return NextResponse.json(await handleAction(db,auth,actor,{action:"dashboard"}), { headers: { "Cache-Control": "no-store" } });
    return NextResponse.json(await handleAction(db,auth,actor,data), { headers: { "Cache-Control": "no-store" } });
  } catch(error) {
    const status = Number((error as {status?:number;code?:string}).status || 0);
    const code = String((error as {code?:string}).code || "");
    const message = error instanceof Error ? error.message : "Request failed.";
    if(status) return jsonError(message,status);
    if(code.startsWith("auth/")) return jsonError(message,401);
    console.error("Luma admin API error:", message);
    return jsonError("Admin service is unavailable. Check the private Firebase service-account configuration and server logs.",500);
  }
}
