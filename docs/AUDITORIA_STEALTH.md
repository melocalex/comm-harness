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
