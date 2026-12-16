package com.commharness.core

import kotlinx.serialization.Serializable

@Serializable
data class ConversationRef(
    val platform: String,
    val workspace: String? = null,
    val conversationId: String,
    val title: String,
    val kind: String = "dm",
    val keyStrength: String = "title",
    val participantNames: List<String> = emptyList(),
)

@Serializable
data class WindowMessage(
    val who: String,
    val sender: String? = null,
    val text: String,
)

@Serializable
data class OpenLoopItem(
    val id: String,
    val area: String = "work", // work | personal | love
    val personOrRoom: String,
    val entityKey: String? = null,
    val title: String,
    val details: String = "",
    val status: String = "open", // open | waiting | solved
    val resolutionNote: String? = null,
    val tags: List<String> = emptyList(),
    val createdAt: String,
    val updatedAt: String,
)

@Serializable
data class MemoryItem(
    val id: String,
    val kind: String,
    val title: String,
    val content: String,
    val tags: List<String> = emptyList(),
    val entityKey: String? = null,
    val domain: String? = null,
    val importance: Int = 3,
    val createdAt: String,
    val updatedAt: String,
    val deleted: Boolean = false,
)

@Serializable
data class DecisionRecord(
    val id: String,
    val title: String,
    val situation: String,
    val entityKey: String? = null,
    val domain: String? = null,
    val choice: String = "wait", // act_now | wait | no_action | undecided
    val status: String = "waiting",
    val reasoning: String = "",
    val waitUntil: String? = null,
    val outcome: String? = null,
    val tags: List<String> = emptyList(),
    val createdAt: String,
    val updatedAt: String,
)

@Serializable
data class ProactiveRoomBrief(
    val roomTitle: String,
    val voiceMode: String = "LEADER",
    val roomMood: String = "calm",
    val recommendedWaitMinutes: Int = 0,
    val waitLabel: String = "Reply now",
    val stealthWaitLabel: String = "now",
    val summary: String = "",
    val suggestedReply: String = "",
    val buyTimeReply: String = "",
    val signalCodes: List<String> = emptyList(),
    val providerId: String = "local.android",
)
