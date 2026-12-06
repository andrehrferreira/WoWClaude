# WoWClaude

Addon **ClaudeChat** para WoW Forever (cliente oficial Blizzard, Classic, `## Interface: 16001`) que permite conversar com o Claude dentro do jogo.

- Jogo: `E:\Jogos\World of Warcraft\_forever_\`. `Interface\AddOns\ClaudeChat` é uma *junction* para `E:\WoWClaude\ClaudeChat`: editar aqui vale no jogo após `/reload`.
- Monitor principal 5120x1440, WoW em janela maximizada (`GxMaximize 1`), D3D12.
- Erros de Lua: `/console scriptErrors 1` no jogo.

## Arquitetura
Servidor oficial: **nada de automação de teclado/mouse, injeção ou leitura de memória**. Addon não tem rede nem arquivos.
1. Jogo → PC: `/cl pergunta` → `ClaudeChat/Core.lua` pisca por 1,5s uma faixa de blocos 3x3 px no topo-esquerdo da tela (frame sem parent, escala `768/physH` = 1 unidade por pixel). Bloco = 3 nibbles RGB (`n*17`). Header: branco, preto, magenta, verde (assinatura + calibração), seq, blocos/linha, tamanho (2 blocos), fletcher mod 4095 (2 blocos), dados. Payload: `kind\npergunta\n\n[Contexto]\n<texto>`.
2. `bridge/bridge.py`: lê a área cliente da janela "World of Warcraft" via GDI BitBlt a cada 80ms, decodifica, roda `claude -p --resume <sessão>` neste diretório com `bridge/system_prompt.md`.
3. PC → jogo não existe: a resposta aparece numa janela tkinter topmost/no-activate por cima do jogo.

Bridge: `iniciar_bridge.bat` roda em loop; `bridge.py` sai com código 3 quando o próprio arquivo muda (o .bat reabre na hora), 4 se já houver outro rodando (mutex `Local\ClaudeChatBridge`). Eu (Claude) cuido de iniciar/parar: `cmd.exe /c 'start "ClaudeChat bridge" /min "E:\WoWClaude\iniciar_bridge.bat"'`. O .bat tem que ser só ASCII (chcp 65001 quebra a leitura). Nunca mandar teclas pro WoW (servidor oficial) — /reload é sempre do jogador.

Sessão do Claude do jogo em `bridge/.session_id` (`/cl novo` reseta). Log em `bridge/bridge.log`. `--debug` salva a captura quando a leitura falha.

## Regras
- Funcionalidades novas em `ClaudeChat/Extras.lua`. Core.lua é o canal: não quebrar, e `BLOCK`/protocolo precisam bater com bridge.py.
- Arquivo novo no `.toc` exige reiniciar o jogo; preferir arquivos existentes.
- API Classic; chamadas incertas em `pcall`.
- **Valores secretos**: o cliente Forever usa a API nova de "secret values" (ex.: `UnitHealth` vem lacrado). Secreto não pode ser concatenado, comparado, testado em `if` nem passar por `table.concat` (erro "invalid value (secret)"). Sempre passar por `S()`/`T()`/`N()` do Core.lua (usam `issecretvalue`).
- **Limite do SavedVariables**: o arquivo é carregado como uma função Lua, que aceita no máximo 262.144 constantes distintas (cada número ou texto diferente conta 1). Passou disso, o jogo não carrega o arquivo e zera o `ClaudeChatDB` inteiro, sem avisar (aconteceu em 05/12/2026 com ~88 mil células de navegação, 3 constantes cada). Dado que cresce com o tempo vai em texto compactado (ex.: `navPacked`, montado no `PLAYER_LOGOUT`), nunca em tabelas de números.
- `recuperar_caminhos.bat` (`bridge/recuperar_nav.py`): lê um SavedVariables antigo e gera `ClaudeChat/NavImport.lua`, que o Extras.lua importa uma vez. Depois de importado, o `NavImport.lua` pode voltar a ser só o cabeçalho.
