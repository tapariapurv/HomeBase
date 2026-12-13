package com.purvt.homebase

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import androidx.core.app.NotificationCompat
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/** Shows FCM pushes while the app is open (the system shows them when it's in the background). */
class Push : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        val uid = FirebaseAuth.getInstance().currentUser?.uid ?: return
        FirebaseFirestore.getInstance().collection("users").document(uid).update("fcmTokens", FieldValue.arrayUnion(token))
    }
    override fun onMessageReceived(m: RemoteMessage) {
        val n = m.notification ?: return
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("home", "Household", NotificationManager.IMPORTANCE_DEFAULT))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        nm.notify(System.currentTimeMillis().toInt(), NotificationCompat.Builder(this, "home")
            .setSmallIcon(android.R.drawable.ic_popup_reminder).setContentTitle(n.title).setContentText(n.body)
            .setContentIntent(open).setAutoCancel(true).build())
    }
}
