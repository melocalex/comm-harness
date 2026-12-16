# CGuard • Auditoria funcional e de privacidade visual

16 de dezembro de 2026 • Versão local de avaliação

## Parecer

O build pode seguir para testes controlados. Ainda não há evidência para depender do bloqueio em todos os caminhos de envio em produção. O Stealth reduz a exposição de informações pelo CGuard. O aplicativo de origem continua visível e uma pessoa que controla o dispositivo pode desligar o modo. Não há garantia de ocultação em capturas de tela. Uma prévia aberta voluntariamente pode aparecer na transmissão.

## Revisão por fluxo

| Prioridade | Achado | Correção e evidência |
| --- | --- | --- |
| Alta | O dashboard e as seções privadas exibiam contatos, texto e atividade com Stealth ativo. | A página inicial mostra apenas indicadores técnicos. Seções privadas exigem desligar o modo. Captura nativa isolada em 960 × 640 pontos. Falta teste interativo no Mac de uso. |
| Alta | O painel de intervenção mostrava sugestões e motivos em modo discreto. | Prévia por 10 segundos no Mac e navegador. O navegador limpa o texto ao editar, perder foco ou expirar. Teste empacotado confirmou bloqueio, edição, expiração e alternância dos modos. A versão macOS precisa de teste no Slack Desktop. |
| Alta | A barra do navegador exibia perguntas e respostas em grupos e o popup revelava destinatários de lembretes. | Barra e sugestões opcionais suspensas no Stealth. Lembretes novos provenientes do painel usam nome genérico. O popup mascara lembretes existentes e esconde aliases. Não apaga dados anteriores. |
| Alta | O botão de espera no Mac copiava o rascunho para o histórico persistente, além do estacionamento em memória. | No Stealth o fluxo de espera mantém o rascunho no processo, sem criar decisão no cofre. A expiração lógica ocorre 15 minutos depois da espera. A limpeza depende da rotina de expurgo. Teste de regressão compara os dois modos. |
| Média | A espera do painel macOS contava duas vezes. | Um evento por ação. Os totais históricos não foram recalculados. |
| Alta | O Android podia continuar mostrando a sugestão anterior em outro contexto. | O serviço limpa a prévia na troca detectada, ao sair da janela suportada ou ao focar campo incompatível. O teclado separado oculta o texto até uma ação explícita. Ambos os APKs compilados. Falta validação física. |
| Média | Um lembrete agendado antes da ativação do modo podia mostrar o nome da sala. | O receptor Android considera a preferência atual e a do agendamento. A espera em Stealth também deixa de gravar o resumo no cofre pelo serviço. |
| Média | A extensão usava valores padrão diferentes e o atalho repetido podia alternar o modo várias vezes. | Padrão discreto para perfil novo, atalhos ignoram repetição. A seleção explícita anterior continua valendo. |

## Riscos ainda abertos

1. **Bloqueio parcial.** Permissão, monitor de entrada e reconhecimento do compositor são verificações diferentes. O Slack pode mudar o elemento de foco. Sem acesso ou com o processo encerrado, o envio pode passar. O teclado Android não controla todos os botões do app.
2. **Sincronização de privacidade.** Confira cada dispositivo. O atalho do Mac não garante alteração em todas as abas. A extensão tenta propagar mudanças à ponte local. O teclado tem sua própria apresentação discreta.
3. **Contexto incompleto.** A leitura de tela no Mac é limitada. Atribuição de autoria, identidade de bot, threads, perguntas resolvidas e presença de convidados precisam de evidências adicionais. Aliases no navegador são comuns aos sites. Não use sugestões como prova de aprovação.
4. **Dados e provedores.** O Stealth não desliga a análise, a telemetria, o histórico existente nem os provedores configurados. O cofre de importação local e a chave ficam no mesmo dispositivo. O RAG de exemplos é consultado manualmente. A bateria de testes não usou exportações privadas.
5. **Retenção e comportamento.** A escolha de Aguardar não impede envio manual posterior. O teclado agenda seu lembrete dentro do processo, que pode ser encerrado pelo Android. Verificar suspensão, reinício e notificações em tela bloqueada.
6. **Regressão geral.** A suíte específica do teclado passou. A tentativa anterior da suíte completa do HeliBoard teve seis falhas e foi interrompida. A revisão atual não demonstrou que essas falhas foram resolvidas.

## Como reproduzir

Na raiz de comm-harness, execute `swift test --package-path macos`. A prévia isolada usa `swift run --package-path macos CommHarnessApp --preview-dashboard`. A captura não inicia o monitor global e não representa a autorização do usuário.

Em extension, rode `npm run verify`. As páginas são controladas e o receptor de envio é simulado. Em android, rode `./gradlew :app:testDebugUnitTest :app:assembleDebug` com Java 17. Em cguard-keyboard, rode `./gradlew :app:testDebugUnitTest --tests 'helium314.keyboard.cguard.*' :app:assembleDebug` com Java 21.

## Critérios antes de liberar

- Usar sala de teste e texto sintético inofensivo. Validar DM, canal, thread, edição, colagem por menu, Enter, clique no ícone e mudança de foco durante a análise. Registrar cada rota individualmente.
- Ligar Stealth com uma prévia aberta, mudar de sala e voltar. Verificar ausência de nomes, trechos, classificações e lembretes identificáveis. Testar vários monitores e zoom.
- No Android, verificar toque no botão do app e ação do teclado separadamente. Testar foco em busca, senha e OTP. Alternar o modo após agendar e observar a notificação bloqueada.
- Confirmar que nenhuma combinação de prévia, espera, troca de modo, substituição ou expiração envia mensagem. Exigir nova ação manual a cada envio.

---

## Segunda rodada de auditoria e correções (`codex/stealth-review`)

| Prioridade | Achado verificado no código | Correção aplicada e evidência |
| --- | --- | --- |
| Alta (P0) | `Cmd+Return` (atalho de envio alternativo do Slack Desktop) não era interceptado em `KeyGate.swift`. | `KeyGate.swift` agora intercepta tanto `Return` puro quanto `Cmd+Return` (sem Shift/Ctrl/Alt) e removeu `postVerifiedReturn()`/`injectShiftReturn()` para impossibilitar replay atrasado por construção. |
| Alta (P0) | Clique no botão Enviar do Slack não aplicava controle de rajada (3+ mensagens em 30s) nem registrava envios limpos para a janela de rajada. | `KeyGate.swift` passou a verificar `holdBurstNewline` e contagem síncrona `>= 2` também em `leftMouseDown` sobre o botão Enviar, registrando envios limpos. |
| Alta (P0) | `DraftClearanceStore` não vinculava `editor` explicitamente em `setCleared` e `armOverride`, e `.offerWaitDecision` caía no fluxo de `.pass` durante a digitação. | `main.swift` agora vincula `editorKey` explicitamente em `setCleared` e `armOverride`, e abre o painel de pausa/compra de tempo também para `.offerWaitDecision`. |
| Alta (P0) | `/v1/live/active` e `onBurstHeld` ainda podiam incluir título de sala/rascunho em Stealth; colagem multiparágrafo do Quill podia truncar em `kAXValueAttribute`; fallback de clipboard não marcava tipos transitórios. | `/v1/live/active` e `onBurstHeld` mascaram campos sensíveis quando `stealthMode` está ativo; `SlackAXAdapter.swift` prioriza filhos recursivos em colagens multiparágrafo e grava `TransientType` + `ConcealedType` com limpeza/restauração garantida. |
| Alta (P0) | Alternar Stealth no Mac (`⇧⌘H`) não propagava para as abas abertas da extensão. | `HarnessRuntimeState` passou a expor `stealthModeChangedAt`; `extension/background.js`, `popup.js` e `review-panel.js` sincronizam o modo ao consultar `/v1/health` (ao abrir popup ou focar aba), disparando `chrome.storage.onChanged` em todas as abas. |
| Alta (P0) | `Tier0Engine.softenedDraft("fuck uuu bitch")` (Swift e Kotlin) removia `u bitch` antes de `fuck u`, deixando `"fuck"` como sugestão de substituição. | Ordem de padrões corrigida + rejeição de restos puramente profanos em `Tier0Engine.swift`, `LLMRouter.swift` e `CGuardImeEngine.kt`, coberto por testes de regressão. |
| Alta (P1) | Histórico local importado (`LocalHistoryStore`) exigia consulta manual e não personalizava automaticamente sugestões ao vivo. | `LocalHistoryStore.resolveScopedPersonalization` + `recordAcceptedSuggestion` integrados a `HarnessEngine.rewrite()` e `LLMRouter.rewrite()` com isolamento estrito por conta/escopo/visibilidade, desambiguação contra homônimos, exclusão em Stealth e invariante de que familiaridade nunca enfraquece bloqueios. |
| Média (P2) | Lembrete de espera do `cguard-keyboard` usava `Handler.postDelayed` em memória (perdido se o Android encerrar o processo do IME). | Migrado para `AlarmManager` + `CGuardWaitReminderReceiver` (`exported=false`, `VISIBILITY_PRIVATE`, texto genérico sem nome de sala/app). |

### Nota sobre a suíte upstream do HeliBoard
O workflow upstream do HeliBoard (`.github/workflows/build-test-auto.yml`) executa `./gradlew testRunTestsUnitTest` (não `testDebugUnitTest`). Ao rodar a suíte completa em `testDebugUnitTest` com JDK 21, falhas pré-existentes do upstream aparecem em `CharacterIteratorTest` (`lastGraphemeFails`, `firstGraphemeFails`), `XLinkTest` (`layoutsLinks`) e `InputLogicTest` (`insertLetterIntoWordHangulFails` + NPE em `DefaultDispatcher` do Robolectric). Nenhuma falha envolve os arquivos do CGuard; os 6 testes dedicados em `helium314.keyboard.cguard.CGuardImeEngineTest` passam integralmente.

---

## Terceira rodada de auditoria adversarial (segurança, privacidade e envio por clique)

| Prioridade | Achado verificado no código | Correção aplicada e evidência |
| --- | --- | --- |
| Crítica (P0) | `LocalHTTPBridge.swift` aceitava `Origin: null` (iframes sandboxed de qualquer site), fazia `hasPrefix("http://localhost")` / `hasPrefix("http://127.0.0.1")` (bypassável por `http://localhost.evil.com`), permitia origens web diretas e expunha `vaultPath`/contagens/modelo em `GET /v1/health` sem autenticação. | `isAllowedOrigin` agora faz parsing estrito de `URL` (apenas `chrome-extension://<id>` e `http://127.0.0.1`/`http://localhost`), rejeita `Origin: null` e origens web, usa comparação de token em tempo constante, recusa insulto direto em `POST /v1/live/apply`, e `GET /v1/health` retorna apenas status mínimo (`ok`, `stealthMode`, `stealthModeChangedAt`, `panicMode`, `bridgePort`). Coberto por teste HTTP real em `CommHarnessCoreTests`. |
| Alta (P0) | `sync-server/server.mjs` retornava `Access-Control-Allow-Origin: null` quando `SYNC_ALLOWED_ORIGIN` não estava configurado (permitindo leitura CORS de iframes sandboxed), usava `.tmp` fixo por vault e deixava `requestWindows` crescer sem limite. | Cabeçalho CORS omitido quando origem não está na allowlist; arquivo temporário atômico único por PID/nonce; limpeza automática de janelas expiradas em `requestWindows`. Coberto por `sync-server/test/sync.test.mjs`. |
| Alta (P0) | Na extensão (`review-panel.js`), clicar no botão Enviar disparava `pointerdown` e depois `click`: em override único, `pointerdown` consumia `st.override` e o `click` subsequente rebloqueava o envio; em mensagens limpas, cada clique contava 2× na janela de rajada. | Deduplicação de par `pointerdown`→`click` (500ms ligado a `targetKey` + `targetSig`), validada no E2E empacotado (`PASS 8` agora envia via `mainSend.click()` após confirmação dupla). |
| Alta (P0) | Na extensão (`review-panel.js`), atualização in-place em Stealth retornava antes de atualizar `overrideBtn`/`until`, `showPanel` escrevia `result.next` no DOM antes de `mask()`, e a ponte Mac ignorava `offer_wait_decision`. | Ordem corrigida em `showPanel` (zero escrita de sugestão no DOM antes de `Preview 10s` em Stealth, escalada de bloqueio atualiza `overrideBtn`/`until` em Stealth) e `offer_wait_decision` incluído na ponte. |
| Média (P1) | `ProtectedDraftActivity.kt` (Android) não barrava segredos/chaves de API, não invalidava `lastCheckSafe` ao alterar o destinatário e exibia o nome do destinatário no título do chooser mesmo em Stealth. | Detecção local de chaves/credenciais adicionada, `lastCheckedRecipient` vinculado à validação e título do chooser mascarado quando `stealth_mode` está ativo. |
| Média (P1) | `ChatAccessibilityService.kt` (Android) inseria `buyTimeReply` sem prévia prévia, não limpava `replyView.text` ao ocultar e omitia WhatsApp Business (`com.whatsapp.w4b`). | Primeiro toque em `Buy Time` exibe prévia temporária (segundo toque insere), `mask.run()` limpa `replyView` em `Insert`/`Wait`, e suporte a `com.whatsapp.w4b` adicionado. |
| Média (P1) | `LocalHistoryStore.recordAcceptedSuggestion` não descartava textos contendo segredos antes de gravar no histórico local. | Adicionado bloqueio com `!PrivacyRedactor.redact(trimmed).containsSecret` + teste de regressão em `HistoryPersonalizationTests`. |
