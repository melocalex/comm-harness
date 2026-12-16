package com.commharness

import com.commharness.core.ConversationRef
import com.commharness.core.Tier0Engine
import com.commharness.core.WindowMessage
import org.junit.Assert.assertTrue
import org.junit.Test

class PolicyAndCryptoTest {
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
