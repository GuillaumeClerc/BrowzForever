-- Browz Forever : commandes de craft (onglet Craft → vue « Commandes »)
-- Déroulé (cahier des charges de Bellock, 28/11) :
--   1. le demandeur choisit une recette (vue Recettes) → quantité + explication ; l'addon dit si tous les composants
--      sont en BDG (« ils seront utilisés ») ou ce qui manque (à déposer en BDG, ou l'artisan s'en charge contre
--      une commission) ; la commande est PUBLIQUE (« ouverte ») ;
--   2. tout artisan qui a le métier et la recette la voit et peut la prendre, avec ou sans commission ;
--      avec commission → « proposée » : le demandeur accepte (→ « prise ») ou refuse (→ de nouveau « ouverte ») ;
--   3. composants en BDG : l'artisan les retire s'il a les droits, sinon un bouton crée une demande de retrait ;
--   4. l'artisan valide le craft (« fabriquée ») ; le demandeur paie la commission par courrier (préparé tout seul)
--      → « payée » ; l'artisan reçoit un courrier de livraison préparé → « livrée ».
--      Les deux connectés : un échange avec l'autre se remplit tout seul (objets d'un côté, commission de l'autre).
-- Tout circule entre membres (message « O ») et part vers Discord par les ponts.
local _, BF = ...
local Ord = {}
BF.Orders = Ord
local Craft = BF.Craft

local DAY = 86400
local STATUS = {
  ouverte   = { "Ouverte", "|cffffd100" },
  proposee  = { "Commission proposée", "|cffff9933" },
  validation = { "À valider par un officier", "|cffff9933" },   -- prise sur Discord par un artisan sans l'addon
  prise     = { "Prise en charge", "|cff66ccff" },
  fabriquee = { "Fabriquée", "|cff66ccff" },
  payee     = { "Payée, à livrer", "|cff66ccff" },
  livree    = { "Livrée", "|cff33ff33" },
  annulee   = { "Annulée", "|cff999999" },
}
local FINAL = { livree = true, annulee = true }
Ord.STATUS = STATUS

local function db() BrowzForeverDB.orders = BrowzForeverDB.orders or {}; return BrowzForeverDB.orders end
local function clean(s) return (tostring(s or ""):gsub("[%^;,~|#@]", " "):sub(1, 200)) end
local function short(name) return (tostring(name or "?"):gsub("%-.*$", "")) end
local function me() return BF.MyName() end
local function money(c) return BF.Money(c or 0) end
local function bagCount(id) return (C_Item.GetItemCount and C_Item.GetItemCount(id, false)) or 0 end

-- Format : 1^id^demandeur^heure^métier^recette^quantité^explication^statut^artisan^commission^dernière modif^note
function Ord.Serialize(o)
  return table.concat({ "1", clean(o.id), clean(o.who), o.t or 0, o.prof, o.recipe, o.qty or 1, clean(o.why),
    o.status, clean(o.crafter), o.fee or 0, o.upd or 0, clean(o.note), clean(o.piece),
    clean(o.title) }, "^")   -- titre ajouté en 0.20 (ignoré par les anciennes versions)
end

function Ord.Parse(s)
  local v, id, who, t, prof, recipe, qty, why, status, crafter, fee, upd, note, piece, title = strsplit("^", s)
  if v ~= "1" or not STATUS[status or ""] then return end
  local function opt(x) return (x and x ~= "" and x ~= " ") and x or nil end
  return { id = id, who = who, t = tonumber(t) or 0, prof = tonumber(prof), recipe = tonumber(recipe),
    qty = tonumber(qty) or 1, why = opt(why), status = status, crafter = opt(crafter), fee = tonumber(fee) or 0,
    upd = tonumber(upd) or 0, note = opt(note), piece = opt(piece), title = opt(title and strtrim(title)) }
end

-- Enchantements : la commande porte sur une pièce d'équipement (« emplacement:objet »), pas une quantité
local SLOT_NAMES = { [1] = "Tête", [3] = "Épaules", [5] = "Torse", [6] = "Taille", [7] = "Jambes", [8] = "Pieds",
  [9] = "Poignets", [10] = "Mains", [15] = "Dos", [16] = "Main droite", [17] = "Main gauche" }
local ENCHANT_SLOTS = { 1, 3, 15, 5, 9, 10, 6, 7, 8, 16, 17 }
Ord.SLOT_NAMES, Ord.ENCHANT_SLOTS = SLOT_NAMES, ENCHANT_SLOTS
local SLOT_WORDS = { { "bracelet", 9 }, { "brassard", 9 }, { "poignet", 9 }, { "botte", 8 }, { "pied", 8 },
  { "gant", 10 }, { "main", 10 }, { "cape", 15 }, { "dos", 15 }, { "plastron", 5 }, { "torse", 5 }, { "bouclier", 17 },
  { "arme", 16 }, { "jambe", 7 }, { "tête", 1 }, { "epaule", 3 }, { "épaule", 3 } }
function Ord.IsEnchant(o) return o.prof == 333 end
local function twoHanded(recipe)
  local n = (Craft.RecipeName(333, recipe) or ""):lower()
  return n:find("2m", 1, true) or n:find("deux mains", 1, true) or n:find("2 mains", 1, true)
end
function Ord.SlotFor(recipe)
  if twoHanded(recipe) then return 16 end
  local n = (Craft.RecipeName(333, recipe) or ""):lower()
  for _, w in ipairs(SLOT_WORDS) do if n:find(w[1], 1, true) then return w[2] end end
  return 16
end
-- types d'objets (emplacement d'équipement) qu'un enchantement accepte
local SLOT_LOCS = {
  [1] = { INVTYPE_HEAD = true }, [3] = { INVTYPE_SHOULDER = true }, [5] = { INVTYPE_CHEST = true, INVTYPE_ROBE = true },
  [6] = { INVTYPE_WAIST = true }, [7] = { INVTYPE_LEGS = true }, [8] = { INVTYPE_FEET = true },
  [9] = { INVTYPE_WRIST = true }, [10] = { INVTYPE_HAND = true }, [15] = { INVTYPE_CLOAK = true },
  [17] = { INVTYPE_SHIELD = true },
  [16] = { INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true },
}
local function equipLoc(item) return item and select(4, C_Item.GetItemInfoInstant(item)) end
-- pièces que je peux faire enchanter avec cette recette : l'équipement porté d'abord, puis les sacs
-- (retour : liste de { slot = emplacement visé, item = id, equipped = bool })
function Ord.PieceCandidates(recipe)
  local slot = Ord.SlotFor(recipe)
  local locs = twoHanded(recipe) and { INVTYPE_2HWEAPON = true } or SLOT_LOCS[slot] or {}
  local out, seen = {}, {}
  local inv = slot == 16 and { 16, 17 } or { slot }
  for _, s in ipairs(inv) do
    local item = GetInventoryItemID("player", s)
    if item and locs[equipLoc(item) or ""] then out[#out + 1] = { slot = s, item = item, equipped = true } end
  end
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    for i = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
      local item = C_Container.GetContainerItemID(bag, i)
      if item and not seen[item] and locs[equipLoc(item) or ""] then
        seen[item] = true
        out[#out + 1] = { slot = slot == 16 and equipLoc(item) == "INVTYPE_WEAPONOFFHAND" and 17 or slot, item = item }
      end
    end
  end
  return out, slot
end
function Ord.PieceOf(o)
  local slot, item = (o.piece or ""):match("^(%d+):(%d*)")
  return tonumber(slot), tonumber(item)
end
function Ord.PieceText(o)
  local slot, item = Ord.PieceOf(o)
  if not slot then return nil end
  local name = item and C_Item.GetItemInfo(item)
  return (SLOT_NAMES[slot] or ("emplacement " .. slot)) .. (name and (" (" .. name .. ")") or "")
end

local listeners = {}
local function changed() for _, fn in ipairs(listeners) do pcall(fn) end end
function Ord.OnChange(fn) listeners[#listeners + 1] = fn end

local function store(o)
  local cur = db()[o.id]
  if cur and (cur.upd or 0) >= (o.upd or 0) then return false end
  if cur and cur.made and o.status == "prise" then o.made = cur.made end   -- compteur local de fabrication
  if cur and cur.piece and not o.piece then o.piece = cur.piece end         -- mise à jour venue de Discord
  if cur and cur.title and not o.title then o.title = cur.title end         -- mise à jour venue d'une ancienne version
  db()[o.id] = o
  for id, x in pairs(db()) do
    if FINAL[x.status] and GetServerTime() - (x.upd or 0) > 30 * DAY then db()[id] = nil end
  end
  return true
end

local function publish(o)
  local data = Ord.Serialize(o)
  BF.Send("O", data)
  if BF.Bridge.IsOn() then BF.Bridge.Emit("O", data) end
end

local function update(o, status, extra)
  o.status, o.upd = status, math.max(GetServerTime(), (o.upd or 0) + 1)
  for k, v in pairs(extra or {}) do
    if v == false then o[k] = nil else o[k] = v end
  end
  db()[o.id] = o
  publish(o)
  changed()
end

function Ord.List(filter)
  local out = {}
  for _, o in pairs(db()) do if not filter or filter(o) then out[#out + 1] = o end end
  table.sort(out, function(a, b) return (a.t or 0) > (b.t or 0) end)
  return out
end

-- Nom affiché : le titre perso s'il y en a un, sinon la recette (Ord.RecipeLabel : toujours la recette)
function Ord.Name(o)
  if o.title and Ord.GroupOf(o) then return o.title .. " : " .. Ord.RecipeLabel(o) end   -- ligne d'une commande groupée
  if o.title then return o.title end
  return Ord.RecipeLabel(o)
end
function Ord.RecipeLabel(o)
  local n = Craft.RecipeName(o.prof, o.recipe)
  if o.prof == 333 then
    local slot = (o.piece or ""):match("^(%d+)")
    local sn = slot and ({ [1] = "Tête", [3] = "Épaules", [5] = "Torse", [6] = "Taille", [7] = "Jambes", [8] = "Pieds",
      [9] = "Poignets", [10] = "Mains", [15] = "Dos", [16] = "Main droite", [17] = "Main gauche" })[tonumber(slot)]
    return sn and (n .. " — " .. sn) or n
  end
  return (o.qty or 1) > 1 and (o.qty .. " × " .. n) or n
end

function Ord.StatusText(o)
  local st = STATUS[o.status] or { o.status, "" }
  return st[2] .. st[1] .. "|r"
end

-- Composants pour toute la commande, avec le stock de la BDG
function Ord.Components(o)
  local list, all = {}, true
  for _, g in ipairs(Craft.Reagents(o.prof, o.recipe)) do
    local need = g.n * (o.qty or 1)
    list[#list + 1] = { id = g.id, n = need, bank = g.bank }
    if g.bank < need then all = false end
  end
  return list, all
end

-- Messages entrants ------------------------------------------------------------------------------
local function notify(o, old)
  if not old or old.status == o.status then return end
  local name = Ord.Name(o)
  if o.who == me() then
    if o.status == "proposee" then
      BF.Print(("%s propose de faire « %s » pour %s : onglet Craft → Commandes pour accepter ou refuser.")
        :format(short(o.crafter), name, money(o.fee)))
    elseif o.status == "prise" then BF.Print(("%s s'occupe de ta commande « %s »."):format(short(o.crafter), name))
    elseif o.status == "fabriquee" then
      BF.Print(("« %s » est fabriqué(e) par %s.%s"):format(name, short(o.crafter),
        (o.fee or 0) > 0 and (" Paie la commission (" .. money(o.fee) .. ") à la boîte aux lettres ou par un échange.") or ""))
    elseif o.status == "livree" then BF.Print(("« %s » t'a été livré(e) par %s."):format(name, short(o.crafter)))
    end
  elseif o.crafter == me() then
    if o.status == "prise" and old.status == "proposee" then
      BF.Print(("%s a accepté ta commission pour « %s »."):format(short(o.who), name))
    elseif o.status == "ouverte" and old.status == "proposee" then
      BF.Print(("%s a refusé ta commission pour « %s » : la commande est de nouveau ouverte."):format(short(o.who), name))
    elseif o.status == "payee" then
      BF.Print(("%s a payé « %s » : va à la boîte aux lettres, le courrier de livraison sera prêt."):format(short(o.who), name))
    elseif o.status == "annulee" then BF.Print(("%s a annulé sa commande « %s »."):format(short(o.who), name))
    end
  end
end

-- Qui peut envoyer cette version d'une commande (messages directs ; les copies du « réveil » ne sont pas vérifiées) :
--   officier ou pont : tout ; demandeur : la créer, refuser/accepter la commission, annuler, payer, livrée (échange) ;
--   artisan : la prendre (lui-même), abandonner, fabriquée, payée sans commission, livrée.
local BY_REQUESTER = { ouverte = true, prise = true, annulee = true, payee = true, livree = true }
local BY_CRAFTER = { proposee = true, prise = true, ouverte = true, fabriquee = true, payee = true, livree = true }
local function allowed(o, sender, cur)
  if not sender then return true end
  if BF.IsOfficerName(sender) or BF.IsBridge(sender) then return true end
  local st = o.status
  if BF.SameName(sender, o.who) and not BF.SameName(sender, o.crafter) then
    if not BY_REQUESTER[st] then return false end
    if st == "prise" then return cur ~= nil and cur.status == "proposee" and BF.SameName(cur.crafter, o.crafter) end
    return true
  end
  local crafterNow, crafterBefore = BF.SameName(sender, o.crafter), cur ~= nil and BF.SameName(sender, cur.crafter)
  if crafterNow or crafterBefore then
    if not BY_CRAFTER[st] then return false end
    if st == "prise" and cur and cur.status == "proposee" then return false end      -- c'est au demandeur d'accepter
    if st == "payee" and (o.fee or 0) > 0 and not (cur and cur.status == "payee") then return false end
    if st == "ouverte" and o.crafter then return false end                            -- abandon = artisan retiré
    return true
  end
  return false
end

function Ord.Receive(data, sender, relayed)
  local o = Ord.Parse(data)
  if not o then return end
  local cur = db()[o.id]
  if not relayed and not allowed(o, sender, cur) then
    BF.Debug(("Commande ignorée : %s ne peut pas la passer à « %s »."):format(tostring(sender), o.status))
    return
  end
  local old = cur and { status = cur.status } or nil
  if store(o) then
    if BF.Bridge.IsOn() then BF.Bridge.Emit("O", data) end
    if not old and o.status == "ouverte" and Craft.CanCraft(me(), o.prof, o.recipe) then
      BF.Print(("Nouvelle commande de craft : %s demande « %s » (onglet Craft → Commandes)."):format(short(o.who), Ord.Name(o)))
    end
    notify(o, old)
    changed()
  end
end
BF.OnMessage("O", function(data, sender) Ord.Receive(data, sender, false) end)

-- Renvoi des commandes en cours (connexion, arrivée d'un pont)
local function resendOpen()
  for _, o in pairs(db()) do
    -- simple renvoi (pas une action) : passe comme une copie relayée (« ZO »)
    if not FINAL[o.status] and (o.who == me() or o.crafter == me()) then BF.Send("ZO", Ord.Serialize(o)) end
  end
end
BF.OnMessage("P", function() C_Timer.After(4 + math.random() * 8, resendOpen) end)
-- Commandes faites ou modifiées sur Discord (boîte de réception écrite par le client du pont, lue au chargement)
local function loadInbox()
  local n = 0
  for _, data in ipairs((_G.BrowzForeverInbox or {}).orders or {}) do
    local o = type(data) == "string" and Ord.Parse(data)
    if o then
      local old = db()[o.id]
      old = old and { status = old.status } or nil
      if store(o) then
        BF.Send("ZO", data)                -- les autres membres la reçoivent aussi (copie relayée)
        notify(o, old)
        n = n + 1
      end
    end
  end
  if n > 0 then BF.Print(("%d commande(s) de craft reprise(s) de Discord."):format(n)); changed() end
end

local lf = CreateFrame("Frame")
lf:RegisterEvent("PLAYER_LOGIN")
lf:SetScript("OnEvent", function()
  C_Timer.After(12, function() if BF.active then loadInbox() end end)
  C_Timer.After(35, function() if BF.active then resendOpen() end end)
end)

-- Actions ----------------------------------------------------------------------------------------
function Ord.Create(prof, recipe, qty, why, piece, title)
  local now = GetServerTime()
  local o = { id = me() .. "-c" .. now, who = me(), t = now, prof = prof, recipe = recipe, qty = math.max(1, qty or 1),
    why = why, status = "ouverte", fee = 0, upd = now, piece = piece, title = title ~= "" and title or nil }
  db()[o.id] = o
  publish(o)
  changed()
  BF.Print(("Commande publiée : « %s ». Les artisans de la guilde la voient dans l'onglet Craft."):format(Ord.Name(o)))
  return o
end

-- Commande groupée (panier) : une commande par ligne, liées par l'identifiant « Nom-g<heure>-<ligne> ».
-- Pas de champ en plus : le Companion et les anciennes versions ne gardent que les 15 champs du message O ;
-- pour elles, ce sont des commandes séparées (avec le titre du groupe).
function Ord.GroupOf(o)
  local key, line = tostring(o and o.id or ""):match("^(.+%-g%d+)%-(%d+)$")
  return key, tonumber(line)
end
function Ord.CreateGroup(lines, why, title)
  if #lines == 0 then return end
  local now = GetServerTime()
  title = title ~= "" and title or nil
  for i, l in ipairs(lines) do
    local o = { id = ("%s-g%d-%d"):format(me(), now, i), who = me(), t = now, prof = l.prof, recipe = l.recipe,
      qty = math.max(1, l.qty or 1), why = why, status = "ouverte", fee = 0, upd = now, piece = l.piece, title = title }
    db()[o.id] = o
    publish(o)
  end
  changed()
  BF.Print(("Commande groupée publiée : « %s » (%d lignes). Les artisans de la guilde la voient dans l'onglet Craft.")
    :format(title or "sans titre", #lines))
end

function Ord.Take(o, fee)
  fee = math.max(0, math.floor(fee or 0))
  local _, kind = Craft.CanCraft(me(), o.prof, o.recipe)
  local note = (kind == "patron" and "L'artisan doit d'abord obtenir le patron (à farmer ensemble, à acheter à l'HV, ou payé par la commission)")
    or (kind == "apprendre" and "L'artisan doit d'abord apprendre la recette chez un maître") or false
  if fee > 0 then
    update(o, "proposee", { crafter = me(), fee = fee, note = note })
    BF.Print(("Offre envoyée à %s : « %s » contre %s. |cffffd100En attente de sa réponse|r (en jeu ou sur Discord) : "
      .. "tu seras prévenu quand il accepte."):format(short(o.who), Ord.Name(o), money(fee)))
  else
    update(o, "prise", { crafter = me(), fee = 0, note = note })
    BF.Print(("Tu prends « %s » pour %s, sans commission. Clique « Craft fait » une fois l'objet fabriqué.")
      :format(Ord.Name(o), short(o.who)))
  end
end
function Ord.AcceptFee(o) update(o, "prise") end
function Ord.RefuseFee(o) update(o, "ouverte", { crafter = false, fee = 0, note = false }) end
function Ord.GiveUp(o) o.made = nil; update(o, "ouverte", { crafter = false, fee = 0, note = false }) end
function Ord.Crafted(o)
  o.made = nil
  update(o, (o.fee or 0) > 0 and "fabriquee" or "payee")   -- sans commission : directement à livrer
end
function Ord.Paid(o) update(o, "payee") end
function Ord.Delivered(o, how)
  update(o, "livree")
  BF.Print(("Commande « %s » livrée à %s %s."):format(Ord.Name(o), short(o.who), how or ""))
end
function Ord.Cancel(o) update(o, "annulee") end

-- Demande de retrait des composants (artisan sans droits de retrait)
function Ord.RequestComponents(o)
  local items, any = {}, false
  for _, c in ipairs(Ord.Components(o)) do
    local n = math.min(c.n, c.bank)
    if n > 0 then items[c.id] = n; any = true end
  end
  if not any then BF.Print("Aucun composant de cette commande n'est en BDG."); return end
  BF.Requests.Create(items, ("Craft « %s » pour %s"):format(Ord.Name(o), short(o.who)))
end

-- Fenêtre « Nouvelle commande » : s'ouvre à côté de la fenêtre Browz Forever -------------------------
-- Grande icône de l'objet (infobulle du jeu), quantité, composants en icônes (infobulles, stock en BDG),
-- artisans, et une vraie zone de texte pour l'explication.
local NW_W = 340
local nw = CreateFrame("Frame", "BrowzForeverOrderNew", UIParent, "BasicFrameTemplateWithInset")
nw:SetSize(NW_W, 524); nw:SetFrameStrata("DIALOG"); nw:Hide()
BF.Win.Movable(nw, "orderNew", BF.Win.NextToMain); BF.Win.Side(nw)
tinsert(UISpecialFrames, "BrowzForeverOrderNew")
nw.title = nw:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); nw.title:SetPoint("TOP", 0, -5)
nw.title:SetText("Demande de craft")

nw.icon = Craft.ItemButton(nw, 44); nw.icon:SetPoint("TOPLEFT", 16, -34)
nw.name = nw:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
nw.name:SetPoint("TOPLEFT", nw.icon, "TOPRIGHT", 10, -2); nw.name:SetPoint("RIGHT", -14, 0); nw.name:SetJustifyH("LEFT")
nw.name:SetWordWrap(false)   -- une seule ligne : un nom long ne pousse plus le texte sur la pièce à enchanter
nw.sub = nw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nw.sub:SetPoint("TOPLEFT", nw.name, "BOTTOMLEFT", 0, -4); nw.sub:SetPoint("RIGHT", -14, 0); nw.sub:SetJustifyH("LEFT")
nw.hint = nw:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
nw.hint:SetPoint("TOPLEFT", nw.sub, "BOTTOMLEFT", 0, -2); nw.hint:SetText("Survole l'icône pour voir l'objet")

local qLabel = nw:CreateFontString(nil, "OVERLAY", "GameFontNormal"); qLabel:SetPoint("TOPLEFT", 18, -94)
qLabel:SetText("Quantité")
local minus = CreateFrame("Button", nil, nw, "UIPanelButtonTemplate"); minus:SetSize(22, 20)
minus:SetPoint("LEFT", qLabel, "RIGHT", 14, 0); minus:SetText("-")
nw.qty = CreateFrame("EditBox", nil, nw, "InputBoxTemplate")
nw.qty:SetSize(32, 20); nw.qty:SetPoint("LEFT", minus, "RIGHT", 8, 0); nw.qty:SetAutoFocus(false); nw.qty:SetNumeric(true)
nw.qty:SetJustifyH("CENTER")
local plus = CreateFrame("Button", nil, nw, "UIPanelButtonTemplate"); plus:SetSize(22, 20)
plus:SetPoint("LEFT", nw.qty, "RIGHT", 4, 0); plus:SetText("+")

-- enchantement : la pièce à enchanter (par défaut celle équipée à l'emplacement de l'enchantement).
-- Clic sur la pièce : une petite fenêtre montre les pièces possibles (portées et dans les sacs).
local pLabel = nw:CreateFontString(nil, "OVERLAY", "GameFontNormal"); pLabel:SetPoint("TOPLEFT", 18, -94)
pLabel:SetText("Pièce")
nw.pIcon = Craft.ItemButton(nw, 28); nw.pIcon:SetPoint("LEFT", pLabel, "RIGHT", 14, 0)
nw.pText = nw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nw.pText:SetPoint("LEFT", nw.pIcon, "RIGHT", 6, 0); nw.pText:SetWidth(220); nw.pText:SetJustifyH("LEFT"); nw.pText:SetWordWrap(true)
local SLOT_TOKENS = { [1] = "HEADSLOT", [3] = "SHOULDERSLOT", [5] = "CHESTSLOT", [6] = "WAISTSLOT", [7] = "LEGSSLOT",
  [8] = "FEETSLOT", [9] = "WRISTSLOT", [10] = "HANDSSLOT", [15] = "BACKSLOT", [16] = "MAINHANDSLOT", [17] = "SECONDARYHANDSLOT" }
local function showPiece()
  local p = nw.pick
  local slot = (p and p.slot) or nw.slot
  nw.pIcon:SetItem(p and p.item)
  if not (p and p.item) then nw.pIcon.icon:SetTexture(select(2, GetInventorySlotInfo(SLOT_TOKENS[slot] or "MAINHANDSLOT"))) end
  local name = p and p.item and C_Item.GetItemInfo(p.item)
  if p and p.item then
    nw.pText:SetText((name or "…") .. (p.equipped and " |cff999999(portée)|r" or " |cff999999(dans les sacs)|r")
      .. "\n|cff4fa3ffClic : choisir une autre pièce|r")
  else
    nw.pText:SetText("|cffff9933Aucune pièce possible (" .. (Ord.SLOT_NAMES[slot] or "?") .. ") sur toi ni dans tes sacs.|r")
  end
  nw.piece = slot and (slot .. ":" .. ((p and p.item) or "")) or nil
end

local picker = CreateFrame("Frame", "BrowzForeverPiecePicker", UIParent, "BackdropTemplate")
nw:HookScript("OnHide", function() picker:Hide() end)
picker:SetFrameStrata("FULLSCREEN_DIALOG"); picker:Hide(); picker:EnableMouse(true)
picker:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                     tile = true, tileSize = 16, edgeSize = 14, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
picker:SetBackdropColor(0, 0, 0, 0.95)
picker.title = picker:CreateFontString(nil, "OVERLAY", "GameFontNormal"); picker.title:SetPoint("TOPLEFT", 10, -8)
picker.btns = {}
local PICK_COLS, PICK_SIZE = 6, 36
local function openPicker()
  local list = Ord.PieceCandidates(nw.recipe)
  picker.title:SetText(("Pièce à enchanter (%s)"):format(Ord.SLOT_NAMES[nw.slot] or "?"))
  for i, b in ipairs(picker.btns) do b:Hide() end
  for i, c in ipairs(list) do
    local b = picker.btns[i]
    if not b then
      b = Craft.ItemButton(picker, PICK_SIZE)
      b.tag = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.tag:SetPoint("TOP", b, "BOTTOM", 0, -1)
      b:HookScript("OnClick", function(self)
        if IsModifiedClick("CHATLINK") then return end
        nw.pick = self.cand; showPiece(); picker:Hide()
      end)
      picker.btns[i] = b
    end
    local col, row = (i - 1) % PICK_COLS, math.floor((i - 1) / PICK_COLS)
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", 10 + col * (PICK_SIZE + 8), -28 - row * (PICK_SIZE + 16))
    b:SetItem(c.item); b.cand = c
    b.tag:SetText(c.equipped and "portée" or "")
    b:Show()
  end
  local n = math.max(1, #list)
  local cols, rows = math.min(n, PICK_COLS), math.ceil(n / PICK_COLS)
  picker:SetSize(math.max(200, 20 + cols * (PICK_SIZE + 8)), 38 + rows * (PICK_SIZE + 16) + (#list == 0 and 20 or 0))
  picker.empty = picker.empty or picker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  picker.empty:SetPoint("TOPLEFT", 10, -30)
  picker.empty:SetText(#list == 0 and "Rien sur toi ni dans tes sacs." or "")
  picker:ClearAllPoints(); picker:SetPoint("TOPLEFT", nw.pIcon, "BOTTOMLEFT", -4, -4)
  picker:Show()
end
nw.pIcon:HookScript("OnClick", function() if not IsModifiedClick("CHATLINK") then if picker:IsShown() then picker:Hide() else openPicker() end end end)
nw:HookScript("OnHide", function() picker:Hide() end)
local pieceBtn = CreateFrame("Button", nil, nw); pieceBtn:SetAllPoints(nw.pText)
pieceBtn:SetScript("OnClick", function() if picker:IsShown() then picker:Hide() else openPicker() end end)
local pieceWidgets = { pLabel, nw.pIcon, nw.pText, pieceBtn }

local cLabel = nw:CreateFontString(nil, "OVERLAY", "GameFontNormal"); cLabel:SetPoint("TOPLEFT", 18, -124)
cLabel:SetText("Composants")
local cHint = nw:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); cHint:SetPoint("LEFT", cLabel, "RIGHT", 8, 0)
cHint:SetText(Craft.COMP_LEGEND)
nw.comps = {}
for i = 1, 8 do
  local col, line = (i - 1) % 2, math.floor((i - 1) / 2)
  local b = Craft.ItemButton(nw, 28)
  b:SetPoint("TOPLEFT", 18 + col * 156, -142 - line * 34)
  b.label = nw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.label:SetPoint("TOPLEFT", b, "TOPRIGHT", 6, -1); b.label:SetWidth(118); b.label:SetJustifyH("LEFT"); b.label:SetWordWrap(false)
  b.stock = nw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.stock:SetPoint("BOTTOMLEFT", b, "BOTTOMRIGHT", 6, 1)
  b:Hide()
  nw.comps[i] = b
end
nw.compState = nw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nw.compState:SetPoint("TOPLEFT", 18, -282); nw.compState:SetPoint("RIGHT", -14, 0)
nw.compState:SetJustifyH("LEFT"); nw.compState:SetJustifyV("TOP"); nw.compState:SetSpacing(2)

nw.who = nw:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nw.who:SetPoint("TOPLEFT", nw.compState, "BOTTOMLEFT", 0, -6); nw.who:SetPoint("RIGHT", -14, 0)
nw.who:SetJustifyH("LEFT"); nw.who:SetWordWrap(true)

-- titre perso (facultatif)
local tLabel = nw:CreateFontString(nil, "OVERLAY", "GameFontNormal")
tLabel:SetPoint("BOTTOMLEFT", 18, 150); tLabel:SetText("Titre")
local tHint = nw:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); tHint:SetPoint("LEFT", tLabel, "RIGHT", 8, 0)
tHint:SetText("(facultatif)")
nw.titleBox = CreateFrame("EditBox", nil, nw, "InputBoxTemplate")
nw.titleBox:SetSize(NW_W - 120, 20); nw.titleBox:SetPoint("BOTTOMLEFT", 24, 124)
local clearTitle = CreateFrame("Button", nil, nw, "UIPanelButtonTemplate"); clearTitle:SetSize(70, 22)
clearTitle:SetPoint("LEFT", nw.titleBox, "RIGHT", 6, 0); clearTitle:SetText("Effacer")
clearTitle:SetScript("OnClick", function() nw.titleBox:SetText(""); nw.titleBox:SetFocus() end)
nw.titleBox:SetAutoFocus(false); nw.titleBox:SetMaxLetters(60)
nw.titleBox:SetScript("OnEscapePressed", nw.titleBox.ClearFocus)
nw.titleBox:SetScript("OnEnterPressed", nw.titleBox.ClearFocus)

-- zone de texte (plusieurs lignes à l'écran, envoyée sur une seule)
local wLabel = nw:CreateFontString(nil, "OVERLAY", "GameFontNormal")
wLabel:SetPoint("BOTTOMLEFT", 18, 104); wLabel:SetText("Explication")
local wHint = nw:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); wHint:SetPoint("LEFT", wLabel, "RIGHT", 8, 0)
wHint:SetText("(pour qui, pourquoi, délai…)")
local box = CreateFrame("Frame", nil, nw, "BackdropTemplate")
box:SetPoint("BOTTOMLEFT", 16, 42); box:SetPoint("BOTTOMRIGHT", -16, 42); box:SetHeight(58)
box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                  tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
box:SetBackdropColor(0, 0, 0, 0.6); box:SetBackdropBorderColor(0.6, 0.6, 0.6)
nw.why = CreateFrame("EditBox", nil, box)
nw.why:SetMultiLine(true); nw.why:SetAutoFocus(false); nw.why:SetMaxLetters(150)
nw.why:SetFontObject(ChatFontNormal); nw.why:SetPoint("TOPLEFT", 8, -6); nw.why:SetPoint("BOTTOMRIGHT", -8, 6)
nw.why:SetWidth(NW_W - 48)
nw.why.count = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); nw.why.count:SetPoint("BOTTOMRIGHT", -6, 4)
box:EnableMouse(true); box:SetScript("OnMouseDown", function() nw.why:SetFocus() end)

local send = CreateFrame("Button", nil, nw, "UIPanelButtonTemplate"); send:SetSize(120, 24)
send:SetPoint("BOTTOMRIGHT", -14, 12); send:SetText("Publier la demande")
-- « Effacer » : vide l'explication
local clearBtn = CreateFrame("Button", nil, nw, "UIPanelButtonTemplate"); clearBtn:SetSize(70, 24)
clearBtn:SetPoint("BOTTOMLEFT", 14, 12); clearBtn:SetText("Effacer")
clearBtn:SetScript("OnClick", function()
  nw.why:SetText(""); nw.why:SetFocus()
end)
-- « Au panier » : la ligne rejoint le panier (commande groupée, Basket.lua) ; fermer = la croix ou Échap
local toBasket = CreateFrame("Button", nil, nw, "UIPanelButtonTemplate"); toBasket:SetSize(110, 24)
toBasket:SetPoint("RIGHT", send, "LEFT", -6, 0); toBasket:SetText("Au panier")

local function itemName(id)
  local n = C_Item.GetItemInfo(id)
  if not n and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
  return n or ("objet " .. id)
end

local function refreshNew()
  if not nw.prof then return end
  if nw.prof == 333 and nw.slot then showPiece() end   -- (nom de l'objet chargé entre-temps)
  local q = math.max(1, tonumber(nw.qty:GetText()) or 1)
  local o = { prof = nw.prof, recipe = nw.recipe, qty = q }
  local list, all = Ord.Components(o)
  for i, b in ipairs(nw.comps) do
    local c = list[i]
    if c then
      b:SetItem(c.id, c.n)
      b.label:SetText(itemName(c.id))
      b.stock:SetText(("%s%d|r |cff999999· BDG %d · sacs %d|r"):format(Craft.CompColor(c.n, c.bank, bagCount(c.id)), c.n, c.bank,
        bagCount(c.id)))
      b:Show(); b.label:Show(); b.stock:Show()
    else
      b:Hide(); b.label:Hide(); b.stock:Hide()
    end
  end
  if #list == 0 then
    nw.compState:SetText("|cff999999Composants inconnus pour cette recette.|r")
  elseif all then
    nw.compState:SetText("|cff4fa3ffTout est en BDG : ces composants serviront pour ta commande.|r")
  else
    nw.compState:SetText("|cffff9933Il manque des composants en BDG.|r Dépose-les (la commande se met à jour toute " ..
      "seule), ou l'artisan s'en chargera, éventuellement contre une commission.")
  end
  local names = {}
  for i, w in ipairs(Craft.CraftersFor(nw.prof, nw.recipe)) do
    if i > 4 then names[#names + 1] = "…"; break end
    names[#names + 1] = Craft.Short(w.name) .. (Craft.KIND_TAG[w.kind] or "")
  end
  nw.who:SetText("|cffffd100Artisans :|r " .. (#names > 0 and table.concat(names, ", ") or "aucun connu"))
end
nw.qty:SetScript("OnTextChanged", refreshNew)
minus:SetScript("OnClick", function() nw.qty:SetText(math.max(1, (tonumber(nw.qty:GetText()) or 1) - 1)) end)
plus:SetScript("OnClick", function() nw.qty:SetText(math.min(99, (tonumber(nw.qty:GetText()) or 1) + 1)) end)
nw.why:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
nw.why:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)   -- pas de retour à la ligne : une seule ligne envoyée
nw.why:SetScript("OnTextChanged", function(self) self.count:SetText(#(self:GetText() or "") .. "/150") end)
nw.qty:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
send:SetScript("OnClick", function()
  local why = strtrim(((nw.why:GetText() or ""):gsub("[\r\n]+", " ")))
  if why == "" then BF.Print("Ajoute une petite explication à ta commande."); nw.why:SetFocus(); return end
  if nw.prof == 333 and not (nw.pick and nw.pick.item) then
    BF.Print("Choisis la pièce à enchanter (portée ou dans tes sacs)."); return
  end
  Ord.Create(nw.prof, nw.recipe, tonumber(nw.qty:GetText()) or 1, why, nw.prof == 333 and nw.piece or nil,
    (function()
      local t = strtrim(((nw.titleBox:GetText() or ""):gsub("[%^;,~|#@]", " ")))
      return t ~= nw.autoTitle and t or ""
    end)())
  nw:Hide()
  if Ord.ShowOrders then Ord.ShowOrders() end
end)
toBasket:SetScript("OnClick", function()
  if nw.prof == 333 and not (nw.pick and nw.pick.item) then
    BF.Print("Choisis la pièce à enchanter (portée ou dans tes sacs)."); return
  end
  if not Ord.AddToBasket then return end
  local why = strtrim(((nw.why:GetText() or ""):gsub("[\r\n]+", " ")))
  Ord.AddToBasket({ prof = nw.prof, recipe = nw.recipe, qty = nw.prof == 333 and 1 or (tonumber(nw.qty:GetText()) or 1),
    piece = nw.prof == 333 and nw.piece or nil }, why)
  nw:Hide()
end)

function Ord.OpenNew(prof, recipe)
  nw.prof, nw.recipe = prof, recipe
  nw.icon:SetRecipe(prof, recipe)
  nw.name:SetText(Craft.RecipeName(prof, recipe))
  local L = Craft.Lib()
  nw.sub:SetText(("%s · niveau %s · %s"):format(Craft.PROF_NAMES[prof] or prof, (L and L:GetRequiredSkill(prof, recipe)) or "?",
    Craft.CategoryOf(prof, recipe)))
  nw.qty:SetText("1"); nw.why:SetText("")
  nw.autoTitle = Craft.RecipeName(prof, recipe) or ""      -- titre automatique = pas de titre perso
  nw.titleBox:SetText(nw.autoTitle); nw.titleBox:SetCursorPosition(0)
  -- enchantement : une pièce, pas de quantité
  local single = prof == 333
  for _, w in ipairs({ qLabel, minus, plus, nw.qty }) do w:SetShown(not single) end
  for _, w in ipairs(pieceWidgets) do w:SetShown(single) end
  nw.piece, nw.pick = nil, nil
  if single then
    nw.slot = Ord.SlotFor(recipe)
    nw.pick = Ord.PieceCandidates(recipe)[1]     -- par défaut : la pièce portée
    showPiece()
  end
  -- collée à droite de la fenêtre Browz Forever (ou là où le joueur l'a déplacée)
  BF.Win.Place(nw)
  refreshNew()
  nw:Show(); BF.Win.Raise(nw)
  nw.why:SetFocus()
end
local nwItems = CreateFrame("Frame")
nwItems:RegisterEvent("GET_ITEM_INFO_RECEIVED")
nwItems:RegisterEvent("BAG_UPDATE_DELAYED")
nwItems:SetScript("OnEvent", function() if nw:IsShown() then refreshNew() end end)

-- Commission : petite fenêtre de saisie (en pièces d'or)
StaticPopupDialogs["BROWZFOREVER_COMMISSION"] = {
  text = "Commission pour « %s » ?\n(en pièces d'or, 0 = gratuit)",
  button1 = "Prendre la commande", button2 = CANCEL or "Annuler",
  hasEditBox = true, editBoxWidth = 80,
  OnShow = function(self)
    local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
    if eb then eb:SetText("0"); eb:SetFocus(); eb:HighlightText() end
  end,
  OnAccept = function(self, o)
    o = o or self.data
    local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
    -- (gsub renvoie 2 valeurs : sans les parenthèses, tonumber prenait la 2e comme base et plantait)
    local txt = (((eb and eb:GetText()) or "0"):gsub(",", "."))
    local po = tonumber(txt) or 0
    if not o then BF.Print("Commande introuvable : rouvre l'onglet Craft et réessaie."); return end
    local ok, err = pcall(Ord.Take, o, math.floor(math.max(0, po) * 10000 + 0.5))
    if not ok then BF.Print("Impossible de prendre la commande : " .. tostring(err)) end
  end,
  EditBoxOnEnterPressed = function(eb)
    -- la fenêtre de dialogue : le parent direct, ou plus haut selon les versions du jeu
    local p = eb:GetParent()
    while p and not p.which and p.GetParent do p = p:GetParent() end
    p = p or eb:GetParent()
    StaticPopupDialogs["BROWZFOREVER_COMMISSION"].OnAccept(p, p.data); p:Hide()
  end,
  EditBoxOnEscapePressed = function(eb)
    local p = eb:GetParent()
    while p and not p.which and p.GetParent do p = p:GetParent() end
    if p then p:Hide() end
  end,
  timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

-- Fabrication : validée par le jeu, pas sur parole ----------------------------------------------------
-- Chaque craft réussi de la recette (UNIT_SPELLCAST_SUCCEEDED : l'identifiant de recette EST le sort) compte ;
-- quand la quantité est atteinte, la commande passe toute seule à « fabriquée ». Si l'objet est déjà dans les sacs
-- (fabriqué avant, ou acheté), « Craft fait » reste possible.
local function remaining(o) return math.max(0, (o.qty or 1) - (o.made or 0)) end
function Ord.HasCrafted(o)
  local item = Craft.CraftedItem(o.prof, o.recipe)
  return item ~= nil and bagCount(item) >= (o.qty or 1)
end
function Ord.Remaining(o) return remaining(o) end

function Ord.Craft(o)
  local T = C_TradeSkillUI
  local left = remaining(o)
  if left <= 0 then Ord.Crafted(o); return end
  local missing = {}
  for _, g in ipairs(Craft.Reagents(o.prof, o.recipe)) do
    local need, have = g.n * left, bagCount(g.id)
    if have < need then missing[#missing + 1] = ("%d × %s"):format(need - have, itemName(g.id)) end
  end
  if #missing > 0 then
    BF.Print("Il te manque dans les sacs : " .. table.concat(missing, ", ") ..
      " (« Demander les composants » pour ceux qui sont en BDG).")
  end
  local open = false
  if T and T.IsTradeSkillReady and T.IsTradeSkillReady() and not (T.IsTradeSkillLinked and T.IsTradeSkillLinked()) then
    local ok, base = pcall(T.GetBaseProfessionInfo)
    open = ok and base ~= nil and base.professionID == o.prof
  end
  if not open then
    local opened = (T and T.OpenRecipe and pcall(T.OpenRecipe, o.recipe)) or (T and T.OpenTradeSkill and pcall(T.OpenTradeSkill, o.prof))
    BF.Print(opened and "Fenêtre de métier ouverte : reclique « Fabriquer », ou « Créer » dans la fenêtre du jeu."
      or ("Ouvre ta fenêtre de %s et fabrique « %s » : la commande se valide toute seule.")
        :format(Craft.PROF_NAMES[o.prof] or "métier", Craft.RecipeName(o.prof, o.recipe)))
    return
  end
  if #missing > 0 then return end
  if T.CraftRecipe and pcall(T.CraftRecipe, o.recipe, left) then return end
  BF.Print("Lance le craft avec « Créer » dans la fenêtre de métier : la commande se valide toute seule.")
end

local castFrame = CreateFrame("Frame")
castFrame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
castFrame:SetScript("OnEvent", function(_, _, _, _, spellID)
  if not BF.active or not spellID then return end
  for _, o in pairs(db()) do
    if o.crafter == me() and o.status == "prise" and o.recipe == spellID then
      o.made = (o.made or 0) + 1
      if o.made >= (o.qty or 1) then
        BF.Print(("« %s » fabriquée pour %s : %s"):format(Ord.Name(o), short(o.who),
          (o.fee or 0) > 0 and "en attente de sa commission, puis livre-la." or "livre-la (boîte aux lettres ou échange)."))
        Ord.Crafted(o)
      else
        BF.Print(("« %s » : %d/%d fabriqué(s)."):format(Craft.RecipeName(o.prof, o.recipe), o.made, o.qty or 1))
        changed()
      end
      return
    end
  end
end)

-- Boutons d'une commande selon mon rôle et l'étape : { b1 = {texte, fn}, b2 = …, b3 = … }
local function actionsFor(o)
  local a, s = {}, o.status
  local mine, crafting = o.who == me(), o.crafter == me()
  if mine then
    if s == "proposee" then
      a.b1 = { "Accepter", function() Ord.AcceptFee(o) end }
      a.b2 = { "Refuser", function() Ord.RefuseFee(o) end }
    elseif not FINAL[s] and s ~= "payee" then
      a.b1 = { "Annuler", function() Ord.Cancel(o) end }
    end
    if s == "fabriquee" and (o.fee or 0) > 0 then
      a.b3 = { "Payer (boîte aux lettres)", function()
        BF.Print(("Va à la boîte aux lettres : le courrier de %s pour %s sera prêt tout seul."):format(money(o.fee), short(o.crafter)))
      end }
    end
  elseif crafting then
    if s == "prise" and Ord.IsEnchant(o) then
      a.b1 = { "Comment enchanter ?", function()
        BF.Print(("Ouvre un échange avec %s : sa pièce se met toute seule dans la case du bas (« Ne sera pas échangé »), "
          .. "puis clique sur le bouton |cffffd100Enchanter|r sous la fenêtre d'échange, et validez l'échange."):format(short(o.who)))
      end }
    elseif s == "prise" then
      if Ord.HasCrafted(o) then
        a.b1 = { "Craft fait", function() Ord.Crafted(o) end }
      else
        a.b1 = { ("Fabriquer (%d/%d)"):format(o.made or 0, o.qty or 1), function() Ord.Craft(o) end }
      end
      a.b2 = { "Abandonner", function() Ord.GiveUp(o) end }
      a.b3 = { "Demander les composants", function() Ord.RequestComponents(o) end }
    elseif s == "proposee" then
      a.b2 = { "Retirer l'offre", function() Ord.GiveUp(o) end }
    elseif s == "payee" then
      a.b3 = { "Livrer (boîte aux lettres)", function()
        BF.Print(("Va à la boîte aux lettres : le courrier pour %s sera prêt tout seul."):format(short(o.who)))
      end }
    end
  elseif s == "ouverte" and Craft.CanCraft(me(), o.prof, o.recipe) then
    a.b1 = { "Je m'en charge", function() StaticPopup_Show("BROWZFOREVER_COMMISSION", Ord.Name(o), nil, o) end }
  end
  if BF.IsOfficer() and s == "validation" then
    a.b1 = { "Valider", function() update(o, (o.fee or 0) > 0 and "proposee" or "prise") end }
    a.b2 = { "Refuser", function() update(o, "ouverte", { crafter = false, fee = 0, note = false }) end }
  elseif BF.IsOfficer() and not mine and not crafting and not FINAL[s] then
    a.b2 = { "Annuler (officier)", function() Ord.Cancel(o) end }
  end
  return a
end
Ord.ActionsFor = actionsFor

-- Fenêtre d'une commande (clic dans la liste) : à droite de Browz Forever, icônes et infobulles ----------
local ov = CreateFrame("Frame", "BrowzForeverOrderView", UIParent, "BasicFrameTemplateWithInset")
ov:SetSize(340, 480); ov:SetFrameStrata("DIALOG"); ov:Hide()
BF.Win.Movable(ov, "orderView", BF.Win.NextToMain); BF.Win.Side(ov)
tinsert(UISpecialFrames, "BrowzForeverOrderView")
ov.title = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); ov.title:SetPoint("TOP", 0, -5)
ov.title:SetText("Commande de craft")
ov.icon = Craft.ItemButton(ov, 44); ov.icon:SetPoint("TOPLEFT", 16, -34)
ov.name = ov:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
ov.name:SetPoint("TOPLEFT", ov.icon, "TOPRIGHT", 10, -2); ov.name:SetPoint("RIGHT", -14, 0); ov.name:SetJustifyH("LEFT")
ov.sub = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
ov.sub:SetPoint("TOPLEFT", ov.name, "BOTTOMLEFT", 0, -4); ov.sub:SetPoint("RIGHT", -14, 0); ov.sub:SetJustifyH("LEFT")
ov.info = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
ov.info:SetPoint("TOPLEFT", 18, -88); ov.info:SetPoint("RIGHT", -16, 0)
ov.info:SetJustifyH("LEFT"); ov.info:SetJustifyV("TOP"); ov.info:SetSpacing(3)
ov.cLabel = ov:CreateFontString(nil, "OVERLAY", "GameFontNormal")
ov.cLabel:SetPoint("TOPLEFT", ov.info, "BOTTOMLEFT", 0, -12); ov.cLabel:SetText("Composants")
ov.cHint = ov:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); ov.cHint:SetPoint("LEFT", ov.cLabel, "RIGHT", 8, 0)
ov.cHint:SetText(Craft.COMP_LEGEND)
ov.comps = {}
for i = 1, 8 do
  local col, line = (i - 1) % 2, math.floor((i - 1) / 2)
  local b = Craft.ItemButton(ov, 28)
  b:SetPoint("TOPLEFT", ov.cLabel, "BOTTOMLEFT", col * 156, -8 - line * 34)
  b.label = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.label:SetPoint("TOPLEFT", b, "TOPRIGHT", 6, -1); b.label:SetWidth(118); b.label:SetJustifyH("LEFT"); b.label:SetWordWrap(false)
  b.stock = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.stock:SetPoint("BOTTOMLEFT", b, "BOTTOMRIGHT", 6, 1)
  b:Hide(); b.label:Hide(); b.stock:Hide()
  ov.comps[i] = b
end
ov.b1 = CreateFrame("Button", nil, ov, "UIPanelButtonTemplate"); ov.b1:SetSize(140, 24); ov.b1:SetPoint("BOTTOMRIGHT", -14, 12)
ov.b2 = CreateFrame("Button", nil, ov, "UIPanelButtonTemplate"); ov.b2:SetSize(140, 24); ov.b2:SetPoint("RIGHT", ov.b1, "LEFT", -6, 0)
ov.b3 = CreateFrame("Button", nil, ov, "UIPanelButtonTemplate"); ov.b3:SetSize(286, 24); ov.b3:SetPoint("BOTTOMRIGHT", ov.b1, "TOPRIGHT", 0, 4)

local function fillView()
  local o = ov.id and db()[ov.id]
  if not o then ov:Hide(); return end
  ov.icon:SetRecipe(o.prof, o.recipe)
  ov.name:SetText(Ord.Name(o))
  local L = Craft.Lib()
  ov.sub:SetText(("%s · niveau %s · %s"):format(Craft.PROF_NAMES[o.prof] or o.prof,
    (L and L:GetRequiredSkill(o.prof, o.recipe)) or "?", Craft.CategoryOf(o.prof, o.recipe)))
  local lines = {
    "Statut : " .. Ord.StatusText(o),
    ("Quantité : |cffffffff%d|r"):format(o.qty or 1),
    ("Demandée par |cffffffff%s|r le %s"):format(short(o.who), date("%d/%m à %H:%M", o.t)),
  }
  if o.title then table.insert(lines, 1, "Recette : |cffffffff" .. Ord.RecipeLabel(o) .. "|r") end
  if o.crafter then lines[#lines + 1] = "Artisan : |cffffffff" .. short(o.crafter) .. "|r" end
  if (o.fee or 0) > 0 then lines[#lines + 1] = "Commission : " .. money(o.fee) end
  if o.crafter == me() and o.status == "prise" then
    lines[#lines + 1] = ("Fabriqué : |cffffffff%d / %d|r (compté tout seul à chaque craft)"):format(o.made or 0, o.qty or 1)
  end
  if o.piece then lines[#lines + 1] = "Pièce à enchanter : |cffffffff" .. (Ord.PieceText(o) or "?") .. "|r" end
  if o.why then lines[#lines + 1] = "|cffffd100Explication :|r " .. o.why end
  if o.note then lines[#lines + 1] = "|cffff9933" .. o.note .. "|r" end
  local whyNot = o.status == "ouverte" and o.who ~= me() and Craft.WhyNot(me(), o.prof, o.recipe)
  if whyNot then lines[#lines + 1] = "|cffff5555Tu ne peux pas la prendre :|r " .. whyNot end
  ov.info:SetText(table.concat(lines, "\n"))
  local list = Ord.Components(o)
  for i, b in ipairs(ov.comps) do
    local c = list[i]
    if c then
      b:SetItem(c.id, c.n); b.label:SetText(itemName(c.id))
      b.stock:SetText(("%s%d|r |cff999999· BDG %d · sacs %d|r"):format(Craft.CompColor(c.n, c.bank, bagCount(c.id)), c.n, c.bank, bagCount(c.id)))
      b:Show(); b.label:Show(); b.stock:Show()
    else b:Hide(); b.label:Hide(); b.stock:Hide() end
  end
  local a = actionsFor(o)
  for _, k in ipairs({ "b1", "b2", "b3" }) do
    local act, btn = a[k], ov[k]
    if act then btn:SetText(act[1]); btn:SetScript("OnClick", function() act[2](); C_Timer.After(0.2, fillView) end); btn:Show()
    else btn:Hide() end
  end
end

function Ord.OpenView(o)
  if not o then return end
  ov.id = o.id
  if not ov:IsShown() then BF.Win.Place(ov) end
  fillView()
  ov:Show(); BF.Win.Raise(ov)
end
Ord.OnChange(function() if ov:IsShown() then fillView() end end)
local ovBags = CreateFrame("Frame")
ovBags:RegisterEvent("BAG_UPDATE_DELAYED")
ovBags:RegisterEvent("GET_ITEM_INFO_RECEIVED")
ovBags:SetScript("OnEvent", function() if ov:IsShown() then fillView() end end)

-- Vue « Commandes » dans l'onglet Craft ------------------------------------------------------------
local panel = BF.CraftPanel
if not panel or not Craft.RecipesView then return end
local recipesView = Craft.RecipesView
local view = CreateFrame("Frame", nil, panel)
view:SetAllPoints(panel); view:Hide()

-- bascule Recettes / Commandes (en haut à droite)
local modeBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
modeBtn:SetSize(120, 20); modeBtn:SetPoint("TOPRIGHT", -14, -30)
local function setMode(orders)
  BrowzForeverDB.ui.craftMode = orders and "commandes" or "recettes"
  recipesView:SetShown(not orders); view:SetShown(orders)
  modeBtn:SetText(orders and "Voir les recettes" or "Voir les commandes")
end
modeBtn:SetScript("OnClick", function() setMode(not view:IsShown()) end)
panel:HookScript("OnShow", function() setMode(BrowzForeverDB.ui.craftMode == "commandes") end)
function Ord.ShowOrders() if BF.OpenMain then BF.OpenMain("craft") end; setMode(true) end

local LIST_W, ROW_H, ROWS = 300, 30, 9
local title = view:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", 20, -32); title:SetJustifyH("LEFT"); title:SetWordWrap(false); title:SetText("Commandes de craft")
local hint = view:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hint:SetPoint("TOPLEFT", 20, -56); hint:SetWidth(LIST_W); hint:SetJustifyH("LEFT")
hint:SetText("Ouvertes, en cours, et tes commandes terminées récentes")

local rows, list, selected = {}, {}, nil
for i = 1, ROWS do
  local r = CreateFrame("Button", nil, view)
  r:SetSize(LIST_W, ROW_H - 2); r:SetPoint("TOPLEFT", 20, -74 - (i - 1) * ROW_H)
  r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  r.sel = r:CreateTexture(nil, "BACKGROUND"); r.sel:SetAllPoints(); r.sel:SetColorTexture(1, 0.82, 0, 0.15); r.sel:Hide()
  r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(22, 22); r.icon:SetPoint("LEFT", 2, 0)
  r.top = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.top:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 1); r.top:SetPoint("RIGHT", -4, 0); r.top:SetJustifyH("LEFT")
  r.top:SetWordWrap(false); r.top:SetMaxLines(1)
  r.bot = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.bot:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, -1); r.bot:SetPoint("RIGHT", -4, 0); r.bot:SetJustifyH("LEFT")
  r.bot:SetWordWrap(false); r.bot:SetMaxLines(1)
  r:Hide()
  rows[i] = r
end
local scroll = CreateFrame("Slider", nil, view, "UIPanelScrollBarTemplate")
scroll:SetPoint("TOPLEFT", rows[1], "TOPRIGHT", 4, -16)
scroll:SetPoint("BOTTOMLEFT", rows[ROWS], "BOTTOMRIGHT", 4, 16)
scroll:SetScript("OnValueChanged", function() end)   -- remplacée plus bas ; celle du modèle provoque une erreur
scroll:SetMinMaxValues(0, 0); scroll:SetValueStep(1); scroll:SetObeyStepOnDrag(true); scroll:SetValue(0)

local DX = LIST_W + 48
local dTitle = view:CreateFontString(nil, "OVERLAY", "GameFontNormal")
dTitle:SetPoint("TOPLEFT", DX, -58); dTitle:SetPoint("RIGHT", -16, 0); dTitle:SetJustifyH("LEFT")
local dText = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dText:SetPoint("TOPLEFT", dTitle, "BOTTOMLEFT", 0, -8); dText:SetPoint("RIGHT", -16, 0)
dText:SetJustifyH("LEFT"); dText:SetJustifyV("TOP"); dText:SetSpacing(2)
local b1 = CreateFrame("Button", nil, view, "UIPanelButtonTemplate"); b1:SetSize(110, 22); b1:SetPoint("BOTTOMRIGHT", -14, 14)
local b2 = CreateFrame("Button", nil, view, "UIPanelButtonTemplate"); b2:SetSize(110, 22); b2:SetPoint("RIGHT", b1, "LEFT", -6, 0)
local b3 = CreateFrame("Button", nil, view, "UIPanelButtonTemplate"); b3:SetSize(190, 22); b3:SetPoint("BOTTOMRIGHT", b1, "TOPRIGHT", 0, 4)

local history = false   -- false : commandes en cours ; true : historique (livrées, annulées)
local function visible(o)
  if FINAL[o.status] then
    return history and (o.who == me() or o.crafter == me() or BF.IsOfficer()) and GetServerTime() - (o.upd or 0) < 30 * DAY
  end
  if history then return false end
  if o.status == "ouverte" then return o.who == me() or Craft.CanCraft(me(), o.prof, o.recipe) or BF.IsOfficer() end
  return true
end
local histBtn = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
histBtn:SetSize(110, 20); histBtn:SetPoint("TOPRIGHT", -140, -30)
local trackBtn = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
trackBtn:SetSize(130, 20); trackBtn:SetPoint("RIGHT", histBtn, "LEFT", -6, 0); trackBtn:SetText("Suivi composants")
trackBtn:SetScript("OnClick", function() if BF.ToggleTracker then BF.ToggleTracker() end end)
title:SetPoint("RIGHT", trackBtn, "LEFT", -8, 0)   -- le titre s'arrête avant les boutons
-- panier (commande groupée, Basket.lua) : sous la liste
local basketBtn = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
basketBtn:SetSize(130, 22); basketBtn:SetPoint("BOTTOMLEFT", 20, 14)
basketBtn:SetScript("OnClick", function() if Ord.OpenBasket then Ord.OpenBasket() end end)

local function setButton(b, text, fn)
  if text then b:SetText(text); b:SetScript("OnClick", fn); b:Show() else b:Hide() end
end

local function showDetail()
  local o = selected and db()[selected]
  setButton(b1); setButton(b2); setButton(b3)
  if not o then
    dTitle:SetText("")
    dText:SetText("|cffaaaaaaChoisis une commande.\n\nPour en passer une : « Voir les recettes », choisis une recette, puis " ..
      "« Demander ce craft ».|r")
    return
  end
  dTitle:SetText(Ord.Name(o))
  local lines = {
    ("Demandée par %s le %s"):format(short(o.who), date("%d/%m à %H:%M", o.t)),
    "Statut : " .. Ord.StatusText(o),
  }
  if o.title then table.insert(lines, 1, "Recette : " .. Ord.RecipeLabel(o)) end
  if o.crafter then lines[#lines + 1] = "Artisan : " .. short(o.crafter) end
  if (o.fee or 0) > 0 then lines[#lines + 1] = "Commission : " .. money(o.fee) end
  if o.piece then lines[#lines + 1] = "Pièce à enchanter : |cffffffff" .. (Ord.PieceText(o) or "?") .. "|r" end
  if o.why then lines[#lines + 1] = "|cffffd100Explication :|r " .. o.why end
  if o.note then lines[#lines + 1] = "|cffff9933" .. o.note .. "|r" end
  local whyNot = o.status == "ouverte" and o.who ~= me() and Craft.WhyNot(me(), o.prof, o.recipe)
  if whyNot then lines[#lines + 1] = "|cffff5555Tu ne peux pas la prendre :|r " .. whyNot end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "|cffffd100Composants|r (il en faut · BDG/sacs)"
  local comps, all = Ord.Components(o)
  for _, c in ipairs(comps) do
    lines[#lines + 1] = ("%s%d × %s|r  (%d/%d)"):format(Craft.CompColor(c.n, c.bank, bagCount(c.id)), c.n, itemName(c.id), c.bank,
      bagCount(c.id))
  end
  lines[#lines + 1] = Craft.COMP_LEGEND
  local mine, crafting = o.who == me(), o.crafter == me()
  if not all and not whyNot and (o.status == "ouverte" or o.status == "proposee" or (crafting and o.status == "prise")) then
    lines[#lines + 1] = ""
    if crafting or (o.status == "ouverte" and not mine) then
      lines[#lines + 1] = "|cffff9933Il manque des composants en BDG :|r fournis-les toi-même, vois avec " .. short(o.who) ..
        " pour qu'il/elle les dépose en BDG, ou demande une commission pour te rembourser."
    else
      lines[#lines + 1] = "|cffff9933Il manque des composants en BDG :|r dépose-les en BDG, ou l'artisan s'en chargera " ..
        "(éventuellement contre une commission)."
    end
  end
  dText:SetText(table.concat(lines, "\n"))

  -- boutons selon le rôle et l'étape (les mêmes que dans la fenêtre de la commande)
  local acts = actionsFor(o)
  if acts.b1 then setButton(b1, acts.b1[1], acts.b1[2]) end
  if acts.b2 then setButton(b2, acts.b2[1], acts.b2[2]) end
  if acts.b3 then setButton(b3, acts.b3[1], acts.b3[2]) end
end

local function refresh()
  if not view:IsVisible() then return end
  list = Ord.List(visible)
  scroll:SetMinMaxValues(0, math.max(0, #list - ROWS))
  local off = math.floor(scroll:GetValue() + 0.5)
  for i, row in ipairs(rows) do
    local o = list[i + off]
    row.id = o and o.id
    if o then
      local item = Craft.CraftedItem(o.prof, o.recipe)
      row.icon:SetTexture((item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item)) or 134400)
      row.top:SetText(Ord.Name(o))
      row.bot:SetText(("%s · %s%s"):format(Ord.StatusText(o), short(o.who), o.crafter and (" » " .. short(o.crafter)) or ""))
      row.sel:SetShown(selected == o.id)
      row:Show()
    else row:Hide() end
  end
  local nHist = #Ord.List(function(x) return FINAL[x.status] and (x.who == me() or x.crafter == me() or BF.IsOfficer())
    and GetServerTime() - (x.upd or 0) < 30 * DAY end)
  histBtn:SetText(history and "En cours" or ("Historique (%d)"):format(nHist))
  local nb = #((BrowzForeverDB.basket or {}).lines or {})
  basketBtn:SetText(nb > 0 and ("Panier (%d)"):format(nb) or "Panier")
  title:SetText(history and "Historique" or "Commandes de craft")
  if #list == 0 then hint:SetText(history and "Rien de terminé ces 30 derniers jours." or "Aucune commande en cours.")
  else hint:SetText(history and "Livrées et annulées, 30 derniers jours (clic : détail)" or "Ouvertes et en cours (clic : détail)") end
  showDetail()
end
Ord.Refresh = refresh
histBtn:SetScript("OnClick", function() history = not history; selected = nil; scroll:SetValue(0); refresh() end)

for _, row in ipairs(rows) do
  row:SetScript("OnClick", function(self) selected = self.id; refresh(); Ord.OpenView(db()[self.id]) end)
end
scroll:SetScript("OnValueChanged", refresh)
view:EnableMouseWheel(true)
view:SetScript("OnMouseWheel", function(_, d) scroll:SetValue(scroll:GetValue() - d * 2) end)
view:SetScript("OnShow", refresh)
Ord.OnChange(refresh)
if BF.Bank and BF.Bank.OnChange then BF.Bank.OnChange(refresh) end
local itemFrame = CreateFrame("Frame")
itemFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
local itemPending
itemFrame:SetScript("OnEvent", function()
  if itemPending or not view:IsVisible() then return end
  itemPending = true
  C_Timer.After(0.3, function() itemPending = false; refresh() end)
end)
BF.commands["commandes"] = function() Ord.ShowOrders() end

-- Courrier : paiement de la commission (demandeur) et livraison (artisan) ---------------------------
local prepared   -- { o = commande, kind = "pay" | "deliver" }

local function prepareMail()
  if BF.Requests.HasDelivery and BF.Requests.HasDelivery() then return end   -- une demande de retrait passe d'abord
  local o = Ord.List(function(x) return x.who == me() and x.status == "fabriquee" and (x.fee or 0) > 0 end)[1]
  local kind = "pay"
  if not o then
    o = Ord.List(function(x) return x.crafter == me() and x.status == "payee" end)[1]
    kind = "deliver"
  end
  if not o then return end
  if kind == "pay" and GetMoney() < o.fee then
    BF.Print(("Commande « %s » : il te manque de l'or pour payer la commission (%s)."):format(Ord.Name(o), money(o.fee)))
    return
  end
  local item = Craft.CraftedItem(o.prof, o.recipe)
  if kind == "deliver" and not (item and bagCount(item) > 0) then
    BF.Print(("Commande « %s » : l'objet fabriqué n'est pas dans tes sacs."):format(Ord.Name(o)))
    return
  end
  C_Timer.After(0.4, function()
    if MailFrameTab_OnClick then pcall(MailFrameTab_OnClick, nil, 2) end
    local to = kind == "pay" and short(o.crafter) or short(o.who)
    if SendMailNameEditBox then SendMailNameEditBox:SetText(to) end
    if SendMailSubjectEditBox then
      SendMailSubjectEditBox:SetText(kind == "pay" and "Browz Forever : commission" or "Browz Forever : ta commande")
    end
    if SendMailBodyEditBox then
      SendMailBodyEditBox:SetText(("Commande : %s\n\nBonne journée de la part de Browz Forever !"):format(Ord.Name(o)))
    end
    if kind == "pay" then
      if SetSendMailMoney then pcall(SetSendMailMoney, o.fee) end
      BF.Print(("Courrier de commission (%s) pour %s pré-rempli : vérifie puis clique sur |cffffd100Envoyer|r.")
        :format(money(o.fee), to))
    else
      local n = math.min(o.qty or 1, bagCount(item))
      BF.Requests.Fill({ [item] = n }, ATTACHMENTS_MAX_SEND or 12, function(i) ClickSendMailItemButton(i) end)
      BF.Print(("Courrier de livraison pour %s pré-rempli : vérifie puis clique sur |cffffd100Envoyer|r."):format(to))
    end
    prepared = { o = o, kind = kind }
  end)
end

local mf = CreateFrame("Frame")
mf:RegisterEvent("MAIL_SHOW")
mf:RegisterEvent("MAIL_SEND_SUCCESS")
mf:RegisterEvent("MAIL_CLOSED")
mf:SetScript("OnEvent", function(_, e)
  if not BF.active then return end
  if e == "MAIL_SHOW" then
    C_Timer.After(0.2, prepareMail)
  elseif e == "MAIL_SEND_SUCCESS" then
    local p = prepared
    prepared = nil
    if p then
      if p.kind == "pay" then
        Ord.Paid(p.o)
        BF.Print(("Commission envoyée à %s."):format(short(p.o.crafter)))
      else
        Ord.Delivered(p.o, "par courrier")
      end
    end
  elseif e == "MAIL_CLOSED" then
    prepared = nil
  end
end)

-- Enchantement pendant l'échange --------------------------------------------------------------------
-- Demandeur : sa pièce va dans la case 7 (« Ne sera pas échangé »). Enchanteur : un bouton sécurisé lance le sort
-- et le pose sur cette case (macro : /cast puis /click sur la case du partenaire).
function Ord.PlacePiece(o)
  local slot, item = Ord.PieceOf(o)
  if GetTradePlayerItemLink and GetTradePlayerItemLink(7) then return end
  ClearCursor()
  if slot and item and GetInventoryItemID("player", slot) == item then
    PickupInventoryItem(slot)
  elseif item then
    for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
      for i = 1, C_Container.GetContainerNumSlots(bag) do
        if C_Container.GetContainerItemID(bag, i) == item then C_Container.PickupContainerItem(bag, i); break end
      end
      if CursorHasItem() then break end
    end
  elseif slot then
    PickupInventoryItem(slot)
  end
  if CursorHasItem() then
    ClickTradeButton(7)
    BF.Print(("Ta pièce (%s) est dans la case du bas : elle ne sera pas échangée, seulement enchantée.")
      :format(Ord.PieceText(o) or "?"))
  else
    BF.Print(("Mets la pièce à enchanter (%s) dans la case du bas de l'échange."):format(Ord.PieceText(o) or "?"))
  end
  if CursorHasItem() then ClearCursor() end
end

local enchantBtn
function Ord.ShowEnchantButton(o)
  if InCombatLockdown() or not TradeFrame then return end
  if not enchantBtn then
    enchantBtn = CreateFrame("Button", "BrowzForeverEnchantButton", TradeFrame, "SecureActionButtonTemplate,UIPanelButtonTemplate")
    enchantBtn:SetSize(260, 26)
    enchantBtn:RegisterForClicks("AnyUp", "AnyDown")
    enchantBtn:SetAttribute("type", "macro")
    enchantBtn:HookScript("OnClick", function(self) if self.order then self.order.enchanted = true end end)
  end
  local name = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(o.recipe)) or (GetSpellInfo and GetSpellInfo(o.recipe))
  if not name then BF.Print("Sort d'enchantement introuvable : lance-le à la main sur la case du bas."); return end
  enchantBtn:ClearAllPoints()
  enchantBtn:SetPoint("TOP", TradeFrame, "BOTTOM", 0, -4)
  enchantBtn:SetAttribute("macrotext", "/cast " .. name .. "\n/click TradeRecipientItem7ItemButton")
  enchantBtn:SetText("Enchanter : " .. (Ord.PieceText(o) or name))
  enchantBtn.order = o
  enchantBtn:Show()
end
function Ord.HideEnchantButton()
  if enchantBtn and not InCombatLockdown() then enchantBtn:Hide(); enchantBtn.order = nil end
end

-- Échange : les deux connectés -------------------------------------------------------------------
local trading, tradeDone
local tf = CreateFrame("Frame")
tf:RegisterEvent("TRADE_SHOW")
tf:RegisterEvent("TRADE_CLOSED")
tf:RegisterEvent("UI_INFO_MESSAGE")
tf:SetScript("OnEvent", function(_, e, a1, a2)
  if not BF.active then return end
  if e == "TRADE_SHOW" then
    trading, tradeDone = nil, false
    local partner = UnitName("NPC")
    if not partner or (BF.Requests.HasDeliveryFor and BF.Requests.HasDeliveryFor(partner)) then return end
    -- artisan : je donne l'objet fabriqué
    local o = Ord.List(function(x)
      return x.crafter == me() and short(x.who) == partner and (x.status == "prise" or x.status == "fabriquee" or x.status == "payee")
    end)[1]
    if o and Ord.IsEnchant(o) and o.status == "prise" then
      trading = o
      C_Timer.After(0.3, function() Ord.ShowEnchantButton(o) end)
      BF.Print(("Échange avec %s pour « %s » : attends que sa pièce soit dans la case du bas, puis clique sur "
        .. "|cffffd100Enchanter|r et validez l'échange."):format(partner, Ord.Name(o)))
      return
    end
    if o then
      local item = Craft.CraftedItem(o.prof, o.recipe)
      if item and bagCount(item) > 0 then
        trading = o
        C_Timer.After(0.3, function()
          BF.Requests.Fill({ [item] = math.min(o.qty or 1, bagCount(item)) }, MAX_TRADABLE_ITEMS or 6, function(i) ClickTradeButton(i) end)
          BF.Print(("Échange avec %s pré-rempli avec sa commande « %s »%s : vérifie puis clique sur |cffffd100Échanger|r.")
            :format(partner, Ord.Name(o), (o.fee or 0) > 0 and o.status ~= "payee" and (" (commission attendue : " .. money(o.fee) .. ")") or ""))
        end)
      end
      return
    end
    -- demandeur d'un enchantement : ma pièce dans la case « Ne sera pas échangé », la commission s'il y en a une
    o = Ord.List(function(x)
      return x.who == me() and short(x.crafter or "") == partner and Ord.IsEnchant(x) and x.status == "prise"
    end)[1]
    if o then
      trading = o
      C_Timer.After(0.3, function()
        Ord.PlacePiece(o)
        if (o.fee or 0) > 0 and SetTradeMoney and GetMoney() >= o.fee then pcall(SetTradeMoney, o.fee) end
      end)
      return
    end
    -- demandeur : je paie la commission
    o = Ord.List(function(x)
      return x.who == me() and short(x.crafter or "") == partner and (x.fee or 0) > 0
        and (x.status == "prise" or x.status == "fabriquee")
    end)[1]
    if o then
      trading = o
      C_Timer.After(0.3, function()
        if SetTradeMoney and GetMoney() >= o.fee then pcall(SetTradeMoney, o.fee) end
        BF.Print(("Échange avec %s : commission de %s pour « %s » ajoutée. Vérifie puis clique sur |cffffd100Échanger|r.")
          :format(partner, money(o.fee), Ord.Name(o)))
      end)
    end
  elseif e == "UI_INFO_MESSAGE" then
    if trading and (a2 == ERR_TRADE_COMPLETE or a1 == ERR_TRADE_COMPLETE) then tradeDone = true end
  elseif e == "TRADE_CLOSED" then
    local o = trading
    trading = nil
    if Ord.HideEnchantButton then Ord.HideEnchantButton() end
    C_Timer.After(0.5, function()
      if not (o and tradeDone) then return end
      if Ord.IsEnchant(o) then
        -- enchantement : c'est l'enchanteur qui valide (il sait s'il a lancé le sort pendant l'échange)
        if o.crafter == me() and (o.enchanted or (o.made or 0) > 0) then
          o.enchanted = nil
          Ord.Delivered(o, "enchantée pendant l'échange")
        end
        local nxt = Ord.List(function(x)
          return Ord.IsEnchant(x) and x.status == "prise" and x.id ~= o.id
            and ((o.crafter == me() and x.crafter == me() and x.who == o.who) or (x.who == me() and x.crafter == o.crafter))
        end)[1]
        if nxt then BF.Print(("Enchantement suivant : « %s ». Rouvrez un échange."):format(Ord.Name(nxt))) end
        return
      end
      -- échange complet = objet remis et commission payée
      if o.crafter == me() then Ord.Delivered(o, "par échange") else update(o, "livree") end
    end)
  end
end)
