# HomeBase

Household app: daily meals, tasks, reminders, groceries, notes, bills and a family calendar, synced through Firebase.

| Platform | Where | Notes |
|---|---|---|
| iPhone / iPad / Mac (Catalyst) | `HomeBase/`, `Shared/` | iOS 16+, Siri/Shortcuts (`Intents.swift`), push |
| Widgets (home + lock screen) | `Widgets/` | Same code for iOS and watchOS widget extensions |
| Apple Watch | `WatchApp/` | watchOS 9+, syncs through the iPhone (WatchConnectivity) |
| Web | `web/` | React + Vite, static on Vercel: https://homebase-nine-theta.vercel.app |
| Android | `android/` | Compose + Glance widget, minSdk 26 |
| Backend | `backend/` (Google Apps Script, free), `firestore.rules` | Join-by-OTP email, push on new items and due reminders/events (5-min trigger) |

Firebase project: `homebase-hh-f9bcf8` on the free Spark plan. Email/Password auth, Firestore, rules and indexes are set up.

## Still needs doing
1. Open the Apps Script project (`cd backend && clasp open-script`), run `setup` once and approve the permissions. That turns on OTP emails and push.
2. Optional: iOS push needs an APNs key (paid Apple Developer account) under Firebase → Project settings → Cloud Messaging.

## Build
- Apple: `xcodegen && open HomeBase.xcodeproj` (set your team; App Group `group.com.purvt.HomeBase`).
- Web: `cd web && npm i && vercel deploy --prod` (static, no functions)`
- Android: `cd android && ./gradlew assembleDebug`
- Backend: `cd backend && clasp push && clasp deploy -i <deploymentId>` (keeps the same URL).
