<p align="center"><img src="brand/icon-1024.png" width="96" alt="HomeBase icon"></p>

<h1 align="center">HomeBase</h1>

<p align="center">One shared app for running a home: groceries, meals, chores, bills and the family calendar, synced live between everyone you live with.</p>

<p align="center">
  <a href="https://tapariapurv.github.io/HomeBase/">Website</a> ·
  <a href="https://homebase-nine-theta.vercel.app">Open the web app</a>
</p>

<p align="center"><img src="screenshots/ipad-today.png" width="720" alt="HomeBase on iPad, showing the Today overview"></p>

## Features

- **Groceries with quantities.** Units like kg, L, packs or dozens. Add something that's already on the list and the quantity goes up instead of adding a duplicate.
- **Meals, tasks, reminders, bills, notes and a family calendar,** all shared in one household.
- **Who did what.** Every item shows who added it and who finished it.
- **Repeating items.** Set bins night, rent or plant watering once.
- **Auto-cleanup.** Finished items clear after 6 months by default. You can change that in the household settings.
- **Works offline.** Changes sync as soon as you're back online.
- **Widgets, Apple Watch, Siri and Shortcuts, Google Assistant.**
- **Push notifications** for reminders, due bills and new items. Email is used only to verify accounts.

## Platforms

| Platform | Folder | Stack |
|---|---|---|
| iPhone, iPad, Mac (Catalyst) | `HomeBase/`, `Shared/` | SwiftUI, iOS 16+ |
| Widgets (home and lock screen) | `Widgets/` | WidgetKit, shared with watchOS |
| Apple Watch | `WatchApp/` | SwiftUI, watchOS 9+ |
| Android | `android/` | Jetpack Compose, Glance widget, minSdk 26 |
| Web | `web/` | React + Vite, static hosting |
| Backend | `backend/`, `firestore.rules` | Firebase Auth + Firestore, Google Apps Script for invite codes and push |
| Website | `docs/` | Static HTML, GitHub Pages |

Everything runs on free tiers: Firebase Spark, Apps Script, Vercel and GitHub Pages.

## Run it yourself

1. Create a Firebase project. Turn on Email/Password auth and Firestore, then deploy the rules and indexes:
   ```bash
   firebase deploy --only firestore:rules,firestore:indexes --project <your-project>
   ```
2. Add your own Firebase config. These files are git-ignored: `GoogleService-Info.plist` (Apple) and `android/app/google-services.json` (Android). For the web, edit the config in `web/src`.
3. Backend: `cd backend && clasp create && clasp push`, then run `setup` once in the Apps Script editor and approve the permissions. Put the deployed web-app URL in `web/src/App.jsx` (`BACKEND`).
4. Build:
   - Apple: `xcodegen && open HomeBase.xcodeproj`. Set your team and App Group.
   - Android: `cd android && ./gradlew assembleDebug`
   - Web: `cd web && npm i && npm run dev`

iOS push needs an APNs key from a paid Apple Developer account. Add it under Firebase → Project settings → Cloud Messaging.

## Security

The Firebase keys in this repo are client identifiers. They're meant to ship inside apps. Access to data is enforced by [`firestore.rules`](firestore.rules): you can only read and write your own household.

## License

[MIT](LICENSE)
