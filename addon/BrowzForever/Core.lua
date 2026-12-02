-- Browz Forever : noyau (guilde, nom complet, base de données, commandes)
local ADDON, BF = ...
_G.BrowzForever = BF

BF.VERSION = "0.21.1"
BF.GUILD_NAME = "Browz Forever"   -- l'addon ne fait rien en dehors de cette guilde

local function defaults()
  return {
    bank = nil,        -- dernière photo connue de la banque (scan local ou reçu de la guilde)
    logs = nil,        -- derniers journaux bruts lus au coffre (pont : envoyés au bot)
    outbox = {},       -- passages au coffre à transmettre au bot (lu par le client du pont)
    bridge = false,    -- ce PC fait le pont vers Discord
    items = {},        -- catalogue des objets vus : [id] = { n = nom, q = qualité, c = catégorie, i = icône }
    ui = {},
    requests = {},     -- demandes de retrait de la guilde : [id] = { who, t, items, why, status, by, upd… }
  }
end

function BF.Print(msg) print("|cffff9933[Browz]|r " .. tostring(msg)) end
function BF.Debug(msg) if BrowzForeverDB and BrowzForeverDB.debug then BF.Print("|cff888888" .. tostring(msg) .. "|r") end end

-- État de la guilde ------------------------------------------------------------
BF.active = false
BF.fullName = nil

local function findFullName()
  local myGUID = UnitGUID("player")
  local n = GetNumGuildMembers and GetNumGuildMembers() or 0
  for i = 1, n do
    local name, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, guid = GetGuildRosterInfo(i)
    if guid and guid == myGUID and name then return name end
  end
end

function BF.IsOfficer()
  if C_GuildInfo and C_GuildInfo.CanViewOfficerNote then return C_GuildInfo.CanViewOfficerNote() and true or false end
  return false
end

-- Qui a le droit de quoi (messages reçus des autres membres) ------------------------------------------
BF.OFFICER_RANKS = { ["Préz suprême"] = true, ["Ambazadeur"] = true }
local function bare(name) return (tostring(name or ""):gsub("%-.*$", "")) end
function BF.SameName(a, b) return a ~= nil and b ~= nil and bare(a) == bare(b) end
-- Barre de défilement verticale (à placer par l'appelant, à droite d'une liste qui défile aussi à la molette).
-- onScroll(offset) est appelé quand on la déplace ; bar:Sync(offset, max) la met à jour (cachée si max = 0).
function BF.ScrollBar(parent, onScroll)
  local sb = CreateFrame("Slider", nil, parent, "UIPanelScrollBarTemplate")
  sb.scrollStep = 1
  -- notre réaction AVANT toute valeur : celle du modèle cherche un cadre de défilement absent → erreur
  -- (seulement quand c'est le joueur qui la déplace : jamais pendant la création ni pendant Sync)
  sb.syncing = true
  sb:SetScript("OnValueChanged", function(self, v)
    if not self.syncing then onScroll(math.floor(v + 0.5)) end
  end)
  sb:SetMinMaxValues(0, 0); sb:SetValueStep(1); sb:SetObeyStepOnDrag(true); sb:SetValue(0)
  sb.syncing = false
  function sb:Sync(offset, max)
    max = math.max(0, max or 0)
    self.syncing = true
    self:SetMinMaxValues(0, max); self:SetValue(math.max(0, math.min(offset or 0, max)))
    self.syncing = false
    self:SetShown(max > 0)
  end
  sb:Hide()
  return sb
end

-- Ce personnage est-il dans la guilde ? (liste de guilde relue au plus une fois par minute ; vrai tant qu'elle est vide)
local guildSet, guildAt = {}, -100
function BF.InGuild(name)
  if GetTime() - guildAt > 60 then
    guildSet, guildAt = {}, GetTime()
    for i = 1, (GetNumGuildMembers and GetNumGuildMembers() or 0) do
      local n = GetGuildRosterInfo(i)
      if n then guildSet[bare(n)] = true end
    end
  end
  return next(guildSet) == nil or guildSet[bare(name)] == true
end
local ranks, ranksAt = {}, -100
function BF.RankOf(name)
  if GetTime() - ranksAt > 30 then
    ranks, ranksAt = {}, GetTime()
    for i = 1, (GetNumGuildMembers and GetNumGuildMembers() or 0) do
      local n, rankName, rankIndex = GetGuildRosterInfo(i)
      if n then ranks[bare(n)] = { name = rankName, index = rankIndex } end
    end
  end
  return ranks[bare(name)]
end
-- officier d'après son grade dans la liste de guilde (pour MOI : C_GuildInfo, plus fiable)
function BF.IsOfficerName(name)
  if BF.SameName(name, BF.MyName()) then return BF.IsOfficer() end
  local r = BF.RankOf(name)
  return r ~= nil and (r.index == 0 or BF.OFFICER_RANKS[r.name] == true)
end
-- ponts vus récemment (message « P » ou « H » d'un pont) : ils relaient ce qui a été fait sur Discord
BF.bridges = {}
function BF.SeenBridge(name) if name then BF.bridges[bare(name)] = GetTime() end end
function BF.IsBridge(name) local t = BF.bridges[bare(name)]; return t ~= nil and GetTime() - t < 12 * 3600 end

local listeners = {}
function BF.OnActive(fn) listeners[#listeners + 1] = fn end

local function refreshGuild()
  local gName = GetGuildInfo("player")
  local wasActive = BF.active
  BF.active = (gName == BF.GUILD_NAME)
  if BF.active then
    BF.fullName = BF.fullName or findFullName()
    if not wasActive then
      for _, fn in ipairs(listeners) do pcall(fn) end
    end
  end
end

function BF.MyName()
  return BF.fullName or findFullName() or UnitName("player")
end

-- Formatage --------------------------------------------------------------------
function BF.Money(c)
  c = c or 0
  local sign = c < 0 and "-" or ""
  c = math.abs(c)
  if GetCoinTextureString then return sign .. GetCoinTextureString(c) end
  return string.format("%s%d po %d pa %d pc", sign, math.floor(c / 10000), math.floor(c / 100) % 100, c % 100)
end

function BF.Ago(t)
  if not t then return "jamais" end
  local d = GetServerTime() - t
  if d < 60 then return "à l'instant" end
  if d < 3600 then return ("il y a %d min"):format(math.floor(d / 60)) end
  if d < 86400 then return ("il y a %d h"):format(math.floor(d / 3600)) end
  return ("il y a %d j"):format(math.floor(d / 86400))
end

-- Fenêtres : déplaçables, position retenue, et bien placées avec ou sans Offhand ------------------------
-- Offhand étale l'interface sur deux écrans : le « milieu » de UIParent tombe alors entre les deux. Les fenêtres
-- s'ouvrent donc au milieu de l'écran de jeu (OffhandMainhandFrame s'il existe), sauf si le joueur les a déplacées.
BF.Win = {}
local function winDB()
  BrowzForeverDB.ui.win = BrowzForeverDB.ui.win or {}
  return BrowzForeverDB.ui.win
end
function BF.Win.PlayArea()
  local m = _G.OffhandMainhandFrame
  if m and m.GetCenter and m:GetCenter() and m:GetWidth() > 0 then return m end
  return UIParent
end
-- au milieu de l'écran de jeu (dx, dy : décalage)
function BF.Win.Center(frame, dx, dy)
  frame:ClearAllPoints()
  frame:SetPoint("CENTER", BF.Win.PlayArea(), "CENTER", dx or 0, dy or 0)
end
-- key : nom de la position retenue ; place(frame) : placement par défaut (sinon au milieu de l'écran de jeu)
function BF.Win.Movable(frame, key, place)
  frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton"); frame:SetClampedToScreen(true)
  frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local l, t = self:GetLeft(), self:GetTop()
    if l and t and BrowzForeverDB then
      local k = self:GetEffectiveScale() / UIParent:GetEffectiveScale()
      winDB()[key] = { l = l * k, t = t * k }
    end
  end)
  frame.bfWinKey, frame.bfWinPlace = key, place
  BF.Win.Stack(frame)
  -- bouton à gauche de la croix : remet la fenêtre à sa place par défaut (à droite de la fenêtre principale…)
  local close = frame.CloseButton
  if close then
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(22, 18); b:SetText("<"); b:SetPoint("RIGHT", close, "LEFT", 0, 0)
    b:SetScript("OnClick", function()
      if BrowzForeverDB then winDB()[key] = nil end
      BF.Win.Place(frame)
    end)
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetText(place == BF.Win.NextToMain and "Recoller à droite de la fenêtre principale"
        or "Remettre la fenêtre à sa place par défaut")
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    frame.bfResetBtn = b
  end
end
-- à appeler à l'ouverture : position retenue, sinon placement par défaut
function BF.Win.Place(frame)
  local p = BrowzForeverDB and frame.bfWinKey and winDB()[frame.bfWinKey]
  frame:ClearAllPoints()
  if p then
    local k = UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", p.l * k, p.t * k)
  elseif frame.bfWinPlace then frame.bfWinPlace(frame)
  else BF.Win.Center(frame) end
end
-- Superposition. La fenêtre active est au plan « DIALOG », les autres au plan « HIGH ». Sur ce client, chaque
-- changement de plan fait monter les niveaux de la fenêtre et de son contenu jusqu'au maximum (10000) : tout se
-- retrouve au même niveau, le fond passe devant les boutons et plus rien ne répond (diagnostic /browz diag).
-- Donc après chaque changement, on redonne à la fenêtre et à TOUT son contenu des niveaux fixes et petits :
-- fond du modèle (Inset, NineSlice) juste au-dessus de la fenêtre, le reste 2 niveaux au-dessus de son parent.
local windows, active = {}, nil
local function normalize(frame, lvl)
  frame:SetFrameLevel(lvl)
  local deepest = lvl
  for _, child in ipairs({ frame:GetChildren() }) do
    if child:GetFrameStrata() == frame:GetFrameStrata() then     -- un menu à part (plan plus haut) garde le sien
      local under = child == frame.Inset or child == frame.NineSlice or child == frame.Bg
      deepest = math.max(deepest, normalize(child, lvl + (under and 1 or 3)))
    end
  end
  return deepest
end
-- les fenêtres inactives (plan HIGH) reçoivent chacune une tranche de niveaux, la dernière active au-dessus
local order = {}
local function relayout()
  local base = 10
  for _, w in ipairs(order) do
    if w ~= active then base = normalize(w, base) + 5 end
  end
  if active then normalize(active, 10) end
end
function BF.Win.Active() return active end
function BF.Win.Raise(frame)
  if active ~= frame then
    if active then active:SetFrameStrata("HIGH") end
    frame:SetFrameStrata("DIALOG")
    active = frame
  end
  for i, w in ipairs(order) do if w == frame then table.remove(order, i); break end end
  order[#order + 1] = frame
  relayout()
end
function BF.Win.Stack(frame)
  if frame.bfStacked then return end
  frame.bfStacked = true
  frame:SetFrameStrata("HIGH")
  windows[#windows + 1] = frame
  order[#order + 1] = frame
  frame:HookScript("OnShow", BF.Win.Raise)
  frame:HookScript("OnHide", function(self) if active == self then active = nil end end)
end
-- un clic n'importe où dans une fenêtre (même sur un bouton) la rend active
local clicks = CreateFrame("Frame")
clicks:RegisterEvent("GLOBAL_MOUSE_DOWN")
clicks:SetScript("OnEvent", function()
  if active and active:IsVisible() and active:IsMouseOver() then return end   -- déjà devant
  local best
  for _, w in ipairs(windows) do
    if w:IsVisible() and w:IsMouseOver() and (not best or w:GetFrameLevel() > best:GetFrameLevel()) then best = w end
  end
  if best then BF.Win.Raise(best) end
end)
-- ancien groupe exclusif : les fenêtres peuvent maintenant rester ouvertes ensemble (elles se déplacent)
function BF.Win.Side() end
-- à droite de la fenêtre principale si elle est ouverte, sinon au milieu de l'écran de jeu
function BF.Win.NextToMain(frame)
  local main = BF.MainFrame
  frame:ClearAllPoints()
  if main and main:IsShown() then frame:SetPoint("TOPLEFT", main, "TOPRIGHT", 4, 0) else BF.Win.Center(frame) end
end
function BF.Win.Reset()
  if not BrowzForeverDB then return end
  BrowzForeverDB.ui.win = {}
  BrowzForeverDB.ui.pos = nil
end

-- Événements -------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_GUILD_UPDATE")
f:RegisterEvent("GUILD_ROSTER_UPDATE")
f:SetScript("OnEvent", function(_, e, a1)
  if e == "ADDON_LOADED" and a1 == ADDON then
    BrowzForeverDB = BrowzForeverDB or defaults()
    for k, v in pairs(defaults()) do if BrowzForeverDB[k] == nil then BrowzForeverDB[k] = v end end
  elseif e == "PLAYER_LOGIN" then
    if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
    C_Timer.After(5, refreshGuild)
  else
    refreshGuild()
  end
end)

-- Commandes ----------------------------------------------------------------------
BF.commands = {}
SLASH_BROWZ1 = "/browz"
SlashCmdList.BROWZ = function(msg)
  if not BF.active then return end -- hors de la guilde : silence total
  local cmd, rest = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()
  local fn = BF.commands[cmd]
  if fn then fn(rest) else
    BF.Print("Commande inconnue. |cffffd100/browz aide|r pour la liste.")
  end
end
