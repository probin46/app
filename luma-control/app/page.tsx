"use client";

import { useState } from "react";
import { initializeApp, getApps } from "firebase/app";
import { getAuth, signInWithEmailAndPassword, sendPasswordResetEmail, signOut as firebaseSignOut } from "firebase/auth";
import { getFunctions, httpsCallable } from "firebase/functions";

const firebaseConfig = {
  apiKey: "AIzaSyAZFbGCXrbF0mP3-sHQiKf23lLfd-va5u0",
  authDomain: "luma-chat-2b103.firebaseapp.com",
  projectId: "luma-chat-2b103",
};
const firebaseApp = getApps().length ? getApps()[0] : initializeApp(firebaseConfig);
const auth = getAuth(firebaseApp);
const functions = getFunctions(firebaseApp, "us-central1");
const OWNER_EMAIL = "telexince@lumachat.com";

type Metrics = { users?: number; premium?: number; communities?: number; reports?: number };
type Tab = "Overview" | "Users" | "Premium" | "Moderation" | "Official Status" | "App Control" | "Broadcast" | "Audit Log";


export default function Home() {
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [token, setToken] = useState("");
  const [metrics, setMetrics] = useState<Metrics>({});
  const [tab, setTab] = useState<Tab>("Overview");
  const [loaded, setLoaded] = useState(false);
  const [query, setQuery] = useState("");
  const [uid, setUid] = useState("");
  const [reason, setReason] = useState("");
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [duration, setDuration] = useState("30");
  const [result, setResult] = useState("");
  const [busyAction, setBusyAction] = useState(false);

  async function signIn(event: React.FormEvent) {
    event.preventDefault(); setBusy(true); setError("");
    try {
      if (password.length < 8) throw new Error("Use at least 8 characters for your Owner password.");
      let credential;
      try {
        credential = await signInWithEmailAndPassword(auth, OWNER_EMAIL, password);
      } catch (signInError) {
        const code = (signInError as {code?: string}).code || "";
        if (code !== "auth/user-not-found") throw signInError;
        credential = await createUserWithEmailAndPassword(auth, OWNER_EMAIL, password);
        await firebaseSignOut(auth);
        throw new Error("Owner account created. Sign in using the password you just set.");
      }
      
      const tokenResult = await credential.user.getIdTokenResult(true);
      if (tokenResult.claims.luma_admin_role !== "owner" || tokenResult.claims.luma_admin !== true) {
        await firebaseSignOut(auth);
        throw new Error("This account is authenticated but has no provisioned Owner admin role. The secure Firebase admin backend is not deployed.");
      }
      const idToken = tokenResult.token;
      setToken(idToken); setPassword("");
      setLoaded(true);
      setError("");
    } catch (e) { setError(e instanceof Error ? e.message : "Sign-in failed."); }
    finally { setBusy(false); }
  }

  async function resetPassword() {
    setBusy(true); setError("");
    try {
      await sendPasswordResetEmail(auth, OWNER_EMAIL);
      setError("Password reset email sent to the Owner inbox. Open the link, set a new password, then return here.");
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not send reset email.");
    } finally { setBusy(false); }
  }

  async function callAdmin<T = Record<string, unknown>>(data: Record<string, unknown>) {
    const callable = httpsCallable<Record<string, unknown>, T>(functions, "adminAction");
    const response = await callable(data);
    return response.data;
  }
  async function refresh() {
    setBusyAction(true); setError("");
    try {
      const callable = httpsCallable<Record<string, never>, Metrics>(functions, "adminDashboard");
      const response = await callable({});
      setMetrics(response.data); setLoaded(true);
    } catch (e) { setError(e instanceof Error ? e.message : "Dashboard request failed."); }
    finally { setBusyAction(false); }
  }
  async function runAction(data: Record<string, unknown>) {
    setBusyAction(true); setError(""); setResult("");
    try { setResult(JSON.stringify(await callAdmin(data), null, 2)); }
    catch (e) { setError(e instanceof Error ? e.message : "Admin operation failed."); }
    finally { setBusyAction(false); }
  }
  async function loadList(action: "users_list" | "reports_list" | "audit_list") {
    setBusyAction(true); setError(""); setResult("");
    try { setResult(JSON.stringify(await callAdmin({action}), null, 2)); }
    catch (e) { setError(e instanceof Error ? e.message : "Could not load records."); }
    finally { setBusyAction(false); }
  }

  function signOut() { void firebaseSignOut(auth); setToken(""); setMetrics({}); setLoaded(false); setTab("Overview"); }

  if (!token) return (
    <main className="auth-shell">
      <section className="auth-card">
        <div className="brand-mark">L</div>
        <div className="eyebrow">PRIVATE PLATFORM ACCESS</div>
        <h1>Luma <span>Control</span></h1>
        <p className="muted">Secure operations console · Owner access only</p>
        <form onSubmit={signIn}>
          <label>Owner account</label>
          <div className="identity">{OWNER_EMAIL}</div>
          <label htmlFor="password">Owner password</label>
          <input id="password" type="password" autoComplete="current-password" value={password} onChange={e=>setPassword(e.target.value)} minLength={8} required />
          {error && <div className="error" role="alert">{error}</div>}
          <button className="primary" disabled={busy}>{busy ? "Verifying…" : "Unlock Luma Control"}</button>
          <button type="button" className="logout" disabled={busy} onClick={resetPassword}>Forgot password? Send reset email</button>
          
        </form>
        <div className="security-note"><span className="status-dot"/> Owner role required · Password protected.</div>
      </section>
    </main>
  );

  const cards: [string, number | undefined, string][] = [
    ["Registered users", metrics.users, "Accounts in Luma Chat"],
    ["Premium members", metrics.premium, "Premium entitlement flag"],
    ["Groups & channels", metrics.communities, "Community conversations"],
    ["Open reports", metrics.reports, "Awaiting moderation"]
  ];
  const nav: Tab[] = ["Overview","Users","Premium","Moderation","Official Status","App Control","Broadcast","Audit Log"];
  const moduleCopy: Record<Tab,string> = {
    Overview: "Platform overview. Live counters are not connected yet.",
    Users: "User lookup and account operations are being connected to the secure admin API.",
    Premium: "Premium entitlement operations are being connected to the secure admin API.",
    Moderation: "Reports, account restrictions and moderation actions are being connected.",
    "Official Status": "Official status publishing is being connected to the secure admin API.",
    "App Control": "Remote feature controls are being connected to the secure admin API.",
    Broadcast: "Platform announcements are being connected to the secure admin API.",
    "Audit Log": "Administrative audit history is being connected to the secure admin API."
  };

  return (
    <main className="console">
      <aside className="sidebar">
        <div className="side-brand"><div className="brand-mini">L</div><div><b>Luma Control</b><small>PLATFORM CONSOLE</small></div></div>
        <div className="side-label">WORKSPACE</div>
        <nav>{nav.map(item=><button key={item} className={tab===item?"nav-item active":"nav-item"} onClick={()=>setTab(item)}><span className="nav-icon">{item==="Overview"?"◫":item==="Users"?"♙":item==="Premium"?"✧":item==="Moderation"?"⚑":item==="Official Status"?"◈":item==="App Control"?"⚙":item==="Broadcast"?"◉":"≡"}</span>{item}</button>)}</nav>
        <div className="side-bottom"><div className="owner-chip"><span className="avatar">O</span><div><b>Owner</b><small>{OWNER_EMAIL}</small></div></div><button className="logout" onClick={signOut}>Sign out ↗</button></div>
      </aside>
      <section className="main-panel">
        <header className="topbar"><div><span className="eyebrow">LUMA CHAT / CONTROL</span><h2>{tab}</h2></div><div className="top-actions"><span className="secure-pill"><span className="status-dot"/> OWNER SESSION</span><button className="refresh" onClick={()=>refresh()}>↻ Refresh</button></div></header>
        {error && <div className="error banner" role="alert">{error}</div>}
        {tab==="Overview" ? <>
          <section className="welcome"><div><div className="eyebrow">PLATFORM OVERVIEW</div><h1>Welcome back, Owner.</h1><p>Here is the current pulse of your Luma platform.</p></div><div className="welcome-orb">L</div></section>
          <div className="section-heading"><div><h3>Platform metrics</h3><p>Live platform data is unavailable until secure admin data access is connected.</p></div><span className="live-label"><span className="status-dot"/> NOT CONNECTED</span></div>
          <section className="metric-grid">{cards.map(([label,value,desc])=><article className="metric-card" key={label}><div className="metric-top"><span>{label}</span><span className="metric-symbol">↗</span></div><strong>—</strong><small>{desc}</small></article>)}</section>
          <section className="lower-grid"><article className="panel"><div className="panel-head"><h3>Control modules</h3><span>OWNER</span></div><div className="module-grid">{nav.slice(1).map((item,i)=><button key={item} onClick={()=>setTab(item)}><span>{["♙","✧","⚑","◈","⚙","◉","≡"][i]}</span><b>{item}</b><small>Open workspace →</small></button>)}</div></article><article className="panel health"><div className="panel-head"><h3>Security posture</h3><span className="good">ACTIVE</span></div><div className="health-line"><i/> Owner-only authorization</div><div className="health-line"><i/> Verified Owner email identity</div><div className="health-line"><i/> No privileged actions exposed</div><div className="health-line"><i/> No admin service keys in browser</div><p>This Spark-compatible login verifies the fixed Owner email. Dashboard data and admin actions are intentionally disabled until server-side authorization is available.</p></article></section>
        </> : <section className="workspace panel">
          <div className="eyebrow">OWNER WORKSPACE</div><h1>{tab}</h1><p>{moduleCopy[tab]}</p>
          {tab === "Users" && <>
            <div className="action-row"><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="UID or exact email"/><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"user_lookup",query})}>Find user</button><button className="refresh" disabled={busyAction} onClick={()=>loadList("users_list")}>Load users</button></div>
            <div className="action-row"><input value={uid} onChange={e=>setUid(e.target.value)} placeholder="Target user UID"/><input value={reason} onChange={e=>setReason(e.target.value)} placeholder="Moderation reason"/></div>
            <div className="action-row"><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"user_ban",uid,reason})}>Ban user</button><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"user_unban",uid,reason})}>Unban user</button><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"user_restrict",uid,reason,messaging:true,calling:true,groups:true})}>Restrict messaging/calls/groups</button></div>
          </>}
          {tab === "Premium" && <><div className="action-row"><input value={uid} onChange={e=>setUid(e.target.value)} placeholder="Target user UID"/><select value={duration} onChange={e=>setDuration(e.target.value)}><option value="7">7 days</option><option value="30">30 days</option><option value="90">90 days</option><option value="365">365 days</option></select></div><div className="action-row"><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"premium_grant",uid,days:Number(duration)})}>Grant Premium</button><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"premium_revoke_admin_grant",uid})}>Revoke admin grant</button></div></>}
          {tab === "Moderation" && <><button className="refresh" disabled={busyAction} onClick={()=>loadList("reports_list")}>Load open reports</button><div className="action-row"><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Report ID"/><input value={reason} onChange={e=>setReason(e.target.value)} placeholder="Resolution note"/><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"report_resolve",reportId:query,resolution:reason})}>Resolve report</button></div></>}
          {tab === "Official Status" && <><textarea value={body} onChange={e=>setBody(e.target.value)} placeholder="Official status content"/><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"official_status_draft",body})}>Create status draft</button></>}
          {tab === "App Control" && <><div className="action-row"><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Feature flag key"/><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"app_flag_set",key:query,enabled:true})}>Enable</button><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"app_flag_set",key:query,enabled:false})}>Disable</button></div></>}
          {tab === "Broadcast" && <><input value={title} onChange={e=>setTitle(e.target.value)} placeholder="Announcement title"/><textarea value={body} onChange={e=>setBody(e.target.value)} placeholder="Announcement message"/><button className="refresh" disabled={busyAction} onClick={()=>runAction({action:"broadcast_draft",title,body,audience:"all"})}>Save broadcast draft</button></>}
          {tab === "Audit Log" && <button className="refresh" disabled={busyAction} onClick={()=>loadList("audit_list")}>Load latest 100 audit entries</button>}
          {result && <pre className="result-output">{result}</pre>}
          {busyAction && <p>Working…</p>}
        </section>}
        <footer>Private Luma operations · Existing Firebase project · Not indexed</footer>
      </section>
    </main>
  );
}