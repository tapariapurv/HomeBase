import { useEffect, useMemo, useState } from "react";
import { onAuthStateChanged, signInWithEmailAndPassword, createUserWithEmailAndPassword, sendPasswordResetEmail, signOut } from "firebase/auth";
import { doc, collection, onSnapshot, writeBatch, addDoc, setDoc, updateDoc, deleteDoc, arrayUnion, Timestamp, query, orderBy } from "firebase/firestore";
import { app, auth, db } from "./firebase";

// Free Apps Script backend (backend/Code.js). text/plain avoids a CORS preflight.
const BACKEND = "https://script.google.com/macros/s/AKfycbyKKbPZ5URuBwyJMM7A3y9dry6wTJuZq9dqZm5JmlwVdSs13pvby6kLBqd90QhS2F-NhQ/exec";
async function backend(body) {
  const r = await fetch(BACKEND, { method: "POST", body: JSON.stringify({ ...body, idToken: await auth.currentUser.getIdToken() }) });
  const j = await r.json();
  if (j.error) throw new Error(j.error);
}

// Same data model as the Apple/Android apps: households/{hid}/{kind}/{id}, households/{hid}/meals/{yyyy-MM-dd}.
// Colours are shared with iOS (Shared.swift) and Android (MainActivity.kt).
const KINDS = [
  { k: "tasks", t: "Tasks", one: "task", i: "check", c: "#3e6fb0" },
  { k: "reminders", t: "Reminders", one: "reminder", i: "bell", c: "#d9822b" },
  { k: "groceries", t: "Groceries", one: "item", i: "cart", c: "#4f8a3c" },
  { k: "bills", t: "Bills", one: "bill", i: "card", c: "#7b5299" },
  { k: "events", t: "Calendar", one: "event", i: "cal", c: "#c2414b" },
  { k: "notes", t: "Notes", one: "note", i: "note", c: "#c59a1e" },
  { k: "vault", t: "Home info", one: "entry", i: "key", c: "#5d6b7a" },
];
const K = Object.fromEntries(KINDS.map((x) => [x.k, x]));
const MEAL_C = "#2b8c82", SLOTS = ["breakfast", "lunch", "dinner"];
const isNote = (k) => k === "notes" || k === "vault"; // free-form cards: no date, no checkbox
const hasDate = (k) => !isNote(k) && k !== "groceries";
const repeats = (k) => ["tasks", "reminders", "bills"].includes(k);
const REPEAT = { day: "Daily", week: "Weekly", month: "Monthly" };
// Next occurrence after now, stepping from the current due date (same rule as iOS/Android).
const nextDate = (ts, every) => { const d = ts?.toDate() ?? new Date(); do { every === "day" ? d.setDate(d.getDate() + 1) : every === "week" ? d.setDate(d.getDate() + 7) : d.setMonth(d.getMonth() + 1); } while (d <= Date.now()); return Timestamp.fromDate(d); };
// Checking off a repeating item moves it to its next date instead of marking it done.
// Who did it travels with the item (members can't read each other's profiles).
const me = () => auth.currentUser.displayName || auth.currentUser.email.split("@")[0];
const stamp = () => ({ doneBy: me(), doneAt: Timestamp.now() });
const complete = (i) => (!i.done && REPEAT[i.every] ? { date: nextDate(i.date, i.every), ...stamp() } : i.done ? { done: false, doneBy: null, doneAt: null } : { done: true, ...stamp() });
const UNITS = ["", "kg", "g", "lb", "L", "ml", "pack", "dozen"];
const qtyLabel = (i) => (i.unit ? `${i.qty ?? 1} ${i.unit}` : i.qty > 1 ? `×${i.qty}` : null);
const CLEANUP = [[30, "1 month"], [90, "3 months"], [180, "6 months"], [365, "1 year"], [0, "Never"]];
const AISLES = { Produce: "apple banana onion tomato potato lettuce spinach carrot lemon lime garlic ginger fruit berr avocado cucumber pepper coriander cilantro mint grape orange mango", "Dairy & eggs": "milk egg cheese yogurt yoghurt butter cream paneer curd ghee", "Meat & fish": "chicken beef pork lamb mutton fish salmon shrimp prawn turkey bacon sausage", Bakery: "bread bagel bun roll croissant tortilla naan cake muffin", Pantry: "rice pasta flour sugar salt oil dal lentil bean cereal oat spice sauce honey jam coffee tea nut atta", Frozen: "frozen,ice cream,peas", Drinks: "juice soda water beer wine cola", Household: "soap detergent tissue toilet,paper towel,shampoo toothpaste,bin bag,trash bag,sponge foil battery bulb", Other: "" };
const guessAisle = (t) => { t = t.toLowerCase(); return Object.keys(AISLES).find((a) => AISLES[a].split(/[ ,]/).some((w) => w && t.includes(w))) ?? "Other"; };
const dateRequired = (k) => ["reminders", "events", "bills"].includes(k);
const checkable = (k) => !isNote(k) && k !== "events";
const dayKey = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
const addDays = (n) => { const d = new Date(); d.setDate(d.getDate() + n); return d; };
const money = (n) => new Intl.NumberFormat(undefined, { style: "currency", currency: "USD" }).format(n);
const when = (ts, kind) => ts?.toDate().toLocaleString(undefined, kind === "bills" ? { month: "short", day: "numeric" } : { weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
const toLocalInput = (ts) => { if (!ts) return ""; const d = ts.toDate(); return new Date(d - d.getTimezoneOffset() * 6e4).toISOString().slice(0, 16); };
const open = (list) => list.filter((i) => !i.done);

const P = {
  sun: "M12 3v2M12 19v2M5.6 5.6 7 7M17 17l1.4 1.4M3 12h2M19 12h2M5.6 18.4 7 17M17 7l1.4-1.4M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0",
  meal: "M3 2v7a2 2 0 0 0 2 2h4a2 2 0 0 0 2-2V2M7 2v20M21 15V2a5 5 0 0 0-5 5v6a2 2 0 0 0 2 2h3m0 0v7",
  check: "m9 11 3 3 8-8M20 12v6a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h9",
  bell: "M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9M10.3 21a1.94 1.94 0 0 0 3.4 0",
  cart: "M3 3h2l2.4 12.4a2 2 0 0 0 2 1.6h8.2a2 2 0 0 0 2-1.6L21 7H6M9 21h.01M18 21h.01",
  note: "M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9zM14 3v6h6M8 13h8M8 17h5",
  card: "M5 5h14a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2M3 10h18M7 15h3",
  cal: "M5 5h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2M16 3v4M8 3v4M3 11h18",
  home: "M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6h-6v6H4a1 1 0 0 1-1-1z",
  grid: "M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z",
  plus: "M12 5v14M5 12h14", x: "M6 6l12 12M18 6 6 18", back: "M15 6l-6 6 6 6", chev: "m9 6 6 6-6 6",
  tick: "M5 12.5l4.5 4.5L19 7.5", copy: "M9 9h10v10H9zM5 15V5h10", share: "M12 3v12M7 8l5-5 5 5M5 14v5a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-5",
  key: "M14.5 9.5a4.5 4.5 0 1 1-1.3-3.2A4.5 4.5 0 0 1 14.5 9.5M13 12.7 20 20M17 17l2-2M15.5 18.5l1.5-1.5",
  out: "M15 12H3M7 8l-4 4 4 4M13 4h6a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1h-6", trash: "M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3",
};
const Icon = ({ n, s = 20 }) => (
  <svg width={s} height={s} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={P[n]} /></svg>
);
/** The HomeBase mark: a doorway arch with a warm light inside. Same artwork as brand/mark.svg and the app icons. */
const Logo = ({ lg }) => (
  <svg className={`logo ${lg ? "lg" : ""}`} viewBox="0 0 64 64" aria-hidden="true">
    <path fill="var(--accent)" d="M14 54V31a18 18 0 0 1 36 0v23z" /><path fill="var(--bg)" d="M26 54V43a6 6 0 0 1 12 0v11z" /><circle cx="32" cy="27" r="3.6" fill="#f2b544" />
  </svg>
);
const Chip = ({ n, c, s }) => <span className={`chip ${s ?? ""}`} style={{ background: c }}><Icon n={n} s={s === "sm" ? 13 : 16} /></span>;

function useDoc(path) {
  const [v, setV] = useState();
  useEffect(() => (path ? onSnapshot(doc(db, path), (s) => setV(s.exists() ? s.data() : null)) : setV(undefined)), [path]);
  return v;
}
function useCol(path) {
  const [v, setV] = useState([]);
  useEffect(() => onSnapshot(query(collection(db, path), orderBy("createdAt")), (s) => setV(s.docs.map((d) => ({ id: d.id, ...d.data() })))), [path]);
  return v;
}
function useAll(hid) {
  const out = {};
  for (const { k } of KINDS) out[k] = useCol(`households/${hid}/${k}`); // eslint-disable-line react-hooks/rules-of-hooks
  return out;
}
function useMeals(hid) {
  const [m, setM] = useState({});
  useEffect(() => onSnapshot(collection(db, `households/${hid}/meals`), (s) => setM(Object.fromEntries(s.docs.map((d) => [d.id, d.data()])))), [hid]);
  return m;
}
function useHash() {
  const [r, setR] = useState(location.hash.slice(1) || "today");
  useEffect(() => { const f = () => setR(location.hash.slice(1) || "today"); addEventListener("hashchange", f); return () => removeEventListener("hashchange", f); }, []);
  return [r, (x) => { location.hash = x; scrollTo(0, 0); }];
}

export default function App() {
  const [user, setUser] = useState(undefined);
  useHash(); // re-render on #signin / #signup
  useEffect(() => onAuthStateChanged(auth, setUser), []);
  const profile = useDoc(user ? `users/${user.uid}` : null);
  const hid = profile?.householdId;
  useEffect(() => { if (hid) enablePush(user.uid); }, [hid, user]);
  if (user === undefined || (user && profile === undefined)) return <div className="splash"><Logo /></div>;
  if (!user) return location.hash === "#signin" || location.hash === "#signup" ? <Auth key={location.hash} /> : <Landing />;
  if (!hid) return <Onboarding user={user} />;
  return <Main key={hid} hid={hid} />;
}

async function enablePush(uid) {
  try {
    if (!("Notification" in window) || Notification.permission === "denied") return;
    const { getMessaging, getToken, isSupported, onMessage } = await import("firebase/messaging"); // lazy: keeps first load small
    if (!(await isSupported())) return;
    if ((await Notification.requestPermission()) !== "granted") return;
    const reg = await navigator.serviceWorker.register("/firebase-messaging-sw.js");
    const m = getMessaging(app);
    const token = await getToken(m, { serviceWorkerRegistration: reg });
    if (token) await updateDoc(doc(db, "users", uid), { fcmTokens: arrayUnion(token) });
    onMessage(m, (p) => new Notification(p.notification?.title ?? "HomeBase", { body: p.notification?.body }));
  } catch (e) { console.warn("push off:", e.message); }
}

/* ---------- Sign in & onboarding ---------- */

function AuthShell({ children }) {
  return (
    <div className="auth">
      <aside className="auth-art">
        <Logo lg />
        <h1>Your household,<br /><em>in sync.</em></h1>
        <p>Meals, lists, bills and plans, shared with everyone at home on every device.</p>
        <div className="auth-chips">{KINDS.map((x) => <span key={x.k}><Chip n={x.i} c={x.c} s="sm" />{x.t}</span>)}</div>
      </aside>
      <div className="auth-pane">{children}</div>
    </div>
  );
}

function Auth() {
  const [mode, setMode] = useState(location.hash === "#signup" ? "up" : "in"), [email, setEmail] = useState(""), [pw, setPw] = useState(""), [msg, setMsg] = useState(""), [busy, setBusy] = useState(false);
  const run = async (f) => { setBusy(true); setMsg(""); try { await f(); } catch (e) { setMsg(e.message.replace("Firebase: ", "")); } setBusy(false); };
  const submit = (e) => { e.preventDefault(); run(() => (mode === "in" ? signInWithEmailAndPassword : createUserWithEmailAndPassword)(auth, email, pw)); };
  return (
    <AuthShell>
      <form className="auth-form" onSubmit={submit}>
        <a href="#" className="m-only" aria-label="HomeBase home"><Logo /></a>
        <h2>{mode === "in" ? "Welcome back" : "Create your account"}</h2>
        <p className="muted">{mode === "in" ? "Sign in to your HomeBase." : "Use the household email to share its data, or your own and join with a code."}</p>
        <div className="seg" role="tablist">
          <button type="button" role="tab" aria-selected={mode === "in"} onClick={() => setMode("in")}>Sign in</button>
          <button type="button" role="tab" aria-selected={mode === "up"} onClick={() => setMode("up")}>Create account</button>
        </div>
        <label className="field"><span>Email</span><input type="email" autoComplete="email" value={email} onChange={(e) => setEmail(e.target.value)} required autoFocus /></label>
        <label className="field"><span>Password</span><input type="password" autoComplete={mode === "in" ? "current-password" : "new-password"} value={pw} onChange={(e) => setPw(e.target.value)} required minLength={6} /></label>
        {msg && <p className="note-msg">{msg}</p>}
        <button className="btn primary lg" disabled={busy}>{mode === "in" ? "Sign in" : "Create account"}</button>
        {mode === "in" && <button type="button" className="link" onClick={() => run(() => sendPasswordResetEmail(auth, email).then(() => setMsg("Reset email sent.")))}>Forgot password?</button>}
      </form>
    </AuthShell>
  );
}

function Onboarding({ user }) {
  const [name, setName] = useState("Our Home"), [code, setCode] = useState(""), [otp, setOtp] = useState("");
  const [sent, setSent] = useState(false), [msg, setMsg] = useState(""), [busy, setBusy] = useState(false);
  const run = async (f) => { setBusy(true); setMsg(""); try { await f(); } catch (e) { setMsg(e.message); } setBusy(false); };
  const clean = () => code.trim().toUpperCase();
  const create = (e) => { e.preventDefault(); run(async () => {
    const A = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789", joinCode = Array.from({ length: 8 }, () => A[Math.floor(Math.random() * A.length)]).join("");
    const ref = doc(collection(db, "households")), b = writeBatch(db);
    b.set(ref, { name, ownerUid: user.uid, ownerEmail: user.email, joinCode, members: [user.uid] });
    b.set(doc(db, "users", user.uid), { householdId: ref.id });
    localStorage.setItem("hb-welcome", "owner");
    await b.commit();
  }); };
  const join = (e) => { e.preventDefault(); run(async () => {
    if (!sent) { await backend({ action: "requestJoin", code: clean() }); setSent(true); }
    else { localStorage.setItem("hb-welcome", "member"); await backend({ action: "confirmJoin", code: clean(), otp }); }
  }); };
  return (
    <AuthShell>
      <div className="auth-form wide">
        <h2>Set up your home</h2>
        <p className="muted">Signed in as {user.email}. <button className="link inline" onClick={() => signOut(auth)}>Sign out</button></p>
        <form className="option" onSubmit={create}>
          <Chip n="home" c="var(--accent)" />
          <div className="grow"><h3>Start a household</h3><p className="muted">You'll be the owner and get a code to invite others.</p>
            <div className="inline-form"><input aria-label="Household name" value={name} onChange={(e) => setName(e.target.value)} required /><button className="btn primary" disabled={busy}>Create</button></div></div>
        </form>
        <form className="option" onSubmit={join}>
          <Chip n="out" c={K.tasks.c} />
          <div className="grow"><h3>Join with a code</h3><p className="muted">{sent ? "We emailed a 6-digit code to the owner. Enter it here." : "Ask the owner for the 8-character household code."}</p>
            <div className="inline-form">
              {!sent ? <input aria-label="Household code" placeholder="ABCD2345" className="mono" value={code} onChange={(e) => setCode(e.target.value)} />
                : <input aria-label="Verification code" placeholder="123456" inputMode="numeric" maxLength={6} className="mono" value={otp} onChange={(e) => setOtp(e.target.value)} autoFocus />}
              <button className="btn" disabled={busy || (sent ? otp.length !== 6 : clean().length < 8)}>{sent ? "Join" : "Send code"}</button>
            </div></div>
        </form>
        {msg && <p className="note-msg">{msg}</p>}
      </div>
    </AuthShell>
  );
}

function useOnline() {
  const [on, setOn] = useState(navigator.onLine);
  useEffect(() => { const f = () => setOn(navigator.onLine); addEventListener("online", f); addEventListener("offline", f); return () => { removeEventListener("online", f); removeEventListener("offline", f); }; }, []);
  return on;
}

/* ---------- Landing ---------- */

const PERKS = [
  ["meal", MEAL_C, "Meals, planned", "Set breakfast, lunch and dinner for the week. Everyone sees what's cooking."],
  ["cart", K.groceries.c, "One grocery list", "Quantities in kg, packs or dozens. Add milk twice and it bumps the count instead of doubling up."],
  ["check", K.tasks.c, "Tasks & reminders", "Chores, errands and nudges with due times and push alerts for everyone."],
  ["card", K.bills.c, "Bills on time", "Amounts, due dates and an unpaid total so nothing slips."],
  ["cal", K.events.c, "Family calendar", "Practices, dinners and appointments in one shared week view."],
  ["note", K.notes.c, "Shared notes", "Wi-Fi passwords, gift ideas, paint colours. The stuff you always look for."],
  ["home", K.tasks.c, "Who did what", "See who added each item and who ticked it off. Old done items clear themselves after 6 months, or when you choose."],
  ["grid", K.events.c, "Widgets & Watch", "Glance at the list from your home screen or wrist, and check things off without opening the app."],
];
const VOICE = [
  ["Siri & Shortcuts", "“Hey Siri, add milk to Groceries in HomeBase”"],
  ["Google Assistant & Gemini", "“Hey Google, open Groceries in HomeBase”"],
  ["Bixby & Routines", "Run any HomeBase shortcut from Quick Commands"],
];

function Landing() {
  return (
    <div className="lp">
      <header className="lp-nav">
        <a href="#" className="lp-brand"><Logo />HomeBase</a>
        <nav><a className="btn ghost" href="#signin">Sign in</a><a className="btn primary" href="#signup">Get started</a></nav>
      </header>
      <section className="lp-hero">
        <div className="lp-copy">
          <p className="eyebrow">For the whole household</p>
          <h1>Your home,<br /><em>in sync.</em></h1>
          <p className="lp-lede">Meals, groceries, tasks, bills and the family calendar, shared live between everyone you live with. Free, and it works offline.</p>
          <div className="lp-cta"><a className="btn primary lg" href="#signup">Create your household</a><a className="btn lg" href="#signin">I have an account</a></div>
          <p className="muted lp-small">iPhone · iPad · Apple Watch · Android · Web</p>
        </div>
        <div className="lp-shots" aria-hidden="true">
          <img className="lp-tablet" fetchpriority="high" src="/shot-tablet.jpg" alt="" width="1314" height="924" />
          <img className="lp-phone" decoding="async" src="/shot-phone.jpg" alt="" width="700" height="1018" />
        </div>
      </section>
      <section className="lp-sec">
        <h2>One place for the running of a home</h2>
        <div className="lp-grid">{PERKS.map(([i, c, t, d]) => (
          <article key={t} className="card lp-perk"><Chip n={i} c={c} /><h3>{t}</h3><p className="muted">{d}</p></article>
        ))}</div>
      </section>
      <section className="lp-sec lp-split">
        <div><h2>Instant sync. Even offline.</h2><p className="muted">Changes land on every device in about a second. No signal in the store? Keep ticking things off; HomeBase catches up when you're back online.</p></div>
        <div><h2>Just ask</h2><ul className="lp-voice">{VOICE.map(([t, d]) => <li key={t}><b>{t}</b><span className="muted">{d}</span></li>)}</ul></div>
      </section>
      <section className="lp-sec lp-steps">
        <h2>Set up in a minute</h2>
        <ol>
          <li><b>Create an account</b><span className="muted">Email and password. That's it.</span></li>
          <li><b>Start your household</b><span className="muted">Name it and get an 8-character invite code.</span></li>
          <li><b>Invite your family</b><span className="muted">They enter the code; you confirm with a one-time code by email.</span></li>
        </ol>
        <a className="btn primary lg" href="#signup">Get started, it's free</a>
      </section>
      <footer className="lp-foot muted">HomeBase · Made for families</footer>
    </div>
  );
}

function Welcome({ house, owner, done }) {
  const [step, setStep] = useState(0), [push, setPush] = useState(typeof Notification !== "undefined" ? Notification.permission : "denied");
  const steps = [
    owner ? ["home", "var(--accent)", `${house.name} is ready`, <>
      <p className="muted">Invite the people you live with. They sign up, enter this code, and you confirm with a code we email you.</p>
      <div className="code">{house.joinCode}</div>
      <div className="actions">
        <button className="btn" onClick={() => navigator.clipboard.writeText(house.joinCode)}><Icon n="copy" s={18} />Copy code</button>
        {navigator.share && <button className="btn" onClick={() => navigator.share({ text: `Join our HomeBase household with code ${house.joinCode}` })}><Icon n="share" s={18} />Share</button>}
      </div></>]
      : ["home", "var(--accent)", `Welcome to ${house.name}`, <p className="muted">You're in. Everything the household adds shows up here instantly, on all your devices.</p>],
    ["check", K.groceries.c, "How it works", <ul className="lp-voice">
      <li><b>Type and press Enter</b><span className="muted">The box at the top of every list adds an item. Add milk twice and the count goes up instead.</span></li>
      <li><b>Tap an item to edit it</b><span className="muted">Set a quantity in kg, packs or dozens, a due date, or make it repeat.</span></li>
      <li><b>Tick it off</b><span className="muted">Everyone sees who added it and who finished it. Done items clear after 6 months; change that under Household.</span></li>
    </ul>],
    ["bell", K.reminders.c, "Stay in the loop", <>
      <p className="muted">Get a heads-up when someone adds a task, a reminder is due, or a bill needs paying.</p>
      {push === "granted" ? <p className="note-msg">Notifications are on.</p>
        : <button className="btn primary" disabled={push === "denied"} onClick={async () => { await enablePush(auth.currentUser.uid); setPush(Notification.permission); }}>{push === "denied" ? "Blocked in browser settings" : "Turn on notifications"}</button>}
    </>],
    ["grid", K.tasks.c, "HomeBase everywhere", <ul className="lp-voice">
      <li><b>Install this web app</b><span className="muted">Use your browser's “Add to Home Screen” or “Install app”.</span></li>
      <li><b>Phone, tablet and watch apps</b><span className="muted">Sign in with the same email and you're synced.</span></li>
      <li><b>Voice</b><span className="muted">“Hey Siri, add milk to Groceries in HomeBase”, or use the HomeBase shortcuts with Google Assistant and Bixby.</span></li>
    </ul>],
  ];
  const [i, c, t, body] = steps[step], last = step === steps.length - 1;
  return (
    <div className="scrim center" role="dialog" aria-modal="true" aria-label={t}>
      <div className="sheet welcome">
        <Chip n={i} c={c} /><h2>{t}</h2>{body}
        <div className="welcome-foot">
          <span className="dots">{steps.map((_, n) => <i key={n} className={n === step ? "on" : ""} />)}</span>
          {!last && <button className="btn ghost" onClick={done}>Skip</button>}
          <button className="btn primary" onClick={() => (last ? done() : setStep(step + 1))}>{last ? "Open HomeBase" : "Next"}</button>
        </div>
      </div>
    </div>
  );
}

/* ---------- App shell ---------- */

function Main({ hid }) {
  const [route, go] = useHash();
  const all = useAll(hid), house = useDoc(`households/${hid}`), meals = useMeals(hid);
  const keep = house?.cleanupDays ?? 180;
  useEffect(() => {
    if (!house || !keep) return;
    const cut = Date.now() - keep * 864e5;
    for (const { k } of KINDS) for (const i of all[k]) if (i.done && ((i.doneAt ?? i.createdAt)?.toMillis() ?? Infinity) < cut) deleteDoc(doc(db, `households/${hid}/${k}`, i.id));
  }, [house, keep, all]);
  const count = (k) => (checkable(k) ? open(all[k]).length : all[k].length);
  const Nav = ({ r, n, c, label, n2 }) => (
    <button className={`nav-item ${route === r ? "on" : ""}`} onClick={() => go(r)} aria-current={route === r ? "page" : undefined}>
      <Chip n={n} c={c} s="sm" /><span className="grow">{label}</span>{n2 ? <em>{n2}</em> : null}
    </button>
  );
  const kind = K[route], online = useOnline();
  const [welcome, setWelcome] = useState(() => localStorage.getItem("hb-welcome"));
  return (
    <div className="app">
      {!online && <div className="offline" role="status">Offline. Changes are saved on this device and sync when you're back.</div>}
      {welcome && house && <Welcome house={house} owner={welcome === "owner"} done={() => { localStorage.removeItem("hb-welcome"); setWelcome(null); }} />}
      <aside className="side">
        <div className="brand"><Logo /><b>{house?.name ?? "HomeBase"}</b></div>
        <Nav r="today" n="sun" c="var(--accent)" label="Today" />
        <Nav r="meals" n="meal" c={MEAL_C} label="Meals" />
        <p className="label">Lists</p>
        {KINDS.map((x) => <Nav key={x.k} r={x.k} n={x.i} c={x.c} label={x.t} n2={count(x.k)} />)}
        <span className="grow" />
        <Nav r="home" n="home" c="#8c8377" label="Household" />
      </aside>
      <main className="main">
        {route === "today" && <Today hid={hid} all={all} meals={meals} go={go} />}
        {route === "meals" && <MealsPage hid={hid} meals={meals} />}
        {route === "lists" && <Lists count={count} go={go} />}
        {kind && <Items hid={hid} kind={route} items={all[route]} back={() => go("lists")} />}
        {route === "home" && <Household hid={hid} house={house} />}
      </main>
      <nav className="tabs">
        {[["today", "sun", "Today"], ["meals", "meal", "Meals"], ["lists", "grid", "Lists"], ["home", "home", "Home"]].map(([r, n, t]) => (
          <button key={r} className={route === r || (r === "lists" && kind) ? "on" : ""} onClick={() => go(r)}><Icon n={n} s={22} /><span>{t}</span></button>
        ))}
      </nav>
    </div>
  );
}

const Head = ({ eyebrow, title, back, children }) => (
  <header className="head">
    {back && <button className="icon-btn m-only" onClick={back} aria-label="Back"><Icon n="back" /></button>}
    <div className="grow">{eyebrow && <p className="eyebrow">{eyebrow}</p>}<h1>{title}</h1></div>
    {children && <div className="actions">{children}</div>}
  </header>
);

// Rows created after page load fade in once; existing rows (and re-visits) render instantly.
const BOOT = Date.now(), SEEN = new Set();
const isFresh = (i) => !SEEN.has(i.id) && (SEEN.add(i.id), (i.createdAt?.toMillis?.() ?? Date.now()) > BOOT);

function Row({ hid, kind, i, onOpen }) {
  const overdue = i.date && !i.done && checkable(kind) && i.date.toMillis() < Date.now();
  const meta = [qtyLabel(i), REPEAT[i.every] && `↻ ${REPEAT[i.every]}`, i.date && when(i.date, kind), i.note, i.doneBy ? `✓ ${i.doneBy}` : i.byName && `+ ${i.byName}`].filter(Boolean).join(" · ");
  return (
    <div className={`row ${i.done ? "done" : ""} ${isFresh(i) ? "new" : ""}`}>
      {checkable(kind) && (
        <button className="check" style={{ "--c": K[kind].c }} aria-pressed={i.done} aria-label={i.done ? "Mark not done" : "Mark done"}
          onClick={() => updateDoc(doc(db, `households/${hid}/${kind}`, i.id), complete(i))}><Icon n="tick" s={13} /></button>
      )}
      {kind === "events" && <span className="dot" style={{ background: K.events.c }} />}
      <button className="row-main" onClick={() => onOpen(i)}>
        <span className="title">{i.title}</span>
        {meta && <span className={`meta ${overdue ? "bad" : ""}`}>{meta}</span>}
      </button>
      {i.amount != null && <span className="amt">{money(i.amount)}</span>}
    </div>
  );
}

/* ---------- Today ---------- */

function Today({ hid, all, meals, go }) {
  const h = new Date().getHours(), m = meals[dayKey(new Date())] ?? {};
  const now = Date.now(), week = now + 7 * 864e5;
  const soon = [...all.events, ...open(all.reminders)].filter((i) => i.date && i.date.toMillis() >= now - 36e5 && i.date.toMillis() < week).sort((a, b) => a.date - b.date);
  const unpaid = open(all.bills).reduce((s, i) => s + (i.amount ?? 0), 0);
  const Stat = ({ k, label, value }) => (
    <button className="stat" onClick={() => go(k)}><Chip n={K[k].i} c={K[k].c} s="sm" /><b>{value}</b><span>{label}</span></button>
  );
  const Mini = ({ k }) => {
    const list = open(all[k]);
    return (
      <section className="card span-4">
        <button className="card-head" onClick={() => go(k)}><Chip n={K[k].i} c={K[k].c} s="sm" /><h3>{K[k].t}</h3><span className="muted">{list.length}</span><Icon n="chev" s={16} /></button>
        {list.length ? list.slice(0, 5).map((i) => <Row key={i.id} hid={hid} kind={k} i={i} onOpen={() => go(k)} />) : <p className="empty">All clear</p>}
        {list.length > 5 && <button className="more" onClick={() => go(k)}>{list.length - 5} more</button>}
      </section>
    );
  };
  return (<>
    <Head eyebrow={new Date().toLocaleDateString(undefined, { weekday: "long", month: "long", day: "numeric" })} title={h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"} />
    <div className="stats">
      <Stat k="tasks" label="Open tasks" value={open(all.tasks).length} />
      <Stat k="groceries" label="To buy" value={open(all.groceries).length} />
      <Stat k="bills" label="Unpaid" value={money(unpaid)} />
      <Stat k="events" label="This week" value={soon.length} />
    </div>
    <div className="dash">
      <section className="card span-5">
        <button className="card-head" onClick={() => go("meals")}><Chip n="meal" c={MEAL_C} s="sm" /><h3>Today's meals</h3><span className="muted">Plan week</span><Icon n="chev" s={16} /></button>
        {SLOTS.map((s) => <div key={s} className="kv"><span>{s}</span><b className={m[s] ? "" : "muted"}>{m[s] || "Not planned"}</b></div>)}
      </section>
      <section className="card span-7">
        <div className="card-head"><Chip n="cal" c={K.events.c} s="sm" /><h3>Coming up</h3><span className="muted">7 days</span></div>
        {soon.length ? soon.slice(0, 6).map((i) => {
          const d = i.date.toDate();
          return (
            <button key={i.id} className="agenda" onClick={() => go(all.events.includes(i) ? "events" : "reminders")}>
              <span className="datebox"><small>{d.toLocaleDateString(undefined, { weekday: "short" })}</small><b>{d.getDate()}</b></span>
              <span className="grow"><span className="title">{i.title}</span><span className="meta">{d.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" })}</span></span>
              <span className="dot" style={{ background: all.events.includes(i) ? K.events.c : K.reminders.c }} />
            </button>
          );
        }) : <p className="empty">Nothing scheduled this week</p>}
      </section>
      <Mini k="tasks" /><Mini k="groceries" /><Mini k="bills" />
    </div>
  </>);
}

/* ---------- Meals ---------- */

function MealsPage({ hid, meals }) {
  const [week, setWeek] = useState(0);
  const days = Array.from({ length: 7 }, (_, n) => addDays(week * 7 + n)), today = dayKey(new Date());
  const save = (key, slot, v) => setDoc(doc(db, `households/${hid}/meals/${key}`), { [slot]: v }, { merge: true });
  const fmt = (d) => d.toLocaleDateString(undefined, { month: "short", day: "numeric" });
  return (<>
    <Head eyebrow={`${fmt(days[0])} – ${fmt(days[6])}`} title="Meal plan">
      <div className="seg">{["This week", "Next week"].map((t, n) => <button key={t} aria-selected={week === n} onClick={() => setWeek(n)}>{t}</button>)}</div>
    </Head>
    <div className="card mealgrid">
      <div className="mg-row mg-head"><span />{SLOTS.map((s) => <span key={s}>{s}</span>)}</div>
      {days.map((d) => {
        const key = dayKey(d), m = meals[key] ?? {};
        return (
          <div key={key} className={`mg-row ${key === today ? "today" : ""}`}>
            <div className="mg-day"><small>{d.toLocaleDateString(undefined, { weekday: "short" })}</small><b>{d.getDate()}</b>{key === today && <em>Today</em>}</div>
            {SLOTS.map((s) => (
              <label key={s} className="mg-cell"><span>{s}</span>
                <input key={m[s] ?? ""} defaultValue={m[s] ?? ""} placeholder="Add dish"
                  onBlur={(e) => e.target.value !== (m[s] ?? "") && save(key, s, e.target.value.trim())} onKeyDown={(e) => e.key === "Enter" && e.target.blur()} />
              </label>
            ))}
          </div>
        );
      })}
    </div>
  </>);
}

/* ---------- Lists ---------- */

function Lists({ count, go }) {
  return (<>
    <Head title="Lists" />
    <div className="tiles">
      {KINDS.map((x) => (
        <button key={x.k} className="tile" onClick={() => go(x.k)}><Chip n={x.i} c={x.c} /><b>{count(x.k)}</b><span>{x.t}</span></button>
      ))}
    </div>
  </>);
}

function groupsFor(kind, list) {
  if (kind === "groceries") return Object.keys(AISLES).map((a) => [a, list.filter((i) => (i.aisle ?? guessAisle(i.title)) === a)]).filter(([, v]) => v.length);
  if (!hasDate(kind)) return [["Open", list]];
  const start = new Date().setHours(0, 0, 0, 0), end = start + 864e5, g = { Overdue: [], Today: [], Upcoming: [], "No date": [] };
  for (const i of list) {
    const t = i.date?.toMillis();
    (g[t == null ? "No date" : t < start ? (kind === "events" ? "Past" : "Overdue") : t < end ? "Today" : "Upcoming"] ??= []).push(i);
  }
  return Object.entries(g).filter(([, v]) => v.length);
}

function Items({ hid, kind, items, back }) {
  const [edit, setEdit] = useState(null), [quick, setQuick] = useState(""), [showDone, setShowDone] = useState(false);
  const x = K[kind], col = `households/${hid}/${kind}`;
  const sorted = useMemo(() => [...items].sort((a, b) => (a.date?.toMillis() ?? Infinity) - (b.date?.toMillis() ?? Infinity)), [items]);
  const todo = checkable(kind) ? open(sorted) : sorted, done = sorted.filter((i) => i.done && checkable(kind));
  const fresh = () => ({ title: "", note: "", done: false, createdAt: Timestamp.now(), ...(dateRequired(kind) && { date: Timestamp.now() }) });
  const [toast, setToast] = useState("");
  const add = (data) => {
    // Same grocery already open: bump its quantity instead of adding a duplicate.
    const dup = kind === "groceries" && todo.find((i) => i.title.trim().toLowerCase() === data.title.trim().toLowerCase());
    if (dup) {
      const qty = (dup.qty ?? 1) + 1;
      updateDoc(doc(db, col, dup.id), { qty });
      setToast(`${dup.title} is already on the list. Quantity now ${qty}${dup.unit ? " " + dup.unit : ""}.`); setTimeout(() => setToast(""), 2600);
      return;
    }
    return addDoc(collection(db, col), { ...fresh(), by: auth.currentUser.uid, byName: me(), ...(kind === "groceries" && { aisle: guessAisle(data.title) }), ...data });
  };
  const save = ({ id, ...data }) => (id ? setDoc(doc(db, col, id), data) : add(data));
  const submitQuick = (e) => { e.preventDefault(); if (quick.trim()) add({ title: quick.trim() }); setQuick(""); };
  const unpaid = kind === "bills" && todo.reduce((s, i) => s + (i.amount ?? 0), 0);
  const month = kind === "bills" && items.filter((i) => { const d = i.date?.toDate(), n = new Date(); return d && d.getMonth() === n.getMonth() && d.getFullYear() === n.getFullYear(); }).reduce((s, i) => s + (i.amount ?? 0), 0);
  // Most-bought groceries (by items in the cart) that aren't already on the list.
  const have = new Set(todo.map((i) => i.title.toLowerCase())), tally = {};
  if (kind === "groceries") for (const i of done) if (!have.has(i.title.toLowerCase())) tally[i.title] = (tally[i.title] ?? 0) + 1;
  const suggest = Object.keys(tally).sort((a, b) => tally[b] - tally[a]).slice(0, 5);
  const list = (l) => <div className="card list">{l.map((i) => <Row key={i.id} hid={hid} kind={kind} i={i} onOpen={setEdit} />)}</div>;
  return (<>
    <Head back={back} eyebrow={checkable(kind) ? `${todo.length} open` : `${items.length} total`} title={x.t}>
      {kind === "groceries" && done.length > 0 && <button className="btn ghost" onClick={() => done.forEach((i) => deleteDoc(doc(db, col, i.id)))}>Clear bought</button>}
      <button className="btn primary" onClick={() => setEdit(fresh())}><Icon n="plus" s={18} /><span className="d-only">New {x.one}</span></button>
    </Head>
    {(unpaid > 0 || month > 0) && <div className="banner" style={{ "--c": x.c }}><span>Unpaid total</span><b>{money(unpaid)}</b><small>This month {money(month)}</small></div>}
    {toast && <div className="offline" role="status">{toast}</div>}
    {suggest.length > 0 && <div className="suggest">{suggest.map((t) => <button key={t} className="btn" onClick={() => add({ title: t })}>{t} again?</button>)}</div>}
    {!isNote(kind) && (
      <form className="quick" onSubmit={submitQuick}>
        <span className="quick-plus" style={{ color: x.c }}><Icon n="plus" s={18} /></span>
        <input placeholder={`Add ${x.one}${dateRequired(kind) ? " for now" : ""}…`} value={quick} onChange={(e) => setQuick(e.target.value)} aria-label={`Quick add ${x.one}`} />
      </form>
    )}
    {isNote(kind) ? (
      <div className="notes">{[...items].reverse().map((n) => (
        <button key={n.id} className="card note" onClick={() => setEdit(n)}><h3>{n.title}</h3>{n.note && <p>{n.note}</p>}<small>{n.createdAt?.toDate().toLocaleDateString(undefined, { month: "short", day: "numeric" })}</small></button>
      ))}</div>
    ) : groupsFor(kind, todo).map(([label, l]) => <section key={label} className="group"><h2 className="label">{label}<span>{l.length}</span></h2>{list(l)}</section>)}
    {!items.length && <div className="empty-state"><Chip n={x.i} c={x.c} /><h3>No {x.t.toLowerCase()} yet</h3><p className="muted">Add your first {x.one} to share it with the household.</p></div>}
    {done.length > 0 && (<section className="group">
      <button className="label toggle" onClick={() => setShowDone(!showDone)} aria-expanded={showDone}>{kind === "groceries" ? "In cart" : "Completed"}<span>{done.length}</span><Icon n="chev" s={14} /></button>
      {showDone && list(done)}
    </section>)}
    {edit && <Editor kind={kind} item={edit} close={() => setEdit(null)} save={save} remove={edit.id && (() => deleteDoc(doc(db, col, edit.id)))} />}
  </>);
}

function Editor({ kind, item, close, save, remove }) {
  const [it, setIt] = useState(item), [out, setOut] = useState(false);
  const set = (k, v) => setIt((x) => ({ ...x, [k]: v }));
  const done = () => { setOut(true); setTimeout(close, 170); };
  useEffect(() => { const f = (e) => e.key === "Escape" && done(); addEventListener("keydown", f); return () => removeEventListener("keydown", f); }, []);
  const submit = (e) => { e.preventDefault(); if (it.title.trim()) { save({ ...it, title: it.title.trim() }); done(); } };
  return (
    <div className={`scrim ${out ? "out" : ""}`} onClick={done}>
      <form className="drawer" onClick={(e) => e.stopPropagation()} onSubmit={submit} role="dialog" aria-modal="true" aria-label={`${item.id ? "Edit" : "New"} ${K[kind].one}`}>
        <header><Chip n={K[kind].i} c={K[kind].c} s="sm" /><h2 className="grow">{item.id ? "Edit" : "New"} {K[kind].one}</h2>
          <button type="button" className="icon-btn" onClick={done} aria-label="Close"><Icon n="x" /></button></header>
        <input className="title-input" autoFocus placeholder="Title" value={it.title} onChange={(e) => set("title", e.target.value)} aria-label="Title" />
        {hasDate(kind) && <label className="field"><span>{kind === "bills" ? "Due" : kind === "events" ? "Starts" : "Date"}</span>
          <input type="datetime-local" value={toLocalInput(it.date)} required={dateRequired(kind)} onChange={(e) => set("date", e.target.value ? Timestamp.fromDate(new Date(e.target.value)) : null)} /></label>}
        {repeats(kind) && <label className="field"><span>Repeat</span><select value={it.every ?? ""} onChange={(e) => setIt((x) => ({ ...x, every: e.target.value || null, date: x.date ?? (e.target.value ? Timestamp.now() : null) }))}><option value="">Never</option>{Object.entries(REPEAT).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>}
        {kind === "groceries" && <label className="field"><span>Aisle</span><select value={it.aisle ?? guessAisle(it.title)} onChange={(e) => set("aisle", e.target.value)}>{Object.keys(AISLES).map((a) => <option key={a}>{a}</option>)}</select></label>}
        {kind === "groceries" && <label className="field"><span>Quantity</span><div className="qty"><input type="number" min="0" step="any" inputMode="decimal" value={it.qty ?? 1} onChange={(e) => set("qty", e.target.value === "" ? null : Number(e.target.value))} />
          <select value={it.unit ?? ""} onChange={(e) => set("unit", e.target.value || null)} aria-label="Unit">{UNITS.map((u) => <option key={u} value={u}>{u || "items"}</option>)}</select></div></label>}
        {kind === "bills" && <label className="field"><span>Amount</span><input type="number" step="0.01" inputMode="decimal" placeholder="0.00" value={it.amount ?? ""} onChange={(e) => set("amount", e.target.value === "" ? null : Number(e.target.value))} /></label>}
        <label className="field grow-field"><span>{isNote(kind) ? "Note" : "Notes"}</span><textarea rows={isNote(kind) ? 12 : 4} value={it.note} onChange={(e) => set("note", e.target.value)} /></label>
        <footer>
          {remove && <button type="button" className="btn ghost danger" onClick={() => { remove(); done(); }}><Icon n="trash" s={18} />Delete</button>}
          <span className="grow" />
          <button type="button" className="btn ghost" onClick={done}>Cancel</button>
          <button className="btn primary" disabled={!it.title.trim()}>Save</button>
        </footer>
      </form>
    </div>
  );
}

/* ---------- Household ---------- */

function Household({ hid, house }) {
  const [copied, setCopied] = useState(false);
  if (!house) return null;
  const text = `Join our HomeBase household with code ${house.joinCode}`;
  const copy = () => navigator.clipboard.writeText(house.joinCode).then(() => { setCopied(true); setTimeout(() => setCopied(false), 1600); });
  return (<>
    <Head eyebrow={`${house.members.length} member${house.members.length === 1 ? "" : "s"}`} title={house.name} />
    <div className="dash">
      <section className="card span-7 invite">
        <p className="eyebrow">Invite someone</p>
        <div className="code">{house.joinCode}</div>
        <p className="muted">They enter this code in HomeBase, then you'll get a 6-digit verification code by email to confirm it's them.</p>
        <div className="actions">
          <button className="btn" onClick={copy}><Icon n={copied ? "tick" : "copy"} s={18} />{copied ? "Copied" : "Copy code"}</button>
          {navigator.share && <button className="btn" onClick={() => navigator.share({ text })}><Icon n="share" s={18} />Share</button>}
        </div>
      </section>
      <section className="card span-5">
        <div className="kv"><span>Owner</span><b>{house.ownerEmail}</b></div>
        <div className="kv"><span>Signed in as</span><b>{auth.currentUser.email}</b></div>
        <div className="kv"><span>Members</span><b>{house.members.length}</b></div>
        <label className="kv"><span>Delete completed items after</span><select value={house.cleanupDays ?? 180} onChange={(e) => updateDoc(doc(db, `households/${hid}`), { cleanupDays: Number(e.target.value) })}>{CLEANUP.map(([d, t]) => <option key={d} value={d}>{t}</option>)}</select></label>
        <button className="btn ghost danger full" onClick={() => signOut(auth)}><Icon n="out" s={18} />Sign out</button>
      </section>
    </div>
  </>);
}
