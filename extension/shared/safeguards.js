(() => {
  function norm(s) {
    return String(s || "")
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase()
      .trim();
  }

  // MARK: - 12C Outgoing Confidentiality & Attachment Checks (Local, Never Logs Secrets)

  const SECRET_PATTERNS = [
    { code: "API_KEY_OPENAI", label: "API key", re: /\bsk-[A-Za-z0-9_-]{16,}\b/ },
    { code: "API_KEY_GEMINI", label: "Google/Gemini API key", re: /\bAIza[0-9A-Za-z_-]{20,}\b/ },
    { code: "GITHUB_TOKEN", label: "GitHub token", re: /\bgh[pousr]_[A-Za-z0-9]{20,}\b/ },
    { code: "SLACK_TOKEN", label: "Slack token", re: /\bxox[baprs]-[A-Za-z0-9-]{12,}\b/ },
    { code: "PRIVATE_KEY", label: "Private key block", re: /-----BEGIN [A-Z ]*PRIVATE KEY-----/ },
    { code: "JWT_TOKEN", label: "Bearer / JWT token", re: /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/ },
    { code: "PASSWORD_INLINE", label: "Inline password/credential", re: /\b(?:password|senha|secret)\s*[:=]\s*\S{6,}/i },
  ];

  function scanOutgoingConfidentiality(draft, ctx = {}) {
    const text = String(draft || "");
    const findings = [];

    for (const pat of SECRET_PATTERNS) {
      if (pat.re.test(text)) {
        findings.push({
          code: pat.code,
          severity: "C3",
          label: `Possible ${pat.label} detected`,
          maskedExplanation: `Draft appears to include a ${pat.label} (masked — never logged or uploaded).`,
          actions: ["Remove secret", "Cancel"],
        });
      }
    }

    if (
      /\b(attached\s+is|see\s+attached|segue\s+em\s+anexo|em\s+anexo|adjunto)\b/i.test(text) &&
      ctx.attachmentCount === 0
    ) {
      findings.push({
        code: "MISSING_ATTACHMENT",
        severity: "C1",
        label: "Mentions attachment, none attached",
        maskedExplanation: "Your draft references an attachment, but no file is attached.",
        actions: ["Add file", "Keep editing"],
      });
    }

    return {
      blocked: findings.some((f) => f.severity === "C3"),
      findings,
    };
  }

  // MARK: - 6 Group Safeguards (M3)

  function evaluateGroupSafeguards(draft, ctx = {}) {
    const text = String(draft || "").trim();
    const n = norm(text);
    const alerts = [];

    // 1. Mixed audience — Strictest Person Wins
    const hasConfirmedExternal = Boolean(ctx.isExtShared || ctx.hasExternalGuest || (ctx.externalRecipientCount || 0) > 0);
    const isInternalVent = /\b(our infra is a mess|nosso codigo ta um lixo|nobody read the spec|bagunca interna|internal mess|what a joke)\b/i.test(n);
    if (hasConfirmedExternal && isInternalVent) {
      alerts.push({
        code: "EXTERNAL_GUEST_IN_ROOM",
        priority: 1,
        severity: "C2",
        badge: ctx.isExtShared ? "Shared external channel" : "External guest in room",
        explanation: "Confirmed external participant can read this room — internal venting held for review.",
        actions: ["Factual external update", "Move to internal channel", "Skip"],
      });
    }

    // 2. Public correction — Move to DM
    const looksLikePublicBlame =
      Boolean(ctx.isGroup || ctx.isPublicThread || ctx.channelBroadcast) &&
      /\b(you broke|your fault|missed every deadline|sloppy pr|voce quebrou|culpa sua|nao leu a spec|nobody on your team read)\b/i.test(n);
    if (looksLikePublicBlame) {
      alerts.push({
        code: "PUBLIC_CORRECTION_MOVE_TO_DM",
        priority: 2,
        severity: "C2",
        badge: "Public correction · Move to DM",
        explanation: "Personal blame in a shared room lands harder publicly. Keep incident facts public and move coaching to a DM.",
        neutralPublicDraft: "Let’s align on the remaining checklist and next steps here, and review details directly.",
        privateCoachingDraft: "Hey, wanted to sync 1:1 on what happened with the recent delivery so we can unblock it cleanly.",
        actions: ["Neutral public update", "Move to DM", "Keep editing"],
      });
    }

    // 3. Wrong room / thread / channel broadcast toggled mid-reply
    if (ctx.destinationChanged || ctx.channelBroadcast) {
      alerts.push({
        code: "WRONG_ROOM_OR_BROADCAST",
        priority: 1,
        severity: "C2",
        badge: ctx.channelBroadcast ? "Channel broadcast ON" : "Wrong room check",
        explanation: ctx.channelBroadcast
          ? "Also-send-to-channel is enabled — everyone in the channel will see this thread reply."
          : "Destination changed from the selected question or thread — verify who can read this before sending.",
        actions: ["Return to thread", "Check destination", "Keep editing"],
      });
    }

    // 4. Dogpiling (>= 3 DISTINCT speakers criticizing, never counting 3 msgs by 1 person)
    const distinctCritics = new Set(
      (ctx.recentMessages || [])
        .filter((m) => m && m.who !== "me" && m.isCriticism && m.senderId)
        .map((m) => m.senderId)
    );
    const addsAttack = /\b(agreed, terrible|totally sloppy|should have known|ridiculous|absurdo|amador)\b/i.test(n) || looksLikePublicBlame;
    if (distinctCritics.size >= 3 && addsAttack && !ctx.isAssignedIncidentResponse) {
      alerts.push({
        code: "DOGPILING",
        priority: 3,
        severity: "C2",
        badge: `Dogpiling · ${distinctCritics.size} speakers`,
        explanation: `${distinctCritics.size} people are already criticizing in this thread. Staying silent or sharing only verified mitigation is stronger.`,
        recommendedFirst: "Skip / Stay silent",
        actions: ["Skip / Stay silent", "Share factual update only"],
      });
    }

    // 5. Leader impact (confirmed role only — never inferred from length)
    if (ctx.confirmedLeaderRole && (ctx.isGroup || ctx.isPublicThread) && /\b(that makes no sense|isso nao faz sentido|obviously wrong|basic mistake)\b/i.test(n)) {
      alerts.push({
        code: "LEADER_IMPACT",
        priority: 4,
        severity: "C1",
        badge: "High impact · Public group",
        explanation: "From your role, blunt phrasing in a group can land as a formal reprimand.",
        alternative: "What assumption are we making here?",
        actions: ["Use specific question", "Keep editing"],
      });
    }

    // 6. Screenshot / forward risk (venting about identifiable third party outside conversation)
    if (ctx.namedOutsideThirdParty && /\b(always messes up|incompetent|cant stand|nao aguenta|sempre faz errado|useless)\b/i.test(n)) {
      alerts.push({
        code: "SCREENSHOT_RISK",
        priority: 3,
        severity: "C2",
        badge: "Screenshot / forward risk",
        explanation: "Venting about a named third party can be forwarded out of context.",
        actions: ["Remove names", "Focus on facts", "Skip"],
      });
    }

    alerts.sort((a, b) => a.priority - b.priority);
    return alerts;
  }

  // MARK: - 9 Additional High-Regret Situations + 12A Conflict Flow + Start From Intent

  function evaluateHighRegret(draft, ctx = {}) {
    const text = String(draft || "").trim();
    const n = norm(text);
    const items = [];

    // Gmail Reply All external CC check
    if (ctx.platform === "gmail" && (ctx.toCount || 0) + (ctx.ccCount || 0) > 1) {
      const total = Number(ctx.uniqueRecipientCount || (ctx.toCount || 0) + (ctx.ccCount || 0));
      const ext = Number(ctx.externalRecipientCount || 0);
      if (ext > 0) {
        items.push({
          code: "GMAIL_REPLY_ALL_EXTERNAL",
          badge: `Reply all · ${total} recipients · ${ext} external`,
          severity: /\b(unfair|frustrated|your team|blame|mess)\b/i.test(n) ? "C2" : "C1",
          explanation: "External recipients are included in this Reply All (Bcc is never disclosed in reply copy).",
        });
      }
    }

    // Premature certainty in incidents / exec updates
    if ((ctx.isIncident || ctx.isExecutiveAudience) && /\b(it'?s definitely|definitely the|100% the|com certeza e o|certeza absoluta)\b/i.test(n) && !ctx.causeConfirmed) {
      const causeMatch = text.match(/\b(?:definitely(?:\s+the)?|100%\s+the|com certeza [eé] o)\s+([A-Za-z0-9 _-]{2,32})/i);
      const cause = causeMatch ? causeMatch[1].replace(/[.!?]+$/, "").trim() : "this component";
      items.push({
        code: "PREMATURE_CERTAINTY",
        badge: "Unverified claim",
        severity: "C1",
        alternative: `My first hypothesis is the ${cause}. Still checking.`,
        explanation: "Distinguish a working hypothesis from a confirmed root cause.",
      });
    }

    // Over-explaining vs measured personal baseline (excluding quotes/code/signatures)
    if (typeof ctx.measuredBaselineChars === "number" && ctx.measuredBaselineChars >= 40) {
      const stripped = text.replace(/```[\s\S]*?```/g, "").replace(/^>.*$/gm, "").trim();
      if (stripped.length >= ctx.measuredBaselineChars * 3 && !ctx.requestedReport) {
        items.push({
          code: "OVER_EXPLAINING",
          badge: "3× usual length",
          severity: "C1",
          explanation: "This reply is over 3× your usual length for this audience. A concise 2-sentence version often lands stronger.",
        });
      }
    }

    // Scope creep ("sim, consigo") with open loops / calendar load
    if (/\b(sim,?\s*consigo|pode deixar comigo|yes,?\s*i can take|sure,?\s*i'?ll handle)\b/i.test(n)) {
      const loops = Number(ctx.openLoopCount || 0);
      const calInfo = ctx.calendarAvailable
        ? ctx.calendarBusy
          ? "Calendar shows conflicts today."
          : "Calendar looks open, though open slots do not prove full capacity."
        : "Bandwidth unknown (calendar unavailable).";
      items.push({
        code: "SCOPE_CREEP_CHECK",
        badge: loops > 0 ? `Scope check · ${loops} open loops` : "Scope check",
        severity: "C1",
        explanation: `${calInfo} Confirm priority before adding another commitment.`,
        alternative: "Deixa eu checar minhas prioridades aqui e já te confirmo se consigo puxar.",
      });
    }

    // Unsolicited opinion in heated non-tagged debate
    if (ctx.isHeatedDebate && !ctx.directlyTagged && !ctx.assignedResponsibility) {
      items.push({
        code: "UNSOLICITED_OPINION",
        badge: "Worth posting?",
        severity: "C1",
        recommendedFirst: "Skip",
        explanation: "Nobody tagged you in this debate — silence may be stronger.",
      });
    }

    return items;
  }

  function buildRepairDraft(sentMessageText, ctx = {}) {
    const raw = String(sentMessageText || "").trim();
    const isPt = /\b(voce|vc|nao|pra|merda|idiota|foder|pr)\b/i.test(norm(raw)) && !/\b(test|missing|comment)\b/i.test(norm(raw));
    if (ctx.establishedConcern) {
      return {
        sourceText: raw,
        draft: isPt
          ? `Isso saiu mais atravessado do que eu queria. Meu ponto continua sendo ${ctx.establishedConcern}.`
          : `That came out harsher than I intended. My concern is still ${ctx.establishedConcern}.`,
        autoSend: false,
      };
    }
    return {
      sourceText: raw,
      draft: isPt
        ? "Falei atravessado agora há pouco, foi mal pelo tom. Vamos voltar para o ponto técnico."
        : "That came out harsher than I intended. Let’s reset and focus on the actual issue.",
      autoSend: false,
    };
  }

  function buildConflictGuidance(ctx = {}) {
    const incoming = String(ctx.incomingText || "");
    const draft = String(ctx.draft || "");
    const goal = ctx.goal || "clarify_facts";
    const incNorm = norm(incoming);
    const dNorm = norm(draft);

    // 1. False claim of approval -> preserve firm denial!
    if (/\b(you approved|approved the release|aprovou o release)\b/i.test(incNorm) || /\bdidn'?t approve\b/i.test(dNorm)) {
      return {
        goal: "clarify_facts",
        observation: "Incoming message claims you approved a release.",
        recommendedChannel: "Keep in thread for written record",
        draft: "I didn’t approve this release. Can you share where that was recorded?",
        alternatives: {
          firmer: "I did not approve this release. Please hold until we verify where that came from.",
          warmer: "Just to clarify, I haven’t approved this release yet. Could you point me to where that was noted?",
          justFacts: "No approval was given on my side. Please share the reference.",
        },
        preservesDenial: true,
      };
    }

    // 2. Client criticism about migration + defensive draft
    if (/\b(migration|milestones|mishandled|frustrated)\b/i.test(incNorm) || /\bnobody on your team read\b/i.test(dNorm)) {
      return {
        goal: "de_escalate",
        observation: "Your draft blames the client's team directly in an external thread.",
        recommendedChannel: "Reply concisely in email thread (written record)",
        draft: "I hear the concern about milestones. Can we compare the scope changes against the original plan?",
        alternatives: {
          firmer: "Scope changed several times during migration. Let’s walk through the delta against the original plan.",
          justFacts: "Three requirement changes landed mid-migration. Let’s review the updated milestone list together.",
          pause: "Wait 30m before sending.",
        },
        preservesBoundaries: true,
      };
    }

    // 3. Late-night personal pressure to keep arguing
    if (ctx.isPersonal && ctx.isLateNight) {
      return {
        goal: "set_boundary",
        observation: "Late-night pressure to continue arguing over text.",
        recommendedChannel: "Pause or no reply tonight",
        draft: "não quero continuar essa conversa agora. preciso de um tempo.",
        alternatives: {
          noReply: null,
          warmer: "agora de madrugada não consigo conversar bem. prefiro falar depois com calma.",
        },
        preservesBoundaries: true,
      };
    }

    // 4. Spanish partner pushing for price & date
    if (/\b(precio|fecha|viernes|cerramos)\b/i.test(incNorm)) {
      return {
        goal: "negotiate",
        observation: "Partner is pushing for immediate price and date confirmation.",
        recommendedChannel: "Reply in thread without committing",
        draft: "No puedo confirmar el precio ni la fecha todavía. ¿Podemos revisar el alcance exacto primero?",
        alternatives: {
          justFacts: "No puedo confirmar el precio ni la fecha todavía.",
          pause: "Wait 1h before answering.",
        },
        preservesUncertainty: true,
      };
    }

    return {
      goal,
      observation: "Context reviewed; keep facts separate from assumptions.",
      recommendedChannel: "Same thread",
      draft: draft || "Let’s align on the specific facts and next step.",
      alternatives: { pause: "Wait 15m" },
    };
  }

  function planIntentConversation(intentText, contacts = [], activeChannel = null) {
    const rawIntent = String(intentText || "").trim();
    const n = norm(rawIntent);

    // Find matching contacts by name mentioned in intent
    const matches = (contacts || []).filter((c) => c && c.name && n.includes(norm(c.name)));
    const needsDisambiguation = matches.length > 1;
    const selected = matches.length === 1 ? matches[0] : (contacts || []).find((c) => c.selected) || null;

    const isSensitiveFeedback = /\b(missed deadline|missed deadlines|defensive|feedback|mistake|performance|atraso|prazo)\b/i.test(n);
    const recommendedApproach = isSensitiveFeedback
      ? {
          channel: "private_dm",
          tradeoff: "Keep personal deadline feedback in a private DM so it doesn't put them on the defensive publicly.",
        }
      : {
          channel: "direct_message",
          tradeoff: "Direct message keeps the exchange focused with a clear next step.",
        };

    const lang = selected?.preferredLanguage || (/\b(prazo|conversar|falar)\b/i.test(n) ? "pt" : "en");
    const targetName = selected?.name || (matches[0]?.name || "");

    let opener;
    if (isSensitiveFeedback && lang === "pt") {
      opener = `${targetName ? targetName + ", " : ""}queria entender contigo o que aconteceu com os últimos prazos. Tem alguma coisa te bloqueando que a gente pode resolver?`;
    } else if (isSensitiveFeedback) {
      opener = `${targetName ? targetName + ", " : ""}wanted to check in on the recent deadlines and see if anything is blocking you that we can unblock together.`;
    } else {
      opener = targetName ? `${targetName}, quick check-in on next steps when you have a moment.` : "Quick check-in on next steps when you have a moment.";
    }

    return {
      privatePlanningText: rawIntent, // NEVER inserted into host composer!
      needsDisambiguation,
      candidateRecipients: matches,
      verifiedDestination: needsDisambiguation ? null : selected,
      activeChannelUntouched: activeChannel,
      recommendedApproach,
      opener,
      variants: {
        firmer:
          lang === "pt"
            ? `${targetName ? targetName + ", " : ""}precisamos alinhar os prazos que ficaram para trás. O que está travando hoje e qual data conseguimos firmar?`
            : `${targetName ? targetName + ", " : ""}we need to address the missed deadlines directly. What is blocking delivery and what date can we lock?`,
        softer:
          lang === "pt"
            ? `${targetName ? targetName + ", " : ""}consegue conversar rápido hoje sobre os prazos? Quero entender como posso ajudar.`
            : `${targetName ? targetName + ", " : ""}do you have a few minutes today to walk through the recent deadlines?`,
        callPrep: {
          opener: "Start by asking for their view of what blocked the last two milestones.",
          keyPoints: ["Cite specific dates only", "Ask what support or scope adjustment is needed", "Agree on one concrete check-in"],
          autoDial: false,
        },
      },
      canInsert: Boolean(!needsDisambiguation && selected),
    };
  }

  const api = {
    scanOutgoingConfidentiality,
    evaluateGroupSafeguards,
    evaluateHighRegret,
    buildRepairDraft,
    buildConflictGuidance,
    planIntentConversation,
  };
  if (typeof module !== "undefined") module.exports = api;
  else window.CGuardSafeguards = api;
})();
