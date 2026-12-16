package com.commharness.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.HttpURLConnection
import java.net.URL

@Serializable
private data class RoomBriefPayload(
    val conversation: ConversationRef,
    val window: List<WindowMessage>,
)

/**
 * 3-tier Android backend router:
 * 1. Your Mac's Comm Harness bridge over LAN / Tailscale (OWN_DEVICES band), OR
 * 2. Direct Gemini 3.5 Flash Lite API using your synced portable voice.md when away from Mac, OR
 * 3. Instant offline Tier 0 fallback (< 1ms, zero network).
 */
class HarnessApiClient(
    private val macBridgeBaseUrl: String,
    private val bridgeToken: String,
    private val directGeminiApiKey: String = "",
    private val geminiModel: String = "gemini-3.5-flash-lite",
    private val voiceGuide: String = "",
) {
    private val json = Json { ignoreUnknownKeys = true }

    suspend fun fetchProactiveBrief(
        conversation: ConversationRef,
        window: List<WindowMessage>,
    ): ProactiveRoomBrief = withContext(Dispatchers.IO) {
        // Tier 1: Try Mac Bridge (OWN_DEVICES)
        if (macBridgeBaseUrl.isNotBlank()) {
            val fromMac = runCatching {
                val base = macBridgeBaseUrl.trimEnd('/')
                val conn = (URL("$base/v1/room/brief").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 2000
                    readTimeout = 8000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    if (bridgeToken.isNotBlank()) setRequestProperty("Authorization", "Bearer $bridgeToken")
                }
                val body = json.encodeToString(RoomBriefPayload.serializer(), RoomBriefPayload(conversation, window))
                conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                if (conn.responseCode in 200..299) {
                    json.decodeFromString(ProactiveRoomBrief.serializer(), conn.inputStream.bufferedReader().readText())
                } else null
            }.getOrNull()
            if (fromMac != null) return@withContext fromMac
        }

        // Tier 2: Direct Gemini 3.5 Flash Lite API when away from Mac
        if (directGeminiApiKey.isNotBlank()) {
            val fromGemini = callDirectGeminiBrief(conversation, window)
            if (fromGemini != null) return@withContext fromGemini
        }

        // Tier 3: Offline Tier 0 fallback
        Tier0Engine.offlineBrief(conversation, window)
    }

    private fun callDirectGeminiBrief(
        conversation: ConversationRef,
        window: List<WindowMessage>,
    ): ProactiveRoomBrief? = runCatching {
        val modelPath = if (geminiModel.startsWith("models/")) geminiModel else "models/$geminiModel"
        val url = URL("https://generativelanguage.googleapis.com/v1beta/$modelPath:generateContent")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 4000
            readTimeout = 10000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("x-goog-api-key", directGeminiApiKey)
        }

        val rawChatText = window.takeLast(8).joinToString("\n") { "${it.who}: ${it.text}" }
        if (containsSecret(rawChatText) || containsSecret(voiceGuide)) return@runCatching null
        val chatText = redactPII(rawChatText)
        val safeVoice = redactPII(voiceGuide)
        val voiceMode = if (conversation.platform == "slack") "LEADER" else "CASUAL"
        val sys = "Read this mobile chat BEFORE the user replies. Match language (pt-BR, en, or es). Never use em-dashes, emoji, or corporate AI fluff. Return ONLY JSON: {\"room_mood\":\"calm|pressured|tense|heated\",\"recommended_wait_minutes\":0|15|60|180|720|-1,\"summary\":\"1 short line\",\"suggested_reply\":\"short natural human reply in $voiceMode voice\",\"buy_time_reply\":\"short natural buy-time reply\"}"
        val prompt = "ROOM_DATA: ${redactPII(conversation.title)} (${conversation.platform})\nVOICE_DATA: ${safeVoice.take(900)}\nCHAT_DATA:\n$chatText"

        val payload = """
            {
              "system_instruction": {"parts": [{"text": ${jsonEscape(sys)}}]},
              "contents": [{"role": "user", "parts": [{"text": ${jsonEscape(prompt)}}]}],
              "generationConfig": {"temperature": 0.3, "maxOutputTokens": 300, "responseMimeType": "application/json"}
            }
        """.trimIndent()

        conn.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
        if (conn.responseCode !in 200..299) return@runCatching null

        val root = json.parseToJsonElement(conn.inputStream.bufferedReader().readText()).jsonObject
        val text = root["candidates"]?.jsonArray?.firstOrNull()?.jsonObject
            ?.get("content")?.jsonObject
            ?.get("parts")?.jsonArray?.firstOrNull()?.jsonObject
            ?.get("text")?.jsonPrimitive?.content ?: return@runCatching null

        val parsed = json.parseToJsonElement(text.substringAfter("{").let { "{$it" }.substringBeforeLast("}") + "}").jsonObject
        val mins = parsed["recommended_wait_minutes"]?.jsonPrimitive?.content?.toIntOrNull() ?: 0
        val waitLabel = when {
            mins < 0 -> "Skip / Stay silent"
            mins == 0 -> "Reply now"
            mins < 60 -> "Wait ${mins}m"
            mins < 480 -> "Wait ${mins / 60}h"
            else -> "Wait until tomorrow"
        }
        val stealthLabel = when {
            mins < 0 -> "skip"
            mins == 0 -> "now"
            mins < 60 -> "wait ${mins}m"
            mins < 480 -> "wait ${mins / 60}h"
            else -> "tomorrow"
        }

        ProactiveRoomBrief(
            roomTitle = conversation.title,
            voiceMode = voiceMode,
            roomMood = parsed["room_mood"]?.jsonPrimitive?.content ?: "calm",
            recommendedWaitMinutes = mins,
            waitLabel = waitLabel,
            stealthWaitLabel = stealthLabel,
            summary = parsed["summary"]?.jsonPrimitive?.content ?: "",
            suggestedReply = (parsed["suggested_reply"]?.jsonPrimitive?.content ?: "").replace("—", ","),
            buyTimeReply = (parsed["buy_time_reply"]?.jsonPrimitive?.content ?: "").replace("—", ","),
            providerId = "cloud.gemini.$geminiModel",
        )
    }.getOrNull()

    private fun jsonEscape(s: String): String =
        "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\r", "") + "\""

    private fun containsSecret(value: String): Boolean = Regex(
        "(?i)(sk-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{20,}|xox[baprs]-[0-9A-Za-z-]{10,}|bearer\\s+[A-Za-z0-9._~+/=-]{8,})"
    ).containsMatchIn(value)

    private fun redactPII(value: String): String = value
        .replace(Regex("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"), "[EMAIL]")
        .replace(Regex("(?:\\+?\\d[\\d ()-]{7,}\\d)"), "[PHONE]")
}
