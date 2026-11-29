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
local ROWS, ROW_H = 16, 22
local tw = CreateFrame("Frame", "BrowzForeverTracker", UIParent, "BasicFrameTemplateWithInset")
tw:SetSize(430, 70 + ROWS * ROW_H); tw:SetFrameStrata("HIGH"); tw:Hide()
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
  r:SetSize(400, ROW_H); r:SetPoint("TOPLEFT", 14, -46 - (i - 1) * ROW_H)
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
  r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.text:SetWidth(220); r.text:SetJustifyH("LEFT"); r.text:SetWordWrap(false)
  r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.right:SetPoint("RIGHT", -4, 0)
  r.head = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  r.head:SetPoint("LEFT", 20, 0); r.head:SetPoint("RIGHT", -4, 0); r.head:SetJustifyH("LEFT"); r.head:SetWordWrap(false)
  r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  r:SetScript("OnClick", function(self) if self.order and Ord.OpenView then Ord.OpenView(self.order) end end)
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
      head = (on and "%s |cff999999— %s · %s|r" or "|cff777777%s — %s · masquée|r"):format(Ord.Name(o), role, on and Ord.StatusText(o) or "") }
    if not on then return end
    local comps = Ord.Components(o)
    if #comps == 0 then lines[#lines + 1] = { order = o, text = "|cff999999composants inconnus|r" } end
    for _, c in ipairs(comps) do
      local b = bags(c.id)
      local col = Craft.CompColor(c.n, c.bank, b)
      lines[#lines + 1] = { order = o, id = c.id, text = itemName(c.id),
        right = ("%s%d|r |cff999999/ %d / %d|r"):format(col, c.n, b, c.bank) }
    end
  end
  for _, o in ipairs(mine) do add(o, "pour " .. short(o.who)) end
  for _, o in ipairs(asked) do add(o, o.crafter and ("artisan : " .. short(o.crafter)) or "pas encore prise") end
end

function BF.RefreshTracker()
  if not tw:IsShown() then return end
  build()
  off = math.max(0, math.min(off, #lines - ROWS))
  tw.empty:SetShown(#lines == 0)
  for i, r in ipairs(rows) do
    local l = lines[i + off]
    r.order = l and l.order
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
tw:SetScript("OnShow", function() off = 0; BF.RefreshTracker() end)

function BF.ToggleTracker()
  if tw:IsShown() then tw:Hide() else BF.Win.Place(tw); tw:Show() end
end
Ord.OnChange(BF.RefreshTracker)
BF.Bank.OnChange(BF.RefreshTracker)
local tev = CreateFrame("Frame")
tev:RegisterEvent("BAG_UPDATE_DELAYED"); tev:RegisterEvent("GET_ITEM_INFO_RECEIVED")
tev:SetScript("OnEvent", function() BF.RefreshTracker() end)
BF.commands["suivi"] = BF.ToggleTracker
