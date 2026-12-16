package com.commharness.core

import kotlinx.serialization.json.Json
import java.io.File

/**
 * Plain-text portable Second Brain Vault reader/writer on Android.
 * Matches the exact macOS ~/.comm-harness-vault/ JSONL + Markdown format
 * so Syncthing or Git syncs cleanly across Mac and Android.
 */
class PortableVaultStore(private val vaultDir: File) {
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    init {
        if (!vaultDir.exists()) vaultDir.mkdirs()
    }

    fun loadVoiceMarkdown(): String {
        val f = File(vaultDir, "voice.md")
        return if (f.exists()) f.readText() else ""
    }

    fun loadMemories(): List<MemoryItem> {
        val f = File(vaultDir, "memories.jsonl")
        if (!f.exists()) return emptyList()
        return f.readLines()
            .filter { it.isNotBlank() }
            .mapNotNull { runCatching { json.decodeFromString<MemoryItem>(it) }.getOrNull() }
            .filter { !it.deleted }
    }

    fun loadOpenLoops(): List<OpenLoopItem> {
        val f = File(vaultDir, "open_loops.jsonl")
        if (!f.exists()) return emptyList()
        return f.readLines()
            .filter { it.isNotBlank() }
            .mapNotNull { runCatching { json.decodeFromString<OpenLoopItem>(it) }.getOrNull() }
    }

    fun appendDecision(record: DecisionRecord) {
        val f = File(vaultDir, "decisions.jsonl")
        f.appendText(json.encodeToString(DecisionRecord.serializer(), record) + "\n")
    }

    fun saveBundle(bundle: PortableVaultBundle) {
        if (bundle.voiceMarkdown.isNotBlank()) {
            File(vaultDir, "voice.md").writeText(bundle.voiceMarkdown)
        }
        if (bundle.memories.isNotEmpty()) {
            val text = bundle.memories.joinToString("\n") { json.encodeToString(MemoryItem.serializer(), it) } + "\n"
            File(vaultDir, "memories.jsonl").writeText(text)
        }
        if (bundle.openLoops.isNotEmpty()) {
            val text = bundle.openLoops.joinToString("\n") { json.encodeToString(OpenLoopItem.serializer(), it) } + "\n"
            File(vaultDir, "open_loops.jsonl").writeText(text)
        }
        if (bundle.decisions.isNotEmpty()) {
            val text = bundle.decisions.joinToString("\n") { json.encodeToString(DecisionRecord.serializer(), it) } + "\n"
            File(vaultDir, "decisions.jsonl").writeText(text)
        }
    }
}
