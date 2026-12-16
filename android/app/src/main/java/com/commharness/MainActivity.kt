package com.commharness

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.provider.Settings
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity

class MainActivity : AppCompatActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val prefs = getSharedPreferences("comm_harness_prefs", Context.MODE_PRIVATE)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#0F0F0F"))
            setPadding(48, 72, 48, 48)
        }

        val title = TextView(this).apply {
            text = "Draft Helper (Android)"
            textSize = 20f
            setTextColor(Color.parseColor("#F0F0F2"))
        }

        val subtitle = TextView(this).apply {
            text = "Proactive room reader for WhatsApp, Telegram, Slack & Discord. Shares your portable Second Brain via Mac LAN/Tailscale or Syncthing."
            textSize = 13f
            setTextColor(Color.parseColor("#92929A"))
            setPadding(0, 12, 0, 28)
        }

        val macUrlInput = EditText(this).apply {
            hint = "Mac Bridge URL (e.g. http://100.x.y.z:48123)"
            setText(prefs.getString("mac_bridge_url", ""))
            setTextColor(Color.WHITE)
            setHintTextColor(Color.GRAY)
        }

        val tokenInput = EditText(this).apply {
            hint = "Bridge Token"
            setText(prefs.getString("bridge_token", ""))
            setTextColor(Color.WHITE)
            setHintTextColor(Color.GRAY)
        }

        val stealthSwitch = Switch(this).apply {
            text = "Office / Stealth Mode"
            setTextColor(Color.WHITE)
            isChecked = prefs.getBoolean("stealth_mode", true)
            setPadding(0, 20, 0, 20)
        }

        val saveBtn = Button(this).apply {
            text = "Save Settings"
            setOnClickListener {
                prefs.edit()
                    .putString("mac_bridge_url", macUrlInput.text.toString().trim())
                    .putString("bridge_token", tokenInput.text.toString().trim())
                    .putBoolean("stealth_mode", stealthSwitch.isChecked)
                    .apply()
                Toast.makeText(this@MainActivity, "Saved.", Toast.LENGTH_SHORT).show()
            }
        }

        val a11yBtn = Button(this).apply {
            text = "Enable Accessibility Service"
            setOnClickListener {
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            }
        }

        root.addView(title)
        root.addView(subtitle)
        root.addView(macUrlInput)
        root.addView(tokenInput)
        root.addView(stealthSwitch)
        root.addView(saveBtn)
        root.addView(a11yBtn)
        setContentView(root)
    }
}
