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
type Analytics = { totalUsers:number; newUsers30d:number; newUsers90d:number; premiumUsers:number; premiumConversion:number; dailySignups:{day:string;count:number}[]; revenue:{available:boolean; currency:string; total:number; note:string} };
type Tab = "Overview" | "Analytics" | "Users" | "Premium" | "Moderation" | "Support" | "Official Status" | "App Control" | "Broadcast" | "Audit Log" | "Admin Roles";
type RecordRow = Record<string, unknown>;

const nav: Tab[] = ["Overview", "Analytics", "Users", "Premium", "Moderation", "Support", "Official Status", "App Control", "Broadcast", "Audit Log", "Admin Roles"];
const moduleCopy: Record<Tab, string> = {
  Overview: "Live platform metrics and service health.",
  Analytics: "Growth, engagement signals, Premium conversion and verified revenue.",
  Users: "Find accounts, inspect profiles, and apply account controls.",
  Premium: "Grant or revoke time-limited administrative Premium access.",
  Moderation: "Review reports and enforce account restrictions.",
  Support: "Review customer tickets and update their status.",
  "Official Status": "Prepare official Luma status posts.",
  "App Control": "Manage remote feature flags for the app.",
  Broadcast: "Prepare announcements for the Luma audience.",
  "Audit Log": "Review the history of privileged actions.",
  "Admin Roles": "Manage administrator access and permissions. The Owner account is protected."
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
  for (const key of ["users", "reports", "entries", "statuses", "flags", "tickets", "admins"]) {
    if (Array.isArray(value[key])) return value[key] as RecordRow[];
  }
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
  const [analytics, setAnalytics] = useState<Analytics | null>(null);
  const [query, setQuery] = useState("");
  const [uid, setUid] = useState("");
  const [reason, setReason] = useState("");
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [duration, setDuration] = useState("30");
  const [flagEnabled, setFlagEnabled] = useState(true);
  const [newRole, setNewRole] = useState("admin");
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

  async function loadAnalytics() {\n    setBusy(true); setError(""); setNotice("");\n    try { const data = await adminRequest<Analytics>({ action: "analytics" }); setAnalytics(data); setNotice("Analytics refreshed from Firebase."); }\n    catch (e) { setError(errorText(e)); } finally { setBusy(false); }\n  }\n\n  useEffect(() => { if (user && tab === "Analytics") void loadAnalytics(); }, [user, tab]);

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

  async function loadList(action: "users_list" | "reports_list" | "audit_list" | "official_status_list" | "app_flags_list" | "support_tickets_list" | "admin_accounts_list") {
    setBusy(true); setError(""); setNotice(""); setResult(null); setRows([]);
    try {
      const response = await callAdmin<Record<string, unknown>>({ action, limit: 100 });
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
    const preferred = tab === "Users"
      ? ["uid", "email", "username", "display_name", "account_status", "luma_premium", "created_at"]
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
    return [...preferred.filter(key => keys.includes(key)), ...keys.filter(key => !preferred.includes(key))].slice(0, 7);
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

        {tab === "Analytics" ? <section className="workspace panel analytics-workspace">\n          <div className="eyebrow">LUMA INTELLIGENCE / GROWTH</div><h1>Platform analytics</h1><p>Market-style view of user growth and monetisation. Values are sourced from Firebase; unavailable payment data is never estimated.</p>\n          <div className="analytics-toolbar"><span><i className="status-dot" /> LIVE FIREBASE SNAPSHOT</span><button className="refresh" disabled={busy} onClick={loadAnalytics}>↻ Refresh analytics</button></div>\n          <div className="analytics-grid">\n            <article className="analytics-card featured"><small>REGISTERED USERS</small><strong>{analytics?.totalUsers?.toLocaleString() ?? "—"}</strong><span>All accounts currently in Firebase</span></article>\n            <article className="analytics-card"><small>NEW USERS · 30D</small><strong>{analytics?.newUsers30d?.toLocaleString() ?? "—"}</strong><span>Sign-ups in the last 30 days</span></article>\n            <article className="analytics-card"><small>NEW USERS · 90D</small><strong>{analytics?.newUsers90d?.toLocaleString() ?? "—"}</strong><span>Sign-ups in the last 90 days</span></article>\n            <article className="analytics-card"><small>PREMIUM MEMBERS</small><strong>{analytics?.premiumUsers?.toLocaleString() ?? "—"}</strong><span>{analytics ? `${analytics.premiumConversion.toFixed(1)}% of registered users` : "Conversion unavailable"}</span></article>\n            <article className="analytics-card revenue-card"><small>VERIFIED REVENUE</small><strong>{analytics?.revenue.available ? `${analytics.revenue.currency} ${analytics.revenue.total.toLocaleString(undefined,{minimumFractionDigits:2,maximumFractionDigits:2})}` : "Not connected"}</strong><span>{analytics?.revenue.note || "No verified payment ledger is connected yet."}</span></article>\n          </div>\n          <article className="analytics-chart panel"><div className="panel-head"><div><h3>User acquisition</h3><p>Daily new accounts · last 30 days</p></div><span className="good">SIGN-UPS</span></div>\n            {analytics?.dailySignups?.length ? <div className="growth-chart">{analytics.dailySignups.map((item,index) => { const max=Math.max(1,...analytics.dailySignups.map(x=>x.count)); return <div className="growth-column" key={`${item.day}-${index}`} title={`${item.day}: ${item.count} new users`}><div className="growth-track"><i style={{height:`${Math.max(item.count?4:1,item.count/max*100)}%`}} /></div><small>{index%5===0?item.day:""}</small></div>; })}</div> : <div className="chart-empty">{busy ? "Loading growth data…" : "Refresh analytics to load growth data."}</div>}\n          </article>\n          <div className="analytics-footnote"><b>Revenue integrity</b><span>Revenue, MRR and ARR stay unavailable until a verified payment or subscription transaction source is connected. Admin-granted Premium access is not counted as paid revenue.</span></div>\n        </section> : tab === "Overview" ? <>
          <section className="welcome"><div><div className="eyebrow">PLATFORM OVERVIEW</div><h1>Welcome back, Owner.</h1><p>{moduleCopy.Overview}</p></div><div className="welcome-orb">L</div></section>
          <div className="section-heading"><div><h3>Platform metrics</h3><p>Counts are returned by the protected Firebase admin service.</p></div><span className="live-label"><span className="status-dot" /> {metrics ? "CONNECTED" : "AWAITING REFRESH"}</span></div>
          <section className="metric-grid">{cards.map(([label, value, desc]) => <article className="metric-card" key={label}><div className="metric-top"><span>{label}</span><span className="metric-symbol">↗</span></div><strong>{value === undefined ? "—" : value.toLocaleString()}</strong><small>{desc}</small></article>)}</section>
          <section className="lower-grid">
            <article className="panel"><div className="panel-head"><h3>Control modules</h3><span>OWNER</span></div><div className="module-grid">{nav.slice(1).map((item, i) => <button key={item} onClick={() => setTab(item)}><span>{["♙", "✧", "⚑", "◎", "◈", "⚙", "◉", "≡"][i]}</span><b>{item}</b><small>Open workspace →</small></button>)}</div></article>
            <article className="panel health"><div className="panel-head"><h3>Security posture</h3><span className="good">SERVER ENFORCED</span></div><div className="health-line"><i /> Firebase Owner authentication</div><div className="health-line"><i /> Server-side role verification</div><div className="health-line"><i /> Privileged actions require Owner claims</div><div className="health-line"><i /> Audit records for admin operations</div><p>All privileged actions are checked by the Firebase backend. A signed-in account without an active Owner role cannot use the control API.</p></article>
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
            <div className="action-row"><button className="refresh danger" disabled={busy || !uid.trim() || !reason.trim()} onClick={() => runAction({ action: "user_ban", uid, reason })}>Ban user</button><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "user_unban", uid, reason })}>Unban user</button><button className="refresh" disabled={busy || !uid.trim() || !reason.trim()} onClick={() => runAction({ action: "user_restrict", uid, reason, messaging: true, calling: true, groups: true })}>Restrict messaging / calls / groups</button><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "user_restrict", uid, reason: "Restrictions cleared by Owner", messaging: false, calling: false, groups: false })}>Clear restrictions</button></div>
          </>}

          {tab === "Premium" && <><div className="action-row"><input value={uid} onChange={e => setUid(e.target.value)} placeholder="Target user UID" /><select value={duration} onChange={e => setDuration(e.target.value)}><option value="7">7 days</option><option value="30">30 days</option><option value="90">90 days</option><option value="365">365 days</option></select></div><div className="action-row"><button className="refresh" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "premium_grant", uid, days: Number(duration) })}>Grant Premium</button><button className="refresh danger" disabled={busy || !uid.trim()} onClick={() => runAction({ action: "premium_revoke_admin_grant", uid })}>Revoke admin grant</button></div></>}

          {tab === "Moderation" && <><button className="refresh" disabled={busy} onClick={() => loadList("reports_list")}>Load open reports</button><div className="action-row"><input value={query} onChange={e => setQuery(e.target.value)} placeholder="Report ID" /><input value={reason} onChange={e => setReason(e.target.value)} placeholder="Resolution note" /><button className="refresh" disabled={busy || !query.trim() || !reason.trim()} onClick={() => runAction({ action: "report_resolve", reportId: query, resolution: reason })}>Resolve report</button></div></>}

          {tab === "Support" && <>
            <div className="action-row"><button className="refresh" disabled={busy} onClick={() => loadList("support_tickets_list")}>Load support tickets</button></div>
            <div className="action-row"><input value={query} onChange={e => setQuery(e.target.value)} placeholder="Ticket ID" /><select value={duration} onChange={e => setDuration(e.target.value)}><option value="pending">Pending</option><option value="in_progress">In progress</option><option value="resolved">Resolved</option><option value="escalated">Escalated</option></select><button className="refresh primary-action" disabled={busy || !query.trim()} onClick={() => runAction({ action: "support_ticket_update", ticketId: query, status: duration })}>Update ticket</button></div>
          </>}
          {tab === "Official Status" && <><textarea value={body} onChange={e => setBody(e.target.value)} placeholder="Official status content" maxLength={2000} /><div className="action-row"><button className="refresh primary-action" disabled={busy || !body.trim()} onClick={() => runAction({ action: "official_status_publish", body })}>Publish official status</button><button className="refresh" disabled={busy} onClick={() => loadList("official_status_list")}>View published statuses</button></div><p className="hint">Published text appears in the app’s Status feed for 24 hours. Review the wording before publishing.</p></>}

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
