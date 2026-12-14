package com.purvt.homebase

import android.Manifest
import android.content.Context
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.BackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.*
import androidx.compose.material.icons.filled.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.sp
import android.content.Intent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.Image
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

// Colours match web (App.jsx KINDS) and iOS (Shared.swift).
enum class Kind(val title: String, val one: String, val color: Color, val icon: ImageVector?) {
    tasks("Tasks", "task", Color(0xFF3E6FB0), Icons.Filled.CheckCircle), reminders("Reminders", "reminder", Color(0xFFD9822B), Icons.Filled.Notifications),
    groceries("Groceries", "item", Color(0xFF4F8A3C), Icons.Filled.ShoppingCart), notes("Notes", "note", Color(0xFFC59A1E), Icons.Filled.Edit),
    bills("Bills", "bill", Color(0xFF7B5299), null), events("Calendar", "event", Color(0xFFC2414B), Icons.Filled.DateRange),
    vault("Home info", "entry", Color(0xFF5D6B7A), Icons.Filled.Lock);
    /** Notes and Home info are free-form cards: no date, no checkbox. */
    val isNote get() = this == notes || this == vault
    val repeats get() = this == tasks || this == reminders || this == bills
    val hasDate get() = !isNote && this != groceries
    val dateRequired get() = this == reminders || this == events || this == bills
    val checkable get() = !isNote && this != events
}
val Brand = Color(0xFFB5502F)
val MealColor = Color(0xFF2B8C82)

data class Item(val id: String? = null, val title: String = "", val note: String = "", val date: Timestamp? = null,
                val done: Boolean = false, val amount: Double? = null, val createdAt: Timestamp = Timestamp.now(),
                val every: String? = null, val aisle: String? = null, val qty: Double? = null, val unit: String? = null,
                val byName: String? = null, val doneBy: String? = null, val doneAt: Timestamp? = null) {
    val qtyLabel get() = unit?.let { "${num(qty ?: 1.0)} $it" } ?: qty?.takeIf { it > 1 }?.let { "×${num(it)}" }
}
fun num(d: Double) = if (d % 1 == 0.0) d.toLong().toString() else d.toString()
/** Who did it travels with the item (members can't read each other's profiles). */
fun me() = auth.currentUser?.let { it.displayName?.ifEmpty { null } ?: it.email?.substringBefore("@") }
val UNITS = listOf("", "kg", "g", "lb", "L", "ml", "pack", "dozen")
val CLEANUP = linkedMapOf(30 to "1 month", 90 to "3 months", 180 to "6 months", 365 to "1 year", 0 to "Never")

/** Repeat rule stored as `every`; same logic as web and iOS. */
val REPEAT = linkedMapOf("" to "Never", "day" to "Daily", "week" to "Weekly", "month" to "Monthly")
fun nextDate(from: Timestamp?, every: String): Timestamp {
    val c = Calendar.getInstance().apply { time = from?.toDate() ?: Date() }
    do { when (every) { "day" -> c.add(Calendar.DAY_OF_YEAR, 1); "week" -> c.add(Calendar.WEEK_OF_YEAR, 1); else -> c.add(Calendar.MONTH, 1) } }
    while (c.timeInMillis <= System.currentTimeMillis())
    return Timestamp(c.time)
}
/** Grocery aisles in store-walk order; guessAisle fills one in from the name. */
val AISLES = linkedMapOf(
    "Produce" to "apple banana onion tomato potato lettuce spinach carrot lemon lime garlic ginger fruit berr avocado cucumber pepper coriander cilantro mint grape orange mango",
    "Dairy & eggs" to "milk egg cheese yogurt yoghurt butter cream paneer curd ghee",
    "Meat & fish" to "chicken beef pork lamb mutton fish salmon shrimp prawn turkey bacon sausage",
    "Bakery" to "bread bagel bun roll croissant tortilla naan cake muffin",
    "Pantry" to "rice pasta flour sugar salt oil dal lentil bean cereal oat spice sauce honey jam coffee tea nut atta",
    "Frozen" to "frozen,ice cream,peas", "Drinks" to "juice soda water beer wine cola",
    "Household" to "soap detergent tissue toilet,paper towel,shampoo toothpaste,bin bag,trash bag,sponge foil battery bulb", "Other" to "")
fun guessAisle(t: String): String = t.lowercase().let { l -> AISLES.keys.firstOrNull { a -> AISLES[a]!!.split(' ', ',').any { it.isNotEmpty() && l.contains(it) } } ?: "Other" }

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
                        d.getBoolean("done") ?: false, d.getDouble("amount"), d.getTimestamp("createdAt") ?: Timestamp.now(),
                        d.getString("every"), d.getString("aisle"), d.getDouble("qty"), d.getString("unit"),
                        d.getString("byName"), d.getString("doneBy"), d.getTimestamp("doneAt"))
                } ?: emptyList()
                // Delete completed items older than the household's retention (0 = keep forever).
                val keep = (house?.get("cleanupDays") as? Number)?.toLong() ?: 180
                val cut = System.currentTimeMillis() - keep * 86_400_000
                if (keep > 0) items[k]!!.filter { it.done && (it.doneAt ?: it.createdAt).toDate().time < cut }.forEach { delete(k, it) }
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
        // Same grocery already open: bump its quantity instead of adding a duplicate.
        if (i.id == null && k == Kind.groceries) open(k).firstOrNull { it.title.equals(i.title.trim(), true) }?.let { d ->
            val q = (d.qty ?: 1.0) + 1
            root.collection(k.name).document(d.id!!).update("qty", q)
            android.widget.Toast.makeText(ctx, "${d.title} is already on the list. Quantity now ${d.copy(qty = q).qtyLabel}.", android.widget.Toast.LENGTH_SHORT).show()
            return
        }
        val data = mapOf("qty" to i.qty, "unit" to i.unit, "byName" to (i.byName ?: if (i.id == null) me() else null),
            "doneBy" to i.doneBy, "doneAt" to i.doneAt, "title" to i.title, "note" to i.note, "date" to i.date, "done" to i.done, "amount" to i.amount,
            "createdAt" to i.createdAt, "by" to auth.currentUser?.uid, "every" to i.every,
            "aisle" to (i.aisle ?: if (k == Kind.groceries) guessAisle(i.title) else null))
        if (i.id != null) root.collection(k.name).document(i.id).set(data) else root.collection(k.name).add(data)
    }
    /** Checking off a repeating item moves it to its next date instead of marking it done. */
    fun toggle(k: Kind, i: Item) = root.collection(k.name).document(i.id!!).let { d ->
        val by = mapOf("doneBy" to me(), "doneAt" to Timestamp.now())
        if (!i.done && !i.every.isNullOrEmpty()) d.update(by + ("date" to nextDate(i.date, i.every)))
        else d.update(if (i.done) mapOf("done" to false, "doneBy" to null, "doneAt" to null) else by + ("done" to true)) }
    fun delete(k: Kind, i: Item) = root.collection(k.name).document(i.id!!).delete()
    fun setMeal(key: String, slot: String, v: String) = root.collection("meals").document(key).set(mapOf(slot to v), SetOptions.merge())
}

/** Pending deep link from Assistant/Gemini, Bixby routines, app shortcuts or the share sheet. */
val Link = mutableStateOf<android.net.Uri?>(null)

/** homebase://add?kind=groceries&text=milk, homebase://open?list=bills; shared text becomes groceries. */
fun linkFrom(i: Intent?): android.net.Uri? = when (i?.action) {
    Intent.ACTION_SEND -> i.getStringExtra(Intent.EXTRA_TEXT)?.let { android.net.Uri.parse("homebase://add?kind=groceries").buildUpon().appendQueryParameter("text", it).build() }
    Intent.ACTION_VIEW -> i.data
    else -> null
}

/** "Groceries", "grocery list", "bills" -> Kind. */
fun kindOf(s: String?): Kind? = s?.lowercase()?.let { q -> Kind.entries.firstOrNull { q.take(4) == it.name.take(4) || q.take(4) == it.title.lowercase().take(4) } }

class MainActivity : ComponentActivity() {
    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); linkFrom(intent)?.let { Link.value = it } }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        runCatching { // offline-first: keep everything on device, sync in the background
            db.firestoreSettings = com.google.firebase.firestore.FirebaseFirestoreSettings.Builder()
                .setLocalCacheSettings(com.google.firebase.firestore.PersistentCacheSettings.newBuilder()
                    .setSizeBytes(com.google.firebase.firestore.FirebaseFirestoreSettings.CACHE_SIZE_UNLIMITED).build()).build()
        }
        // Debug builds only: `adb shell am start -n com.purvt.homebase/.MainActivity --ez useEmulator true` uses local Firebase emulators.
        if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            val p = getSharedPreferences("hb", MODE_PRIVATE)
            if (intent.hasExtra("useEmulator")) p.edit().putBoolean("useEmulator", intent.getBooleanExtra("useEmulator", false)).commit()
            if (p.getBoolean("useEmulator", false)) runCatching { db.useEmulator("10.0.2.2", 8080); auth.useEmulator("10.0.2.2", 9099) }
        }
        linkFrom(intent)?.let { Link.value = it }
        enableEdgeToEdge()
        if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
        setContent { HomeTheme { Surface(color = MaterialTheme.colorScheme.background) { Root() } } }
    }
}

@Composable
fun HomeTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val scheme = if (dark) darkColorScheme(
        primary = Color(0xFFE07A55), onPrimary = Color.White, background = Color(0xFF15120F), surface = Color(0xFF1E1A16),
        onBackground = Color(0xFFF3EDE4), onSurface = Color(0xFFF3EDE4), error = Color(0xFFE0707A),
        secondaryContainer = Color(0xFF3A2A22), onSecondaryContainer = Color(0xFFF3EDE4),
        surfaceContainer = Color(0xFF1E1A16), surfaceContainerLow = Color(0xFF1E1A16), surfaceContainerHigh = Color(0xFF2A241F),
        outline = Color(0xFF968C7F), outlineVariant = Color(0xFF2E2822),
    ) else lightColorScheme(
        primary = Brand, onPrimary = Color.White, background = Color(0xFFF6F1E9), surface = Color(0xFFFFFDF9),
        onBackground = Color(0xFF221D17), onSurface = Color(0xFF221D17), error = Color(0xFFC2414B),
        secondaryContainer = Color(0xFFF3E0D6), onSecondaryContainer = Color(0xFF221D17),
        surfaceContainer = Color(0xFFFFFDF9), surfaceContainerLow = Color(0xFFFFFDF9), surfaceContainerHigh = Color(0xFFEFE8DC),
        outline = Color(0xFF8C8377), outlineVariant = Color(0xFFE6DDCF),
    )
    // Hearth: serif display type for titles and big numbers.
    val t = Typography()
    val serif = { s: androidx.compose.ui.text.TextStyle -> s.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Serif) }
    MaterialTheme(colorScheme = scheme, content = content, typography = t.copy(
        displaySmall = serif(t.displaySmall), headlineLarge = serif(t.headlineLarge), headlineMedium = serif(t.headlineMedium),
        headlineSmall = serif(t.headlineSmall), titleLarge = serif(t.titleLarge)))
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

/* ---------- Building blocks ---------- */

/** The doorway arch from the logo: the shape of every icon chip. */
val Arch = RoundedCornerShape(topStartPercent = 50, topEndPercent = 50, bottomStartPercent = 28, bottomEndPercent = 28)

@Composable
fun Tile(icon: ImageVector?, color: Color, size: Int = 30) =
    Box(Modifier.size(size.dp, (size * 1.06f).dp).clip(Arch).background(color), Alignment.Center) {
        if (icon != null) Icon(icon, null, Modifier.size((size * 0.55).dp), tint = Color.White)
        else Text("$", color = Color.White, fontWeight = FontWeight.Bold, fontSize = (size * 0.5).sp)
    }

@Composable
fun Card(modifier: Modifier = Modifier, onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) =
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(MaterialTheme.colorScheme.surface)
        .border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(18.dp))
        .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(14.dp), content = content)

@Composable
fun CardHead(title: String, icon: ImageVector?, color: Color, trailing: String = "") =
    Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Tile(icon, color, 24); Spacer(Modifier.width(10.dp))
        Text(title, Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
        Text(trailing, color = MaterialTheme.colorScheme.outline, style = MaterialTheme.typography.bodyMedium)
    }

@Composable
fun Header(title: String, eyebrow: String? = null, back: (() -> Unit)? = null, actions: @Composable RowScope.() -> Unit = {}) =
    Row(Modifier.fillMaxWidth().padding(bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        if (back != null) IconButton(back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
        Column(Modifier.weight(1f)) {
            if (eyebrow != null) Text(eyebrow, color = MaterialTheme.colorScheme.outline, style = MaterialTheme.typography.labelLarge)
            Text(title, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        actions()
    }

@Composable
fun Check(done: Boolean, color: Color, onClick: () -> Unit) {
    val bg by animateColorAsState(if (done) color else Color.Transparent, label = "check")
    Box(Modifier.size(24.dp).clip(CircleShape).background(bg)
        .border(1.8.dp, if (done) color else MaterialTheme.colorScheme.outline.copy(alpha = .5f), CircleShape).clickable(onClick = onClick),
        Alignment.Center) { if (done) Icon(Icons.Filled.Check, "Done", Modifier.size(15.dp), tint = Color.White) }
}

@Composable
fun ItemRow(s: Store, k: Kind, i: Item, onOpen: ((Item) -> Unit)? = null) {
    val overdue = k.checkable && !i.done && (i.date?.toDate()?.time ?: Long.MAX_VALUE) < System.currentTimeMillis()
    Row(Modifier.fillMaxWidth().then(if (onOpen != null) Modifier.clickable { onOpen(i) } else Modifier).padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (k.checkable) { Check(i.done, k.color) { s.toggle(k, i) }; Spacer(Modifier.width(12.dp)) }
        else if (k == Kind.events) { Box(Modifier.padding(horizontal = 8.dp).size(8.dp).clip(CircleShape).background(k.color)); Spacer(Modifier.width(4.dp)) }
        Column(Modifier.weight(1f)) {
            Text(i.title, maxLines = 1, overflow = TextOverflow.Ellipsis, textDecoration = if (i.done) TextDecoration.LineThrough else null,
                color = if (i.done) MaterialTheme.colorScheme.outline else MaterialTheme.colorScheme.onSurface)
            val meta = listOfNotNull(i.qtyLabel, i.every?.let { REPEAT[it] }?.let { "↻ $it" }, i.date?.let(::whenText), i.note.ifEmpty { null },
                i.doneBy?.let { "✓ $it" } ?: i.byName?.let { "+ $it" }).joinToString(" · ")
            if (meta.isNotEmpty()) Text(meta, style = MaterialTheme.typography.bodySmall, maxLines = if (k.isNote) 3 else 1,
                overflow = TextOverflow.Ellipsis, color = if (overdue) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.outline)
        }
        i.amount?.let { Text(money(it), fontWeight = FontWeight.SemiBold) }
    }
}

/* ---------- Auth ---------- */

@Composable
fun AuthPane(content: @Composable ColumnScope.() -> Unit) = Box(Modifier.fillMaxSize(), Alignment.Center) {
    Column(Modifier.widthIn(max = 440.dp).fillMaxWidth().verticalScroll(rememberScrollState()).systemBarsPadding().imePadding().padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp), content = content)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AuthScreen() {
    var email by remember { mutableStateOf("") }
    var pw by remember { mutableStateOf("") }
    var creating by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun run(f: suspend () -> Unit) = scope.launch { msg = runCatching { f() }.exceptionOrNull()?.message ?: msg }
    AuthPane {
        Image(painterResource(R.drawable.ic_launcher_foreground), null, Modifier.size(72.dp).clip(Arch).background(Brand))
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(if (creating) "Create your account" else "Welcome back", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
            Text("Meals, lists, bills and plans, shared with everyone at home.", color = MaterialTheme.colorScheme.outline)
        }
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            listOf("Sign in", "Create account").forEachIndexed { n, t ->
                SegmentedButton(creating == (n == 1), { creating = n == 1 }, SegmentedButtonDefaults.itemShape(n, 2)) { Text(t) }
            }
        }
        OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth(), label = { Text("Email") }, shape = RoundedCornerShape(14.dp),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), singleLine = true)
        OutlinedTextField(pw, { pw = it }, Modifier.fillMaxWidth(), label = { Text("Password") }, shape = RoundedCornerShape(14.dp),
            visualTransformation = PasswordVisualTransformation(), singleLine = true)
        if (msg.isNotEmpty()) Text(msg, color = MaterialTheme.colorScheme.outline, style = MaterialTheme.typography.bodyMedium)
        Button({ msg = ""; run { if (creating) auth.createUserWithEmailAndPassword(email.trim(), pw).await() else auth.signInWithEmailAndPassword(email.trim(), pw).await() } },
            Modifier.fillMaxWidth().height(52.dp), enabled = email.isNotBlank() && pw.length >= 6, shape = RoundedCornerShape(14.dp)) {
            Text(if (creating) "Create account" else "Sign in", fontWeight = FontWeight.SemiBold)
        }
        if (!creating) TextButton({ run { auth.sendPasswordResetEmail(email.trim()).await(); msg = "Reset email sent." } },
            Modifier.align(Alignment.CenterHorizontally), enabled = email.isNotBlank()) { Text("Forgot password?") }
    }
}

@Composable
fun Onboarding() {
    val ctx = LocalContext.current
    var name by remember { mutableStateOf("Our Home") }
    var code by remember { mutableStateOf("") }
    var otp by remember { mutableStateOf("") }
    var sent by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun run(f: suspend () -> Unit) = scope.launch { msg = runCatching { f() }.exceptionOrNull()?.message ?: "" }
    AuthPane {
        Text("Set up your home", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
        Text("Signed in as ${auth.currentUser?.email}", color = MaterialTheme.colorScheme.outline)
        Card {
            CardHead("Start a household", Icons.Filled.Home, Brand)
            Text("You'll be the owner and get a code to invite others.", color = MaterialTheme.colorScheme.outline)
            Spacer(Modifier.height(10.dp))
            OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Household name") }, singleLine = true)
            Spacer(Modifier.height(10.dp))
            Button({
                run {
                    val u = auth.currentUser!!
                    val a = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
                    val ref = db.collection("households").document()
                    db.batch().set(ref, mapOf("name" to name, "ownerUid" to u.uid, "ownerEmail" to u.email, "members" to listOf(u.uid),
                        "joinCode" to (1..8).map { a.random() }.joinToString("")))
                        .set(db.collection("users").document(u.uid), mapOf("householdId" to ref.id)).commit().await()
                    welcome(ctx, true)
                }
            }, enabled = name.isNotBlank()) { Text("Create household") }
        }
        Card {
            CardHead("Join with a code", Icons.Filled.Person, Kind.tasks.color)
            Text(if (sent) "We emailed a 6-digit code to the owner. Enter it here." else "Ask the owner for the 8-character household code.",
                color = MaterialTheme.colorScheme.outline)
            Spacer(Modifier.height(10.dp))
            if (!sent) {
                OutlinedTextField(code, { code = it.uppercase() }, Modifier.fillMaxWidth(), label = { Text("Household code") }, singleLine = true)
                Spacer(Modifier.height(10.dp))
                OutlinedButton({ run { backend(mapOf("action" to "requestJoin", "code" to code.trim())); sent = true } }, enabled = code.trim().length >= 8) {
                    Text("Send code to owner")
                }
            } else {
                OutlinedTextField(otp, { otp = it.filter(Char::isDigit).take(6) }, Modifier.fillMaxWidth(), label = { Text("6-digit code") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), singleLine = true)
                Spacer(Modifier.height(10.dp))
                Button({ run { backend(mapOf("action" to "confirmJoin", "code" to code.trim(), "otp" to otp)); welcome(ctx, true) } }, enabled = otp.length == 6) { Text("Join") }
            }
        }
        if (msg.isNotEmpty()) Text(msg, color = MaterialTheme.colorScheme.error)
        TextButton({ auth.signOut() }, Modifier.align(Alignment.CenterHorizontally)) { Text("Sign out") }
    }
}

/* ---------- Shell: bottom bar on phones, rail on tablets ---------- */

@Composable
fun MainScreen(hid: String) {
    val ctx = LocalContext.current
    val store = remember { Store(hid, ctx) }
    DisposableEffect(Unit) { store.start(); onDispose { store.stop() } }
    var route by rememberSaveable { mutableStateOf("today") }
    val kind = Kind.entries.firstOrNull { it.name == route }
    BackHandler(route != "today") { route = if (kind != null) "lists" else "today" }
    val link = Link.value
    LaunchedEffect(link) {
        val u = link ?: return@LaunchedEffect
        Link.value = null
        val k = kindOf(u.getQueryParameter("kind") ?: u.getQueryParameter("list"))
        when (u.host) {
            "add" -> {
                val kk = k ?: Kind.groceries
                val text = u.getQueryParameter("text").orEmpty()
                val parts = if (kk == Kind.groceries) text.split(",", "\n", " and ").map { it.trim().trimStart('-', '•', '*').trim() }.filter { it.isNotEmpty() } else listOf(text.trim())
                parts.filter { it.isNotEmpty() }.forEach { store.save(kk, Item(title = it, date = if (kk.dateRequired) Timestamp.now() else null)) }
                if (parts.isNotEmpty()) android.widget.Toast.makeText(ctx, "Added ${parts.joinToString()} to ${kk.title}", android.widget.Toast.LENGTH_SHORT).show()
                route = kk.name
            }
            "open" -> route = k?.name ?: (u.getQueryParameter("list")?.lowercase()?.takeIf { it in listOf("today", "meals", "home") } ?: "today")
        }
    }
    if (isWelcome(ctx)) WelcomeDialog(store) { welcome(ctx, false) }
    val tabs = listOf(Triple("today", "Today", Icons.Filled.Home), Triple("meals", "Meals", Icons.Filled.Favorite),
        Triple("lists", "Lists", Icons.AutoMirrored.Filled.List), Triple("home", "Household", Icons.Filled.Settings))
    fun sel(r: String) = route == r || (r == "lists" && kind != null)
    val content = @Composable { m: Modifier ->
        Box(m.fillMaxSize()) {
            when (route) {
                "today" -> Today(store) { route = it }
                "meals" -> Meals(store)
                "lists" -> Lists(store) { route = it }
                "home" -> HouseholdScreen(store)
                else -> kind?.let { Items(store, it) { route = "lists" } }
            }
        }
    }
    BoxWithConstraints {
        if (maxWidth >= 600.dp) Row(Modifier.fillMaxSize()) {
            NavigationRail(Modifier.systemBarsPadding(), containerColor = MaterialTheme.colorScheme.background) {
                Spacer(Modifier.height(12.dp)); Image(painterResource(R.drawable.ic_launcher_foreground), null, Modifier.size(40.dp).clip(Arch).background(Brand)); Spacer(Modifier.height(20.dp))
                tabs.forEach { (r, t, i) -> NavigationRailItem(sel(r), { route = r }, { Icon(i, null) }, label = { Text(t) }) }
            }
            content(Modifier.weight(1f).systemBarsPadding())
        } else Scaffold(containerColor = MaterialTheme.colorScheme.background, bottomBar = {
            NavigationBar(containerColor = MaterialTheme.colorScheme.surface) {
                tabs.forEach { (r, t, i) -> NavigationBarItem(sel(r), { route = r }, { Icon(i, null) }, label = { Text(t) }) }
            }
        }) { pad -> content(Modifier.padding(pad).statusBarsPadding()) }
    }
}

/* ---------- Today ---------- */

@Composable
fun Today(s: Store, go: (String) -> Unit) {
    val m = s.meals[dayKey(Date())].orEmpty()
    val now = System.currentTimeMillis()
    val soon = (s.open(Kind.events) + s.open(Kind.reminders))
        .filter { it.date != null && it.date.toDate().time in (now - 3_600_000)..(now + 7 * 86_400_000L) }.sortedBy { it.date }
    val h = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
    BoxWithConstraints {
        val cols = if (maxWidth >= 700.dp) 4 else 2
        val full = GridItemSpan(cols)
        val card = GridItemSpan(if (cols == 4) 2 else 2)
        LazyVerticalGrid(GridCells.Fixed(cols), contentPadding = PaddingValues(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item(span = { full }) {
                Header(if (h < 12) "Good morning" else if (h < 18) "Good afternoon" else "Good evening",
                    SimpleDateFormat("EEEE, MMMM d", Locale.getDefault()).format(Date()))
            }
            item { Stat(Kind.tasks, s.open(Kind.tasks).size.toString(), "Open tasks") { go("tasks") } }
            item { Stat(Kind.groceries, s.open(Kind.groceries).size.toString(), "To buy") { go("groceries") } }
            item { Stat(Kind.bills, money(s.open(Kind.bills).sumOf { it.amount ?: 0.0 }), "Unpaid") { go("bills") } }
            item { Stat(Kind.events, soon.size.toString(), "This week") { go("events") } }
            item(span = { card }) {
                Card(onClick = { go("meals") }) {
                    CardHead("Today's meals", Icons.Filled.Favorite, MealColor, "Plan week")
                    SLOTS.forEach { slot ->
                        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                        Row(Modifier.padding(vertical = 10.dp)) {
                            Text(slot.replaceFirstChar { it.uppercase() }, Modifier.weight(1f), color = MaterialTheme.colorScheme.outline)
                            val v = m[slot].orEmpty()
                            Text(v.ifEmpty { "Not planned" }, fontWeight = FontWeight.Medium,
                                color = if (v.isEmpty()) MaterialTheme.colorScheme.outline.copy(alpha = .6f) else MaterialTheme.colorScheme.onSurface)
                        }
                    }
                }
            }
            item(span = { card }) {
                Card {
                    CardHead("Coming up", Kind.events.icon, Kind.events.color, "7 days")
                    if (soon.isEmpty()) Text("Nothing scheduled this week", color = MaterialTheme.colorScheme.outline)
                    soon.take(5).forEach { i ->
                        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                        val d = i.date!!.toDate()
                        Row(Modifier.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.width(44.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                Text(SimpleDateFormat("EEE", Locale.getDefault()).format(d).uppercase(), color = Color(0xFFDC2626),
                                    style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold)
                                Text(SimpleDateFormat("d", Locale.getDefault()).format(d), style = MaterialTheme.typography.titleLarge)
                            }
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f)) {
                                Text(i.title, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(DateFormat.getTimeInstance(DateFormat.SHORT).format(d), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.outline)
                            }
                        }
                    }
                }
            }
            listOf(Kind.tasks, Kind.groceries, Kind.bills).forEach { k ->
                item(span = { card }) {
                    val open = s.open(k)
                    Card {
                        Box(Modifier.clickable { go(k.name) }) { CardHead(k.title, k.icon, k.color, open.size.toString()) }
                        if (open.isEmpty()) Text("All clear", color = MaterialTheme.colorScheme.outline)
                        open.take(4).forEach { HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant); ItemRow(s, k, it) }
                    }
                }
            }
        }
    }
}

@Composable
fun Stat(k: Kind, value: String, label: String, onClick: () -> Unit) = Card(onClick = onClick) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Tile(k.icon, k.color, 36); Spacer(Modifier.width(12.dp))
        Column {
            Text(value, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(label, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.outline)
        }
    }
}

/* ---------- Meals ---------- */

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Meals(s: Store) {
    var week by rememberSaveable { mutableIntStateOf(0) }
    LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { Header("Meal plan", "${SimpleDateFormat("MMM d", Locale.getDefault()).format(daysFromNow(week * 7))} – ${SimpleDateFormat("MMM d", Locale.getDefault()).format(daysFromNow(week * 7 + 6))}") }
        item {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                listOf("This week", "Next week").forEachIndexed { n, t -> SegmentedButton(week == n, { week = n }, SegmentedButtonDefaults.itemShape(n, 2)) { Text(t) } }
            }
        }
        items((0 until 7).map { week * 7 + it }, key = { it }) { n ->
            val d = daysFromNow(n)
            val key = dayKey(d)
            Card {
                Row(verticalAlignment = Alignment.Bottom, modifier = Modifier.padding(bottom = 4.dp)) {
                    Text(SimpleDateFormat("EEEE", Locale.getDefault()).format(d), fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.width(6.dp))
                    Text(SimpleDateFormat("MMM d", Locale.getDefault()).format(d), color = MaterialTheme.colorScheme.outline)
                    if (n == 0) { Spacer(Modifier.width(8.dp)); Text("TODAY", color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold) }
                }
                SLOTS.forEach { slot -> MealField(slot, s.meals[key]?.get(slot).orEmpty()) { s.setMeal(key, slot, it.trim()) } }
            }
        }
    }
}

@Composable
fun MealField(slot: String, value: String, commit: (String) -> Unit) {
    var text by remember(value) { mutableStateOf(value) }
    var focused by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(slot.replaceFirstChar { it.uppercase() }, Modifier.width(88.dp), color = MaterialTheme.colorScheme.outline, style = MaterialTheme.typography.bodyMedium)
        TextField(text, { text = it }, Modifier.weight(1f).onFocusChanged { if (focused && !it.isFocused && text != value) commit(text); focused = it.isFocused },
            placeholder = { Text("Add dish") }, singleLine = true,
            colors = TextFieldDefaults.colors(focusedContainerColor = Color.Transparent, unfocusedContainerColor = Color.Transparent,
                unfocusedIndicatorColor = Color.Transparent),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions { if (text != value) commit(text) })
    }
}

/* ---------- Lists ---------- */

@Composable
fun Lists(s: Store, go: (String) -> Unit) =
    LazyVerticalGrid(GridCells.Adaptive(160.dp), contentPadding = PaddingValues(16.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item(span = { GridItemSpan(maxLineSpan) }) { Header("Lists") }
        Kind.entries.forEach { k ->
            item {
                Card(onClick = { go(k.name) }) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Tile(k.icon, k.color, 34); Spacer(Modifier.weight(1f))
                        Text((if (k.checkable) s.open(k) else s.items[k].orEmpty()).size.toString(), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                    }
                    Spacer(Modifier.height(16.dp))
                    Text(k.title, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }

@Composable
fun Items(s: Store, k: Kind, back: () -> Unit) {
    var edit by remember { mutableStateOf<Item?>(null) }
    var quick by remember { mutableStateOf("") }
    var showDone by remember { mutableStateOf(false) }
    val all = s.items[k].orEmpty().sortedBy { it.date?.seconds ?: Long.MAX_VALUE }
    val open = if (k.checkable) all.filter { !it.done } else all
    val done = if (k.checkable) all.filter { it.done } else emptyList()
    fun newItem(t: String = "") = Item(title = t, date = if (k.dateRequired) Timestamp.now() else null)
    LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Header(k.title, if (k.checkable) "${open.size} open" else "${all.size} total", back) {
                if (k == Kind.groceries && done.isNotEmpty()) TextButton({ done.forEach { s.delete(k, it) } }) { Text("Clear bought") }
                FilledIconButton({ edit = newItem() }) { Icon(Icons.Filled.Add, "New ${k.one}") }
            }
        }
        if (k == Kind.bills && all.isNotEmpty()) item {
            val now = Calendar.getInstance()
            val month = all.filter { b -> b.date?.toDate()?.let { Calendar.getInstance().apply { time = it } }?.let { it.get(Calendar.MONTH) == now.get(Calendar.MONTH) && it.get(Calendar.YEAR) == now.get(Calendar.YEAR) } ?: false }
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(k.color).padding(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Unpaid total", Modifier.weight(1f), color = Color.White.copy(alpha = .85f))
                    Text(money(open.sumOf { it.amount ?: 0.0 }), color = Color.White, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                }
                Text("This month ${money(month.sumOf { it.amount ?: 0.0 })}", color = Color.White.copy(alpha = .85f), style = MaterialTheme.typography.bodySmall)
            }
        }
        // Most-bought groceries (from the cart) not already on the list.
        val have = open.map { it.title.lowercase() }.toSet()
        val suggest = if (k == Kind.groceries) done.filter { it.title.lowercase() !in have }.groupingBy { it.title }.eachCount().entries.sortedByDescending { it.value }.take(5).map { it.key } else emptyList()
        if (suggest.isNotEmpty()) item {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                suggest.forEach { t -> AssistChip({ s.save(k, newItem(t)) }, { Text("$t again?") }) }
            }
        }
        if (!k.isNote) item {
            Card {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.Add, null, tint = k.color)
                    TextField(quick, { quick = it }, Modifier.weight(1f), placeholder = { Text("Add ${k.one}…") }, singleLine = true,
                        colors = TextFieldDefaults.colors(focusedContainerColor = Color.Transparent, unfocusedContainerColor = Color.Transparent,
                            focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions { if (quick.isNotBlank()) s.save(k, newItem(quick.trim())); quick = "" })
                }
            }
        }
        if (all.isEmpty()) item {
            Column(Modifier.fillMaxWidth().padding(40.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Tile(k.icon, k.color, 52)
                Text("No ${k.title.lowercase()} yet", fontWeight = FontWeight.SemiBold)
                Text("Add your first ${k.one} to share it with the household.", color = MaterialTheme.colorScheme.outline)
            }
        }
        if (k == Kind.groceries) AISLES.keys.forEach { a ->
            val l = open.filter { (it.aisle ?: guessAisle(it.title)) == a }
            if (l.isNotEmpty()) item {
                Text(a, Modifier.padding(start = 4.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.outline)
                Spacer(Modifier.height(6.dp))
                Card { l.forEachIndexed { n, i -> if (n > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant); ItemRow(s, k, i) { edit = it } } }
            }
        } else if (open.isNotEmpty()) item {
            Card { open.forEachIndexed { n, i -> if (n > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant); ItemRow(s, k, i) { edit = it } } }
        }
        if (done.isNotEmpty()) item {
            TextButton({ showDone = !showDone }) {
                Text("${if (k == Kind.groceries) "In cart" else "Completed"} · ${done.size}", fontWeight = FontWeight.SemiBold)
                Icon(if (showDone) Icons.Filled.KeyboardArrowDown else Icons.AutoMirrored.Filled.KeyboardArrowRight, null)
            }
        }
        if (showDone && done.isNotEmpty()) item {
            Card { done.forEachIndexed { n, i -> if (n > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant); ItemRow(s, k, i) { edit = it } } }
        }
    }
    edit?.let { Editor(k, it, { edit = null }, { s.save(k, it) }, it.id?.let { _ -> { s.delete(k, it) } }) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Editor(k: Kind, item: Item, close: () -> Unit, save: (Item) -> Unit, delete: (() -> Unit)?) {
    var it by remember { mutableStateOf(item) }
    var amount by remember { mutableStateOf(item.amount?.toString() ?: "") }
    var qty by remember { mutableStateOf(num(item.qty ?: 1.0)) }
    var picking by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = close, containerColor = MaterialTheme.colorScheme.surface) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 24.dp).imePadding(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Tile(k.icon, k.color, 26); Spacer(Modifier.width(10.dp))
                Text("${if (item.id == null) "New" else "Edit"} ${k.one}", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            }
            OutlinedTextField(it.title, { v -> it = it.copy(title = v) }, Modifier.fillMaxWidth(), label = { Text("Title") }, singleLine = true,
                textStyle = MaterialTheme.typography.titleMedium)
            if (k.hasDate) OutlinedButton({ picking = true }, Modifier.fillMaxWidth()) {
                Icon(Icons.Filled.DateRange, null, Modifier.size(18.dp)); Spacer(Modifier.width(8.dp)); Text(it.date?.let(::whenText) ?: "Add date")
            }
            if (k.repeats) Choice("Repeat", REPEAT.keys.toList(), it.every ?: "", { r -> REPEAT[r]!! }) { r ->
                it = it.copy(every = r.ifEmpty { null }, date = it.date ?: if (r.isNotEmpty()) Timestamp.now() else null) }
            if (k == Kind.groceries) Choice("Aisle", AISLES.keys.toList(), it.aisle ?: guessAisle(it.title), { a -> a }) { a -> it = it.copy(aisle = a) }
            if (k == Kind.groceries) {
                OutlinedTextField(qty, { v -> qty = v }, Modifier.fillMaxWidth(), label = { Text("Quantity") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true)
                Choice("Unit", UNITS, it.unit ?: "", { u -> u.ifEmpty { "items" } }) { u -> it = it.copy(unit = u.ifEmpty { null }) }
            }
            if (k == Kind.bills) OutlinedTextField(amount, { v -> amount = v }, Modifier.fillMaxWidth(), label = { Text("Amount") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true)
            OutlinedTextField(it.note, { v -> it = it.copy(note = v) }, Modifier.fillMaxWidth(), label = { Text(if (k.isNote) "Note" else "Notes") },
                minLines = if (k.isNote) 8 else 3)
            Row(verticalAlignment = Alignment.CenterVertically) {
                delete?.let { d -> TextButton({ d(); close() }) { Icon(Icons.Filled.Delete, null); Spacer(Modifier.width(6.dp)); Text("Delete") } }
                Spacer(Modifier.weight(1f))
                TextButton(close) { Text("Cancel") }
                Button({ save(it.copy(amount = amount.toDoubleOrNull(), qty = if (k == Kind.groceries) qty.toDoubleOrNull() else it.qty)); close() }, enabled = it.title.isNotBlank()) { Text("Save") }
            }
        }
    }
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

/* ---------- Welcome (once, after creating or joining) ---------- */

fun welcome(ctx: Context, on: Boolean) = ctx.getSharedPreferences("hb", Context.MODE_PRIVATE).edit().putBoolean("welcome", on).apply()
fun isWelcome(ctx: Context) = ctx.getSharedPreferences("hb", Context.MODE_PRIVATE).getBoolean("welcome", false)

@Composable
fun WelcomeDialog(s: Store, done: () -> Unit) {
    var shown by remember { mutableStateOf(true) }
    if (!shown) return
    val h = s.house ?: return
    val owner = h["ownerEmail"] == auth.currentUser?.email
    AlertDialog(onDismissRequest = {}, confirmButton = { Button({ shown = false; done() }) { Text("Start using HomeBase") } },
        title = { Text(if (owner) "${h["name"]} is ready" else "You're in") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (owner) {
                    Text("Invite the people you live with with this code:")
                    Text(h["joinCode"] as? String ?: "", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, letterSpacing = 4.sp)
                }
                Text("How it works", fontWeight = FontWeight.Bold)
                Text("Type in the box at the top of any list to add. Add milk twice and the count goes up instead. Tap an item to set a quantity (kg, packs, dozens), a due date or a repeat. Tick it off and everyone sees who did it; done items clear after 6 months (change it under Household).")
                Text("Say “Hey Google, open groceries on HomeBase”, long-press the app icon for shortcuts, share any text to HomeBase to add it to Groceries, and add the Today widget.")
                Text("Samsung: Bixby Routines and Quick Commands can open any HomeBase shortcut.", color = MaterialTheme.colorScheme.outline)
            }
        })
}

/* ---------- Household ---------- */

@Composable
fun HouseholdScreen(s: Store) {
    val h = s.house ?: return
    val clip = LocalClipboardManager.current
    val ctx = LocalContext.current
    val code = h["joinCode"] as? String ?: ""
    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp).widthIn(max = 640.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Header(h["name"] as? String ?: "Household", "${(h["members"] as? List<*>)?.size ?: 0} members")
        Card {
            Text("Invite someone", color = MaterialTheme.colorScheme.outline, style = MaterialTheme.typography.labelLarge)
            Text(code, style = MaterialTheme.typography.displaySmall, fontWeight = FontWeight.SemiBold, fontFamily = androidx.compose.ui.text.font.FontFamily.Serif,
                letterSpacing = 4.sp, modifier = Modifier.padding(vertical = 8.dp))
            Text("They enter this code in HomeBase, then you get a 6-digit code by email to confirm it's them.", color = MaterialTheme.colorScheme.outline,
                style = MaterialTheme.typography.bodyMedium)
            Spacer(Modifier.height(12.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton({ clip.setText(AnnotatedString(code)) }) { Text("Copy code") }
                Button({
                    ctx.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, "Join our HomeBase household with code $code"), null))
                }) { Icon(Icons.Filled.Share, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text("Share") }
            }
        }
        Card {
            Choice("Delete completed items after", CLEANUP.keys.map { it.toString() }, ((h["cleanupDays"] as? Number)?.toInt() ?: 180).toString(),
                { d -> CLEANUP[d.toInt()]!! }) { d -> db.collection("households").document(s.hid).update("cleanupDays", d.toInt()) }
        }
        Card {
            listOf("Owner" to (h["ownerEmail"] as? String ?: ""), "Signed in as" to (auth.currentUser?.email ?: "")).forEachIndexed { n, (k, v) ->
                if (n > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                Row(Modifier.padding(vertical = 10.dp)) {
                    Text(k, Modifier.weight(1f), color = MaterialTheme.colorScheme.outline)
                    Text(v, fontWeight = FontWeight.Medium)
                }
            }
        }
        TextButton({ auth.signOut() }) { Icon(Icons.AutoMirrored.Filled.ExitToApp, null); Spacer(Modifier.width(6.dp)); Text("Sign out") }
    }
}

@Composable
fun Choice(label: String, options: List<String>, value: String, name: (String) -> String, pick: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.outline)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            options.forEach { o -> FilterChip(o == value, { pick(o) }, { Text(name(o)) }) }
        }
    }
}
