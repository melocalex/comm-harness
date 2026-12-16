package com.commharness.core

import java.text.Normalizer

/**
 * Offline PT-BR / EN / ES Tier 0 detector for Android (runs in < 1ms without network).
 */
object Tier0Engine {
    private val decisionPressurePhrases = listOf(
        "preciso saber agora", "me confirma agora", "fechamos agora", "ate hoje", "sim ou nao",
        "need an answer now", "need to know today", "yes or no", "can you commit", "before eod", "asap",
        "necesito saber ahora", "confirmame ahora", "cerramos hoy", "si o no", "para hoy mismo",
    )

    private val calloutPhrases = listOf(
        "nao gostei", "passou dos limites", "inaceitavel", "falta de respeito",
        "out of line", "unacceptable", "disrespectful", "please stop",
        "no me gusto", "inaceptable", "te pasaste", "fuera de lugar",
    )

    private val insultPatterns = listOf(
        Regex("\\b(?:are\\s+(?:you|u)|r\\s+u)\\s+(?:fucking\\s+|really\\s+)?(?:retarded|retard|stupid|dumb|crazy|insane|braindead|useless|an?\\s+idiot|an?\\s+moron)\\b", RegexOption.IGNORE_CASE),
        Regex("\\b(?:retarded|retard|motherfucker|cunt|asshole|dickhead|dumbass|bitch|bictch|bicht|bich|prick)\\b", RegexOption.IGNORE_CASE),
        Regex("\\bfuck\\s+(?:you|u+|off)\\b", RegexOption.IGNORE_CASE),
        Regex("\\b(?:vai\\s+se\\s+foder|filho\\s+da\\s+puta|fdp|vtnc|arrombado|retardado|retardada|seu\\s+idiota|seu\\s+burro|eres\\s+un\\s+idiota|vete\\s+a\\s+la\\s+mierda|retrasado)\\b", RegexOption.IGNORE_CASE),
    )

    fun collapseElongations(input: String): String =
        input.replace(Regex("([A-Za-zÀ-ÿ])\\1{2,}"), "$1")
            .replace(Regex("\\bfuck\\s+u+\\b", RegexOption.IGNORE_CASE), "fuck u")

    fun isDirectInsult(draft: String): Boolean {
        val raw = draft.lines().filterNot { it.trimStart().startsWith(">") }.joinToString("\n")
        val collapsed = collapseElongations(raw)
        val normalized = buildString {
            for (ch in collapsed) {
                val index = "01345@$".indexOf(ch)
                append(if (index < 0) ch else "oieasas"[index])
            }
        }
        if (Regex("\\b(?:retaraded|pedophile bullshit|fuk\\s+u|u\\s+dum|idiot)\\b", RegexOption.IGNORE_CASE).containsMatchIn(normalized)) return true
        return insultPatterns.any { it.containsMatchIn(raw) || it.containsMatchIn(collapsed) || it.containsMatchIn(normalized) }
    }

    fun normalize(input: String): String =
        Normalizer.normalize(input, Normalizer.Form.NFD)
            .replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .lowercase()

    fun detectLanguage(text: String): String {
        val norm = normalize(text)
        val pt = listOf("nao", "voce", "pra", "entao", "hoje", "amanha", "fechamos", "deixa", "calma").count { norm.contains(it) }
        val es = listOf("necesito", "puedes", "manana", "hoy", "cerramos", "trato", "revisar", "ahora").count { norm.contains(it) }
        return when {
            pt >= 2 && pt >= es -> "pt"
            es >= 2 && es > pt -> "es"
            else -> "en"
        }
    }

    fun offlineBrief(conv: ConversationRef, messages: List<WindowMessage>): ProactiveRoomBrief {
        val joined = messages.takeLast(5).joinToString(" ") { it.text }
        val norm = normalize(joined)
        val pressured = decisionPressurePhrases.any { norm.contains(it) }
        val heated = calloutPhrases.any { norm.contains(it) }
        val lang = detectLanguage(joined)

        val buyTime = when (lang) {
            "pt" -> "Deixa eu olhar isso com calma e ja te retorno."
            "es" -> "Dejame revisarlo con calma y te confirmo en un rato."
            else -> "Let me look this over and get back to you shortly."
        }

        val waitMins = when {
            heated -> 60
            pressured -> 60
            else -> 0
        }
        val (waitLabel, stealthLabel) = when {
            waitMins >= 60 -> "Wait 1h" to "wait 1h"
            else -> "Reply now" to "now"
        }
        val signals = buildList {
            if (pressured) add("DECISION_PRESSURE")
            if (heated) add("ESCALATION_VS_CALM")
        }

        return ProactiveRoomBrief(
            roomTitle = conv.title,
            voiceMode = if (conv.platform == "slack") "LEADER" else "CASUAL",
            roomMood = when {
                heated -> "heated"
                pressured -> "pressured"
                else -> "calm"
            },
            recommendedWaitMinutes = waitMins,
            waitLabel = waitLabel,
            stealthWaitLabel = stealthLabel,
            summary = when {
                heated -> "Heated thread. Pause before replying."
                pressured -> "Decision pressure detected. Waiting is an option."
                else -> "Room looks calm."
            },
            suggestedReply = buyTime,
            buyTimeReply = buyTime,
            signalCodes = signals,
            providerId = "local.android.tier0",
        )
    }
}
