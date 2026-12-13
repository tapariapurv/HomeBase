# HomeBase

Household app: daily meals, tasks, reminders, groceries, notes, bills and a family calendar, synced through Firebase.

| Platform | Where | Notes |
|---|---|---|
| iPhone / iPad / Mac (Catalyst) | `HomeBase/`, `Shared/` | iOS 16+, Siri/Shortcuts (`Intents.swift`), push |
| Widgets (home + lock screen) | `Widgets/` | Same code for iOS and watchOS widget extensions |
| Apple Watch | `WatchApp/` | watchOS 9+, syncs through the iPhone (WatchConnectivity) |
| Web | `web/` | React + Vite, live at https://homebase-hh-f9bcf8.web.app |
| Android | `android/` | Compose + Glance widget, minSdk 26 |
| Backend | `functions/`, `firestore.rules` | Join-by-OTP, push on new items, due alerts |

Firebase project: `homebase-hh-f9bcf8` (Firestore, rules, indexes and Hosting are deployed).

## Still needs doing in the Firebase console
1. **Authentication → Sign-in method → Email/Password → Enable.**
2. **Upgrade to Blaze** (needed for Cloud Functions), then:
   - install the **Trigger Email** extension (collection `mail`) so join OTPs get emailed
   - `firebase deploy --only functions`
3. **Push on iOS:** upload an APNs key under Project settings → Cloud Messaging.

## Build
- Apple: `xcodegen && open HomeBase.xcodeproj` (set your team; App Group `group.com.purvt.HomeBase`).
- Web: `cd web && npm i && npm run build && firebase deploy --only hosting`
- Android: `cd android && ./gradlew assembleDebug`
