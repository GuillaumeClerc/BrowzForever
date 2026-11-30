-- Browz Forever : objets à prendre au coffre surlignés (coffre du jeu et vue Banque de l'addon) et fenêtre
-- « Suivi des composants » des commandes de craft en cours.
local _, BF = ...
local Ord, Req, Craft = BF.Orders, BF.Requests, BF.Craft
if not (Ord and Req and Craft) then return end

local function me() return BF.MyName() end
local function short(name) return (tostring(name or "?"):gsub("%-.*$", "")) end
-- commandes dont le suivi des composants est coupé (case décochée dans la fenêtre Suivi)
local function untracked()
  BrowzForeverDB.ui.untracked = BrowzForeverDB.ui.untracked or {}
  return BrowzForeverDB.ui.untracked
end
local function tracked(o) return not untracked()[o.id] end
local function bags(id) return (C_Item.GetItemCount and C_Item.GetItemCount(id, false)) or 0 end
local function itemName(id)
  local n = C_Item.GetItemInfo(id)
  if not n and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
  return n or ("Objet #" .. id)
end

-- commandes dont je suis l'artisan et qui ne sont pas encore fabriquées
local function myCrafts()
  return Ord.List(function(o)
    return o.crafter == me() and (o.status == "prise" or o.status == "validation" or o.status == "proposee")
  end)
end

-- Ce que je dois prendre au coffre : [id] = quantité
--  * officier : les demandes que j'ai acceptées (sacs déjà comptés)
--  * artisan : les composants de mes commandes qui manquent dans mes sacs et qui sont en BDG
function BF.ToTake()
  local need = {}
  local _, total = Req.ToWithdraw()
  for id, n in pairs(total) do need[id] = n end
  local want, bank = {}, {}
  for _, o in ipairs(myCrafts()) do
    if o.status == "prise" and Ord.Remaining(o) > 0 and tracked(o) then
      for _, c in ipairs(Ord.Components(o)) do want[c.id] = (want[c.id] or 0) + c.n; bank[c.id] = c.bank end
    end
  end
  for id, n in pairs(want) do
    local take = math.min(math.max(0, n - bags(id) - (need[id] or 0)), bank[id] or 0)
    if take > 0 then need[id] = (need[id] or 0) + take end
  end
  return need
end

-- Coffre du jeu ------------------------------------------------------------------------------------
local function gbButton(slot)
  local c, i = math.ceil(slot / 14), (slot - 1) % 14 + 1
  local b = _G["GuildBankColumn" .. c .. "Button" .. i]
  if b then return b end
  local gb = _G.GuildBankFrame
  local col = gb and gb.Columns and gb.Columns[c]
  return col and col.Buttons and col.Buttons[i]
end

local function mark(b, n)
  if not b.bfGlow then
    b.bfGlow = b:CreateTexture(nil, "OVERLAY", nil, 7)
    b.bfGlow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border"); b.bfGlow:SetBlendMode("ADD")
    b.bfGlow:SetVertexColor(0.2, 1, 0.3)
    b.bfGlow:SetPoint("CENTER"); b.bfGlow:SetSize(b:GetWidth() * 1.9, b:GetHeight() * 1.9)
    b.bfNeed = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.bfNeed:SetPoint("TOPLEFT", 2, -2); b.bfNeed:SetTextColor(0.3, 1, 0.4)
  end
  b.bfGlow:SetShown(n ~= nil); b.bfNeed:SetShown(n ~= nil)
  if n then b.bfNeed:SetText("-" .. n) end
end

local function refreshGuildBank()
  local gb = _G.GuildBankFrame
  if not (gb and gb:IsShown()) then return end
  local need = BF.ToTake()
  local tab = GetCurrentGuildBankTab and GetCurrentGuildBankTab() or 1
  for slot = 1, (MAX_GUILDBANK_SLOTS_PER_TAB or 98) do
    local b = gbButton(slot)
    if b then
      local link = GetGuildBankItemLink(tab, slot)
      local id = link and C_Item.GetItemInfoInstant(link)
      mark(b, id and need[id] or nil)
    end
  end
end

local pending
local function later()
  if pending then return end
  pending = true
  C_Timer.After(0.2, function() pending = false; refreshGuildBank(); if BF.MainFrame and BF.MainFrame.Refresh and BF.MainFrame:IsShown() then BF.MainFrame.Refresh() end end)
end
local ev = CreateFrame("Frame")
for _, e in ipairs({ "GUILDBANKBAGSLOTS_CHANGED", "BAG_UPDATE_DELAYED", "GUILDBANKFRAME_OPENED" }) do pcall(ev.RegisterEvent, ev, e) end
ev:SetScript("OnEvent", later)
if hooksecurefunc and _G.GuildBankFrame_Update then hooksecurefunc("GuildBankFrame_Update", later) end
Req.OnChange(later)
Ord.OnChange(later)
BF.Bank.OnLoaded(later)

-- Fenêtre « Suivi des composants » ------------------------------------------------------------------
local ROWS, ROW_H = 40, 22      -- lignes créées ; celles affichées dépendent de la hauteur de la fenêtre
local tw = CreateFrame("Frame", "BrowzForeverTracker", UIParent, "BasicFrameTemplateWithInset")
tw:SetSize(430, 76 + 16 * ROW_H); tw:SetFrameStrata("HIGH"); tw:Hide()
tw:SetResizable(true)
if tw.SetResizeBounds then tw:SetResizeBounds(330, 76 + 4 * ROW_H, 800, 76 + ROWS * ROW_H)
elseif tw.SetMinResize then tw:SetMinResize(330, 76 + 4 * ROW_H); tw:SetMaxResize(800, 76 + ROWS * ROW_H) end
local function shown() return math.max(1, math.floor((tw:GetHeight() - 76) / ROW_H)) end
BF.Win.Movable(tw, "tracker")
tinsert(UISpecialFrames, "BrowzForeverTracker")
tw.title = tw:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); tw.title:SetPoint("TOP", 0, -5)
tw.title:SetText("Browz Forever — Suivi des composants")
tw.legend = tw:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); tw.legend:SetPoint("TOPLEFT", 14, -30)
tw.legend:SetText("Chiffres : il faut / sacs / BDG — " .. Craft.COMP_LEGEND)
tw.empty = tw:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); tw.empty:SetPoint("CENTER", 0, -10)
tw.empty:SetWidth(380); tw.empty:SetText("Aucune commande en cours (ni prise par toi, ni demandée par toi).")

local lines, rows, off = {}, {}, 0
for i = 1, ROWS do
  local r = CreateFrame("Button", nil, tw)
  r:SetHeight(ROW_H); r:SetPoint("TOPLEFT", 14, -46 - (i - 1) * ROW_H); r:SetPoint("RIGHT", tw, "RIGHT", -36, 0)
  r.icon = Craft.ItemButton(r, 18); r.icon:SetPoint("LEFT", 14, 0)
  -- case « suivre » sur la ligne de la commande : décochée = composants masqués et plus surlignés au coffre
  r.check = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate"); r.check:SetSize(20, 20); r.check:SetPoint("LEFT", -2, 0)
  r.check:SetScript("OnClick", function(self)
    local o = self:GetParent().order
    if not o then return end
    untracked()[o.id] = (not self:GetChecked()) or nil
    BF.RefreshTracker(); later()
  end)
  r.check:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Suivre les composants de cette commande")
    GameTooltip:AddLine("Décoché : composants masqués ici et plus surlignés au coffre.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  r.check:SetScript("OnLeave", GameTooltip_Hide)
  r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.right:SetPoint("RIGHT", -4, 0)
  r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.text:SetPoint("RIGHT", r.right, "LEFT", -8, 0)
  r.text:SetJustifyH("LEFT"); r.text:SetWordWrap(false)
  r.head = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  r.head:SetPoint("LEFT", 20, 0); r.head:SetPoint("RIGHT", -4, 0); r.head:SetJustifyH("LEFT"); r.head:SetWordWrap(false)
  r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  r:SetScript("OnClick", function(self)
    -- Maj+clic sur un composant : son lien dans le chat
    if self.itemId and IsModifiedClick("CHATLINK") then
      local _, link = C_Item.GetItemInfo(self.itemId)
      if link and BF.InsertChatLink then BF.InsertChatLink(link) end
      return
    end
    if self.order and Ord.OpenView then Ord.OpenView(self.order) end
  end)
  rows[i] = r
end

local function build()
  wipe(lines)
  local mine = myCrafts()
  local asked = Ord.List(function(o)
    return o.who == me() and o.crafter ~= me()
      and (o.status == "ouverte" or o.status == "validation" or o.status == "proposee" or o.status == "prise")
  end)
  local function add(o, role)
    local on = tracked(o)
    lines[#lines + 1] = { order = o, on = on,
      name = Ord.Name(o), role = role,
      head = (on and "%s |cff999999— %s · %s|r" or "|cff777777%s — %s · masquée|r"):format(Ord.Name(o), role, on and Ord.StatusText(o) or "") }
    if not on then return end
    local comps = Ord.Components(o)
    if #comps == 0 then lines[#lines + 1] = { order = o, text = "|cff999999composants inconnus|r" } end
    for _, c in ipairs(comps) do
      local b = bags(c.id)
      local col = Craft.CompColor(c.n, c.bank, b)
      lines[#lines + 1] = { order = o, id = c.id, text = itemName(c.id), n = c.n, b = b, bank = c.bank, col = col,
        right = ("%s%d|r |cff999999/ %d / %d|r"):format(col, c.n, b, c.bank) }
    end
  end
  for _, o in ipairs(mine) do add(o, "pour " .. short(o.who)) end
  for _, o in ipairs(asked) do add(o, o.crafter and ("artisan : " .. short(o.crafter)) or "pas encore prise") end
end

local refreshHud
function BF.RefreshTracker()
  if refreshHud then refreshHud() end
  if not tw:IsShown() then return end
  build()
  local n = shown()
  off = math.max(0, math.min(off, #lines - n))
  tw.bar:ClearAllPoints()
  tw.bar:SetPoint("TOPRIGHT", tw, "TOPRIGHT", -14, -46 - 16)
  tw.bar:SetPoint("BOTTOMRIGHT", tw, "TOPRIGHT", -14, -46 - n * ROW_H + 16)
  tw.bar:Sync(off, #lines - n)
  tw.empty:SetShown(#lines == 0)
  for i, r in ipairs(rows) do
    local l = i <= n and lines[i + off]
    r.order = l and l.order
    r.itemId = l and l.id
    if not l then r:Hide()
    elseif l.head then
      r.icon:Hide(); r.text:SetText(""); r.right:SetText(""); r.head:SetText(l.head)
      r.check:SetChecked(l.on); r.check:Show(); r:Show()
    else
      r.head:SetText(""); r.check:Hide()
      if l.id then r.icon:SetItem(l.id); r.icon:Show() else r.icon:Hide() end
      r.text:SetText(l.text or ""); r.right:SetText(l.right or ""); r:Show()
    end
  end
end
tw:EnableMouseWheel(true)
tw:SetScript("OnMouseWheel", function(_, d) off = off - d * 3; BF.RefreshTracker() end)
-- barre de défilement à droite (hauteur = lignes affichées, recalculée à chaque mise à jour)
tw.bar = BF.ScrollBar(tw, function(v) off = v; BF.RefreshTracker() end)
tw:SetScript("OnShow", function()
  local sz = BrowzForeverDB.ui.twSize
  if sz then tw:SetSize(sz.w, sz.h) end
  off = 0; BF.RefreshTracker()
end)
-- coin pour redimensionner la fenêtre
local twGrip = CreateFrame("Button", nil, tw)
twGrip:SetSize(14, 14); twGrip:SetPoint("BOTTOMRIGHT", -4, 4); twGrip:EnableMouse(true)
twGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
twGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
twGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
twGrip:SetScript("OnMouseDown", function() tw:StartSizing("BOTTOMRIGHT") end)
twGrip:SetScript("OnMouseUp", function()
  tw:StopMovingOrSizing()
  BrowzForeverDB.ui.twSize = { w = tw:GetWidth(), h = tw:GetHeight() }
  BF.RefreshTracker()
end)
tw:SetScript("OnSizeChanged", function() if tw:IsShown() then BF.RefreshTracker() end end)

-- Affichage « journal » : comme le suivi des quêtes, texte seul sur fond transparent, déplaçable (barre du haut) et
-- redimensionnable (coin en bas à droite). Seulement les commandes cochées dans la fenêtre.
local function hudDB()
  BrowzForeverDB.ui.hud = BrowzForeverDB.ui.hud or { w = 260, h = 220 }
  return BrowzForeverDB.ui.hud
end
local LINE_H = 14
local hud = CreateFrame("Frame", "BrowzForeverTrackerHUD", UIParent)
hud:SetFrameStrata("MEDIUM"); hud:SetClampedToScreen(true); hud:SetMovable(true); hud:SetResizable(true); hud:Hide()
if hud.SetResizeBounds then hud:SetResizeBounds(160, 70, 700, 900)
elseif hud.SetMinResize then hud:SetMinResize(160, 70); hud:SetMaxResize(700, 900) end
hud.bg = hud:CreateTexture(nil, "BACKGROUND"); hud.bg:SetAllPoints(); hud.bg:SetColorTexture(0, 0, 0, 0.25)
local function saveHud()
  local d = hudDB()
  local k = hud:GetEffectiveScale() / UIParent:GetEffectiveScale()
  d.l, d.t = (hud:GetLeft() or 0) * k, (hud:GetTop() or 0) * k
  d.w, d.h = hud:GetWidth(), hud:GetHeight()
end
-- barre du haut : glisser pour déplacer
local bar = CreateFrame("Button", nil, hud)
bar:SetPoint("TOPLEFT"); bar:SetPoint("TOPRIGHT"); bar:SetHeight(18)
bar:EnableMouse(true); bar:RegisterForDrag("LeftButton")
bar:SetScript("OnDragStart", function() hud:StartMoving() end)
bar:SetScript("OnDragStop", function() hud:StopMovingOrSizing(); saveHud() end)
bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal"); bar.text:SetPoint("LEFT", 4, 0)
bar.text:SetText("Composants")
local function smallBtn(text, tip, fn)
  local b = CreateFrame("Button", nil, bar)
  b:SetSize(16, 16)
  b.t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.t:SetPoint("CENTER"); b.t:SetText(text)
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  b:SetScript("OnClick", fn)
  b:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:SetText(tip); GameTooltip:Show() end)
  b:SetScript("OnLeave", GameTooltip_Hide)
  return b
end
local function setMode(m) BrowzForeverDB.ui.trackerMode = m end
local close = smallBtn("x", "Masquer (/browz suivi pour le réafficher)", function()
  hud:Hide(); hudDB().shown = false
end)
close:SetPoint("RIGHT", -2, 0)
local toWin = smallBtn("[ ]", "Affichage en fenêtre (choix des commandes suivies)", function()
  hud:Hide(); hudDB().shown = false; setMode("fenetre"); BF.Win.Place(tw); tw:Show()
end)
toWin:SetPoint("RIGHT", close, "LEFT", -2, 0)
-- coin pour redimensionner
local grip = CreateFrame("Button", nil, hud)
grip:SetSize(14, 14); grip:SetPoint("BOTTOMRIGHT", -1, 1); grip:EnableMouse(true)
grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
grip:SetScript("OnMouseDown", function() hud:StartSizing("BOTTOMRIGHT") end)
grip:SetScript("OnMouseUp", function() hud:StopMovingOrSizing(); saveHud(); refreshHud() end)
hud:SetScript("OnSizeChanged", function() if refreshHud then refreshHud() end end)
-- la molette fait défiler ; les clics traversent le texte (on peut cliquer le monde dessous)
local hudOff, hudLines = 0, {}
hud:EnableMouseWheel(true)
hud:SetScript("OnMouseWheel", function(_, d) hudOff = hudOff - d * 2; refreshHud() end)
local hudBar = BF.ScrollBar(hud, function(v) hudOff = v; refreshHud() end)
hudBar:SetPoint("TOPRIGHT", hud, "TOPRIGHT", -2, -20 - 16)
hudBar:SetPoint("BOTTOMRIGHT", hud, "BOTTOMRIGHT", -2, 18 + 16)
local hudFS = {}
local function fs(i)
  if not hudFS[i] then
    local f = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f:SetJustifyH("LEFT"); f:SetWordWrap(false)
    hudFS[i] = f
  end
  return hudFS[i]
end
function refreshHud()
  if not hud:IsShown() then return end
  build()
  wipe(hudLines)
  for _, l in ipairs(lines) do
    if l.head and l.on then
      hudLines[#hudLines + 1] = { font = "GameFontNormalSmall", text = ("%s |cff999999· %s|r"):format(l.name, l.role) }
    elseif not l.head and l.order and tracked(l.order) then
      local t = "    " .. (l.text or "")
      if l.n then
        t = ("    %s : %s%d/%d|r%s"):format(l.text, l.col, math.min(l.b, l.n), l.n,
          (l.b < l.n and l.bank > 0) and ("  |cff4fa3ffBDG %d|r"):format(l.bank) or "")
      end
      hudLines[#hudLines + 1] = { font = "GameFontHighlightSmall", text = t }
    end
  end
  if #hudLines == 0 then hudLines[1] = { font = "GameFontDisableSmall", text = "Aucun composant à suivre." } end
  local fit = math.max(1, math.floor((hud:GetHeight() - 22) / LINE_H))
  hudOff = math.max(0, math.min(hudOff, #hudLines - fit))
  for i = 1, math.max(fit, #hudFS) do
    local l = i <= fit and hudLines[i + hudOff]
    local f = fs(i)
    if l then
      f:SetFontObject(l.font); f:SetText(l.text)
      f:ClearAllPoints(); f:SetPoint("TOPLEFT", 6, -20 - (i - 1) * LINE_H)
      f:SetPoint("RIGHT", hud, "RIGHT", #hudLines > fit and -24 or -6, 0)       -- place pour la barre
      f:Show()
    else f:Hide() end
  end
  hudBar:Sync(hudOff, #hudLines - fit)
  bar.text:SetText(#hudLines > fit and ("Composants |cff999999(%d–%d sur %d, molette)|r"):format(hudOff + 1, hudOff + fit, #hudLines) or "Composants")
end
local function showHud()
  local d = hudDB()
  hud:SetSize(d.w or 260, d.h or 220)
  hud:ClearAllPoints()
  if d.l and d.t then
    local k = UIParent:GetEffectiveScale() / hud:GetEffectiveScale()
    hud:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", d.l * k, d.t * k)
  else hud:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -80, -260) end   -- sous la mini-carte, comme les quêtes
  d.shown = true
  hud:Show(); refreshHud()
end

-- bouton dans la fenêtre : passer en affichage journal
tw.mode = CreateFrame("Button", nil, tw, "UIPanelButtonTemplate")
tw.mode:SetSize(130, 20); tw.mode:SetPoint("BOTTOMRIGHT", -22, 4); tw.mode:SetText("Affichage journal")
tw.mode:SetScript("OnClick", function() setMode("journal"); tw:Hide(); showHud() end)
tw.mode:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:SetText("Affichage journal de quêtes")
  GameTooltip:AddLine("Texte seul, fond transparent, toujours affiché. Déplace-le par sa barre du haut, redimensionne-le par le coin en bas à droite.", 1, 1, 1, true)
  GameTooltip:Show()
end)
tw.mode:SetScript("OnLeave", GameTooltip_Hide)

function BF.ToggleTracker()
  if BrowzForeverDB.ui.trackerMode == "journal" then
    if hud:IsShown() then hud:Hide(); hudDB().shown = false else showHud() end
    return
  end
  if tw:IsShown() then tw:Hide() else BF.Win.Place(tw); tw:Show() end
end
-- le journal revient à la connexion s'il était affiché
BF.OnActive(function() if BrowzForeverDB.ui.trackerMode == "journal" and hudDB().shown then showHud() end end)
Ord.OnChange(BF.RefreshTracker)
BF.Bank.OnChange(BF.RefreshTracker)
local tev = CreateFrame("Frame")
tev:RegisterEvent("BAG_UPDATE_DELAYED"); tev:RegisterEvent("GET_ITEM_INFO_RECEIVED")
tev:SetScript("OnEvent", function() BF.RefreshTracker() end)
BF.commands["suivi"] = BF.ToggleTracker
