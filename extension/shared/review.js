(() => {
  const DIRECT_INSULT_PATTERNS = [
    // English direct insults & compound chains (including misspellings)
    /(?:\b(?:you|u|you're|you’re|you are|ur)\s+(?:(?:a|an|such|so|fucking|fuckin|f\*\*\*ing|fuck\s+ass|prick\s+ass|dumb\s+ass|piece\s+of|absolute|total|stupid|little|prick|ass)\s+)*|^\s*(?:fuck\s+ass|prick\s+ass|fucking)\s+)(?:prick|asshole|a\*\*hole|idiot|moron|dickhead|jerk|bitch|bictch|bicht|bich|b\*\*\*h|clown|loser|trash|scum|bastard|retard|retarded|dumbass|dipshit|motherfucker|cunt)(?:\s+(?:ass|bitch|bictch|prick|idiot|retard|retarded))*\b/gim,
    // Interrogative personal attacks ("are you retarded", "are you fucking stupid")
    /\b(?:are\s+(?:you|u)|r\s+u)\s+(?:fucking\s+|fuckin\s+|actually\s+|seriously\s+|really\s+)?(?:retarded|retard|stupid|dumb|crazy|insane|braindead|blind|useless|incompetent|an?\s+idiot|an?\s+moron|a\s+joke)\b/gim,
    /\bfuck\s+(?:you|u+|off)\b/gim,
    /\bgo\s+fuck\s+yourself\b/gim,
    /\bshut\s+the\s+fuck\s+up\b/gim,
    // Stand-alone slurs / severe insults
    /\b(?:retarded|retard|motherfucker|cunt|asshole|dickhead|dumbass|dipshit|bitch|bictch|bicht|bich|prick)\b/gim,
    // Portuguese (PT-BR) direct insults
    /\b(?:seu|sua|vc\s+e|voce\s+e|você\s+é|tu\s+e|tu\s+é)\s+(?:um\s+|uma\s+)?(?:idiota|imbecil|burro|burra|lixo|otario|otário|arrombado|arrombada|babaca|inutil|inútil|palhaco|palhaço|merda|retardado|retardada)\b/gim,
    /\b(?:vai\s+se\s+foder|vai\s+tomar\s+no\s+cu|vtnc|vsf|filho\s+da\s+puta|fdp|arrombado|retardado|retardada)\b/gim,
    // Spanish (ES) direct insults
    /\b(?:eres\s+un|eres\s+una|sos\s+un|sos\s+una)\s+(?:idiota|imbecil|imbécil|estupido|estúpido|inutil|inútil|payaso|basura|pendejo|boludo|retrasado|retrasada)\b/gim,
    /\b(?:vete\s+a\s+la\s+mierda|hijo\s+de\s+puta|retrasado|retrasada)\b/gim,
  ];

  function collapseElongations(s) {
    return String(s || "")
      .replace(/([A-Za-zÀ-ÿ])\1{2,}/g, "$1")
      .replace(/\bfuck\s+u+\b/gi, "fuck u");
  }

  const TASK_FRUSTRATION_RE = /\b(fucking|fuckin)\s+(pr|pull\s+request|bug|code|build|deploy|pipeline|branch|test|tests|diff|issue|ticket|script|merge)\b/gi;

  const FAST_COMMIT_RE = /\b(fine\s+i'?ll\s+do\s+it|i'?ll\s+do\s+it\s+all\s+tonight|i\s+will\s+do\s+it\s+all\s+tonight|fechado\s+entrego\s+hoje|fa[çc]o\s+tudo\s+hoje\s+[àa]\s+noite|si\s+dale\s+lo\s+cerramos\s+hoy|lo\s+hago\s+todo\s+hoy)\b/i;

  const PRESSURE_PHRASES = [
    "preciso saber agora",
    "me confirma agora",
    "fechamos agora",
    "ate hoje",
    "sim ou nao",
    "urgente",
    "need an answer now",
    "need to know today",
    "can we ship",
    "yes or no",
    "can you commit",
    "asap",
    "before eod",
    "approve now",
    "necesito saber ahora",
    "confirmame ahora",
    "cerramos hoy",
    "si o no",
    "para hoy mismo",
    "puedes comprometerte",
  ];

  const LINK_REQUEST_RE = /\b(manda\s+o\s+link|send\s+(?:me\s+)?the\s+link|share\s+the\s+link|pasa(?:me)?\s+el\s+enlace|link\s+do\s+pr|pr\s+link)\b/i;

  function normalize(str) {
    return String(str || "")
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase();
  }

  function detectLanguage(text) {
    const n = normalize(text);
    const ptHits = (n.match(/\b(faco|voce|vc|nao|pra|amanha|calma|obrigado|valeu|fechado|olha|manda|reviso|hoje|idiota|foder|deploy|agora)\b/g) || []).length;
    const esHits = (n.match(/\b(necesito|puedes|manana|confirmar|cerramos|hoy|eres|mierda|revisar|numeros|aviso|alcance|enlace)\b/g) || []).length;
    if (/\bentrego (isso )?hoje\b/.test(n)) return "pt";
    if (/\blo entrego hoy\b/.test(n)) return "es";
    if (ptHits >= 2 && ptHits >= esHits) return "pt";
    if (esHits >= 2 && esHits > ptHits) return "es";
    if (/\b(seu|sua|vai se foder|filho da puta|nao)\b/.test(n)) return "pt";
    if (/\b(eres un|vete a la mierda|dejame)\b/.test(n)) return "es";
    return "en";
  }

  function buyTimeForLanguage(lang) {
    if (lang === "pt") return "Deixa eu olhar com calma o que dá pra fazer e te retorno.";
    if (lang === "es") return "Déjame revisar qué es realista y te confirmo.";
    return "Let me check what’s realistic and get back to you.";
  }

  /**
   * Splits text into protected tokens (fenced code, inline code, URLs, @mentions) vs plain prose
   * so we never corrupt code/URLs/mentions or falsely trigger on quoted code examples.
   */
  function splitProtected(str) {
    return String(str || "").split(/(```[\s\S]*?```|`[^`\n]+`|https?:\/\/\S+|@\S+)/g);
  }

  function applyDirectInsultCheck(text) {
    const lines = String(text || "").split("\n");
    let matched = false;
    const cleanedLines = lines.map((line) => {
      // Quoted lines (e.g. Slack/Markdown quote `> ...`) are not authored by the user
      if (/^\s*>/.test(line)) return line;
      const parts = splitProtected(line);
      let lineChanged = false;
      const out = parts
        .map((part, idx) => {
          if (idx % 2 === 1) return part; // protected code/url/mention
          // Normalize a detection copy only. Never rewrite numbers in a PR or URL.
          const normalized = collapseElongations(part).replace(/[01345@$]/g, c => "oieasas"["01345@$".indexOf(c)]);
          if (/\b(?:retaraded|pedophile bullshit|fuk\s+u|u\s+dum|idiot)\b/i.test(normalized) ||
              (normalized !== part && DIRECT_INSULT_PATTERNS.some(re => { re.lastIndex = 0; return re.test(normalized); }))) {
            matched = true;
          }
          let nextPart = part;
          let matchedRaw = false;
          for (const re of DIRECT_INSULT_PATTERNS) {
            re.lastIndex = 0;
            const stripped = nextPart.replace(re, "");
            if (stripped !== nextPart) {
              matched = true;
              matchedRaw = true;
              lineChanged = true;
              nextPart = stripped;
            }
          }
          if (!matchedRaw) {
            let collapsedPart = collapseElongations(part);
            for (const re of DIRECT_INSULT_PATTERNS) {
              re.lastIndex = 0;
              const stripped = collapsedPart.replace(re, "");
              if (stripped !== collapsedPart) {
                matched = true;
                lineChanged = true;
                collapsedPart = stripped;
              }
            }
            if (lineChanged) nextPart = collapsedPart;
          }
          return nextPart;
        })
        .join("");
      return lineChanged ? out.replace(/\s{2,}/g, " ").replace(/^[ ,!]+|[ ,!]+$/g, "").trim() : out;
    });
    return { matched, cleanedLines };
  }

  function applyEnglishPolish(str) {
    const parts = splitProtected(str);
    return parts
      .map((part, idx) => {
        if (idx % 2 === 1) return part;
        return part
          .replace(/\bteh\b/g, "the")
          .replace(/\bim\b/g, "I’m")
          .replace(/\bdont\b/g, "don’t")
          .replace(/\bwont\b/g, "won’t")
          .replace(/\bcant\b/g, "can’t")
          .replace(/\b(recieve|recieved)\b/g, (m) => (m === "recieve" ? "receive" : "received"))
          .replace(/\bi\b/g, "I")
          .replace(/\bpr\b/g, "PR");
      })
      .join("");
  }

  function softenTaskFrustration(str) {
    let softened = false;
    const parts = splitProtected(str);
    const out = parts
      .map((part, idx) => {
        if (idx % 2 === 1) return part;
        TASK_FRUSTRATION_RE.lastIndex = 0;
        const replaced = part.replace(TASK_FRUSTRATION_RE, (_m, _sw, noun) => {
          softened = true;
          return noun;
        });
        return replaced;
      })
      .join("");
    return { softened, text: out };
  }

  function hasWindowPressure(windowMessages) {
    const incoming = (windowMessages || []).slice(-6).filter((m) => m && m.who !== "me");
    return incoming.some((m) => {
      const n = normalize(m.text);
      return PRESSURE_PHRASES.some((p) => n.includes(p));
    });
  }

  function windowAskedForLink(windowMessages) {
    const incoming = (windowMessages || []).slice(-6).filter((m) => m && m.who !== "me");
    return incoming.some((m) => LINK_REQUEST_RE.test(normalize(m.text)));
  }

  function collapseMultiLineGreetingAndRequest(nonEmptyLines) {
    if (nonEmptyLines.length === 2) {
      const [first, second] = nonEmptyLines;
      const looksLikeGreeting = /^[A-Za-zÀ-ÿ][A-Za-zÀ-ÿ0-9_.-]{1,22}[!,.]?$/.test(first) || /^(?:yo+|hey|hi|oi|ola|olá|fala)\s+[A-Za-zÀ-ÿ]+$/i.test(first);
      const requestMatch = second.match(/^check\s+my\s+PR(.*)$/i);
      if (looksLikeGreeting && requestMatch) {
        const tail = (requestMatch[1] || "").trim();
        const suffix = tail ? ` ${tail}` : "";
        return `${first.replace(/[,.!]+$/, "")}, can you check my PR${suffix}?`;
      }
      if (looksLikeGreeting) {
        return `${first.replace(/[,.!]+$/, "")}, ${second}`;
      }
    }
    return nonEmptyLines.join("\n").trim();
  }

  /**
   * Deterministic local pre-send review (< 5ms).
   * Returns null when the draft needs no intervention, or a structured decision object.
   */
  function review(rawText, ctx = {}) {
    const text = String(rawText || "").replace(/\u200b/g, "").trim();
    if (!text) return null;

    const flags = [];
    const windowMessages = Array.isArray(ctx.windowMessages) ? ctx.windowMessages : [];
    const recentSentCount = Number(ctx.recentSentCount || 0);
    const nowHour = typeof ctx.nowHour === "number" ? ctx.nowHour : new Date().getHours();
    const quietStart = typeof ctx.quietStartHour === "number" ? ctx.quietStartHour : 22;
    const quietEnd = typeof ctx.quietEndHour === "number" ? ctx.quietEndHour : 7;
    const isLateNight = nowHour >= quietStart || nowHour < quietEnd;
    const lang = detectLanguage(text + " " + windowMessages.map((m) => m.text || "").join(" "));

    // 1. Direct insult check (ignoring quoted lines & code blocks)
    const insultCheck = applyDirectInsultCheck(text);

    // 2. Task frustration softening (not a personal attack hold)
    const frustrationCheck = softenTaskFrustration(insultCheck.cleanedLines.join("\n"));

    // 3. Commitment under pressure check
    const hasPressure = hasWindowPressure(windowMessages);
    const plain = normalize(text);
    const isFastCommit = !text.includes("?") && !/\b(nao|talvez|maybe|no puedo|might|won't|will not)\b/.test(plain) &&
      (FAST_COMMIT_RE.test(text) || /\b(faco (isso )?hoje|entrego (isso )?hoje|i['’]ll (deliver|do it) today|lo entrego hoy)\b/.test(plain));
    const commitmentRisk = isFastCommit && (hasPressure || /\btoday\b|\btonight\b|\bhoje\b|\bhoy\b/i.test(text));

    // 4. Optional English polish (only on non-quoted prose; skips PT/ES unless obvious EN typo)
    const polishedRaw = applyEnglishPolish(frustrationCheck.text);
    const nonEmptyCleaned = polishedRaw
      .split("\n")
      .map((l) => l.trim())
      .filter(Boolean);

    // 5. Optional link reminder (never invents a PR number)
    let hint = null;
    if (
      windowAskedForLink(windowMessages) &&
      /\bpr\b/i.test(text) &&
      !/https?:\/\/\S+/.test(text) &&
      !/#\d+/.test(text)
    ) {
      hint = "Consider adding the PR link.";
    }

    // Build flags & decision
    if (insultCheck.matched) {
      flags.push({ code: "DIRECT_INSULT", label: "Direct insult", tone: "danger" });
    }
    if (commitmentRisk) {
      flags.push({ code: "COMMITMENT_PRESSURE", label: "Commitment pressure", tone: "warn" });
    } else if (hasPressure) {
      flags.push({ code: "DECISION_PRESSURE", label: "Decision pressure", tone: "warn" });
    }
    if (recentSentCount >= 2) {
      flags.push({ code: "BURST", label: `Burst · ${recentSentCount + 1} in a row`, tone: "warn" });
    }

    const burstHeld = recentSentCount >= 2 && !text.startsWith("*");
    const risky = insultCheck.matched || commitmentRisk || burstHeld;

    // Only attach late-night timing flag/advice when there is an actual risk or pressure
    let timingAdvice = null;
    if (risky || hasPressure || recentSentCount >= 2) {
      if (isLateNight) {
        const hh = String(nowHour).padStart(2, "0");
        flags.push({ code: "LATE_NIGHT", label: `Late night · ${hh}:00`, tone: "warn" });
        timingAdvice = "Late-night timing — wait 15m or revisit tomorrow morning.";
      } else if (commitmentRisk || hasPressure) {
        timingAdvice = "Suggested timing: wait 15m–1h before committing.";
      } else if (insultCheck.matched) {
        timingAdvice = "Suggested timing: pause 15m before replying.";
      }
    }

    if (ctx.audienceLabel && (risky || hasPressure || recentSentCount >= 2)) {
      flags.push({ code: "AUDIENCE", label: ctx.audienceLabel, tone: "neutral" });
    }

    // Determine suggested replacement (NEVER invent facts, apologies, or requests)
    let next = null;
    let suggestionLabel = "Suggested replacement";
    if (insultCheck.matched) {
      if (nonEmptyCleaned.length === 0) {
        next = null; // Pure insult: do NOT invent "hey, got a sec?"
      } else {
        next = collapseMultiLineGreetingAndRequest(nonEmptyCleaned);
        suggestionLabel = nonEmptyCleaned.length >= 2 || text.includes("\n")
          ? "Combined clean draft (your voice)"
          : "Minimal edit (your voice)";
      }
    } else if (commitmentRisk) {
      next = buyTimeForLanguage(lang);
      suggestionLabel = "Buy-time reply (no unintended promise)";
    } else if (frustrationCheck.softened) {
      next = polishedRaw.trim();
      suggestionLabel = "Lighter wording (optional)";
      flags.push({ code: "SOFTEN_TONE", label: "Optional polish", tone: "neutral" });
    } else if (polishedRaw.trim() !== text) {
      next = polishedRaw.trim();
      suggestionLabel = "Minimal English edit";
    } else if (hasPressure) {
      next = buyTimeForLanguage(lang);
      suggestionLabel = "Buy-time option";
    }

    // If nothing risky, no edit, no pressure, no burst, and no hint -> stay completely quiet!
    if (!risky && !next && !hint && recentSentCount < 2) {
      return null;
    }

    if (next && applyDirectInsultCheck(next).matched) next = null;
    const action = risky ? "hold" : "suggest";
    const severity = insultCheck.matched ? "C3" : commitmentRisk || burstHeld ? "C2" : flags.length > 0 || next ? "C1" : "C0";

    return {
      risky,
      action,
      severity,
      holdSeconds: insultCheck.matched || burstHeld ? 5 : commitmentRisk ? 3 : 0,
      next,
      suggestionLabel,
      flags,
      timingAdvice,
      hint,
      lang,
    };
  }

  function sendKey(e, mail) {
    if (!e || e.key !== "Enter" || e.isComposing || e.shiftKey || e.altKey) return false;
    if (mail) return !!(e.metaKey || e.ctrlKey);
    return !e.ctrlKey && !e.metaKey;
  }

  const api = { review, sendKey, detectLanguage, normalize };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else window.CGuardReview = api;
})();
