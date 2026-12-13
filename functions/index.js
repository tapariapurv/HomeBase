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
