# Firebase Spark Setup Guide (Zero-Cost — Google Sign-In Only)

RouteWise uses **Firebase Authentication on the free Spark plan** (no billing card required, **Google Sign-In only — NO Phone OTP**). Guest Mode works out of the box without any Firebase configuration.

---

## 1. Create a Free Firebase Spark Project
1. Go to [Firebase Console](https://console.firebase.google.com/) and create a project (keep the **Spark / No-cost** plan; do not attach a billing card).
2. Open **Build → Authentication → Sign-in method**.
3. Enable **Google** only (leave Phone OTP disabled).

## 2. Register the Android App
1. In Firebase Console → **Project Settings → Your apps → Add Android app**:
   - **Android package name:** `com.routewise.routewise`
   - **Debug SHA-1 fingerprint** (run locally from `mobile/android/`):
     ```powershell
     .\gradlew.bat signingReport
     ```
     Copy the `SHA1` under `Variant: debug` (and add your release SHA-1 before any release build).
2. Download `google-services.json` and place it at:
   ```text
   mobile/android/app/google-services.json
   ```
   > **Security:** `google-services.json` is listed in `.gitignore` and must **never** be committed to Git.
3. Rebuild the Android app (`flutter build apk --debug`). `mobile/android/app/build.gradle.kts` detects `google-services.json` automatically and applies the `com.google.gms.google-services` plugin.

## 3. Configure the FastAPI Backend
1. In `backend/.env` (never committed), set your Firebase Project ID:
   ```dotenv
   FIREBASE_PROJECT_ID=your-firebase-project-id
   ```
2. Restart the FastAPI backend. The backend automatically verifies incoming `Authorization: Bearer <id_token>` headers using **RS256 cryptographic signature verification** (`PyJWT` + `cryptography`) against Google's official public X.509 certificates (`https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com`), with automatic signing-key rotation.

