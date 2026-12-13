# HomeBase

A household app: meal plan, tasks, reminders, groceries, notes, bills and a calendar, synced with Firebase.
Runs on iPad, iPhone (iOS 15+) and Mac (Catalyst, macOS 12+). Siri and Shortcuts need iOS 16+.

## Setup (one time)
1. Create a project in the Firebase console and upgrade it to the **Blaze** plan (Cloud Functions need it).
2. Turn on **Authentication → Email/Password** and create a **Firestore** database.
3. Add an iOS app with bundle ID `com.purvt.HomeBase`, then download `GoogleService-Info.plist` into `HomeBase/`.
4. Install the email extension so join codes reach the owner: `firebase ext:install firebase/firestore-send-email` (collection `mail`, plus your SMTP details).
5. Deploy: `cd functions && npm i && cd .. && firebase use <project-id> && firebase deploy --only firestore:rules,functions`
6. `xcodegen && open HomeBase.xcodeproj`, then set your signing team and run.

## Joining a household
- **Same login:** sign in with the owner's email and password on any device.
- **Own login:** create an account, go to Household and enter the 8-character code from the owner's Household screen. The owner gets a 6-digit code by email and gives it to you.

## Layout
- `HomeBase/App.swift`: app entry, auth, onboarding and the join flow
- `HomeBase/Data.swift`: models and live Firestore sync
- `HomeBase/Views.swift`: all screens
- `HomeBase/Intents.swift`: Siri and Shortcuts actions
- `functions/index.js`: requestJoin and confirmJoin (OTP)
- `firestore.rules`: only household members can read or write their data
