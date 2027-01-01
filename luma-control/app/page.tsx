"use client";

import { useEffect, useMemo, useState, type FormEvent } from "react";
import { initializeApp, getApps } from "firebase/app";
import {
  getAuth, onAuthStateChanged, sendPasswordResetEmail, signInWithEmailAndPassword, signOut,
  type User
} from "firebase/auth";

const firebaseConfig = {
  apiKey: "AIzaSyAZFbGCXrbF0mP3-sHQiKf23lLfd-va5u0",
  authDomain: "luma-chat-2b103.firebaseapp.com",
  projectId: "luma-chat-2b103",
};
const app = getApps().length ? getApps()[0] : initializeApp(firebaseConfig);
const auth = getAuth(app);
const OWNER_EMAIL = "nextechince@gmail.com";

type Metrics = { users: number; active: number; premium: number; communities: number; reports: number; banned: number; tickets: number; admins: number; activity: {day:string;count:number}[]; recent_activity: RecordRow[] };
type Tab = "Overview" | "Users" | "Groups" | "Channels" | "Premium" | "Moderation" | "Support" | "Official Status" | "App Control" | "Broadcast" | "Audit Log" | "Admin Roles" | "Analytics" | "Promotions" | "Devices & Sessions" | "Emergency Mode";
type RecordRow = Record<string, unknown>;

const nav: Tab[] = ["Overview", "Users", "Groups", "Channels", "Premium", "Moderation", "Support", "Official Status", "App Control", "Broadcast", "Promotions", "Devices & Sessions", "Emergency Mode", "Analytics", "Audit Log", "Admin Roles"];
const moduleCopy: Record<Tab, string> = {
  Overview: "Live platform metrics and service health.",
  Users: "Find accounts, inspect profiles, phone numbers and apply account controls.",
  Groups: "Inspect group names, owners, membership counts, visibility and invite details.",
  Channels: "Inspect channel names, owners, subscribers, visibility and invite details.",
  Premium: "Grant or revoke time-limited administrative Premium access.",
  Moderation: "Review reports and enforce account restrictions.",
  Support: "Review customer tickets and update their status.",
  "Official Status": "Prepare official Luma status posts.",
  "App Control": "Manage remote feature flags for the app.",
  Broadcast: "Prepare announcements for the Luma audience.",
  "Audit Log": "Review the history of privileged actions.",
  "Admin Roles": "Manage administrator access and permissions. The Owner account is protected.",
  Analytics: "Live platform usage and moderation metrics.",
  Promotions: "Create, review and disable Premium promotion codes.",
  "Devices & Sessions": "Inspect registered devices and revoke user sessions.",
  "Emergency Mode": "Publish urgent platform notices to connected Luma apps."
};

function errorText(error: unknown) {
  const code = typeof error === "object" && error !== null && "code" in error ? String((error as { code?: unknown }).code || "") : "";
  if (["auth/invalid-credential", "auth/wrong-password", "auth/user-not-found"].includes(code)) {
    return "Email or password was not accepted. Use Forgot password to reset the Owner password, or verify that this email exists in Firebase Authentication.";
  }
  const message = error instanceof Error ? error.message : "The request failed.";
  return message.startsWith("Firebase: ") ? message.slice(9) : message;
}
function asRows(data: unknown): RecordRow[] {
  if (!data || typeof data !== "object") return [];
  const value = data as Record<string, unknown>;
  for (const key of ["users", "communities", "reports", "entries", "statuses", "flags", "tickets", "admins", "promotions", "devices"]) {
    if (Array.isArray(value[key])) return value[key] as RecordRow[];
  }
  if (value.found === true && value.profile && typeof value.profile === "object") return [value.profile as RecordRow];
  return [];
}
function displayValue(value: unknown): string {
  if (value === null || value === undefined) return "—";
  if (typeof value === "object") return JSON.stringify(value);
  return String(value);
}

export default function Home() {
  const [user, setUser] = useState<User | null>(null);
  const [authReady, setAuthReady] = useState(false);
  const [email, setEmail] = useState(OWNER_EMAIL);
  const [password, setPassword] = useState("");
  const [loginBusy, setLoginBusy] = useState(false);
  const [authProvisioning, setAuthProvisioning] = useState(false);
  const [tab, setTab] = useState<Tab>("Overview");
  const [metrics, setMetrics] = useState<Metrics | null>(null);
  const [query, setQuery] = useState("");
  const [uid, setUid] = useState("");
  const [reason, setReason] = useState("");
  const [reportTargetType, setReportTargetType] = useState("user");
  const [reportTargetId, setReportTargetId] = useState("");
  const [reportDetails, setReportDetails] = useState("");
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [duration, setDuration] = useState("30");
  const [flagEnabled, setFlagEnabled] = useState(true);
  const [newRole, setNewRole] = useState("admin");
  const [promotionCode, setPromotionCode] = useState("");
  const [rows, setRows] = useState<RecordRow[]>([]);
  const [result, setResult] = useState<Record<string, unknown> | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  useEffect(() => onAuthStateChanged(auth, current => {
    setUser(current);
    setAuthReady(true);
    if (!current) {
      setMetrics(null);
      setRows([]);
      setResult(null);
    }
  }), []);

  async function adminRequest<T = Record<string, unknown>>(data: Record<string, unknown>): Promise<T> {
    const current = auth.currentUser;
    if (!current) throw new Error("Sign in required.");
    const token = await current.getIdToken();
    const response = await fetch("/api/admin", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: JSON.stringify(data),
    });
    const payload = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(payload.error || "Admin request failed.");
    return payload as T;
  }

  useEffect(() => {
    if (!user || authProvisioning) return;
    let active = true;
    (async () => {
      try {
        const response = await adminRequest<Metrics>({ action: "dashboard" });
        if (active) setMetrics(response);
      } catch (e) {
        if (active) setError(errorText(e));
      }
    })();
    return () => { active = false; };
  }, [user, authProvisioning]);

  async function callAdmin<T = Record<string, unknown>>(data: Record<string, unknown>): Promise<T> {
    return adminRequest<T>(data);
  }

  async function refreshDashboard() {
    if (!auth.currentUser) return;
    setBusy(true); setError(""); setNotice("");
    try {
      const response = await adminRequest<Metrics>({ action: "dashboard" });
      setMetrics(response);
      setNotice("Dashboard data refreshed.");
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  }

  async function login(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setLoginBusy(true); setAuthProvisioning(true); setError(""); setNotice("");
    try {
      const credential = await signInWithEmailAndPassword(auth, email.trim(), password);
      await adminRequest<{ success: boolean }>({ action: "bootstrap" });
      await credential.user.getIdToken(true);
      setPassword("");
      setNotice("Owner access verified.");
      await refreshDashboard();
    } catch (e) {
      setError(errorText(e));
      if (auth.currentUser) await signOut(auth).catch(() => {});
    } finally {
      setAuthProvisioning(false);
      setLoginBusy(false);
    }
  }

  async function resetOwnerPassword() {
    setLoginBusy(true); setError(""); setNotice("");
    try {
      if (email.trim().toLowerCase() !== OWNER_EMAIL) throw new Error("Password reset is available only for the allowlisted Owner email.");
      await sendPasswordResetEmail(auth, OWNER_EMAIL);
      setNotice("Password reset email sent. Check the Owner inbox and follow its secure link.");
    } catch (e) {
      setError(errorText(e));
    } finally {
      setLoginBusy(false);
    }
  }

  async function logout() {
    await signOut(auth);
    setTab("Overview");
    setError("");
    setNotice("Signed out.");
  }

  async function runAction(data: Record<string, unknown>) {
    setBusy(true); setError(""); setNotice(""); setResult(null); setRows([]);
    try {
      const response = await callAdmin<Record<string, unknown>>(data);
      setResult(response);
      setRows(asRows(response));
      setNotice("Action completed successfully.");
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  }

  async function loadList(action: "users_list" | "communities_list" | "reports_list" | "audit_list" | "official_status_list" | "app_flags_list" | "support_tickets_list" | "admin_accounts_list" | "promotion_list") {
    setBusy(true); setError(""); setNotice(""); setResult(null); setRows([]);
    try {
      const response = await callAdmin<Record<string, unknown>>({ action, limit: 100, ...(tab === "Groups" ? { communityType: "group" } : tab === "Channels" ? { communityType: "channel" } : {}) });
      setResult(response);
      setRows(asRows(response));
      setNotice("Records loaded.");
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  }

  const columns = useMemo(() => {
    if (!rows.length) return [];
    const preferred = tab === "Users" || tab === "Premium"
      ? ["uid", "email", "phone_number", "username", "display_name", "premium_status", "premium_source", "premium_expires_at", "premium_days_remaining", "account_status"]
      : tab === "Groups" || tab === "Channels"
      ? ["id", "name", "type", "description", "owner_uid", "member_count", "is_public", "username", "invite_link", "created_at"]
      : tab === "Moderation"
      ? ["id", "type", "reason", "reporter_uid", "reported_uid", "status", "created_at"]
      : tab === "Support"
      ? ["id", "subject", "user_uid", "status", "assigned_to", "created_at"]
      : tab === "Admin Roles"
      ? ["uid", "email", "role", "status", "updated_at"]
      : tab === "App Control"
      ? ["id", "enabled", "updated_by", "updated_at"]
      : ["created_at", "actor_email", "actor_role", "action", "target"];
    const keys = Object.keys(rows[0]);
    return [...preferred.filter(key => keys.includes(key)), ...keys.filter(key => !preferred.includes(key))].slice(0, 10);
  }, [rows, tab]);

  if (!authReady) return <main className="auth-shell"><section className="auth-card"><div className="brand-mark">L</div><p className="muted">Checking secure Owner session…</p></section></main>;

  if (!user) return (
    <main className="auth-shell">
      <section className="auth-card">
        <div className="brand-mark">L</div>
        <div className="eyebrow">LUMA CHAT / PRIVATE CONSOLE</div>
        <h1>Owner <span>sign in</span></h1>
        <p className="muted">Sign in with the allowlisted Owner account to access platform controls.</p>
        {error && <div className="error" role="alert">{error}</div>}
        <form onSubmit={login}>
          <label htmlFor="owner-email">Owner email</label>
          <input id="owner-email" type="email" value={email} onChange={e => setEmail(e.target.value)} autoComplete="username" required />
          <label htmlFor="owner-password">Password</label>
          <input id="owner-password" type="password" value={password} onChange={e => setPassword(e.target.value)} autoComplete="current-password" required />
          <button className="primary" type="submit" disabled={loginBusy}>{loginBusy ? "Verifying…" : "Sign in securely"}</button>\n          <button className="reset-link" type="button" disabled={loginBusy} onClick={resetOwnerPassword}>Forgot password? Send reset email</button>
        </form>
        <div className="security-note"><span className="status-dot" /> Owner-only access · Firebase authentication · Server-verified permissions</div>
      </section>
    </main>
  );

  const cards: [string, number | undefined, string][] = [
    ["Registered users", metrics?.users, "Accounts in Luma Chat"],
    ["Active users", metrics?.active, "Not currently banned"],
    ["Premium members", metrics?.premium, "Premium entitlement flag"],
    ["Groups & channels", metrics?.communities, "Community conversations"],
    ["Open reports", metrics?.reports, "Awaiting moderation"],
    ["Banned users", metrics?.banned, "Accounts currently disabled"],
    ["Support tickets", metrics?.tickets, "Tickets in the support queue"],
    ["Admin accounts", metrics?.admins, "Provisioned control accounts"]
  ];

  return (
    <main className="console">
      <aside className="sidebar">
        <div className="side-brand"><div className="brand-mini">L</div><div><b>Luma Control</b><small>PLATFORM CONSOLE</small></div></div>
        <div className="side-label">WORKSPACE</div>
        <nav>{nav.map(item => <button key={item} className={tab === item ? "nav-item active" : "nav-item"} onClick={() => { setTab(item); setRows([]); setResult(null); setError(""); setNotice(""); }}><span className="nav-icon">{item === "Overview" ? "◫" : item === "Users" ? "♙" : item === "Premium" ? "✧" : item === "Moderation" ? "⚑" : item === "Official Status" ? "◈" : item === "App Control" ? "⚙" : item === "Broadcast" ? "◉" : "≡"}</span>{item}</button>)}</nav>
        <div className="side-bottom">
          <div className="owner-chip"><span className="avatar">O</span><div><b>Owner</b><small>{user.email || OWNER_EMAIL}</small></div></div>
          <button className="logout" onClick={logout}>Sign out</button>
        </div>
      </aside>

      <section className="main-panel">
        <header className="topbar">
          <div><span className="eyebrow">LUMA CHAT / CONTROL</span><h2>{tab}</h2></div>
          <div className="top-actions"><span className="secure-pill"><span className="status-dot" /> OWNER SESSION</span><button className="refresh" disabled={busy} onClick={refreshDashboard}>↻ Refresh</button></div>
        </header>

        {error && <div className="error banner" role="alert">{error}</div>}
        {notice && <div className="notice banner" role="status">{notice}</div>}

        {tab === "Overview" ? <>
          <section className="welcome"><div><div className="eyebrow">PLATFORM OVERVIEW</div><h1>Welcome back, Owner.</h1><p>{moduleCopy.Overview}</p></div><div className="welcome-orb">L</div></section>
          <div className="section-heading"><div><h3>Platform metrics</h3><p>Counts are returned by the protected Firebase admin service.</p></div><span className="live-label"><span className="status-dot" /> {metrics ? "CONNECTED" : "AWAITING REFRESH"}</span></div>
          <section className="metric-grid">{cards.map(([label, value, desc]) => <article className="metric-card" key={label}><div className="metric-top"><span>{label}</span><span className="metric-symbol">↗</span></div><strong>{value === undefined ? "—" : value.toLocaleString()}</strong><small>{desc}</small></article>)}</section>
          <section className="lower-grid">
            <article className="panel"><div className="panel-head"><h3>Control modules</h3><span>OWNER</span></div><div className="module-grid">{nav.slice(1).map((item, i) => <button key={item} onClick={() => setTab(item)}><span>{["♙", "✧", "⚑", "◎", "◈", "⚙", "◉", "≡"][i]}</span><b>{item}</b><small>Open workspace →</small></button>)}</div></article>
            <article className="panel health"><div className="panel-head"><h3>Security posture</h3><span className="good">SERVER ENFORCED</span></div><div className="health-line"><i /> Firebase Owner authentication</div><div className="health-line"><i /> Server-side role verification</div><div className="health-line"><i /> Privileged actions require Owner claims</div><div className="health-line"><i /> Audit records for admin operations</div><div className="health-line"><i /> Authenticated mobile config sync every 20 seconds</div><p>All privileged actions are checked by the Firebase backend. A signed-in account without an active Owner role cannot use the control API.</p></article>
          </section>
          <section className="lower-grid activity-overview">
            <article className="panel"><div className="panel-head"><h3>Administrator activity</h3><span>LAST 7 DAYS</span></div><div className="activity-bars">{(metrics?.activity || []).map(item => { const max = Math.max(1,...(metrics?.activity || []).map(day => day.count)); return <div className="activity-bar" key={item.day}><div className="activity-track"><i style={{height:`${Math.max(5,item.count/max*100)}%`}} /></div><b>{item.count}</b><small>{item.day}</small></div>; })}</div></article>
            <article className="panel"><div className="panel-head"><h3>Recent admin actions</h3><button className="refresh" onClick={() => setTab("Audit Log")}>Full audit log</button></div>{(metrics?.recent_activity || []).length ? (metrics?.recent_activity || []).map(item => <div className="recent-item" key={String(item.id)}><span className="recent-dot" /><div><b>{displayValue(item.action)}</b><small>{displayValue(item.actor_email)} · {displayValue(item.target)}</small></div></div>) : <p className="hint">No recent administrator actions recorded.</p>}</article>
          </section>
        </> : <section className="workspace panel">
          <div className="eyebrow">OWNER WORKSPACE</div><h1>{tab}</h1><p>{moduleCopy[tab]}</p>

          {tab === "Users" && <>
            <div className="action-row"><input value={query} onChange={e => setQuery(e.target.value)} placeholder="UID or exact email" /><button className="refresh" disabled={busy || !query.trim()} onClick={() => runAction({ action: "user_lookup", query })}>Find user</button><button className="refresh" disabled={busy} onClick={() => loadList("users_list")}>Load users</button></div>
            <div className="action-row"><input value={uid} onChange={e => setUid(e.target.value)} placeholder="Target user UID" /><input value={reason} onChange={e => setReason(e.target.value)} placeholder="Reason (required for moderation)" /></div>
            <div className="action-row"><button className="refresh danger" disabled={busy || !uid.trim() || !reason.trim()} onClick={() => runAction({ action: "user_ban", uid, reason })}>Ban user</button><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "user_unban", uid, reason })}>Unban user</button><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "officiality_set", uid, enabled: true })}>Grant official badge</button><button className="refresh danger" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "officiality_set", uid, enabled: false })}>Revoke official badge</button><button className="refresh" disabled={busy || !uid.trim() || !reason.trim()} onClick={() => runAction({ action: "user_restrict", uid, reason, messaging: true, calling: true, groups: true })}>Restrict messaging / calls / groups</button><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "user_restrict", uid, reason: "Restrictions cleared by Owner", messaging: false, calling: false, groups: false })}>Clear restrictions</button></div>
          </>}

          {tab === "Groups" && <div className="action-row"><button className="refresh" disabled={busy} onClick={() => loadList("communities_list")}>Load groups</button><span className="hint">Group ID, description, owner, member count, public/private state and invite details.</span></div>}
          {tab === "Channels" && <div className="action-row"><button className="refresh" disabled={busy} onClick={() => loadList("communities_list")}>Load channels</button><span className="hint">Channel ID, description, owner, subscriber count, public/private state and invite details.</span></div>}

          {tab === "Premium" && <><div className="action-row"><button className="refresh" disabled={busy} onClick={() => loadList("users_list")}>Load all users + Premium / phone details</button><input value={uid} onChange={e => setUid(e.target.value)} placeholder="Target user UID or email" /><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "user_lookup", query: uid.trim() })}>Check Premium status</button><select value={duration} onChange={e => setDuration(e.target.value)}><option value="7">7 days</option><option value="30">30 days</option><option value="90">90 days</option><option value="365">365 days</option></select></div><div className="action-row"><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "premium_grant", uid, days: Number(duration) })}>Grant Premium</button><button className="refresh danger" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "premium_revoke_admin_grant", uid })}>Revoke admin grant</button></div><p className="hint">Use Check Premium status to view whether the account is Premium, its entitlement source, exact expiry date and remaining days.</p></>}

          {tab === "Moderation" && <>
            <h3>Report a user, group or channel</h3>
            <div className="action-row">
              <select value={reportTargetType} onChange={e => setReportTargetType(e.target.value)}>
                <option value="user">User</option>
                <option value="group">Group</option>
                <option value="channel">Channel</option>
              </select>
              <input value={reportTargetId} onChange={e => setReportTargetId(e.target.value)} placeholder={reportTargetType === "user" ? "User UID" : reportTargetType === "group" ? "Group chat ID" : "Channel ID"} />
            </div>
            <div className="action-row">
              <input value={reason} onChange={e => setReason(e.target.value)} placeholder="Reason for report" />
              <input value={reportDetails} onChange={e => setReportDetails(e.target.value)} placeholder="Additional details (optional)" />
              <button className="refresh danger" disabled={busy || !reportTargetId.trim() || !reason.trim()} onClick={() => runAction({ action: "report_create", targetType: reportTargetType, targetId: reportTargetId.trim(), reason: reason.trim(), details: reportDetails.trim() })}>Submit report</button>
            </div>
            <p className="hint">Reports are saved to the moderation queue with your admin identity and can be reviewed by moderators.</p>
            <div className="action-row"><button className="refresh" disabled={busy} onClick={() => loadList("reports_list")}>Load open reports</button></div>
            <div className="action-row"><input value={query} onChange={e => setQuery(e.target.value)} placeholder="Report ID" /><input value={reason} onChange={e => setReason(e.target.value)} placeholder="Resolution note" /><button className="refresh" disabled={busy || !query.trim() || !reason.trim()} onClick={() => runAction({ action: "report_resolve", reportId: query, resolution: reason })}>Resolve report</button></div>
          </>}

          {tab === "Support" && <>
            <div className="action-row"><button className="refresh" disabled={busy} onClick={() => loadList("support_tickets_list")}>Load support tickets</button></div>
            <div className="action-row"><input value={query} onChange={e => setQuery(e.target.value)} placeholder="Ticket ID" /><select value={duration} onChange={e => setDuration(e.target.value)}><option value="pending">Pending</option><option value="in_progress">In progress</option><option value="resolved">Resolved</option><option value="escalated">Escalated</option></select><button className="refresh primary-action" disabled={busy || !query.trim()} onClick={() => runAction({ action: "support_ticket_update", ticketId: query, status: duration })}>Update ticket</button></div>
          </>}
          {tab === "Official Status" && <><h3>Official status publisher</h3><div className="action-row"><input value={uid} onChange={e => setUid(e.target.value)} placeholder="Firebase UID of account allowed to post official status" /><button className="refresh primary-action" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "official_status_account_set", uid: uid.trim() })}>Set official status account</button></div><p className="hint">This account receives public status audience automatically. Changes sync to Android and Web without an app update.</p><textarea value={body} onChange={e => setBody(e.target.value)} placeholder="Official status content" maxLength={2000} /><div className="action-row"><button className="refresh primary-action" disabled={busy || !body.trim()} onClick={() => runAction({ action: "official_status_publish", body })}>Publish official status</button><button className="refresh" disabled={busy} onClick={() => loadList("official_status_list")}>View published statuses</button></div><p className="hint">Published text appears in the app’s Status feed for 24 hours. Review the wording before publishing.</p></>}

          {tab === "App Control" && <>
            <div className="action-row"><button className="refresh" disabled={busy} onClick={() => loadList("app_flags_list")}>Load current controls</button></div>
            <div className="module-grid">
              {[
                ["maintenance_mode", "Maintenance mode"],
                ["messaging_enabled", "Messaging"],
                ["calls_enabled", "Voice & video calls"],
                ["groups_enabled", "Groups & channels"],
                ["status_enabled", "Status"],
                ["ai_enabled", "Luma AI"],
                ["media_uploads_enabled", "Media uploads"],
                ["new_signups_enabled", "New registrations"]
              ].map(([key, label]) => {
                const saved = rows.find(row => row.id === key);
                const enabled = saved ? saved.enabled === true : key === "maintenance_mode" ? false : true;
                return <article className="metric-card" key={key}>
                  <div className="metric-top"><span>{label}</span><span className={enabled ? "good" : "danger"}>{enabled ? "ON" : "OFF"}</span></div>
                  <button className={enabled ? "refresh danger" : "refresh primary-action"} disabled={busy} onClick={async () => { await runAction({ action: "app_flag_set", key, enabled: !enabled }); await loadList("app_flags_list"); }}>{enabled ? "Disable" : "Enable"}</button>
                </article>;
              })}
            </div>
            <p className="hint">Controls update connected app sessions live. Maintenance mode is off unless explicitly enabled; other features default on until disabled.</p>
          </>}

          {tab === "Broadcast" && <><input value={title} onChange={e => setTitle(e.target.value)} placeholder="Announcement title" maxLength={120} /><textarea value={body} onChange={e => setBody(e.target.value)} placeholder="Announcement message" maxLength={2000} /><div className="action-row"><button className="refresh" disabled={busy || !title.trim() || !body.trim()} onClick={() => runAction({ action: "broadcast_draft", title, body, audience: "all" })}>Save broadcast draft</button><button className="refresh primary-action" disabled={busy || !title.trim() || !body.trim()} onClick={() => runAction({ action: "broadcast_publish", title, body, audience: "all" })}>Publish to app now</button></div><p className="hint">Published announcements appear live at the top of the Luma app. Drafts remain private.</p></>}

          {tab === "Analytics" && <><button className="refresh" disabled={busy} onClick={() => runAction({ action: "analytics_summary" })}>Load live analytics</button></>}
          {tab === "Promotions" && <>
            <div className="action-row"><input value={promotionCode} onChange={e => setPromotionCode(e.target.value)} placeholder="Promotion code" /><select value={duration} onChange={e => setDuration(e.target.value)}><option value="7">7 days</option><option value="30">30 days</option><option value="90">90 days</option><option value="365">365 days</option></select><input value={reason} onChange={e => setReason(e.target.value)} placeholder="Maximum uses (default 1)" /></div>
            <div className="action-row"><button className="refresh primary-action" disabled={busy || !promotionCode.trim()} onClick={() => runAction({ action: "promotion_create", code: promotionCode, days: Number(duration), max_uses: Number(reason) || 1 })}>Create promotion</button><button className="refresh" disabled={busy} onClick={() => loadList("promotion_list")}>Load promotions</button></div>
          </>}
          {tab === "Devices & Sessions" && <>
            <div className="action-row"><input value={uid} onChange={e => setUid(e.target.value)} placeholder="Target user UID" /><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "device_sessions_list", uid })}>Load devices</button><button className="refresh danger" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "device_sessions_revoke", uid })}>Revoke all sessions</button></div>
          </>}
          {tab === "Emergency Mode" && <>
            <textarea value={body} onChange={e => setBody(e.target.value)} placeholder="Urgent notice for all Luma users" maxLength={2000} />
            <div className="action-row"><button className="refresh" disabled={busy || !body.trim()} onClick={() => runAction({ action: "emergency_draft", body })}>Save draft</button><button className="refresh danger" disabled={busy || !body.trim()} onClick={() => runAction({ action: "emergency_publish", body })}>Publish emergency notice</button></div>
          </>}
          {tab === "Audit Log" && <button className="refresh" disabled={busy} onClick={() => loadList("audit_list")}>Load latest 100 audit entries</button>}

          {tab === "Admin Roles" && <>
            <div className="role-warning">Owner-only access management. The primary Owner account cannot be reassigned, suspended or removed.</div>
            <div className="action-row"><button className="refresh" disabled={busy} onClick={() => loadList("admin_accounts_list")}>Load administrator accounts</button></div>
            <div className="role-editor"><label htmlFor="admin-target-uid">Firebase user UID</label><input id="admin-target-uid" value={uid} onChange={e => setUid(e.target.value)} placeholder="Paste administrator UID" /><label htmlFor="admin-role-select">Access role</label><select id="admin-role-select" value={newRole} onChange={e => setNewRole(e.target.value)}><option value="admin">Admin</option><option value="moderator">Moderator</option><option value="support">Support</option><option value="analyst">Analyst</option></select><button className="refresh primary-action" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "admin_set_role", uid: uid.trim(), role: newRole })}>Assign / update role</button></div>
            <div className="action-row"><button className="refresh danger" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "admin_suspend", uid: uid.trim() })}>Suspend administrator</button><button className="refresh danger" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "admin_remove", uid: uid.trim() })}>Remove administrator</button></div>
          </>}

          {busy && <p className="working">Working securely…</p>}
          {rows.length > 0 && <div className="table-wrap"><table><thead><tr>{columns.map(col => <th key={col}>{col.replaceAll("_", " ")}</th>)}</tr></thead><tbody>{rows.map((row, index) => <tr key={String(row.uid || row.id || index)}>{columns.map(col => <td key={col}>{displayValue(row[col])}</td>)}</tr>)}</tbody></table></div>}
          {result && rows.length === 0 && <pre className="result-output">{JSON.stringify(result, null, 2)}</pre>}
        </section>}
        <footer>Private Luma operations · Firebase protected · Not indexed</footer>
      </section>
      <nav className="mobile-bottom-nav" aria-label="Main navigation">
        {(["Overview","Users","App Control","Moderation","Audit Log"] as Tab[]).map((item, index) => (
          <button key={item} className={tab === item ? "mobile-nav-item active" : "mobile-nav-item"} onClick={() => { setTab(item); setRows([]); setResult(null); setError(""); setNotice(""); }}>
            <span>{["⌂","♙","⚙","⚑","≡"][index]}</span><small>{["Home","Users","Control","Review","Logs"][index]}</small>
          </button>
        ))}
      </nav>
    </main>
  );
}
