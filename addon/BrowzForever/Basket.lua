-- Browz Forever : panier de commande (#5, commandes groupées)
-- On remplit le panier depuis la fenêtre « Demande de craft » (bouton « Au panier »), plusieurs recettes et
-- plusieurs enchantements (une pièce chacun), puis on publie le tout en une seule commande groupée : une commande
-- par ligne, liées par leur identifiant (Orders.lua, Ord.CreateGroup). Le panier est gardé dans les sauvegardes.
local _, BF = ...
local Ord, Craft = BF.Orders, BF.Craft
if not Ord or not Craft then return end

local MAX_LINES = 10
local W, ROW_H = 340, 32

local function basket()
  BrowzForeverDB.basket = BrowzForeverDB.basket or { lines = {}, why = "", title = "" }
  return BrowzForeverDB.basket
end
local function clean(s) return strtrim(((s or ""):gsub("[\r\n]+", " "):gsub("[%^;,~|#@]", " "))) end

local bw = CreateFrame("Frame", "BrowzForeverBasket", UIParent, "BasicFrameTemplateWithInset")
bw:SetSize(W, 92 + MAX_LINES * ROW_H + 190); bw:SetFrameStrata("DIALOG"); bw:Hide()
BF.Win.Movable(bw, "orderBasket", BF.Win.NextToMain); BF.Win.Side(bw)
tinsert(UISpecialFrames, "BrowzForeverBasket")
bw.title = bw:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); bw.title:SetPoint("TOP", 0, -5)
bw.title:SetText("Panier de commande")

local hint = bw:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hint:SetPoint("TOPLEFT", 16, -32); hint:SetPoint("RIGHT", -14, 0); hint:SetJustifyH("LEFT"); hint:SetSpacing(2)
hint:SetText("Ajoute des recettes : vue Recettes → « Demander ce craft » → « Au panier ». Une seule commande pour tout, " ..
  "chaque artisan prend les lignes qu'il sait faire.")

-- lignes du panier : icône, recette, quantité ou pièce, bouton pour retirer
local rows = {}
local refresh
for i = 1, MAX_LINES do
  local r = CreateFrame("Frame", nil, bw)
  r:SetSize(W - 32, ROW_H - 2); r:SetPoint("TOPLEFT", 16, -62 - (i - 1) * ROW_H)
  r.icon = Craft.ItemButton(r, 26); r.icon:SetPoint("LEFT", 0, 0)
  r.del = CreateFrame("Button", nil, r, "UIPanelButtonTemplate"); r.del:SetSize(24, 20); r.del:SetPoint("RIGHT", 0, 0)
  r.del:SetText("x")
  r.del:SetScript("OnClick", function(self)
    table.remove(basket().lines, self:GetParent().index)
    refresh()
  end)
  r.top = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.top:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 1); r.top:SetPoint("RIGHT", r.del, "LEFT", -4, 0)
  r.top:SetJustifyH("LEFT"); r.top:SetWordWrap(false)
  r.bot = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.bot:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, -1); r.bot:SetPoint("RIGHT", r.del, "LEFT", -4, 0)
  r.bot:SetJustifyH("LEFT"); r.bot:SetWordWrap(false)
  r:Hide()
  rows[i] = r
end
local empty = bw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
empty:SetPoint("TOPLEFT", 16, -70); empty:SetText("|cff999999Le panier est vide.|r")

-- pièces portées sans enchantement (aide pour « tous les enchants du raid »)
local naked = bw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
naked:SetPoint("TOPLEFT", 16, -66 - MAX_LINES * ROW_H); naked:SetPoint("RIGHT", -14, 0)
naked:SetJustifyH("LEFT"); naked:SetWordWrap(true)

-- titre et explication, communs à toutes les lignes
local tLabel = bw:CreateFontString(nil, "OVERLAY", "GameFontNormal")
tLabel:SetPoint("BOTTOMLEFT", 18, 150); tLabel:SetText("Titre")
local tHint = bw:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); tHint:SetPoint("LEFT", tLabel, "RIGHT", 8, 0)
tHint:SetText("(ex. « Stuff raid jeudi »)")
local titleBox = CreateFrame("EditBox", nil, bw, "InputBoxTemplate")
titleBox:SetSize(W - 48, 20); titleBox:SetPoint("BOTTOMLEFT", 24, 124)
titleBox:SetAutoFocus(false); titleBox:SetMaxLetters(60)
titleBox:SetScript("OnEscapePressed", titleBox.ClearFocus)
titleBox:SetScript("OnEnterPressed", titleBox.ClearFocus)
titleBox:SetScript("OnTextChanged", function(self, user) if user then basket().title = self:GetText() or "" end end)

local wLabel = bw:CreateFontString(nil, "OVERLAY", "GameFontNormal")
wLabel:SetPoint("BOTTOMLEFT", 18, 104); wLabel:SetText("Explication")
local wHint = bw:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); wHint:SetPoint("LEFT", wLabel, "RIGHT", 8, 0)
wHint:SetText("(pour qui, pourquoi, délai…)")
local box = CreateFrame("Frame", nil, bw, "BackdropTemplate")
box:SetPoint("BOTTOMLEFT", 16, 42); box:SetPoint("BOTTOMRIGHT", -16, 42); box:SetHeight(58)
box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                  tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
box:SetBackdropColor(0, 0, 0, 0.6); box:SetBackdropBorderColor(0.6, 0.6, 0.6)
local why = CreateFrame("EditBox", nil, box)
why:SetMultiLine(true); why:SetAutoFocus(false); why:SetMaxLetters(150)
why:SetFontObject(ChatFontNormal); why:SetPoint("TOPLEFT", 8, -6); why:SetPoint("BOTTOMRIGHT", -8, 6)
why:SetWidth(W - 48)
why.count = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); why.count:SetPoint("BOTTOMRIGHT", -6, 4)
box:EnableMouse(true); box:SetScript("OnMouseDown", function() why:SetFocus() end)
why:SetScript("OnEscapePressed", why.ClearFocus)
why:SetScript("OnEnterPressed", why.ClearFocus)   -- une seule ligne envoyée
why:SetScript("OnTextChanged", function(self, user)
  self.count:SetText(#(self:GetText() or "") .. "/150")
  if user then basket().why = self:GetText() or "" end
end)

local send = CreateFrame("Button", nil, bw, "UIPanelButtonTemplate"); send:SetSize(170, 24)
send:SetPoint("BOTTOMRIGHT", -14, 12)
local clear = CreateFrame("Button", nil, bw, "UIPanelButtonTemplate"); clear:SetSize(110, 24)
clear:SetPoint("BOTTOMLEFT", 14, 12); clear:SetText("Vider le panier")
clear:SetScript("OnClick", function()
  local b = basket()
  b.lines, b.why, b.title = {}, "", ""
  titleBox:SetText(""); why:SetText("")
  refresh()
end)

local function enchantOf(link)
  local e = link and link:match("item:%-?%d+:(%-?%d*)")
  return tonumber(e or "") or 0
end
local function nakedSlots()
  local inBasket, out = {}, {}
  for _, l in ipairs(basket().lines) do
    local slot = l.piece and tonumber(l.piece:match("^(%d+)"))
    if slot then inBasket[slot] = true end
  end
  for _, slot in ipairs(Ord.ENCHANT_SLOTS) do
    local link = GetInventoryItemLink("player", slot)
    if link and enchantOf(link) == 0 and not inBasket[slot] then out[#out + 1] = Ord.SLOT_NAMES[slot] end
  end
  return out
end

refresh = function()
  if not bw:IsShown() then return end
  local lines = basket().lines
  for i, r in ipairs(rows) do
    local l = lines[i]
    r.index = i
    if l then
      r.icon:SetRecipe(l.prof, l.recipe)
      r.top:SetText(Craft.RecipeName(l.prof, l.recipe) or ("Recette " .. l.recipe))
      if l.prof == 333 then
        r.bot:SetText("Pièce : " .. (Ord.PieceText(l) or "?"))
      else
        r.bot:SetText(("Quantité : %d · %s"):format(l.qty or 1, Craft.PROF_NAMES[l.prof] or ""))
      end
      r:Show()
    else r:Hide() end
  end
  empty:SetShown(#lines == 0)
  local n = nakedSlots()
  naked:SetText(#n > 0 and ("|cffff9933Portées sans enchantement :|r " .. table.concat(n, ", ")) or "")
  send:SetText(#lines > 1 and ("Publier (%d lignes)"):format(#lines) or "Publier la demande")
  if #lines == 0 then send:Disable() else send:Enable() end
  if Ord.Refresh then Ord.Refresh() end   -- bouton « Panier (N) » de la vue Commandes
end
Ord.RefreshBasket = refresh

send:SetScript("OnClick", function()
  local b = basket()
  local text = clean(why:GetText())
  if text == "" then BF.Print("Ajoute une petite explication à ta commande."); why:SetFocus(); return end
  local title = clean(titleBox:GetText())
  if #b.lines == 1 then
    local l = b.lines[1]
    Ord.Create(l.prof, l.recipe, l.qty, text, l.piece, title)
  else
    Ord.CreateGroup(b.lines, text, title)
  end
  b.lines, b.why, b.title = {}, "", ""
  bw:Hide()
  if Ord.ShowOrders then Ord.ShowOrders() end
end)

function Ord.OpenBasket()
  local b = basket()
  titleBox:SetText(b.title or ""); why:SetText(b.why or "")
  BF.Win.Place(bw)
  bw:Show(); BF.Win.Raise(bw)
  refresh()
end

-- line = { prof, recipe, qty, piece } ; whyText : explication tapée dans la fenêtre de la recette (gardée si le
-- panier n'en a pas encore)
function Ord.AddToBasket(line, whyText)
  local b = basket()
  for _, l in ipairs(b.lines) do
    if l.prof == line.prof and l.recipe == line.recipe and line.prof ~= 333 then
      l.qty = math.min(99, (l.qty or 1) + (line.qty or 1))   -- même recette : on additionne
      line = nil
      break
    end
  end
  if line then
    if #b.lines >= MAX_LINES then
      BF.Print(("Le panier est plein (%d lignes) : publie-le, puis fais-en un autre."):format(MAX_LINES)); return
    end
    b.lines[#b.lines + 1] = line
  end
  if whyText and whyText ~= "" and (b.why or "") == "" then b.why = whyText end
  Ord.OpenBasket()
  BF.Print(("Ajouté au panier (%d ligne%s)."):format(#b.lines, #b.lines > 1 and "s" or ""))
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("GET_ITEM_INFO_RECEIVED")
ev:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
ev:SetScript("OnEvent", function() if bw:IsShown() then refresh() end end)

BF.commands["panier"] = function() Ord.OpenBasket() end
