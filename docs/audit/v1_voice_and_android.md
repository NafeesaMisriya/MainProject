# RouteWise v1 Audit — Voice Assistant & Android Integration

**Task:** Phase 0 — Task 0.1 (Read-Only v1 Audit)  
**Sources Verified:**
- [MainActivity.kt](file:///C:/Users/Admin/Desktop/MainPro/MainProject/mobile/android/app/src/main/kotlin/com/routewise/routewise/MainActivity.kt)
- [AndroidManifest.xml](file:///C:/Users/Admin/Desktop/MainPro/MainProject/mobile/android/app/src/main/AndroidManifest.xml)
- [build.gradle.kts](file:///C:/Users/Admin/Desktop/MainPro/MainProject/mobile/android/app/build.gradle.kts)
- [voice_services.dart](file:///C:/Users/Admin/Desktop/MainPro/MainProject/mobile/lib/core/voice/voice_services.dart)
- [voice_intent_parser.dart](file:///C:/Users/Admin/Desktop/MainPro/MainProject/mobile/lib/features/voice/domain/voice_intent_parser.dart)
- [voice_provider.dart](file:///C:/Users/Admin/Desktop/MainPro/MainProject/mobile/lib/features/voice/providers/voice_provider.dart)
- [voice_agent_service.py](file:///C:/Users/Admin/Desktop/MainPro/MainProject/backend/app/services/voice_agent_service.py)

---

## 1. Native Android Bridges (`MainActivity.kt` & Gradle)

- **Android Config (`build.gradle.kts`):** `applicationId = "com.routewise.routewise"`, `minSdk = 24`, `compileSdk = 37`, `buildToolsVersion = "36.0.0"`, `ndkVersion = "30.0.16248370"`, Java/Kotlin target `17`. Release signing reads untracked `mobile/android/key.properties`; Firebase Google Sign-In uses `firebase-bom:33.10.0` + `androidx.credentials:1.5.0` + `googleid:1.1.1` (auto-applies `com.google.gms.google-services` only if `google-services.json` exists).
- **Permissions (`AndroidManifest.xml`):** `INTERNET`, `ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION`, `RECORD_AUDIO`, plus `<queries>` for `RecognitionService`, `TTS_SERVICE`, and `ACTION_PROCESS_TEXT`. **Missing for v2 Phase 12:** no `ACTION_SEND` (`text/plain`) intent filter for Share-to-RouteWise.
- **Three Kotlin `MethodChannel` Bridges:**
  1. `routewise/voice`: Native Android `SpeechRecognizer` + `TextToSpeech` (sets `AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE` + `CONTENT_TYPE_SPEECH`, selects local high-quality non-network voice, rate `1.06f`, checks `tts.speak()` return code, idempotent `notifyUtteranceFinished` on `onDone`/`onError`/`onStop`, guards concurrent mic permission requests, stops STT/TTS in lifecycle callbacks, ignores `<= 0.0f` OPPO/ColorOS placeholder confidence).
  2. `routewise/auth`: Native `FirebaseAuthHelper` (`currentSession`, `signInWithGoogle`, `signOut`, `deleteAuthAccount`).
  3. `routewise/navigation_handoff`: Launches external Google Maps navigation intent for a single leg (`openGoogleMapsLeg`).

---

## 2. Flutter Voice Architecture & Verified Deviations From v2 Plan

| Area | Verified v1 Behaviour | v2 Plan Requirement & Gap |
|---|---|---|
| **Code Structure** | `voice_provider.dart` is a **1,751-line monolith** mixing STT/TTS lifecycle, auto-resume timers, Gemini HTTP calls, intent execution, proactive announcement gating, and conversation history. | Must decompose into focused modules: `SpeechService`, `TtsService` (priority queue), `IntentParser`, `ConversationContextManager`, `CommandDispatcher`, `ResponseGenerator`. |
| **Confirmation Before Journey Mutations (Rule R12)** | `addStopOrNavigate` (`L1195`), `skipStop` (`L1224`), `completeStop` (`L1238`), and `clearDestination` (`L1335`) execute **immediately without confirmation**. | **Critical violation:** v2 MUST require explicit spoken/tap confirmation (with expiring `PendingConfirmation`) before adding/removing stops, changing destination, stopping navigation, or deleting interests. |
| **Hands-Free Mode (Mode C)** | `VoiceState.continuousHandsFree = true` by default with an auto-restart loop on `SpeechRecognizer`. Caused OPPO/ColorOS mic/TTS collisions, timeout loops, and dropped proactive announcements. | v2 defaults to **Mode A (proactive TTS) + Mode B (push-to-talk) + Text input**; `FEATURE_HANDS_FREE_VOICE=false` by default. |
| **LLM Fallback & Rule R13** | Calls `POST /api/v1/voice/converse` (`gemini-2.5-flash`) whenever `parsed == unknown` **OR `wordCount >= 6`** (`L947`), and allows free-text `reply_only` strings from Gemini. | v2 disables optional LLM by default (`FEATURE_VOICE_LLM_FALLBACK=false`); if ever enabled, invokes ONLY on unmatched utterances and accepts ONLY validated typed intent + params (never free-text factual replies). |
| **Confidence Threshold Discrepancy** | Docstring (`L866`) says `< 0.5`; actual code (`L896`) checks `confidence < 0.35`. | Make confidence threshold explicit, tested, and consistent with OEM `0.0f` handling. |
| **Proactive Announcement Gate** | Checks mute, `12 s` turn yield, frequency cooldown (`30s/90s/180s`), and in-memory `_announcedPlaceIds`. No score floor, no confidence/margin check, no dynamic speed look-ahead, no exponential back-off, no server-side `recommendation_events` lifecycle. | Rebuild full Stage 8–9 gate (`ANNOUNCE_CONFIDENT`/`CAUTIOUS`, `EC * p_(1)`, `[v*45s, v*180s]` look-ahead, `120s * 2^n` back-off, navigation priority). |
| **Missing v2 Intents** | Lacks `REMOVE_STOP`, `QUERY_STOPS`, `GO_TO_ORIGINAL_DESTINATION`, `OPEN_INTERESTS`, `REMOVE_INTEREST`. | Implement full Phase 9.3 closed typed-intent enum. |

