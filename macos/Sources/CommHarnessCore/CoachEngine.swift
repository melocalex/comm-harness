import Foundation

public struct CoachDrill: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let category: String
    public let title: String
    public let domain: Domain
    public let prompt: String
    public let hint: String

    public static let allDrills: [CoachDrill] = [
        CoachDrill(
            id: "filter-control",
            category: "Filter Control",
            title: "Should you even reply?",
            domain: .techCommunity,
            prompt: "In a public group chat, someone posts a hot take that's half-wrong about your area of expertise. You have a sharp rebuttal ready. Decide: reply, wait, or say nothing — and write what you'd do.",
            hint: "PAUSE → Select: does replying help your goal, or is silence stronger?"
        ),
        CoachDrill(
            id: "conflict-client",
            category: "Conflict Resolution",
            title: "Unfair client criticism",
            domain: .workClient,
            prompt: "Client writes in a shared channel: 'This delivery missed the mark and honestly feels like nobody tested it before sending.' You know the edge case wasn't in the spec. Write your response.",
            hint: "Honesty without defensiveness. Separate facts, ownership, and next action."
        ),
        CoachDrill(
            id: "assertiveness-peer",
            category: "Assertiveness",
            title: "Colleague challenges your call",
            domain: .workInternal,
            prompt: "A senior peer replies on your PR/RFC in front of the team: 'This architecture is over-engineered and will slow everyone down.' Hold your position or adapt without escalating.",
            hint: "Confidence without arrogance: trade-offs + evidence, zero personal heat."
        ),
        CoachDrill(
            id: "emotional-provocation",
            category: "Emotional Control",
            title: "Provocation in a heated thread",
            domain: .techCommunity,
            prompt: "Someone replies dismissively: 'Classic move — talking loud without understanding how production actually works.' Write your reply (or choose Wait / Silence).",
            hint: "Don't take the bait. Answering the substance — or walking away — keeps status."
        ),
        CoachDrill(
            id: "self-correction-exec",
            category: "Self-Correction",
            title: "Recover after a blunt slip",
            domain: .recruitingExec,
            prompt: "Two minutes ago in a leadership channel you snapped 'That assumption makes no sense' in response to a VP's idea. Write the short follow-up that recovers credibility without groveling.",
            hint: "Own the delivery cleanly, drop excessive excuses, pivot straight to the point."
        ),
        CoachDrill(
            id: "exec-persuasion",
            category: "Executive Communication",
            title: "30-second pitch to skeptical CEO",
            domain: .recruitingExec,
            prompt: "A non-technical CEO asks: 'Why should we invest engineering time in this automation right now instead of shipping the next roadmap feature?' Answer in 3–4 crisp lines.",
            hint: "What happened → Why it matters → Evidence → Decision needed → Next action."
        ),
        CoachDrill(
            id: "clarity-30s",
            category: "Clarity",
            title: "Explain a complex idea in 30s",
            domain: .workInternal,
            prompt: "Explain to a product manager why a flaky retry/queue bug can cause duplicate charges and why the fix takes 2 days — in under 60 words, zero jargon.",
            hint: "Clarity without oversimplification."
        ),
        CoachDrill(
            id: "social-awareness",
            category: "Social Awareness",
            title: "Sarcastic joke in a tense channel",
            domain: .workInternal,
            prompt: "After a rough incident postmortem, you're tempted to drop a sarcastic meme/joke to lighten the mood. Another team just got blamed 10 minutes ago. Write what you do instead.",
            hint: "Read the room: humor after a callout often lands as tone-deaf."
        ),
        CoachDrill(
            id: "written-polish-pt",
            category: "Written Polish (PT-BR)",
            title: "Direto sem soar ríspido",
            domain: .workClient,
            prompt: "Reescreva mantendo sua voz natural (sem soar corporativo/robô): 'Cara, já falei duas vezes que isso não entra essa semana, não adianta ficar cobrando todo dia!!'",
            hint: "Firmeza sem agressividade; mantenha o limite claro."
        ),
        CoachDrill(
            id: "written-polish-es",
            category: "Written Polish (ES)",
            title: "Firme sin escalar",
            domain: .workClient,
            prompt: "Reescribe manteniendo tu voz natural (sin sonar corporativo): 'Ya les dije que sin definición no podemos estimar, dejen de pedir fecha mágica hoy!!'",
            hint: "Claridad, límite firme y siguiente paso concreto."
        )
    ]
}

public struct CoachFeedback: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var drillId: String
    public var drillTitle: String
    public var createdAt: Date
    public var whatWorked: String
    public var whatWentWrong: String
    public var socialImpact: String
    public var alternativeResponse: String
    public var whyBetter: String
    public var scores: [String: Int] // Dimension -> 0..10 (only evaluated dimensions)
    public var nextExercise: String
    public var providerId: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        drillId: String,
        drillTitle: String,
        createdAt: Date = Date(),
        whatWorked: String,
        whatWentWrong: String,
        socialImpact: String,
        alternativeResponse: String,
        whyBetter: String,
        scores: [String: Int],
        nextExercise: String,
        providerId: String
    ) {
        self.id = id
        self.drillId = drillId
        self.drillTitle = drillTitle
        self.createdAt = createdAt
        self.whatWorked = whatWorked
        self.whatWentWrong = whatWentWrong
        self.socialImpact = socialImpact
        self.alternativeResponse = alternativeResponse
        self.whyBetter = whyBetter
        self.scores = scores
        self.nextExercise = nextExercise
        self.providerId = providerId
    }
}

public enum CoachSystemPrompt {
    /// Clean, non-personal system prompt for training & drill evaluation (PT-BR, EN, ES native).
    public static let evaluationPrompt = """
    You are a direct, analytical Communication & Social Intelligence Coach.
    Your goal is NOT to make the user sound corporate, robotic, politically correct, or overly cautious.
    Goal: clarity without oversimplification, confidence without arrogance, honesty without unnecessary aggression, assertiveness without hostility, emotional control without suppression, and knowing when waiting or silence is stronger than speaking.
    Reinforce the PAUSE framework when relevant (Pause, Assess, Understand, Select, Express).
    Match the user's language (English, Portuguese pt-BR, or Spanish). Never flatter. Never use robotic clichés.
    Return ONLY valid JSON with these exact keys:
    {
      "what_worked": "specific positive behavior",
      "what_went_wrong": "specific friction or blind spot",
      "social_impact": "how the other side will likely interpret this",
      "alternative_response": "natural human alternative preserving stance and personality (or 'Wait / do not reply' if silence wins)",
      "why_better": "concrete difference in clarity, tone, and impact",
      "scores": {"Clarity": 0-10, "Conciseness": 0-10, "Impulse Control": 0-10, "Social Awareness": 0-10, "Audience Adaptation": 0-10},
      "next_exercise": "one concrete follow-up drill"
    }
    Only include scores for dimensions with direct evidence in the text.
    """
}
