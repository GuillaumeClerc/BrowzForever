-- Browz Forever : transport invisible entre membres (messages d'addon GUILD, découpés en morceaux)
local _, BF = ...

local PREFIX = "BrowzF"
local CHUNK = 220
-- Deux files : 1 = urgent (commandes, demandes, coffre…), 2 = synchronisation (H, X, G, Y, copies relayées Z…).
-- La synchronisation passe toujours après : une grosse mise à jour d'un arrivant ne retarde plus une commande.
local queues = { {}, {} }
local LOW = { H = true, X = true, G = true, Y = true, XG = true, GG = true }
local function prio(kind) return (LOW[kind] or kind:sub(1, 1) == "Z") and 2 or 1 end
local handlers = {}
local partial = {}   -- [sender..id] = { n=, got=, parts={}, t= }
local seq = 0

function BF.OnMessage(kind, fn)            -- plusieurs modules peuvent écouter le même type
  handlers[kind] = handlers[kind] or {}
  table.insert(handlers[kind], fn)
end

local function isOk(res)
  return res == nil or res == true or res == 0
    or (Enum and Enum.SendAddonMessageResult and res == Enum.SendAddonMessageResult.Success)
end

-- Destinataires de nos messages privés (WHISPER) : un membre peut se déconnecter avant d'avoir tout reçu.
local function bare(name) return (tostring(name or ""):gsub("%-.*$", "")) end
local whispered = {}   -- [nom] = GetTime() du dernier envoi privé

-- Débit : WoW ne dit pas combien on peut envoyer, et le serveur déconnecte au-delà d'environ 32 Ko en attente.
-- On reprend la méthode et les réglages de ChatThrottleLib (bibliothèque de référence des addons, Ace) : un budget de
-- caractères qui se remplit avec le temps (MAX_CPS par seconde, BURST au plus), plus le refus « trop vite » du jeu.
-- Aucun délai fixe : on envoie à chaque image dès que le budget le permet.
local MAX_CPS, BURST, OVERHEAD = 800, 4000, 40
local avail, lastT = 0, GetTime()   -- le budget se remplit aussi pendant que la file est vide
local THROTTLED, BROKEN = {}, {}
if Enum and Enum.SendAddonMessageResult then
  local R = Enum.SendAddonMessageResult
  THROTTLED[R.AddonMessageThrottle or -1] = true
  THROTTLED[R.ChannelThrottle or -1] = true
  -- refus définitifs (message mal formé : bogue de l'addon) — les réessayer ne servirait à rien
  for _, k in ipairs({ "InvalidPrefix", "InvalidMessage", "InvalidChatType", "TargetRequired" }) do
    if R[k] then BROKEN[R[k]] = k end
  end
end

local driver = CreateFrame("Frame")
driver:Hide()
driver:SetScript("OnUpdate", function(self)
  local now = GetTime()
  avail = math.min(BURST, avail + MAX_CPS * (now - lastT))
  lastT = now
  while true do
    local q = queues[1][1] and queues[1] or queues[2]
    local item = q[1]
    if not item then self:Hide(); return end
    local size = #item.msg + #PREFIX + OVERHEAD
    if avail < size then return end
    if item.channel == "WHISPER" and item.target then whispered[bare(item.target)] = now end   -- avant : l'erreur peut revenir tout de suite
    local res = C_ChatInfo.SendAddonMessage(PREFIX, item.msg, item.channel or "GUILD", item.target)
    if THROTTLED[res] then return end                 -- le jeu dit « trop vite » : on réessaie à l'image suivante
    avail = avail - size
    table.remove(q, 1)
    if not isOk(res) then
      if BROKEN[res] then
        BF.Debug("Message d'addon refusé (" .. BROKEN[res] .. ") : " .. item.msg:sub(1, 40))
      else
        -- autre refus (juste après la connexion, par exemple) : rien n'est perdu, il repasse en fin de sa file
        -- pour ne pas bloquer les suivants, et repart au rythme du budget
        q[#q + 1] = item
        return
      end
    end
  end
end)

-- « Aucun joueur nommé '…' ne joue actuellement » : le destinataire s'est déconnecté. On retire de la file tout ce
-- qui lui était destiné (sinon un message d'erreur par morceau restant) et on cache ce message dû à l'addon.
local notFound
if type(ERR_CHAT_PLAYER_NOT_FOUND_S) == "string" then
  notFound = "^" .. ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("([%%%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
end
local function offlineTarget(msg)
  local who = notFound and type(msg) == "string" and msg:match(notFound)
  if not who then return nil end
  who = bare(who)
  local t = whispered[who]
  return t and GetTime() - t < 30 and who or nil   -- seulement juste après un envoi de l'addon
end
local function dropTarget(who)
  for _, q in ipairs(queues) do
    for i = #q, 1, -1 do
      local it = q[i]
      if it.channel == "WHISPER" and bare(it.target) == who then table.remove(q, i) end
    end
  end
end
if notFound then
  local sys = CreateFrame("Frame")
  sys:RegisterEvent("CHAT_MSG_SYSTEM")
  sys:SetScript("OnEvent", function(_, _, msg)
    local who = offlineTarget(msg)
    if who then dropTarget(who) end
  end)
  if ChatFrame_AddMessageEventFilter then
    ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, msg) return offlineTarget(msg) ~= nil end)
  end
end

-- Envoie `data` (texte sans « ~ » au début des morceaux) à la guilde
function BF.Send(kind, data, channel, target)
  if not BF.active then return end
  seq = (seq + 1) % 100000
  local id = tostring(GetServerTime() % 100000) .. "." .. seq
  local n = math.max(1, math.ceil(#data / CHUNK))
  local q = queues[prio(kind)]
  for i = 1, n do
    local part = data:sub((i - 1) * CHUNK + 1, i * CHUNK)
    q[#q + 1] = { msg = kind .. "~" .. id .. "~" .. i .. "~" .. n .. "~" .. part, channel = channel, target = target }
  end
  driver:Show()
end

function BF.QueueSize() return #queues[1] + #queues[2] end

-- Traite un message comme s'il venait d'un autre membre (copies du bot lues dans la boîte de réception)
function BF.Dispatch(kind, data, sender)
  for _, fn in ipairs(handlers[kind] or {}) do
    local ok, err = pcall(fn, data, sender)
    if not ok then BF.Debug("Erreur message " .. kind .. " : " .. tostring(err)) end
  end
end

local f = CreateFrame("Frame")
f:RegisterEvent("CHAT_MSG_ADDON")
f:SetScript("OnEvent", function(_, _, prefix, msg, _, sender)
  if prefix ~= PREFIX or not BF.active then return end
  if sender == BF.MyName() then return end -- nos propres messages reviennent : on les ignore
  local kind, id, i, n, part = msg:match("^([^~]+)~([^~]+)~(%d+)~(%d+)~(.*)$")
  if not kind then return end
  i, n = tonumber(i), tonumber(n)
  local key = sender .. "|" .. id
  local p = partial[key]
  if not p then p = { n = n, got = 0, parts = {}, t = GetTime() }; partial[key] = p end
  if not p.parts[i] then p.parts[i] = part; p.got = p.got + 1 end
  if p.got >= p.n then
    partial[key] = nil
    local data = table.concat(p.parts)
    for _, fn in ipairs(handlers[kind] or {}) do
      local ok, err = pcall(fn, data, sender)
      if not ok then BF.Debug("Erreur message " .. kind .. " : " .. tostring(err)) end
    end
  end
  -- ménage des messages incomplets de plus de 2 minutes
  for k, v in pairs(partial) do if GetTime() - v.t > 120 then partial[k] = nil end end
end)

C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
