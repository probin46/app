import { NextRequest, NextResponse } from "next/server";
import { randomBytes, createHash } from "node:crypto";
import { cert, getApps, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, getFirestore, Timestamp } from "firebase-admin/firestore";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const PROJECT_ID = "luma-chat-2b103";
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Authorization, Content-Type",
  "Cache-Control": "no-store, max-age=0",
};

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

function hash(value: string) {
  return createHash("sha256").update(value).digest("hex");
}

function response(body: unknown, status = 200) {
  return NextResponse.json(body, { status, headers: CORS });
}

async function signedIn(request: NextRequest) {
  const header = request.headers.get("authorization") || "";
  const token = header.startsWith("Bearer ") ? header.slice(7) : "";
  if (!token) throw Object.assign(new Error("Sign in to Luma Chat first."), { status: 401 });
  const { auth } = services();
  return auth.verifyIdToken(token, true);
}

export async function OPTIONS() {
  return new NextResponse(null, { status: 204, headers: CORS });
}

export async function POST(request: NextRequest) {
  try {
    const body = await request.json() as Record<string, unknown>;
    const action = String(body.action || "");
    const { auth, db } = services();

    if (action === "create") {
      const id = randomBytes(18).toString("base64url");
      const secret = randomBytes(32).toString("base64url");
      const expiresAt = Date.now() + 2 * 60 * 1000;
      await db.collection("device_link_sessions").doc(id).create({
        secret_hash: hash(secret),
        status: "pending",
        created_at: FieldValue.serverTimestamp(),
        expires_at: Timestamp.fromMillis(expiresAt),
      });
      return response({ ok: true, session_id: id, secret, expires_at: new Date(expiresAt).toISOString() });
    }

    if (action === "approve") {
      const user = await signedIn(request);
      const id = String(body.session_id || "");
      const secret = String(body.secret || "");
      if (!id || !secret) return response({ error: "Invalid link request." }, 400);
      const ref = db.collection("device_link_sessions").doc(id);
      const snap = await ref.get();
      if (!snap.exists) return response({ error: "This QR code has expired. Refresh the website and try again." }, 404);
      const data = snap.data()!;
      if (data.secret_hash !== hash(secret) || data.status !== "pending") return response({ error: "This link request is no longer available." }, 409);
      if (!(data.expires_at?.toMillis?.() > Date.now())) {
        await ref.set({ status: "expired" }, { merge: true });
        return response({ error: "This QR code has expired. Refresh the website and try again." }, 410);
      }
      await ref.update({
        status: "approved",
        uid: user.uid,
        approved_at: FieldValue.serverTimestamp(),
        device_name: String(body.device_name || "Luma Chat device").slice(0, 100),
        platform: String(body.platform || "mobile").slice(0, 40),
      });
      return response({ ok: true, status: "approved" });
    }

    if (action === "register") {
      const user = await signedIn(request);
      const deviceId = String(body.device_id || "").slice(0, 100);
      if (!/^[A-Za-z0-9_-]{8,100}$/.test(deviceId)) return response({ error: "Invalid device ID." }, 400);
      const deviceRef = db.collection("users").doc(user.uid).collection("devices").doc(deviceId);
      await deviceRef.set({
        device_id: deviceId,
        device_name: String(body.device_name || "Luma Chat device").slice(0, 100),
        platform: String(body.platform || "mobile").slice(0, 40),
        user_agent: String(body.user_agent || "").slice(0, 300),
        linked_at: FieldValue.serverTimestamp(),
        last_seen: FieldValue.serverTimestamp(),
        revoked: false,
      }, { merge: true });
      return response({ ok: true, device_id: deviceId });
    }

    if (action === "revoke") {
      const user = await signedIn(request);
      const deviceId = String(body.device_id || "");
      if (!deviceId) return response({ error: "Device ID is required." }, 400);
      const ref = db.collection("users").doc(user.uid).collection("devices").doc(deviceId);
      const snap = await ref.get();
      if (!snap.exists) return response({ error: "Device not found." }, 404);
      await ref.set({ revoked: true, revoked_at: FieldValue.serverTimestamp() }, { merge: true });
      return response({ ok: true });
    }

    return response({ error: "Unsupported action." }, 400);
  } catch (error) {
    const status = Number((error as { status?: number }).status || 500);
    console.error("Luma device API POST failed:", error);
    return response({ error: status === 500 ? "Unable to complete the device request." : (error as Error).message }, status);
  }
}

export async function GET(request: NextRequest) {
  try {
    const action = request.nextUrl.searchParams.get("action") || "poll";
    const { auth, db } = services();

    if (action === "poll") {
      const id = request.nextUrl.searchParams.get("id") || "";
      const secret = request.nextUrl.searchParams.get("secret") || "";
      if (!id || !secret) return response({ error: "Invalid link request." }, 400);
      const ref = db.collection("device_link_sessions").doc(id);
      const snap = await ref.get();
      if (!snap.exists) return response({ status: "expired" }, 404);
      const data = snap.data()!;
      if (data.secret_hash !== hash(secret)) return response({ error: "Invalid link secret." }, 403);
      if (!(data.expires_at?.toMillis?.() > Date.now())) {
        if (data.status === "pending") await ref.set({ status: "expired" }, { merge: true });
        return response({ status: "expired" }, 410);
      }
      if (data.status !== "approved" || !data.uid) return response({ status: data.status || "pending" });
      const uid = String(data.uid);
      const deviceId = "web_" + id;
      const customToken = await auth.createCustomToken(uid, { luma_device_id: deviceId });
      const agent = request.headers.get("user-agent") || "Web browser";
      const deviceRef = db.collection("users").doc(uid).collection("devices").doc(deviceId);
      await deviceRef.set({
        device_id: deviceId,
        device_name: String(data.device_name || "Web browser"),
        platform: "web",
        user_agent: agent.slice(0, 300),
        linked_at: FieldValue.serverTimestamp(),
        last_seen: FieldValue.serverTimestamp(),
        revoked: false,
        link_session_id: id,
      }, { merge: true });
      return response({ status: "approved", custom_token: customToken, device_id: deviceId });
    }

    if (action === "list") {
      const user = await signedIn(request);
      const snap = await db.collection("users").doc(user.uid).collection("devices").limit(100).get();
      const devices = snap.docs.map(doc => {
        const data = doc.data();
        const date = (value: { toDate?: () => Date } | undefined) =>
          typeof value?.toDate === "function" ? value.toDate().toISOString() : null;
        return {
          device_id: doc.id,
          device_name: data.device_name || "Unknown device",
          platform: data.platform || "unknown",
          user_agent: data.user_agent || "",
          linked_at: date(data.linked_at),
          last_seen: date(data.last_seen),
          revoked: data.revoked === true,
          location: data.location || null,
        };
      });
      return response({ ok: true, devices });
    }

    return response({ error: "Unsupported action." }, 400);
  } catch (error) {
    const status = Number((error as { status?: number }).status || 500);
    console.error("Luma device API GET failed:", error);
    return response({ error: status === 500 ? "Unable to load device information." : (error as Error).message }, status);
  }
}
