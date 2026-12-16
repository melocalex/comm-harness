package com.commharness

import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import com.commharness.core.ConversationRef
import com.commharness.core.Tier0Engine
import com.commharness.core.WindowMessage

/**
 * M4 Protected Drafting Mode for Android.
 * Keeps the draft strictly inside a CGuard-owned editor until local safety checks pass
 * and the user explicitly approves transfer. Never auto-sends and never silently copies
 * private text onto the shared clipboard.
 */
class ProtectedDraftActivity : AppCompatActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val scroll = ScrollView(this).apply { setBackgroundColor(Color.parseColor("#0F0F12")) }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 56, 48, 48)
        }

        val title = TextView(this).apply {
            text = "Protected Drafting Mode"
            textSize = 20f
            setTextColor(Color.parseColor("#ECECEF"))
        }
        val subtitle = TextView(this).apply {
            text = "Draft stays inside CGuard until reviewed. Transfer shares to your chosen app unsent — never auto-sends."
            textSize = 12.5f
            setTextColor(Color.parseColor("#9B9CA6"))
            setPadding(0, 8, 0, 20)
        }

        val recipientInput = EditText(this).apply {
            hint = "Verified recipient or group (required before transfer)"
            setTextColor(Color.WHITE)
            setHintTextColor(Color.GRAY)
            textSize = 13.5f
        }

        val draftInput = EditText(this).apply {
            hint = "Write your draft here..."
            setTextColor(Color.WHITE)
            setHintTextColor(Color.GRAY)
            minLines = 5
            textSize = 14f
        }

        val statusView = TextView(this).apply {
            text = "Status: Local draft (unsent)"
            textSize = 12.5f
            setTextColor(Color.parseColor("#F5C469"))
            setPadding(0, 14, 0, 14)
        }

        var lastCheckedText = ""
        var lastCheckedRecipient = ""
        var lastCheckSafe = false
        val secretPattern = Regex("(\\bsk-[A-Za-z0-9_-]{16,}\\b|\\bAIza[0-9A-Za-z_-]{20,}\\b|\\bgh[pousr]_[A-Za-z0-9]{20,}\\b|\\bxox[baprs]-[A-Za-z0-9-]{12,}\\b|-----BEGIN [A-Z ]*PRIVATE KEY-----)")

        val checkBtn = Button(this).apply {
            text = "Run Local Safety Check"
            setOnClickListener {
                val text = draftInput.text.toString().trim()
                val recipient = recipientInput.text.toString().trim()
                if (text.isEmpty()) {
                    statusView.text = "Status: Empty draft"
                    lastCheckSafe = false
                    return@setOnClickListener
                }
                val conv = ConversationRef(
                    platform = "android",
                    conversationId = recipient.ifBlank { "unverified" },
                    title = recipient.ifBlank { "Unverified recipient" },
                )
                val brief = Tier0Engine.offlineBrief(conv, listOf(WindowMessage(who = "me", text = text)))
                val hasInsult = Tier0Engine.isDirectInsult(text)
                val hasSecret = secretPattern.containsMatchIn(text)
                lastCheckedText = text
                lastCheckedRecipient = recipient
                if (hasSecret) {
                    lastCheckSafe = false
                    statusView.text = "Held: Possible API key or credential detected (masked). Remove before transferring."
                    statusView.setTextColor(Color.parseColor("#FCA5A5"))
                } else if (hasInsult) {
                    lastCheckSafe = false
                    statusView.text = "Held: Direct insult detected — rewrite before transferring. Suggested timing: ${brief.waitLabel}"
                    statusView.setTextColor(Color.parseColor("#FCA5A5"))
                } else if (recipient.isBlank()) {
                    lastCheckSafe = false
                    statusView.text = "Fail-closed: Enter and verify the recipient before transfer."
                    statusView.setTextColor(Color.parseColor("#F5C469"))
                } else {
                    lastCheckSafe = true
                    statusView.text = "Checked clean for '$recipient' (${brief.waitLabel}). Ready for manual transfer."
                    statusView.setTextColor(Color.parseColor("#8CE0AD"))
                }
            }
        }

        val transferBtn = Button(this).apply {
            text = "Approve & Transfer Draft (Unsent)"
            setOnClickListener {
                val liveText = draftInput.text.toString().trim()
                val recipient = recipientInput.text.toString().trim()
                if (!lastCheckSafe || liveText != lastCheckedText || recipient != lastCheckedRecipient || recipient.isBlank()) {
                    Toast.makeText(
                        this@ProtectedDraftActivity,
                        "Re-run Local Safety Check after any draft or recipient edit.",
                        Toast.LENGTH_SHORT
                    ).show()
                    return@setOnClickListener
                }
                val stealth = getSharedPreferences("comm_harness_prefs", MODE_PRIVATE).getBoolean("stealth_mode", true)
                // Explicit share chooser — leaves text unsent inside target app; never silently touches clipboard!
                val shareIntent = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, liveText)
                }
                val chooserTitle = if (stealth) "Transfer unsent draft" else "Transfer unsent draft for $recipient"
                startActivity(Intent.createChooser(shareIntent, chooserTitle))
            }
        }

        listOf(title, subtitle, recipientInput, draftInput, statusView, checkBtn, transferBtn).forEach {
            root.addView(it)
        }
        scroll.addView(root)
        setContentView(scroll)
    }
}
