package com.purvt.homebase

import android.content.Context
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.*
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.layout.*
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.tasks.await
import java.util.Calendar
import java.util.Date

/** Home/lock screen widget: next meal, today's meals, open tasks and groceries. Reads Firestore (offline cache) directly. */
class TodayWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val data = runCatching { load() }.getOrNull()
        provideContent {
            GlanceTheme {
                Column(GlanceModifier.fillMaxSize().background(GlanceTheme.colors.widgetBackground).cornerRadius(20.dp).padding(14.dp)
                    .clickable(actionStartActivity<MainActivity>())) {
                    if (data == null) { Text("Open HomeBase to sign in", style = TextStyle(color = GlanceTheme.colors.onSurface)); return@Column }
                    val (meals, tasks, groceries) = data
                    val h = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
                    val next = if (h < 10) "breakfast" else if (h < 15) "lunch" else "dinner"
                    Text(next.replaceFirstChar { it.uppercase() }, style = TextStyle(color = GlanceTheme.colors.primary, fontWeight = FontWeight.Bold, fontSize = 12.sp))
                    Text(meals[next].orEmpty().ifEmpty { "Not planned" }, style = TextStyle(color = GlanceTheme.colors.onSurface, fontWeight = FontWeight.Bold, fontSize = 17.sp), maxLines = 2)
                    Spacer(GlanceModifier.height(8.dp))
                    tasks.take(3).forEach { Text("○ $it", style = TextStyle(color = GlanceTheme.colors.onSurface, fontSize = 13.sp), maxLines = 1) }
                    Spacer(GlanceModifier.defaultWeight())
                    Text("✓ ${tasks.size} tasks   🛒 ${groceries.size} groceries", style = TextStyle(color = GlanceTheme.colors.onSurfaceVariant, fontSize = 12.sp))
                }
            }
        }
    }

    private suspend fun load(): Triple<Map<String, String>, List<String>, List<String>> {
        val uid = FirebaseAuth.getInstance().currentUser!!.uid
        val db = FirebaseFirestore.getInstance()
        val hid = db.collection("users").document(uid).get().await().getString("householdId")!!
        val root = db.collection("households").document(hid)
        val meal = root.collection("meals").document(dayKey(Date())).get().await()
        suspend fun open(k: String) = root.collection(k).whereEqualTo("done", false).get().await().documents.mapNotNull { d ->
            d.getString("title")?.plus(if (d.getString("every") != null) "  ↻" else Item(qty = d.getDouble("qty"), unit = d.getString("unit")).qtyLabel?.let { "  $it" } ?: "") }
        return Triple(SLOTS.associateWith { meal.getString(it).orEmpty() }, open("tasks"), open("groceries"))
    }
}

class TodayWidgetReceiver : GlanceAppWidgetReceiver() { override val glanceAppWidget = TodayWidget() }
