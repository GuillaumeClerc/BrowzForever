-- Browz Forever : onglets de la fenêtre principale (Banque, Demandes, Craft, Liaison) + bouton de minimap
local _, BF = ...
local f = BF.MainFrame

-- Panneaux ---------------------------------------------------------------------------
local function newPanel()
  local p = CreateFrame("Frame", nil, f)
  p:SetAllPoints(f)
  p:Hide()
  return p
end

local function heading(parent, text, x, y)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetText(text)
  return fs
end

local function paragraph(parent, text, x, y, width)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetWidth(width or (f:GetWidth() - 2 * x))
  fs:SetJustifyH("LEFT"); fs:SetJustifyV("TOP")
  fs:SetSpacing(3)
  fs:SetText(text)
  return fs
end

-- Demandes de retrait : rempli par Requests.lua
local demandes = newPanel()
BF.DemandesPanel = demandes

-- Craft : rempli par Crafts.lua
local craft = newPanel()
BF.CraftPanel = craft

-- Liaison ---------------------------------------------------------------------------------
local liaison = newPanel()
heading(liaison, "Ton personnage", 20, -36)
local who = paragraph(liaison, "", 20, -62, 280)

heading(liaison, "Métiers", 20, -120)
local profRows = {}
for i = 1, 6 do
  local r = CreateFrame("Frame", nil, liaison)
  r:SetSize(280, 22)
  r:SetPoint("TOPLEFT", 20, -146 - (i - 1) * 24)
  r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(20, 20); r.icon:SetPoint("LEFT")
  r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
  r.level = r:CreateFontString(nil, "OVERLAY", "GameFontNormal"); r.level:SetPoint("RIGHT", -4, 0)
  r:Hide()
  profRows[i] = r
end
local noProf = paragraph(liaison, "|cffaaaaaaAucun métier appris.|r", 20, -148, 280)

-- Colonne de droite : Discord + rerolls
local RX = 320
heading(liaison, "Lien avec Discord", RX, -36)
local discordLabel = paragraph(liaison, "Ton pseudo Discord (le même pour tous tes personnages) :", RX, -62, 245)
local discordBox = CreateFrame("EditBox", nil, liaison, "InputBoxTemplate")
discordBox:SetSize(140, 20); discordBox:SetPoint("TOPLEFT", discordLabel, "BOTTOMLEFT", 6, -6)
discordBox:SetAutoFocus(false); discordBox:SetMaxLetters(32)
local save = CreateFrame("Button", nil, liaison, "UIPanelButtonTemplate")
save:SetSize(90, 22); save:SetPoint("LEFT", discordBox, "RIGHT", 8, 0); save:SetText("Enregistrer")
local discordNote = paragraph(liaison, "", RX, -114, 245)
discordNote:ClearAllPoints(); discordNote:SetPoint("TOPLEFT", discordBox, "BOTTOMLEFT", -6, -6)

-- ancrés les uns sous les autres : la hauteur des textes au-dessus peut varier
local altsTitle = heading(liaison, "Tes personnages", RX, -160)
altsTitle:ClearAllPoints(); altsTitle:SetPoint("TOPLEFT", discordNote, "BOTTOMLEFT", 0, -16)
local alts = paragraph(liaison, "", RX, -186, 245)
alts:ClearAllPoints(); alts:SetPoint("TOPLEFT", altsTitle, "BOTTOMLEFT", 0, -8)

-- État du Companion sur ce PC (en bas à gauche) : connu au chargement ou au /reload seulement
local companionNote = liaison:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
companionNote:SetPoint("BOTTOMLEFT", 20, 16)
companionNote:SetWidth(280); companionNote:SetJustifyH("LEFT"); companionNote:SetSpacing(2)

local function refreshCompanion()
  local inbox = _G.BrowzForeverInbox
  if not BF.Bridge.Installed() then
    companionNote:SetText("|cffff8800Companion non installé sur ce PC.|r Tes dépôts et demandes passent par celui "
      .. "d'un autre membre connecté. Bouton « Lien du client » pour l'installer.")
  elseif BF.Bridge.Paused() then
    companionNote:SetText("|cffff8800Companion en pause sur ce PC|r : rien ne part sur Discord d'ici. Ce que tu "
      .. "fais est gardé et part à la reprise (« Reprendre », puis /reload).")
  else
    companionNote:SetText(("|cff33ff99Companion actif sur ce PC|r |cffaaaaaa(v%s)|r"):format(tostring(inbox.client or "?")))
  end
end

local function classColored(name, classFile)
  local c = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
  return c and ("|c%s%s|r"):format(c.colorStr, name) or name
end

-- Métiers secondaires (identifiants de compétence) : Secourisme, Pêche, Cuisine, Archéologie
local SECONDARY = { [129] = true, [356] = true, [185] = true, [794] = true }

-- Lecture des métiers (API Retail, sinon ancienne API des compétences)
local function readProfessions()
  local out = {}
  if GetProfessions and GetProfessionInfo then
    local list = { GetProfessions() }
    for i = 1, 5 do
      local idx = list[i]
      if idx then
        local name, icon, rank, maxRank, _, _, skillLine = GetProfessionInfo(idx)
        if name then
          -- GetProfessions renvoie d'abord les 2 métiers principaux, puis les secondaires
          local primary = (i <= 2) and not SECONDARY[skillLine]
          out[#out + 1] = { n = name, i = icon, lvl = rank, max = maxRank, sl = skillLine, main = primary or nil }
        end
      end
    end
  elseif GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() do
      local name, header, _, rank, _, _, maxRank, isAbandonable = GetSkillLineInfo(i)
      if not header and isAbandonable then out[#out + 1] = { n = name, lvl = rank, max = maxRank } end
    end
  end
  return out
end

-- Enregistre ce personnage (métiers, classe, niveau) dans les données du compte
local function rememberMe()
  if not BrowzForeverDB then return end
  BrowzForeverDB.chars = BrowzForeverDB.chars or {}
  local _, classFile = UnitClass("player")
  local gName, rankName = GetGuildInfo("player")
  local guid = UnitGUID("player")
  -- personnage renommé : l'ancien nom (même GUID) disparaît de « Tes personnages »
  for name, c in pairs(BrowzForeverDB.chars) do
    if guid and c.guid == guid and name ~= BF.MyName() then BrowzForeverDB.chars[name] = nil end
  end
  BrowzForeverDB.chars[BF.MyName()] = {
    class = classFile, level = UnitLevel("player"), rank = rankName, guild = gName,
    profs = readProfessions(), t = GetServerTime(), guid = guid,
  }
end
BF.RememberMe = rememberMe

local function refreshLiaison()
  rememberMe()
  local me = BrowzForeverDB.chars[BF.MyName()]
  who:SetText(("%s  ·  niveau %d\nGrade : %s%s"):format(
    classColored(BF.MyName(), me.class), me.level or 0, me.rank or "?",
    BF.IsOfficer() and "  |cff33ff99(officier)|r" or ""))
  for i, r in ipairs(profRows) do
    local p = me.profs[i]
    if p then
      r.icon:SetTexture(p.i or 134400)
      r.text:SetText(p.n)
      r.level:SetText((p.lvl or 0) .. " / " .. (p.max or 0))
      r:Show()
    else r:Hide() end
  end
  noProf:SetShown(#me.profs == 0)
  discordBox:SetText(BrowzForeverDB.discord or "")
  discordNote:SetText(BrowzForeverDB.discord
    and "|cffaaaaaaEnregistré. Browzer va t'envoyer un message privé sur Discord pour confirmer (dès qu'un pont est connecté).|r"
    or "|cffaaaaaaPas encore renseigné.|r")
  local lines = {}
  local names = {}
  for name in pairs(BrowzForeverDB.chars) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local c = BrowzForeverDB.chars[name]
    local profs = {}
    for _, p in ipairs(c.profs or {}) do
      if p.main then profs[#profs + 1] = p.n end   -- résumé : métiers principaux seulement
    end
    lines[#lines + 1] = ("%s |cffaaaaaa(%d)|r\n  |cffcccccc%s|r"):format(classColored(name, c.class), c.level or 0,
      #profs > 0 and table.concat(profs, ", ") or "aucun métier principal")
  end
  alts:SetText(table.concat(lines, "\n"))
  refreshCompanion()
end

save:SetScript("OnClick", function()
  local v = strtrim(discordBox:GetText() or "")
  BrowzForeverDB.discord = (v ~= "") and v or nil
  discordBox:ClearFocus()
  refreshLiaison()
  if BF.Profile then BF.Profile.Publish(true) end   -- le bot enverra la demande de confirmation
end)
discordBox:SetScript("OnEnterPressed", function() save:Click() end)
discordBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
liaison:SetScript("OnShow", refreshLiaison)

local skillEv = CreateFrame("Frame")
skillEv:RegisterEvent("SKILL_LINES_CHANGED")
skillEv:RegisterEvent("PLAYER_LEVEL_UP")
skillEv:SetScript("OnEvent", function()
  if not BF.active then return end
  if liaison:IsShown() then refreshLiaison() else rememberMe() end
end)
BF.OnActive(function() C_Timer.After(3, rememberMe) end)

-- Onglets en bas de la fenêtre ----------------------------------------------------------------
local DEFS = {
  { key = "bdg", label = "Banque", panel = BF.BankPanel },
  { key = "demandes", label = "Demandes", panel = demandes },
  { key = "craft", label = "Craft", panel = craft },
  { key = "liaison", label = "Liaison", panel = liaison },
}
local tabs = {}
local useBlizzTabs = true
for i, d in ipairs(DEFS) do
  local name = f:GetName() .. "Tab" .. i
  local ok, t = pcall(CreateFrame, "Button", name, f, "PanelTabButtonTemplate")
  if not ok then
    useBlizzTabs = false
    t = CreateFrame("Button", name, f, "UIPanelButtonTemplate")
    t:SetSize(96, 24)
  end
  t:SetID(i)
  t:SetText(d.label)
  if i == 1 then t:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 12, 2)
  else t:SetPoint("LEFT", tabs[i - 1], "RIGHT", useBlizzTabs and 3 or 4, 0) end
  if useBlizzTabs and PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, t, 0) end
  t:SetScript("OnClick", function() BF.SelectTab(d.key) end)
  tabs[i] = t
end
if useBlizzTabs and PanelTemplates_SetNumTabs then pcall(PanelTemplates_SetNumTabs, f, #DEFS) end

function BF.SelectTab(key)
  local index = 1
  for i, d in ipairs(DEFS) do
    if d.key == key then index = i end
  end
  for i, d in ipairs(DEFS) do d.panel:SetShown(i == index) end
  if useBlizzTabs and PanelTemplates_SetTab then pcall(PanelTemplates_SetTab, f, index)
  else
    for i, t in ipairs(tabs) do if i == index then t:LockHighlight() else t:UnlockHighlight() end end
  end
  BrowzForeverDB.ui.mainTab = DEFS[index].key
  f.title:SetText("Browz Forever — " .. DEFS[index].label)
end

BF.commands[""] = function() BF.ToggleMain() end
BF.commands["demandes"] = function() BF.OpenMain("demandes") end
BF.commands["craft"] = function() BF.OpenMain("craft") end
BF.commands["liaison"] = function() BF.OpenMain("liaison") end
BF.commands["aide"] = function()
  BF.Print("|cffffd100/browz|r : ouvrir/fermer la fenêtre · |cffffd100/browz bdg|r · |cffffd100/browz liaison|r · " ..
    "|cffffd100/browz lien|r (lien de l'addon) · |cffffd100/browz client|r (lien du client pont) · |cffffd100/browz commandes|r · |cffffd100/browz recettes|r · |cffffd100/browz macro|r · |cffffd100/browz ranger|r (coffre ouvert) · |cffffd100/browz suivi|r (composants des commandes) · |cffffd100/browz fenetres|r (replacer les fenêtres) · |cffffd100/browz pont on|off|r (ce PC envoie à Discord)")
end

-- Liens à copier (Ctrl+C) : l'addon sur CurseForge (pour les nouveaux membres) et le client pont (GitHub) ----
BF.ADDON_URL = "https://www.curseforge.com/wow/addons/browz-forever-addon"
BF.DOWNLOAD_URL = "https://github.com/GuillaumeClerc/BrowzForever/releases/latest"
local function popupBox(self)
  return self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
end
StaticPopupDialogs["BROWZFOREVER_LIEN"] = {
  text = "%s\n(Ctrl+C pour copier, puis colle-le dans ton navigateur ou sur Discord)",
  button1 = CLOSE or "Fermer",
  hasEditBox = true, editBoxWidth = 360,
  OnShow = function(self, url)
    local eb = popupBox(self)
    if eb then eb:SetText(url or self.data or ""); eb:SetFocus(); eb:HighlightText() end
  end,
  EditBoxOnTextChanged = function(eb)
    local p = eb:GetParent()
    while p and not p.which and p.GetParent do p = p:GetParent() end
    local url = p and p.data
    if url and eb:GetText() ~= url then eb:SetText(url); eb:HighlightText() end
  end,
  EditBoxOnEscapePressed = function(eb) local p = eb:GetParent(); while p and not p.which and p.GetParent do p = p:GetParent() end; if p then p:Hide() end end,
  timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}
function BF.ShowAddonLink()
  StaticPopup_Show("BROWZFOREVER_LIEN", "Browz Forever — lien de l'addon (CurseForge)\nÀ donner aux nouveaux membres : bouton « Install ».", nil, BF.ADDON_URL)
end
function BF.ShowLink()
  StaticPopup_Show("BROWZFOREVER_LIEN", "Browz Forever — lien du client (pont)\nPour les membres qui veulent faire tourner le pont (lien avec Discord).", nil, BF.DOWNLOAD_URL)
end
BF.commands["lien"] = BF.ShowAddonLink
BF.commands["fenetres"] = function()
  BF.Win.Reset()
  BF.Print("Positions des fenêtres remises par défaut (au milieu de l'écran de jeu, ou à côté de la fenêtre principale).")
end
BF.commands["fenêtres"] = BF.commands["fenetres"]
-- Diagnostic des fenêtres (plan, niveau, souris) : à copier pour Claude quand une fenêtre ne répond plus
local probe = false
local probeFrame = CreateFrame("Frame")
probeFrame:RegisterEvent("GLOBAL_MOUSE_DOWN")
probeFrame:SetScript("OnEvent", function()
  if not probe then return end
  probe = false
  local foci = (GetMouseFoci and GetMouseFoci()) or { GetMouseFocus and GetMouseFocus() }
  if not foci or not foci[1] then BF.Print("Diag : rien sous la souris."); return end
  for _, f in ipairs(foci) do
    local chain, x = {}, f
    for _ = 1, 6 do
      if not x or x == UIParent then break end
      chain[#chain + 1] = ("%s[%s %d%s]"):format(x:GetName() or x:GetObjectType(), x:GetFrameStrata(), x:GetFrameLevel(),
        (x.IsMouseEnabled and x:IsMouseEnabled()) and " souris" or "")
      x = x:GetParent()
    end
    BF.Print("Sous la souris : " .. table.concat(chain, " < "))
  end
end)
BF.commands["diag"] = function()
  local function info(f)
    return ("%s niv %d%s%s"):format(f:GetFrameStrata(), f:GetFrameLevel(), f:IsMouseEnabled() and " souris" or "",
      f:IsShown() and "" or " caché")
  end
  probe = true
  BF.Print("|cffffd100Diag :|r clique maintenant sur l'élément qui ne répond pas (bouton, champ, ligne de demande).")
  for _, name in ipairs({ "BrowzForeverBankFrame", "BrowzForeverOrderNew", "BrowzForeverRequestCart", "BrowzForeverRequestDetail" }) do
    local f = _G[name]
    if f and f:IsShown() then
      BF.Print(("|cffffd100%s|r : %s, actif : %s"):format(name, info(f), tostring(BF.Win.Active and BF.Win.Active() == f)))
      BF.Print(("   position %s, %s · taille %d × %d · visible %s · transparence %.2f · échelle %.2f · parent %s")
        :format(tostring(f:GetLeft() and math.floor(f:GetLeft())), tostring(f:GetTop() and math.floor(f:GetTop())),
          f:GetWidth(), f:GetHeight(), tostring(f:IsVisible()), f:GetEffectiveAlpha(), f:GetEffectiveScale(),
          f:GetParent() and (f:GetParent():GetName() or "?") or "aucun"))
      for i, c in ipairs({ f:GetChildren() }) do
        local label = c.GetText and c:GetText() or c:GetName() or c:GetObjectType()
        BF.Print(("   %d. %s : %s"):format(i, tostring(label):sub(1, 20), info(c)))
        if i >= 25 then break end
      end
    end
  end
end
BF.commands["client"] = BF.ShowLink

-- Macro « Browz BDG » (icône de la banque mobile) : créée une seule fois dans les macros générales du compte.
-- Si le joueur la supprime, on ne la recrée pas toute seule : /browz macro la remet.
local MACRO_NAME, MACRO_ICON = "Browz BDG", "Achievement_GuildPerk_MobileBanking"
function BF.EnsureMacro(force)
  if InCombatLockdown() then return false end
  if GetMacroIndexByName(MACRO_NAME) > 0 then
    if force then BF.Print("La macro « " .. MACRO_NAME .. " » existe déjà (Échap → Macros, onglet Général).") end
    return true
  end
  if BrowzForeverDB.ui.macroDone and not force then return false end
  local nGlobal = GetNumMacros()
  if nGlobal >= (MAX_ACCOUNT_MACROS or 120) then
    if force then BF.Print("|cffff5555Plus de place pour une macro générale.|r") end
    return false
  end
  local ok = pcall(CreateMacro, MACRO_NAME, MACRO_ICON, "/browz bdg", nil)
  if ok and GetMacroIndexByName(MACRO_NAME) > 0 then
    BrowzForeverDB.ui.macroDone = true
    BF.Print("Macro « " .. MACRO_NAME .. " » ajoutée (Échap → Macros, onglet Général) : glisse-la dans une barre d'action.")
    return true
  end
  return false
end
BF.commands["macro"] = function() BF.EnsureMacro(true) end

local macroEvents = CreateFrame("Frame")
macroEvents:RegisterEvent("PLAYER_LOGIN")
macroEvents:SetScript("OnEvent", function()
  -- après la lecture de la guilde (BF.active), et hors combat
  C_Timer.After(8, function() if BF.active then BF.EnsureMacro(false) end end)
end)

local linkBtn = CreateFrame("Button", nil, liaison, "UIPanelButtonTemplate")
linkBtn:SetSize(150, 22); linkBtn:SetPoint("BOTTOMRIGHT", -16, 14)
linkBtn:SetText("Lien du client")
linkBtn:SetScript("OnClick", BF.ShowLink)
linkBtn:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  GameTooltip:SetText("Client Browz Forever (pont)")
  GameTooltip:AddLine("Lien GitHub du petit programme qui relie le jeu au Discord. Tout membre peut le faire tourner : plus il y a de ponts, mieux ça marche.", 1, 1, 1, true)
  GameTooltip:Show()
end)
local addonBtn = CreateFrame("Button", nil, liaison, "UIPanelButtonTemplate")
addonBtn:SetSize(150, 22); addonBtn:SetPoint("RIGHT", linkBtn, "LEFT", -8, 0)
addonBtn:SetText("Lien de l'addon")
addonBtn:SetScript("OnClick", BF.ShowAddonLink)
addonBtn:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  GameTooltip:SetText("Browz Forever sur CurseForge")
  GameTooltip:AddLine("À donner aux nouveaux membres : ils cliquent sur « Install » et l'appli CurseForge s'occupe du reste.", 1, 1, 1, true)
  GameTooltip:Show()
end)
linkBtn:SetScript("OnLeave", GameTooltip_Hide)

-- Bouton de minimap (déplaçable autour de la minimap) ---------------------------------------------
local mb = CreateFrame("Button", "BrowzForeverMinimapButton", Minimap)
mb:SetSize(31, 31)
mb:SetFrameStrata("MEDIUM"); mb:SetFrameLevel(8)
mb:RegisterForClicks("AnyUp"); mb:RegisterForDrag("LeftButton")
mb:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
local bg = mb:CreateTexture(nil, "BACKGROUND")
bg:SetSize(20, 20); bg:SetPoint("TOPLEFT", 7, -5); bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
local icon = mb:CreateTexture(nil, "ARTWORK")
icon:SetSize(20, 20); icon:SetPoint("TOPLEFT", 7, -5); icon:SetTexture("Interface\\Icons\\Achievement_GuildPerk_MobileBanking")
local border = mb:CreateTexture(nil, "OVERLAY")
border:SetSize(53, 53); border:SetPoint("TOPLEFT"); border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
mb:Hide()

local function placeButton()
  local angle = math.rad((BrowzForeverDB and BrowzForeverDB.ui.minimapAngle) or 210)
  local r = (Minimap:GetWidth() / 2) + 10
  mb:ClearAllPoints()
  mb:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

mb:SetScript("OnDragStart", function(self)
  self:SetScript("OnUpdate", function()
    local mx, my = Minimap:GetCenter()
    local px, py = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    BrowzForeverDB.ui.minimapAngle = math.deg(math.atan2(py / scale - my, px / scale - mx))
    placeButton()
  end)
end)
mb:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
mb:SetScript("OnClick", function() BF.ToggleMain() end)
mb:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine("Browz Forever")
  GameTooltip:AddLine("Clic : ouvrir la fenêtre de guilde", 1, 1, 1)
  GameTooltip:AddLine("Glisser : déplacer le bouton", 0.7, 0.7, 0.7)
  GameTooltip:Show()
end)
mb:SetScript("OnLeave", GameTooltip_Hide)

BF.OnActive(function() placeButton(); mb:Show() end)
