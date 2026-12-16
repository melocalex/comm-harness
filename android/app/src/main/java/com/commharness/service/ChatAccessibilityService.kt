package com.commharness.service

import android.accessibilityservice.AccessibilityService
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.text.InputType
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.app.NotificationCompat
import com.commharness.core.ConversationRef
import com.commharness.core.DecisionRecord
import com.commharness.core.HarnessApiClient
import com.commharness.core.PortableVaultStore
import com.commharness.core.ProactiveRoomBrief
import com.commharness.core.WindowMessage
import java.io.File
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Non-assistive personal accessibility service (installed via adb) for WhatsApp, Telegram, Slack, and Discord.
 * Proactively reads the active room BEFORE you type and displays a discreet top-right stealth pill
 * with wait-time recommendation and 1-tap suggested reply (never auto-sends).
 */
class ChatAccessibilityService : AccessibilityService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var windowManager: WindowManager? = null
    private var pillContainer: LinearLayout? = null
    private var pillLabel: TextView? = null
    private var detailBox: LinearLayout? = null
    private var summaryView: TextView? = null
    private var replyView: TextView? = null
    private var waitBtn: Button? = null

    private var lastRoomKey: String = ""
    private var currentBrief: ProactiveRoomBrief? = null
    private var currentStealth: Boolean = true
    private var expanded: Boolean = false
    private var activeBriefJob: Job? = null

    private val mask = Runnable {
        expanded = false
        detailBox?.visibility = LinearLayout.GONE
        replyView?.text = ""
    }

    private fun clearContext() {
        activeBriefJob?.cancel()
        currentBrief = null
        lastRoomKey = ""
        pillLabel?.removeCallbacks(mask)
        mask.run()
        summaryView?.text = ""
        pillContainer?.visibility = LinearLayout.GONE
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        ensureNotificationChannel()
        attachStealthPill()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val pkg = event?.packageName?.toString() ?: return
        val platform = when (pkg) {
            "com.whatsapp", "com.whatsapp.w4b" -> "whatsapp"
            "org.telegram.messenger", "org.telegram.messenger.web" -> "telegram"
            "com.Slack" -> "slack"
            "com.discord" -> "discord"
            else -> { if (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) clearContext(); return }
        }

        val root = rootInActiveWindow ?: return clearContext()
        if (root.packageName?.toString() != pkg) return clearContext()
        val field = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (field != null && !isComposer(field)) {
            return clearContext()
        }
        val extracted = extractVisibleTexts(root)
        if (extracted.size < 2) return clearContext()

        val roomTitle = extracted.first().take(42)
        val recentMsgs = extracted.drop(1).takeLast(6).map { WindowMessage(who = "them", text = it) }
        val lastLine = recentMsgs.lastOrNull()?.text?.take(48).orEmpty()
        val roomKey = "$pkg:${root.windowId}:$roomTitle::$lastLine"
        if (roomKey == lastRoomKey && currentStealth == getSharedPreferences("comm_harness_prefs", Context.MODE_PRIVATE).getBoolean("stealth_mode", true)) return
        clearContext()
        lastRoomKey = roomKey

        val prefs = getSharedPreferences("comm_harness_prefs", Context.MODE_PRIVATE)
        val macUrl = prefs.getString("mac_bridge_url", "") ?: ""
        val token = prefs.getString("bridge_token", "") ?: ""
        val geminiKey = prefs.getString("gemini_api_key", "") ?: ""
        val stealth = prefs.getBoolean("stealth_mode", true)
        currentStealth = stealth
        val voiceGuide = PortableVaultStore(File(filesDir, "comm-harness-vault")).loadVoiceMarkdown()

        val conv = ConversationRef(
            platform = platform,
            workspace = platform,
            conversationId = roomTitle.lowercase(),
            title = roomTitle,
            kind = "dm",
            keyStrength = "title",
        )

        activeBriefJob?.cancel()
        activeBriefJob = scope.launch {
            val client = HarnessApiClient(
                macBridgeBaseUrl = macUrl,
                bridgeToken = token,
                directGeminiApiKey = geminiKey,
                voiceGuide = voiceGuide,
            )
            val brief = client.fetchProactiveBrief(conv, recentMsgs)
            if (roomKey == lastRoomKey) {
                currentBrief = brief
                updatePillUI(brief, stealth)
            }
        }
    }

    override fun onInterrupt() {
        clearContext()
    }

    override fun onDestroy() {
        clearContext()
        super.onDestroy()
        removePill()
        scope.cancel()
    }

    private fun extractVisibleTexts(root: AccessibilityNodeInfo): List<String> {
        val out = mutableListOf<String>()
        fun walk(node: AccessibilityNodeInfo?, depth: Int) {
            if (node == null || depth > 12 || out.size >= 30) return
            if (node.isPassword || node.isEditable || !node.isVisibleToUser) return
            val txt = node.text?.toString()?.trim()
            if (!txt.isNullOrEmpty() && txt.length in 3..260 && !node.isEditable) {
                out.add(txt)
            }
            for (i in 0 until node.childCount) {
                walk(node.getChild(i), depth + 1)
            }
        }
        walk(root, 0)
        return out.distinct()
    }

    private fun attachStealthPill() {
        if (pillContainer != null) return
        val bg = GradientDrawable().apply {
            setColor(Color.parseColor("#E6161618"))
            cornerRadius = 18f
            setStroke(2, Color.parseColor("#34343A"))
        }

        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = bg
            setPadding(24, 14, 24, 14)
        }

        val header = TextView(this).apply {
            text = "· ready"
            textSize = 12f
            setTextColor(Color.parseColor("#D4D4D8"))
            setOnClickListener {
                removeCallbacks(mask)
                if (expanded) { mask.run(); return@setOnClickListener }
                val brief = currentBrief ?: return@setOnClickListener
                expanded = true
                replyView?.text = brief.suggestedReply
                detailBox?.visibility = LinearLayout.VISIBLE
                if (currentStealth) postDelayed(mask, 10_000L)
            }
        }
        pillLabel = header
        container.addView(header)

        val details = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            visibility = LinearLayout.GONE
            setPadding(0, 12, 0, 0)
        }
        summaryView = TextView(this).apply {
            textSize = 11.5f
            setTextColor(Color.parseColor("#A1A1AA"))
        }
        replyView = TextView(this).apply {
            textSize = 12.5f
            setTextColor(Color.WHITE)
            setPadding(0, 8, 0, 10)
        }

        val btnRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val insertBtn = Button(this).apply {
            text = "Insert"
            textSize = 11f
            setOnClickListener {
                val shown = replyView?.text?.toString()
                if (!shown.isNullOrBlank()) insertReplyIntoActiveComposer(shown)
            }
        }
        val copyBtn = Button(this).apply {
            text = "Buy Time"
            textSize = 11f
            setOnClickListener {
                val bt = currentBrief?.buyTimeReply ?: return@setOnClickListener
                if (replyView?.text?.toString() == bt) {
                    insertReplyIntoActiveComposer(bt)
                } else {
                    // Always preview the exact Buy Time wording before inserting
                    replyView?.text = bt
                    if (currentStealth) {
                        pillLabel?.removeCallbacks(mask)
                        pillLabel?.postDelayed(mask, 10_000L)
                    }
                }
            }
        }
        val waitActionBtn = Button(this).apply {
            text = "Wait 15m"
            textSize = 11f
            setOnClickListener { scheduleWaitReminder() }
        }
        waitBtn = waitActionBtn
        btnRow.addView(insertBtn)
        btnRow.addView(copyBtn)
        btnRow.addView(waitActionBtn)

        details.addView(summaryView)
        details.addView(replyView)
        details.addView(btnRow)
        detailBox = details
        container.addView(details)

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = 24
            y = 140 // Top-right below status bar: never covers input box, keyboard, or Send button
        }

        windowManager?.addView(container, params)
        container.visibility = LinearLayout.GONE
        pillContainer = container
    }

    private fun updatePillUI(brief: ProactiveRoomBrief, stealth: Boolean) {
        pillLabel?.text = if (stealth) "· ${brief.stealthWaitLabel}" else "● ${brief.waitLabel} · ${brief.roomMood}"
        summaryView?.text = if (stealth) "Suggested phrasing ready" else brief.summary
        pillContainer?.visibility = LinearLayout.VISIBLE
        val mins = if (brief.recommendedWaitMinutes > 0) brief.recommendedWaitMinutes else 15
        waitBtn?.text = if (mins >= 60) "Wait ${mins / 60}h" else "Wait ${mins}m"
    }

    private fun ensureNotificationChannel() {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            "wait_reminders",
            "Wait Timer Reminders",
            NotificationManager.IMPORTANCE_DEFAULT,
        )
        nm.createNotificationChannel(channel)
    }

    private fun scheduleWaitReminder() {
        val brief = currentBrief ?: return
        val mins = if (brief.recommendedWaitMinutes > 0) brief.recommendedWaitMinutes else 15
        val nowIso = Instant.now().toString()
        val vault = PortableVaultStore(File(filesDir, "comm-harness-vault"))
        val stealth = currentStealth || getSharedPreferences("comm_harness_prefs", Context.MODE_PRIVATE).getBoolean("stealth_mode", true)
        if (!stealth) vault.appendDecision(
            DecisionRecord(
                id = UUID.randomUUID().toString(),
                title = "Wait ${mins}m — ${brief.roomTitle}",
                situation = brief.summary,
                choice = "wait",
                status = "waiting",
                reasoning = "Deferred from Android stealth pill.",
                createdAt = nowIso,
                updatedAt = nowIso,
            )
        )
        pillLabel?.removeCallbacks(mask)
        mask.run()
        val toastText = if (currentStealth) "Timer set (${mins}m)" else "Wait reminder set for ${mins}m"
        Toast.makeText(this, toastText, Toast.LENGTH_SHORT).show()

        val roomTitle = if (stealth) "Reminder" else brief.roomTitle
        val intent = Intent(this, WaitReminderReceiver::class.java).apply {
            putExtra("roomTitle", roomTitle)
            putExtra("stealth", stealth)
            putExtra("mins", mins)
        }
        val pending = PendingIntent.getBroadcast(
            this, brief.roomTitle.hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val alarm = getSystemService(ALARM_SERVICE) as AlarmManager
        alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, System.currentTimeMillis() + mins * 60_000L, pending)
    }

    private fun isComposer(node: AccessibilityNodeInfo): Boolean {
        if (!node.isEditable || !node.isFocused || !node.isVisibleToUser || node.isPassword) return false
        val type = node.inputType
        if (type and InputType.TYPE_MASK_CLASS != InputType.TYPE_CLASS_TEXT) return false
        if (type and InputType.TYPE_MASK_VARIATION !in setOf(InputType.TYPE_TEXT_VARIATION_NORMAL,
                InputType.TYPE_TEXT_VARIATION_SHORT_MESSAGE, InputType.TYPE_TEXT_VARIATION_LONG_MESSAGE)) return false
        val label = listOfNotNull(node.viewIdResourceName, node.hintText).joinToString(" ").lowercase()
        if (listOf("search", "buscar", "pesquis", "password", "otp", "pin", "senha", "url", "verification").any(label::contains)) return false
        return Regex("\\b(message|mensagem|mensaje|entry)\\b|message_input|chat_input").containsMatchIn(label)
    }

    private fun insertReplyIntoActiveComposer(text: String?) {
        if (text.isNullOrBlank() || currentBrief == null) return
        val root = rootInActiveWindow ?: return
        val editable = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        val lines = extractVisibleTexts(root)
        val key = "${root.packageName}:${root.windowId}:${lines.firstOrNull()?.take(42)}::${lines.lastOrNull()?.take(48)}"
        if (editable != null && isComposer(editable) && key == lastRoomKey && editable.text.isNullOrBlank()) {
            val args = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
            }
            if (editable.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) {
                pillLabel?.removeCallbacks(mask)
                mask.run()
                return
            }
        }
        Toast.makeText(this, "Focus an empty message field in the original chat.", Toast.LENGTH_SHORT).show()
    }

    private fun removePill() {
        pillContainer?.let { runCatching { windowManager?.removeView(it) } }
        pillContainer = null
    }
}
