# RouteWise v2 — Voice-First Assistant Specification

**Document ID:** `ROUTEWISE_VOICE_ASSISTANT`  
**Phase / Task:** Phase 0 — Task 0.2 (`[NEW-V2]` Specification — Not Yet Implemented)

---

## 1. Voice Interaction Modes & Safety Principles

RouteWise is a **voice-first travel assistant**, not a general chatbot. Every voice capability must have touch and text alternatives so speech recognition failure never disables the application.

| Voice Mode | Default State | Behaviour |
|---|---|---|
| **Mode A — Proactive Announcements** | **ON** (user-toggleable) | Automatically speaks eligible recommendations, navigation guidance, stop arrivals, and reroutes when Stage 8–9 gates pass. |
| **Mode B — User-Initiated Push-to-Talk** | **ON (Primary Input)** | User taps Speak (or replies during a brief post-announcement response window); visible listening state, live transcript, cancel, retry, and text fallback. |
| **Mode C — Continuous Hands-Free** | **OFF by default** (`FEATURE_HANDS_FREE_VOICE=false`) | Experimental investigation only within Android mic/battery/background rules. Never treat Android `SpeechRecognizer` as an always-listening engine. |

---

## 2. Modular Voice Architecture (Replacing v1's 1,751-Line Monolith)

```text
Audio Input -> SpeechService (STT + permission + text fallback)
            -> Transcript + Confidence Guard
            -> Deterministic IntentParser (closed enum + entity extraction)
            -> [Optional Sandboxed LLM Fallback ONLY if unmatched & feature-flagged — Rule R13]
            -> ConversationContextManager (active rec, journey, pending confirmation TTL)
            -> ActionValidator & CommandDispatcher (permissions, mode, confirmation gate)
            -> Authoritative RouteWise Services (Explore / Destination / Journey / Interests)
            -> Truthful ResponseGenerator (verified service facts ONLY — Rule R9)
            -> TtsService (Priority Queue + Audio Focus)
```

---

## 3. TTS Speech Priority Queue (Strict Ordering)

Higher-priority audio always preempts or defers lower-priority audio:
1. **Navigation instructions** (highest — blocks recommendation announcements within `10 s` of a maneuver).
2. **Urgent safety / journey updates** (off-route reroute, failure alerts).
3. **Direct user voice command response**.
4. **Stop arrival / completion updates**.
5. **Proactive recommendation announcements** (lowest active travel priority).
6. **Non-urgent informational prompts**.

Controls required: **Stop speaking**, **Repeat last**, **Mute / Unmute**, **Volume**, and **Announcement preference toggle**.

---

## 4. Closed Typed Intent Registry & Confirmation Matrix

| Spoken Example | Typed Intent Enum | Confirmation Required? (Rule R12) |
|---|---|---|
| *"Start my journey"* | `START_NAVIGATION` | No (explicit user start) |
| *"Find something nearby"* / *"Show cafes"* | `REFRESH_DISCOVERY` / `FILTER_CATEGORY` | No |
| *"Why did you recommend this?"* | `EXPLAIN_RECOMMENDATION` | No |
| *"How far is it?"* / *"What's the detour?"* | `QUERY_DISTANCE_DETOUR` | No |
| *"Show another option"* | `NEXT_RECOMMENDATION` | No |
| *"Skip this place"* | `SKIP_PLACE` | No (records skip, never dislike) |
| *"Show my interests"* | `OPEN_INTERESTS` | No |
| *"How many stops left?"* | `QUERY_STOPS` | No |
| *"Continue to my original destination"* | `GO_TO_ORIGINAL_DESTINATION` | **Yes** (if skipping/clearing remaining stops) |
| *"Add this place"* | `ADD_STOP` | **YES — Mandatory** (speak name + exact detour min; silence != consent) |
| *"Remove last stop"* | `REMOVE_STOP` | **YES — Mandatory** |
| *"Change destination to..."* | `REPLACE_DESTINATION` | **YES — Mandatory** |
| *"Stop navigation"* | `STOP_NAVIGATION` | **YES — Mandatory** |
| *"Remove my interest in trekking"* | `REMOVE_INTEREST` | **YES — Mandatory** |

### Strict Rules for Optional LLM Fallback (Rule R13)
- Disabled by default (`FEATURE_VOICE_LLM_FALLBACK=false`).
- Deterministic rules/keywords ALWAYS run first (`< 5 ms`, offline-capable).
- If later approved, an LLM may process **only** unmatched utterances and may output **only** a schema-validated `{intent_enum, parameters}` object. It **never** executes commands directly, **never** returns free-text factual claims (`distance`, `detour`, `rating`, `hours`), and **never** bypasses confirmations.

---

## 5. Conversation Context & Proactive Announcement Coordination

- **Context State:** Tracks `active_recommendation_id`, `current_journey_id`, `recent_entities`, `pending_confirmation` (with `30 s` expiry), and `operating_mode`. Resolves `"it"` / `"that one"` strictly within TTL; asks brief clarification if ambiguous. Clears pending confirmations on timeout or route/mode change.
- **Mode-Honest Wording:**
  - Explore mode: `"There is a place nearby you may like: ..."` — **never** `"ahead on your route"`.
  - Destination mode: `"There is a place along your route: ..."` — only when exact route evidence and detour exist.
  - `ANNOUNCE_CAUTIOUS`: `"One option you might like is..."` — **never** `"the best"`.
- **OEM Reliability Safeguards (From v1 Lessons):** Ignore `0.0f` OEM placeholder STT confidence scores while rejecting genuinely low confidence (`< 0.35` / configurable), enforce microphone stop before TTS playback (echo prevention), cancel pending speech/listening cleanly on Android Activity pause/stop, and provide an **Open App Settings** recovery path when mic permission is permanently denied.

