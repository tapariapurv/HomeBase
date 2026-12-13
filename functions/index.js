// Join flow: joiner enters household code -> requestJoin emails a 6-digit OTP to the owner
// (via the Firestore "Trigger Email" extension's `mail` collection) -> joiner enters OTP -> confirmJoin.
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const admin = require("firebase-admin");
const crypto = require("crypto");
admin.initializeApp();
const db = admin.firestore();
const hash = (s) => crypto.createHash("sha256").update(s).digest("hex");

function authed(req) {
  if (!req.auth) throw new HttpsError("unauthenticated", "Sign in first.");
  return req.auth;
}

async function findHousehold(code) {
  const q = await db.collection("households")
    .where("joinCode", "==", String(code || "").toUpperCase().trim()).limit(1).get();
  if (q.empty) throw new HttpsError("not-found", "No household with that code.");
  return q.docs[0];
}

exports.requestJoin = onCall(async (req) => {
  const auth = authed(req);
  const hh = await findHousehold(req.data.code);
  if (hh.get("members").includes(auth.uid)) return { ok: true };
  const otp = crypto.randomInt(0, 1e6).toString().padStart(6, "0");
  await hh.ref.collection("joinRequests").doc(auth.uid).set({
    otp: hash(otp), expires: Date.now() + 10 * 60e3, attempts: 0, email: auth.token.email || "",
  });
  await db.collection("mail").add({
    to: hh.get("ownerEmail"),
    message: {
      subject: `HomeBase: ${auth.token.email || "someone"} wants to join ${hh.get("name")}`,
      text: `${auth.token.email || "Someone"} asked to join your household "${hh.get("name")}".\n\n` +
        `If you trust them, give them this code: ${otp}\n\nIt expires in 10 minutes. Ignore this email otherwise.`,
    },
  });
  return { ok: true };
});

exports.confirmJoin = onCall(async (req) => {
  const auth = authed(req);
  const hh = await findHousehold(req.data.code);
  const ref = hh.ref.collection("joinRequests").doc(auth.uid);
  return db.runTransaction(async (t) => {
    const r = await t.get(ref);
    if (!r.exists || r.get("expires") < Date.now() || r.get("attempts") >= 5) {
      throw new HttpsError("failed-precondition", "Code expired. Request a new one.");
    }
    if (r.get("otp") !== hash(String(req.data.otp || "").trim())) {
      t.update(ref, { attempts: r.get("attempts") + 1 }); // committed, so attempts are capped
      return { ok: false };
    }
    t.delete(ref);
    t.update(hh.ref, { members: admin.firestore.FieldValue.arrayUnion(auth.uid) });
    t.set(db.collection("users").doc(auth.uid), { householdId: hh.id }, { merge: true });
    return { ok: true };
  });
});

// ---- Push notifications (FCM). Tokens: users/{uid}.fcmTokens (written by each app).
const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const LABEL = { tasks: "Tasks", reminders: "Reminders", groceries: "Groceries", notes: "Notes", bills: "Bills", events: "Calendar" };

async function notify(hid, title, body, exceptUid) {
  const hh = await db.doc(`households/${hid}`).get();
  const uids = (hh.get("members") || []).filter((u) => u !== exceptUid);
  if (!uids.length) return;
  const users = await db.getAll(...uids.map((u) => db.doc(`users/${u}`)));
  const tokens = users.flatMap((u) => u.get("fcmTokens") || []);
  if (!tokens.length) return;
  const res = await admin.messaging().sendEachForMulticast({
    tokens, notification: { title, body }, apns: { payload: { aps: { sound: "default" } } },
  });
  const dead = tokens.filter((_, i) => /not-registered|invalid-registration/.test(res.responses[i].error?.code || ""));
  if (dead.length) {
    await Promise.all(users.map((u) => u.ref.update({ fcmTokens: admin.firestore.FieldValue.arrayRemove(...dead) })));
  }
}

// Tell the rest of the household when someone adds something.
exports.onItemCreated = onDocumentCreated("households/{hid}/{col}/{doc}", async (e) => {
  const { hid, col } = e.params;
  if (!LABEL[col] || !e.data) return;
  const d = e.data.data();
  await notify(hid, `New in ${LABEL[col]}`, d.title, d.by);
});

// Fire reminders/events when due, to every member's devices.
exports.dueAlerts = onSchedule("every 1 minutes", async () => {
  const now = admin.firestore.Timestamp.now();
  const from = admin.firestore.Timestamp.fromMillis(now.toMillis() - 5 * 60e3);
  for (const col of ["reminders", "events"]) {
    const q = await db.collectionGroup(col).where("date", ">", from).where("date", "<=", now).get();
    for (const doc of q.docs) {
      if (doc.get("alerted") || doc.get("done")) continue;
      await doc.ref.update({ alerted: true });
      await notify(doc.ref.parent.parent.id, col === "reminders" ? "Reminder" : "Starting now", doc.get("title"));
    }
  }
});
