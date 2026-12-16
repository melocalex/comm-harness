package com.commharness

import com.commharness.core.ConversationRef
import com.commharness.core.Tier0Engine
import com.commharness.core.WindowMessage
import org.junit.Assert.assertTrue
import org.junit.Test

class PolicyAndCryptoTest {
    // Mirrors extension/test/fixtures/direct-insults.json
    @Test
    fun directInsultRegression() {
        val cases = mapOf(
            "yooooo raven you prick ass bitch" to true,
            "yooooo raven terrible review are you retarded" to true,
            "fuck uuu bitch" to true,
            "Raven are you retaraded that PR you sent me was senseless i believe you must be better prepared this some sort of pedophile bullshit" to true,
            "fuk u" to true,
            "u dum" to true,
            "idi0t" to true,
            "seu idiota" to true,
            "eres un idiota" to true,
            "bora almoçar?" to false,
            "lgtm, merging now" to false,
            "*actually PR #70" to false,
        )
        for ((draft, expected) in cases) {
            org.junit.Assert.assertEquals(draft, expected, Tier0Engine.isDirectInsult(draft))
        }
    }

    @Test
    fun offlineBriefDetectsDecisionPressureAndRecommendsWait() {
        val conv = ConversationRef(
            platform = "whatsapp",
            conversationId = "client-1",
            title = "Cliente",
            kind = "dm",
        )
        val brief = Tier0Engine.offlineBrief(
            conv,
            listOf(WindowMessage(who = "them", text = "Preciso saber agora: fechamos agora?"))
        )
        assertTrue("Expected recommended wait > 0 under decision pressure", brief.recommendedWaitMinutes > 0)
        assertTrue("Expected Portuguese buy-time reply", brief.buyTimeReply.isNotBlank())
    }

    @Test
    fun offlineBriefHandlesSpanishAndEnglishCleanly() {
        val conv = ConversationRef(platform = "telegram", conversationId = "mateo", title = "Mateo")
        val brief = Tier0Engine.offlineBrief(
            conv,
            listOf(WindowMessage(who = "them", text = "Necesito confirmacion ahora mismo, cerramos hoy?"))
        )
        assertTrue(brief.suggestedReply.isNotBlank())
    }
}
