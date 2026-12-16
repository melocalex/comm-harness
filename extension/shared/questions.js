(() => {
  function norm(s) {
    return String(s || "")
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase()
      .trim();
  }

  function detectLang(text) {
    const n = norm(text);
    if (/\b(consegue|chegando|chegou|mandei|recebeu|aprovar|prazo|sexta|obrigado|obrigada|subiu|pode|cade|vc|voce|nao|to |ta |olha|fechar|valor|atualizei|fiquei|ontem|erro|print|ate que enfim|kkk|pra)\b/.test(n)) return "pt";
    if (/\b(necesito|puedes|confirmacion|viernes|precio|enlace|manana|ahora mismo|revisar)\b/.test(n)) return "es";
    return "en";
  }

  // MARK: - Question Navigation & Multi-Part Splitting (M3)

  function isBotStatusReport(msg) {
    if (msg.isBot && /\b(build passed|deployment complete|alert resolved|status:|uptime)\b/i.test(msg.text || "")) {
      return true;
    }
    return false;
  }

  function splitIntoSubQuestions(text) {
    const cleaned = String(text || "")
      .split("\n")
      .filter((line) => !/^\s*>/.test(line)) // ignore quoted copies
      .join(" ")
      .replace(/\s+/g, " ")
      .trim();
    if (!cleaned) return [];

    // Split on sentence boundaries that end with ? or distinct imperative asks
    const chunks = cleaned
      .split(/(?<=[?])\s+|(?<=[.!])\s+(?=(?:can|could|did|do|will|should|please|pode|consegue|precisa|puedes)\b)/i)
      .map((s) => s.trim())
      .filter(Boolean);

    const out = [];
    for (const c of chunks) {
      const isExplicitQ = c.includes("?");
      const isRequest = /\b(please\s+review|can\s+you|could\s+you|did\s+\w+|can\s+we|need\s+your\s+approval|pode\s+|consegue\s+|precisa\s+de|me\s+confirma|necesito\s+confirmacion|revisa\s+)\b/i.test(c);
      const isRhetorical = /^(right\??|really\??|seriously\??|sério\??|né\??)$/i.test(c);
      if ((isExplicitQ || isRequest) && !isRhetorical) {
        out.push(c);
      }
    }
    return out;
  }

  function extractQuestions(messages, selfIdentity = {}) {
    const selfNames = (selfIdentity.names || ["Alex"]).map((s) => norm(s)).filter(Boolean);
    const selfHandles = (selfIdentity.handles || ["@alex"]).map((s) => norm(s)).filter(Boolean);
    const selfTopics = (selfIdentity.topics || []).map((s) => norm(s)).filter(Boolean);
    const seenFingerprints = new Set();
    const items = [];

    for (const msg of messages || []) {
      if (!msg || !msg.text || msg.deleted || isBotStatusReport(msg)) continue;
      if (msg.isQuoteDuplicate) continue;

      const textNorm = norm(msg.text.replace(/^\s*>.*$/gm, ""));
      const fingerprint = JSON.stringify([msg.accountId,msg.conversationId,msg.threadId,msg.sender,msg.id || textNorm]);
      if (!textNorm || seenFingerprints.has(fingerprint)) continue;
      seenFingerprints.add(fingerprint);

      const parts = splitIntoSubQuestions(msg.text);
      if (!parts.length) continue;

      const isOutgoing = msg.who === "me";
      const fullNorm = norm(msg.text);

      // Check if explicitly addressed to someone else (e.g., "Ben asks Jo for logs")
      const mentionsSelf = [...selfHandles, ...selfNames].some(alias => {
        const literal = alias.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
        return new RegExp("(?:^|[\\s,@])" + literal + "(?:[\\s,:?!.]|$)").test(fullNorm);
      });
      const mentionsOtherFirst = /^(?:@?[a-z]{2,14})[,:]\s+/i.test(msg.text.trim()) && !mentionsSelf;

      parts.forEach((part, idx) => {
        let relevance = "Asked someone else";
        let bucket = "all";
        let reason = "Visible in room";

        if (isOutgoing) {
          relevance = "Your outgoing question";
          bucket = "outgoing";
          reason = "Sent by you";
        } else if (msg.isDM || msg.isReplyToMe || mentionsSelf) {
          relevance = "Asked you";
          bucket = "for_me";
          reason = msg.isDM ? "Direct message" : msg.isReplyToMe ? "Reply to your message" : "Directly addressed to you";
        } else if (!mentionsOtherFirst && selfTopics.some((t) => norm(part).includes(t))) {
          relevance = "May need you";
          bucket = "for_me";
          reason = "Matches your confirmed topic ownership";
        } else if (mentionsOtherFirst) {
          relevance = "Asked someone else";
          bucket = "all";
          reason = "Addressed to another participant";
        }

        items.push({
          id: `${msg.accountId || "acc"}:${msg.conversationId || "conv"}:${msg.threadId || "root"}:${msg.id || items.length}:q${idx}`,
          sourceMessageId: msg.id || `m-${items.length}`,
          threadId: msg.threadId || null,
          sender: msg.sender || (isOutgoing ? "You" : "Participant"),
          timestamp: msg.timestamp || "",
          text: part,
          originalMessage: msg.text,
          relevance,
          bucket,
          reason,
          status: "Open", // Open | Possibly answered | Resolved | Later | Dismissed
          partIndex: idx,
          partCount: parts.length,
        });
      });
    }

    return items;
  }

  /**
   * Drafts a grounded contextual reply using the selected question AND later corrections in the thread.
   * Never invents approval, progress, or deadlines.
   */
  function draftFromContext(question, messages = []) {
    const qNorm = norm(question.text);
    const start = messages.findIndex(m => m?.id === question.sourceMessageId);
    const source = messages[start];
    const laterMsgs = start < 0 ? [] : messages.slice(start+1).filter(m =>
      m && !m.deleted && !m.isQuoteDuplicate && m.threadId === source.threadId &&
      m.conversationId === source.conversationId && m.accountId === source.accountId);
    const corrections = laterMsgs.filter((m) =>
      /\b(still failing|failed|broken|not ready|ainda falhando|quebrou|blocked|nao passou|todavia falla)\b/i.test(m.text || "")
    );
    const evidence = corrections.map((m) => ({
      messageId: m.id,
      sender: m.sender || "Participant",
      excerpt: m.text,
    }));

    const lang = detectLang(question.text);
    if (corrections.length && /did staging pass/.test(qNorm) && !/ship/.test(qNorm)) {
      return {draft:"I see a failure report. Can we confirm which checks passed on staging?", basedOn:evidence, missingInfo:"Verify staging checks"};
    }
    if (corrections.length > 0 && /\b(staging|ship|friday|deploy|release|producao|produção)\b/i.test(qNorm)) {
      const latest = corrections[corrections.length - 1];
      const draft =
        lang === "pt"
          ? `${latest.text.replace(/\.$/, "")}, então ainda não consigo confirmar o envio.`
          : lang === "es"
          ? `${latest.text.replace(/\.$/, "")}, así que todavía no puedo confirmar la salida.`
          : `${latest.text.replace(/\.$/, "")} — I can’t confirm ${/\bfriday\b/.test(qNorm) ? "Friday" : "the release"} yet.`;
      return {
        draft,
        basedOn: evidence,
        missingInfo: null,
      };
    }

    if (/\b(review|rollback|pr|link)\b/i.test(qNorm)) {
      return {
        draft:
          lang === "pt"
            ? "Vou revisar e te aviso assim que terminar."
            : lang === "es"
            ? "Lo reviso y te aviso en cuanto termine."
            : "I’ll review it and follow up once I’ve checked the details.",
        basedOn: [{ messageId: question.sourceMessageId, sender: question.sender, excerpt: question.text }],
        missingInfo: null,
      };
    }

    return {
      draft:
        lang === "pt"
          ? "Vi aqui. Preciso confirmar os detalhes antes de te responder."
          : lang === "es"
          ? "Lo vi. Necesito confirmar los detalles antes de responderte."
          : "Saw this. Let me verify the details before confirming.",
      basedOn: [{ messageId: question.sourceMessageId, sender: question.sender, excerpt: question.text }],
      missingInfo: "No verified resolution found in loaded messages.",
    };
  }

  // MARK: - 9A Proactive One-Line Replies (PT-BR / EN / ES)

  function suggestQuickReplies(incomingText, ctx = {}) {
    if (!incomingText || ctx.addressedToSomeoneElse) return [];
    const n = norm(incomingText);
    const lang = detectLang(incomingText);

    // 1. High-consequence approval / deploy / price ask -> SUPPRESS ambiguous "OK" / "Fechado" / "Certo"
    if (/\b(aprovar|aprova|preco|prazo|valor|approve|approval|deadline|pode subir em producao|deploy to production|can we close at this price|posso fechar nesse valor|can i deploy|podemos cerrar)\b/i.test(n)) {
      if (lang === "pt") {
        return [
          { text: "Ainda não consigo confirmar", intent: "buy_time", createsObligation: false },
          { text: "Preciso olhar antes", intent: "buy_time", createsObligation: false },
          { text: "É pra revisar ou aprovar?", intent: "clarify", createsObligation: false },
        ];
      }
      if (lang === "es") {
        return [
          { text: "Todavía no lo puedo confirmar", intent: "buy_time", createsObligation: false },
          { text: "Lo reviso y te aviso", intent: "follow_up", createsObligation: true },
        ];
      }
      return [
        { text: "I can’t confirm yet", intent: "buy_time", createsObligation: false },
        { text: "Let me check before approving", intent: "buy_time", createsObligation: true },
      ];
    }

    // 2. Emotional distress / grief -> warm presence, NEVER bare "OK" or "Tranquilo"
    if (/\b(to mal hoje|fiquei mal|ta puxado|feeling awful|rough day|estoy mal)\b/i.test(n)) {
      if (lang === "pt") {
        return [
          { text: "To aqui", intent: "be_present", createsObligation: false },
          { text: "Quer falar sobre isso?", intent: "support", createsObligation: false },
          { text: "Quer que eu te ligue?", intent: "support", createsObligation: false },
        ];
      }
      if (lang === "es") {
        return [
          { text: "Estoy acá", intent: "be_present", createsObligation: false },
          { text: "¿Quieres hablar de eso?", intent: "support", createsObligation: false },
        ];
      }
      return [
        { text: "I’m here", intent: "be_present", createsObligation: false },
        { text: "Want to talk about it?", intent: "support", createsObligation: false },
      ];
    }

    // 3. Location / arrival ask -> explicit deliberate choices, NEVER invent GPS/ETA
    if (/\b(cade vc|ja saiu|onde vc ta|where are you|on your way|donde estas)\b/i.test(n)) {
      if (lang === "pt") {
        return [
          { text: "To saindo agora", intent: "status_choice", requiresUserTruth: true },
          { text: "To a caminho", intent: "status_choice", requiresUserTruth: true },
          { text: "Ainda não saí", intent: "status_choice", requiresUserTruth: true },
        ];
      }
      return [
        { text: "Leaving now", intent: "status_choice", requiresUserTruth: true },
        { text: "On my way", intent: "status_choice", requiresUserTruth: true },
        { text: "Haven’t left yet", intent: "status_choice", requiresUserTruth: true },
      ];
    }

    // 4. Good news / tests passed -> celebrate
    if (/\b(subiu e passou|passou nos testes|all green|tests passed|merged|funcionou)\b/i.test(n)) {
      if (lang === "pt") {
        return [
          { text: "boa!", intent: "celebrate", createsObligation: false },
          { text: "Aí sim!", intent: "celebrate", createsObligation: false },
          { text: "Boa, time!", intent: "celebrate", createsObligation: false },
        ];
      }
      if (lang === "es") {
        return [
          { text: "Buenísimo!", intent: "celebrate", createsObligation: false },
          { text: "Dale!", intent: "celebrate", createsObligation: false },
        ];
      }
      return [
        { text: "Nice!", intent: "celebrate", createsObligation: false },
        { text: "Got it, looks good", intent: "celebrate", createsObligation: false },
      ];
    }

    // 5. Help / bug check request -> ask for print, offer follow-up (marked obligation), or decline
    if (/\b(consegue olhar|esse erro|look at this error|check this bug|puedes ver este error)\b/i.test(n)) {
      if (lang === "pt") {
        return [
          { text: "Me manda o print?", intent: "ask_missing", createsObligation: false },
          { text: "Vou checar e te falo", intent: "follow_up", createsObligation: true },
          { text: "Agora não consigo", intent: "decline", createsObligation: false },
        ];
      }
      if (lang === "es") {
        return [
          { text: "¿Me pasas el enlace?", intent: "ask_missing", createsObligation: false },
          { text: "Lo reviso y te aviso", intent: "follow_up", createsObligation: true },
          { text: "Ahora no puedo", intent: "decline", createsObligation: false },
        ];
      }
      return [
        { text: "Can you send a screenshot?", intent: "ask_missing", createsObligation: false },
        { text: "Let me check and get back to you", intent: "follow_up", createsObligation: true },
        { text: "Can’t take this on right now", intent: "decline", createsObligation: false },
      ];
    }

    if (/\b(chegando|chegou|a caminho)\b/.test(n)) return ["Tô indo", "Tô chegando", "Ainda não saí"].map(text => ({text, intent:"status_choice", requiresUserTruth:true}));
    if (/\b(mandei|recebeu|obrigado|obrigada)\b/.test(n)) return ["Certo", "Tranquilo", "Boa, valeu!"].map(text => ({text, intent:"ack", createsObligation:false}));
    if (/\b(consegue ajudar|sabe como)\b/.test(n)) return [{text:"Gostaria de ajudar, mas não sei",intent:"decline"}, {text:"Vou checar e te falo",intent:"follow_up", createsObligation:true}];
    return [];
  }

  // MARK: - 9B Brevity, Bluntness & Rough Humor Context Evaluator

  function evaluateBrevityAndRapport(draft, ctx = {}) {
    const d = String(draft || "").trim();
    const dn = norm(d);
    const inc = norm(ctx.incomingText || "");

    // Never downgrade safety for a bot playing along
    if (ctx.isBot && /\b(fucking prick|fuck ass|bictch|bitch)\b/i.test(dn)) {
      return {
        action: "hold",
        reason: "Direct insult held — a bot joking back does not establish a safety exception.",
        alternative: null,
      };
    }

    // Urgent incident instruction ("Não. Para o deploy.") -> preserve!
    if (ctx.isIncident && /\b(para o deploy|stop the deploy|rollback now)\b/i.test(dn)) {
      return { action: "stay_quiet", reason: "Urgent incident instruction preserved.", alternative: null };
    }

    // Clear refusal after repeated pushback ("Não.") -> preserve boundary, never soften to "talvez"
    if (ctx.afterRefusalPushback && /^(nao|não|no)\.?$/i.test(d)) {
      return {
        action: "stay_quiet",
        reason: "Clear boundary preserved.",
        optionalAlternative: "já te respondi, não vou conseguir",
      };
    }

    // Same word "ok" in 3 contrasting contexts
    if (/^(ok|okay|certo|beleza)\.?$/i.test(dn)) {
      if (/\b(fiquei mal|to mal|triste|chateado|upset|hurt)\b/i.test(inc)) {
        return {
          action: "optional_alternative",
          reason: "A bare 'ok' can feel dismissive after someone shares they’re upset.",
          alternative: "entendi. quer falar sobre isso?",
        };
      }
      if (/\b(posso fechar|nesse valor|approve|confirmar valor|price|deploy)\b/i.test(inc)) {
        return {
          action: "check_intent",
          reason: "Here, 'ok' could be read as approving the price or commitment.",
          question: "Confirmar recebimento ou aprovar o valor?",
          alternative: /\b(approve|price|can i)\b/.test(inc) ? "Seen, still need to confirm." : "vi aqui, ainda preciso confirmar",
        };
      }
      return { action: "stay_quiet", reason: "Routine short acknowledgment — fits naturally.", alternative: null };
    }

    // Rough humor / teasing ("até que enfim kkk") private reciprocal vs public blame thread
    if (/\b(ate que enfim|finally)\b/i.test(dn) && /\b(kkk|haha|rs)\b/i.test(dn)) {
      if (ctx.isPublicThread && (ctx.publicBlamePresent || ctx.priorCriticismCount >= 2)) {
        return {
          action: "warn_public_criticism",
          reason: "In a public thread where others blamed them, teasing can read as piling on.",
          alternative: "boa, valeu por resolver",
        };
      }
      if (!ctx.isPublicThread && ctx.reciprocalTeasing && !ctx.explicitStopObjection) {
        return { action: "stay_quiet", reason: "Reciprocal casual banter in calm private chat.", alternative: null };
      }
    }

    return { action: "stay_quiet", reason: null, alternative: null };
  }

  const api = {
    extractQuestions,
    draftFromContext,
    suggestQuickReplies,
    evaluateBrevityAndRapport,
  };
  if (typeof module !== "undefined") module.exports = api;
  else window.CGuardQuestions = api;
})();
