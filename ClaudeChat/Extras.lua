-- ClaudeChat - Extras
-- Funcionalidades novas entram AQUI (o Core.lua é o canal de comunicação, mexa nele com cuidado).
--
-- Ganchos disponíveis:
--   ClaudeChat.contextProviders.<nome> = function() return "texto" end
--       -> vai junto com cada pergunta, como uma linha "<nome>: texto" no contexto
--   ClaudeChat.OnLoad = function() ... end
--       -> chamado quando o addon carrega
--   ClaudeChat.Send("pergunta")  /  ClaudeChat.Focus()  /  ClaudeChat.ContextText()
--
-- Não existe caminho PC -> jogo: a resposta só aparece na janelinha do PC (bridge.py).

local CC = ClaudeChat
local isSecret = issecretvalue or function() return false end
local function N(v) if type(v) ~= "number" or isSecret(v) then return nil end return v end
local function T(v) if v == nil or isSecret(v) then return false end return v and true or false end
local EMPTY = {}
local function S(v)
  if v == nil or isSecret(v) then return "?" end
  local ok, s = pcall(tostring, v)
  if not ok or isSecret(s) then return "?" end
  return s
end

------------------------------------------------------------------------
-- Equipamento e talentos (pra eu poder sugerir arma/peças)
------------------------------------------------------------------------
local SLOTS = { [1] = "cabeça", [2] = "pescoço", [3] = "ombros", [15] = "costas", [5] = "peito",
  [9] = "pulsos", [10] = "mãos", [6] = "cintura", [7] = "pernas", [8] = "pés", [11] = "anel 1",
  [12] = "anel 2", [13] = "berloque 1", [14] = "berloque 2", [16] = "mão principal",
  [17] = "mão secundária", [18] = "à distância" }
local SLOT_ORDER = { 16, 17, 18, 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14 }

CC.contextProviders["Equipamento"] = function()
  local L = {}
  for _, slot in ipairs(SLOT_ORDER) do
    local ok, link = pcall(GetInventoryItemLink, "player", slot)
    link = ok and S(link) or "?"
    local name = link ~= "?" and link:match("%[(.-)%]")
    if name then
      local id = tonumber(link:match("item:(%d+)"))
      local ilvl
      local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
      if id and info then
        local okI, _, _, _, lvl = pcall(info, link)
        ilvl = okI and N(lvl)
      end
      L[#L + 1] = string.format("\n- %s: %s (id %s%s) %s", SLOTS[slot], name, S(id), ilvl and (", ilvl " .. ilvl) or "",
        CC.ItemStats and CC.ItemStats(link) or "")
    end
  end
  return #L > 0 and table.concat(L) or "nada equipado?"
end

-- Forever: talentos ficam no sistema novo de "traits" (C_Traits), como no retail
local function spellName(id)
  if not id then return nil end
  if C_Spell and C_Spell.GetSpellName then
    local ok, n = pcall(C_Spell.GetSpellName, id)
    if ok and n and not isSecret(n) then return n end
  end
  if GetSpellInfo then
    local ok, n = pcall(GetSpellInfo, id)
    if ok and type(n) == "string" then return n end
  end
end

local function traitTalents(configID)
  local okC, cfg = pcall(C_Traits.GetConfigInfo, configID)
  if not (okC and cfg and cfg.treeIDs) then return nil end
  local picked, spent, free = {}, 0, nil
  for _, treeID in ipairs(cfg.treeIDs) do
    if C_Traits.GetTreeCurrencyInfo then
      local okU, cur = pcall(C_Traits.GetTreeCurrencyInfo, configID, treeID, false)
      if okU and type(cur) == "table" then
        for _, c in ipairs(cur) do free = (free or 0) + (N(c.quantity) or 0) end
      end
    end
    local okN, nodes = pcall(C_Traits.GetTreeNodes, treeID)
    for _, nodeID in ipairs((okN and nodes) or EMPTY) do
      local okI, node = pcall(C_Traits.GetNodeInfo, configID, nodeID)
      local rank = okI and node and (N(node.currentRank) or N(node.ranksPurchased))
      if rank and rank > 0 then
        spent = spent + rank
        local entryID = (node.activeEntry and node.activeEntry.entryID) or (node.entryIDs and node.entryIDs[1])
        local name
        if entryID then
          local okE, entry = pcall(C_Traits.GetEntryInfo, configID, entryID)
          if okE and entry and entry.definitionID then
            local okD, def = pcall(C_Traits.GetDefinitionInfo, entry.definitionID)
            if okD and def then
              name = (def.overrideName and def.overrideName ~= "" and def.overrideName) or spellName(def.spellID)
            end
          end
        end
        picked[#picked + 1] = S(name or ("nó " .. nodeID)) .. " " .. rank .. "/" .. S(N(node.maxRanks))
      end
    end
  end
  return picked, spent, free
end

local function traitsText()
  if not (C_Traits and C_Traits.GetConfigInfo) then return nil end
  local out = {}
  local configs = {}
  if C_ClassTalents and C_ClassTalents.GetActiveConfigID then
    local ok, id = pcall(C_ClassTalents.GetActiveConfigID)
    if ok and N(id) then configs[#configs + 1] = { "classe", id } end
  end
  if C_Traits.GetConfigIDBySystemID then
    local ok, id = pcall(C_Traits.GetConfigIDBySystemID, 45)
    if ok and N(id) then configs[#configs + 1] = { "legado (conta)", id } end
  end
  for _, c in ipairs(configs) do
    local picked, spent, free = traitTalents(c[2])
    if picked then
      out[#out + 1] = string.format("\n- árvore %s: %d pontos gastos%s", c[1], spent,
        (free and free > 0) and (", " .. free .. " sem gastar") or "")
      if #picked > 0 then out[#out + 1] = "\n    " .. table.concat(picked, ", ") end
    end
  end
  return #out > 0 and table.concat(out) or nil
end

-- atributos de um item em texto curto (ex.: "[STAMINA 8, STRENGTH 5, armadura 320]")
CC.ItemStats = function(link)
  local fn = (C_Item and C_Item.GetItemStats) or GetItemStats
  if not (fn and link) then return "" end
  local ok, stats = pcall(fn, link)
  if not ok or type(stats) ~= "table" then return "" end
  local t = {}
  for k, v in pairs(stats) do
    v = N(v)
    if v and v ~= 0 then
      local name = tostring(k):gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""):gsub("^RESISTANCE0_NAME$", "armadura")
      t[#t + 1] = name .. " " .. v
    end
  end
  table.sort(t)
  return #t > 0 and ("[" .. table.concat(t, ", ") .. "]") or ""
end

-- itens equipáveis nas bolsas (pra eu sugerir trocas)
CC.contextProviders["Equipáveis nas bolsas"] = function()
  local numSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  local itemLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
  local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo   -- Forever: só existe em C_Item
  if not (numSlots and itemLink and GetItemInfo) then
    return string.format("API de bolsas indisponível (numSlots=%s link=%s info=%s)",
      tostring(numSlots ~= nil), tostring(itemLink ~= nil), tostring(GetItemInfo ~= nil))
  end
  local out, seen = {}, {}
  for bag = 0, 4 do
    local okN, n = pcall(numSlots, bag)
    for slot = 1, (okN and N(n) or 0) do
      local okL, link = pcall(itemLink, bag, slot)
      link = okL and S(link) or "?"
      local id = tonumber(link:match("item:(%d+)"))
      if id and not seen[id] then
        local okI, name, _, quality, ilvl, reqLevel, _, _, _, equipLoc = pcall(GetItemInfo, link)
        if okI and type(equipLoc) == "string" and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG"
           and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" and equipLoc ~= "INVTYPE_NON_EQUIP"
           and equipLoc ~= "INVTYPE_AMMO" and equipLoc ~= "INVTYPE_QUIVER" and (N(quality) or 0) >= 1 then
          seen[id] = true
          out[#out + 1] = string.format("\n- %s (id %d, %s, ilvl %s, nível %s) %s", S(name), id,
            equipLoc:gsub("INVTYPE_", ""):lower(), S(N(ilvl)), S(N(reqLevel)), CC.ItemStats(link))
        end
      end
    end
  end
  return #out > 0 and table.concat(out) or "nenhum"
end

CC.contextProviders["Profissões"] = function()
  local out = {}
  if GetProfessions and GetProfessionInfo then
    local okP, a, b, c, d, e, f = pcall(GetProfessions)
    if okP then
      for _, idx in ipairs({ a, b, c, d, e, f }) do
        if N(idx) then
          local ok, name, _, rank, maxRank = pcall(GetProfessionInfo, idx)
          if ok and name then out[#out + 1] = string.format("%s %s/%s", S(name), S(N(rank)), S(N(maxRank))) end
        end
      end
    end
  end
  if #out == 0 and GetNumSkillLines and GetSkillLineInfo then
    for i = 1, (N(GetNumSkillLines()) or 0) do
      local ok, name, isHeader, _, rank, _, _, maxRank = pcall(GetSkillLineInfo, i)
      if ok and not T(isHeader) and N(maxRank) and N(maxRank) > 1 and N(rank) then
        out[#out + 1] = string.format("%s %s/%s", S(name), S(N(rank)), S(N(maxRank)))
      end
    end
  end
  return #out > 0 and table.concat(out, ", ") or "não consegui ler"
end

CC.contextProviders["Talentos"] = function()
  local traits = traitsText()
  if traits then return traits end
  if not (GetNumTalentTabs and GetTalentTabInfo) then
    -- pra eu descobrir a API certa da próxima vez
    return "API não encontrada (C_ClassTalents=" .. tostring(C_ClassTalents ~= nil) .. ", C_Traits=" ..
      tostring(C_Traits ~= nil) .. ", C_SpecializationInfo=" .. tostring(C_SpecializationInfo ~= nil) ..
      ", GetTalentInfo=" .. tostring(GetTalentInfo ~= nil) .. ")"
  end
  local t = {}
  for i = 1, (N(GetNumTalentTabs()) or 0) do
    local ok, a, b, c, d, e = pcall(GetTalentTabInfo, i)
    if ok then
      -- Classic: name, icon, pointsSpent; algumas versões: id, name, desc, icon, pointsSpent
      local name = type(a) == "string" and a or b
      local pts = N(c) or N(e) or N(d)
      local line = "\n- " .. S(name) .. ": " .. S(pts) .. " pontos"
      -- talentos com ponto nessa árvore: nome rank/max
      if GetNumTalents and GetTalentInfo then
        local picked = {}
        for j = 1, (N(GetNumTalents(i)) or 0) do
          local okT, tname, _, _, _, rank, maxRank = pcall(GetTalentInfo, i, j)
          rank, maxRank = okT and N(rank), okT and N(maxRank)
          if rank and rank > 0 then picked[#picked + 1] = S(tname) .. " " .. rank .. "/" .. S(maxRank) end
        end
        if #picked > 0 then line = line .. " (" .. table.concat(picked, ", ") .. ")" end
      end
      t[#t + 1] = line
    end
  end
  local free = UnitCharacterPoints and N((UnitCharacterPoints("player")))
  if free and free > 0 then t[#t + 1] = "\n- pontos sem gastar: " .. free end
  return #t > 0 and table.concat(t) or "nenhuma árvore encontrada"
end

------------------------------------------------------------------------
-- Quest log pela API nova (C_QuestLog). O Forever não tem mais GetQuestLogTitle,
-- então a seção de quests do Core.lua sai vazia; esta aqui substitui.
------------------------------------------------------------------------
if C_QuestLog and C_QuestLog.GetInfo and not (GetNumQuestLogEntries and GetQuestLogTitle) then
  CC.contextProviders["Missões no quest log"] = function()
    local num = N((C_QuestLog.GetNumQuestLogEntries())) or 0
    local L, header = {}, nil
    for i = 1, num do
      local ok, info = pcall(C_QuestLog.GetInfo, i)
      if ok and info and not isSecret(info) then
        if T(info.isHeader) then
          header = S(info.title)
        elseif not T(info.isHidden) then
          local id = N(info.questID)
          local status = ""
          if id then
            local okc, done = pcall(C_QuestLog.IsComplete, id)
            if okc and T(done) then status = " COMPLETA" end
            if C_QuestLog.IsFailed then
              local okf, failed = pcall(C_QuestLog.IsFailed, id)
              if okf and T(failed) then status = " FALHOU" end
            end
          end
          L[#L + 1] = string.format("\n- [%s] %s (nv %s, %s)%s", S(id), S(info.title), S(info.level), S(header), status)
          if id and C_QuestLog.GetQuestObjectives then
            local oko, objs = pcall(C_QuestLog.GetQuestObjectives, id)
            if oko and type(objs) == "table" then
              for _, o in ipairs(objs) do
                local text = S(o.text)
                if text ~= "?" and text ~= "" then
                  L[#L + 1] = "\n    " .. text .. (T(o.finished) and " (ok)" or "")
                end
              end
            end
          end
        end
      end
    end
    if #L == 0 then return "nenhuma" end
    return table.concat(L)
  end
end

------------------------------------------------------------------------
-- Quests recomendadas (usa o banco do Questie) + rota até o NPC
--   /cq (ou /cl quests)   -> abre/fecha a lista
--   clique numa quest     -> seta + rastro até o NPC que dá a quest
--   botão direito na seta -> cancela
--   /cq rastro            -> liga/desliga o rastro na tela
--   /cq nav               -> quanto de caminho o addon já aprendeu
--   /cq esquecer          -> apaga os caminhos aprendidos
------------------------------------------------------------------------
local MAX_LIST = 10
local LEVEL_BELOW = 4   -- até quantos níveis abaixo do seu ainda vale a pena
local LEVEL_ABOVE = 3   -- até quantos níveis acima (dá pra fazer em grupo)

local function questie(name)
  if not QuestieLoader then return nil end
  local ok, mod = pcall(QuestieLoader.ImportModule, QuestieLoader, name)
  return ok and mod or nil
end

-- o Questie tem a própria cópia do HereBeDragons como módulo "HBD" (não fica no LibStub)
local HBD
local function getHBD()
  if not HBD then
    local m = questie("HBD")
    if m and m.GetWorldCoordinatesFromZone then HBD = m end
  end
  if not HBD and LibStub then HBD = LibStub("HereBeDragons-2.0", true) end
  return HBD
end

-- posição do jogador em coordenadas de mundo, em jardas (via C_Map, sem UnitPosition)
local function playerWorld()
  local hbd = getHBD()
  if not (hbd and C_Map and C_Map.GetBestMapForUnit) then return end
  local mapID = N(C_Map.GetBestMapForUnit("player"))
  if not mapID then return end
  local pos = C_Map.GetPlayerMapPosition(mapID, "player")
  if not pos or isSecret(pos) then return end
  local x, y = pos:GetXY()
  x, y = N(x), N(y)
  if not x or x == 0 then return end
  local wx, wy, inst = hbd:GetWorldCoordinatesFromZone(x, y, mapID)
  return wx, wy, inst
end

local function dist(ax, ay, bx, by) return ((ax - bx) ^ 2 + (ay - by) ^ 2) ^ 0.5 end

local DIRS = { "N", "NO", "O", "SO", "S", "SE", "L", "NE" } -- ângulo HBD: 0 = norte, anti-horário
local function dirName(angle)
  return DIRS[(math.floor((angle + math.pi / 8) / (math.pi / 4)) % 8) + 1]
end

-- spawn mais perto de um NPC/objeto
local function nearestSpawn(spawns, px, py, pinst)
  local hbd, ZoneDB = getHBD(), questie("ZoneDB")
  if not (spawns and hbd and ZoneDB) then return end
  local best, bd
  for areaId, list in pairs(spawns) do
    local mapID = ZoneDB.GetUiMapIdByAreaId and ZoneDB:GetUiMapIdByAreaId(areaId)
    if mapID then
      for _, c in ipairs(list) do
        if c[1] and c[1] >= 0 then
          local wx, wy, inst = hbd:GetWorldCoordinatesFromZone(c[1] / 100, c[2] / 100, mapID)
          if wx and inst == pinst then
            local d = dist(wx, wy, px, py)
            if not bd or d < bd then bd, best = d, { wx = wx, wy = wy, inst = inst, mapID = mapID, x = c[1], y = c[2], dist = d } end
          end
        end
      end
    end
  end
  return best
end

local rawBuildList
local function buildList()
  local ok, list, err = pcall(rawBuildList)
  if not ok then return nil, "erro: " .. tostring(list) end
  return list, err
end

rawBuildList = function()
  local AQ, DB = questie("AvailableQuests"), questie("QuestieDB")
  if not (AQ and DB and AQ.__availableQuests and DB.GetQuest) then
    return nil, "Questie ainda não carregou (ou mudou de versão)."
  end
  local px, py, pinst = playerWorld()
  if not px then
    return nil, getHBD() and "não consegui ler sua posição (mapa sem dados de mundo)."
      or "não achei a biblioteca de mapas do Questie (HBD)."
  end
  local myLevel = N(UnitLevel("player")) or 1
  local out = {}
  for questId in pairs(AQ.__availableQuests) do
    local q = DB.GetQuest(questId)
    local lvl = q and N(q.level)
    if lvl and lvl >= myLevel - LEVEL_BELOW and lvl <= myLevel + LEVEL_ABOVE
       and not q.IsRepeatable and not q.isHidden then
      local best, giver
      for _, npcId in ipairs((q.Starts and q.Starts.NPC) or EMPTY) do
        local s = nearestSpawn(DB.QueryNPCSingle(npcId, "spawns"), px, py, pinst)
        if s and (not best or s.dist < best.dist) then best, giver = s, DB.QueryNPCSingle(npcId, "name") end
      end
      for _, objId in ipairs((q.Starts and q.Starts.GameObject) or EMPTY) do
        local s = nearestSpawn(DB.QueryObjectSingle(objId, "spawns"), px, py, pinst)
        if s and (not best or s.dist < best.dist) then best, giver = s, DB.QueryObjectSingle(objId, "name") end
      end
      if best then
        -- distância pesa mais, mas quest muito abaixo/acima do seu nível perde pontos
        local diff = lvl - myLevel
        local penalty = diff < 0 and (-diff * 0.25) or (diff * 0.35)
        best.score = best.dist * (1 + penalty)
        best.id, best.name, best.level, best.giver = questId, q.name or ("quest " .. questId), lvl, giver or "?"
        out[#out + 1] = best
      end
    end
  end
  table.sort(out, function(a, b) return a.score < b.score end)
  while #out > MAX_LIST do table.remove(out) end
  return out
end

local function levelColor(lvl)
  local c = GetQuestDifficultyColor and GetQuestDifficultyColor(lvl)
  if c then return string.format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) end
  return "ffffffff"
end

------------------------------------------------------------------------
-- Navegação que aprende andando
-- O addon não tem acesso ao terreno do jogo, então ele grava por onde você anda
-- (células de 5 jardas ligadas na ordem em que você passou). A rota usa essas trilhas
-- conhecidas; onde nunca ninguém andou, ela corta em linha reta, mas evita fazer isso
-- (terreno desconhecido "custa" 2,5x mais). Quanto mais você joga, melhor fica.
------------------------------------------------------------------------
local NAV_CELL = 5
local UNKNOWN_COST = 2.5   -- terreno nunca andado
local GAP_COST = 1.4       -- pular entre duas trilhas próximas
local REVERSE_COST = 1.25  -- andar uma trilha no sentido contrário ao gravado
local MAX_EXPANSIONS = 9000

local navRev = {}
local function cellCoords(x, y) return math.floor(x / NAV_CELL), math.floor(y / NAV_CELL) end
local function cellKey(cx, cy) return cx * 10000 + cy end

-- ARMAZENAMENTO. Os caminhos ficam na memória (navData) e vão pro SavedVariables compactados
-- em texto (ClaudeChatDB.navPacked) no PLAYER_LOGOUT. NÃO guardar as tabelas direto no
-- ClaudeChatDB: o arquivo de SavedVariables é carregado como uma função Lua, que aceita no máximo
-- 262.144 constantes. No formato antigo cada célula gastava 3 (chave + x + y em ponto flutuante);
-- em 05/12/2026, com ~88 mil células, o arquivo deixou de carregar e o jogo zerou TUDO do addon.
-- Em texto, cada bloco de 200 células conta como 1 constante só.
--   bloco = "chave:x10:y10:n:destino,destino;..."  (x10/y10 = posição em décimos de jarda)
local navData = {}       -- [inst] = { cells = {[chave]={x,y,n}}, edges = {[de]={[para]=true}} }
local NAV_CHUNK = 200

local function navUnpack(chunks)
  local db = { cells = {}, edges = {} }
  for _, chunk in ipairs(chunks) do
    for key, x, y, n, tos in chunk:gmatch("(-?%d+):(-?%d+):(-?%d+):(%d+):([^;]*);") do
      key = tonumber(key)
      db.cells[key] = { tonumber(x) / 10, tonumber(y) / 10, tonumber(n) }
      if tos ~= "" then
        local e = {}
        for to in tos:gmatch("-?%d+") do e[tonumber(to)] = true end
        db.edges[key] = e
      end
    end
  end
  return db
end

local function navPack(db)
  local chunks, buf, n, cells, edges = {}, {}, 0, 0, 0
  for key, c in pairs(db.cells) do
    local tos = {}
    for to in pairs(db.edges[key] or EMPTY) do tos[#tos + 1] = string.format("%d", to) end
    n, cells, edges = n + 1, cells + 1, edges + #tos
    buf[n] = string.format("%d:%d:%d:%d:%s;", key, math.floor(c[1] * 10 + 0.5), math.floor(c[2] * 10 + 0.5),
      c[3], table.concat(tos, ","))
    if n >= NAV_CHUNK then chunks[#chunks + 1] = table.concat(buf, "", 1, n); n = 0 end
  end
  if n > 0 then chunks[#chunks + 1] = table.concat(buf, "", 1, n) end
  return chunks, cells, edges
end

local function navMerge(db, other)
  for key, c in pairs(other.cells) do
    if not db.cells[key] then db.cells[key] = c end
  end
  for from, tos in pairs(other.edges) do
    local e = db.edges[from]
    if not e then e = {}; db.edges[from] = e end
    for to in pairs(tos) do e[to] = true end
  end
end

local navMigrate

local function navDB(inst)
  if ClaudeChatDB.nav then navMigrate() end
  local db = navData[inst]
  if not db then
    local packed = ClaudeChatDB.navPacked and ClaudeChatDB.navPacked[inst]
    if type(packed) == "table" then
      local ok, res = pcall(navUnpack, packed)
      if ok then db = res end
    end
    db = db or { cells = {}, edges = {} }
    navData[inst] = db
  end
  return db
end

-- formato antigo (tabelas dentro de ClaudeChatDB.nav) -> memória; some do SavedVariables
navMigrate = function()
  local old = ClaudeChatDB.nav
  ClaudeChatDB.nav = nil
  if type(old) ~= "table" then return end
  for inst, db in pairs(old) do
    if type(db) == "table" and type(db.cells) == "table" and type(db.edges) == "table" then
      navMerge(navDB(inst), db)
    end
  end
end

local navSaver = CreateFrame("Frame")
navSaver:RegisterEvent("PLAYER_LOGOUT")   -- dispara no logout e no /reload, antes de gravar
navSaver:SetScript("OnEvent", function()
  if not ClaudeChatDB then return end
  pcall(navMigrate)
  ClaudeChatDB.nav = nil
  ClaudeChatDB.navPacked = ClaudeChatDB.navPacked or {}
  ClaudeChatDB.navCount = ClaudeChatDB.navCount or {}
  for inst, db in pairs(navData) do
    local ok, chunks, cells, edges = pcall(navPack, db)
    if ok then
      ClaudeChatDB.navPacked[inst] = chunks
      ClaudeChatDB.navCount[inst] = { cells, edges }
    end
  end
end)

local function getRev(inst)
  local rev = navRev[inst]
  if not rev then
    rev = {}
    for from, tos in pairs(navDB(inst).edges) do
      for to in pairs(tos) do
        rev[to] = rev[to] or {}
        rev[to][from] = true
      end
    end
    navRev[inst] = rev
  end
  return rev
end

local function addEdge(inst, db, a, b)
  local e = db.edges[a]
  if not e then e = {}; db.edges[a] = e end
  if e[b] then return end
  e[b] = true
  local rev = navRev[inst]
  if rev then rev[b] = rev[b] or {}; rev[b][a] = true end
end

-- gravador: roda sempre, 5x por segundo
local recorder = CreateFrame("Frame")
local rec = {}
local recAcc = 0
recorder:SetScript("OnUpdate", function(_, dt)
  recAcc = recAcc + dt
  if recAcc < 0.2 or not ClaudeChatDB then return end
  recAcc = 0
  if T(UnitOnTaxi and UnitOnTaxi("player")) or T(UnitIsDeadOrGhost("player"))
     or T(IsInInstance and IsInInstance()) then
    rec.key = nil
    return
  end
  local px, py, inst = playerWorld()
  if not px then rec.key = nil; return end
  local db = navDB(inst)
  local key = cellKey(cellCoords(px, py))
  local c = db.cells[key]
  if not c then c = { px, py, 0 }; db.cells[key] = c end
  if c[3] < 15 then
    c[3] = c[3] + 1
    c[1] = c[1] + (px - c[1]) / c[3]
    c[2] = c[2] + (py - c[2]) / c[3]
  end
  if rec.key and rec.key ~= key and rec.inst == inst and dist(px, py, rec.x, rec.y) < 12 then
    addEdge(inst, db, rec.key, key)
  end
  if rec.key ~= key or rec.inst ~= inst then rec.key, rec.inst = key, inst end
  rec.x, rec.y = px, py
end)

-- fila de prioridade (heap binário)
local function hpush(h, k, f)
  local n = h.n + 1
  h.n = n
  local ks, fs = h.k, h.f
  while n > 1 do
    local p = math.floor(n / 2)
    if fs[p] <= f then break end
    ks[n], fs[n] = ks[p], fs[p]
    n = p
  end
  ks[n], fs[n] = k, f
end

local function hpop(h)
  local ks, fs = h.k, h.f
  local top, n = ks[1], h.n
  local lk, lf = ks[n], fs[n]
  ks[n], fs[n] = nil, nil
  n = n - 1
  h.n = n
  if n > 0 then
    local i = 1
    while true do
      local c = i * 2
      if c > n then break end
      if c < n and fs[c + 1] < fs[c] then c = c + 1 end
      if fs[c] >= lf then break end
      ks[i], fs[i] = ks[c], fs[c]
      i = c
    end
    ks[i], fs[i] = lk, lf
  end
  return top
end

-- A* sobre as trilhas aprendidas. Devolve lista de pontos {x, y, known} e a fração conhecida.
local function findPath(inst, sx, sy, gx, gy)
  local db = navDB(inst)
  local cells, edges, rev = db.cells, db.edges, getRev(inst)
  local function pos(k)
    if k == "S" then return sx, sy elseif k == "G" then return gx, gy end
    local c = cells[k]
    return c[1], c[2]
  end
  local g, came, how, closed = { S = 0 }, {}, {}, {}
  local heap = { n = 0, k = {}, f = {} }
  hpush(heap, "S", dist(sx, sy, gx, gy))
  local expansions = 0
  while heap.n > 0 do
    local k = hpop(heap)
    if k == "G" then break end
    if not closed[k] then
      closed[k] = true
      expansions = expansions + 1
      if expansions > MAX_EXPANSIONS then break end
      local kx, ky = pos(k)
      local gk = g[k]
      local function relax(nk, cost, known)
        local ng = gk + cost
        if g[nk] == nil or ng < g[nk] then
          g[nk], came[nk], how[nk] = ng, k, known
          local nx, ny = pos(nk)
          hpush(heap, nk, ng + dist(nx, ny, gx, gy))
        end
      end
      local dg = dist(kx, ky, gx, gy)
      relax("G", dg * (dg < 15 and 1 or UNKNOWN_COST), dg < 15)
      if k == "S" then
        local cx, cy = cellCoords(sx, sy)
        for i = cx - 8, cx + 8 do
          for j = cy - 8, cy + 8 do
            local nk = cellKey(i, j)
            local c = cells[nk]
            if c then
              local d = dist(sx, sy, c[1], c[2])
              if d <= 40 then relax(nk, d * (d < 8 and 1 or UNKNOWN_COST), d < 8) end
            end
          end
        end
      else
        local degree = 0
        for nk in pairs(edges[k] or EMPTY) do
          local nx, ny = pos(nk)
          relax(nk, dist(kx, ky, nx, ny), true)
          degree = degree + 1
        end
        for nk in pairs(rev[k] or EMPTY) do
          local nx, ny = pos(nk)
          relax(nk, dist(kx, ky, nx, ny) * REVERSE_COST, true)
          degree = degree + 1
        end
        -- vizinhos colados sempre valem; ponta de trilha pode pular até 15 jardas
        local R = degree <= 1 and 3 or 1
        local cx, cy = cellCoords(kx, ky)
        for i = cx - R, cx + R do
          for j = cy - R, cy + R do
            local nk = cellKey(i, j)
            local c = (nk ~= k) and cells[nk]
            if c then
              local d = dist(kx, ky, c[1], c[2])
              if R == 1 then relax(nk, d * 1.1, true)
              elseif d <= 15 then relax(nk, d * GAP_COST, d < 8) end
            end
          end
        end
      end
    end
  end
  -- monta o caminho de trás pra frente
  local pts = {}
  if g.G then
    local k = "G"
    while k do
      local x, y = pos(k)
      table.insert(pts, 1, { x, y, how[k] })
      k = came[k]
    end
  else
    pts = { { sx, sy }, { gx, gy, false } }
  end
  -- suaviza o zigue-zague das células (média com os vizinhos)
  for i = 2, #pts - 1 do
    local a, b, c = pts[i - 1], pts[i], pts[i + 1]
    if b[3] and c[3] then b[1], b[2] = (a[1] + 2 * b[1] + c[1]) / 4, (a[2] + 2 * b[2] + c[2]) / 4 end
  end
  local total, known = 0, 0
  for i = 2, #pts do
    local d = dist(pts[i - 1][1], pts[i - 1][2], pts[i][1], pts[i][2])
    total = total + d
    if pts[i][3] then known = known + d end
  end
  return pts, total > 0 and known / total or 0
end

-- percorre a rota e devolve pontos a cada `step` jardas, presos no mundo (contados a partir do fim)
local function samplePath(pts, step, maxLen, out)
  local L = 0
  for i = 2, #pts do L = L + dist(pts[i - 1][1], pts[i - 1][2], pts[i][1], pts[i][2]) end
  local n, s = 0, L % step
  local acc, i = 0, 2
  maxLen = math.min(maxLen, L)
  while s <= maxLen and i <= #pts do
    local a, b = pts[i - 1], pts[i]
    local seg = dist(a[1], a[2], b[1], b[2])
    if s <= acc + seg or i == #pts then
      local f = seg > 0 and (s - acc) / seg or 0
      n = n + 1
      local p = out[n] or {}
      p[1], p[2], p[3] = a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, s
      out[n] = p
      s = s + step
    else
      acc = acc + seg
      i = i + 1
    end
  end
  return n, L
end

------------------------------------------------------------------------
-- Rota ativa
------------------------------------------------------------------------
local target          -- entrada da lista de quests
local route           -- { pts = {...}, inst = n, known = 0..1 }
local lastPlan = 0

local function planRoute(px, py, inst, announce)
  local ok, pts, known = pcall(findPath, inst, px, py, target.wx, target.wy)
  if not ok then
    CC.Say("rota falhou: " .. tostring(pts))
    pts, known = { { px, py }, { target.wx, target.wy, false } }, 0
  end
  route = { pts = pts, inst = inst, known = known }
  lastPlan = GetTime()
  if announce then
    if known > 0.05 then
      CC.Say(string.format("rota: %d%% por caminhos que você já andou, o resto em linha reta.", known * 100))
    else
      CC.Say("ainda não conheço caminho até lá: vou em linha reta por enquanto. Conforme você anda eu aprendo.")
    end
  end
end

-- tira da rota o pedaço que já ficou pra trás e devolve a distância da pessoa até a rota
local function advanceRoute(px, py)
  local pts = route.pts
  local bestJ, bestD, bestF = 2, math.huge, 0
  for j = 2, math.min(#pts, 25) do
    local a, b = pts[j - 1], pts[j]
    local vx, vy = b[1] - a[1], b[2] - a[2]
    local len2 = vx * vx + vy * vy
    local f = len2 > 0 and math.max(0, math.min(1, ((px - a[1]) * vx + (py - a[2]) * vy) / len2)) or 0
    local d = dist(px, py, a[1] + vx * f, a[2] + vy * f)
    if d < bestD then bestJ, bestD, bestF = j, d, f end
  end
  local newPts = { { px, py } }
  for j = bestJ, #pts do newPts[#newPts + 1] = pts[j] end
  route.pts = newPts
  return bestD
end

------------------------------------------------------------------------
-- Seta
------------------------------------------------------------------------
local arrow = CreateFrame("Frame", "ClaudeChatArrow", UIParent)
arrow:SetSize(64, 90)
arrow:SetMovable(true)
arrow:EnableMouse(true)
arrow:RegisterForDrag("LeftButton")
arrow:SetClampedToScreen(true)
arrow:Hide()
local arrowTex = arrow:CreateTexture(nil, "ARTWORK")
arrowTex:SetSize(48, 48)
arrowTex:SetPoint("TOP")
arrowTex:SetTexture("Interface\\Minimap\\MinimapArrow")
local arrowText = arrow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
arrowText:SetPoint("TOP", arrowTex, "BOTTOM", 0, -2)
arrowText:SetWidth(220)

arrow:SetScript("OnDragStart", arrow.StartMoving)
arrow:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local p, _, rp, x, y = self:GetPoint()
  ClaudeChatDB.arrowPos = { p, rp, x, y }
end)
arrow:SetScript("OnMouseUp", function(self, btn)
  if btn == "RightButton" then target, route = nil, nil; self:Hide() end
end)

------------------------------------------------------------------------
-- Pontinhos no minimapa e no mapa-múndi
-- Desenhados por conta própria (texturas simples). NÃO usar o HBDPins do Questie: o tooltip
-- dos ícones do Questie percorre todos os pins dele e quebra com ícones que não são dele.
------------------------------------------------------------------------
local MINI_STEP = 10
local MAP_MAX_DOTS = 80
local DOT_TEX = "Interface\\COMMON\\Indicator-Yellow"
local samples, mapSamples = {}, {}

local miniLayer = CreateFrame("Frame", nil, Minimap)
miniLayer:SetAllPoints(Minimap)
miniLayer:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 5)
miniLayer:EnableMouse(false)
local miniDots = {}

local function dotTex(pool, i, parent, layer)
  local t = pool[i]
  if not t then
    t = parent:CreateTexture(nil, layer or "OVERLAY")
    t:SetTexture(DOT_TEX)
    t:SetVertexColor(1, 0.55, 0.2, 1) -- laranja do Claude
    pool[i] = t
  end
  return t
end

local function minimapRadius()
  if C_Minimap and C_Minimap.GetViewRadius then
    local ok, r = pcall(C_Minimap.GetViewRadius)
    if ok and N(r) then return r end
  end
  local pins = questie("HBDPins")
  if pins and pins.GetMinimapView then
    local ok, r = pcall(pins.GetMinimapView, pins)
    if ok and N(r) then return r end
  end
  return 150
end

local function updateMinimapDots(px, py, inst)
  local n = 0
  if route and route.inst == inst then
    local hbd = getHBD()
    local radius = minimapRadius()
    local half = Minimap:GetWidth() / 2
    local scale = half / radius
    local rotating = GetCVar and GetCVar("rotateMinimap") == "1"
    local facing = rotating and N(GetPlayerFacing and GetPlayerFacing()) or 0
    local count = samplePath(route.pts, MINI_STEP, radius * 1.1, samples)
    for i = 1, count do
      local p = samples[i]
      local angle, d = hbd:GetWorldVector(inst, px, py, p[1], p[2])
      if angle and d * scale < half - 4 then
        local a = angle - facing
        n = n + 1
        local t = dotTex(miniDots, n, miniLayer)
        t:SetSize(5, 5)
        t:ClearAllPoints()
        t:SetPoint("CENTER", miniLayer, "CENTER", -math.sin(a) * d * scale, math.cos(a) * d * scale)
        t:Show()
      end
    end
  end
  for i = n + 1, #miniDots do miniDots[i]:Hide() end
end

-- mapa-múndi: camada em cima do canvas do mapa, redesenhada enquanto o mapa estiver aberto
local mapLayer, mapDots = nil, {}
local function updateWorldMapDots()
  if not (WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame.GetCanvas) then return end
  local canvas = WorldMapFrame:GetCanvas()
  if not canvas then return end
  if not mapLayer then
    mapLayer = CreateFrame("Frame", nil, canvas)
    mapLayer:SetAllPoints(canvas)
    mapLayer:EnableMouse(false)
  end
  mapLayer:SetFrameLevel(canvas:GetFrameLevel() + 2000)
  local n = 0
  local mapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
  local hbd = getHBD()
  if route and mapID and hbd then
    local _, L = samplePath(route.pts, 1e9, 0, mapSamples)
    local count = samplePath(route.pts, math.max(12, L / MAP_MAX_DOTS), 1e9, mapSamples)
    local w, h = canvas:GetWidth(), canvas:GetHeight()
    local cscale = (WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.GetCanvasScale
      and WorldMapFrame.ScrollContainer:GetCanvasScale()) or 1
    local size = 8 / cscale
    for i = 1, math.min(count, MAP_MAX_DOTS) do
      local p = mapSamples[i]
      local x, y = hbd:GetZoneCoordinatesFromWorld(p[1], p[2], mapID)
      if x and y then
        n = n + 1
        local t = dotTex(mapDots, n, mapLayer)
        t:SetSize(size, size)
        t:ClearAllPoints()
        t:SetPoint("CENTER", mapLayer, "TOPLEFT", x * w, -y * h)
        t:Show()
      end
    end
  end
  for i = n + 1, #mapDots do mapDots[i]:Hide() end
end

local mapTicker = CreateFrame("Frame")
local mapAcc = 0
mapTicker:SetScript("OnUpdate", function(_, dt)
  mapAcc = mapAcc + dt
  if mapAcc < 0.5 then return end
  mapAcc = 0
  if WorldMapFrame and WorldMapFrame:IsShown() then
    local ok, err = pcall(updateWorldMapDots)
    if not ok and not mapTicker.err then mapTicker.err = true; CC.Say("pontilhado do mapa falhou: " .. tostring(err)) end
  end
end)

local function clearPath()
  for _, t in ipairs(miniDots) do t:Hide() end
  for _, t in ipairs(mapDots) do t:Hide() end
end

local function updateMapDots(px, py, inst)
  updateMinimapDots(px, py, inst)
end

arrow:HookScript("OnHide", clearPath)

local elapsed = 0
arrow:SetScript("OnUpdate", function(self, dt)
  elapsed = elapsed + dt
  if elapsed < 0.1 or not target then return end
  elapsed = 0
  local px, py, inst = playerWorld()
  if not px then arrowText:SetText(target.name .. "\n(sem posição)"); return end
  local hbd = getHBD()
  local force = false
  if not route or route.inst ~= inst then
    planRoute(px, py, inst, true); force = true
  else
    local off = advanceRoute(px, py)
    -- saiu da rota, ou já faz tempo (aprendeu caminho novo): recalcula
    if (off > 20 and GetTime() - lastPlan > 2) or GetTime() - lastPlan > 15 then
      planRoute(px, py, inst, false); force = true
    end
  end
  local _, remaining = samplePath(route.pts, 1e9, 0, samples)
  if dist(px, py, target.wx, target.wy) < 8 then
    CC.Say("chegou no " .. target.giver .. " (" .. target.name .. ").")
    target, route = nil, nil
    self:Hide()
    return
  end
  local ok, err = pcall(updateMapDots, px, py, inst, force)
  if not ok and not self.pathErr then self.pathErr = true; CC.Say("pontilhado do mapa falhou: " .. tostring(err)) end
  -- a seta aponta pra um ponto ~15 jardas à frente na rota (segue as curvas)
  local ax, ay = target.wx, target.wy
  if remaining > 15 then
    local acc, pts = 0, route.pts
    for i = 2, #pts do
      local a, b = pts[i - 1], pts[i]
      local seg = dist(a[1], a[2], b[1], b[2])
      if acc + seg >= 15 and seg > 0 then
        local f = (15 - acc) / seg
        ax, ay = a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f
        break
      end
      acc = acc + seg
    end
  end
  local angle = hbd:GetWorldVector(inst, px, py, ax, ay)
  if not angle then return end
  local facing = N(GetPlayerFacing and GetPlayerFacing())
  arrowTex:SetRotation(angle - (facing or 0))
  arrowText:SetText(string.format("%s\n%s - %d m%s", target.name, target.giver, remaining, facing and "" or (" " .. dirName(angle))))
end)

------------------------------------------------------------------------
-- Rastro no "chão" da tela (falso 3D)
-- O addon não sabe onde a câmera está, então supõe a câmera padrão atrás do personagem
-- (virando junto com ele) e desenha os pontinhos da rota em perspectiva. Os pontos ficam
-- parados no mundo: quando você anda, eles vêm na sua direção, como pegadas no chão.
-- Se não bater com o chão, ajuste TRAIL (camUp = altura da câmera, pitch = inclinação).
------------------------------------------------------------------------
local TRAIL = {
  step = 3,          -- jardas entre pontos
  maxDist = 45,      -- até onde desenhar (jardas)
  camBack = 6,       -- câmera atrás do personagem (jardas)
  camUp = 3,         -- altura da câmera (jardas)
  pitch = math.rad(18),
  focal = 0.9,       -- "zoom" da lente em relação à altura da tela
  dotSize = 0.5,     -- tamanho do ponto em jardas
}
local trail = CreateFrame("Frame", "ClaudeChatTrail", UIParent)
trail:SetAllPoints(UIParent)
trail:SetFrameStrata("BACKGROUND")
trail:EnableMouse(false)
trail:Hide()
local trailDots, trailSamples = {}, {}

trail:SetScript("OnUpdate", function(self)
  if not target or ClaudeChatDB.trailOff then self:Hide(); return end
  local n = 0
  local px, py, inst = playerWorld()
  local facing = N(GetPlayerFacing and GetPlayerFacing())
  if px and facing and route and route.inst == inst then
    local pts = route.pts
    pts[1][1], pts[1][2] = px, py   -- a rota sempre começa em você
    local count = samplePath(pts, TRAIL.step, TRAIL.maxDist, trailSamples)
    local cp, sp = math.cos(TRAIL.pitch), math.sin(TRAIL.pitch)
    local focal = UIParent:GetHeight() * TRAIL.focal
    local hbd = getHBD()
    for i = 1, count do
      local p = trailSamples[i]
      local angle, d = hbd:GetWorldVector(inst, px, py, p[1], p[2])
      if angle and d > 1.5 then
        local rel = angle - facing
        local fwd, right = d * math.cos(rel), -d * math.sin(rel)
        local vy = fwd + TRAIL.camBack
        local depth = vy * cp + TRAIL.camUp * sp
        if depth > 1 then
          n = n + 1
          local t = trailDots[n]
          if not t then
            t = self:CreateTexture(nil, "ARTWORK")
            t:SetTexture(DOT_TEX)
            t:SetBlendMode("ADD")
            trailDots[n] = t
          end
          local size = math.min(30, math.max(5, TRAIL.dotSize / depth * focal))
          t:SetSize(size, size * 0.6)  -- achatado, parece deitado no chão
          t:ClearAllPoints()
          t:SetPoint("CENTER", self, "CENTER", right / depth * focal, (vy * sp - TRAIL.camUp * cp) / depth * focal)
          t:SetVertexColor(1, 0.55, 0.2, 1 - 0.7 * (p[3] / TRAIL.maxDist))
          t:Show()
        end
      end
    end
  end
  for i = n + 1, #trailDots do trailDots[i]:Hide() end
end)

local function pointTo(entry)
  clearPath()
  target, route = entry, nil
  if not ClaudeChatDB.trailOff then trail:Show() end
  arrow:Show()
  CC.Say(string.format("indo pra %s: %s em (%.1f, %.1f).", entry.name, entry.giver, entry.x, entry.y))
end

------------------------------------------------------------------------
-- Lista
------------------------------------------------------------------------
local panel = CreateFrame("Frame", "ClaudeChatQuests", UIParent, "BackdropTemplate")
panel:SetSize(340, 40 + MAX_LIST * 18)
panel:SetBackdrop({
  bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 14,
  insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
panel:SetBackdropColor(0.05, 0.05, 0.07, 0.9)
panel:SetBackdropBorderColor(0.85, 0.47, 0.34, 0.9)
panel:SetMovable(true)
panel:EnableMouse(true)
panel:RegisterForDrag("LeftButton")
panel:SetClampedToScreen(true)
panel:Hide()
panel:SetScript("OnDragStart", panel.StartMoving)
panel:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local p, _, rp, x, y = self:GetPoint()
  ClaudeChatDB.questsPos = { p, rp, x, y }
end)
tinsert(UISpecialFrames, "ClaudeChatQuests")

local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOPLEFT", 10, -8)
title:SetText("|cffd97757Quests boas agora|r  (clique = rota)")
local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", 2, 2)
local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
empty:SetPoint("TOPLEFT", 12, -32)
empty:SetWidth(316)
empty:SetJustifyH("LEFT")

local rows = {}
for i = 1, MAX_LIST do
  local b = CreateFrame("Button", nil, panel)
  b:SetSize(320, 18)
  b:SetPoint("TOPLEFT", 10, -28 - (i - 1) * 18)
  b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetAllPoints()
  b.text:SetJustifyH("LEFT")
  b:SetScript("OnClick", function(self) if self.entry then pointTo(self.entry) end end)
  rows[i] = b
end

local function refresh()
  local list, err = buildList()
  for i, b in ipairs(rows) do
    local e = list and list[i]
    b.entry = e
    if e then
      b.text:SetText(string.format("|c%s[%d]|r %s |cff999999- %s, %d m|r",
        levelColor(e.level), e.level, e.name, e.giver, e.dist))
      b:Show()
    else
      b:Hide()
    end
  end
  if err then empty:SetText(err)
  elseif not list[1] then empty:SetText("Nenhuma quest do seu nível disponível neste continente.")
  else empty:SetText("") end
end

local tick = 0
panel:SetScript("OnUpdate", function(_, dt)
  tick = tick + dt
  if tick > 3 then tick = 0; refresh() end
end)
panel:SetScript("OnShow", refresh)

local function toggleQuests()
  if panel:IsShown() then panel:Hide() else panel:Show() end
end
CC.ToggleQuests = toggleQuests

-- a lista vai junto com cada pergunta, pra eu (Claude) poder recomendar com base nela
CC.contextProviders["Quests disponíveis perto (Questie)"] = function()
  local list, err = buildList()
  if not list then return err end
  if not list[1] then return "nenhuma" end
  local t = {}
  for i = 1, math.min(8, #list) do
    local e = list[i]
    t[#t + 1] = string.format("\n- [%d] %s (id %d) - %s em (%.1f, %.1f), %d m", e.level, e.name, e.id, e.giver, e.x, e.y, e.dist)
  end
  return table.concat(t)
end

local function navStats()
  local cells, edges = 0, 0
  if ClaudeChatDB.nav then pcall(navMigrate) end
  for _, db in pairs(navData) do
    for _ in pairs(db.cells) do cells = cells + 1 end
    for _, tos in pairs(db.edges) do for _ in pairs(tos) do edges = edges + 1 end end
  end
  -- continentes ainda não abertos nesta sessão: usa a contagem gravada junto com o texto
  for inst, count in pairs(ClaudeChatDB.navCount or EMPTY) do
    if not navData[inst] and type(count) == "table" then
      cells, edges = cells + (N(count[1]) or 0), edges + (N(count[2]) or 0)
    end
  end
  return cells, edges
end

CC.contextProviders["Navegação aprendida"] = function()
  local cells, edges = navStats()
  local s = string.format("%d células, %d ligações", cells, edges)
  if target then
    s = s .. string.format("; rota ativa até %s (%d%% conhecida)", target.name, (route and route.known or 0) * 100)
  end
  return s
end

------------------------------------------------------------------------
-- Equipamento recomendado (dados do ForeverDungeonPrep/timesaver.gg, copiados no fim deste
-- arquivo em CC.GearItems / CC.GearPicks, porque o FDP não deixa outros addons lerem os dele)
--   /cq equip  ou o botão "Equip." da barra
------------------------------------------------------------------------
local GEAR_SLOTS = {   -- ordem das listas do FDP -> slot(s) do jogo e nome
  { 1, "Cabeça" }, { 2, "Pescoço" }, { 3, "Ombros" }, { 15, "Costas" }, { 5, "Peito" },
  { 9, "Pulsos" }, { 10, "Mãos" }, { 6, "Cintura" }, { 7, "Pernas" }, { 8, "Pés" },
  { 11, "Anel", 12 }, { 12, "Anel", 11 }, { 13, "Berloque", 14 }, { 14, "Berloque", 13 },
  { 16, "Mão principal" }, { 17, "Mão secundária" }, { 18, "Relíquia/distância" },
}
local SPEC_PT = {
  holy = "Sagrado", protection = "Proteção", retribution = "Retribuição", arms = "Armas", fury = "Fúria",
  balance = "Equilíbrio", feral = "Combate Feral", restoration = "Restauração", beastmastery = "Domínio das Feras",
  marksmanship = "Precisão", survival = "Sobrevivência", arcane = "Arcano", fire = "Fogo", frost = "Gelo",
  discipline = "Disciplina", shadow = "Sombra", assassination = "Assassinato", combat = "Combate",
  subtlety = "Subterfúgio", elemental = "Elemental", enhancement = "Aperfeiçoamento", affliction = "Suplício",
  demonology = "Demonologia", destruction = "Destruição",
}
local QUALITY_HEX = { [0] = "ff9d9d9d", [1] = "ffffffff", [2] = "ff1eff00", [3] = "ff0070dd", [4] = "ffa335ee", [5] = "ffff8000" }

local function classToken()
  local _, token = UnitClass("player")
  return token
end

local function questDone(qid)
  qid = tonumber(qid)
  if not qid then return nil end
  local fn = (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) or IsQuestFlaggedCompleted
  if not fn then return nil end
  local ok, done = pcall(fn, qid)
  if ok then return T(done) end
end
CC.QuestDone = questDone

local function gearSource(id)
  local item = CC.GearItems and CC.GearItems[id]
  if not item then return "" end
  local side = UnitFactionGroup("player") == "Alliance" and "a" or "h"
  local pick
  for i = 6, #item do
    local s = { strsplit("|", item[i]) }
    pick = pick or s
    if s[2] == "b" or s[2] == side then pick = s; break end
  end
  if not pick then return "" end
  local kind, area, who, where = pick[1], tonumber(pick[4]) or 0, pick[5] or "?", pick[7] or ""
  if area > 0 and C_Map and C_Map.GetAreaInfo then
    local ok, name = pcall(C_Map.GetAreaInfo, area)
    if ok and type(name) == "string" and name ~= "" then where = name end
  end
  if kind == "d" then return "Masmorra: " .. where .. " - " .. who
  elseif kind == "q" then
    local done = questDone(pick[3])
    return "Quest: " .. who .. (where ~= "" and (" (" .. where .. ")") or "")
      .. (done == true and " |cff40ff40[já feita]|r" or "")
  elseif kind == "v" then return "Vendedor: " .. who .. (where ~= "" and (" (" .. where .. ")") or "")
  elseif kind == "c" then return "Profissão: " .. who
  end
  return "Criatura: " .. who .. (where ~= "" and (" (" .. where .. ")") or "")
end

local function itemNameAndIcon(id)
  local name, icon
  local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if info then
    local ok, n, _, _, _, _, _, _, _, _, tex = pcall(info, id)
    if ok and type(n) == "string" then name, icon = n, tex end
  end
  if not icon and GetItemIcon then local ok, t = pcall(GetItemIcon, id); if ok then icon = t end end
  if not name and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  local item = CC.GearItems and CC.GearItems[id]
  if not icon and item then icon = "Interface\\Icons\\" .. item[3] end
  return name or (item and item[4]) or ("item " .. id), icon
end

local function equippedId(slot)
  local ok, id = pcall(GetInventoryItemID, "player", slot)
  return ok and N(id) or nil
end

local gear = CreateFrame("Frame", "ClaudeChatGear", UIParent, "BackdropTemplate")
local GEAR_ROW = 30
gear:SetSize(380, 108 + #GEAR_SLOTS * GEAR_ROW)
gear:SetBackdrop({
  bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 14,
  insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
gear:SetBackdropColor(0.05, 0.05, 0.07, 0.92)
gear:SetBackdropBorderColor(0.85, 0.47, 0.34, 0.9)
gear:SetMovable(true)
gear:EnableMouse(true)
gear:RegisterForDrag("LeftButton")
gear:SetClampedToScreen(true)
gear:SetFrameStrata("MEDIUM")
gear:Hide()
gear:SetScript("OnDragStart", gear.StartMoving)
gear:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local p, _, rp, x, y = self:GetPoint()
  ClaudeChatDB.gearPos = { p, rp, x, y }
end)
tinsert(UISpecialFrames, "ClaudeChatGear")

local gearTitle = gear:CreateFontString(nil, "OVERLAY", "GameFontNormal")
gearTitle:SetPoint("TOPLEFT", 10, -8)
gearTitle:SetText("|cffd97757Equipamento recomendado|r")
local gearClose = CreateFrame("Button", nil, gear, "UIPanelCloseButton")
gearClose:SetPoint("TOPRIGHT", 2, 2)
local gearInfo = gear:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
gearInfo:SetPoint("BOTTOMLEFT", 10, 8)
gearInfo:SetPoint("BOTTOMRIGHT", -10, 8)
gearInfo:SetJustifyH("LEFT")

local specButtons, levelButtons, gearRows = {}, {}, {}
local gearRefresh

local function smallButton(parent, w)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 20)
  local fs = b:GetFontString()
  if fs then fs:SetFontObject("GameFontHighlightSmall") end
  return b
end

for i = 1, 3 do
  local b = smallButton(gear, 112)
  b:SetPoint("TOPLEFT", 10 + (i - 1) * 118, -28)
  b:SetScript("OnClick", function() ClaudeChatDB.gearSpec = i; gearRefresh() end)
  specButtons[i] = b
end
for i = 1, 5 do
  local b = smallButton(gear, 66)
  b:SetPoint("TOPLEFT", 10 + (i - 1) * 71, -52)
  b:SetScript("OnClick", function(self) ClaudeChatDB.gearLevel = self.level; gearRefresh() end)
  levelButtons[i] = b
end

for i = 1, #GEAR_SLOTS do
  local r = CreateFrame("Button", nil, gear)
  r:SetSize(360, GEAR_ROW - 2)
  r:SetPoint("TOPLEFT", 10, -78 - (i - 1) * GEAR_ROW)
  r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(24, 24)
  r.icon:SetPoint("LEFT", 0, 0)
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 0)
  r.name:SetPoint("RIGHT", -70, 0)
  r.name:SetJustifyH("LEFT")
  r.src = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.src:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, 0)
  r.src:SetPoint("RIGHT", -70, 0)
  r.src:SetJustifyH("LEFT")
  r.status = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.status:SetPoint("RIGHT", 0, 0)
  r.status:SetJustifyH("RIGHT")
  r:SetScript("OnEnter", function(self)
    if not self.itemId then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. self.itemId)
    GameTooltip:AddLine(gearSource(self.itemId), 0.85, 0.47, 0.34, true)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  gearRows[i] = r
end

local function gearLevels()
  local lvl = N(UnitLevel("player")) or 60
  local first = math.max(5, math.min(60, math.floor(lvl / 5) * 5))
  local list = {}
  for _, v in ipairs({ first, first + 5, first + 10, first + 15, 60 }) do
    if v <= 60 and list[#list] ~= v then list[#list + 1] = v end
  end
  return list, first
end

local function defaultSpec(specs)
  -- escudo na mão secundária -> proteção
  local off = equippedId(17)
  if off and GetItemInfo then
    local ok, _, _, _, _, _, _, _, _, equipLoc = pcall(GetItemInfo, off)
    if ok and equipLoc == "INVTYPE_SHIELD" then
      for i, s in ipairs(specs) do if s.key == "protection" then return i end end
    end
  end
  return 1
end

gearRefresh = function()
  if not gear:IsShown() then return end
  local specs = CC.GearPicks and CC.GearPicks[classToken()]
  if not specs then
    gearInfo:SetText("Sem lista pra sua classe.")
    for _, r in ipairs(gearRows) do r:Hide() end
    return
  end
  local si = ClaudeChatDB.gearSpec
  if not (si and specs[si]) then si = defaultSpec(specs); ClaudeChatDB.gearSpec = si end
  for i, b in ipairs(specButtons) do
    local s = specs[i]
    if s then
      b:SetText((i == si and "|cffffd100" or "") .. (SPEC_PT[s.key] or s.key))
      b:Show()
    else
      b:Hide()
    end
  end
  local levels, current = gearLevels()
  local lv = ClaudeChatDB.gearLevel
  local valid = false
  for _, v in ipairs(levels) do if v == lv then valid = true end end
  if not valid then lv = current; ClaudeChatDB.gearLevel = lv end
  for i, b in ipairs(levelButtons) do
    local v = levels[i]
    if v then
      b.level = v
      b:SetText((v == lv and "|cffffd100" or "") .. "nível " .. v)
      b:Show()
    else
      b:Hide()
    end
  end
  local side = UnitFactionGroup("player") == "Alliance" and "a" or "h"
  local list = specs[si][lv .. side]
  if not list then
    for _, r in ipairs(gearRows) do r:Hide() end
    gearInfo:SetText("Ainda não tenho a lista dessa spec/nível. Me peça no chat que eu adiciono.")
    return
  end
  local ids = {}
  for id in (list or ""):gmatch("%d+") do ids[#ids + 1] = tonumber(id) end
  local myLevel = N(UnitLevel("player")) or 60
  local have, missing = 0, 0
  for i, r in ipairs(gearRows) do
    local slot = GEAR_SLOTS[i]
    local id = ids[i]
    if id and id > 0 then
      local item = CC.GearItems and CC.GearItems[id]
      local name, icon = itemNameAndIcon(id)
      local q = item and item[1] or 1
      r.itemId = id
      r.icon:SetTexture(icon)
      r.name:SetText(string.format("|cff999999%s:|r |c%s%s|r", slot[2], QUALITY_HEX[q] or "ffffffff", name))
      r.src:SetText(gearSource(id))
      local worn = equippedId(slot[1]) == id or (slot[3] and equippedId(slot[3]) == id)
      local req = item and item[2] or 0
      if worn then
        r.status:SetText("|cff40ff40equipado|r"); have = have + 1
      elseif req > myLevel then
        r.status:SetText("|cffff5050nível " .. req .. "|r"); missing = missing + 1
      else
        r.status:SetText("|cffffd100falta|r"); missing = missing + 1
      end
      r:Show()
    else
      r.itemId = nil
      r.icon:SetTexture(nil)
      r.name:SetText("|cff999999" .. slot[2] .. ":|r |cff666666nada claramente melhor|r")
      r.src:SetText("")
      r.status:SetText("")
      r:Show()
    end
  end
  gearInfo:SetText(string.format("%d equipados, %d faltando. Passe o mouse pra ver o item.", have, missing))
end

gear:SetScript("OnShow", function() gearRefresh() end)
gear:RegisterEvent("GET_ITEM_INFO_RECEIVED")
gear:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
gear:RegisterEvent("PLAYER_LEVEL_UP")
local gearPending
gear:SetScript("OnEvent", function()
  if gearPending or not gear:IsShown() then return end
  gearPending = true
  C_Timer.After(0.3, function() gearPending = false; pcall(gearRefresh) end)
end)

local function toggleGear()
  if gear:IsShown() then gear:Hide() else gear:Show() end
end
CC.ToggleGear = toggleGear

-- quests que dão item da lista de equipamento: já feitas ou não (vai junto com cada pergunta)
CC.contextProviders["Quests de equipamento (feita?)"] = function()
  local specs = CC.GearPicks and CC.GearPicks[classToken()]
  local spec = specs and specs[ClaudeChatDB.gearSpec or 1]
  if not spec then return "sem lista" end
  local side = UnitFactionGroup("player") == "Alliance" and "a" or "h"
  local seen, out = {}, {}
  for _, lv in ipairs({ 30, 35, 40, 45, 50 }) do
    for id in (spec[lv .. side] or ""):gmatch("%d+") do
      local item = CC.GearItems and CC.GearItems[tonumber(id)]
      for i = 6, #(item or EMPTY) do
        local s = { strsplit("|", item[i]) }
        if s[1] == "q" and (s[2] == "b" or s[2] == side) and not seen[s[3]] then
          seen[s[3]] = true
          local done = questDone(s[3])
          out[#out + 1] = string.format("\n- [%s] %s (%s) -> %s: %s", s[3], s[5], s[7], item[4],
            done == nil and "não sei" or (done and "JÁ FEITA" or "não feita"))
        end
      end
    end
  end
  return #out > 0 and table.concat(out) or "nenhuma"
end

------------------------------------------------------------------------
-- Minérios no mapa-múndi
-- Fonte 1: spawns do banco do Questie (se ele tiver os veios). Fonte 2: aprende sozinho —
-- cada veio que você minera fica gravado (ClaudeChatDB.nodes) com a posição.
-- Mostra só os que você consegue minerar e que ainda dão ponto. /cq minerios liga/desliga.
------------------------------------------------------------------------
-- [objeto] = {chave do minério}; mesmos veios têm vários ids no jogo
local ORE_KIND = {
  [1731] = "copper", [3763] = "copper", [103713] = "copper", [181248] = "copper",
  [1732] = "tin", [3764] = "tin", [103711] = "tin", [181249] = "tin",
  [1610] = "incendicite", [2653] = "bloodstone",
  [1733] = "silver", [105569] = "silver", [73940] = "silver",
  [1735] = "iron", [103710] = "iron",
  [1734] = "gold", [150080] = "gold", [181108] = "gold", [73941] = "gold",
  [19903] = "indurium",
  [2040] = "mithril", [150079] = "mithril", [176645] = "mithril", [123310] = "mithril",
  [2047] = "truesilver", [150081] = "truesilver", [181109] = "truesilver", [123309] = "truesilver",
  [165658] = "darkiron",
  [324] = "thorium", [150082] = "thorium", [176643] = "thorium", [123848] = "thorium",
  [175404] = "richthorium", [177388] = "richthorium",
}
local ORE_INFO = {  -- nome, perícia pedida, cor (cores fortes pra destacar no mapa)
  copper = { "Cobre", 1, { 1, 0.45, 0.1 } }, tin = { "Estanho", 65, { 0.2, 0.9, 1 } },
  incendicite = { "Incendicita", 65, { 1, 0.1, 0.1 } }, bloodstone = { "Pedra-de-sangue", 75, { 0.8, 0, 0.3 } },
  silver = { "Prata", 75, { 1, 1, 1 } }, iron = { "Ferro", 125, { 1, 0.15, 0.85 } },
  gold = { "Ouro", 155, { 1, 0.9, 0 } }, indurium = { "Indúrio", 150, { 0.3, 0.4, 1 } },
  mithril = { "Mithril", 175, { 0.2, 1, 0.2 } }, truesilver = { "Veraprata", 230, { 0.6, 0.8, 1 } },
  darkiron = { "Ferro Negro", 230, { 0.6, 0.2, 1 } }, thorium = { "Tório", 245, { 0, 1, 0.7 } },
  richthorium = { "Tório Rico", 275, { 0, 0.8, 0.5 } },
}
local ORE_BY_NAME = { cobre = "copper", estanho = "tin", incendicita = "incendicite", prata = "silver",
  ferro = "iron", ouro = "gold", ["indúrio"] = "indurium", indurio = "indurium", mithril = "mithril",
  veraprata = "truesilver", ["tório"] = "thorium", torio = "thorium" }

local function miningSkill()
  if GetProfessions and GetProfessionInfo then
    local ok, a, b = pcall(GetProfessions)
    if ok then
      for _, idx in ipairs({ a, b }) do
        if N(idx) then
          local okI, name, _, rank, _, _, _, skillLine = pcall(GetProfessionInfo, idx)
          if okI and (N(skillLine) == 186 or (type(name) == "string" and name:find("Minera"))) then return N(rank) end
        end
      end
    end
  end
  if GetNumSkillLines and GetSkillLineInfo then
    for i = 1, (N(GetNumSkillLines()) or 0) do
      local ok, name, _, _, rank = pcall(GetSkillLineInfo, i)
      if ok and type(name) == "string" and name:find("Minera") then return N(rank) end
    end
  end
end

local function oreUseful(kind, skill)
  local info = ORE_INFO[kind]
  if not info then return false end
  if ClaudeChatDB.oreKind then return kind == ClaudeChatDB.oreKind end   -- filtro "/cq minerios ferro"
  if ClaudeChatDB.oresAll then return true end
  skill = skill or 0
  return info[2] <= skill and skill < info[2] + 100   -- dá pra minerar e ainda não ficou cinza
end

local oreCache, oreFromQuestie, oreMapShown = {}, nil, nil

-- gravar veio minerado: LOOT_OPENED com origem GameObject-...-<id>
local oreLearner = CreateFrame("Frame")
oreLearner:RegisterEvent("LOOT_OPENED")
oreLearner:SetScript("OnEvent", function()
  if not (GetLootSourceInfo and GetNumLootItems and C_Map and C_Map.GetBestMapForUnit) then return end
  local okN, num = pcall(GetNumLootItems)
  if not okN or not N(num) then return end
  for i = 1, num do
    local ok, guid = pcall(GetLootSourceInfo, i)
    if ok and type(guid) == "string" and not isSecret(guid) then
      local objId = tonumber(guid:match("^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
      if objId and ORE_KIND[objId] then
        local mapID = N(C_Map.GetBestMapForUnit("player"))
        local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
        if pos and not isSecret(pos) then
          local x, y = pos:GetXY()
          x, y = N(x), N(y)
          if x and y then
            ClaudeChatDB.nodes = ClaudeChatDB.nodes or {}
            local list = ClaudeChatDB.nodes[mapID] or {}
            ClaudeChatDB.nodes[mapID] = list
            for _, n in ipairs(list) do
              if n[1] == objId and math.abs(n[2] - x) < 0.006 and math.abs(n[3] - y) < 0.006 then return end
            end
            list[#list + 1] = { objId, x, y }
            oreCache[mapID], oreMapShown = nil, nil
            if CC.RefreshOres then CC.RefreshOres() end
            CC.Say("veio de " .. ORE_INFO[ORE_KIND[objId]][1] .. " gravado no mapa.")
          end
        end
        return
      end
    end
  end
end)

-- pontos de um mapa: Questie + aprendidos (cache por mapa)
-- ids do GatherMate2 (CC.OreNodes, anexado no fim deste arquivo) -> tipo de minério
local GM_KIND = {
  [201] = "copper", [202] = "tin", [203] = "iron", [204] = "silver", [205] = "gold", [206] = "mithril",
  [207] = "mithril", [208] = "truesilver", [209] = "silver", [210] = "gold", [211] = "truesilver",
  [212] = "richthorium", [213] = "thorium", [214] = "thorium", [215] = "richthorium", [216] = "thorium",
  [217] = "darkiron", [218] = "bloodstone", [219] = "incendicite", [220] = "indurium",
}

local function orePointsFor(mapID)
  if oreCache[mapID] then return oreCache[mapID] end
  local pts = {}
  local gm = CC.OreNodes and CC.OreNodes[mapID]
  local zone = CC.OreZones and CC.OreZones[mapID]
  if zone then
    -- formato compacto: [idGatherMate] = "xxxyyy xxxyyy ..." (x/y em décimos de %, 0-999)
    gm = nil
    for gid, list in pairs(zone) do
      local kind = GM_KIND[gid]
      if kind then
        for tok in list:gmatch("%d+") do
          local v = tonumber(tok)
          pts[#pts + 1] = { kind, math.floor(v / 1000) / 1000, (v % 1000) / 1000, gid }
        end
      end
    end
  end
  if gm then
    -- chave = X*1e6 + Y*1e2 + n, com X/Y = coordenada (0-1) * 10000
    for key, gid in pairs(gm) do
      local kind = GM_KIND[gid]
      if kind then
        local x = math.floor(key / 1000000) / 10000
        local y = (math.floor(key / 100) % 10000) / 10000
        pts[#pts + 1] = { kind, x, y, gid }
      end
    end
  end
  local DB, ZoneDB = questie("QuestieDB"), questie("ZoneDB")
  if not gm and not zone and DB and DB.QueryObjectSingle and ZoneDB and ZoneDB.GetUiMapIdByAreaId then
    for objId, kind in pairs(ORE_KIND) do
      local ok, spawns = pcall(DB.QueryObjectSingle, objId, "spawns")
      if ok and type(spawns) == "table" then
        oreFromQuestie = true
        for areaId, list in pairs(spawns) do
          local okM, m = pcall(ZoneDB.GetUiMapIdByAreaId, ZoneDB, areaId)
          if okM and m == mapID then
            for _, c in ipairs(list) do
              if c[1] and c[1] >= 0 then pts[#pts + 1] = { kind, c[1] / 100, c[2] / 100, objId } end
            end
          end
        end
      end
    end
    if oreFromQuestie == nil then oreFromQuestie = false end
  end
  for _, n in ipairs((ClaudeChatDB.nodes and ClaudeChatDB.nodes[mapID]) or EMPTY) do
    pts[#pts + 1] = { ORE_KIND[n[1]], n[2], n[3], n[1], learned = true }
  end
  oreCache[mapID] = pts
  return pts
end

-- Desenho no mapa-múndi do jeito do Questie/HereBeDragons-Pins: um "data provider" registrado no
-- WorldMapFrame e pinos criados pelo próprio mapa (AcquirePin + SetPosition em coordenadas 0-1).
-- Pendurar frames direto no canvas NÃO aparece no mapa moderno.
local ORE_PIN_TEMPLATE = "ClaudeChatOrePinTemplate"
local oreDiag = { step = "provider ainda não registrado" }
local oreProvider

local function setupOreProvider()
  if oreProvider or not (WorldMapFrame and WorldMapFrame.AddDataProvider and WorldMapFrame.pinPools
     and MapCanvasDataProviderMixin and MapCanvasPinMixin and CreateFromMixins) then return end

  local pinMixin = CreateFromMixins(MapCanvasPinMixin)
  function pinMixin:OnLoad()
    self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI")
    self:SetScalingLimits(1, 1.0, 1.2)
  end
  function pinMixin:OnAcquired(kind, x, y, learned, small)
    self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI")
    self:SetSize(small and 7 or 12, small and 7 or 12)
    self.kind, self.learned = kind, learned
    local c = ORE_INFO[kind][3]
    self.tex:SetVertexColor(c[1], c[2], c[3], 1)
    self:SetPosition(x, y)
    self:Show()
  end
  function pinMixin:OnReleased() end
  pinMixin.SetPassThroughButtons = function() end   -- mesmo truque do HBD (evita erro em combate)

  local pool = CreateUnsecuredRegionPoolInstance and CreateUnsecuredRegionPoolInstance(ORE_PIN_TEMPLATE)
    or CreateFramePool("FRAME")
  pool.parent = WorldMapFrame:GetCanvas()
  pool.createFunc = function()
    local f = CreateFrame("Frame", nil, WorldMapFrame:GetCanvas())
    f:SetSize(9, 9)
    Mixin(f, pinMixin)
    f.border = f:CreateTexture(nil, "ARTWORK")
    f.border:SetAllPoints()
    f.border:SetColorTexture(0, 0, 0, 1)
    f.tex = f:CreateTexture(nil, "OVERLAY")
    f.tex:SetPoint("TOPLEFT", 1, -1)
    f.tex:SetPoint("BOTTOMRIGHT", -1, 1)
    f.tex:SetColorTexture(1, 1, 1, 1)
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      local info = ORE_INFO[self.kind]
      GameTooltip:SetText("Veio de " .. (info and info[1] or "?"))
      GameTooltip:AddLine("Perícia " .. (info and info[2] or "?") .. (self.learned and "  (você já minerou aqui)" or ""), 0.8, 0.8, 0.8)
      GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return f
  end
  pool.resetFunc = function(_, pin)
    pin:Hide()
    pin:ClearAllPoints()
    pin.pinTemplate, pin.owningMap = nil, nil
  end
  pool.creationFunc, pool.resetterFunc = pool.createFunc, pool.resetFunc   -- nomes antigos
  WorldMapFrame.pinPools[ORE_PIN_TEMPLATE] = pool

  oreProvider = CreateFromMixins(MapCanvasDataProviderMixin)
  function oreProvider:RemoveAllData()
    self:GetMap():RemoveAllPinsByTemplate(ORE_PIN_TEMPLATE)
  end
  function oreProvider:RefreshAllData()
    self:RemoveAllData()
    local mapID = self:GetMap():GetMapID()
    local n, skill = 0, miningSkill()
    if mapID and ClaudeChatDB.oresOn ~= false then
      local info = C_Map.GetMapInfo(mapID)
      if info and Enum and Enum.UIMapType and info.mapType == Enum.UIMapType.Continent then
        -- continente: junta todas as zonas dele (pinos menores), pra comparar onde farmar
        local zones = {}
        for z in pairs(CC.OreZones or EMPTY) do zones[z] = true end
        for z in pairs(CC.OreNodes or EMPTY) do zones[z] = true end
        for z in pairs(zones) do
          local zi = C_Map.GetMapInfo(z)
          local minX, maxX, minY, maxY = C_Map.GetMapRectOnMap(z, mapID)
          if zi and zi.parentMapID == mapID and minX and maxX > minX then
            for _, p in ipairs(orePointsFor(z)) do
              if oreUseful(p[1], skill) and n < 2500 then
                n = n + 1
                self:GetMap():AcquirePin(ORE_PIN_TEMPLATE, p[1], minX + p[2] * (maxX - minX),
                  minY + p[3] * (maxY - minY), p.learned, true)
              end
            end
          end
        end
      else
        for _, p in ipairs(orePointsFor(mapID)) do
          if oreUseful(p[1], skill) and n < 600 then
            n = n + 1
            self:GetMap():AcquirePin(ORE_PIN_TEMPLATE, p[1], p[2], p[3], p.learned)
          end
        end
      end
    end
    oreDiag = { step = "provider desenhou", map = mapID, drawn = n, skill = skill }
  end
  function oreProvider:OnMapChanged() self:RefreshAllData() end
  WorldMapFrame:AddDataProvider(oreProvider)
  oreDiag = { step = "provider registrado" }
end

-- redesenha agora se o mapa estiver aberto
CC.RefreshOres = function()
  oreCache = {}
  pcall(setupOreProvider)
  if oreProvider and WorldMapFrame and WorldMapFrame:IsShown() then
    local ok, err = pcall(oreProvider.RefreshAllData, oreProvider)
    if not ok then CC.Say("minérios no mapa falharam: " .. tostring(err)) end
  end
end

local oreSetup = CreateFrame("Frame")
oreSetup:RegisterEvent("PLAYER_LOGIN")
oreSetup:RegisterEvent("ADDON_LOADED")
oreSetup:SetScript("OnEvent", function()
  local ok, err = pcall(setupOreProvider)
  if not ok then oreDiag = { step = "erro ao registrar: " .. tostring(err) } end
  if oreProvider then oreSetup:UnregisterAllEvents() end
end)

local function toggleOres(all)
  if all then
    ClaudeChatDB.oresAll = not ClaudeChatDB.oresAll
    ClaudeChatDB.oresOn = true
  else
    ClaudeChatDB.oresOn = ClaudeChatDB.oresOn == false
  end
  oreCache, oreMapShown = {}, nil
  CC.RefreshOres()
  local skill = miningSkill()
  CC.Say(string.format("minérios no mapa: %s%s (mineração %s). Abra o mapa (M).",
    ClaudeChatDB.oresOn == false and "desligado" or "ligado",
    ClaudeChatDB.oresAll and ", mostrando todos" or ", só os que dão ponto", S(skill)))
  if ClaudeChatDB.oresOn ~= false and oreFromQuestie == false then
    CC.Say("o Questie não tem os veios; vou mostrando os que você minerar.")
  end
end

-- diagnóstico: quantos spawns de cada veio o Questie tem e em quais mapas (calcula uma vez)
local oreCoverage
local function oreCoverageText()
  if oreCoverage then return oreCoverage end
  local DB, ZoneDB = questie("QuestieDB"), questie("ZoneDB")
  if not (DB and DB.QueryObjectSingle) then return "Questie indisponível" end
  local perKind, maps = {}, {}
  for objId, kind in pairs(ORE_KIND) do
    local ok, spawns = pcall(DB.QueryObjectSingle, objId, "spawns")
    if ok and type(spawns) == "table" then
      for areaId, list in pairs(spawns) do
        perKind[kind] = (perKind[kind] or 0) + #list
        local okM, m = pcall(ZoneDB.GetUiMapIdByAreaId, ZoneDB, areaId)
        maps[kind] = maps[kind] or {}
        maps[kind][#maps[kind] + 1] = tostring(okM and m or ("area" .. areaId)) .. ":" .. #list
      end
    end
  end
  local t = {}
  for kind, n in pairs(perKind) do t[#t + 1] = kind .. "=" .. n .. " [" .. table.concat(maps[kind], " ") .. "]" end
  oreCoverage = #t > 0 and table.concat(t, "; ") or "nenhum veio no Questie"
  return oreCoverage
end

CC.contextProviders["Minérios"] = function()
  local mapID = C_Map and C_Map.GetBestMapForUnit and N(C_Map.GetBestMapForUnit("player"))
  local learned = 0
  for _, list in pairs(ClaudeChatDB.nodes or EMPTY) do learned = learned + #list end
  local here = mapID and #orePointsFor(mapID) or 0
  if CC.OreNodes then
    local zones = 0
    for _ in pairs(CC.OreNodes) do zones = zones + 1 end
    local d = {}
    for k, v in pairs(oreDiag) do d[#d + 1] = k .. "=" .. tostring(v) end
    return string.format("mapa ligado=%s, pontos neste mapa=%d, veios aprendidos=%d; dados GatherMate: %d zonas; último desenho: %s",
      tostring(ClaudeChatDB.oresOn ~= false), here, learned, zones, table.concat(d, " "))
  end
  return string.format("mapa ligado=%s, pontos neste mapa=%d, veios aprendidos=%d; SEM dados GatherMate; Questie: %s",
    tostring(ClaudeChatDB.oresOn ~= false), here, learned, oreCoverageText())
end

------------------------------------------------------------------------
-- Barra de botões (canto inferior esquerdo, arrastável)
------------------------------------------------------------------------
local bar = CreateFrame("Frame", "ClaudeChatButtons", UIParent, "BackdropTemplate")
bar:SetSize(5 * 74 + 12, 32)
bar:SetBackdrop({
  bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 12,
  insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
bar:SetBackdropColor(0.05, 0.05, 0.07, 0.8)
bar:SetBackdropBorderColor(0.85, 0.47, 0.34, 0.8)
bar:SetMovable(true)
bar:EnableMouse(true)
bar:RegisterForDrag("LeftButton")
bar:SetClampedToScreen(true)
bar:SetScript("OnDragStart", bar.StartMoving)
bar:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local p, _, rp, x, y = self:GetPoint()
  ClaudeChatDB.buttonsPos = { p, rp, x, y }
end)

local barButtons = {
  { "Perguntar", function() CC.Focus() end, "Abre a caixa pra perguntar ao Claude" },
  { "Quests", function() CC.ToggleQuests() end, "Quests boas perto de você (com rota)" },
  { "Equip.", function() toggleGear() end, "Equipamento recomendado pra sua spec" },
  { "Rastro", function() SlashCmdList.CLAUDEQUESTS("rastro") end, "Liga/desliga o rastro no chão" },
  { "Minérios", function()
      -- o botão sempre LIGA e abre o mapa (desligar: /cq minerios)
      ClaudeChatDB.oresOn = true
      oreCache, oreMapShown = {}, nil
      if WorldMapFrame and not WorldMapFrame:IsShown() then
        if ToggleWorldMap then pcall(ToggleWorldMap) else WorldMapFrame:Show() end
      end
      CC.RefreshOres()
      CC.Say("minérios no mapa ligados (só os que dão ponto pra você). Desligar: /cq minerios")
    end, "Mostra os veios de minério no mapa-múndi" },
}
for i, def in ipairs(barButtons) do
  local b = smallButton(bar, 72)
  b:SetPoint("LEFT", 6 + (i - 1) * 74, 0)
  b:SetText(def[1])
  b:SetScript("OnClick", def[2])
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(def[3])
    GameTooltip:AddLine("Arraste a barra pela borda pra mover", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

------------------------------------------------------------------------
-- Comandos: /cq e /cl quests
------------------------------------------------------------------------
SLASH_CLAUDEQUESTS1 = "/cq"
SlashCmdList.CLAUDEQUESTS = function(msg)
  local cmd = strtrim(msg or ""):lower()
  if cmd == "rastro" then
    ClaudeChatDB.trailOff = not ClaudeChatDB.trailOff
    CC.Say("rastro na tela " .. (ClaudeChatDB.trailOff and "desligado." or "ligado."))
    if not ClaudeChatDB.trailOff and target then trail:Show() end
  elseif cmd == "nav" then
    local cells, edges = navStats()
    CC.Say(string.format("caminhos aprendidos: %d células de 5 jardas (~%d km andados), %d ligações.",
      cells, cells * NAV_CELL * 0.9144 / 1000, edges))
  elseif cmd == "equip" or cmd == "gear" then
    toggleGear()
  elseif cmd == "minerios" or cmd == "minérios" or cmd == "minerio" then
    toggleOres(false)
  elseif cmd == "minerios todos" or cmd == "minérios todos" then
    ClaudeChatDB.oreKind = nil
    toggleOres(true)
  elseif cmd:match("^min[eé]rios? ") then
    local what = cmd:match("^min[eé]rios? (.+)$")
    local kind = ORE_BY_NAME[what]
    if kind then
      ClaudeChatDB.oreKind, ClaudeChatDB.oresOn = kind, true
      CC.Say("mostrando só " .. ORE_INFO[kind][1] .. " no mapa. Volte ao normal com /cq minerios normal")
    else
      ClaudeChatDB.oreKind, ClaudeChatDB.oresAll = nil, false
      CC.Say("minérios: filtro removido (só os que dão ponto).")
    end
    CC.RefreshOres()
  elseif cmd:match("^feita %d+$") then
    local qid = cmd:match("%d+")
    local done = questDone(qid)
    CC.Say("quest " .. qid .. ": " .. (done == nil and "não consegui verificar" or (done and "já feita" or "ainda não feita")))
  elseif cmd == "barra" then
    if bar:IsShown() then bar:Hide() else bar:Show() end
    ClaudeChatDB.buttonsHidden = not bar:IsShown()
  elseif cmd == "esquecer" then
    navData, navRev, route = {}, {}, nil
    ClaudeChatDB.nav, ClaudeChatDB.navPacked, ClaudeChatDB.navCount = nil, {}, {}
    CC.Say("caminhos aprendidos apagados.")
  else
    toggleQuests()
  end
end

local coreSlash = SlashCmdList.CLAUDECHAT
SlashCmdList.CLAUDECHAT = function(msg)
  local lower = strtrim(msg or ""):lower()
  if lower == "quests" or lower == "quest" or lower == "missoes" or lower == "missões" then
    toggleQuests()
  elseif lower == "equip" or lower == "gear" or lower == "equipamento" then
    toggleGear()
  else
    coreSlash(msg)
  end
end

-- Recuperação de dados antigos: NavImport.lua (gerado no PC por recuperar_caminhos.bat a partir
-- de um SavedVariables que o jogo não carrega mais). Importa uma vez só, por carimbo.
local function navImport()
  local imp = CC.NavImport
  CC.NavImport = nil
  if type(imp) ~= "table" or not imp.stamp or ClaudeChatDB.navImportDone == imp.stamp then return end
  local total = 0
  for inst, chunks in pairs(imp.nav or EMPTY) do
    local other = navUnpack(chunks)
    for _ in pairs(other.cells) do total = total + 1 end
    navMerge(navDB(inst), other)
  end
  navRev = {}
  local veins = 0
  for mapID, text in pairs(imp.nodes or EMPTY) do
    ClaudeChatDB.nodes = ClaudeChatDB.nodes or {}
    local list = ClaudeChatDB.nodes[mapID] or {}
    ClaudeChatDB.nodes[mapID] = list
    for obj, x, y in tostring(text):gmatch("(%d+):([%d.]+):([%d.]+);") do
      obj, x, y = tonumber(obj), tonumber(x), tonumber(y)
      local dup = false
      for _, n in ipairs(list) do
        if n[1] == obj and math.abs(n[2] - x) < 0.006 and math.abs(n[3] - y) < 0.006 then dup = true; break end
      end
      if not dup then list[#list + 1] = { obj, x, y }; veins = veins + 1 end
    end
  end
  for key, pos in pairs(imp.pos or EMPTY) do
    if ClaudeChatDB[key] == nil and type(pos) == "table" then ClaudeChatDB[key] = pos end
  end
  ClaudeChatDB.navImportDone = imp.stamp
  CC.Say(string.format("dados antigos recuperados: %d trechos de caminho e %d veios.", total, veins))
end

CC.OnLoad = function()
  local okImp, errImp = pcall(navImport)
  if not okImp then CC.Say("falha ao recuperar os caminhos antigos: " .. tostring(errImp)) end
  local p = ClaudeChatDB.questsPos
  if p then panel:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else panel:SetPoint("RIGHT", UIParent, "RIGHT", -60, 60) end
  p = ClaudeChatDB.arrowPos
  if p then arrow:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else arrow:SetPoint("TOP", UIParent, "TOP", 0, -120) end
  p = ClaudeChatDB.gearPos
  if p then gear:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else gear:SetPoint("LEFT", UIParent, "LEFT", 20, 40) end
  p = ClaudeChatDB.buttonsPos
  if p then bar:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else bar:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 20, 20) end
  if ClaudeChatDB.buttonsHidden then bar:Hide() end
  if ClaudeChatDB.gearSpec == nil and classToken() == "PALADIN" then ClaudeChatDB.gearSpec = 2 end -- ele joga de Proteção
  -- o primeiro clique no botão "Minérios" desligou sem querer (já começava ligado): religa uma vez
  if not ClaudeChatDB.oresFix2 then ClaudeChatDB.oresOn, ClaudeChatDB.oresFix2 = true, true end
end

------------------------------------------------------------------------
-- Veios de minério (GatherMate2_Data_Classic, github.com/Thurdi/GatherMate2_Data_Classic)
-- [uiMapID] = { [chave] = idGatherMate }; chave = X*1e6 + Y*1e2 + n (X/Y = coordenada*10000)
-- Por enquanto só Desolação (1443); o bloco completo (26 zonas) pode ser anexado no fim do arquivo.
CC.OreNodes = CC.OreNodes or {}
CC.OreNodes[1443] = {
[5490794000]=206,[6590532000]=204,[6940339000]=204,[5030236000]=203,[6650832000]=203,[6420553000]=203,[3220154000]=206,[4640353000]=203,[5880657000]=203,[5250924000]=202,[6150121000]=203,[7620704000]=203,[4220655000]=204,[5350141000]=201,[7460765000]=206,[3940853000]=206,[4860294000]=203,[4310224000]=202,[6050884000]=203,[5040658000]=202,[7130455000]=203,[7140763000]=206,[6420915000]=202,[6230501000]=202,[7500677000]=206,[6580901000]=203,[5710437000]=203,[4740210000]=203,
[3050604000]=203,[3220717000]=203,[3560062000]=206,[3540565000]=203,[6630940000]=203,[5200088000]=203,[5000093000]=201,[6490900000]=203,[3940746000]=202,[5880319000]=203,[7150763000]=206,[3210426000]=206,[5850695000]=203,[5040330000]=203,[5040464000]=203,[6430513000]=203,[4850844000]=206,[6420386000]=204,[7540224000]=202,[5510459000]=203,[6560215000]=201,[5580732000]=206,[6530189000]=201,[7550532000]=205,[6900632000]=203,[3550565000]=203,[3690595000]=203,[5730735000]=206,
[3230630000]=203,[4410299000]=202,[6490448000]=203,[6470874000]=203,[4220746000]=203,[6510796000]=206,[3560317000]=206,[6380146000]=202,[4010222000]=202,[6580533000]=202,[4720881000]=203,[5440317000]=202,[4520541000]=203,[4630823000]=206,[3620798000]=202,[7960244000]=203,[3780114000]=203,[6140122000]=203,[4720526000]=202,[3470105000]=203,[3400147000]=206,[3240821000]=206,[3420381000]=202,[7730290000]=202,[4850295000]=203,[3420515000]=203,[3470085000]=206,[2970801000]=206,
[7780195000]=203,[4600576000]=202,[2990566000]=203,[4000725000]=202,[5490795000]=206,[4640632000]=202,[3040605000]=203,[7500182000]=206,[3220155000]=206,[3120660000]=206,[6580607000]=203,[5250925000]=202,[5450317000]=204,[6650421000]=203,[2790742000]=206,[7260245000]=201,[4540246000]=204,[3250821000]=206,[4820698000]=203,[6050885000]=203,[6230244000]=202,[7220571000]=202,[3870169000]=203,[6250602000]=203,[4740556000]=203,[7510470000]=203,[3540318000]=202,[5950107000]=202,
[3500520000]=203,[7520108000]=206,[3940164000]=206,[3180518000]=206,[3070102000]=206,[3050605000]=203,[3850910000]=206,[4560775000]=202,[4010437000]=203,[5460317000]=202,[4020554000]=203,[3060511000]=203,[5440207000]=202,[7630705000]=203,[4230656000]=202,[4080978000]=203,[5050659000]=202,[5960452000]=203,[3670593000]=203,[3860136000]=203,[7060582000]=203,[5040465000]=203,[4750556000]=203,[5080856000]=206,[3290616000]=206,[5940131000]=201,[3670094000]=206,[6790217000]=201,
[5840693000]=203,[6150692000]=202,[4590731000]=202,[5720820000]=203,[6470875000]=203,[7340334000]=201,[2940712000]=203,[3210588000]=206,[3960107000]=206,[3030080000]=206,[4820789000]=206,[7710365000]=203,[5300241000]=203,[4010223000]=204,[4580651000]=203,[5040807000]=203,[4710430000]=203,[7730579000]=202,[5820744000]=203,[4340838000]=202,[4650177000]=203,[6630831000]=203,[7270413000]=203,[2950712000]=203,[6240603000]=203,[5420446000]=203,[3840911000]=206,[4090486000]=203,
[6380144000]=202,[4680344000]=203,[3090367000]=202,[4010679000]=202,[6790844000]=206,[6430384000]=202,[4890925000]=203,[7990201000]=206,[6160766000]=202,[5920906000]=203,[6480691000]=203,[5000058000]=203,[7660752000]=206,[3210210000]=206,[7890361000]=203,[4530244000]=203,[5970208000]=203,[5480840000]=202,[4940743000]=206,[4770764000]=206,[3940165000]=206,[4230744000]=203,[7190804000]=203,[7120454000]=203,[2860584000]=206,[5360287000]=201,[7540534000]=203,[4000723000]=202,
[4020555000]=203,[3870465000]=206,[6090510000]=203,[6140693000]=202,[3040603000]=203,[3940748000]=204,[8080343000]=202,[4120164000]=206,[6620470000]=203,[6460876000]=204,[3500806000]=206,[6790774000]=203,[3550319000]=202,[5940276000]=201,[4950743000]=206,[3330080000]=206,[2720581000]=206,[7540226000]=202,[6970257000]=201,[3890401000]=203,[3610867000]=206,[2840568000]=206,[8080169000]=202,[7260491000]=201,[7550534000]=203,[7410370000]=203,[6420914000]=202,[7450570000]=203,
[7820266000]=206,[5490743000]=206,[4840843000]=206,[3290530000]=206,[2810542000]=206,[5880080000]=201,[3850382000]=202,[7210633000]=202,[3950748000]=202,[6380436000]=203,[6530382000]=201,[3090736000]=202,[3870683000]=203,[5970453000]=204,[7340335000]=201,[2480825000]=206,[3540564000]=203,[7520287000]=206,[7500321000]=202,[7710366000]=204,[7270243000]=201,[4720883000]=204,[7690323000]=203,[7550226000]=202,[7330121000]=206,[3480167000]=206,[2850568000]=206,[4070303000]=202,
[5820745000]=203,[6090822000]=203,[3620924000]=206,[3590372000]=206,[4670345000]=203,[6420385000]=202,[3550564000]=203,[7430199000]=203,[5410876000]=203,[5940109000]=202,[3040741000]=206,[3710071000]=203,[6230477000]=203,[7180805000]=203,[2850585000]=206,[5630080000]=202,[7520140000]=206,[6790845000]=206,[5030822000]=206,[6930339000]=202,[6570214000]=201,[4110165000]=206,[3680159000]=206,[6950161000]=202,[6230246000]=202,[4980830000]=203,[7440601000]=203,[5280052000]=202,
[2720786000]=206,[4080484000]=203,[7330242000]=206,[5740734000]=206,[8120373000]=202,[5130900000]=203,[4530245000]=203,[4770765000]=206,[3050741000]=206,[4380155000]=203,[4580619000]=203,[7890543000]=203,[7780194000]=203,[7120914000]=203,[5730798000]=202,[6160201000]=201,[7440571000]=203,[2920081000]=203,
}
-- formato compacto das outras zonas: CC.OreZones[uiMapID][idGatherMate] = "xxxyyy xxxyyy ..." (décimos de %)
CC.OreZones = CC.OreZones or {}
CC.OreZones[1413] = {[202]="368158 368316 371169 376149 380129 380169 383118 384251 385125 385144 389108 395236 398121 398194 400206 401221 404803 406455 407935 408449 408792 412814 412815 416297 417181 421778 425832 426780 427137 427411 427420 427860 428400 476861 474687 472120 464400 525526 435746 574060 437121 543173 465389 515547 611515 485485 595492 505581 592087 492688 475840 642494 453223 487823 436768 479160 578186 535552 578363 479848 554430 465154 485715 622510 487804 595244 538191 559433 452687 642495 596030 492866 480667 474859 438275 571436 446421 486495 434746 473399 465155 486148 464389 631508 514547 440266 603037 461449 430431 575136 471841 431525 622551 491158 534552 571889 430982 578162 594244 464128 547072 449251 449225 439783 517482 516513 561269 447235 487833 445513 487879 555173 501119 526519 451544 517581 435842 471306 461864 583271 475687 489641 575060 596086 554421 554277 451545 497486 515526 509574 435136 611514 485484 472853 473809 462376 482865 431548 560040 570255 497978 554173 509116 535544 452122 434842 449503 514525",[204]="380260 398122 399206 400414 404804 407457 409786 427421 428401 433834 471853 480850 596037 487832 461450 641495 471305 489640 621551 561270 512579 560085 543172 575061",}
CC.OreZones[1416] = {[202]="114811 115811 120864 120865 127523 132827 138890 145939 146904 146905 183458 246267 271847 284674 284675 285671 291814 291815 306684 306685 308764 308765 332798 334872 335872",[203]="272512 279562 296660 317534 317535 326614 326615 327887 330399 331801 333472 333944 336552 352894 358821 367672 371682 373661 376609 378660 382679 383672 384104 384107 385106 386374 386375 404307 404387 405386 410151 411727 414524 415524 418501 419249 427444 428445 541460 471161 608284 519582 671518 513483 512419 455286 663415 490456 532493 512471 506272 511457 605566 442383 528448 456576 470338 479322 490447 587243 511485 504185 486328 852566 604567 513441 487344 460392 515508 567297 528465 473645 811682 634491 633551 476345 499437 752547 635496 663414 445152 524472 545201 444151 544200 461660 607286 776533 528941 512879 486658 883512 505185 443842 437508 444845 504184 644351 473322 636494 528464 769435 487345 476344 539467",[204]="284673 382677 383106 415523 604565 512420 471338",[206]="308565 309564 323651 332439 332882 354397 356396 370736 378325 379324 429347 460419 506455 527369 541464 536503 495445 482686 494320 536505 546492 502871 522462 550813 551816 460851 506454 502433 515416 495320 541465 495444 514415 483344 552407 495892 483346 539454 475663 479327 537487",[205]="323652 330398 371735 381678 404386 502432 504183 512473 505186 635492 460420 777534 536504 443152 852565",}
CC.OreZones[1417] = {[206]="156675 161643 161707 175717 186714 186715 216753 218918 222854 223855 224744 225744 225745 247715 256906 257853 257904 259703 269878 318701 374634 375634 375635 684794 839354 691821 684795 839355 493704 689792 874309 687795 861318 846310 504804 855327 852302 846612 465713 835317 842330 672664 673666 493707 835639 847288 464713 503805 834317 677806 854328 495706",[202]="172478 172528 172974 184562 185561 206799 207394 207396 223437 224876 236545 237544 238295 238623 239294 284324 284325 284666 285324 285325 285666 311443 311905 314618 334598 336598 342485 343233 343235 354658 362544 362546 379688 391585 392584 396730 401489 401987 407604 407605 414409 415408 475525 628710 474524 585343 714667 482644 482415 514363 474525 621666 482645 723600 584343 512741 531934 725599 513365 531451 482413 586691",[204]="172525 193335 206393 212828 224437 238294 247365 264303 272186 309441 313618 328429 330464 331444 334597 336597 340844 342232 343214 363544 379346 387433 392585 397731 414410 415409 622666 573713 771287 702782 541779 478715 555734 722519 479358 544819 861312 708494 699674 667818 693277 643702 708495 536714 574470 851308 775436 513364 634739 666740 715667 703573 709309 737636 774436",[203]="182894 183895 192334 192335 192697 192838 192932 213828 214878 215878 226899 239854 240855 246364 246365 247752 247927 263303 263305 271184 271186 284880 302893 303440 307182 307324 307325 307418 308381 314457 315923 316462 316937 319227 320466 326927 327430 327454 327888 328879 330465 331443 332915 333464 340418 340447 341674 341675 343213 345214 345215 349619 360255 361254 361521 380705 381344 381345 382232 382484 386431 407575 408282 411763 411765 417314 417315 555732 659263 682751 633739 616439 575468 774882 693562 703574 726669 699737 865304 605740 827332 645349 545819 616315 542807 654654 678764 839289 791364 539769 709494 537713 723520 766652 845641 733591 845307 771288 823358 503480 696824 604739 678817 527767 694801 661812 547647 554732 767327 678765 861311 707524 791365 709495 478356 836324 434314 696825 435316 741476 845341 535750 701782 692569 510776 555735 740966 842277 844307 505479 836325 653753 797895 797430 544820 535797 667740 860298 534802 615880 774434 667819 738636 702576 434637 643349 844341 534750 767323 548789 573711 653656 545489 661815 558762 706525 698674 536715 699676 574471 774435 856685 434317 775437 547644 856338 695800 692277 542779 544488 835653 708713 674696 554736 708307 790734 616314 570766 678789 617650 529330",[205]="191933 193839 271185 307181 308325 320228 328428 330931 331464 331465 343429 344213 350618 380344 408283 723519 774437 547646 767326 668739 555733 550816 701781 605741 709305 537714 661813 707525 857338 873309 535752 673667 617439 697823 433315 529329 573712 633738 734591 699736",[208]="318702 684796 851301 847308 693823",[218]="832334 838313 832335 872632 873314 840620 873315 858641 830668 831683 854608 845323 858308 856324 840301 850340 856325 855297 851696 857655 854296",}
CC.OreZones[1418] = {[206]="039803 041805 061775 062773 064904 064905 065904 065905 068955 069953 074734 074735 075733 075735 076896 078883 078885 082959 092653 092655 094882 095882 101896 101927 114777 117779 122350 143399 143807 145399 149921 151814 151815 151859 152379 157658 158328 160653 163879 207823 238664 238665 316724 317728 354391 354788 356390 420788 422822 780485 434739 515528 829597 613641 761661 788554 688512 785461 836398 839900 514529 761665 838331 453846 784904 806654 826448 838549 562876 797335 783439 630561 788555 785931 640686 723347 806658 779973 722696 780484 725347 784463 728611 562874 560821 797333 718671 435742",[205]="062772 066905 068954 082958 107554 117777 122351 148488 150818 151923 152858 158659 202644 252783 307531 320763 322441 355389 367756 376475 408513 412656 420789 424778 828597 653430 523168 630560 588460 525171 568760 780486 509775 450763 541134 457547 839331 561210 797332 727611 806655 454847 688511 616737",[203]="074914 074915 075872 075916 076875 078938 089905 090902 107555 108554 128590 148344 148484 148487 148728 149345 149545 151544 153355 154714 164344 164345 164712 165346 181702 184747 186746 201615 201647 202612 202643 224732 224739 225732 237611 237615 249714 249715 253784 253785 267668 288604 288606 308533 320764 321765 322442 342520 342529 357542 367754 368755 374477 375478 376474 407512 407515 414654 414655 415654 416655 422778 424592 425590 425780 452765 635639 492581 523359 561209 594509 525168 569760 594248 445493 653431 493585 542134 452763 521461 633634 653877 443494 587458 525360 616736 521944 521465 457548 595249 646722 542135 511776 443495 634635 511773 524167",[208]="075734 078886 092654 094880 144400 152921 158329 162884 779971 761664 826447 562875 560822 514530 718670 828599 453847 838332 433742 640687 839547 779485",[204]="107553 148345 201612 238612 247716 248714 254780 288605 321764 343517 408512 424591 457546 634636 524168 524360 493583 560208 589459",}
CC.OreZones[1419] = {[208]="417152 648502 695308 510334 617315 645411 494478 673318 629366 631581 680289 691303",[206]="427429 628367 451509 623023 585329 641041 726079 730052 585405 651646 650323 696307 681581 584404 634509 634250 509575 559445 584406 508574 471167 639091 667318 555069 691104 612191 545158 590017 544107 720025 667111 559895 499274 616042 489350 545049 639184 472337 435633 498558 647413 585404 635250 586666 559444 628742 696630 545105 435306 681288 576130 436618 563064 576267 646838 613095 691105 554069 434307 630580 612094 500437 581478 544158 499275",[205]="435309 581477 585328 488349 646414 508577 667319",}
CC.OreZones[1422] = {[206]="298657 306714 307715 330672 330746 331587 336536 342516 348796 354684 354685 381674 381675 384828 385828 399733 402487 411653 412655 424470 425470 497691 446624 492638 441791 552804 531768 555678 490762 447626 511702 511743 534711 552805 480798",[205]="330673 510742 531767 556678 534713",[208]="331588 410655 485206 618332 479797 555679 612618 511742 652605 552806 518580 546363 533712",}
CC.OreZones[1423] = {[206]="107713 107715 114550 115551 172607 174772 175772 187554 187556 211670 266690 318763 336673 373689 396810",[205]="108713 211672 267689 336672",[208]="648156 502580 699734 502227 755361 812731 707523 476384 467741",}
CC.OreZones[1424] = {[203]="157803 160849 376260 394264 394266 395264 395265 395536 418313 418315 428334 428335 451306 723754 905394 727740 695805 489535 488264 444275 852421 740707 866354 664036 723755 703663 665036 741734 451304 710839 451619 432262 463318 641766 488265 438301 455270 440314 754728 866355 432534 460259 755728 886310 886377 669830 876450 741735 453271 830321 904393 694804 445280 439285 695804 440315 876903 444274 432277 800309",[202]="269581 275576 278562 282571 285572 287560 292535 296550 301564 301565 304531 307581 313568 314540 318517 320531 322554 322555 324658 325657 326271 363283 379251 389644 390646 401314 401315 402630 409635 410634 579120 451621 704407 647237 435347 509295 630094 509610 534165 684764 680085 676622 682654 569086 534135 535319 700385 433693 646154 671044 698858 705404 758230 619697 628075 572615 700382 723182 646419 647114 639518 534283 594134 685376 619694 644259 595134 682655 539587 650968 646155 535166 787619 664700 671045 569084 646115 698427 648272 582570 631196 685752 668304 721331 623121 448339 594135 699293 666700 628073 707328 508294 630096 722666 788281 724364 595135 550498 549237 700779 510592 653640 539280 705406 534164 679168 534134 645257 546198 712572 652319 684378 535164 612731 666148 668305 681084 571614 650477 641553 535134 718162 729712 666098 434347",[204]="283571 314541 323657 325658 410633 549238 668303 448338 533136 640518 679083 612730 684377 647115 713571 450620 451305 667700 629073 579119 509294 789281 596135 650480 700384 758229 653319 583571 630097",[205]="395266 428306 741736 703662 462317 453270 906393",[206]="425323 425325 428304 428305 428624 455316 433289 442260 454314 447246 454315",}
CC.OreZones[1425] = {[204]="213587 356424 390499 441434 628593",[203]="213588 243504 243507 244682 245683 281588 356871 357423 390498 441878 524596 628591 440434 433694 440435 525598 432695",[208]="233599 301551 334659 356747 375682 399438 411593 425417 497653 634438 470335 581495 655413 795740 567355 787481 678381 746746 567684 559542 725618 573445 460691 567430 680556 508693 652523 450396 450788 655834 585416 555447 500481",[206]="234599 254631 255631 257657 273690 275691 300682 302550 303709 305709 307744 308746 311608 312595 313593 314424 314425 334658 334761 335411 335658 335761 340641 356748 367667 374683 375683 399437 399904 406660 411595 412593 424416 425414 425416 425441 567354 773594 722523 579398 571735 680557 744665 648153 596434 679554 671623 739874 510603 683198 469687 807425 474706 586276 585417 744662 555448 582495 450394 623726 543545 673144 606345 808854 449793 650525 635435 689723 687345 658694 572414 595894 568884 752570 518652 460690 569435 579198 829504 694645 650522 797636 644222 739875 696122 673302 643745 470336 726664 463770 486848 679381 685748 794741 500982 464378 646155 576407 594436 508692 648312 450395 475707 673145 795741 601411 542543 595436 658695 487855 642364 625643 610831 509605 567356 722525 773596 829505 787482 623724 826814 684749 746747 699273 498655 726665 607343 450801 637168 497652 571734 797634 608688 634437 607963 470334 807424 484421 683770 581494 499481 607578 642365 641650 560543 567424 573446 589231 826815 635434 651832 486421 687344 693644 567431",[205]="243506 246683 255630 303708 313424 336761 355750 391499 601413 751570 439434 497654 572736 525597 700272 565356 568436 644223 626643 651523 787479 586275 542544 647156 684770",}
CC.OreZones[1427] = {[206]="169419 179346 179375 179724 180373 204744 205744 205745 214364 217364 218365 251758 252379 298492 298495 303659 305659 312389 313789 316389 368779 376708 378462 380924 390513 391515 392250 393564 393565 396563 404391 405392 424289 424374 425288 425374 425375 425671 574685 611426 569415 504362 494758 607259 552513 641635 505726 570816 485421 576684 640599 487514 521496 560304 550515 487516 499335 574684 465479 496761 569414 678323 468438 557610 678325 641634 464480 642822 522494 569814 557305 522990 479249 484421 576685 437658 499334 608515 732731 611424 568830 505363",[205]="206744 251379 368780 392251 395564 406392 424373 425287 465481 567412 642600 577684",[208]="206746 216795 251378 304659 312391 367780 385632 436659 523495 569413",[203]="646496 643491 662758 681755 559767 647494 660377 680751 644495",[204]="558766",}
CC.OreZones[1428] = {[208]="206428 270640 299706 622548 749560 859613 576379 721641 810448 792255 660215 487627 491436 776422 473595 644291",[206]="254700 255700 832395 816466 767475 765442 455533 715391 872258 810441 832392 558675 791255 847489 589453 552335 551332 766955 930904 791252 789879 836462 714392 621623 930519 873530 766473 800354 792517 817464 804407 453535 762632 800713 566594 930369 860745 696632 860370 455535 764441 454532 588455 858612 801355 792441 557674 522532 813399 566595 813808 777422",[205]="859369 558676 569593 551333 835460 765441 873260 847488",}
CC.OreZones[1434] = {[203]="246553 252524 252526 258154 258155 258318 263179 270101 272162 273079 274136 275136 276179 287409 287823 288070 288156 293154 294601 298120 298688 299523 300371 301177 304076 305076 313138 313283 313653 314094 314096 320176 321124 321125 321277 321656 328682 331425 336619 343141 343666 348617 348641 351564 351565 354346 355345 355643 358589 363582 365538 367619 369639 370564 370565 376355 376715 377354 380567 382575 393360 398456 404438 407572 413424 413425 414142 414438 414578 415143 415438 416414 416415 416429 419370 423461 423470 424485 425956 428100 428484 499304 512264 464075 477055 484070 510365 529280 497154 485070 465075 511583 467058 486127 450384 437461 442490 509269 434137 464086 482105 496135 431493 500285 499339 490080 528563 438475 473205 450385 515275 462171 470226 506150 476382 502275 497072 492090 489064 520264 510548 497357 510250 469468 477054 503272 501574 496056 515554 430458 461065 483083 479285 472203 519265 511314 446260 508278 473069 498207 473421",[205]="252525 270102 272079 299121 300177 305153 313095 343665 347413 348640 381490 407571 417429 438494 512265 430490 486054 434138 504279",[206]="253618 256603 264627 265626 273817 276630 277613 277641 294804 294805 295804 299414 299415 306396 314381 322458 324750 325750 336418 347414 347726 364687 365687 372494 372495 381491 381988 383499 385611 386801 387828 388522 395817 396494 396495 396994 402853 406519 419478 428456 429490 524281 495064 486053 466889 444392 433425 480132 494065 466451 454454 434466 487416 480066 498085 504040 453455 467867 522267 444481 492057 515584 433484 515286 467432 527283 522539 486471 435467 433424",[208]="256604 276631 385612 529275",[204]="263180 314095 343143 344129 364582 366538 369129 375138 379079 382576 414439 424084 428099 455265 461083 473204 469226 501282 482106 451386 468057 442489",[202]="331065 332064 344064 345064 363069 363146 370129 376138 378079 378161 388139 398066 423084 424085 434247 435113 455132 434114 449128 434115 435115",}
CC.OreZones[1435] = {[203]="054310 055310 060514 060515 071348 103661 105584 105658 107586 130691 133293 148343 149345 158424 158425 177577 177652 183364 183365 214576 216576 217574 235353 236659 278653 278655 289434 289435 301629 388283 388285 578655 664786 760895 664864 718885 665863 721071 665788 646732 689816 719884 762892 520274 610190 635876 577654 616804 644731 616805",[204]="055309 130690 689817",[205]="060513 105582 150346 176577 316284 356292 644734 658099 611831",[206]="212357 212714 315284 315285 356291 356582 357295 655820 659493 619866 693613 609832 430272 641793 623845 747597 653819 659100 650575 645909 642871 487265 632897 622844",[208]="622842",}
CC.OreZones[1437] = {[202]="325475 326443 326472 333512 341304 342152 360454 360455 363163 364486 365487 365974 367244 377433 392185 393184 679375 541621 629777 680748 687432 453959 638787 534669 659677 615799 666622 554780 693648 540576 484433 694331 471626 600742 491611 475599 498628 692316 436225 676563 505584 659339 703319 511611 652348 459650 679374 497579 666665 661395 695351 693310 665664 678695 458601 660394 504585 485603 486630 469615 542588 485431 712455 535671 694352 533556 711454 541761 695331 531628 486449 473431 684332 575756 666747 646762 436224 457643 515631 651751 698516 454477 574757 518503 491588 509593 559587 507626 517465 474599",[204]="367243 377868 497580 666620 457601 533559 678319 472431 683332 687431 516465 469617 704319 652347 676564",[203]="382454 382455 382913 418462 494523 697578 650308 615486 642266 615240 688276 673611 643541 673304 630253 686311 690297 704283 495523 486502 703306 695340 605426 614240 694341 673305 690285 705283 697289 673283 678320 711299 605212 531521",[219]="499584 516614 484601 483624 476635 479594 506622 502601 463621 466630 499585 467646 467622 493610 516615 461610 458603 476634 508627",[205]="706283 650309",}
CC.OreZones[1440] = {[202]="056146 080136 082155 096238 103129 116270 150446 164311 165311 174398 175398 177355 181472 183174 203420 209300 209599 225614 226407 229276 229362 229732 234339 247424 253221 259142 261180 262539 266306 287346 299414 302197 302399 303297 307697 308554 308555 314651 331359 336280 347654 347655 352683 354371 364721 382308 396339 397323 404410 407313 409363 412354 414409 418332 419375 423364 423365 912509 853775 800671 741515 521704 485626 491715 507443 839789 826769 885694 928556 852689 912664 430339 844738 544535 551684 550614 673647 521732 787823 522705 647684 546562 550685 549615 469491 936505 705583 845739 519767 497528 906610 451697 741514 854774 491714 450443 805629 542534 814801 471458 760473 796732 462427",[204]="181473 226408 337279 485628 545563 839788 716849 850789",[203]="664782 791633 675662 552398 677685 851789 738804 799705 747574 644516 645516 649763 707514 622485 932565 627648 848767 580432 724510 814779 909685 583311 665783 815779 753694 902764 612803 698738 532468 646473 812733 869692 772522 853743 689583 654632 889791 756764 804809 907636 631427 725571 716848 784801 646735 851714 914494 785801 677684 781648 626603 737458 644555 646990 831773 822648 799704 756765 714531 704815 713652 633863 609380 754528 828801 932564 660833 658599 708600 914495",[205]="823649 675663 850714 791632 798704",}
CC.OreZones[1441] = {[206]="096350 108399 110646 111321 117370 140397 140802 178423 417319 421635 422334 423335 447324 437310 432332",[205]="102328 107383 121332 126253 152402 156311 159189 208378 211335 263538 268554 268560 281280 288491 302457 343533 344536 352287 381373 402509 537462 865843 554513 669605 684779 763937 594581 700920 679520 482402",[203]="102329 102664 104309 104363 104411 104788 105309 105412 105824 106383 117769 118381 121331 126254 126255 130347 132114 132115 132370 132504 147343 153402 153814 156310 158188 166410 181360 208379 210335 212334 218412 219827 238225 238447 238694 239224 239245 240244 258526 258553 263537 264470 265471 266534 267573 268561 272524 272545 273514 273539 276292 276596 281565 282281 288492 288994 289509 301460 302921 330513 343534 343535 345274 345552 346275 352579 353287 364506 370544 370545 380374 380375 386327 401509 416329 422349 424335 424397 425335 425396 426324 427311 801634 483402 594582 865846 448364 864843 669607 436327 440601 555512 620479 894769 684778 775618 777641 538463 443336 451391 448365 753510 595583 590494 865844 659517 678519 800636 840874 889624 895770 442364 698692 685779 833531 444377 430347 797902 638590 445377 699920 590495 839875 433330 771872 554511 889625 502571 442365 798611 763938 785621 538934 538465",[202]="112215 137151 137306 145255 146254 177382 177780 180328 180565 181228 181676 195522 196260 214260 215260 231388 246290 246605 263399 264802 273490 274419 274943 275418 312506 321464 321467 322936 343449 344903 346260 352508 358334 359336 363307 363643 370484 370485 371304 379512 382553 385519 391682 392338 403388 403789 405411 411548 412419 414845 417367 424362 424586 425588 505939 498857 886807 553495 506949 463836 499425 630533 629607 646499 574574 519427 541445 561976 886724 628457 601953 560960 481588 660493 583519 633490 441394 860564 808902 506465 473423 474587 797503 552494 575572 671632 885726 631535 499424 441395 540444 892681 561479 601469 499853 861565 541903 441794 463410 661987 506463",[204]="137150 146253 156312 180559 181327 322464 330514 345273 347260 363506 412418 647499 771871 892680 441364 886806 541444 474424",[210]="663863 653869 644858 693829 694850 649845 637865 645857 691869",[207]="645858 649844 637864 691868 656857",[209]="690869",}
CC.OreZones[1442] = {[206]="259709 268671 271632 290738 298663 301599 327589 336758 349667 354469 355468 360613 363762 376730 378691 380652",[203]="275714 286621 302140 302281 311643 318751 341054 346144 353752 354091 354190 374699 375698 388210 402192",[204]="279686 348651 356208 726612 542419 802846 723517",[202]="280686 298647 303120 326621 327192 345112 345143 348652 351172 356207 358521 381532 384210 402177 407090 411135 411271 418070 504386 517441 732598 538392 549443 723518 640386 444459 589909 616935 765444 504773 666596 448186 761486 443151 722617 470399 709858 455253 443349 596891 614909 602918 469213 730626 492355 483371 445459 529359 469800 616934 593918 443322 516332 726613 742897 719609 765445 739607 600900 574901 454251 542420 724598 725873 493307 492354 731591 455515 574905 802845 753941 678396 537783",[208]="364763",[205]="387210",}
CC.OreZones[1444] = {[206]="254731 259673 260688 262679 263712 265694 267684 272695 275679 278693 280709 286702 369136 377204 377205 377414 387498 388248 394087 395086 422162 719530 606657 574469 516589 535476 514603 442256 533319 522614 730564 557329 546319 522615 730565 692622 575469 541730 502584 693560 649520 502585 515603 508306 540324 540325 554336 594742 590558 545334 534476 532602 528607 758558 544341 525588 515249 443512",[205]="274679 526577 518569",[208]="279684 541325",[211]="769629 718638",[203]="528593 678437 613580 541557 531562 751326 526576 811386 803474 803949 540646 518570 509588 673459 706356 520581 552560 685390 743289 543501",[210]="766667 736640 726645 789628 736624 773657 740646",[207]="778652 785630 769616 767666 776633 792653 776655 772628",[204]="673460",}
CC.OreZones[1445] = {[203]="303217 311658 312225 313204 314217 315217 317657 325222 325232 332500 333449 336724 367210 373124 373125 374646 375646 375682 378668 384685 385671 387660 399273 399275 411131 585480 483142 481345 473451 634189 536150 465158 446291 546357 517399 620181 505472 558194 456407 633069 599084 599085 463331 598225 558389 483269 568160 559195 491394 546465",[206]="305203 308224 311210 318215 364694 364695 365695 368687 371672 374744 375744 376678 378670 378685 381695 388676 398749 408778 420822 526854 497841 443823 581756 577800 572717 546688 553839",[205]="312657 387661 443824 491392",[204]="313659 383683 523496 506472 472451",[202]="346201 356138 417093 555526 580205 542509 522497 544594 544595 524621 545595 493451 525621 508172 508346 554526 580413",[208]="371671",}
CC.OreZones[1446] = {[208]="282535 282722 308634 334375 337460 342325 382272 414579 416570 625573 506794 472237 478784 578748 498788 600632",[206]="282744 282745 283534 283535 283621 283723 288707 288747 289771 297477 297688 302788 309634 309635 319484 319668 320458 320791 330443 331428 332864 333457 334376 334416 334479 335466 335948 336460 342324 342326 343268 344403 344778 345403 345779 347802 350423 351849 353433 367333 367705 369572 370282 370513 370621 382273 382775 383774 399686 400337 407789 412761 413545 414544 414580 417571 479784 560714 578719 439259 472238 438776 552759 576704 637625 719471 675319 478785 547774 542245 466611 598538 718942 631591 601632 470562 497788 466297 592678 568696 560715 536770 637624 619632 696528 625572 536722 542244 573687 486238 571683 624573 656586 507794 455550 584753 557777 555699 506795 574263 672554 536730 454551 574265 471481",[205]="311521 316461 332427 343267 369282 399337 466298 534347 535770 486237 600357 672553 486478 556777 626401 590325 523638",[203]="311522 350512 364479 376454 376455 376937 378404 378405 535348 562374 627823 584600 693435 721488 551612 705454 551564 618412 665423 653358 495669 666848 626804 600731 627400 590326 573385 737460 522638 534716 583300 710473 489711 710475 534348 591481 618705 589662 551265 535697 579627 600356 550264 705455 618328 494669",[204]="591482 534349 694435 495668 627401",}
CC.OreZones[1447] = {[206]="142744 154682 154714 155682 155714 155715 194609 195609 216617 308456 308916 327417 344396 345396 361735 366363 366365 367727 378857 387783 387785 418845 419844 421404 421405 606785 531906 598286 548749 847140 494599 614916 785231 542885 491914 881320 519205 570620 433177 705763 451454 645144 792315 682897 705223 548770 435531 611893 755317 606784 866195 571309 519411 703188 554827 838220 793313 679787 519204 604144 636194 820156 738125 770201 451629 704763 439749 603145 643868 627745 545492 874262",[208]="308455",[205]="420405 545491",}
CC.OreZones[1448] = {[206]="365626 366519 367560 368397 368958 372530 377516 379484 379612 382618 383547 387618 398810 401741 429442 574224 529304 442484 529305 442485 504798 495909 576214 581204 464431 576215 577191 524186 474923 481900 576445 457342 480947 556074 470724 431369 525186 597211 556153 475924 434182 584879 475925 576225 452665 449854 449855 557075",[205]="365627 479947 596212 476923",[208]="371530 389621 428842 595060 475922 631101 633246",}
CC.OreZones[1449] = {[208]="208423 284704 378812 379644 522650 502712 500133 435156 627182 513482 675137 572153 505710 677168 540467 491868 487665 539518 755330 522318",[206]="330492 330994 347210 347429 378644 378811 379647 409352 523650 574155 504712 717498 806419 434157 444885 788578 717244 436157 574153 436154 610660 717245 574321 601713 627382 627181 598701 575154 505711 443884 600349",[205]="378813 435158 626181 574154 610661 504711",[211]="467828 479872 482849 491801 450835",}
CC.OreZones[1451] = {[208]="158884 192469 231692 232758 249256 287227 313202 334914 403907 415666 633482 551464",[205]="176786 260159 269721 627122",[211]="201696 205643 212508 287556 318664 322633 326683 344627 359651 364603 388162 397130 403548 404273 424272 662816 456322 510275 533849 481229 454323 454159 504934 497246 604809 531891 663798 533988 455157 525957 464222 662846 497492 457291",}
CC.OreZones[1452] = {[206]="296471 309355 310354 314388 315388 325451 334366 335366 349443 370390 374353 375353 404364 404365 405444 405445 419437 428336 536364 448443 441378 464446 524246 478719 442759 550271 536365 479430 454349 477358",[208]="607540 590751 666282 680712 647297 700411 707748",}
-- ORE_ZONES_INSERT_HERE

------------------------------------------------------------------------
-- Dados de equipamento copiados do ForeverDungeonPrep (GearData.lua, timesaver.gg, 13.11.2026).
-- Formato igual ao de lá: [item] = {qualidade, nível pedido, ícone, nome em inglês, "", fontes...};
-- fonte = "tipo|lado|id|área|quem|quem em russo|onde" (tipo: d masmorra, q quest, v vendedor,
-- c profissão, n criatura). Por enquanto só Paladino Proteção da Horda, nível 30 a 60.
-- Pra outra spec/classe: copiar as linhas de P.GearPicks e os itens usados de lá.
------------------------------------------------------------------------
CC.GearItems = {
[1490]={2,38,"inv_jewelry_talisman_05","Guardian Talisman","","q|h|1445|1417|The Temple of Atal'Hakkar||The Temple of Atal'Hakkar"},
[3230]={3,22,"inv_bracer_07","Black Wolf Bracers","","d|b|4274|209|Fenrus the Devourer||Shadowfang Keep"},
[4724]={2,25,"inv_helmet_20","Humbert's Helm","","n|b|2345|267|Dun Garok Rifleman||Hillsbrad Foothills"},
[6414]={3,18,"inv_jewelry_ring_15","Seal of Sylvanas","","q|h|1014|209|Arugal Must Die||Shadowfang Keep"},
[6692]={3,30,"inv_axe_18","Pronged Reaver","","d|b|4421|491|Charlga Razorflank||Razorfen Kraul"},
[6694]={3,30,"inv_shield_02","Heart of Agamaggan","","d|b|4421|491|Charlga Razorflank||Razorfen Kraul"},
[6784]={2,30,"inv_gauntlets_04","Braced Handguards","","q|h|1366|405|Centaur Bounty||Desolace"},
[6911]={3,25,"inv_belt_25","Moss Cinch","","d|b|4829|719|Aku'mai||Blackfathom Deeps"},
[7726]={3,39,"inv_shield_05","Aegis of the Scarlet Commander","","d|b|3976|796|Scarlet Commander Mograine||Scarlet Monastery"},
[7888]={3,37,"inv_jewelry_necklace_02","Jarkal's Enhancing Necklace","","q|h|2341|1517|Necklace Recovery, Take 3||Uldaman"},
[7918]={2,40,"inv_shoulder_22","Heavy Mithril Shoulder","","c|b|9926|0|Blacksmithing||"},
[7921]={2,40,"inv_pants_03","Heavy Mithril Pants","","c|b|9933|0|Blacksmithing||"},
[7938]={3,40,"inv_gauntlets_29","Truesilver Gauntlets","","c|b|9954|0|Blacksmithing||"},
[9394]={3,40,"inv_helmet_25","Horned Viking Helmet","","d|b|6907|1337|Eric \"The Swift\"||Uldaman"},
[9588]={3,28,"inv_jewelry_ring_03","Nogg's Gold Ring","","q|h|2950|1637|Nogg's Ring Redo||Orgrimmar"},
[9646]={2,43,"inv_boots_plate_07","Gnomish Water Sinking Device","","q|b|836|47|Rescue OOX-09/HL!||The Hinterlands"},
[9662]={2,39,"inv_boots_plate_01","Rushridge Boots","","q|h|2903|357|The Battle Plans||Feralas"},
[10711]={3,33,"inv_jewelry_necklace_02","Dragon's Blood Necklace","","q|h|1048|796|Into The Scarlet Monastery||Scarlet Monastery"},
[10775]={3,40,"inv_chest_plate08","Carapace of Tuten'kash","","d|b|7355|722|Tuten'kash||Razorfen Downs"},
[10776]={3,37,"inv_misc_cape_17","Silky Spider Cape","","d|b|7355|722|Tuten'kash||Razorfen Downs"},
[11631]={3,47,"inv_shield_02","Stoneshell Guard","","d|b|9025|1585|Lord Roccor||Blackrock Depths"},
[11632]={3,47,"inv_shoulder_26","Earthslag Shoulders","","d|b|9025|1585|Lord Roccor||Blackrock Depths"},
[11633]={3,49,"inv_chest_plate02","Spiderfang Carapace","","d|b|9032|1584|Hedrum the Creeper||Blackrock Depths"},
[11703]={3,50,"inv_belt_16","Stonewall Girdle","","d|b|9028|1584|Grizzle||Blackrock Depths"},
[11755]={3,51,"inv_misc_bandage_14","Verek's Collar","","d|b|9042|1585|Verek||Blackrock Depths"},
[11784]={3,48,"inv_sword_23","Arbiter's Blade","","d|b|9041|1585|Warder Stilgiss||Blackrock Depths"},
[11824]={3,49,"inv_jewelry_ring_08","Cyclopean Band","","d|b|9030|1584|Ok'thor the Breaker||Blackrock Depths"},
[11910]={2,50,"inv_pants_04","Bejeweled Legguards","","q|b|4491|490|A Little Help From My Friends||Un'Goro Crater"},
[12406]={2,45,"inv_belt_30","Thorium Belt","","c|b|16643|0|Blacksmithing||"},
[12424]={2,47,"inv_belt_01","Imperial Plate Belt","","c|b|16647|0|Blacksmithing||"},
[12425]={2,49,"inv_bracer_19","Imperial Plate Bracers","","c|b|16649|0|Blacksmithing||"},
[12895]={4,57,"inv_chest_plate09","Breastplate of the Chromatic Flight","","q|b|5166|28|Breastplate of the Chromatic Flight||Western Plaguelands"},
[13213]={3,55,"inv_misc_gem_pearl_01","Smolderweb's Eye","","d|b|10596|1583|Mother Smolderweb||Blackrock Spire"},
[13392]={3,56,"inv_jewelry_ring_23","The Postmaster's Seal","","d|b|11143|2017|Postmaster Malown||Stratholme"},
[15200]={3,30,"inv_misc_monsterscales_15","Senior Sergeant's Insignia","","v|h|12799|1637|Sergeant Ba'sha||Orgrimmar"},
[16341]={3,45,"inv_misc_cape_07","Sergeant's Cloak","","v|h|12799|1637|Sergeant Ba'sha||Orgrimmar"},
[16729]={3,55,"inv_shoulder_10","Lightforge Spaulders","","d|b|10430|1583|The Beast||Blackrock Spire"},
[17688]={2,30,"inv_boots_plate_01","Jungle Boots","","q|b|338|33|The Green Hills of Stranglethorn||Stranglethorn Vale"},
[17711]={3,49,"inv_pants_04","Elemental Rockridge Leggings","","d|b|12201|2100|Princess Theradras||Maraudon"},
[17713]={3,49,"inv_jewelry_ring_17","Blackstone Ring","","d|b|12201|2100|Princess Theradras||Maraudon"},
[17719]={3,48,"inv_sword_14","Inventor's Focal Sword","","d|b|13601|2100|Tinkerer Gizlock||Maraudon"},
[17770]={2,41,"inv_gauntlets_30","Branchclaw Gauntlets","","q|h|7029|2100|Vyletongue Corruption||Maraudon"},
[17779]={2,41,"inv_shoulder_23","Hulkstone Pauldrons","","q|b|7028|2100|Twisted Evils||Maraudon"},
[18312]={3,54,"inv_chest_plate11","Energized Chestplate","","d|b|11492|2557|Alzzin the Wildshaper||Dire Maul"},
[18313]={3,53,"inv_helmet_19","Helm of Awareness","","d|b|11490|2557|Zevrim Thornhoof||Dire Maul"},
[18427]={3,30,"inv_misc_cape_07","Sergeant's Cloak","","v|h|12799|1637|Sergeant Ba'sha||Orgrimmar"},
[18692]={3,54,"inv_boots_plate_08","Death Knight Sabatons","","d|b|10433|2057|Marduk Blackpool||Scholomance"},
[20640]={2,40,"inv_helmet_20","Southsea Head Bucket","","q|b|8366|440|Southsea Shakedown||Tanaris"},
[22383]={4,59,"inv_sword_51","Sageblade","","c|b|27832|0|Blacksmithing||"},
[22433]={3,58,"inv_jewelry_ring_16","Don Mauricio's Band of Domination","","d|b|1853|2057|Darkmaster Gandling||Scholomance"},
[250583]={3,45,"inv_bracer_14","Warder's Wristguards","","c|b|1252332|0|Blacksmithing||"},
[250588]={2,49,"inv_gauntlets_29","Blessed Plate Gauntlet","","c|b|1252337|0|Blacksmithing||"},
[250591]={2,54,"inv_pants_plate_04","Blessed Plate Leggings","","c|b|1252340|0|Blacksmithing||"},
[250599]={4,56,"inv_helmet_22","Stalwart Helm","","c|b|1252348|0|Blacksmithing||"},
[251965]={2,24,"inv_bracer_16","Undead Knight's Bracers","","q|h|96986|16544|The Grave Knight||City of Dalaran"},
[273025]={3,26,"inv_boots_chain_08","Raptorclaw Greaves","","d|b|260325|16732|Shadetooth||Excavation Site: Wetlands"},
[273028]={3,28,"inv_shoulder_27","Reliquary Mantle","","d|b|260326|0|Relic Guardian||Excavation Site: Wetlands"},
[273035]={3,27,"inv_chest_chain_04","Mana-Warped Chain Shirt","","n|b|245999|0|Arcane Anomaly||Alterac Mountains"},
[274078]={2,22,"inv_jewelry_ring_26","Boar Signet","","q|b|1144|1717|Willix the Importer||Razorfen Kraul"},
[274161]={3,29,"inv_pants_10","Quillord Mail Leggings","","d|b|4420|491|Overlord Ramtusk||Razorfen Kraul"},
[274291]={3,31,"inv_helmet_16","Polished Skullcap","","d|b|4543|796|Bloodmage Thalnos||Scarlet Monastery"},
[274603]={3,35,"inv_weapon_shortblade_79","Dreadfrost Saber","","d|b|260042|0|Captain Dreadrise||The Drowned City"},
[274615]={3,35,"inv_elemental_primal_water","Heart of the Primeval","","d|b|263886|0|Primeval Elemental||The Drowned City"},
[274642]={3,43,"inv_jewelry_ring_25","Blood Ritual Ring","","d|b|7271|1176|Witch Doctor Zum'rah||Zul'Farrak"},
[275045]={3,36,"inv_misc_bone_05","Ogre Horn Ring","","q|h|95063|16591|Bloodmaster's Ring||Riverglades"},
[275736]={3,54,"inv_misc_horn_03","Horn of Ve'han","","q|b|93848|0|Work Well Done||Mount Hyjal"},
[275864]={3,45,"inv_shield_13","Putridus Wall","","d|b|12236|2100|Lord Vyletongue||Maraudon"},
[276733]={3,47,"inv_gauntlets_26","Grips of Control","","d|b|255391|0|Overseer Wrex||Alcaz Prison"},
[276737]={3,47,"inv_misc_cape_05","Cloak of the Tidemistress","","d|b|255997|0|Tidemistress Ca'zass||Alcaz Prison"},
[276742]={3,48,"inv_belt_12","Girdle of Extracted Answers","","d|b|256236|0|The Questioner||Alcaz Prison"},
[279262]={4,60,"inv_shield_1h_raidhyjalc60_d_01","Evergreen Shield","","c|b|1306536|0|Blacksmithing||"},
[279263]={4,60,"inv_boots_plate_02","Depleted Thorium Sabatons","","c|b|1306537|0|Blacksmithing||"},
[279269]={4,60,"inv_misc_cape_01","Fel Cape","","c|b|1306543|0|Tailoring||"},
[279886]={3,30,"inv_sword_40","Sacrificial Sword","","q|h|96078|33|A Tale Spun Around the Fire||Stranglethorn Vale"},
[280061]={3,55,"inv_bracer_08","Spike Crested Bracers","","d|b|247198|0|Bonesnout the Unbroken||Blackmaw Hold"},
[280063]={3,55,"inv_shield_13","Bloodfur Bulwark","","d|b|247195|0|Withermaw||Blackmaw Hold"},
[281634]={3,20,"inv_jewelry_ring_02","Field Researcher's Loop","","q|b|79536|1497|Greater Friend of the Library||"},
[287002]={3,35,"inv_pants_03","Risen Sentry's Links","","d|b|258792|0|Risen Sentry||The Drowned City"},
[287023]={3,48,"inv_bracer_16","Iron-Wrought Cuffs","","d|b|255262|0|Alcaz Chaplain||Alcaz Prison"},
}

CC.GearPicks = {
PALADIN = {
{ key = "holy" },
{ key = "protection",
["30h"]="4724,15200,273028,18427,273035,3230,6784,6911,274161,273025,6414,274078,0,0,6692,6694,0",
["35h"]="274291,15200,273028,18427,273035,251965,6784,6911,287002,273025,9588,281634,274615,0,274603,6694,0",
["40h"]="9394,10711,7918,10776,10775,0,7938,0,7921,17688,9588,281634,274615,0,279886,7726,0",
["45h"]="20640,7888,17779,16341,10775,250583,17770,12406,7921,9662,274642,275045,274615,0,279886,275864,0",
["50h"]="20640,7888,11632,276737,11633,287023,276733,276742,17711,9646,274642,11824,274615,1490,17719,11631,0",
["55h"]="18313,11755,16729,276737,18312,280061,276733,11703,11910,18692,17713,274642,274615,1490,11784,280063,0",
["60h"]="250599,275736,16729,279269,12895,12425,250588,12424,250591,279263,13392,22433,13213,274615,22383,279262,0",
},
{ key = "retribution" },
},
}

------------------------------------------------------------------------
-- Tradução automática do chat recebido (Grupo, Raide, Instância; Guilda e Sussurro são opcionais)
--   Cada lote vai pela faixa com kind "traduzir" (sem o contexto do jogo). O bridge traduz com o
--   Claude Haiku e mostra numa janela própria no PC ("Tradução do chat").
--   Só transmite com a faixa escondida, pra nunca cortar a faixa de uma pergunta (/cl).
--   Em luta com chefe/PvP o jogo pode entregar o texto lacrado (secreto): aí não dá pra traduzir.
--   /cl traduzir [on|off]   ·   /cl traduzir sussurros   ·   /cl traduzir guilda   (liga/desliga cada um)
--
-- E o contrário, pro que VOCÊ escreve: /en <texto em português> (ou /cl en <texto>).
--   Vai pela faixa com kind "en"; o bridge traduz pro inglês e copia pra área de transferência.
--   O addon não consegue receber a tradução nem digitar por você: quando o PC apitar,
--   é Enter, Ctrl+V, Enter no chat.
------------------------------------------------------------------------
do
  local CHANNELS = {
    CHAT_MSG_PARTY = "Grupo", CHAT_MSG_PARTY_LEADER = "Grupo",
    CHAT_MSG_RAID = "Raide", CHAT_MSG_RAID_LEADER = "Raide", CHAT_MSG_RAID_WARNING = "Aviso",
    CHAT_MSG_INSTANCE_CHAT = "Instância", CHAT_MSG_INSTANCE_CHAT_LEADER = "Instância",
    CHAT_MSG_GUILD = "Guilda", CHAT_MSG_OFFICER = "Oficial",
    CHAT_MSG_WHISPER = "Sussurro",
  }
  -- desligados até o jogador pedir (sussurro é conversa privada; guilda movimentada = muita chamada)
  local OPTIONAL = { CHAT_MSG_WHISPER = "translateWhispers", CHAT_MSG_GUILD = "translateGuild",
    CHAT_MSG_OFFICER = "translateGuild" }
  local DELAY = 0.3         -- espera pra juntar uma rajada de mensagens num lote só
  local RETRY = 0.25         -- faixa ocupada (pergunta ou lote anterior na tela): tenta de novo
  local MAX_PER_STRIP = 15   -- mensagens por faixa
  local MAX_PENDING = 60     -- fila cheia: descarta as mais velhas
  local MAX_TEXT = 255       -- bytes por mensagem
  local pending, scheduled, warnedSecret, reportedError = {}, false, false, false
  local priority = {}        -- faixas prontas que passam na frente do chat recebido (o seu /en)

  -- texto do chat -> texto simples (sem cor, link, ícone), numa linha, até MAX_TEXT bytes sem partir UTF-8
  local function clean(text)
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    text = text:gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|A.-|a", "")
    text = text:gsub("||", "|"):gsub("%c", " ")
    text = strtrim(text)
    if #text > MAX_TEXT then
      local cut = MAX_TEXT
      -- byte seguinte é continuação de um caractere UTF-8 (128-191): recua até o começo dele
      while cut > 0 and (text:byte(cut + 1) or 0) >= 128 and (text:byte(cut + 1) or 0) < 192 do cut = cut - 1 end
      text = text:sub(1, cut)
    end
    return text
  end

  local function shortName(sender)
    if type(sender) ~= "string" then return "?" end
    local ok, short = pcall(Ambiguate, sender, "short")
    if ok and type(short) == "string" and not isSecret(short) then return short end
    return sender:match("^[^-]+") or sender
  end

  local function stripShown()
    local strip = _G.ClaudeChatStrip
    return strip ~= nil and strip:IsShown()
  end

  local flush
  local function schedule(delay)
    if scheduled then return end
    scheduled = true
    C_Timer.After(delay, function()
      scheduled = false
      flush()
    end)
  end

  flush = function()
    if #priority == 0 and #pending == 0 then return end
    if stripShown() then schedule(RETRY); return end
    if #priority > 0 then
      pcall(CC.Transmit, table.remove(priority, 1))
    else
      local n = math.min(MAX_PER_STRIP, #pending)
      local lines, rest = {}, {}
      for i = 1, #pending do
        if i <= n then lines[#lines + 1] = pending[i] else rest[#rest + 1] = pending[i] end
      end
      pending = rest
      pcall(CC.Transmit, "traduzir\n" .. table.concat(lines, "\n") .. "\n\n[Contexto]\n")
    end
    if #priority > 0 or #pending > 0 then schedule(RETRY) end
  end

  local function sendEnglish(text)
    text = clean(text or "")
    if text == "" then
      CC.Say("uso: /en <o que você quer dizer>. A tradução em inglês vai pra área de transferência.")
      return
    end
    priority[#priority + 1] = "en\n" .. text .. "\n\n[Contexto]\n"
    CC.Say("traduzindo pro inglês... quando o inglês aparecer na janela do PC (com apito): Enter, Ctrl+V, Enter.")
    flush()
  end
  SLASH_CLAUDEEN1 = "/en"
  SlashCmdList.CLAUDEEN = function(msg)
    local ok, err = pcall(sendEnglish, msg)
    if not ok then CC.Say("|cffff4040erro no /en:|r " .. S(err):gsub("|", "||")) end
  end

  local function onChat(event, text, sender)
    if not ClaudeChatDB or ClaudeChatDB.translateOff then return end
    if OPTIONAL[event] and not ClaudeChatDB[OPTIONAL[event]] then return end
    if isSecret(text) or isSecret(sender) then
      if not warnedSecret then
        warnedSecret = true
        CC.Say("tradução pausada: o jogo está protegendo o chat agora (luta com chefe/PvP).")
      end
      return
    end
    warnedSecret = false
    if type(text) ~= "string" then return end
    local name = shortName(sender)
    if name == S(UnitName("player")) then return end
    text = clean(text)
    if text == "" or not text:find("[%a\128-\255]") then return end
    if #pending >= MAX_PENDING then table.remove(pending, 1) end
    pending[#pending + 1] = (CHANNELS[event] or "?") .. "\t" .. (name:gsub("%c", " ")) .. "\t" .. text
    schedule(DELAY)
  end

  local frame = CreateFrame("Frame")
  for event in pairs(CHANNELS) do pcall(frame.RegisterEvent, frame, event) end -- evento que não existe no Forever: ignora
  frame:SetScript("OnEvent", function(_, event, text, sender)
    local ok, err = pcall(onChat, event, text, sender)
    if not ok and not reportedError then
      reportedError = true
      CC.Say("|cffff4040erro na tradução do chat:|r " .. S(err):gsub("|", "||"))
    end
  end)

  local function status()
    if ClaudeChatDB.translateOff then
      return "tradução automática do chat DESLIGADA (/cl traduzir liga)."
    end
    return "tradução automática do chat ligada: Grupo, Raide, Instância"
      .. (ClaudeChatDB.translateGuild and ", Guilda" or "")
      .. (ClaudeChatDB.translateWhispers and ", Sussurros" or "")
      .. ". Aparece na janela do PC. /cl traduzir desliga; /cl traduzir guilda ou sussurros liga/desliga esses."
      .. " Pra falar em inglês: /en <texto>."
  end

  local prevSlash = SlashCmdList.CLAUDECHAT
  SlashCmdList.CLAUDECHAT = function(msg)
    local cmd = strtrim(msg or ""):lower()
    if cmd == "traduzir" then
      ClaudeChatDB.translateOff = not ClaudeChatDB.translateOff
      CC.Say(status())
    elseif cmd == "traduzir on" or cmd == "traduzir off" then
      ClaudeChatDB.translateOff = (cmd == "traduzir off")
      CC.Say(status())
    elseif cmd == "traduzir sussurros" then
      ClaudeChatDB.translateWhispers = not ClaudeChatDB.translateWhispers
      CC.Say(status())
    elseif cmd == "traduzir guilda" then
      ClaudeChatDB.translateGuild = not ClaudeChatDB.translateGuild
      CC.Say(status())
    elseif cmd == "en" or cmd:match("^en%s") then
      SlashCmdList.CLAUDEEN(strtrim(msg or ""):sub(3))
    else
      prevSlash(msg)
    end
  end

  local prevOnLoad = CC.OnLoad
  CC.OnLoad = function()
    if prevOnLoad then pcall(prevOnLoad) end
    CC.Say(status())
  end
end
