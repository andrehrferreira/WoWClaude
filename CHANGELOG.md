# Changelog

Mudanças do ClaudeChat, da mais nova para a mais antiga.

O projeto não tinha controle de versão até 05/12/2026. As entradas anteriores foram reconstruídas a partir do `bridge/bridge.log`, das datas dos arquivos e do histórico das conversas. Só existem dois números de versão no código (0.1 e 0.2, ambos de 23/11/2026); o resto está organizado por data.

## 2026-12-05

### Corrigido
- O jogo zerava o `ClaudeChatDB` inteiro sem avisar. O SavedVariables é carregado como uma função Lua, que aceita no máximo 262.144 constantes, e as cerca de 88 mil células de navegação gastavam 3 constantes cada. Os caminhos agora são gravados em texto compactado (`navPacked`, blocos de 200 células), montado no `PLAYER_LOGOUT`.

### Adicionado
- Tradução automática do chat recebido (Grupo, Raide, Instância; Guilda e Sussurro opcionais) para o português, numa janela própria no PC ("Tradução do chat"). O addon manda as mensagens em faixas do tipo `traduzir`, só quando nenhuma outra faixa está na tela, e o bridge traduz com o Claude Haiku (`claude-haiku-5-5`, effort low, sem ferramentas, MCP nem sessão salva). Mensagens com sinais claros de português e linhas de aviso de addon (`<Etiqueta>`, Questie) não vão para o Haiku. Comandos: `/cl traduzir [on|off]`, `/cl traduzir guilda`, `/cl traduzir sussurros`.
- `/en <texto>` (ou `/cl en <texto>`): traduz o que você escreve para o inglês, mostra na janela de tradução e copia para a área de transferência, com um apito. Para mandar no chat: Enter, Ctrl+V, Enter. O addon não recebe a tradução nem digita por você.
- `bridge/traducao_prompt.md` e `bridge/traducao_en_prompt.md`: instruções dos dois tradutores.
- `recuperar_caminhos.bat` e `bridge/recuperar_nav.py`: leem um SavedVariables no formato antigo e geram `ClaudeChat/NavImport.lua` com caminhos, veios e posição das janelas.
- `NavImport.lua` no `.toc`, importado uma única vez pelo `Extras.lua`.
- `.gitignore`, `README.md` e este `CHANGELOG.md`.

## 2026-12-03 e 2026-12-04

### Adicionado
- Contexto: itens equipáveis que estão nas bolsas.
- Contexto: atributos de cada item, equipado ou na bolsa.

### Corrigido
- Leitura de itens: o Forever não tem mais `GetItemInfo`; passou a usar `C_Item.GetItemInfo`. Com isso o nível de cada item passou a ir no contexto.

## 2026-11-27

### Adicionado
- Veios de minério no mapa-múndi (`/cq minerios` e botão "Minérios"), com dados do GatherMate2 Classic para 26 zonas, mais os veios do Questie e os que o jogador minerar.
- Filtros de minério: `/cq minerios todos` e `/cq minerios <nome>`.
- Verificação de quest já feita: `/cq feita <id>` e a linha "Quests de equipamento (feita?)" no contexto.
- Contexto: profissões.

### Alterado
- A janelinha de resposta não some mais sozinha: só fecha no ✕ ou com o botão direito.
- Minérios com cores fortes e marcadores maiores, visíveis em todos os mapas e não só na zona atual.

### Corrigido
- Os veios não apareciam no mapa-múndi: os pinos passaram a ser criados por um "data provider" do próprio mapa, como o Questie faz.
- O primeiro clique no botão "Minérios" desligava o mapa de minérios em vez de ligar.

## 2026-11-26

### Adicionado
- Contexto: equipamento e talentos (lidos de `C_Traits`, o sistema novo do Forever).
- Janela de equipamento recomendado (`/cq equip`), com dados do ForeverDungeonPrep para Paladino Proteção da Horda, do nível 30 ao 60.
- Barra de botões arrastável: Perguntar, Quests, Equip., Rastro e Minérios (`/cq barra` mostra ou esconde).

## 2026-11-25

### Corrigido
- O quest log chegava vazio ao Claude: o Forever não tem mais `GetQuestLogTitle`. A leitura passou a usar `C_QuestLog`.

## 2026-11-23

### Adicionado
- Lista de quests recomendadas (`/cq` ou `/cl quests`), com o banco do Questie, e seta até quem dá a quest.
- Caminho pontilhado no minimapa e no mapa-múndi.
- Rastro de pontos desenhado na tela em perspectiva (`/cq rastro`).
- Navegação que aprende por onde o jogador anda, em células de 5 jardas (`/cq nav`, `/cq esquecer`).

### Corrigido
- "Não consegui ler sua posição": a biblioteca de mapas é buscada dentro do Questie, que guarda a própria cópia.
- Erro no tooltip dos ícones do Questie: o pontilhado deixou de usar o sistema de pinos dele e passou a desenhar texturas próprias.

## [0.2] - 2026-11-23

### Alterado
- O canal deixou de usar a área de transferência. A pergunta sai do jogo por uma faixa de pixels no topo da tela, lida pelo `bridge.py`, e a resposta aparece numa janelinha por cima do jogo. Não há mais Ctrl+C nem Ctrl+V.

### Adicionado
- Bridge em loop (`iniciar_bridge.bat`): reinicia sozinho quando `bridge.py` muda e recusa uma segunda instância.
- Erros do addon enviados pela faixa e registrados no `bridge.log`.
- `/cl faixa`, `/cl teste`, `/cl contexto` e `/cl novo`.

### Corrigido
- Erro "invalid value (secret)" ao montar o contexto: os valores da API passam por `S()`, `T()` e `N()` antes de virar texto.

## [0.1.0] - 2026-11-23

### Adicionado
- Primeira versão: addon com `/claude` e bridge pela área de transferência (Ctrl+C no jogo, Ctrl+V para colar a resposta).
