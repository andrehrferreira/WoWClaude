-- ClaudeChat - Core
-- Canal com o PC sem Ctrl+C/Ctrl+V:
--   Você digita a pergunta (/cl texto, ou a barra do /claude) e dá Enter.
--   O addon pisca por ~1,5s uma faixa de pixels coloridos no topo da tela com a pergunta + contexto.
--   O bridge.py (no PC) lê esses pixels da tela, chama o Claude e mostra a resposta numa
--   janelinha do Windows por cima do jogo.
-- Nada de rede, arquivo, teclado automático ou memória: só pixels na tela.
-- IMPORTANTE: este arquivo é o canal de comunicação. Funcionalidades novas vão em Extras.lua.

local ADDON = ...
ClaudeChat = ClaudeChat or {}
local CC = ClaudeChat

local CLAUDE_COLOR = "ffd97757"
local BLOCK = 3            -- tamanho de cada bloco em pixels físicos (o PC lê o pixel central)
local SHOW_SECONDS = 1.5   -- quanto tempo a faixa fica na tela
local MAX_ROWS = 24
local MAX_BYTES = 30000

CC.contextProviders = {}   -- Extras.lua: CC.contextProviders.nome = function() return "texto" end

------------------------------------------------------------------------
-- Contexto do jogo em texto simples (tudo em pcall: a API do Forever pode diferir)
------------------------------------------------------------------------
local function safe(fn, ...)
  if not fn then return end
  local ok, a, b, c, d, e, f, g, h = pcall(fn, ...)
  if ok then return a, b, c, d, e, f, g, h end
end

-- O cliente Forever usa "valores secretos" (API nova da Blizzard): alguns valores, como a vida,
-- vêm lacrados — dá pra mostrar na UI, mas não dá pra comparar, concatenar nem virar texto.
-- Tudo que sai da API passa por estes helpers antes de virar texto ou ser testado.
local isSecret = issecretvalue or function() return false end

local function S(v)                      -- valor -> texto ("?" se nil ou secreto)
  if v == nil or isSecret(v) then return "?" end
  local ok, s = pcall(tostring, v)
  if not ok or isSecret(s) then return "?" end
  return s
end

local function T(v)                      -- teste booleano seguro (secreto conta como falso)
  if v == nil or isSecret(v) then return false end
  return v and true or false
end

local function N(v)                      -- número seguro (nil se secreto/não-número)
  if type(v) ~= "number" or isSecret(v) then return nil end
  return v
end

local function money(c)
  c = N(c)
  if not c then return "?" end
  return string.format("%dg %ds %dc", math.floor(c / 10000), math.floor(c / 100) % 100, c % 100)
end

-- cada seção roda isolada: se uma API falhar, o erro vai no texto e o resto continua
local sections = {}

sections[#sections + 1] = function(add)
  add(string.format("Personagem: %s (%s), nível %s %s %s, %s. XP %s/%s. Dinheiro: %s.",
    S(safe(UnitName, "player")), S(safe(GetRealmName)), S(safe(UnitLevel, "player")),
    S(safe(UnitClass, "player")), S(safe(UnitRace, "player")), S(safe(UnitFactionGroup, "player")),
    S(safe(UnitXP, "player")), S(safe(UnitXPMax, "player")), money(safe(GetMoney))))
  local hp, hpMax = N(safe(UnitHealth, "player")), N(safe(UnitHealthMax, "player"))
  local pw, pwMax = N(safe(UnitPower, "player")), N(safe(UnitPowerMax, "player"))
  if hp or pw then
    add(string.format("Vida %s/%s, recurso %s/%s.", S(hp), S(hpMax), S(pw), S(pwMax)))
  end
end

sections[#sections + 1] = function(add)
  local loc = "Local: " .. S(safe(GetRealZoneText))
  local sub = S(safe(GetSubZoneText))
  if sub ~= "?" and sub ~= "" then loc = loc .. " / " .. sub end
  if C_Map and C_Map.GetBestMapForUnit then
    local mapID = N(safe(C_Map.GetBestMapForUnit, "player"))
    local pos = mapID and safe(C_Map.GetPlayerMapPosition, mapID, "player")
    if pos and not isSecret(pos) then
      local x, y = safe(pos.GetXY, pos)
      x, y = N(x), N(y)
      if x and y then
        loc = loc .. string.format(" (%.1f, %.1f) [mapa %d]", x * 100, y * 100, mapID)
      end
    end
  end
  add(loc)
end

sections[#sections + 1] = function(add)
  if not T(safe(UnitExists, "target")) then return end
  local cls = S(safe(UnitClassification, "target"))
  add(string.format("Alvo: %s, nível %s, %s%s%s%s.", S(safe(UnitName, "target")), S(safe(UnitLevel, "target")),
    S(safe(UnitCreatureType, "target")),
    (cls ~= "?" and cls ~= "normal") and (", " .. cls) or "",
    T(safe(UnitCanAttack, "player", "target")) and ", hostil" or "",
    T(safe(UnitIsDead, "target")) and ", morto" or ""))
end

sections[#sections + 1] = function(add)
  local num = N(safe(GetNumQuestLogEntries)) or 0
  if num > 0 then add("Missões no quest log:") end
  local header
  for i = 1, num do
    local title, level, _, isHeader, _, isComplete, _, questID = safe(GetQuestLogTitle, i)
    title = S(title)
    if title ~= "?" then
      if T(isHeader) then
        header = title
      else
        local done = N(isComplete)
        local status = (done == 1 or (isComplete == true and not isSecret(isComplete))) and " COMPLETA"
          or (done == -1 and " FALHOU" or "")
        add(string.format("- [%s] %s (nv %s, %s)%s", S(questID), title, S(level), S(header), status))
        for j = 1, (N(safe(GetNumQuestLeaderBoards, i)) or 0) do
          local text, _, finished = safe(GetQuestLogLeaderBoard, j, i)
          text = S(text)
          if text ~= "?" then add("    " .. text .. (T(finished) and " (ok)" or "")) end
        end
      end
    end
  end
end

local function contextText()
  local L = {}
  local function add(s)
    if s == nil or isSecret(s) then s = "(informação protegida pelo jogo)" end
    L[#L + 1] = s
  end
  for i, section in ipairs(sections) do
    local ok, err = pcall(section, add)
    if not ok then add("(erro na seção " .. i .. " do contexto: " .. S(err) .. ")") end
  end
  for name, provider in pairs(CC.contextProviders) do
    local ok, value = pcall(provider)
    add(name .. ": " .. (ok and S(value) or ("erro: " .. S(value))))
  end
  return table.concat(L, "\n")
end
CC.ContextText = contextText

------------------------------------------------------------------------
-- Faixa de pixels
--   bloco 0..3: branco, preto, magenta, verde (assinatura + calibração de cor)
--   bloco 4: seq | 5: blocos por linha | 6-7: tamanho (24 bits) | 8-9: checksum (fletcher mod 4095) | 10+: dados
--   cada bloco = 3 nibbles (R, G, B), cada nibble n vira a cor n*17/255
------------------------------------------------------------------------
local strip = CreateFrame("Frame", "ClaudeChatStrip", UIParent)
strip:SetIgnoreParentScale(true)
strip:SetFrameStrata("TOOLTIP")
strip:SetFrameLevel(9999)
strip:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
strip:Hide()
local textures = {}
local hideTimer

local function physicalSize()
  local w, h = safe(GetPhysicalScreenSize)
  if not w or w == 0 then
    local res = ({ safe(GetScreenResolutions) })[safe(GetCurrentResolution) or 1]
    w, h = (res or "1920x1080"):match("(%d+)x(%d+)")
    w, h = tonumber(w), tonumber(h)
  end
  return w, h
end

local function getTexture(i)
  local t = textures[i]
  if not t then
    t = strip:CreateTexture(nil, "OVERLAY")
    t:SetSize(BLOCK, BLOCK)
    if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(false); t:SetTexelSnappingBias(0) end
    textures[i] = t
  end
  return t
end

local function checksum(s)
  local s1, s2 = 0, 0
  for i = 1, #s do
    s1 = (s1 + s:byte(i)) % 4095
    s2 = (s2 + s1) % 4095
  end
  return s1, s2
end

function CC.Transmit(payload)
  if #payload > MAX_BYTES then payload = payload:sub(1, MAX_BYTES) end
  local physW, physH = physicalSize()
  strip:SetScale(768 / physH)           -- 1 unidade = 1 pixel físico
  local perRow = math.min(4095, math.floor(physW / BLOCK))

  ClaudeChatDB.seq = ((ClaudeChatDB.seq or 0) + 1) % 4096
  local s1, s2 = checksum(payload)
  local len = #payload
  local nib = {}
  local function push12(v)
    nib[#nib + 1] = math.floor(v / 256) % 16
    nib[#nib + 1] = math.floor(v / 16) % 16
    nib[#nib + 1] = v % 16
  end
  push12(4095); push12(0); push12(0xF0F); push12(0x0F0)       -- assinatura
  push12(ClaudeChatDB.seq)
  push12(perRow)
  push12(math.floor(len / 4096)); push12(len % 4096)
  push12(s1); push12(s2)
  for i = 1, len do
    local b = payload:byte(i)
    nib[#nib + 1] = math.floor(b / 16)
    nib[#nib + 1] = b % 16
  end
  while #nib % 3 ~= 0 do nib[#nib + 1] = 0 end

  local blocks = #nib / 3
  local rows = math.ceil(blocks / perRow)
  if rows > MAX_ROWS then
    print("|c" .. CLAUDE_COLOR .. "ClaudeChat|r: mensagem grande demais pra tela.")
    return false
  end
  for i = 0, blocks - 1 do
    local t = getTexture(i + 1)
    local row, col = math.floor(i / perRow), i % perRow
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", strip, "TOPLEFT", col * BLOCK, -row * BLOCK)
    t:SetColorTexture(nib[i * 3 + 1] * 17 / 255, nib[i * 3 + 2] * 17 / 255, nib[i * 3 + 3] * 17 / 255, 1)
    t:Show()
  end
  for i = blocks + 1, #textures do textures[i]:Hide() end
  strip:SetSize(perRow * BLOCK, rows * BLOCK)
  strip:Show()
  if hideTimer then hideTimer:Cancel() end
  hideTimer = C_Timer.NewTimer(SHOW_SECONDS, function() strip:Hide() end)
  return true
end

local function say(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|c" .. CLAUDE_COLOR .. "ClaudeChat:|r " .. msg)
end
CC.Say = say

local function rawSend(question, kind)
  question = strtrim(question or "")
  kind = kind or "ask"
  if kind == "ask" and question == "" then return end
  say("enviando: " .. question:gsub("|", "||"))
  local payload = kind .. "\n" .. question .. "\n\n[Contexto]\n" .. contextText()
  if CC.Transmit(payload) then
    local w, h = physicalSize()
    say(string.format("faixa na tela (%d bytes, tela %sx%s). Aguarde a janelinha.", #payload, tostring(w), tostring(h)))
  end
end

-- qualquer erro aparece no chat, mesmo com scriptErrors desligado
function CC.Send(question, kind)
  local ok, err = xpcall(function() rawSend(question, kind) end, function(e)
    return tostring(e) .. "\n" .. (debugstack and debugstack(2, 6, 0) or "")
  end)
  if not ok then
    err = tostring(err)
    ClaudeChatDB.lastError = date("%H:%M:%S") .. " " .. err
    say("|cffff4040ERRO:|r " .. err:gsub("|", "||"))
    -- manda o erro pro PC pela faixa (pacote pequeno), pra aparecer no bridge.log
    local sent = pcall(CC.Transmit, "erro\n" .. err)
    say(sent and "erro enviado pro PC." or "nem o erro deu pra enviar; /reload e me mande o lastError.")
  end
end

------------------------------------------------------------------------
-- Barra de digitação (/claude sem texto)
------------------------------------------------------------------------
local bar = CreateFrame("Frame", "ClaudeChatBar", UIParent, "BackdropTemplate")
bar:SetSize(460, 40)
bar:SetBackdrop({
  bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 14,
  insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
bar:SetBackdropColor(0.05, 0.05, 0.07, 0.9)
bar:SetBackdropBorderColor(0.85, 0.47, 0.34, 0.9)
bar:SetMovable(true)
bar:EnableMouse(true)
bar:RegisterForDrag("LeftButton")
bar:SetClampedToScreen(true)
bar:Hide()

local label = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
label:SetPoint("LEFT", 10, 0)
label:SetText("|c" .. CLAUDE_COLOR .. "Claude|r")

local input = CreateFrame("EditBox", "ClaudeChatInput", bar, "InputBoxTemplate")
input:SetPoint("LEFT", label, "RIGHT", 12, 0)
input:SetPoint("RIGHT", -12, 0)
input:SetHeight(22)
input:SetAutoFocus(false)
input:SetMaxLetters(0)
input:SetScript("OnEnterPressed", function(self)
  local text = self:GetText()
  self:SetText("")
  self:ClearFocus()
  bar:Hide()
  CC.Send(text)
end)
input:SetScript("OnEscapePressed", function(self) self:ClearFocus(); bar:Hide() end)

bar:SetScript("OnDragStart", bar.StartMoving)
bar:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local p, _, rp, x, y = self:GetPoint()
  ClaudeChatDB.barPos = { p, rp, x, y }
end)

function CC.Focus()
  bar:Show()
  input:SetFocus()
end

BINDING_HEADER_CLAUDECHAT = "ClaudeChat"
BINDING_NAME_CLAUDECHAT_FOCUS = "Perguntar ao Claude"

------------------------------------------------------------------------
-- Slash
------------------------------------------------------------------------
SLASH_CLAUDECHAT1 = "/claude"
SLASH_CLAUDECHAT2 = "/cl"
SLASH_CLAUDECHAT3 = "/ia"
SlashCmdList.CLAUDECHAT = function(msg)
  if ClaudeChatDB and ClaudeChatDB.verbose ~= false then say("comando recebido: " .. tostring(msg):gsub("|", "||")) end
  msg = strtrim(msg or "")
  local lower = msg:lower()
  if msg == "" then
    CC.Focus()
  elseif lower == "novo" or lower == "reset" then
    CC.Send("", "reset")
  elseif lower == "contexto" then
    print((contextText():gsub("|", "||")))
  elseif lower == "faixa" then
    -- deixa uma faixa de teste fixa por 30s (pra diagnosticar a leitura no PC)
    local ok, err = pcall(CC.Transmit, "ask\nteste fixo\n\n[Contexto]\n" .. string.rep("abc", 50))
    if hideTimer then hideTimer:Cancel() end
    hideTimer = C_Timer.NewTimer(30, function() strip:Hide() end)
    say(ok and "faixa de teste na tela por 30s" or ("ERRO: " .. tostring(err)))
  elseif lower == "teste" then
    CC.Send("teste da faixa de pixels, responda só 'recebi'")
  else
    CC.Send(msg)
  end
end

------------------------------------------------------------------------
-- Init
------------------------------------------------------------------------
local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, event, name)
  if name ~= ADDON then return end
  self:UnregisterEvent("ADDON_LOADED")
  ClaudeChatDB = ClaudeChatDB or {}
  ClaudeChatDB.history = nil -- histórico agora fica na janelinha do PC
  local p = ClaudeChatDB.barPos
  if p then bar:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else bar:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 220) end
  if CC.OnLoad then pcall(CC.OnLoad) end
  local w, h = physicalSize()
  say(string.format("v0.2 carregado (tela %sx%s). /cl <pergunta> e Enter; resposta na janelinha do PC.", tostring(w), tostring(h)))
end)
