package com.commharness.core

import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

@Serializable
data class EncryptedVaultEnvelope(
    val vaultId: String,
    val version: Int,
    val updatedAt: String,
    val nonceB64: String,
    val ciphertextB64: String,
    val tagB64: String,
)

@Serializable
data class PortableVaultBundle(
    val schemaVersion: Int = 2,
    val exportedAt: String = "",
    val machineName: String = "android",
    val profiles: List<JsonObject> = emptyList(),
    val memories: List<MemoryItem> = emptyList(),
    val decisions: List<DecisionRecord> = emptyList(),
    val openLoops: List<OpenLoopItem> = emptyList(),
    val voiceMarkdown: String = "",
)

/**
 * AES-256-GCM E2EE Sync client for Android.
 * Wire-compatible with Apple CryptoKit VaultSyncClient.swift and sync-server/server.mjs.
 */
object E2EESyncClient {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    fun encrypt(bundle: PortableVaultBundle, vaultId: String, version: Int, keyBase64: String, nowIso: String): EncryptedVaultEnvelope {
        val keyBytes = Base64.decode(keyBase64, Base64.DEFAULT)
        require(keyBytes.size == 32) { "Sync key must be 256-bit (32 bytes)" }

        val nonce = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(keyBytes, "AES"), GCMParameterSpec(128, nonce))

        val plaintext = json.encodeToString(PortableVaultBundle.serializer(), bundle).toByteArray(Charsets.UTF_8)
        val combined = cipher.doFinal(plaintext)
        // Java AES/GCM appends the 16-byte authentication tag at the end
        val ct = combined.copyOfRange(0, combined.size - 16)
        val tag = combined.copyOfRange(combined.size - 16, combined.size)

        return EncryptedVaultEnvelope(
            vaultId = vaultId,
            version = version,
            updatedAt = nowIso,
            nonceB64 = Base64.encodeToString(nonce, Base64.NO_WRAP),
            ciphertextB64 = Base64.encodeToString(ct, Base64.NO_WRAP),
            tagB64 = Base64.encodeToString(tag, Base64.NO_WRAP),
        )
    }

    fun decrypt(env: EncryptedVaultEnvelope, keyBase64: String): PortableVaultBundle {
        val keyBytes = Base64.decode(keyBase64, Base64.DEFAULT)
        val nonce = Base64.decode(env.nonceB64, Base64.DEFAULT)
        val ct = Base64.decode(env.ciphertextB64, Base64.DEFAULT)
        val tag = Base64.decode(env.tagB64, Base64.DEFAULT)

        val combined = ByteArray(ct.size + tag.size)
        System.arraycopy(ct, 0, combined, 0, ct.size)
        System.arraycopy(tag, 0, combined, ct.size, tag.size)

        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(keyBytes, "AES"), GCMParameterSpec(128, nonce))
        val plaintext = cipher.doFinal(combined).toString(Charsets.UTF_8)
        return json.decodeFromString(PortableVaultBundle.serializer(), plaintext)
    }

    suspend fun pull(syncServerUrl: String, vaultId: String, syncKeyB64: String, authToken: String): PortableVaultBundle? =
        withContext(Dispatchers.IO) {
            runCatching {
                val base = syncServerUrl.trimEnd('/')
                val conn = (URL("$base/v1/sync/$vaultId").openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 4000
                    readTimeout = 8000
                    setRequestProperty("Authorization", "Bearer $authToken")
                }
                if (conn.responseCode !in 200..299) return@runCatching null
                val raw = conn.inputStream.bufferedReader().readText()
                val env = json.decodeFromString(EncryptedVaultEnvelope.serializer(), raw)
                decrypt(env, syncKeyB64)
            }.getOrNull()
        }
}
