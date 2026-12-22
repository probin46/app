# Luma Admin Android app

This is a separate Flutter app in the Luma Chat repository. It installs alongside the main app using package ID `com.lumachat.admin`.

## Firebase
- Uses the existing Firebase project `luma-chat-2b103`.
- Initializes Firebase with the Android app options already present in the main app's `android/app/google-services.json`.
- Does not create a new Firebase project or embed a Firebase Admin service-account key.

## Access
- Sign in with an existing Firebase Authentication account.
- The initial Owner bootstrap is restricted to the verified email `telexince@lumachat.com`.
- The first Owner bootstrap is performed by the `adminBootstrapOwner` callable function. Admin roles are Firebase custom claims set by trusted backend code.
- Owner can assign Admin, Moderator, Support, and Analyst roles to existing Firebase Auth users by UID, and suspend/remove admin access.
- Do not put passwords, service-account JSON, or privileged keys in this app or repository.

## Backend deployment
The callable functions are in `functions/index.js`. The GitHub Actions workflow deploys them to the existing Firebase project when the repository Actions secret `FIREBASE_TOKEN` is configured. Without that secret, the workflow deliberately skips deployment.

## Build
GitHub Actions workflow: `.github/workflows/luma-admin-apk.yml`.

The release APK is uploaded as the workflow artifact `luma-admin-android-apk` after a successful build.
