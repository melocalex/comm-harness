import test from "node:test";
import assert from "node:assert/strict";
import questions from "../shared/questions.js";
import safeguards from "../shared/safeguards.js";

test("M3 busy group question navigation: multi-part split, Mei correction, duplicate quote, Ben->Jo under All", () => {
  const msgs = [
    { id: "m1", sender: "Ana", text: "@Alex, did staging pass? Can we ship Friday?", threadId: "t1" },
    { id: "m2", sender: "Ben", text: "Jo, can you share the logs?", threadId: "t2" },
    { id: "m3", sender: "Mei", text: "Staging passed", threadId: "t1" },
    { id: "m4", sender: "Mei", text: "Payments still failing", threadId: "t1" },
    { id: "m5", sender: "Sam", text: "Alex, please review the rollback plan", threadId: "t3" },
    { id: "m6", sender: "Ana", text: "@Alex, did staging pass? Can we ship Friday?", isQuoteDuplicate: true },
  ];

  const extracted = questions.extractQuestions(msgs, { names: ["Alex"], handles: ["@alex"] });
  const forMe = extracted.filter((q) => q.bucket === "for_me");
  const all = extracted;

  assert.equal(forMe.length, 3, "Ana's 2 parts + rollback review must appear under For me (duplicate ignored)");
  assert.equal(all.length, 4, "Ben->Jo must appear under All");
  assert.equal(all.find((q) => q.sender === "Ben").relevance, "Asked someone else");

  const shipQ = forMe.find((q) => /ship friday/i.test(q.text));
  const ctxDraft = questions.draftFromContext(shipQ, msgs);
  assert.match(ctxDraft.draft, /Payments still failing/i);
  assert.match(ctxDraft.draft, /can’t confirm Friday yet/i);
  assert.equal(ctxDraft.basedOn[0].sender, "Mei");
});

test("M3 9A proactive one-line replies & 9B paired same-words-different-outcomes tests", () => {
  // 9A
  assert.ok(questions.suggestQuickReplies("Subiu e passou nos testes").some((r) => r.text === "boa!"));
  const prodReplies = questions.suggestQuickReplies("Pode subir em produção?");
  assert.ok(prodReplies.every((r) => !/^(ok|certo|fechado)$/i.test(r.text)), "Must suppress implicit approval");
  assert.ok(questions.suggestQuickReplies("Cadê vc?").every((r) => r.requiresUserTruth));
  assert.ok(questions.suggestQuickReplies("To mal hoje").some((r) => r.text === "To aqui"));
  const bugReplies = questions.suggestQuickReplies("Consegue olhar esse erro?");
  assert.equal(bugReplies.find((r) => r.text === "Vou checar e te falo").createsObligation, true);
  assert.equal(questions.suggestQuickReplies("Consegue olhar?", { addressedToSomeoneElse: true }).length, 0);

  // 9B paired tests
  assert.equal(questions.evaluateBrevityAndRapport("ok", { incomingText: "Atualizei o ticket." }).action, "stay_quiet");
  assert.equal(
    questions.evaluateBrevityAndRapport("ok", { incomingText: "Fiquei mal com o que aconteceu ontem." }).alternative,
    "entendi. quer falar sobre isso?"
  );
  assert.equal(
    questions.evaluateBrevityAndRapport("ok", { incomingText: "Posso fechar nesse valor?" }).action,
    "check_intent"
  );
  assert.equal(questions.evaluateBrevityAndRapport("Não.", { afterRefusalPushback: true }).action, "stay_quiet");
  assert.equal(questions.evaluateBrevityAndRapport("Não. Para o deploy.", { isIncident: true }).action, "stay_quiet");
  assert.equal(
    questions.evaluateBrevityAndRapport("até que enfim kkk", { isPublicThread: false, reciprocalTeasing: true }).action,
    "stay_quiet"
  );
  assert.equal(
    questions.evaluateBrevityAndRapport("até que enfim kkk", { isPublicThread: true, publicBlamePresent: true }).alternative,
    "boa, valeu por resolver"
  );
  assert.equal(
    questions.evaluateBrevityAndRapport("you fucking prick", { isBot: true }).action,
    "hold"
  );
});

test("M3 all 6 group safeguards + audience change mid-reply + 12A conflict + 12C confidentiality + Start from Intent", () => {
  // Audience change mid-reply (14 internal + 1 silent guest + 3 distinct critics + channel broadcast + blunt correction)
  const alerts = safeguards.evaluateGroupSafeguards(
    "you broke the deploy and our infra is a mess, totally sloppy",
    {
      isGroup: true,
      hasExternalGuest: true,
      channelBroadcast: true,
      recentMessages: [
        { who: "them", senderId: "u1", isCriticism: true },
        { who: "them", senderId: "u2", isCriticism: true },
        { who: "them", senderId: "u3", isCriticism: true },
      ],
    }
  );
  const codes = alerts.map((a) => a.code);
  assert.ok(codes.includes("EXTERNAL_GUEST_IN_ROOM"));
  assert.ok(codes.includes("WRONG_ROOM_OR_BROADCAST"));
  assert.ok(codes.includes("PUBLIC_CORRECTION_MOVE_TO_DM"));
  assert.ok(codes.includes("DOGPILING"));

  // Dogpiling negative test: 3 messages by ONE speaker must NOT count as 3 distinct speakers
  const singleCritic = safeguards.evaluateGroupSafeguards("agreed, terrible", {
    isGroup: true,
    recentMessages: [
      { who: "them", senderId: "u1", isCriticism: true },
      { who: "them", senderId: "u1", isCriticism: true },
      { who: "them", senderId: "u1", isCriticism: true },
    ],
  });
  assert.ok(!singleCritic.some((a) => a.code === "DOGPILING"));

  // Leader impact + Screenshot risk
  const leader = safeguards.evaluateGroupSafeguards("that makes no sense", {
    isGroup: true,
    confirmedLeaderRole: true,
  });
  assert.equal(leader[0].alternative, "What assumption are we making here?");

  // 12C Outgoing confidentiality (masked secret — never echoes raw key)
  const fakeSecret = "Here is the key: sk-TESTFAKE1234567890abcdef and attached is the spec";
  const conf = safeguards.scanOutgoingConfidentiality(fakeSecret, { attachmentCount: 0 });
  assert.equal(conf.blocked, true);
  assert.ok(conf.findings.some((f) => f.code === "API_KEY_OPENAI"));
  assert.ok(conf.findings.some((f) => f.code === "MISSING_ATTACHMENT"));
  assert.ok(!conf.findings[0].maskedExplanation.includes("TESTFAKE1234567890"));

  // 12A Conflict fixtures (client criticism, false approval claim, Spanish partner, repair draft)
  const c1 = safeguards.buildConflictGuidance({
    incomingText: "Client says the migration was mishandled",
    draft: "Nobody on your team read the spec.",
  });
  assert.match(c1.draft, /compare the scope changes/i);

  const c2 = safeguards.buildConflictGuidance({
    incomingText: "You approved the release yesterday",
    draft: "I didn't approve this release",
  });
  assert.equal(c2.preservesDenial, true);
  assert.match(c2.draft, /didn’t approve this release/i);

  const repair = safeguards.buildRepairDraft("This PR is garbage", { establishedConcern: "the missing test" });
  assert.equal(repair.autoSend, false);
  assert.match(repair.draft, /missing test/i);

  // Start a conversation from intent: two people named Lucas + open public engineering channel
  const planAmbiguous = safeguards.planIntentConversation(
    "I need to talk to Lucas about his missed deadlines without making him defensive.",
    [
      { id: "u-lucas-1", name: "Lucas", role: "Backend Engineer", preferredLanguage: "pt" },
      { id: "u-lucas-2", name: "Lucas", role: "Client PM", preferredLanguage: "en" },
    ],
    "#engineering"
  );
  assert.equal(planAmbiguous.needsDisambiguation, true);
  assert.equal(planAmbiguous.canInsert, false, "Must disambiguate two Lucases before allowing insertion");

  const planSelected = safeguards.planIntentConversation(
    "I need to talk to Lucas about his missed deadlines without making him defensive.",
    [{ id: "u-lucas-1", name: "Lucas", role: "Backend Engineer", preferredLanguage: "pt", selected: true }],
    "#engineering"
  );
  assert.equal(planSelected.recommendedApproach.channel, "private_dm");
  assert.match(planSelected.opener, /Lucas, queria entender contigo o que aconteceu com os últimos prazos/i);
  assert.ok(!planSelected.opener.includes("without making him defensive"), "Private planning text must NEVER leak into outgoing draft");
});

test("context respects thread, chronology and repeated questions by different people", () => {
  const messages = [
    {id:"0",threadId:"A",text:"Still failing"},
    {id:"1",threadId:"A",sender:"Ana",text:"Alex, can we deploy?"},
    {id:"2",threadId:"B",text:"Payments still failing"},
    {id:"3",threadId:"B",sender:"Ben",text:"Alex, can we deploy?"}
  ];
  const qs = questions.extractQuestions(messages);
  assert.equal(qs.length,2);
  assert.doesNotMatch(questions.draftFromContext(qs[0], messages).draft,/failing|friday/i);
});

test("custom aliases are literal and match complete handles", () => {
  const found = questions.extractQuestions([{text:"@alexandre, can you review?"},{text:"A[lex, please review this"}], {names:["A[lex"],handles:["@alex"]});
  assert.deepEqual(found.map(q=>q.bucket),["all","for_me"]);
});
