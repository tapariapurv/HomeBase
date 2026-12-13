// HomeBase backend on Google Apps Script (free, replaces Cloud Functions).
// doPost: join a household by code + OTP emailed to the owner. tick (every 5 min): push for new items and due reminders/events.
// Runs as the project owner, so Firestore REST calls bypass security rules.

const P = 'homebase-hh-f9bcf8';
const KEY = 'AIzaSyA7id0rpl-hpRIIOAFT4OFcDOsz2wQNaY0'; // public web API key, used only to verify ID tokens
const ROOT = `projects/${P}/databases/(default)/documents`;
const FS = `https://firestore.googleapis.com/v1/${ROOT}`;
const LABEL = { tasks: 'Tasks', reminders: 'Reminders', groceries: 'Groceries', notes: 'Notes', bills: 'Bills', events: 'Calendar', vault: 'Home info' };
const DIGEST_HOUR_UTC = 13; // daily push digest, ~8-9am US Eastern

function req(method, body) {
  const o = { method: method || 'get', contentType: 'application/json', muteHttpExceptions: true,
    headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken(), 'x-goog-user-project': P } };
  if (body) o.payload = JSON.stringify(body);
  return o;
}
function parse(r) {
  const t = r.getContentText(), j = t ? JSON.parse(t) : {};
  if (r.getResponseCode() >= 300) throw new Error(j.error ? j.error.message : t);
  return j;
}
const call = (url, method, body) => parse(UrlFetchApp.fetch(url, req(method, body)));

// Firestore value <-> JS
function val(v) {
  if (!v) return null;
  if ('stringValue' in v) return v.stringValue;
  if ('booleanValue' in v) return v.booleanValue;
  if ('integerValue' in v) return Number(v.integerValue);
  if ('doubleValue' in v) return v.doubleValue;
  if ('timestampValue' in v) return new Date(v.timestampValue);
  if ('arrayValue' in v) return (v.arrayValue.values || []).map(val);
  return null;
}
const fields = (doc) => Object.fromEntries(Object.entries(doc.fields || {}).map(([k, v]) => [k, val(v)]));
const str = (s) => ({ stringValue: s });

// ---- Join by code + OTP

function doPost(e) {
  let out;
  try {
    const b = JSON.parse(e.postData.contents);
    const user = parse(UrlFetchApp.fetch(`https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=${KEY}`,
      { method: 'post', contentType: 'application/json', payload: JSON.stringify({ idToken: b.idToken }), muteHttpExceptions: true })).users[0];
    const hh = findHousehold(String(b.code || '').trim().toUpperCase());
    out = b.action === 'confirmJoin' ? confirmJoin(user, hh, String(b.otp || '')) : requestJoin(user, hh);
  } catch (err) { out = { error: err.message }; }
  return ContentService.createTextOutput(JSON.stringify(out)).setMimeType(ContentService.MimeType.JSON);
}

function findHousehold(code) {
  const rows = call(`${FS}:runQuery`, 'post', { structuredQuery: {
    from: [{ collectionId: 'households' }], limit: 1,
    where: { fieldFilter: { field: { fieldPath: 'joinCode' }, op: 'EQUAL', value: str(code) } } } });
  if (!rows[0] || !rows[0].document) throw new Error('No household with that code.');
  return { ...fields(rows[0].document), path: rows[0].document.name };
}

const hash = (s) => Utilities.base64Encode(Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, s));

function requestJoin(user, hh) {
  if (hh.members.includes(user.localId)) throw new Error('Already a member.');
  const otp = String(Math.floor(100000 + Math.random() * 900000));
  call(`https://firestore.googleapis.com/v1/${hh.path}/joinRequests/${user.localId}`, 'patch', { fields: {
    hash: str(hash(otp)), attempts: { integerValue: 0 }, expires: { timestampValue: new Date(Date.now() + 10 * 60e3).toISOString() } } });
  MailApp.sendEmail(hh.ownerEmail, `HomeBase join code: ${otp}`,
    `${user.email} wants to join "${hh.name}".\n\nIf that's someone in your home, give them this code: ${otp}\nIt expires in 10 minutes. Ignore this email otherwise.`);
  return { ok: true };
}

function confirmJoin(user, hh, otp) {
  const reqName = `${hh.path}/joinRequests/${user.localId}`;
  const r = fields(call(`https://firestore.googleapis.com/v1/${reqName}`));
  if (r.expires < new Date() || r.attempts >= 5) throw new Error('Code expired. Request a new one.');
  if (r.hash !== hash(otp)) {
    call(`${FS}:commit`, 'post', { writes: [{ transform: { document: reqName, fieldTransforms: [{ fieldPath: 'attempts', increment: { integerValue: 1 } }] } }] });
    throw new Error('Wrong code.');
  }
  call(`${FS}:commit`, 'post', { writes: [
    { transform: { document: hh.path, fieldTransforms: [{ fieldPath: 'members', appendMissingElements: { values: [str(user.localId)] } }] } },
    { update: { name: `${ROOT}/users/${user.localId}`, fields: { householdId: str(hh.path.split('/').pop()) } }, updateMask: { fieldPaths: ['householdId'] } },
    { delete: reqName },
  ] });
  return { ok: true };
}

// ---- Push (FCM HTTP v1). Polls Firestore for what changed since the last tick: no extra writes, no Blaze plan.

function tick() {
  const props = PropertiesService.getScriptProperties();
  const now = new Date(), last = new Date(Number(props.getProperty('last')) || now - 5 * 60e3);
  const range = (field, from, to) => ({ compositeFilter: { op: 'AND', filters: [
    { fieldFilter: { field: { fieldPath: field }, op: 'GREATER_THAN', value: { timestampValue: from.toISOString() } } },
    { fieldFilter: { field: { fieldPath: field }, op: 'LESS_THAN_OR_EQUAL', value: { timestampValue: to.toISOString() } } } ] } });
  const q = (col, field, ahead = 0, from = last, limit = 50) => Object.assign({ url: `${FS}:runQuery` }, req('post', { structuredQuery: {
    from: [{ collectionId: col, allDescendants: true }], where: range(field, new Date(+from + ahead), new Date(+now + ahead)), limit } }));
  const BILL_AHEAD = 3 * 864e5; // bills ping 3 days before they're due
  const digest = now.getUTCHours() === DIGEST_HOUR_UTC && props.getProperty('digest') !== now.toISOString().slice(0, 10);
  const jobs = Object.keys(LABEL).map((k) => ['new', k, q(k, 'createdAt')])
    .concat(['reminders', 'events'].map((k) => ['due', k, q(k, 'date')]))
    .concat([['bill', 'bills', q('bills', 'date', BILL_AHEAD)]])
    .concat(digest ? Object.keys(LABEL).map((k) => ['day', k, q(k, 'createdAt', 0, new Date(now - 864e5), 500)]) : []);
  const res = UrlFetchApp.fetchAll(jobs.map((j) => j[2]));
  const cache = {}, day = {};
  res.forEach((r, i) => {
    const [type, k] = jobs[i];
    parse(r).filter((x) => x.document).forEach(({ document: d }) => {
      const f = fields(d), hid = d.name.split('/')[6];
      if (type !== 'new' && type !== 'day' && f.done) return;
      if (type === 'day') { (day[hid] = day[hid] || {})[k] = (day[hid][k] || 0) + 1; return; }
      if (type === 'new') notify(cache, hid, `New in ${LABEL[k]}`, f.title, f.by);
      else if (type === 'bill') notify(cache, hid, 'Bill due in 3 days', f.amount != null ? `${f.title} · ${f.amount.toFixed(2)}` : f.title);
      else notify(cache, hid, k === 'reminders' ? 'Reminder' : 'Starting now', f.title);
    });
  });
  // Daily digest: push only. Email is reserved for account verification.
  Object.entries(day).forEach(([hid, c]) => notify(cache, hid, 'Your HomeBase day',
    'Added in the last 24 hours: ' + Object.entries(c).map(([k, n]) => `${n} ${LABEL[k].toLowerCase()}`).join(', ')));
  if (digest) props.setProperty('digest', now.toISOString().slice(0, 10));
  props.setProperty('last', String(now.getTime()));
}

function notify(cache, hid, title, body, exceptUid) {
  if (!cache[hid]) {
    const members = fields(call(`${FS}/households/${hid}`)).members || [];
    const got = members.length ? call(`${FS}:batchGet`, 'post', { documents: members.map((u) => `${ROOT}/users/${u}`) }) : [];
    cache[hid] = got.filter((g) => g.found).map((g) => ({ uid: g.found.name.split('/').pop(), tokens: fields(g.found).fcmTokens || [] }));
  }
  cache[hid].filter((m) => m.uid !== exceptUid).forEach((m) => m.tokens.forEach((token) => {
    const r = UrlFetchApp.fetch(`https://fcm.googleapis.com/v1/projects/${P}/messages:send`, req('post', { message: {
      token, notification: { title, body }, apns: { payload: { aps: { sound: 'default' } } } } }));
    if (r.getResponseCode() === 404) { // token no longer registered
      call(`${FS}:commit`, 'post', { writes: [{ transform: { document: `${ROOT}/users/${m.uid}`,
        fieldTransforms: [{ fieldPath: 'fcmTokens', removeAllFromArray: { values: [str(token)] } }] } }] });
    }
  }));
}

// Run once from the editor: grants permissions and installs the 5-minute trigger.
function setup() {
  ScriptApp.getProjectTriggers().forEach((t) => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('tick').timeBased().everyMinutes(5).create();
  tick();
}
