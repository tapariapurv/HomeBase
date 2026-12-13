// Firebase web config is public by design; access is enforced by firestore.rules.
import { initializeApp } from "firebase/app";
import { getAuth } from "firebase/auth";
import { initializeFirestore, persistentLocalCache, memoryLocalCache } from "firebase/firestore";
export const config = { apiKey: "AIzaSyA7id0rpl-hpRIIOAFT4OFcDOsz2wQNaY0", authDomain: "homebase-hh-f9bcf8.firebaseapp.com", projectId: "homebase-hh-f9bcf8", storageBucket: "homebase-hh-f9bcf8.firebasestorage.app", messagingSenderId: "185406741179", appId: "1:185406741179:web:ad31e7cf4ab692b7cee79e" };
export const app = initializeApp(config);
export const auth = getAuth(app);
// Weak devices skip IndexedDB persistence (its startup and write cost is noticeable on low-end phones).
const weak = (navigator.hardwareConcurrency || 2) < 4 || (navigator.deviceMemory || 4) < 4;
export const db = initializeFirestore(app, { localCache: weak ? memoryLocalCache() : persistentLocalCache() });
