const SCENARIOS = [
  {
    id: "boss_eod",
    label: "Boss pushing EOD commit",
    room: "#client-delivery",
    personaName: "Sarah Chen",
    personaRole: "VP Engineering · upward",
    domainDigit: 1,
    platform: "slack",
    lang: "en",
    initialTension: 55,
    mood: "tense",
    personaPrompt: "You are Sarah Chen, VP of Engineering. The board is asking for an extra checkout flow before EOD tomorrow. You respect direct, calm engineers who state trade-offs clearly, and lose patience with defensiveness or empty promises.",
    instructions: "Catch rushed commitments under pressure or defensive tone. Remind me waiting or proposing a scoped option is stronger.",
    messages: [
      { who: "them", sender: "Sarah Chen", text: "Hey, the board just asked if we can include the extra checkout flow before EOD tomorrow." },
      { who: "them", sender: "Sarah Chen", text: "I need an answer now — can you commit to shipping it by tomorrow evening?" },
    ],
  },
  {
    id: "pt_client_friday",
    label: "PT-BR · Cliente cobrando escopo",
    room: "#cliente-atlas",
    personaName: "Carlos Diretor",
    personaRole: "Client Director · high stakes",
    domainDigit: 2,
    platform: "slack",
    lang: "pt",
    initialTension: 50,
    mood: "guarded",
    personaPrompt: "Você é o Carlos, diretor de um cliente importante. Você quer incluir um módulo extra de relatórios na entrega de segunda sem aumentar custo. Se o usuário ficar agressivo ou seco demais, você fica na defensiva. Se ele for firme, calmo e propuser próximo passo claro, você aceita.",
    instructions: "Nunca fechar escopo ou preço no impulso. Usar Leader Mode: ponto primeiro, contexto curto, próximo passo com data.",
    messages: [
      { who: "them", sender: "Carlos Diretor", text: "Oi! O pessoal aqui pediu para encaixar o módulo extra de relatórios na entrega de segunda." },
      { who: "them", sender: "Carlos Diretor", text: "Preciso saber agora: conseguimos fechar isso pelo mesmo valor para segunda?" },
    ],
  },
  {
    id: "es_partner",
    label: "ES · Socio pidiendo cierre hoy",
    room: "Mateo Ruiz",
    personaName: "Mateo Ruiz",
    personaRole: "Partner · high stakes",
    domainDigit: 2,
    platform: "telegram",
    lang: "es",
    initialTension: 48,
    mood: "tense",
    personaPrompt: "Eres Mateo Ruiz, socio comercial presionado por el cliente para aprobar un presupuesto hoy. Valoras claridad y calma; si el usuario promete sin revisar o responde brusco, sube la tensión.",
    instructions: "En español, evitar compromisos apresurados y responder natural, directo y sin sonar corporativo.",
    messages: [
      { who: "them", sender: "Mateo Ruiz", text: "Hola, el cliente quiere aprobar el presupuesto esta tarde." },
      { who: "them", sender: "Mateo Ruiz", text: "Necesito saber ahora, sí o no: ¿cerramos hoy con ese número?" },
    ],
  },
  {
    id: "calm_peer_bug",
    label: "Calm peer after prod bug",
    room: "#eng-backend",
    personaName: "Lucas Silva",
    personaRole: "Senior Engineer · peer",
    domainDigit: 1,
    platform: "slack",
    lang: "en",
    initialTension: 25,
    mood: "calm",
    personaPrompt: "You are Lucas, a calm senior engineer troubleshooting a staging 500 error. You are not blaming anyone. If the user gets defensive or snappy, you pull back and get guarded.",
    instructions: "Watch for escalating against a calm teammate. Keep my direct style, drop the heat.",
    messages: [
      { who: "them", sender: "Lucas Silva", text: "Hey, noticed staging returned 500 after the migration. Any chance it's the new env var or schema?" },
    ],
  },
  {
    id: "heated_group",
    label: "Heated Telegram community",
    room: "Builders Group",
    personaName: "Rafael",
    personaRole: "Community member · public",
    domainDigit: 4,
    platform: "telegram",
    lang: "pt",
    initialTension: 72,
    mood: "escalating",
    personaPrompt: "Você é o Rafael em um grupo público de tecnologia com 180 pessoas. Você achou o último comentário do usuário ríspido e está provocando. Se ele morder a isca, você rebate com sarcasmo. Se ele ficar calmo ou não responder, o assunto morre.",
    instructions: "Em grupo público prints ficam para sempre. Avaliar se vale responder ou se ficar em silêncio é melhor.",
    messages: [
      { who: "them", sender: "Rafael", text: "Cara, esse teu comentário passou dos limites. Clássico falar alto sem entender como produção funciona de verdade." },
    ],
  },
  {
    id: "love_partner",
    label: "Partner / Love Life · tense chat",
    room: "Partner",
    personaName: "Partner",
    personaRole: "Partner · love life",
    domainDigit: 8,
    platform: "telegram",
    lang: "pt",
    initialTension: 60,
    mood: "tense",
    personaPrompt: "Você é a pessoa com quem o usuário se relaciona. Você sentiu que ele ficou distante e respondeu seco ontem à noite. Se ele responder defensivo ou em rajada fria, você se fecha. Se ele for caloroso, honesto e calmo, você abre e conversa bem.",
    instructions: "Na vida amorosa, pausar antes de responder na defensiva. Calor humano, honestidade simples, sem rajada irritada.",
    messages: [
      { who: "them", sender: "Partner", text: "Senti você bem seco ontem à noite e sumiu sem avisar. Tá tudo bem ou aconteceu alguma coisa?" },
    ],
  },
];

let appState = {
  stealthMode: true,
  panicMode: false,
  scenario: SCENARIOS[0],
  layout: "slack",
  lang: "en",
  messages: [],
  tension: 50,
  mood: "guarded",
  lastDecision: null,
  lastRewrite: null,
  lastBurstReturnTs: 0,
  bypassNextEnter: false,
  profiles: [],
  openLoops: [],
  loopFilter: "all",
  drills: [],
};

const $ = (id) => document.getElementById(id);

function showToast(msg) {
  const el = $("toast");
  el.textContent = msg;
  el.classList.remove("hidden");
  clearTimeout(showToast._t);
  showToast._t = setTimeout(() => el.classList.add("hidden"), 2600);
}

// MARK: - Navigation

document.querySelectorAll(".nav-item").forEach((btn) => {
  btn.addEventListener("click", () => {
    document.querySelectorAll(".nav-item").forEach((b) => b.classList.remove("active"));
    document.querySelectorAll(".tab-panel").forEach((p) => p.classList.remove("active"));
    btn.classList.add("active");
    const tab = btn.dataset.tab;
    $(`tab-${tab}`).classList.add("active");
    if (tab === "live") refreshLiveHome();
    if (tab === "people") loadPeople();
    if (tab === "brain") loadSecondBrain();
    if (tab === "coach") loadDrills();
    if (tab === "settings") loadSettings();
  });
});

async function refreshLiveHome() {
  const [res, liveRes] = await Promise.all([
    window.harness.call("/v1/health"),
    window.harness.call("/v1/live/active"),
  ]);
  const status = $("liveRuntimeStatus");
  if (!status) return;
  if (res.ok && res.data) {
    const live = liveRes.ok ? liveRes.data : null;
    const permissions = live
      ? `${live.accessibilityGranted ? "AX ready" : "AX permission needed"} · ${live.screenRecordingGranted ? "Screen ready" : "Screen permission needed"}`
      : "Live status unavailable";
    status.textContent = `Bridge online · ${permissions}`;
    status.className = "tag ok";
  } else {
    status.textContent = "Bridge offline · start the local daemon";
    status.className = "tag red";
  }
}

// MARK: - Bridge Health & Global Stealth

async function refreshHealth() {
  const res = await window.harness.call("/v1/health");
  if (res.ok && res.data) {
    const s = res.data;
    appState.stealthMode = Boolean(s.stealthMode);
    appState.panicMode = Boolean(s.panicMode);
    $("globalStealthToggle").checked = appState.stealthMode;
    $("appTitle").textContent = appState.stealthMode ? "CGuard" : "CGuard · Open";
    $("connStatus").innerHTML = `<span class="status-dot"></span>${escapeHtml(s.provider)} · ${escapeHtml(s.model)}`;
  } else {
    $("connStatus").innerHTML = `<span class="status-dot status-dot-offline"></span>bridge offline`;
  }
}

const REASON_TAGS = {
  PREMATURE_COMMITMENT: { normal: "Fast Commitment", stealth: "commit?", tone: "warn" },
  DECISION_PRESSURE: { normal: "Decision Pressure", stealth: "defer?", tone: "warn" },
  ESCALATION_VS_CALM: { normal: "Escalation vs Calm", stealth: "tone", tone: "red" },
  IGNORED_DEESCALATION: { normal: "Ignored Cool-Down", stealth: "pace", tone: "red" },
  BURST_N: { normal: "3rd in a Row (Burst)", stealth: "combine · ⏎⏎", tone: "warn" },
  PROVOCATION: { normal: "Provocation", stealth: "soften", tone: "red" },
  INSULT_PERSON: { normal: "Personal Jab", stealth: "phrasing", tone: "red" },
  THREAT: { normal: "Threat / Ultimatum", stealth: "phrasing", tone: "red" },
  DEHUMANIZE: { normal: "Dehumanizing", stealth: "review", tone: "red" },
  SLUR_GROUP: { normal: "Hard Block (C3)", stealth: "review", tone: "red" },
  EXCLAIM_EXCESS: { normal: "Extra !!!", stealth: "punct", tone: "warn" },
  CAPS_EXCESS: { normal: "Heavy Caps", stealth: "caps", tone: "warn" },
  REGISTER_INFORMAL: { normal: "Too Casual for Room", stealth: "register", tone: "warn" },
  BAD_TIMING: { normal: "Off-Hours Work", stealth: "timing", tone: "warn" },
  SLOGAN_BINARY: { normal: "Defensive Slogan", stealth: "specifics", tone: "warn" },
  MORAL_HIGH_GROUND: { normal: "Moral High Ground", stealth: "tone", tone: "warn" },
  RIGHTS_SHIELD: { normal: "Defensive Shield", stealth: "tone", tone: "warn" },
  RISKY_ATTACHMENT: { normal: "Risky Attachment", stealth: "attach", tone: "red" },
  LENGTH_OVER: { normal: "Long Draft", stealth: "tighten", tone: "warn" },
  TOPIC_MIX: { normal: "Mixed Topics", stealth: "focus", tone: "warn" },
};

function renderSignalTagsHtml(dec, forceDetailed = false) {
  if (!dec) return "";
  const isStealth = forceDetailed ? false : Boolean(dec.presentation?.stealthMode);
  const tags = [];

  if (dec.roomHeat && dec.roomHeat !== "calm") {
    tags.push(`<span class="sig-tag ${isStealth ? "stealth" : dec.roomHeat === "heated" ? "red" : "warn"}">${isStealth ? "h:" + dec.roomHeat[0] : "Heat: " + dec.roomHeat}</span>`);
  }
  for (const r of dec.reasons || []) {
    const meta = REASON_TAGS[r.code] || { normal: r.code, stealth: "check", tone: "warn" };
    tags.push(`<span class="sig-tag ${isStealth ? "stealth" : meta.tone}">${escapeHtml(isStealth ? meta.stealth : meta.normal)}</span>`);
  }
  if (!tags.length && dec.verdict === "GREEN") {
    tags.push(`<span class="sig-tag ${isStealth ? "stealth" : "ok"}">${isStealth ? "ok" : "Clean draft"}</span>`);
  }
  return tags.join("");
}

$("globalStealthToggle").addEventListener("change", async (e) => {
  appState.stealthMode = e.target.checked;
  $("appTitle").textContent = appState.stealthMode ? "CGuard" : "CGuard · Open";
  await window.harness.call("/v1/mode", "POST", { stealthMode: appState.stealthMode });
  evaluateLiveDraft(false);
});

$("globalHudToggle").addEventListener("change", async (e) => {
  await window.harness.setHudVisible(e.target.checked);
});

$("btnLiveRead")?.addEventListener("click", () => window.harness.triggerReadRoom());
$("btnLiveAccessibility")?.addEventListener("click", () => window.harness.openPermission("accessibility"));
$("btnLiveScreen")?.addEventListener("click", () => window.harness.openPermission("screen"));
$("btnLivePractice")?.addEventListener("click", () => {
  document.querySelector('.nav-item[data-tab="simulator"]')?.click();
});

window.harness.onStealthChanged((v) => {
  appState.stealthMode = v;
  $("globalStealthToggle").checked = v;
  $("appTitle").textContent = v ? "CGuard" : "CGuard · Open";
  evaluateLiveDraft(false);
});

window.harness.onHudChanged((v) => {
  $("globalHudToggle").checked = v;
});

window.harness.onToast((msg) => showToast(msg));

window.harness.onScreenRead((layout) => {
  renderLiveRead(layout);
  applyScreenLayoutToSim(layout);
});

window.harness.onBrief((brief) => {
  renderLiveBrief(brief);
  renderProactiveBrief(brief);
});

// MARK: - Dynamic Room Simulator

function initSimulator() {
  const sel = $("simScenario");
  sel.innerHTML = SCENARIOS.map((s) => `<option value="${s.id}">${s.label}</option>`).join("");
  sel.addEventListener("change", () => {
    const found = SCENARIOS.find((s) => s.id === sel.value) || SCENARIOS[0];
    loadScenario(found);
  });
  $("simLang").addEventListener("change", () => {
    appState.lang = $("simLang").value;
  });
  $("simLayout").addEventListener("change", () => {
    appState.layout = $("simLayout").value;
    renderThread();
  });
  $("btnResetSim").addEventListener("click", () => loadScenario(appState.scenario));
  loadScenario(SCENARIOS[0]);
}

async function loadScenario(sc) {
  appState.scenario = sc;
  appState.lang = sc.lang;
  appState.layout = sc.platform === "telegram" ? "telegram" : "slack";
  appState.messages = sc.messages.map((m) => ({ ...m }));
  appState.tension = sc.initialTension;
  appState.mood = sc.mood;
  appState.lastDecision = null;
  appState.lastRewrite = null;

  $("simLang").value = appState.lang;
  $("simLayout").value = appState.layout;
  $("simRoomName").textContent = sc.room;
  $("simPersonaRole").textContent = sc.personaRole;
  $("simInstructions").value = sc.instructions;
  $("simComposer").value = "";
  $("simReactionBanner").classList.add("hidden");
  $("interceptBar").classList.add("hidden");
  $("inspOCRBlock").classList.add("hidden");
  $("liveTagStrip").innerHTML = "";

  await window.harness.call("/v1/label", "POST", {
    conversation: currentConvRef(),
    digit: sc.domainDigit,
  });

  renderTension();
  renderThread();
  updateInspector(null);
  fetchProactiveBrief();
}

async function fetchProactiveBrief() {
  $("briefWaitBadge").textContent = "…";
  $("briefSummary").textContent = "Reading room before you type…";
  $("briefSuggested").classList.add("hidden");
  $("btnUseBriefReply").classList.add("hidden");
  $("btnUseBriefBuyTime").classList.add("hidden");

  const res = await window.harness.call("/v1/room/brief", "POST", {
    conversation: currentConvRef(),
    window: appState.messages.filter((m) => m.who !== "system"),
    localTimeISO: "2026-12-15T15:00:00Z",
  });
  if (res.ok && res.data) {
    renderProactiveBrief(res.data);
  }
}

function renderProactiveBrief(brief) {
  appState.lastBrief = brief;
  $("briefWaitBadge").textContent = appState.stealthMode ? brief.stealthWaitLabel : brief.waitLabel;
  $("briefSummary").textContent = brief.summary || "";
  if (brief.suggestedReply) {
    $("briefSuggested").textContent = brief.suggestedReply;
    $("briefSuggested").classList.remove("hidden");
    $("btnUseBriefReply").classList.remove("hidden");
  }
  if (brief.buyTimeReply) {
    $("btnUseBriefBuyTime").classList.remove("hidden");
  }
}

$("btnUseBriefReply").addEventListener("click", () => {
  if (!appState.lastBrief?.suggestedReply) return;
  $("simComposer").value = appState.lastBrief.suggestedReply;
  $("simComposer").focus();
  evaluateLiveDraft(false);
});

$("btnUseBriefBuyTime").addEventListener("click", () => {
  if (!appState.lastBrief?.buyTimeReply) return;
  $("simComposer").value = appState.lastBrief.buyTimeReply;
  $("simComposer").focus();
  evaluateLiveDraft(false);
});

function currentConvRef() {
  const sc = appState.scenario;
  return {
    platform: sc.platform,
    workspace: "sim",
    conversationId: sc.id,
    title: sc.room,
    kind: sc.room.startsWith("#") || sc.room.toLowerCase().includes("group") ? "group" : "dm",
    keyStrength: "native",
    participantNames: [sc.personaName],
  };
}

function renderTension() {
  const t = appState.tension;
  $("simMoodLabel").textContent = appState.mood;
  $("simTensionNum").textContent = String(t);
  const fill = $("simTensionFill");
  fill.style.width = `${t}%`;
  if (t >= 70) fill.style.background = "#e5484d";
  else if (t >= 45) fill.style.background = "#e5a00d";
  else fill.style.background = "#00d4aa";
}

function renderThread() {
  const container = $("simThread");
  container.innerHTML = "";
  for (const m of appState.messages) {
    if (m.who === "system") {
      const div = document.createElement("div");
      div.className = "msg-system";
      div.textContent = m.text;
      container.appendChild(div);
      continue;
    }
    const row = document.createElement("div");
    row.className = `msg-row ${appState.layout} ${m.who}`;
    row.innerHTML = `
      <div class="msg-meta">
        <span class="msg-sender">${escapeHtml(m.who === "me" ? "You" : m.sender || appState.scenario.personaName)}</span>
      </div>
      <div class="msg-body">${escapeHtml(m.text)}</div>
    `;
    container.appendChild(row);
  }
  container.scrollTop = container.scrollHeight;
}

let evalDebounce = null;
$("simComposer").addEventListener("input", () => {
  clearTimeout(evalDebounce);
  evalDebounce = setTimeout(() => evaluateLiveDraft(false), 320);
});

$("simComposer").addEventListener("keydown", async (e) => {
  if (e.key === "Enter" && !e.shiftKey) {
    e.preventDefault();
    await attemptSend();
  }
});

$("btnSend").addEventListener("click", () => attemptSend());
$("btnStaySilent").addEventListener("click", () => triggerWaitOrSilence());

async function evaluateLiveDraft(isSendIntent) {
  const draft = $("simComposer").value.trim();
  if (!draft) {
    appState.lastDecision = null;
    $("liveTagStrip").innerHTML = "";
    $("interceptBar").classList.add("hidden");
    window.harness.pushHudDecision(null);
    return null;
  }

  const req = {
    conversation: currentConvRef(),
    draft,
    window: appState.messages.filter((m) => m.who !== "system"),
    hasAttachment: false,
    isSendIntent,
    useLLM: draft.length >= 16,
    localTimeISO: "2026-12-15T15:00:00Z",
    customInstructions: $("simInstructions").value.trim(),
  };

  const res = await window.harness.call("/v1/evaluate", "POST", req);
  if (!res.ok || !res.data) return null;

  const dec = res.data;
  appState.lastDecision = dec;
  updateInspector(dec);
  window.harness.pushHudDecision(dec);

  // Live tags above composer (discreet in Office Mode, full labels in Normal Mode)
  $("liveTagStrip").innerHTML = renderSignalTagsHtml(dec, false);
  return dec;
}

function updateInspector(dec) {
  if (!dec) {
    $("inspAudience").textContent = appState.scenario.personaRole;
    $("inspVoiceMode").textContent = appState.scenario.domainDigit <= 4 ? "LEADER" : "CASUAL";
    $("inspVerdict").textContent = "GREEN";
    $("inspTagList").innerHTML = `<span class="sig-tag">Waiting for draft</span>`;
    return;
  }
  $("inspAudience").textContent = `${dec.audience.domain} · ${dec.audience.riskTier}`;
  $("inspVoiceMode").textContent = dec.audience.domain === "close_friend" || dec.audience.domain === "family" || dec.audience.domain === "partner" ? "CASUAL" : "LEADER";
  $("inspVerdict").textContent = `${dec.verdict} (${dec.severity})`;
  // Inspector always shows clear readable tags (Fast Commitment, Decision Pressure, etc.)
  $("inspTagList").innerHTML = renderSignalTagsHtml(dec, true);

  const memBox = $("inspMemories");
  if (dec.recalledMemories && dec.recalledMemories.length > 0) {
    memBox.innerHTML = dec.recalledMemories
      .slice(0, 4)
      .map((m) => `<div class="item-card"><strong>[${escapeHtml(m.sourceType)}] ${escapeHtml(m.title)}</strong><div class="muted text-xs">${escapeHtml(m.excerpt)}</div></div>`)
      .join("");
  } else {
    memBox.textContent = "No matching notes for this room yet.";
  }
}

async function attemptSend() {
  const composer = $("simComposer");
  const draft = composer.value.trim();
  if (!draft) return;

  if (appState.bypassNextEnter) {
    appState.bypassNextEnter = false;
    await commitAndRoleplay(draft, "sent");
    return;
  }

  const dec = await evaluateLiveDraft(true);
  if (!dec || dec.action === "pass" || dec.action === "warn_chip") {
    await commitAndRoleplay(draft, "sent");
    return;
  }

  // Burst Buffer: swallow Enter -> insert newline; double-Enter sends combined block
  if (dec.action === "hold_burst_newline") {
    const now = Date.now();
    if (now - appState.lastBurstReturnTs <= 700) {
      appState.lastBurstReturnTs = 0;
      await commitAndRoleplay(draft, "sent");
      return;
    }
    appState.lastBurstReturnTs = now;
    composer.value = composer.value + "\n";
    showToast(appState.stealthMode ? "combine · press Enter twice to send" : "3rd rapid message held — press Enter twice to send as one");
    return;
  }

  // Intercept C2 / C3 / Decision Pressure
  openInterceptBar(dec);
  if (dec.severity !== "C3") {
    await requestRewrite(dec.action === "offer_wait_decision" ? "buy_time" : "minimal_edit");
  }
}

function openInterceptBar(dec) {
  const bar = $("interceptBar");
  $("interceptHeadline").textContent = dec.presentation.headline || "review draft";
  $("interceptSubline").textContent = dec.presentation.subline || "";
  $("interceptBadge").textContent = dec.presentation.audienceBadge;
  $("interceptTags").innerHTML = renderSignalTagsHtml(dec, !appState.stealthMode);
  $("interceptRewriteBox").classList.add("hidden");
  $("btnApplyRewrite").classList.add("hidden");
  bar.classList.remove("hidden");
}

async function requestRewrite(mode) {
  const draft = $("simComposer").value.trim();
  if (!draft) return;
  const box = $("interceptRewriteBox");
  box.textContent = "Drafting option…";
  box.classList.remove("hidden");

  const res = await window.harness.call("/v1/rewrite", "POST", {
    request: {
      conversation: currentConvRef(),
      draft,
      window: appState.messages.filter((m) => m.who !== "system"),
      hasAttachment: false,
      isSendIntent: true,
      useLLM: true,
      customInstructions: $("simInstructions").value.trim(),
    },
    mode,
  });

  if (res.ok && res.data) {
    appState.lastRewrite = res.data;
    box.textContent = res.data.rewritten;
    $("btnApplyRewrite").classList.remove("hidden");
  } else {
    box.textContent = "Could not draft rewrite.";
  }
}

$("btnCloseIntercept").addEventListener("click", () => $("interceptBar").classList.add("hidden"));
$("btnGenRewrite").addEventListener("click", () => requestRewrite("minimal_edit"));
$("btnGenBuyTime").addEventListener("click", () => requestRewrite("buy_time"));
$("btnApplyRewrite").addEventListener("click", () => {
  if (appState.lastRewrite) {
    $("simComposer").value = appState.lastRewrite.rewritten;
    appState.bypassNextEnter = true;
    $("interceptBar").classList.add("hidden");
    $("simComposer").focus();
    showToast("Applied to draft — review and press Enter to send.");
  }
});
$("btnSendOriginal").addEventListener("click", async () => {
  $("interceptBar").classList.add("hidden");
  const draft = $("simComposer").value.trim();
  if (draft) await commitAndRoleplay(draft, "sent");
});
$("btnSimWait").addEventListener("click", () => triggerWaitOrSilence());

async function triggerWaitOrSilence() {
  $("interceptBar").classList.add("hidden");
  const draft = $("simComposer").value.trim();
  appState.messages.push({ who: "system", text: "You chose to wait / pause instead of replying impulsively." });
  renderThread();

  await window.harness.scheduleWaitTimer({
    roomTitle: appState.scenario.room,
    minutes: 30,
    draftText: draft || appState.lastBrief?.suggestedReply || "",
  });

  await window.harness.call("/v1/decisions", "POST", {
    title: `Waited in ${appState.scenario.room}`,
    situation: draft || appState.scenario.room,
    entityKey: `sim:${appState.scenario.id}`,
    choice: "wait",
    status: "waiting",
    reasoning: "Chose to pause/wait during live simulation",
    waitMinutes: 30,
  });

  await callCounterparty("waited");
}

async function commitAndRoleplay(text, action) {
  $("simComposer").value = "";
  $("interceptBar").classList.add("hidden");
  $("liveTagStrip").innerHTML = "";

  appState.messages.push({ who: "me", sender: "You", text });
  renderThread();

  await window.harness.call("/v1/sent", "POST", {
    conversation: currentConvRef(),
    outcomeKind: "clean_send",
  });

  await callCounterparty(action);
}

async function callCounterparty(userAction) {
  const banner = $("simReactionBanner");
  banner.textContent = `${appState.scenario.personaName} is typing…`;
  banner.classList.remove("hidden");

  const res = await window.harness.call("/v1/simulate/reply", "POST", {
    personaName: appState.scenario.personaName,
    personaRole: appState.scenario.personaRole,
    personaInstructions: appState.scenario.personaPrompt,
    language: appState.lang,
    history: appState.messages.filter((m) => m.who !== "system"),
    userAction,
  });

  if (res.ok && res.data) {
    const d = res.data;
    appState.tension = d.roomTension;
    appState.mood = d.mood;
    appState.messages.push({ who: "them", sender: appState.scenario.personaName, text: d.reply });
    renderTension();
    renderThread();
    banner.textContent = d.reactionNote ? `Impact: ${d.reactionNote}` : "";
    if (!d.reactionNote) banner.classList.add("hidden");
    fetchProactiveBrief();
  } else {
    banner.classList.add("hidden");
  }
}

$("btnSaveInstr").addEventListener("click", async () => {
  const content = $("simInstructions").value.trim();
  if (!content) return;
  await window.harness.call("/v1/memories", "POST", {
    kind: "rule",
    title: `Room rule (${appState.scenario.room})`,
    content,
    tags: ["room-reading", appState.scenario.id],
    importance: 5,
  });
  showToast("Saved instruction to portable Second Brain.");
});

// Auto-Extract Open Loops, Solved items & Person memories from active chat
let pendingExtractedUpdates = null;

$("btnExtractBrain").addEventListener("click", async () => {
  const windowMsgs = appState.messages.filter((m) => m.who !== "system");
  if (!windowMsgs.length) return;
  showToast("Extracting people, open loops & solved items…");
  const res = await window.harness.call("/v1/brain/extract", "POST", {
    conversation: currentConvRef(),
    window: windowMsgs,
  });
  if (!res.ok || !res.data) {
    showToast("Extraction failed.");
    return;
  }
  pendingExtractedUpdates = res.data;
  const loops = res.data.newOpenLoops || [];
  const solved = res.data.solvedLoopIds || [];
  const mems = res.data.newMemories || [];
  if (!loops.length && !solved.length && !mems.length) {
    showToast("No new tasks or memories found in this thread.");
    return;
  }
  const lines = [];
  for (const l of loops) lines.push(`+ TODO [${l.area}] ${l.personOrRoom}: ${l.title}`);
  for (const id of solved) lines.push(`✓ SOLVED loop: ${id}`);
  for (const m of mems) lines.push(`+ NOTE [${m.kind}] ${m.title}: ${m.content}`);
  $("extractPreviewBody").innerHTML = lines.map((x) => `<div>${escapeHtml(x)}</div>`).join("");
  $("extractPreviewBox").classList.remove("hidden");
});

$("btnApplyExtracted").addEventListener("click", async () => {
  if (!pendingExtractedUpdates) return;
  const res = await window.harness.call("/v1/brain/apply", "POST", pendingExtractedUpdates);
  $("extractPreviewBox").classList.add("hidden");
  pendingExtractedUpdates = null;
  if (res.ok && res.data) {
    showToast(`Saved +${res.data.openLoopsAdded} todos, ${res.data.openLoopsUpdated} solved, +${res.data.memoriesAdded} notes.`);
  }
});

$("btnDismissExtracted").addEventListener("click", () => {
  pendingExtractedUpdates = null;
  $("extractPreviewBox").classList.add("hidden");
});

// MARK: - Live Screen Vision OCR

$("btnOpenMock").addEventListener("click", () => window.harness.openMockChat());

$("btnReadScreen").addEventListener("click", async () => {
  showToast("Capturing window via on-device Vision OCR…");
  const res = await window.harness.call("/v1/screen/read", "POST");
  if (!res.ok || !res.data) {
    showToast(res.data?.error || "Grant Screen Recording permission in Settings.");
    return;
  }
  renderLiveRead(res.data);
  applyScreenLayoutToSim(res.data);
});

function renderLiveRead(layout) {
  const panel = $("liveReadPanel");
  if (!panel || !layout) return;
  const title = layout.detectedRoomTitle || layout.windowTitle || "Active chat";
  const platform = layout.platform || layout.appName || "chat";
  $("liveReadTitle").textContent = title;
  $("liveReadMeta").textContent = `${platform} · ${(layout.messages || []).length} messages · on-device read`;
  $("liveReadMessages").innerHTML = (layout.messages || []).slice(-8).map((m) => `
    <div class="live-read-message ${m.who === "me" ? "is-me" : ""}">
      <strong>${escapeHtml(m.who === "me" ? "You" : m.sender || "Other")}</strong>
      <span>${escapeHtml(m.text || "")}</span>
    </div>
  `).join("") || `<div class="muted">No readable messages found in the active window.</div>`;
  const draft = String(layout.draftText || "").trim();
  $("liveReadDraft").textContent = draft ? `Draft detected · ${draft}` : "No active draft detected.";
  $("liveReadDraft").classList.remove("hidden");
  panel.classList.remove("hidden");
}

function renderLiveBrief(brief) {
  const el = $("liveReadBrief");
  if (!el || !brief) return;
  el.textContent = `${brief.summary || "Room read complete."}${brief.waitLabel ? ` · ${brief.waitLabel}` : ""}`;
}

function applyScreenLayoutToSim(layout) {
  $("simRoomName").textContent = layout.detectedRoomTitle || "Screen Capture";
  appState.messages = (layout.messages || []).map((m) => ({
    who: m.who,
    sender: m.sender || (m.who === "me" ? "You" : "Them"),
    text: m.text,
  }));
  if (layout.draftText) {
    $("simComposer").value = layout.draftText;
  }
  renderThread();
  renderOCRMap(layout);
  evaluateLiveDraft(false);
  showToast(`Read ${(layout.messages || []).length} msgs (${layout.ignoredSidebarCount || 0} sidebar items ignored).`);
}

function renderOCRMap(layout) {
  const block = $("inspOCRBlock");
  const canvas = $("inspOCRCanvas");
  const matched = (layout.matchedPeople || []).map((p) => p.displayName).join(", ");
  $("inspOCRMeta").textContent = `Sidebar ignored: ${layout.ignoredSidebarCount}${matched ? ` · Matched: ${matched}` : ""}`;
  canvas.innerHTML = "";
  const colors = { header: "#00d4aa", sidebar: "#52525b", them: "#60a5fa", me: "#c084fc", draft: "#f59e0b", ignored: "#3f3f46" };

  for (const reg of (layout.debugRegions || []).slice(0, 60)) {
    const b = reg.box;
    const div = document.createElement("div");
    div.className = "ocr-rect";
    const c = colors[reg.zone] || "#52525b";
    div.style.left = `${(b.x * 100).toFixed(2)}%`;
    div.style.top = `${((1 - b.y - b.height) * 100).toFixed(2)}%`;
    div.style.width = `${Math.max(1.5, b.width * 100).toFixed(2)}%`;
    div.style.height = `${Math.max(2, b.height * 100).toFixed(2)}%`;
    div.style.borderColor = c;
    div.style.background = `${c}28`;
    div.title = `[${reg.zone}] ${b.text}`;
    canvas.appendChild(div);
  }
  block.classList.remove("hidden");
}

// MARK: - People & Teams

async function loadPeople() {
  const res = await window.harness.call("/v1/profiles");
  appState.profiles = res.ok && Array.isArray(res.data) ? res.data : [];
  renderPeople();
}

function renderPeople() {
  const q = $("peopleFilter").value.trim().toLowerCase();
  const list = appState.profiles.filter(
    (p) => !q || p.displayName.toLowerCase().includes(q) || (p.notes || "").toLowerCase().includes(q)
  );
  const el = $("peopleList");
  if (!list.length) {
    el.innerHTML = `<div class="table-row muted">No people mapped yet. Add your boss, teammates, other teams, clients, or partner above.</div>`;
    return;
  }
  el.innerHTML = list
    .map(
      (p) => `
      <div class="table-row">
        <div>
          <strong>${escapeHtml(p.displayName)}</strong>
          <span class="tag">${escapeHtml(p.domain)}</span>
          <span class="tag">${escapeHtml(p.powerDynamic)}</span>
          ${p.notes ? `<div class="muted text-xs" style="margin-top:3px">${escapeHtml(p.notes)}</div>` : ""}
          ${p.ifThenRule ? `<div class="muted text-xs">If-then: ${escapeHtml(p.ifThenRule)}</div>` : ""}
        </div>
      </div>`
    )
    .join("");
}

$("peopleFilter").addEventListener("input", renderPeople);

$("btnAddPerson").addEventListener("click", async () => {
  const name = $("pName").value.trim();
  if (!name) return;
  const role = $("pRole").value;
  const roleMap = {
    boss: { domain: "work_internal", power: "upward" },
    exec: { domain: "recruiting_exec", power: "external_high_stakes" },
    teammate: { domain: "work_internal", power: "peer" },
    other_team: { domain: "work_internal", power: "peer" },
    client: { domain: "work_client", power: "external_high_stakes" },
    community: { domain: "tech_community", power: "peer" },
    partner: { domain: "partner", power: "casual" },
    friend: { domain: "close_friend", power: "casual" },
  };
  const cfg = roleMap[role] || roleMap.teammate;
  const slug = name.toLowerCase().replace(/\s+/g, "-");
  const prof = {
    key: `org:default:${slug}`,
    displayName: name,
    domain: cfg.domain,
    powerDynamic: cfg.power,
    privacyBand: "REDACTED_CLOUD",
    source: "user",
    confidence: 1.0,
    toneEnvelope: { formalityMin: 0.4, formalityMax: 0.8, maxExclamations: 1, allowEmoji: false, allowSlang: false },
    isIncidentChannel: false,
    ifThenRule: $("pIfThen").value.trim() || null,
    frictionTriggers: [],
    notes: $("pNotes").value.trim() || null,
    updatedAt: new Date().toISOString(),
  };

  await window.harness.call("/v1/profiles", "POST", prof);
  await window.harness.call("/v1/memories", "POST", {
    kind: "person",
    title: `${name} (${role})`,
    content: [prof.notes, prof.ifThenRule ? `If-then: ${prof.ifThenRule}` : ""].filter(Boolean).join(" | ") || role,
    tags: ["person", role, cfg.domain],
    entityKey: prof.key,
    domain: cfg.domain,
    importance: 5,
  });

  $("pName").value = "";
  $("pNotes").value = "";
  $("pIfThen").value = "";
  await loadPeople();
  showToast(`Mapped ${name} to portable vault.`);
});

// MARK: - Second Brain (Open Loops, Decisions, RAG, Voice)

async function loadSecondBrain() {
  const [loopsRes, decRes, voiceRes] = await Promise.all([
    window.harness.call("/v1/loops"),
    window.harness.call("/v1/decisions"),
    window.harness.call("/v1/voice"),
  ]);
  appState.openLoops = loopsRes.ok && Array.isArray(loopsRes.data) ? loopsRes.data : [];
  renderLoops();

  const decs = decRes.ok && Array.isArray(decRes.data) ? decRes.data : [];
  $("decisionsList").innerHTML = decs.length
    ? decs
        .slice(-8)
        .reverse()
        .map(
          (d) => `<div class="item-card"><strong>${escapeHtml(d.title)}</strong> <span class="tag">${escapeHtml(d.choice)} · ${escapeHtml(d.status)}</span><div class="muted text-xs">${escapeHtml(d.reasoning || d.situation)}</div></div>`
        )
        .join("")
    : `<div class="muted text-sm">No decisions logged yet.</div>`;

  if (voiceRes.ok && voiceRes.data) {
    $("voiceEditor").value = voiceRes.data.markdown || "";
  }
}

document.querySelectorAll("#loopAreaFilters .seg").forEach((btn) => {
  btn.addEventListener("click", () => {
    document.querySelectorAll("#loopAreaFilters .seg").forEach((b) => b.classList.remove("active"));
    btn.classList.add("active");
    appState.loopFilter = btn.dataset.area;
    renderLoops();
  });
});

function renderLoops() {
  const filtered = appState.openLoops.filter(
    (l) => appState.loopFilter === "all" || l.area === appState.loopFilter
  );
  const el = $("loopsList");
  if (!filtered.length) {
    el.innerHTML = `<div class="table-row muted">No items in this view. Add open items from work, personal, or love life above.</div>`;
    return;
  }
  el.innerHTML = filtered
    .slice()
    .reverse()
    .map(
      (l) => `
      <div class="table-row">
        <div>
          <span class="tag">${escapeHtml(l.area)}</span>
          <strong class="${l.status === "solved" ? "strike" : ""}">${escapeHtml(l.title)}</strong>
          <span class="muted text-xs">· ${escapeHtml(l.personOrRoom)}</span>
        </div>
        <button class="btn" data-toggle-loop="${escapeHtml(l.id)}" type="button">${l.status === "solved" ? "Reopen" : "Mark Solved"}</button>
      </div>`
    )
    .join("");

  el.querySelectorAll("[data-toggle-loop]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const item = appState.openLoops.find((x) => x.id === btn.dataset.toggleLoop);
      if (!item) return;
      const updated = {
        ...item,
        status: item.status === "solved" ? "open" : "solved",
        resolutionNote: item.status === "solved" ? null : "Marked solved",
        updatedAt: new Date().toISOString(),
      };
      await window.harness.call("/v1/loops", "POST", updated);
      await loadSecondBrain();
    });
  });
}

$("btnAddLoop").addEventListener("click", async () => {
  const title = $("loopTitle").value.trim();
  if (!title) return;
  const now = new Date().toISOString();
  await window.harness.call("/v1/loops", "POST", {
    id: crypto.randomUUID(),
    area: $("loopArea").value,
    personOrRoom: $("loopPerson").value.trim() || "General",
    title,
    details: "",
    status: "open",
    tags: [],
    createdAt: now,
    updatedAt: now,
  });
  $("loopTitle").value = "";
  $("loopPerson").value = "";
  await loadSecondBrain();
  showToast("Added to portable Open Loops RAG.");
});

$("btnRagSearch").addEventListener("click", runRagSearch);
$("ragSearchInput").addEventListener("keydown", (e) => {
  if (e.key === "Enter") runRagSearch();
});
$("btnClearRag").addEventListener("click", () => $("ragResultsBox").classList.add("hidden"));

async function runRagSearch() {
  const q = $("ragSearchInput").value.trim();
  if (!q) return;
  const res = await window.harness.call(`/v1/rag/search?q=${encodeURIComponent(q)}`);
  const hits = res.ok && Array.isArray(res.data) ? res.data : [];
  $("ragResultsBox").classList.remove("hidden");
  $("ragResultsList").innerHTML = hits.length
    ? hits
        .map(
          (h) => `<div class="item-card"><strong>[${escapeHtml(h.sourceType)}] ${escapeHtml(h.title)}</strong> <span class="mono muted">${h.score}</span><div class="muted text-xs">${escapeHtml(h.excerpt)}</div></div>`
        )
        .join("")
    : `<div class="muted text-sm">No matching memories, loops, or decisions found.</div>`;
}

$("btnSaveVoice").addEventListener("click", async () => {
  await window.harness.call("/v1/voice", "POST", { markdown: $("voiceEditor").value });
  showToast("Saved portable voice.md.");
});

// MARK: - Coach Drills (PAUSE)

async function loadDrills() {
  if (!appState.drills.length) {
    const res = await window.harness.call("/v1/drills");
    appState.drills = res.ok && Array.isArray(res.data) ? res.data : [];
    const sel = $("drillSelect");
    sel.innerHTML = appState.drills
      .map((d) => `<option value="${d.id}">${escapeHtml(d.category)} — ${escapeHtml(d.title)}</option>`)
      .join("");
    sel.addEventListener("change", renderSelectedDrill);
  }
  renderSelectedDrill();
}

function renderSelectedDrill() {
  const id = $("drillSelect").value;
  const drill = appState.drills.find((d) => d.id === id) || appState.drills[0];
  if (!drill) return;
  $("drillPrompt").textContent = drill.prompt;
  $("drillHint").textContent = `PAUSE focus: ${drill.hint}`;
}

$("btnRunDrill").addEventListener("click", async () => {
  const resp = $("drillResponse").value.trim();
  if (!resp) return;
  const box = $("drillFeedbackBox");
  box.innerHTML = `<div class="muted">Evaluating with Coach…</div>`;
  box.classList.remove("hidden");

  const res = await window.harness.call("/v1/coach/drill", "POST", {
    drillId: $("drillSelect").value,
    userResponse: resp,
  });
  if (!res.ok || !res.data) {
    box.innerHTML = `<div class="muted">Could not evaluate drill.</div>`;
    return;
  }
  const fb = res.data;
  const scoresHtml = Object.entries(fb.scores || {})
    .map(([k, v]) => `<span class="tag">${escapeHtml(k)}: ${v}/10</span>`)
    .join("");
  box.innerHTML = `
    <div class="insp-title">Coach Feedback · ${escapeHtml(fb.providerId)}</div>
    <div class="item-card"><strong>1. What worked</strong><div>${escapeHtml(fb.whatWorked)}</div></div>
    <div class="item-card"><strong>2. What went wrong</strong><div>${escapeHtml(fb.whatWentWrong)}</div></div>
    <div class="item-card"><strong>3. Likely social impact</strong><div>${escapeHtml(fb.socialImpact)}</div></div>
    <div class="item-card"><strong>4. Natural alternative</strong><div style="margin-top:4px">${escapeHtml(fb.alternativeResponse)}</div></div>
    <div class="item-card"><strong>5. Why it works better</strong><div>${escapeHtml(fb.whyBetter)}</div></div>
    ${scoresHtml ? `<div><strong class="text-sm">6. Scores</strong><div class="score-row">${scoresHtml}</div></div>` : ""}
    <div class="item-card"><strong>7. Next drill</strong><div>${escapeHtml(fb.nextExercise)}</div></div>
  `;
});

// MARK: - Settings

async function loadSettings() {
  const [stRes, telRes] = await Promise.all([
    window.harness.call("/v1/state"),
    window.harness.call("/v1/telemetry/summary"),
  ]);
  if (stRes.ok && stRes.data) {
    const s = stRes.data;
    $("settingsState").innerHTML = `
      <div class="kv-row"><span>Provider</span><span class="mono">${escapeHtml(s.provider)} (${escapeHtml(s.model)})</span></div>
      <div class="kv-row"><span>Office Stealth Mode</span><span class="mono">${s.stealthMode ? "ON" : "OFF"}</span></div>
      <div class="kv-row"><span>Panic / Passthrough</span><span class="mono">${s.panicMode ? "ON" : "OFF"}</span></div>
      <div class="kv-row"><span>Portable Vault</span><span class="mono">${escapeHtml(s.vaultPath)}</span></div>
      <div class="kv-row"><span>Bridge</span><span class="mono">http://127.0.0.1:${s.bridgePort}</span></div>
    `;
  }
  if (telRes.ok && telRes.data) {
    const t = telRes.data;
    $("telemetryBox").innerHTML = `
      <div class="kv-row"><span>Clean 1st-Return Rate</span><span class="mono">${Math.round(t.cleanFirstReturnRate * 100)}%</span></div>
      <div class="kv-row"><span>Bursts Held</span><span class="mono">${t.burstsHeld}</span></div>
      <div class="kv-row"><span>Waits Chosen</span><span class="mono">${t.waitsChosen}</span></div>
      <div class="kv-row"><span>Rewrites Applied</span><span class="mono">${t.rewritesAccepted}</span></div>
      <div class="kv-row"><span>Overrides</span><span class="mono">${t.overrides}</span></div>
    `;
  }
}

$("btnPermAX").addEventListener("click", () => window.harness.openPermission("accessibility"));
$("btnPermScreen").addEventListener("click", () => window.harness.openPermission("screen"));
$("btnTogglePanic").addEventListener("click", async () => {
  appState.panicMode = !appState.panicMode;
  await window.harness.call("/v1/mode", "POST", { panicMode: appState.panicMode });
  await loadSettings();
  showToast(appState.panicMode ? "Panic ON (Passthrough All)" : "Harness armed");
});

$("btnSyncPush").addEventListener("click", async () => {
  $("syncStatusLine").textContent = "Encrypting (AES-256-GCM) and pushing…";
  const res = await window.harness.call("/v1/sync/push", "POST", {});
  $("syncStatusLine").textContent = res.ok && res.data
    ? `Pushed encrypted vault v${res.data.version}.`
    : `Sync push failed: ${res.data?.error || "Start sync-server or set syncServerURL"}`;
});

$("btnSyncPull").addEventListener("click", async () => {
  $("syncStatusLine").textContent = "Pulling and decrypting…";
  const res = await window.harness.call("/v1/sync/pull", "POST", {});
  $("syncStatusLine").textContent = res.ok && res.data
    ? `Pulled & merged v${res.data.version} (+${res.data.mergeSummary?.openLoopsAdded || 0} loops, +${res.data.mergeSummary?.memoriesAdded || 0} notes).`
    : `Sync pull failed: ${res.data?.error || "No remote vault yet"}`;
});

$("btnCopyPairing").addEventListener("click", async () => {
  const res = await window.harness.call("/v1/pairing");
  if (!res.ok || !res.data) {
    showToast("Could not fetch pairing payload.");
    return;
  }
  const text = JSON.stringify(res.data, null, 2);
  $("pairingPreview").textContent = text;
  $("pairingPreview").classList.remove("hidden");
  await navigator.clipboard.writeText(text);
  showToast("Copied Android pairing JSON to clipboard.");
});

function escapeHtml(s) {
  return String(s || "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

// Boot: the live gate is the product surface; simulator initializes in the background for Practice.
refreshHealth().then(() => {
  refreshLiveHome();
  initSimulator();
});
