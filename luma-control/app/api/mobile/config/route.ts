import { NextRequest, NextResponse } from "next/server";
import { cert, getApps, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore } from "firebase-admin/firestore";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

// This endpoint is the authenticated live-control bridge for Android and Web.

const PROJECT_ID = "luma-chat-2b103";

function services() {
  if (!getApps().length) {
    const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
    if (!raw) throw new Error("Firebase Admin credentials are not configured.");
    const credentials = JSON.parse(raw);
    if (credentials.project_id !== PROJECT_ID) throw new Error("Firebase project mismatch.");
    initializeApp({ credential: cert(credentials), projectId: PROJECT_ID });
  }
  return { auth: getAuth(), db: getFirestore() };
}

function serialise(value: unknown): unknown {
  if (value && typeof value === "object") {
    const candidate = value as { toDate?: () => Date };
    if (typeof candidate.toDate === "function") return candidate.toDate().toISOString();
    if (Array.isArray(value)) return value.map(serialise);
    return Object.fromEntries(Object.entries(value as Record<string, unknown>)
      .map(([key, child]) => [key, serialise(child)]));
  }
  return value;
}

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
  "Access-Control-Allow-Headers": "Authorization, Content-Type",
  "Access-Control-Max-Age": "86400",
  "Cache-Control": "no-store, max-age=0",
};

export async function OPTIONS() {
  return new NextResponse(null, { status: 204, headers: CORS_HEADERS });
}

export async function GET(request: NextRequest) {
  try {
    const header = request.headers.get("authorization") || "";
    const token = header.startsWith("Bearer ") ? header.slice(7) : "";
    if (!token) return NextResponse.json({ error: "Authentication required." }, { status: 401 });
    const { auth, db } = services();
    // Do not reject revoked tokens here: banned users still need to receive
    // their account_status control so the app can render the ban gate.
    const decoded = await auth.verifyIdToken(token);
    const [flagsSnap, userSnap, broadcastsSnap, statusesSnap, emergenciesSnap, officialAccountSnap] = await Promise.all([
      db.collection("app_remote_config").get(),
      db.collection("users").doc(decoded.uid).get(),
      db.collection("admin_broadcasts").where("status", "==", "published").get(),
      db.collection("official_statuses").where("status", "==", "published").get(),
      db.collection("app_remote_config").doc("official_status_account_uid").get(),
      db.collection("admin_emergency_notices").where("status", "==", "published").get(),
    ]);
    const now = Date.now();
    const active = (doc: FirebaseFirestore.QueryDocumentSnapshot) => {
      const expiry = doc.data().expires_at;
      return !expiry || typeof expiry.toMillis !== "function" || expiry.toMillis() > now;
    };
    const sortNewest = (items: Record<string, unknown>[]) => items.sort((a,b) =>
      String(b.published_at ?? b.created_at ?? "").localeCompare(String(a.published_at ?? a.created_at ?? "")));
    const convert = (docs: FirebaseFirestore.QueryDocumentSnapshot[]) =>
      docs.filter(active).map(doc => ({ id: doc.id, ...(serialise(doc.data()) as Record<string, unknown>) }));
    const broadcasts = sortNewest(convert(broadcastsSnap.docs))
      .filter(item => item.audience == null || item.audience === "all");
    const emergencyNotice = sortNewest(convert(emergenciesSnap.docs))[0] ?? null;
    const latestBroadcast = emergencyNotice
      ? { title: "Luma Emergency Notice", ...emergencyNotice, priority: "emergency" }
      : broadcasts[0] ?? null;
    return NextResponse.json({
      ok: true,
      uid: decoded.uid,
      server_time: new Date(now).toISOString(),
      flags: Object.fromEntries(flagsSnap.docs.map(doc => [doc.id, doc.data().enabled === true])),
      user: userSnap.exists ? serialise(userSnap.data() ?? {}) : {},
      latest_broadcast: latestBroadcast,
      official_statuses: sortNewest(convert(statusesSnap.docs)),
      official_status_account_uid: officialAccountSnap.exists ? officialAccountSnap.data()?.value ?? null : null,
      emergency_notice: emergencyNotice,
    }, { headers: CORS_HEADERS });
  } catch (error) {
    console.error("Luma mobile config API failed:", error);
    return NextResponse.json({ error: "Unable to load Luma app controls." }, { status: 500, headers: CORS_HEADERS });
  }
}
