package com.commharness.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.net.HttpURLConnection
import java.net.URL

@Serializable
private data class RoomBriefPayload(
    val conversation: ConversationRef,
    val window: List<WindowMessage>,
)

/**
 * Connects Android to either:
 * 1. Your Mac's Comm Harness bridge over LAN / Tailscale (OWN_DEVICES band), OR
 * 2. Local offline Tier 0 fallback if away from your Mac.
 */
class HarnessApiClient(
    private val macBridgeBaseUrl: String,
    private val bridgeToken: String,
) {
    private val json = Json { ignoreUnknownKeys = true }

    suspend fun fetchProactiveBrief(
        conversation: ConversationRef,
        window: List<WindowMessage>,
    ): ProactiveRoomBrief = withContext(Dispatchers.IO) {
        if (macBridgeBaseUrl.isBlank()) {
            return@withContext Tier0Engine.offlineBrief(conversation, window)
        }
        runCatching {
            val base = macBridgeBaseUrl.trimEnd('/')
            val conn = (URL("$base/v1/room/brief").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 2500
                readTimeout = 8000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                if (bridgeToken.isNotBlank()) {
                    setRequestProperty("Authorization", "Bearer $bridgeToken")
                }
            }
            val body = json.encodeToString(RoomBriefPayload.serializer(), RoomBriefPayload(conversation, window))
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            if (conn.responseCode in 200..299) {
                val resp = conn.inputStream.bufferedReader().readText()
                json.decodeFromString(ProactiveRoomBrief.serializer(), resp)
            } else {
                Tier0Engine.offlineBrief(conversation, window)
            }
        }.getOrElse {
            Tier0Engine.offlineBrief(conversation, window)
        }
    }
}
