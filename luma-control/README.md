# Luma Control

Separate private web control centre for the existing Luma Chat Firebase project.

## Deploy
- Vercel framework: Next.js
- Root directory: `luma-control`
- Production branch should remain separate until Owner access and all connected operations are tested.

## Authentication
The browser calls the existing Firebase callable functions `adminOwnerSetup`, `adminOwnerLogin`, and `adminDashboard`. It exchanges the returned Firebase custom token through the Firebase Identity Toolkit REST API and keeps the resulting ID token in memory only. The backend `requireAdmin` gate is authoritative; browser UI is not a security boundary.

## Important
The Firebase web API key is public client configuration, not a secret. Never add service-account JSON, Firebase Admin credentials, setup authorization codes, or private keys to this directory. The initial Owner setup requires the existing server-side `LUMA_ADMIN_OWNER_SETUP_CODE` secret.

Only the Overview dashboard is connected in this first web build. Other modules are deliberately marked as integration work until their backend operations are verified.
