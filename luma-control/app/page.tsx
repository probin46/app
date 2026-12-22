"use client";

import { useState } from "react";

const API_KEY = "AIzaSyAZFbGCXrbF0mP3-sHQiKf23lLfd-va5u0";
const PROJECT = "luma-chat-2b103";
const OWNER_EMAIL = "telexince@lumachat.com";
const FUNCTION_BASE = "https://us-central1-luma-chat-2b103.cloudfunctions.net";

type Metrics = { users?: number; premium?: number; communities?: number; reports?: number };
type Tab = "Overview" | "Users" | "Premium" | "Moderation" | "Official Status" | "App Control" | "Broadcast" | "Audit Log";

async function callable(name: string, data: Record<string, string>, token?: string) {
  const response = await fetch(`${FUNCTION_BASE}/${name}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify({ data }),
    cache: "no-store"
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok || payload.error) throw new Error(payload.error?.message || `Request failed (${response.status})`);
  return payload.result ?? payload.data ?? payload;
}

async function exchangeCustomToken(customToken: string) {
  const response = await fetch(`https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=${API_KEY}`, {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ token: customToken, returnSecureToken: true }), cache: "no-store"
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(payload.error?.message || "Firebase sign-in failed.");
  return String(payload.idToken);
}

export default function Home() {
  const [password, setPassword] = useState("");
  const [setupCode, setSetupCode] = useState("");
  const [firstSetup, setFirstSetup] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [token, setToken] = useState("");
  const [metrics, setMetrics] = useState<Metrics>({});
  const [tab, setTab] = useState<Tab>("Overview");
  const [loaded, setLoaded] = useState(false);

  async function signIn(event: React.FormEvent) {
    event.preventDefault(); setBusy(true); setError("");
    try {
      if (password.length < 12) throw new Error("Password must contain at least 12 characters.");
      const result = await callable(firstSetup ? "adminOwnerSetup" : "adminOwnerLogin", {
        email: OWNER_EMAIL, password, ...(firstSetup ? { setupCode } : {})
      });
      if (!result.customToken) throw new Error("Firebase did not return an Owner sign-in token.");
      const idToken = await exchangeCustomToken(result.customToken);
      setToken(idToken); setPassword(""); setSetupCode("");
      await refresh(idToken);
    } catch (e) { setError(e instanceof Error ? e.message : "Sign-in failed."); }
    finally { setBusy(false); }
  }

  async function refresh(activeToken = token) {
    setLoaded(false); setError("");
    try {
      const result = await callable("adminDashboard", {}, activeToken);
      setMetrics(result as Metrics);
    } catch (e) { setError(e instanceof Error ? e.message : "Dashboard request failed."); }
    finally { setLoaded(true); }
  }

  function signOut() { setToken(""); setMetrics({}); setLoaded(false); setTab("Overview"); }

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
          {firstSetup && <><label htmlFor="setup">One-time setup authorization</label><input id="setup" type="password" autoComplete="off" value={setupCode} onChange={e=>setSetupCode(e.target.value)} required /></>}
          <label htmlFor="password">Owner password</label>
          <input id="password" type="password" autoComplete="current-password" value={password} onChange={e=>setPassword(e.target.value)} minLength={12} required />
          {error && <div className="error" role="alert">{error}</div>}
          <button className="primary" disabled={busy}>{busy ? "Verifying…" : firstSetup ? "Create Owner access" : "Sign in securely"}</button>
        </form>
        <button className="text-button" onClick={()=>{setFirstSetup(v=>!v);setError("");}}>{firstSetup ? "Already configured? Sign in" : "First-time Owner setup"}</button>
        <div className="security-note"><span className="status-dot"/> Session is memory-only. Sign out to clear access.</div>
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
    Overview: "Live platform overview and service counters.",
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
          <div className="section-heading"><div><h3>Platform metrics</h3><p>Live counts from your existing Firebase project.</p></div><span className="live-label"><span className="status-dot"/> {loaded?"SYNCED":"SYNCING"}</span></div>
          <section className="metric-grid">{cards.map(([label,value,desc])=><article className="metric-card" key={label}><div className="metric-top"><span>{label}</span><span className="metric-symbol">↗</span></div><strong>{loaded ? (value ?? "—").toLocaleString() : "…"}</strong><small>{desc}</small></article>)}</section>
          <section className="lower-grid"><article className="panel"><div className="panel-head"><h3>Control modules</h3><span>OWNER</span></div><div className="module-grid">{nav.slice(1).map((item,i)=><button key={item} onClick={()=>setTab(item)}><span>{["♙","✧","⚑","◈","⚙","◉","≡"][i]}</span><b>{item}</b><small>Open workspace →</small></button>)}</div></article><article className="panel health"><div className="panel-head"><h3>Security posture</h3><span className="good">ACTIVE</span></div><div className="health-line"><i/> Owner-only authorization</div><div className="health-line"><i/> Server-verified role claims</div><div className="health-line"><i/> Firebase Functions access gate</div><div className="health-line"><i/> No admin service keys in browser</div><p>Access to protected operations is checked by the existing Firebase backend.</p></article></section>
        </> : <section className="workspace panel"><div className="eyebrow">OWNER WORKSPACE</div><h1>{tab}</h1><p>{moduleCopy[tab]}</p><div className="coming"><span>◷</span><b>Module integration in progress</b><small>This section is not presented as operational until its backend actions are connected and tested.</small></div></section>}
        <footer>Private Luma operations · Existing Firebase project · Not indexed</footer>
      </section>
    </main>
  );
}