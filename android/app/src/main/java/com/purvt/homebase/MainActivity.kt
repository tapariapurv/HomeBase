package com.purvt.homebase

import android.Manifest
import android.content.Context
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.glance.appwidget.updateAll
import com.google.firebase.Timestamp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.SetOptions
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import java.text.DateFormat
import java.text.NumberFormat
import java.text.SimpleDateFormat
import java.util.*

// Same Firestore model as iOS/web: households/{hid}/{kind}/{id}, households/{hid}/meals/{yyyy-MM-dd}.

enum class Kind(val title: String, val emoji: String) {
    tasks("Tasks", "✓"), reminders("Reminders", "🔔"), groceries("Groceries", "🛒"),
    notes("Notes", "📝"), bills("Bills", "💳"), events("Calendar", "📅");
    val hasDate get() = this != notes && this != groceries
    val dateRequired get() = this == reminders || this == events || this == bills
    val checkable get() = this != notes && this != events
}

data class Item(val id: String? = null, val title: String = "", val note: String = "", val date: Timestamp? = null,
                val done: Boolean = false, val amount: Double? = null, val createdAt: Timestamp = Timestamp.now())

val db get() = FirebaseFirestore.getInstance()
val auth get() = FirebaseAuth.getInstance()
fun dayKey(d: Date): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(d)
fun daysFromNow(n: Int): Date = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, n) }.time
fun money(v: Double): String = NumberFormat.getCurrencyInstance().format(v)
fun whenText(t: Timestamp): String = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(t.toDate())
val SLOTS = listOf("breakfast", "lunch", "dinner")

/** Free Apps Script backend (backend/Code.js) for joining a household. */
suspend fun backend(body: Map<String, String>) {
    val token = auth.currentUser!!.getIdToken(false).await().token!!
    val res = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        val c = java.net.URL("https://script.google.com/macros/s/AKfycbyKKbPZ5URuBwyJMM7A3y9dry6wTJuZq9dqZm5JmlwVdSs13pvby6kLBqd90QhS2F-NhQ/exec").openConnection() as java.net.HttpURLConnection
        c.requestMethod = "POST"; c.doOutput = true
        c.outputStream.use { it.write(org.json.JSONObject(body + ("idToken" to token)).toString().toByteArray()) }
        org.json.JSONObject(c.inputStream.bufferedReader().readText())
    }
    if (res.has("error")) throw Exception(res.getString("error"))
}

/** Live household data, kept in Compose state. */
class Store(val hid: String, val ctx: Context) {
    val items = mutableStateMapOf<Kind, List<Item>>()
    val meals = mutableStateMapOf<String, Map<String, String>>()
    var house by mutableStateOf<Map<String, Any>?>(null)
    private val regs = mutableListOf<ListenerRegistration>()
    private val root get() = db.collection("households").document(hid)

    fun start() {
        Kind.entries.forEach { k ->
            regs += root.collection(k.name).orderBy("createdAt").addSnapshotListener { s, _ ->
                items[k] = s?.documents?.map { d ->
                    Item(d.id, d.getString("title") ?: "", d.getString("note") ?: "", d.getTimestamp("date"),
                        d.getBoolean("done") ?: false, d.getDouble("amount"), d.getTimestamp("createdAt") ?: Timestamp.now())
                } ?: emptyList()
                refreshWidget()
            }
        }
        regs += root.collection("meals").addSnapshotListener { s, _ ->
            s?.documents?.forEach { d -> meals[d.id] = SLOTS.associateWith { d.getString(it) ?: "" } }
            refreshWidget()
        }
        regs += root.addSnapshotListener { s, _ -> house = s?.data }
    }
    fun stop() = regs.forEach { it.remove() }
    private var widgetJob: kotlinx.coroutines.Job? = null
    /** Debounced: a burst of snapshot events redraws the widget once. */
    private fun refreshWidget() { widgetJob?.cancel(); widgetJob = scope.launch { kotlinx.coroutines.delay(2000); TodayWidget().updateAll(ctx) } }
    private val scope = kotlinx.coroutines.MainScope()

    fun open(k: Kind) = items[k].orEmpty().filter { !it.done }
    fun save(k: Kind, i: Item) {
        val data = mapOf("title" to i.title, "note" to i.note, "date" to i.date, "done" to i.done, "amount" to i.amount,
            "createdAt" to i.createdAt, "by" to auth.currentUser?.uid)
        if (i.id != null) root.collection(k.name).document(i.id).set(data) else root.collection(k.name).add(data)
    }
    fun toggle(k: Kind, i: Item) = root.collection(k.name).document(i.id!!).update("done", !i.done)
    fun delete(k: Kind, i: Item) = root.collection(k.name).document(i.id!!).delete()
    fun setMeal(key: String, slot: String, v: String) = root.collection("meals").document(key).set(mapOf(slot to v), SetOptions.merge())
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
        setContent { MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) { Surface { Root() } } }
    }
}

@Composable
fun Root() {
    var uid by remember { mutableStateOf(auth.currentUser?.uid) }
    DisposableEffect(Unit) {
        val l = FirebaseAuth.AuthStateListener { uid = it.currentUser?.uid }
        auth.addAuthStateListener(l); onDispose { auth.removeAuthStateListener(l) }
    }
    var hid by remember { mutableStateOf<String?>(null) }
    var loaded by remember { mutableStateOf(false) }
    DisposableEffect(uid) {
        loaded = uid == null
        val reg = uid?.let { u ->
            db.collection("users").document(u).addSnapshotListener { s, _ -> hid = s?.getString("householdId"); loaded = true }
        }
        onDispose { reg?.remove(); hid = null }
    }
    LaunchedEffect(hid) {
        val u = uid ?: return@LaunchedEffect
        if (hid == null) return@LaunchedEffect
        runCatching {
            val t = FirebaseMessaging.getInstance().token.await()
            db.collection("users").document(u).update("fcmTokens", FieldValue.arrayUnion(t)).await()
        }
    }
    when {
        !loaded -> Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
        uid == null -> AuthScreen()
        hid == null -> Onboarding()
        else -> key(hid) { MainScreen(hid!!) }
    }
}

@Composable
fun Centered(content: @Composable ColumnScope.() -> Unit) =
    Column(Modifier.fillMaxSize().systemBarsPadding().imePadding().padding(24.dp).widthIn(max = 420.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically), content = content)

@Composable
fun AuthScreen() {
    var email by remember { mutableStateOf("") }
    var pw by remember { mutableStateOf("") }
    var msg by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun run(f: suspend () -> Unit) = scope.launch { msg = runCatching { f() }.exceptionOrNull()?.message ?: "" }
    Centered {
        Text("🏠 HomeBase", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
        OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth(), label = { Text("Email") },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), singleLine = true)
        OutlinedTextField(pw, { pw = it }, Modifier.fillMaxWidth(), label = { Text("Password") },
            visualTransformation = PasswordVisualTransformation(), singleLine = true)
        if (msg.isNotEmpty()) Text(msg, color = MaterialTheme.colorScheme.error)
        Button({ run { auth.signInWithEmailAndPassword(email.trim(), pw).await() } }, Modifier.fillMaxWidth()) { Text("Sign in") }
        OutlinedButton({ run { auth.createUserWithEmailAndPassword(email.trim(), pw).await() } }, Modifier.fillMaxWidth()) { Text("Create account") }
        TextButton({ run { auth.sendPasswordResetEmail(email.trim()).await(); msg = "Reset email sent." } }) { Text("Forgot password?") }
    }
}

@Composable
fun Onboarding() {
    var name by remember { mutableStateOf("Our Home") }
    var code by remember { mutableStateOf("") }
    var otp by remember { mutableStateOf("") }
    var sent by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun run(f: suspend () -> Unit) = scope.launch { msg = runCatching { f() }.exceptionOrNull()?.message ?: "" }
    Centered {
        Text("Set up your home", style = MaterialTheme.typography.headlineMedium)
        OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Household name") })
        Button({
            run {
                val u = auth.currentUser!!
                val a = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
                val ref = db.collection("households").document()
                db.batch().set(ref, mapOf("name" to name, "ownerUid" to u.uid, "ownerEmail" to u.email, "members" to listOf(u.uid),
                    "joinCode" to (1..8).map { a.random() }.joinToString("")))
                    .set(db.collection("users").document(u.uid), mapOf("householdId" to ref.id)).commit().await()
            }
        }, Modifier.fillMaxWidth()) { Text("Create household") }
        HorizontalDivider(Modifier.padding(vertical = 8.dp))
        OutlinedTextField(code, { code = it.uppercase() }, Modifier.fillMaxWidth(), label = { Text("Join code") })
        if (!sent) OutlinedButton({ run { backend(mapOf("action" to "requestJoin", "code" to code.trim())); sent = true } },
            Modifier.fillMaxWidth(), enabled = code.length >= 6) { Text("Send code to owner") }
        else {
            Text("We emailed a 6-digit code to the household owner.")
            OutlinedTextField(otp, { otp = it.take(6) }, Modifier.fillMaxWidth(), label = { Text("6-digit code") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
            Button({ run { backend(mapOf("action" to "confirmJoin", "code" to code.trim(), "otp" to otp)) } },
                Modifier.fillMaxWidth(), enabled = otp.length == 6) { Text("Join") }
        }
        if (msg.isNotEmpty()) Text(msg, color = MaterialTheme.colorScheme.error)
        TextButton({ auth.signOut() }) { Text("Sign out") }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MainScreen(hid: String) {
    val ctx = LocalContext.current
    val store = remember { Store(hid, ctx) }
    DisposableEffect(Unit) { store.start(); onDispose { store.stop() } }
    val tabs = listOf("Today", "Meals") + Kind.entries.map { it.title } + "Household"
    var tab by rememberSaveable { mutableIntStateOf(0) }
    Scaffold(topBar = {
        Column {
            TopAppBar(title = { Text((store.house?.get("name") as? String) ?: "HomeBase") })
            ScrollableTabRow(tab, edgePadding = 8.dp) { tabs.forEachIndexed { i, t -> Tab(tab == i, { tab = i }, text = { Text(t) }) } }
        }
    }) { pad ->
        Box(Modifier.padding(pad).fillMaxSize()) {
            when (tab) {
                0 -> Today(store) { tab = it }
                1 -> Meals(store)
                tabs.lastIndex -> HouseholdScreen(store)
                else -> Items(store, Kind.entries[tab - 2])
            }
        }
    }
}

@Composable
fun SectionCard(title: String, onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) =
    ElevatedCard(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(title, fontWeight = FontWeight.SemiBold); content()
        }
    }

@Composable
fun KV(k: String, v: String) = Row(Modifier.fillMaxWidth()) {
    Text(k.replaceFirstChar { it.uppercase() }, color = MaterialTheme.colorScheme.outline, modifier = Modifier.width(96.dp))
    Text(v, Modifier.weight(1f))
}

@Composable
fun Today(s: Store, go: (Int) -> Unit) {
    val m = s.meals[dayKey(Date())].orEmpty()
    val now = System.currentTimeMillis()
    val soon = (s.open(Kind.events) + s.open(Kind.reminders))
        .filter { it.date != null && it.date.toDate().time in (now - 3_600_000)..(now + 7 * 86_400_000L) }.sortedBy { it.date }
    LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { Text(DateFormat.getDateInstance(DateFormat.FULL).format(Date()), style = MaterialTheme.typography.headlineSmall) }
        item { SectionCard("Meals today", { go(1) }) { SLOTS.forEach { KV(it, m[it].orEmpty().ifEmpty { "—" }) } } }
        if (soon.isNotEmpty()) item { SectionCard("Coming up") { soon.take(6).forEach { KV(it.title, whenText(it.date!!)) } } }
        listOf(Kind.tasks, Kind.bills, Kind.groceries).forEach { k ->
            val open = s.open(k)
            if (open.isNotEmpty()) item {
                SectionCard("${k.title} · ${open.size}", { go(Kind.entries.indexOf(k) + 2) }) {
                    open.take(6).forEach { Text("• ${it.title}" + (it.amount?.let { a -> "  ${money(a)}" } ?: "")) }
                }
            }
        }
    }
}

@Composable
fun Meals(s: Store) = LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
    items((0 until 14).toList()) { n ->
        val d = daysFromNow(n)
        val key = dayKey(d)
        val title = when (n) { 0 -> "Today"; 1 -> "Tomorrow"; else -> SimpleDateFormat("EEEE, MMM d", Locale.getDefault()).format(d) }
        SectionCard(title) { SLOTS.forEach { slot -> MealField(slot, s.meals[key]?.get(slot).orEmpty()) { s.setMeal(key, slot, it) } } }
    }
}

@Composable
fun MealField(slot: String, value: String, commit: (String) -> Unit) {
    var text by remember(value) { mutableStateOf(value) }
    var focused by remember { mutableStateOf(false) }
    OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth()
        .onFocusChanged { if (focused && !it.isFocused && text != value) commit(text); focused = it.isFocused }, label = { Text(slot.replaceFirstChar { it.uppercase() }) }, singleLine = true,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions { if (text != value) commit(text) })
}


@Composable
fun Items(s: Store, k: Kind) {
    var edit by remember { mutableStateOf<Item?>(null) }
    var quick by remember { mutableStateOf("") }
    val list = s.items[k].orEmpty().sortedWith(compareBy<Item> { it.done }.thenBy { it.date?.seconds ?: 0 })
    fun newItem(t: String = "") = Item(title = t, date = if (k.dateRequired) Timestamp.now() else null)
    Scaffold(floatingActionButton = { FloatingActionButton({ edit = newItem() }) { Text("+", style = MaterialTheme.typography.headlineSmall) } }) { pad ->
        LazyColumn(Modifier.padding(pad), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            item {
                OutlinedTextField(quick, { quick = it }, Modifier.fillMaxWidth(), placeholder = { Text("Quick add to ${k.title.lowercase()}…") },
                    singleLine = true, keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions { if (quick.isNotBlank()) s.save(k, newItem(quick.trim())); quick = "" })
            }
            if (k == Kind.bills) item { Text("Unpaid: ${money(s.open(k).sumOf { it.amount ?: 0.0 })}", Modifier.padding(8.dp)) }
            if (k == Kind.groceries && list.any { it.done }) item {
                TextButton({ list.filter { it.done }.forEach { s.delete(k, it) } }) { Text("Clear bought") }
            }
            if (list.isEmpty()) item { Text("Nothing here yet.", Modifier.padding(24.dp), color = MaterialTheme.colorScheme.outline) }
            items(list, key = { it.id!! }) { i ->
                ListItem(
                    modifier = Modifier.clickable { edit = i },
                    leadingContent = if (k.checkable) ({ Checkbox(i.done, { s.toggle(k, i) }) }) else null,
                    headlineContent = { Text(i.title, textDecoration = if (i.done) TextDecoration.LineThrough else null) },
                    supportingContent = listOfNotNull(i.date?.let(::whenText), i.note.ifEmpty { null }).joinToString(" · ").ifEmpty { null }?.let { { Text(it) } },
                    trailingContent = i.amount?.let { { Text(money(it), fontWeight = FontWeight.SemiBold) } },
                )
            }
        }
    }
    edit?.let { Editor(k, it, { edit = null }, { s.save(k, it) }, it.id?.let { _ -> { s.delete(k, it) } }) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Editor(k: Kind, item: Item, close: () -> Unit, save: (Item) -> Unit, delete: (() -> Unit)?) {
    var it by remember { mutableStateOf(item) }
    var amount by remember { mutableStateOf(item.amount?.toString() ?: "") }
    var picking by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = close, title = { Text(if (item.id == null) "New" else "Edit") }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(it.title, { v -> it = it.copy(title = v) }, label = { Text("Title") }, singleLine = true)
            if (k.hasDate) OutlinedButton({ picking = true }) { Text(it.date?.let(::whenText) ?: "Add date") }
            if (k == Kind.bills) OutlinedTextField(amount, { v -> amount = v }, label = { Text("Amount") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true)
            OutlinedTextField(it.note, { v -> it = it.copy(note = v) }, label = { Text("Notes") }, minLines = if (k == Kind.notes) 6 else 2)
        }
    }, confirmButton = {
        TextButton({ if (it.title.isNotBlank()) { save(it.copy(amount = amount.toDoubleOrNull())); close() } }) { Text("Save") }
    }, dismissButton = {
        Row {
            delete?.let { d -> TextButton({ d(); close() }) { Text("Delete", color = MaterialTheme.colorScheme.error) } }
            TextButton(close) { Text("Cancel") }
        }
    })
    if (picking) {
        val ds = rememberDatePickerState(it.date?.toDate()?.time ?: System.currentTimeMillis())
        val ts = rememberTimePickerState(9, 0)
        var step by remember { mutableIntStateOf(0) }
        AlertDialog(onDismissRequest = { picking = false }, confirmButton = {
            TextButton({
                if (step == 0) step = 1 else {
                    // DatePicker returns UTC midnight; rebuild in local time with the chosen hour/minute.
                    val utc = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { timeInMillis = ds.selectedDateMillis ?: System.currentTimeMillis() }
                    val c = Calendar.getInstance().apply { set(utc.get(Calendar.YEAR), utc.get(Calendar.MONTH), utc.get(Calendar.DAY_OF_MONTH), ts.hour, ts.minute, 0) }
                    it = it.copy(date = Timestamp(c.time)); picking = false
                }
            }) { Text(if (step == 0) "Next" else "Done") }
        }, text = { if (step == 0) DatePicker(ds, showModeToggle = false, title = null, headline = null) else TimePicker(ts) })
    }
}

@Composable
fun HouseholdScreen(s: Store) {
    val h = s.house ?: return
    val clip = LocalClipboardManager.current
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard("Household") {
            KV("Name", h["name"] as? String ?: "")
            KV("Owner", h["ownerEmail"] as? String ?: "")
            KV("Members", ((h["members"] as? List<*>)?.size ?: 0).toString())
            Row(verticalAlignment = Alignment.CenterVertically) {
                KV("Join code", h["joinCode"] as? String ?: "")
            }
            TextButton({ clip.setText(AnnotatedString(h["joinCode"] as? String ?: "")) }) { Text("Copy join code") }
            Text("New members verify with a one-time code sent to the owner's email.", color = MaterialTheme.colorScheme.outline)
        }
        OutlinedButton({ auth.signOut() }) { Text("Sign out (${auth.currentUser?.email})") }
    }
}
