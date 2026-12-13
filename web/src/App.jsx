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
const KINDS = [
  ["tasks", "Tasks", "✓"], ["reminders", "Reminders", "🔔"], ["groceries", "Groceries", "🛒"],
  ["notes", "Notes", "📝"], ["bills", "Bills", "💳"], ["events", "Calendar", "📅"],
];
const hasDate = (k) => k !== "notes" && k !== "groceries";
const dateRequired = (k) => ["reminders", "events", "bills"].includes(k);
const checkable = (k) => k !== "notes" && k !== "events";
const dayKey = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
const addDays = (n) => { const d = new Date(); d.setDate(d.getDate() + n); return d; };
const money = (n) => new Intl.NumberFormat(undefined, { style: "currency", currency: "USD" }).format(n);
const when = (ts) => ts?.toDate().toLocaleString(undefined, { weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
const toLocalInput = (ts) => { if (!ts) return ""; const d = ts.toDate(); return new Date(d - d.getTimezoneOffset() * 6e4).toISOString().slice(0, 16); };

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
  for (const [k] of KINDS) out[k] = useCol(`households/${hid}/${k}`); // eslint-disable-line react-hooks/rules-of-hooks
  return out;
}

export default function App() {
  const [user, setUser] = useState(undefined);
  useEffect(() => onAuthStateChanged(auth, setUser), []);
  const profile = useDoc(user ? `users/${user.uid}` : null);
  const hid = profile?.householdId;
  useEffect(() => { if (hid) enablePush(user.uid); }, [hid, user]);
  if (user === undefined || (user && profile === undefined)) return <div className="center muted">Loading…</div>;
  if (!user) return <Auth />;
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

function Auth() {
  const [email, setEmail] = useState(""), [pw, setPw] = useState(""), [err, setErr] = useState("");
  const run = (f) => f().catch((e) => setErr(e.message.replace("Firebase: ", "")));
  return (
    <div className="center"><form className="card auth" onSubmit={(e) => { e.preventDefault(); run(() => signInWithEmailAndPassword(auth, email, pw)); }}>
      <h1>🏠 HomeBase</h1><p className="muted">Your household, in sync.</p>
      <input type="email" placeholder="Email" value={email} onChange={(e) => setEmail(e.target.value)} required autoFocus />
      <input type="password" placeholder="Password" value={pw} onChange={(e) => setPw(e.target.value)} required minLength={6} />
      {err && <p className="err">{err}</p>}
      <button className="primary">Sign in</button>
      <button type="button" onClick={() => run(() => createUserWithEmailAndPassword(auth, email, pw))}>Create account</button>
      <button type="button" className="link" onClick={() => run(() => sendPasswordResetEmail(auth, email).then(() => setErr("Reset email sent.")))}>Forgot password?</button>
    </form></div>
  );
}

function Onboarding({ user }) {
  const [name, setName] = useState("Our Home"), [code, setCode] = useState(""), [otp, setOtp] = useState("");
  const [sent, setSent] = useState(false), [err, setErr] = useState(""), [busy, setBusy] = useState(false);
  const run = async (f) => { setBusy(true); setErr(""); try { await f(); } catch (e) { setErr(e.message); } setBusy(false); };
  const create = () => run(async () => {
    const A = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789", joinCode = Array.from({ length: 8 }, () => A[Math.floor(Math.random() * A.length)]).join("");
    const ref = doc(collection(db, "households")), b = writeBatch(db);
    b.set(ref, { name, ownerUid: user.uid, ownerEmail: user.email, joinCode, members: [user.uid] });
    b.set(doc(db, "users", user.uid), { householdId: ref.id });
    await b.commit();
  });
  const request = () => run(async () => { await backend({ action: "requestJoin", code: code.trim().toUpperCase() }); setSent(true); });
  const confirm = () => run(async () => { await backend({ action: "confirmJoin", code: code.trim().toUpperCase(), otp }); });
  return (
    <div className="center"><div className="card auth">
      <h1>Set up your home</h1>
      <h3>Start a new household</h3>
      <input value={name} onChange={(e) => setName(e.target.value)} />
      <button className="primary" disabled={busy} onClick={create}>Create household</button>
      <h3>Or join one</h3>
      <input placeholder="Join code" value={code} onChange={(e) => setCode(e.target.value)} />
      {!sent ? <button disabled={busy || code.length < 6} onClick={request}>Send code to owner</button> : <>
        <p className="muted">We emailed a 6-digit code to the household owner.</p>
        <input placeholder="6-digit code" inputMode="numeric" maxLength={6} value={otp} onChange={(e) => setOtp(e.target.value)} />
        <button className="primary" disabled={busy || otp.length !== 6} onClick={confirm}>Join</button>
      </>}
      {err && <p className="err">{err}</p>}
      <button className="link" onClick={() => signOut(auth)}>Sign out ({user.email})</button>
    </div></div>
  );
}

function Main({ hid }) {
  const [tab, setTab] = useState(location.hash.slice(1) || "today");
  useEffect(() => { location.hash = tab; }, [tab]);
  const all = useAll(hid), house = useDoc(`households/${hid}`);
  const nav = [["today", "Today", "☀️"], ["meals", "Meals", "🍽"], ...KINDS, ["home", "Household", "⚙️"]];
  return (
    <div className="shell">
      <nav>
        <h2>🏠 {house?.name ?? "HomeBase"}</h2>
        {nav.map(([k, t, i]) => (
          <button key={k} className={tab === k ? "on" : ""} onClick={() => setTab(k)}>
            <span>{i}</span>{t}{all[k] && checkable(k) && <em>{all[k].filter((x) => !x.done).length || ""}</em>}
          </button>
        ))}
      </nav>
      <main>
        {tab === "today" && <Today hid={hid} all={all} go={setTab} />}
        {tab === "meals" && <Meals hid={hid} />}
        {all[tab] && <Items hid={hid} kind={tab} items={all[tab]} />}
        {tab === "home" && <Household house={house} />}
      </main>
    </div>
  );
}

function useMeals(hid) {
  const [m, setM] = useState({});
  useEffect(() => onSnapshot(collection(db, `households/${hid}/meals`), (s) => setM(Object.fromEntries(s.docs.map((d) => [d.id, d.data()])))), [hid]);
  return m;
}

function Today({ hid, all, go }) {
  const meals = useMeals(hid), t = meals[dayKey(new Date())] ?? {};
  const now = Date.now(), week = now + 7 * 864e5;
  const soon = [...all.events, ...all.reminders].filter((i) => !i.done && i.date && i.date.toMillis() >= now - 36e5 && i.date.toMillis() < week).sort((a, b) => a.date - b.date);
  const open = (k) => all[k].filter((i) => !i.done);
  const Section = ({ k, render }) => open(k).length > 0 && (
    <section className="card"><h3 onClick={() => go(k)}>{KINDS.find((x) => x[0] === k)[1]} <span className="muted">{open(k).length}</span></h3>
      {open(k).slice(0, 6).map((i) => <div key={i.id} className="row">{render(i)}</div>)}</section>
  );
  return (<>
    <h1>{new Date().toLocaleDateString(undefined, { weekday: "long", month: "long", day: "numeric" })}</h1>
    <div className="grid">
      <section className="card" onClick={() => go("meals")}><h3>Meals today</h3>
        {["breakfast", "lunch", "dinner"].map((s) => <div key={s} className="row"><span className="muted cap">{s}</span><b>{t[s] || "—"}</b></div>)}
      </section>
      {soon.length > 0 && <section className="card"><h3>Coming up</h3>{soon.slice(0, 6).map((i) => <div key={i.id} className="row"><span>{i.title}</span><span className="muted">{when(i.date)}</span></div>)}</section>}
      <Section k="tasks" render={(i) => <span>{i.title}</span>} />
      <Section k="bills" render={(i) => <><span>{i.title}</span><span>{i.amount != null && money(i.amount)}</span></>} />
      <Section k="groceries" render={(i) => <span>{i.title}</span>} />
    </div>
  </>);
}

function Meals({ hid }) {
  const meals = useMeals(hid);
  const save = (key, slot, v) => setDoc(doc(db, `households/${hid}/meals/${key}`), { [slot]: v }, { merge: true });
  return (<>
    <h1>Meals</h1>
    <div className="meals">
      {Array.from({ length: 14 }, (_, n) => addDays(n)).map((d) => {
        const key = dayKey(d), m = meals[key] ?? {};
        return (
          <section key={key} className="card">
            <h3>{n0(d)}</h3>
            {["breakfast", "lunch", "dinner"].map((s) => (
              <label key={s} className="row"><span className="muted cap">{s}</span>
                <input key={m[s] ?? ""} defaultValue={m[s] ?? ""} placeholder="—" onBlur={(e) => e.target.value !== (m[s] ?? "") && save(key, s, e.target.value)} onKeyDown={(e) => e.key === "Enter" && e.target.blur()} />
              </label>
            ))}
          </section>
        );
      })}
    </div>
  </>);
}
const n0 = (d) => (dayKey(d) === dayKey(new Date()) ? "Today" : dayKey(d) === dayKey(addDays(1)) ? "Tomorrow" : d.toLocaleDateString(undefined, { weekday: "long", month: "short", day: "numeric" }));

function Items({ hid, kind, items }) {
  const [edit, setEdit] = useState(null), [quick, setQuick] = useState("");
  const col = `households/${hid}/${kind}`, title = KINDS.find((k) => k[0] === kind)[1];
  const sorted = useMemo(() => [...items].sort((a, b) => (a.done - b.done) || ((a.date?.toMillis() ?? 0) - (b.date?.toMillis() ?? 0))), [items]);
  const add = (data) => addDoc(collection(db, col), { title: "", note: "", done: false, createdAt: Timestamp.now(), by: auth.currentUser.uid, ...data });
  const save = (it) => {
    const { id, ...data } = it;
    return id ? setDoc(doc(db, col, id), data) : add(data);
  };
  const submitQuick = (e) => { e.preventDefault(); if (quick.trim()) add({ title: quick.trim(), ...(dateRequired(kind) && { date: Timestamp.now() }) }); setQuick(""); };
  const total = kind === "bills" && items.filter((i) => !i.done).reduce((s, i) => s + (i.amount ?? 0), 0);
  return (<>
    <header className="bar">
      <h1>{title}</h1>
      {kind === "groceries" && items.some((i) => i.done) && <button onClick={() => items.filter((i) => i.done).forEach((i) => deleteDoc(doc(db, col, i.id)))}>Clear bought</button>}
      <button className="primary" onClick={() => setEdit({ title: "", note: "", done: false, createdAt: Timestamp.now(), ...(dateRequired(kind) && { date: Timestamp.now() }) })}>+ Add</button>
    </header>
    {total ? <p className="muted">Unpaid: <b>{money(total)}</b></p> : null}
    <form onSubmit={submitQuick}><input className="quick" placeholder={`Quick add to ${title.toLowerCase()}…`} value={quick} onChange={(e) => setQuick(e.target.value)} /></form>
    <div className="card list">
      {!sorted.length && <p className="muted center-text">Nothing here yet.</p>}
      {sorted.map((i) => (
        <div key={i.id} className={`row item ${i.done ? "done" : ""}`}>
          {checkable(kind) && <input type="checkbox" checked={i.done} onChange={() => updateDoc(doc(db, col, i.id), { done: !i.done })} />}
          <div className="grow" onClick={() => setEdit(i)}>
            <div>{i.title}</div>
            {(i.note || i.date) && <small className="muted">{[i.date && when(i.date), i.note].filter(Boolean).join(" · ")}</small>}
          </div>
          {i.amount != null && <b>{money(i.amount)}</b>}
        </div>
      ))}
    </div>
    {edit && <Editor kind={kind} item={edit} close={() => setEdit(null)} save={save} remove={edit.id && (() => deleteDoc(doc(db, col, edit.id)))} />}
  </>);
}

function Editor({ kind, item, close, save, remove }) {
  const [it, setIt] = useState(item);
  const set = (k, v) => setIt((x) => ({ ...x, [k]: v }));
  const submit = (e) => { e.preventDefault(); if (it.title.trim()) { save(it); close(); } };
  return (
    <div className="scrim" onClick={close} onKeyDown={(e) => e.key === "Escape" && close()}>
      <form className="card sheet" onClick={(e) => e.stopPropagation()} onSubmit={submit}>
        <h3>{item.id ? "Edit" : "New"}</h3>
        <input autoFocus placeholder="Title" value={it.title} onChange={(e) => set("title", e.target.value)} />
        {hasDate(kind) && <input type="datetime-local" value={toLocalInput(it.date)} required={dateRequired(kind)}
          onChange={(e) => set("date", e.target.value ? Timestamp.fromDate(new Date(e.target.value)) : null)} />}
        {kind === "bills" && <input type="number" step="0.01" placeholder="Amount" value={it.amount ?? ""} onChange={(e) => set("amount", e.target.value === "" ? null : Number(e.target.value))} />}
        <textarea placeholder="Notes" rows={kind === "notes" ? 10 : 3} value={it.note} onChange={(e) => set("note", e.target.value)} />
        <div className="bar">
          {remove && <button type="button" className="danger" onClick={() => { remove(); close(); }}>Delete</button>}
          <span className="grow" />
          <button type="button" onClick={close}>Cancel</button>
          <button className="primary">Save</button>
        </div>
      </form>
    </div>
  );
}

function Household({ house }) {
  if (!house) return null;
  return (<>
    <h1>Household</h1>
    <section className="card">
      <div className="row"><span className="muted">Name</span><b>{house.name}</b></div>
      <div className="row"><span className="muted">Owner</span><span>{house.ownerEmail}</span></div>
      <div className="row"><span className="muted">Members</span><span>{house.members.length}</span></div>
      <div className="row"><span className="muted">Join code</span><code>{house.joinCode}</code>
        <button onClick={() => navigator.clipboard.writeText(house.joinCode)}>Copy</button></div>
      <p className="muted">Share the code. New members get verified by a one-time code sent to the owner's email.</p>
    </section>
    <button onClick={() => signOut(auth)}>Sign out ({auth.currentUser.email})</button>
  </>);
}
