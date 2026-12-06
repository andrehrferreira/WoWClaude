# ClaudeChat

Addon para **WoW Forever** (cliente oficial da Blizzard, Classic, `## Interface: 16001`) que deixa você conversar com o Claude de dentro do jogo. Você digita `/cl pergunta`, e a resposta aparece numa janelinha por cima do jogo, já sabendo quem é o seu personagem, onde ele está e o que tem no quest log.

Feito para servidor oficial: **não lê memória, não injeta nada e não aperta tecla**. O addon só desenha pixels na tela, e um programa no PC só olha a tela.

## Como funciona

```
 WoW (addon ClaudeChat)                         PC (bridge/bridge.py)
 ----------------------                         ---------------------
 /cl pergunta
   └─► faixa de blocos coloridos  ── tela ──►  lê os pixels da janela do jogo
       no topo-esquerdo por 1,5 s               └─► claude -p --resume <sessão>
                                                     └─► janelinha "sempre por cima"
```

1. **Jogo → PC.** O addon não tem rede nem arquivos, então a pergunta sai como imagem: `ClaudeChat/Core.lua` pisca por 1,5 s uma faixa de blocos de 3x3 pixels no canto superior esquerdo, com a pergunta e o contexto do jogo codificados nas cores.
2. **Bridge.** `bridge/bridge.py` captura a área da janela "World of Warcraft" a cada 80 ms (GDI BitBlt), decodifica a faixa, confere o checksum e chama o Claude Code (`claude -p`) nesta pasta, com `bridge/system_prompt.md`.
3. **PC → jogo não existe.** A resposta aparece numa janela tkinter por cima do jogo, que não rouba o foco.

### Protocolo da faixa

Cada bloco tem 3x3 pixels físicos e carrega 3 nibbles (R, G, B); o nibble `n` vira a cor `n*17`. O PC lê o pixel central de cada bloco.

| Bloco | Conteúdo |
|-------|----------|
| 0–3   | branco, preto, magenta, verde (assinatura e calibração de cor) |
| 4     | número de sequência (0–4095) |
| 5     | blocos por linha |
| 6–7   | tamanho do payload em bytes |
| 8–9   | checksum Fletcher mod 4095 |
| 10+   | dados (2 nibbles por byte) |

Payload: `tipo\npergunta\n\n[Contexto]\n<texto>`, com tipo `ask`, `reset` ou `erro`. Limite de 30.000 bytes e 24 linhas de blocos.

`BLOCK` e o layout do cabeçalho existem nos dois lados (`Core.lua` e `bridge.py`) e precisam bater.

## Requisitos

- Windows (o bridge usa Win32 via `ctypes`).
- WoW Forever em modo janela ou janela maximizada, sem nada cobrindo o canto superior esquerdo do jogo.
- Python 3 com tkinter. Não precisa instalar nenhum pacote.
- [Claude Code](https://claude.com/claude-code) instalado e logado, com o comando `claude` no PATH.
- Opcional: addon **Questie**. Sem ele, a lista de quests recomendadas e a rota não funcionam.

## Instalação

1. Crie uma *junction* da pasta do addon para dentro do jogo (no `cmd`):

   ```bat
   mklink /J "<pasta do WoW>\_forever_\Interface\AddOns\ClaudeChat" "<esta pasta>\ClaudeChat"
   ```

   Assim, o que for editado aqui vale no jogo depois de um `/reload`.
2. Abra `iniciar_bridge.bat`. Ele fica rodando em loop numa janela minimizável.
3. No jogo, digite `/cl teste`. Você ouve um bipe quando o PC lê a mensagem e outro quando a resposta chega.

Se der erro de Lua, ligue `/console scriptErrors 1`. Os erros do addon também são enviados pela faixa e ficam em `bridge/bridge.log`.

## Comandos

| Comando | O que faz |
|---------|-----------|
| `/cl <pergunta>` (ou `/claude`, `/ia`) | Envia a pergunta com o contexto do jogo |
| `/cl` | Abre a barra de digitação. Também dá pra pôr num atalho de teclado ("Perguntar ao Claude") |
| `/cl novo` | Começa uma conversa nova |
| `/cl contexto` | Mostra no chat o contexto que seria enviado |
| `/cl teste` | Envia uma pergunta de teste |
| `/cl faixa` | Deixa uma faixa de teste fixa por 30 s, pra diagnosticar a leitura |
| `/cq` (ou `/cl quests`) | Lista de quests recomendadas |
| `/cq equip` (ou `/cl equip`) | Janela de equipamento recomendado |
| `/cq rastro` | Liga ou desliga o rastro na tela |
| `/cq nav` | Mostra quanto de caminho o addon já aprendeu |
| `/cq esquecer` | Apaga os caminhos aprendidos |
| `/cq minerios` | Liga ou desliga os veios de minério no mapa-múndi |
| `/cq minerios todos` | Alterna entre todos os veios e só os que ainda dão ponto |
| `/cq minerios <nome>` | Mostra só um tipo (`ferro`, `ouro`, `mithril`...). `/cq minerios normal` remove o filtro |
| `/cq feita <id>` | Diz se você já fez a quest |
| `/cq barra` | Mostra ou esconde a barra de botões |

## O que vai junto com cada pergunta

- Personagem: nome, reino, nível, classe, raça, facção, XP e dinheiro.
- Zona, subzona, coordenadas e ID do mapa.
- Alvo atual.
- Quest log com os objetivos.
- Equipamento (com nível e atributos de cada item) e itens equipáveis nas bolsas.
- Profissões e talentos.
- Quests disponíveis por perto (Questie) e o estado da navegação e do mapa de minérios.

Vida e recurso podem chegar como `?`: é o jogo escondendo o valor (veja "valores secretos" abaixo), não um bug.

## Funcionalidades do addon

Tudo isto fica em `ClaudeChat/Extras.lua`.

- **Quests recomendadas.** Até 10 quests disponíveis no banco do Questie, de 4 níveis abaixo a 3 acima do seu, ordenadas por distância. Clicar numa delas liga a seta e a rota até quem dá a quest; botão direito na seta cancela.
- **Navegação que aprende andando.** O addon não enxerga o terreno, então grava por onde você anda em células de 5 jardas. A rota prefere trilhas já conhecidas e só corta em linha reta onde ninguém andou. Aparece como pontinhos no minimapa e no mapa-múndi, e como um rastro desenhado em perspectiva na tela.
- **Equipamento recomendado.** Janela com o melhor item de cada espaço e de onde ele vem. Os dados foram copiados do ForeverDungeonPrep e hoje só cobrem Paladino Proteção da Horda, do nível 30 ao 60.
- **Minérios no mapa-múndi.** Veios de 26 zonas (dados do GatherMate2 Classic), mais os que o Questie conhece e os que você minerar. Por padrão só aparecem os que você consegue minerar e que ainda dão ponto.
- **Barra de botões** arrastável: Perguntar, Quests, Equip., Rastro e Minérios.

## O bridge

- A janelinha de resposta só fecha no ✕ ou com o botão direito. Dá pra arrastar, e a posição fica salva.
- A conversa continua entre perguntas (sessão em `bridge/.session_id`); `/cl novo` zera.
- O Claude roda nesta pasta com permissão de ler e editar arquivos e de pesquisar na web. Por isso dá pra pedir, de dentro do jogo, que ele melhore o próprio addon.
- Quando `bridge.py` muda no disco, o bridge termina a resposta em andamento e reinicia sozinho com o código novo.
- `iniciar_bridge.bat --debug` salva `bridge/debug_capture.bmp` quando uma leitura falha.
- Ajustes ficam no topo de `bridge.py`: `MODEL`, `TIMEOUT_S`, `SCAN_S`, `ALLOWED_TOOLS`.

| Código de saída | Significado | O que o `.bat` faz |
|-----------------|-------------|--------------------|
| 3 | `bridge.py` mudou | Reabre na hora |
| 4 | Já existe outro bridge rodando | Sai |
| outro | Travou | Tenta de novo em 5 s |

## Estrutura

```
ClaudeChat/              addon (junction para Interface\AddOns\ClaudeChat)
  ClaudeChat.toc
  Core.lua               canal: contexto básico, faixa de pixels, /cl
  Extras.lua             todo o resto: quests, navegação, equipamento, minérios
  NavImport.lua          dados recuperados, importados uma vez (normalmente só o cabeçalho)
  Bindings.xml           atalho de teclado
bridge/
  bridge.py              leitura da tela, chamada ao Claude e janelinha
  system_prompt.md       instruções do Claude que responde no jogo
  recuperar_nav.py       recupera dados de um SavedVariables antigo
iniciar_bridge.bat       roda o bridge em loop
recuperar_caminhos.bat   roda o recuperar_nav.py
CLAUDE.md                regras do projeto para o Claude Code
```

## Regras para mexer no código

O detalhe está em `CLAUDE.md`. O essencial:

- **Funcionalidade nova vai em `Extras.lua`.** `Core.lua` é o canal: se ele quebrar, o jogo perde o contato com o PC.
- **Arquivo novo no `.toc` exige fechar e abrir o jogo.** Prefira os arquivos que já existem; mudanças neles valem com `/reload`.
- **Valores secretos.** O cliente Forever entrega alguns valores lacrados (por exemplo `UnitHealth`). Eles não podem ser concatenados, comparados nem testados em `if`. Passe tudo que vem da API por `S()`, `T()` ou `N()`.
- **Limite do SavedVariables.** O arquivo é carregado como uma função Lua, que aceita no máximo 262.144 constantes distintas. Passou disso, o jogo não carrega o arquivo e zera o `ClaudeChatDB` inteiro, sem avisar. Dado que cresce com o tempo vai em texto compactado (como `navPacked`), nunca em tabelas de números.
- **Os `.bat` precisam ser só ASCII.**
- **Nunca mandar teclas para o WoW.** O `/reload` é sempre do jogador.

## Recuperar dados antigos

Se o SavedVariables ficou no formato antigo e o jogo não o carrega mais, rode `recuperar_caminhos.bat`. Ele procura `ClaudeChat.lua` e `ClaudeChat.lua.bak` na pasta SavedVariables, guarda uma cópia em `bridge/` e grava `ClaudeChat/NavImport.lua` no formato compacto. Na próxima vez que o jogo abrir, o addon importa os caminhos, os veios e a posição das janelas, uma vez só.

O caminho da pasta SavedVariables está fixo em `SV_DIR`, no começo de `bridge/recuperar_nav.py`. Ajuste para a sua conta.

## Créditos

- [Questie](https://github.com/Questie/Questie): banco de quests e biblioteca de mapas.
- [GatherMate2_Data_Classic](https://github.com/Thurdi/GatherMate2_Data_Classic): posições dos veios de minério.
- ForeverDungeonPrep (timesaver.gg): listas de equipamento.
