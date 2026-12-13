import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
// `npm run demo`: UI preview with fake Firebase + sample data (dev only, never in the build).
export default defineConfig(({ mode }) => ({
  plugins: [react()],
  resolve: { alias: mode === "demo" ? { "firebase/firestore": "/demo/firestore.js", "firebase/auth": "/demo/auth.js" } : {} },
}));
