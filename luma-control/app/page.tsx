"use client";

import { useState } from "react";
import { initializeApp, getApps } from "firebase/app";
import { getAuth, signInWithEmailAndPassword, createUserWithEmailAndPassword, sendEmailVerification, sendPasswordResetEmail, signOut as firebaseSignOut } from "firebase/auth";

const firebaseConfig = {
  apiKey: "AIzaSyAZFbGCXrbF0mP3-sHQiKf23lLfd-va5u0",
  authDomain: "luma-chat-2b103.firebaseapp.com",
  projectId: "luma-chat-2b103",
};
const firebaseApp = getApps().length ? getApps()[0] : initializeApp(firebaseConfig);
const auth = getAuth(firebaseApp);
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
        await sendEmailVerification(credential.user);
        await firebaseSignOut(auth);
        throw new Error("A verification email has been sent to the Owner inbox. Verify it, then return and sign in again.");
      }
      if (!credential.user.emailVerified) {
        await sendEmailVerification(credential.user);
        await firebaseSignOut(auth);
        throw new Error("Verify the link sent to the Owner email before signing in.");
      }
      const idToken = await credential.user.getIdToken(true);
      setToken(idToken); setPassword("");
      setLoaded(true);
      setError("Owner identity verified. Admin data/actions still need a secure backend; no privileged controls are enabled yet.");
    } catch (e) { setError(e instanceof Error ? e.message : "Sign-in failed."); }
    finally { setBusy(false); }
  }

  async function createOwnerAccount() {
    setBusy(true); setError("");
    try {
      if (password.length < 8) throw new Error("Use at least 8 characters for your Owner password.");
      const credential = await createUserWithEmailAndPassword(auth, OWNER_EMAIL, password);
      await sendEmailVerification(credential.user);
      await firebaseSignOut(auth);
      setPassword("");
      setError("Owner account created. Check the Owner inbox and verify the email before signing in.");
    } catch (e) {
      const code = (e as {code?: string}).code || "";
      if (code === "auth/email-already-in-use") {
        setError("An account already exists for the Owner email. Use Forgot password to set a new password.");
      } else {
        setError(e instanceof Error ? e.message : "Could not create the Owner account.");
      }
    } finally { setBusy(false); }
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

  async function refresh() {
    setError("Dashboard data and privileged actions are not connected on the Spark-compatible build.");
    setLoaded(true);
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
          <button type="button" className="logout" disabled={busy} onClick={createOwnerAccount}>Create Owner account</button>
        </form>
        <div className="security-note"><span className="status-dot"/> 8+ character password · Email verification required.</div>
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
          <div className="section-heading"><div><h3>Platform metrics</h3><p>Owner identity verified. Administrative data remains locked until a secure backend is available.</p></div><span className="live-label"><span className="status-dot"/> {loaded?"SYNCED":"SYNCING"}</span></div>
          <section className="metric-grid">{cards.map(([label,value,desc])=><article className="metric-card" key={label}><div className="metric-top"><span>{label}</span><span className="metric-symbol">↗</span></div><strong>{loaded ? (value ?? "—").toLocaleString() : "…"}</strong><small>{desc}</small></article>)}</section>
          <section className="lower-grid"><article className="panel"><div className="panel-head"><h3>Control modules</h3><span>OWNER</span></div><div className="module-grid">{nav.slice(1).map((item,i)=><button key={item} onClick={()=>setTab(item)}><span>{["♙","✧","⚑","◈","⚙","◉","≡"][i]}</span><b>{item}</b><small>Open workspace →</small></button>)}</div></article><article className="panel health"><div className="panel-head"><h3>Security posture</h3><span className="good">ACTIVE</span></div><div className="health-line"><i/> Owner-only authorization</div><div className="health-line"><i/> Verified Owner email identity</div><div className="health-line"><i/> No privileged actions exposed</div><div className="health-line"><i/> No admin service keys in browser</div><p>This Spark-compatible login verifies the fixed Owner email. Dashboard data and admin actions are intentionally disabled until server-side authorization is available.</p></article></section>
        </> : <section className="workspace panel"><div className="eyebrow">OWNER WORKSPACE</div><h1>{tab}</h1><p>{moduleCopy[tab]}</p><div className="coming"><span>◷</span><b>Module integration in progress</b><small>This section is not presented as operational until its backend actions are connected and tested.</small></div></section>}
        <footer>Private Luma operations · Existing Firebase project · Not indexed</footer>
      </section>
    </main>
  );
}