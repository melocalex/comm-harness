package com.commharness.service

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat

class WaitReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val roomTitle = intent.getStringExtra("roomTitle") ?: "Chat"
        val stealth = intent.getBooleanExtra("stealth", true) ||
            context.getSharedPreferences("comm_harness_prefs", Context.MODE_PRIVATE).getBoolean("stealth_mode", true)
        val mins = intent.getIntExtra("mins", 15)
        val notification = NotificationCompat.Builder(context, "wait_reminders")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(if (stealth) "Reminder" else "Ready to reply: $roomTitle")
            .setContentText(if (stealth) "Check saved note" else "Wait window (${mins}m) finished. Review calmly before replying.")
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .build()
        (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
            .notify(roomTitle.hashCode(), notification)
    }
}
