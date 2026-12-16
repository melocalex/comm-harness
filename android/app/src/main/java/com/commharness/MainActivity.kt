package com.commharness

import android.Manifest
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import com.commharness.core.E2EESyncClient
import com.commharness.core.PortableVaultStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File

class MainActivity : AppCompatActivity() {
    private val scope = CoroutineScope(Dispatchers.Main)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 101)
        }

        val prefs = getSharedPreferences("comm_harness_prefs", Context.MODE_PRIVATE)
        val vaultDir = File(filesDir, "comm-harness-vault")
        val vault = PortableVaultStore(vaultDir)

        val scroll = ScrollView(this).apply {
            setBackgroundColor(Color.parseColor("#0F0F0F"))
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 64, 48, 48)
        }

        val title = TextView(this).apply {
            text = "Draft Helper (Android)"
            textSize = 20f
            setTextColor(Color.parseColor("#F0F0F2"))
        }

        val subtitle = TextView(this).apply {
            text = "Proactive room reader for WhatsApp, Telegram, Slack & Discord. Connects to Mac (LAN/Tailscale), direct Gemini 3.5 Flash Lite, and E2EE Sync."
            textSize = 13f
            setTextColor(Color.parseColor("#92929A"))
            setPadding(0, 10, 0, 20)
        }

        val macUrlInput = makeInput("Mac Bridge URL (e.g. http://100.x.y.z:48123)", prefs.getString("mac_bridge_url", ""))
        val tokenInput = makeInput("Mac Bridge Token", prefs.getString("bridge_token", ""))
        val geminiKeyInput = makeInput("Direct Gemini API Key (used when away from Mac)", prefs.getString("gemini_api_key", ""))
        val syncUrlInput = makeInput("E2EE Sync Server URL", prefs.getString("sync_server_url", ""))
        val syncVaultInput = makeInput("Sync Vault ID", prefs.getString("sync_vault_id", ""))
        val syncKeyInput = makeInput("Sync AES-256 Key (Base64)", prefs.getString("sync_key_b64", ""))
        val syncTokenInput = makeInput("Sync Auth Token", prefs.getString("sync_auth_token", ""))

        val stealthSwitch = Switch(this).apply {
            text = "Office / Stealth Mode"
            setTextColor(Color.WHITE)
            isChecked = prefs.getBoolean("stealth_mode", true)
            setPadding(0, 16, 0, 16)
        }

        val pastePairingBtn = Button(this).apply {
            text = "Paste Pairing JSON from Mac Clipboard"
            setOnClickListener {
                val cm = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
                val clip = cm.primaryClip?.getItemAt(0)?.text?.toString() ?: ""
                runCatching {
                    val obj = Json.parseToJsonElement(clip).jsonObject
                    macUrlInput.setText(obj["macBridgeURL"]?.jsonPrimitive?.content ?: "")
                    tokenInput.setText(obj["bridgeToken"]?.jsonPrimitive?.content ?: "")
                    syncUrlInput.setText(obj["syncServerURL"]?.jsonPrimitive?.content ?: "")
                    syncVaultInput.setText(obj["syncVaultId"]?.jsonPrimitive?.content ?: "")
                    syncKeyInput.setText(obj["syncKeyBase64"]?.jsonPrimitive?.content ?: "")
                    syncTokenInput.setText(obj["syncAuthToken"]?.jsonPrimitive?.content ?: "")
                    Toast.makeText(this@MainActivity, "Pairing loaded! Tap Save Settings.", Toast.LENGTH_SHORT).show()
                }.onFailure {
                    Toast.makeText(this@MainActivity, "Clipboard does not contain valid Pairing JSON.", Toast.LENGTH_SHORT).show()
                }
            }
        }

        val saveBtn = Button(this).apply {
            text = "Save Settings"
            setOnClickListener {
                prefs.edit()
                    .putString("mac_bridge_url", macUrlInput.text.toString().trim())
                    .putString("bridge_token", tokenInput.text.toString().trim())
                    .putString("gemini_api_key", geminiKeyInput.text.toString().trim())
                    .putString("sync_server_url", syncUrlInput.text.toString().trim())
                    .putString("sync_vault_id", syncVaultInput.text.toString().trim())
                    .putString("sync_key_b64", syncKeyInput.text.toString().trim())
                    .putString("sync_auth_token", syncTokenInput.text.toString().trim())
                    .putBoolean("stealth_mode", stealthSwitch.isChecked)
                    .apply()
                Toast.makeText(this@MainActivity, "Settings saved.", Toast.LENGTH_SHORT).show()
            }
        }

        val vaultInfo = TextView(this).apply {
            text = "Local Vault: ${vault.loadMemories().size} memories · ${vault.loadOpenLoops().size} loops"
            textSize = 11.5f
            setTextColor(Color.parseColor("#71717A"))
            setPadding(0, 16, 0, 0)
        }

        val syncPullBtn = Button(this).apply {
            text = "Pull Encrypted Vault (E2EE)"
            setOnClickListener {
                val url = syncUrlInput.text.toString().trim()
                val vid = syncVaultInput.text.toString().trim()
                val key = syncKeyInput.text.toString().trim()
                val tok = syncTokenInput.text.toString().trim()
                if (url.isBlank() || vid.isBlank() || key.isBlank()) {
                    Toast.makeText(this@MainActivity, "Fill Sync URL, Vault ID, and Key first.", Toast.LENGTH_SHORT).show()
                    return@setOnClickListener
                }
                scope.launch {
                    val bundle = E2EESyncClient.pull(url, vid, key, tok)
                    if (bundle != null) {
                        vault.saveBundle(bundle)
                        vaultInfo.text = "Local Vault: ${vault.loadMemories().size} memories · ${vault.loadOpenLoops().size} loops"
                        Toast.makeText(
                            this@MainActivity,
                            "Synced! ${bundle.memories.size} memories, ${bundle.openLoops.size} loops.",
                            Toast.LENGTH_LONG
                        ).show()
                    } else {
                        Toast.makeText(this@MainActivity, "Sync pull failed.", Toast.LENGTH_SHORT).show()
                    }
                }
            }
        }

        val a11yBtn = Button(this).apply {
            text = "Enable Accessibility Service"
            setOnClickListener {
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            }
        }

        listOf(
            title, subtitle, pastePairingBtn,
            macUrlInput, tokenInput, geminiKeyInput,
            syncUrlInput, syncVaultInput, syncKeyInput, syncTokenInput,
            stealthSwitch, saveBtn, syncPullBtn, a11yBtn, vaultInfo
        ).forEach { root.addView(it) }

        scroll.addView(root)
        setContentView(scroll)
    }

    private fun makeInput(hintText: String, initial: String?): EditText =
        EditText(this).apply {
            hint = hintText
            setText(initial ?: "")
            setTextColor(Color.WHITE)
            setHintTextColor(Color.GRAY)
            textSize = 13f
        }
}
