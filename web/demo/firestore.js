// In-memory Firestore stand-in with sample data for UI previews.
const Ts = class { constructor(ms) { this.ms = ms; } toMillis() { return this.ms; } toDate() { return new Date(this.ms); } valueOf() { return this.ms; } };
export const Timestamp = { now: () => new Ts(Date.now()), fromDate: (d) => new Ts(+d) };
const H = 36e5, D = 24 * H, t0 = new Date().setHours(0, 0, 0, 0), at = (d, h = 9) => new Ts(t0 + d * D + h * H);
const key = (n) => { const d = new Date(t0 + n * D + 12 * H); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`; };
const it = (title, x = {}) => ({ title, note: "", done: false, createdAt: at(-1), ...x });
const store = {
  "users/me": { householdId: "h" },
  "households/h": { name: "The Taparia Home", ownerEmail: "you@example.com", joinCode: "K7QX2M9P", members: ["me", "a", "b"] },
  "households/h/tasks": [it("Fix the leaking kitchen tap", { date: at(-1, 18) }), it("Book car service", { date: at(0, 17) }), it("Renew passport photos"), it("Call the plumber", { note: "Ask about the water heater" }), it("Water the plants", { date: at(2, 8), every: "day" })],
  "households/h/reminders": [it("Take vitamins", { date: at(0, 20) }), it("Parent-teacher meeting", { date: at(2, 16) })],
  "households/h/groceries": ["Milk", "Eggs", "Basmati rice", "Spinach", "Greek yogurt", "Coffee beans", "Lemons", "Lemons"].map((t, n) => it(t, { done: n > 4 })),
  "households/h/bills": [it("Electricity", { date: at(3), amount: 86.4 }), it("Internet", { date: at(6), amount: 59.99, every: "month" }), it("Water", { date: at(-2), amount: 32.1, done: true })],
  "households/h/events": [it("Dinner with the Shahs", { date: at(1, 19.5) }), it("Soccer practice", { date: at(3, 16) }), it("Dentist", { date: at(5, 10) })],
  "households/h/vault": [it("Wi-Fi", { note: "Network: Home5G\nPassword is in the router app" }), it("Plumber", { note: "Ravi · 555-0142" }), it("Fridge warranty", { note: "Until Mar 2028\nSerial on the back panel" })],
  "households/h/notes": [it("Gift ideas", { note: "Mom: scarf, cookbook\nDad: watch strap" }), it("Paint colours", { note: "Living room: Swiss Coffee\nTrim: Chantilly Lace" })],
  "households/h/meals": [[0, { breakfast: "Poha", lunch: "Dal, rice & salad", dinner: "Paneer tikka" }], [1, { breakfast: "Oats", dinner: "Pasta primavera" }], [2, { lunch: "Leftovers" }]].map(([n, m]) => ({ id: key(n), ...m })),
};
let n = 0; for (const [p, v] of Object.entries(store)) if (Array.isArray(v)) store[p] = v.map((x) => ({ id: x.id ?? String(++n), ...x }));
const subs = new Set(), emit = () => subs.forEach((f) => f());
const path = (...a) => a.filter((x) => typeof x === "string").join("/");
export const initializeFirestore = () => ({}), persistentLocalCache = () => ({}), memoryLocalCache = () => ({}), orderBy = () => ({}), arrayUnion = (x) => x;
export const collection = (_, ...p) => ({ col: path(...p) });
export const doc = (a, ...p) => { const base = a?.col ? [a.col] : []; const pp = path(...base, ...p) || `${a.col}/${++n}`; return { doc: pp }; };
export const query = (c) => c;
const snap = (r) => r.col ? { docs: (store[r.col] ?? []).map((x) => ({ id: x.id, data: () => x })) } : { exists: () => r.doc in store || !!find(r.doc), data: () => store[r.doc] ?? find(r.doc) };
const find = (p) => { const i = p.lastIndexOf("/"); return store[p.slice(0, i)]?.find((x) => x.id === p.slice(i + 1)); };
export const onSnapshot = (r, f) => { const g = () => f(snap(r)); subs.add(g); g(); return () => subs.delete(g); };
const write = (p, data, merge) => { const i = p.lastIndexOf("/"), c = p.slice(0, i), id = p.slice(i + 1);
  if (Array.isArray(store[c])) { const l = store[c], j = l.findIndex((x) => x.id === id); const v = { ...(merge && j >= 0 ? l[j] : {}), ...data, id }; store[c] = j >= 0 ? l.map((x, k) => (k === j ? v : x)) : [...l, v]; }
  else store[p] = { ...(merge ? store[p] : {}), ...data }; emit(); };
export const setDoc = async (r, d, o) => write(r.doc, d, o?.merge), updateDoc = async (r, d) => write(r.doc, d, true);
export const addDoc = async (c, d) => write(`${c.col}/${++n}`, d);
export const deleteDoc = async (r) => { const i = r.doc.lastIndexOf("/"), c = r.doc.slice(0, i); store[c] = store[c].filter((x) => x.id !== r.doc.slice(i + 1)); emit(); };
export const writeBatch = () => ({ set: (r, d) => write(r.doc, d), commit: async () => {} });
export const connectFirestoreEmulator = () => {};
export const persistentMultipleTabManager = () => ({});
