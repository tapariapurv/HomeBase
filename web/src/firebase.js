// Firebase web config is public by design; access is enforced by firestore.rules.
import { initializeApp } from "firebase/app";
import { getAuth, connectAuthEmulator } from "firebase/auth";
import { initializeFirestore, persistentLocalCache, persistentMultipleTabManager, connectFirestoreEmulator } from "firebase/firestore";
export const config = { apiKey: "AIzaSyA7id0rpl-hpRIIOAFT4OFcDOsz2wQNaY0", authDomain: "homebase-hh-f9bcf8.firebaseapp.com", projectId: "homebase-hh-f9bcf8", storageBucket: "homebase-hh-f9bcf8.firebasestorage.app", messagingSenderId: "185406741179", appId: "1:185406741179:web:ad31e7cf4ab692b7cee79e" };
export const app = initializeApp(config);
export const auth = getAuth(app);
// Offline-first: IndexedDB cache shared across tabs, so edits made offline survive reloads and sync later.
export const db = initializeFirestore(app, { localCache: persistentLocalCache({ tabManager: persistentMultipleTabManager() }) });
// Dev server only (`?emu`): use the local Firebase emulators. Stripped from production builds.
if (import.meta.env.DEV && new URLSearchParams(location.search).has("emu")) { connectAuthEmulator(auth, "http://127.0.0.1:9099"); connectFirestoreEmulator(db, "127.0.0.1", 8080); }
