-- Modified by Messihas and Momon for VPS Raid on 2026-11-30; see CHANGES.md. Upstream: OASIS 0.6.715.
-- Modified for VPS Raid, an independent fork of OASIS 0.6.715 (2026-11-30).
-- Oasis - communication between the addons (guild / group / whisper)
-- plus replicated collections ("Store") with sync for members who log in later
local ADDON, ns = ...
local L = ns.L

local PREFIX = "VPSRAID1"
-- several prefixes: WoW throttles per prefix (~1 message/s) -> 3 prefixes = about triple throughput
local PREFIXES = { "VPSRAID1", "VPSRAID2", "VPSRAID3" }
local IS_PREFIX = {}
for _, p in ipairs(PREFIXES) do IS_PREFIX[p] = true end
local Comm = {}
ns.Comm = Comm

------------------------------------------------------------------------
-- Compression with WoW's built-in packer (C_EncodingUtil), if the client has it:
-- "~" + Base64(Deflate(payload)). Only worth it from ~120 characters; if the result isn't shorter, plain text stays.
------------------------------------------------------------------------
local EU = C_EncodingUtil
local DEFLATE = Enum and Enum.CompressionMethod and Enum.CompressionMethod.Deflate
local canZip = EU and EU.CompressString and EU.DecompressString and EU.EncodeBase64 and EU.DecodeBase64 and DEFLATE ~= nil
Comm.canZip = canZip and true or false
Comm.zipSaved = 0
local function zip(payload)
    if not canZip or #payload < 120 then return payload end
    local ok, z = pcall(EU.CompressString, payload, DEFLATE, Enum.CompressionLevel and Enum.CompressionLevel.OptimizeForSize or nil)
    if not ok or not z then return payload end
    local ok2, b = pcall(EU.EncodeBase64, z)
    if not ok2 or not b or #b + 1 >= #payload or #b + 1 > ns.SyncRules.Limits.zip then return payload end
    Comm.zipSaved = Comm.zipSaved + (#payload - #b - 1)
    return "~" .. b
end
-- Upper limit for unpacked messages (protection against "zip bombs" from manipulated clients)
local UNZIP_MAX = 262144
local ZIP_IN_MAX = 24000   -- limit packed messages before unpacking (zip bomb)
local function unzip(payload)
    if #payload > ns.SyncRules.Limits.message then return nil end
    if payload:sub(1, 1) ~= "~" then return payload end
    if not canZip then return nil end
    if #payload > ZIP_IN_MAX then return nil end
    local ok, z = pcall(EU.DecodeBase64, payload:sub(2))
    if not ok or type(z) ~= "string" then return nil end
    local ok2, out = pcall(EU.DecompressString, z, DEFLATE)
    if not ok2 or type(out) ~= "string" or #out > UNZIP_MAX then return nil end
    return out
end

------------------------------------------------------------------------
-- Encoding: fields separated by ^, special characters as %XX
------------------------------------------------------------------------
-- 2026-12-02: fixed escape alphabet, identical uppercase hex.
local escapes={}
for c in ("%^\n|;=,:"):gmatch(".") do escapes[c]=("%%%02X"):format(c:byte()) end
local function esc(s)
    s = tostring(s == nil and "" or s)
    return (s:gsub("[%%%^\n|;=,:]", escapes))
end
local function unesc(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
Comm.esc, Comm.unesc = esc, unesc

-- Uniform limits and atomic records (no silently truncated fields).
local RULES, LIMITS = ns.SyncRules, ns.SyncRules.Limits
local REC_MAX_FIELDS, REC_MAX_KEY, REC_MAX_VAL = LIMITS.fields, LIMITS.key, LIMITS.value
Comm.REC_MAX_VAL = REC_MAX_VAL
local finite = RULES.Finite
Comm.finite = finite
Comm.encodeRecord = RULES.Encode
function Comm.decodeRecord(s)
    local rec, err = RULES.Decode(s)
    if not rec then Comm.badMsg = (Comm.badMsg or 0) + 1 ns.debug("Datensatz abgewiesen", err) end
    return rec
end

------------------------------------------------------------------------
-- Send queue with throttle (Blizzard allows about 10 messages
-- in a row, then ~1 per second per prefix)
------------------------------------------------------------------------
-- VPS Raid 2.4.0-beta.1, 2026-12-02. One linked FIFO node per logical message.
local urgent, normal, background, keyed = {}, {}, {}, {}
local queued, scheduled = 0, false
local stats = {}
local function count(k,n)
    stats[k]=(stats[k] or 0)+(n or 1)
end
local function measure(k,t)
    if not t then return end
    local ms=math.max(0,debugprofilestop()-t)
    count(k.."Ms",ms)
    stats[k.."Max"]=math.max(stats[k.."Max"] or 0,ms)
    if ms>2 then count(k.."Over2") end
end
Comm.encodeRecord=function(record)
    if not ns.prof then return RULES.Encode(record) end
    local t=debugprofilestop()
    local value=RULES.Encode(record)
    measure("encode",t)
    return value
end
local function unlink(m)
    local q=m.q
    if m.prev then m.prev.next=m.next else q.first=m.next end
    if m.next then m.next.prev=m.prev else q.last=m.prev end
    queued=queued-m.left
    if m.key then keyed[m.key]=nil end
end
-- 2.4.0-beta.2, 2026-12-02. Queue admission is not delivery.
local function discard(m)
    if m.job then m.job.failed=true end
    count("discarded",m.left)
    Comm.dropped=(Comm.dropped or 0)+1
    unlink(m)
end
local MAXTOK, REGEN = 8, 1.05
local tokens = {}
for _, p in ipairs(PREFIXES) do tokens[p] = MAXTOK end
local lastRegen = GetTime()
-- shared brake for all prefixes: the server limits per player overall
-- ("The number of messages ... is limited") - briefly up to 10 in a row, then about 1.5 per second
local G_MAX, G_REGEN = 10, 0.65
local gTok = G_MAX
local pausedUntil = 0
local msgCounter = 0
Comm.sent, Comm.received = 0, 0

-- Both lock queries raw (for diagnosis). The beta client permanently reports "locked" here,
-- although sending works -> NO longer depend on it, but send and check the return value.
local function lockState()
    local a, b
    if C_ChatInfo.InChatMessagingLockdown then
        local ok, r = pcall(C_ChatInfo.InChatMessagingLockdown)
        a = ok and tostring(r) or "Bug"
    end
    if C_ChatInfo.AreOutgoingAddonChatMessagesRestricted then
        local ok, r = pcall(C_ChatInfo.AreOutgoingAddonChatMessagesRestricted)
        b = ok and tostring(r) or "Bug"
    end
    return a or "-", b or "-"
end
Comm.lockState = lockState
local function restricted() return false end
Comm.restricted = restricted

local function channelOk(ch)
    if ch == "GUILD" or ch == "OFFICER" then return IsInGuild() end
    if ch == "RAID" then return IsInRaid() end
    if ch == "PARTY" then return IsInGroup() end
    if ch == "INSTANCE_CHAT" then return IsInGroup(LE_PARTY_CATEGORY_INSTANCE) end
    return true
end

local function permitted(m)
    if m.job then
        if m.job.failed or not m.job.guild or m.job.guild~=ns.GuildScope(true) then return false end
        if m.final and m.job.privileged then
            local role=ns.Admin and ns.Admin.RoleOf and ns.Admin.RoleOf(m.job.target)
            if not ns.isOfficer() or (not m.job.broadcast and role~="lead" and role~="officer") then return false end
        end
    end
    if m.ch~="OFFICER" then return true end
    if not m.guild or not ns.isOfficer() then return false end
    if C_GuildInfo and C_GuildInfo.IsGuildOfficer and not C_GuildInfo.IsGuildOfficer() then return false end
    if m.job and not m.job.broadcast then
        local role=ns.Admin and ns.Admin.RoleOf and ns.Admin.RoleOf(m.job.target)
        return role=="lead" or role=="officer"
    end
    return true
end
local ahead=0
local function pump()
    if queued == 0 then return end   -- 0.5.722: nothing to send -> no token accounting (the next one catches up, capped)
    local now = GetTime()
    for p, t in pairs(tokens) do tokens[p] = math.min(MAXTOK, t + (now - lastRegen) / REGEN) end
    gTok = math.min(G_MAX, gTok + (now - lastRegen) / G_REGEN)
    lastRegen = now
    if now < pausedUntil or queued == 0 then return end
    for attempt=1,16 do
        if queued==0 then return end
        -- take the prefix with the most free tokens
        local pfx, best = nil, 0
        for _, p in ipairs(PREFIXES) do if tokens[p] > best then pfx, best = p, tokens[p] end end
        if not pfx or best < 1 or gTok < 1 then return end
        local m = urgent.first or normal.first or background.first
        if background.first and ahead>=24 then m=background.first end
        local packet=m.group and m.group[m.idx] or m.text
        if permitted(m) and channelOk(m.ch) and (not m.guild or m.guild==ns.GuildScope(true)) then
            local ok, r = pcall(C_ChatInfo.SendAddonMessage, pfx, packet, m.ch, m.target)
            Comm.lastResult = ok and tostring(r) or ("Fehler: " .. tostring(r))
            if not ok or (type(r) == "number" and r ~= 0) or r == false then
                -- throttled or rejected: back to the front, wait briefly
                m.tries = (m.tries or 0) + 1
                count("retry")
                if m.tries >= 5 then discard(m) end
                tokens[pfx] = 0
                gTok = 0
                pausedUntil = now + 2
                ns.debug("Senden verzoegert", tostring(r))
                return
            end
            tokens[pfx] = tokens[pfx] - 1
            gTok = gTok - 1
            Comm.sent = Comm.sent + 1
            count("txBytes",#packet)
            if ns.prof and ns.prof.count then ns.prof.count("comm.txBytes", #packet) end
            ahead=(m.q~=background and background.first) and ahead+1 or 0
            m.tries=nil
            if m.left==1 then
                unlink(m)
                if m.final and m.job then Comm.MarkPeer(m.job.target,"o") end
            else
                m.group[m.idx]=nil
                m.idx,m.left,queued=m.idx+1,m.left-1,queued-1
            end
        else discard(m)
        end
    end
end

-- Upper limit: if many answer sync requests at once, the queue would otherwise grow to thousands.
-- Then the oldest sync packets (UB) are dropped - the receiver fetches them at the next sync.
local QUEUE_MAX = 1200
local function wake()
    scheduled=false
    local ok,e=pcall(pump)
    if not ok then ns.err("Comm",e) end
    if queued > 0 then scheduled=true C_Timer.After(.25,wake) end
end
local function enqueue(ch,target,text,prio,key,bulk,group,opts)
    local guild=(ch=="GUILD" or ch=="OFFICER") and GetGuildInfo and ns.GuildScope(true)
    local old=key and keyed[key]
    if old and old.guild~=guild then discard(old) old=nil end
    if old then old.text=text count("replaced") return true end
    local q=prio and urgent or bulk and background or normal
    local m={job=opts.job,final=opts.final,guild=guild,q=q,prev=q.last,ch=ch,target=target,text=text,key=key,group=group,idx=1,left=group and #group or 1}
    if q.last then q.last.next=m else q.first=m end
    q.last=m
    if key then keyed[key]=m end
    queued=queued+m.left
    while queued>QUEUE_MAX and background.first do
        local victim=background.first
        if victim.idx>1 then victim=victim.next end
        if not victim then break end
        discard(victim)
        if victim==m then return false end
    end
    while queued>QUEUE_MAX*1.5 do
        local victim=normal.last or urgent.last or background.last
        discard(victim)
        if victim==m then return false end
    end
    stats.peak=math.max(stats.peak or 0,queued)
    if not scheduled then scheduled=true C_Timer.After(prio and 0 or .25,wake) end
    return true
end

local sendFields = {}
function Comm.SendEx(opts, msgType, ...)
    local ch, target = opts.ch, opts.target
    if not ch then return false end
    local n = select("#", ...)
    -- Keep exceptional inputs on independent storage. Public callers may
    -- supply tables with __tostring, which can re-enter SendEx.
    local fields = n <= 128 and type(msgType) == "string" and sendFields or {}
    local formatting = ns.prof and debugprofilestop()
    for i=1,n do
        local kind = type((select(i, ...)))
        if kind ~= "string" and kind ~= "number" and kind ~= "boolean" and kind ~= "nil" then
            fields = {}
            break
        end
    end
    fields[1] = msgType
    for i = 1, n do fields[i + 1] = esc((select(i, ...))) end
    local raw = table.concat(fields, "^", 1, n + 1)
    if fields == sendFields then for i = 1, n + 1 do fields[i] = nil end end
    if formatting and ns.prof and ns.prof.detail then ns.prof.detail("comm.send.format", debugprofilestop()-formatting) end
    if #raw > LIMITS.message then
        ns.err("Comm", L["Message too large; not sent."])
        return false
    end
    local t=ns.prof and debugprofilestop()
    local payload = zip(raw)
    measure("zip",t)
    if t and ns.prof and ns.prof.detail then ns.prof.detail("comm.send.compress", debugprofilestop()-t) end
    if #payload <= 245 then
        return enqueue(ch, target, "!" .. payload, opts.prio, opts.key, opts.bulk,nil,opts)
    else
        msgCounter = (msgCounter + 1) % 1000
        local mid = ("%03d"):format(msgCounter)
        local size = LIMITS.chunk
        local group = {}
        local total = math.ceil(#payload / size)
        for i = 1, total do
            local chunk = payload:sub((i - 1) * size + 1, i * size)
            group[i]=("#%s:%d:%d:"):format(mid,i,total)..chunk
        end
        return enqueue(ch,target,nil,opts.prio,nil,opts.bulk,group,opts)
    end
end
function Comm.Send(ch, target, msgType, ...)
    return Comm.SendEx({ ch = ch, target = target }, msgType, ...)
end
function Comm.Guild(msgType, ...)
    if IsInGuild() then return Comm.SendEx({ ch = "GUILD", prio = Comm.URGENT and Comm.URGENT[msgType] }, msgType, ...) end
end
-- Whisper target: WoW Forever delivers senders as "First Last-Realm", but whispering goes
-- to the full character, own realm can be omitted
function Comm.WhisperName(name)
    local full = ns.ResolveName(name)
    if not full then return name end
    local base, realm = full:match("^(.-)%-(.+)$")
    local ownRealm = ns.me() and ns.me():match("%-(.+)$")
    if realm and realm ~= ownRealm then return full end
    return base or full
end
-- WoW Forever does not deliver addon whispers ("no player named ..."), but guild messages it does.
-- That's why "whisper" goes over the guild channel with a recipient (full name): W^recipient^type^fields...
-- Only the recipient evaluates it; to the handlers it looks like a normal whisper message.
local function whoKey(name) return ns.NameKey(name) end
Comm.whoKey = whoKey
-- like Whisper, but marked as a droppable sync packet (may be dropped when the queue is full)
function Comm.WhisperBulk(target, msgType, ...)
    if IsInGuild() then
        return Comm.SendEx({ ch = "GUILD", bulk = true }, "W", whoKey(target), msgType, ...)
    else
        return Comm.SendEx({ ch = "WHISPER", target = Comm.WhisperName(target), bulk = true }, msgType, ...)
    end
end
-- time-critical messages (groups) ahead of everything else in the queue
local URGENT = { JOIN = true, JOINNO = true, MERGE = true, MERGEOK = true, TYP = true, JOINCANCEL = true, GROLE = true,
    DRINV = true, DRACC = true, DRNO = true, DRBUSY = true, DRROLL = true, DRGIVEUP = true, DRCOMMIT = true, DRSEED = true,
    DRJOIN = true, DRFULL = true, DRQ = true, DRQX = true, DRLOOK = true }
Comm.URGENT = URGENT
-- Target in my group, but not reachable via the guild? -> group channel (Forever doesn't deliver addon whispers)
local function viaGroup(target)
    local ch = ns.groupChannel and ns.groupChannel()
    if not ch or not target then return nil end
    if IsInGuild() then
        local A = ns.Admin
        if not (A and A.InGuildList) or A.InGuildList(target) == true then return nil end
    end
    local s = Comm.WhisperName(target)
    if (UnitInParty and UnitInParty(s)) or (UnitInRaid and UnitInRaid(s)) then return ch end
end
Comm.ViaGroup = viaGroup
function Comm.Whisper(target, msgType, ...)
    if msgType == "DIGREQ" and ns.prof and target then
        local p = ns.prof
        p.digestRequests = p.digestRequests or {}
        local collection = (...)
        local key = whoKey(target) .. "|" .. tostring(collection)
        if not p.digestRequests[key] then
            p.digestKeys = (p.digestKeys or 0) + 1
            if p.digestKeys > 128 then p.digestRequests, p.digestKeys = {}, 1 end
        end
        p.digestRequests[key] = GetTime()
    end
    local gch = viaGroup(target)
    if gch then
        Comm.SendEx({ ch = gch, prio = URGENT[msgType] }, "W", whoKey(target), msgType, ...)
        return
    end
    -- 0.6.468: target definitely not in the own guild (e.g. friend from another guild) -> real whisper,
    -- via the guild channel it would never arrive
    local A = ns.Admin
    local outside = A and A.InGuildList and A.InGuildList(target) == false
    if IsInGuild() and not outside then
        Comm.SendEx({ ch = "GUILD", prio = URGENT[msgType] }, "W", whoKey(target), msgType, ...)
    else
        -- 0.6.512: Forever doesn't deliver addon whispers - if there is a shared channel (death roll network),
        -- send there with a recipient; only the recipient evaluates it
        local cid = Comm.DirectChannel and Comm.DirectChannel(msgType)
        if cid then
            Comm.SendEx({ ch = "CHANNEL", target = cid, prio = URGENT[msgType] }, "W", whoKey(target), msgType, ...)
        else
            Comm.Send("WHISPER", Comm.WhisperName(target), msgType, ...)
        end
    end
end
-- Only from Radar's validated, same-guild reply path.
function Comm.ReplyGuildProfile(target, profile, hash, encoded)
    if not IsInGuild() then return end
    local address = whoKey(target)
    local opts = { ch = "GUILD" }
    Comm.SendEx(opts, "W", address, "HI", profile.v, profile.lvl, profile.class, profile.zone, hash)
    Comm.SendEx(opts, "W", address, "HELLO", encoded)
end
function Comm.Group(msgType, ...)
    local ch = ns.groupChannel()
    if ch then Comm.Send(ch, nil, msgType, ...) return true end
    return false
end
function Comm.QueueSize() return queued end

------------------------------------------------------------------------
-- Receiving
------------------------------------------------------------------------
local handlers = {}
function Comm.On(msgType, fn)
    handlers[msgType] = handlers[msgType] or {}
    table.insert(handlers[msgType], fn)
end

local partial, openBy = {}, {}
local openN, bytes, fragments=0,0,0
local function release(key)
    local p=partial[key]
    local n=openBy[p.sender]-1
    openBy[p.sender]=n>0 and n or nil
    openN,bytes,fragments=openN-1,bytes-p.bytes,fragments-p.got
    partial[key]=nil
end
-- Limits for foreign messages
local MAX_FIELDS, MAX_FIELD_LEN = 600, LIMITS.wireField
Comm.badMsg, Comm.flood = 0, 0
-- Comm.rawChannel: real WoW channel of the message currently being evaluated (before the "W" remapping to WHISPER).
-- Handlers can thus check whether something really came via the guild channel.
Comm.rawChannel = nil
local function profileCall(label, fn, ...)
    if not (ns.prof and ns.prof.detail) then return fn(...) end
    local start = debugprofilestop()
    local a, b = fn(...)
    if ns.prof and ns.prof.detail then ns.prof.detail(label, debugprofilestop()-start) end
    return a, b
end
local retiredRecipeType = { RREQ = true, RDATA = true, RDONE = true }
local function dispatchInner(sender, channel, payload)
    payload = profileCall("comm.unpack", unzip, payload)
    if not payload then ns.debug("Nachricht nicht entpackbar", sender) Comm.badMsg = Comm.badMsg + 1 return end
    -- Compressed legacy envelopes expose their message type only after unpacking.
    local outer, to, inner = payload:match("^(W)%^([^%^]*)%^([^%^]+)")
    local message = outer and inner or payload:match("^([^%^]+)")
    if retiredRecipeType[message] then return end
    if message == "U" or message == "UB" then
        local first = outer and (5 + #to + #inner) or (#message + 2)
        if payload:sub(first, first + 6) == "orders^" then return end
    end
    local fields = {}
    for f in (payload .. "^"):gmatch("([^%^]*)%^") do
        if #fields >= MAX_FIELDS then Comm.badMsg = Comm.badMsg + 1 return end
        -- sanitize foreign texts (item links/colors stay, |K/|A/huge textures don't)
        local value = unesc(f)
        if #value > MAX_FIELD_LEN then Comm.badMsg = Comm.badMsg + 1 return end
        fields[#fields + 1] = ns.CleanText(value)
        if #fields==2 and fields[1]=="W" and not ns.SameName(fields[2],ns.me())
            and not ns.SameName(fields[2],ns._meRoster) then count("foreignW") return end
    end
    local msgType = table.remove(fields, 1)
    if type(msgType) ~= "string" or msgType == "" or #msgType > 24 then return end
    local raw = channel
    if msgType == "W" then
        local to = table.remove(fields, 1)
        if not ns.SameName(to, ns.me()) and not ns.SameName(to, ns._meRoster) then return end
        msgType = table.remove(fields, 1)
        if type(msgType) ~= "string" or msgType == "W" then return end
        channel = "WHISPER"
    end
    local list = handlers[msgType]
    ns.debug("<-", msgType, ns.short(sender), channel)
    if ns.prof and ns.prof.count then ns.prof.count(list and "comm.type." .. msgType or "comm.unhandled") end
    if not list then return end
    for i = 1, #list do
        Comm.rawChannel = raw
        local ok, e = pcall(list[i], sender, channel, unpack(fields))
        Comm.rawChannel = nil
        if not ok then ns.err(L["Comm "] .. tostring(msgType), e) end
    end
end
-- did the message currently being evaluated come from a guild member? (guild channel = confirmed by the server)
local function dispatch(...)
    local t=ns.prof and debugprofilestop()
    dispatchInner(...)
    measure("dispatch",t)
end
function Comm.FromGuild(sender)
    local raw = Comm.rawChannel
    if raw == "GUILD" or raw == "OFFICER" then return true end
    local A = ns.Admin
    if A and A.InGuildList then return A.InGuildList(sender) == true end
    return false
end

-- Throttle per sender: otherwise manipulated clients could flood with messages
-- (the server throttles too, but not across all channels/prefixes combined)
local RL_MAX, RL_REGEN = 120, 8   -- 120 in a row, then 8 per second
local rate = {}
local function allowFrom(sender)
    local now = GetTime()
    local b = rate[sender]
    if not b then b = { tok = RL_MAX, t = now } rate[sender] = b end
    b.tok = math.min(RL_MAX, b.tok + (now - b.t) * RL_REGEN)
    b.t = now
    if b.tok < 1 then Comm.flood = Comm.flood + 1 return false end
    b.tok = b.tok - 1
    return true
end
local PART_MAX_TOTAL, PART_MAX_PER_SENDER = math.ceil(LIMITS.message / LIMITS.chunk), 4

-- Incoming counters (diagnosis): where do messages get lost?
Comm.inRaw, Comm.inOasis, Comm.inSecret, Comm.inSelf, Comm.lastFrom = 0, 0, 0, 0, nil
ns.On("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
    Comm.inRaw = Comm.inRaw + 1
    if not IS_PREFIX[ns.safe(prefix) or ""] then
        if ns.prof and ns.prof.count then ns.prof.count("comm.otherPrefix") end
        return
    end
    Comm.inOasis = Comm.inOasis + 1
    text, channel, sender = ns.safe(text), ns.safe(channel), ns.safe(sender)
    if not text or not sender then Comm.inSecret = Comm.inSecret + 1 return end
    if type(text) ~= "string" or type(sender) ~= "string" or #sender > 80 then return end
    Comm.lastFrom = sender
    Comm.rawSeen = Comm.rawSeen or {}
    local entry = Comm.rawSeen[sender]
    if not entry then
        Comm.rawSeenN = (Comm.rawSeenN or 0) + 1
        if Comm.rawSeenN > 400 then Comm.rawSeen, Comm.rawSeenN = {}, 1 end
        entry = { n = 0 }
        Comm.rawSeen[sender] = entry
    end
    entry.n, entry.t = entry.n + 1, GetTime()
    -- map the sender to the name from the guild list (Forever: the realm suffix differs per client,
    -- otherwise the profile ends up under "...-ClassicBetaPvE2", but the list looks for "...-ClassicBetaPvE")
    sender = (ns.ResolveName and ns.ResolveName(sender, channel == "GUILD" or channel == "OFFICER")) or ns.fullName(sender)
    if not sender or ns.isMe(sender) then Comm.inSelf = Comm.inSelf + 1 return end
    if not allowFrom(sender) then return end
    Comm.received = Comm.received + 1
    count("rxBytes",#text)
    if ns.prof and ns.prof.activity then ns.prof.activity("rxBytes", #text) end
    if ns.prof and ns.prof.count then ns.prof.count("comm.rxBytes", #text) end
    -- The presence handler stores whole-second timestamps. Coalesce only
    -- its notification; every packet still goes through protocol processing.
    local second = math.floor(entry.t)
    if entry.seenSecond ~= second or entry.seenName ~= sender then
        entry.seenSecond, entry.seenName = second, sender
        ns.Fire("VPSRAID_SEEN", sender)
    end
    local kind = text:sub(1, 1)
    if kind == "!" then
        dispatch(sender, channel, text:sub(2))
    elseif kind == "#" then
        local mid, i, total, chunk = text:match("^#(%d%d?%d?):(%d+):(%d+):(.*)$")
        if not mid then return end
        i, total = tonumber(i), tonumber(total)
        if not i or not total or total < 1 or total > PART_MAX_TOTAL or i < 1 or i > total then Comm.badMsg = Comm.badMsg + 1 return end
        local key = sender .. "\001" .. mid
        local p = partial[key]
        if p and (p.total ~= total or p.channel ~= channel) then release(key) Comm.badMsg = Comm.badMsg + 1 return end
        if not p then
            -- only a few open partial messages per sender at a time (memory)
            local open=openBy[sender] or 0
            if open>=PART_MAX_PER_SENDER or openN>=2048 then Comm.badMsg=Comm.badMsg+1 return end
            openBy[sender],openN=open+1,openN+1
            p = { total = total, got = 0, parts = {}, bytes = 0, t = GetTime(), start = GetTime(), sender = sender, channel = channel }
            partial[key] = p
        end
        if #chunk > LIMITS.chunk or (p.parts[i] and p.parts[i] ~= chunk) then release(key) Comm.badMsg = Comm.badMsg + 1 return end
        p.t = GetTime()
        if p.parts[i] and ns.prof and ns.prof.count then ns.prof.count("comm.duplicateFragment") end
        if not p.parts[i] then
            if bytes+#chunk>8388608 or fragments>=40000 then release(key) Comm.badMsg=Comm.badMsg+1 return end
            bytes=bytes+#chunk
            p.bytes = p.bytes + #chunk
            if p.bytes > LIMITS.message then release(key) Comm.badMsg = Comm.badMsg + 1 return end
            p.parts[i] = chunk
            p.got = p.got + 1
            fragments=fragments+1
        end
        if p.got == p.total then
            release(key)
            dispatch(sender, channel, profileCall("comm.assemble", table.concat, p.parts))
        end
    end
end)
-- clean up orphaned partial messages
C_Timer.NewTicker(60, function()
    local now = GetTime()
    for k, p in pairs(partial) do
        if now - p.t > 120 or now - p.start > 1800 then release(k) end
    end
    -- full throttle buckets no longer need an entry
    for k, b in pairs(rate) do
        if now - b.t > 60 then rate[k] = nil end
    end
end)

local function registerPrefix()
    if C_ChatInfo.RegisterAddonMessagePrefix then
        for _, p in ipairs(PREFIXES) do
            local ok, r = pcall(C_ChatInfo.RegisterAddonMessagePrefix, p)
            if p == PREFIX then Comm.prefixResult = ok and tostring(r) or ("Fehler: " .. tostring(r)) end
        end
    end
    Comm.prefixOk = C_ChatInfo.IsAddonMessagePrefixRegistered and C_ChatInfo.IsAddonMessagePrefixRegistered(PREFIX)
end
-- register already while loading (not only at login) so no early messages are lost
registerPrefix()
ns.On("PLAYER_LOGIN", registerPrefix)

-- /vpsraid ping: everyone with Oasis answers via whisper -> shows whether messages go back and forth
-- PING/PONG throttled: otherwise a manipulated client could force chat lines and replies with continuous PINGs
local pingAt, pingAny, pongAny = {}, 0, 0
Comm.On("PING", function(sender, channel, t)
    local now = GetTime()
    if now - (pingAt[sender] or -999) < 30 or now - pingAny < 2 then return end
    pingAt[sender], pingAny = now, now
    ns.print(("PING von %s empfangen (%s) - antworte ..."):format(ns.short(sender), tostring(channel)))
    Comm.Whisper(sender, "PONG", tostring(t or ""):sub(1, 20), ns.version)
end)
Comm.On("PONG", function(sender, _, t, ver)
    local now = GetTime()
    if now - pongAny < 0.2 then return end
    pongAny = now
    local ms = tonumber(t) and math.floor((now - tonumber(t)) * 1000) or nil
    if ms and (ms < 0 or ms > 600000) then ms = nil end
    ns.print(("PONG von %s  (v%s%s)"):format(ns.short(sender), tostring(ver or "?"):sub(1, 16), ms and (", " .. ms .. " ms") or ""))
end)
function Comm.Diag()
    return {
        ("Prefix %s angemeldet: %s (%s)"):format(PREFIX, tostring(Comm.prefixOk), tostring(Comm.prefixResult)),
        ("Gesendet: %d  Â·  Empfangen: %d  Â·  Warteschlange: %d"):format(Comm.sent, Comm.received, queued),
        ("Letztes Senden: %s"):format(tostring(Comm.lastResult or "-")),
        ("Sperr-Abfragen (nur Info): Lockdown=%s  AddonRestricted=%s"):format(lockState()),
        ("In Gilde: %s"):format(tostring(IsInGuild())),
        ("Komprimierung: %s  Â·  gespart: %d Zeichen"):format(canZip and "an" or "nicht verfuegbar", Comm.zipSaved),
        ("Profile empfangen: %d  Â·  unvollstaendige Teilnachrichten: %d"):format(Comm.hellos or 0, (function() local n = 0 for _ in pairs(partial) do n = n + 1 end return n end)()),
        ("Eingang: alle Addons %d  Â·  VPS Raid %d  Â·  geheim %d  Â·  als 'ich' verworfen %d"):format(Comm.inRaw, Comm.inOasis, Comm.inSecret, Comm.inSelf),
        ("Zuletzt von: %s  Â·  ich bin: %s / %s"):format(tostring(Comm.lastFrom), tostring(ns.me()), tostring(ns._meRoster)),
        ("Schutz: gedrosselt %d  Â·  kaputt/zu gross %d  Â·  verworfen %d (Zukunft %d, Grenze %d)"):format(Comm.flood or 0, Comm.badMsg or 0,
            ns.Store and ns.Store.rejected or 0, ns.Store and ns.Store.future or 0, ns.Store and ns.Store.capped or 0),
    }
end
ns.slash.ping = function(target)
    if target and target ~= "" then
        Comm.Whisper(target, "PING", tostring(GetTime()))
        ns.print("PING per Fluestern an " .. target .. " gesendet.")
    else
        Comm.Guild("PING", tostring(GetTime()))
        ns.print("PING an die Gilde gesendet - wer VPS Raid hat, antwortet gleich.")
    end
    for _, l in ipairs(Comm.Diag()) do ns.print("  " .. l) end
end

------------------------------------------------------------------------
-- Store: replicated collections
-- Jeder Datensatz: id, u (geaendert), by (Autor), del (geloescht)
------------------------------------------------------------------------
local Store = {}
ns.Store = Store
local RETENTION = {
    events = 120 * 86400,
    signups = 120 * 86400,
    loot = 120 * 86400,
    rpreq = 120 * 86400,
    points = 3650 * 86400,
    raidplan = 120 * 86400,
    attend = 120 * 86400,
    kader = 3650 * 86400,
    absent = 120 * 86400,
    tactics = 3650 * 86400,
    sres = 120 * 86400,
    raidint = 120 * 86400,
    guildcfg = 3650 * 86400,
    raidroles = math.huge,
    raidteams = 3650 * 86400,
    dkp = 3650 * 86400,
}

-- 0.5.617 privacy: leadership collections (log, former members, ban list, applicants, bank log) go only
-- via the officer channel, are accepted only by officers and deleted for everyone else
local OFFICER_ONLY = {}
Store.OFFICER_ONLY = OFFICER_ONLY
local function amOfficer() return ns.isOfficer() and true or false end
local function isOfficerName(name)
    local r = ns.Admin and ns.Admin.RoleOf and ns.Admin.RoleOf(name)
    return r == "officer" or r == "lead"
end

local function coll(name)
    if not RETENTION[name] then return {} end
    ns.db.store[name] = ns.db.store[name] or {}
    return ns.db.store[name]
end
Store.coll = coll

function Store.Get(name, id) return coll(name)[id] end

-- all non-deleted records, optionally filtered
-- Guild name of the current character: Oasis stores per ACCOUNT - alts without/with another guild share
-- the same file. Records therefore carry the guild name (gn); foreign ones are neither shown nor distributed (08.10.).
local function myGuild()
    return ns.GuildScope(true)
end
Store.MyGuild = myGuild
local function ownGuild(r)
    if not r.gn then return true end      -- old records without tag: as before
    local g = myGuild()
    return RULES.CanReadGuild(r, g)      -- unknown guild: don't show tagged foreign data
end
Store.OwnGuild = ownGuild
function Store.List(name, filter, checkpoint)
    local out, guild = {}, myGuild()
    if checkpoint then
        local records = coll(name)
        local keys = {}
        for id in pairs(records) do keys[#keys + 1] = id end
        for _, id in ipairs(keys) do
            local r = records[id]
            if r and not r.del and (not r.gn or RULES.CanReadGuild(r, guild)) and (not filter or filter(r)) then
                out[#out + 1] = r
            end
            checkpoint()
        end
        return out
    end
    for _, r in pairs(coll(name)) do
        if not r.del and (not r.gn or RULES.CanReadGuild(r, guild)) and (not filter or filter(r)) then out[#out + 1] = r end
    end
    return out
end

------------------------------------------------------------------------
-- Author check on receive (rules per collection: ns.Admin.AUTH, rights: ns.Admin.MayAuthor)
-- actor = who made the change: for "U" the sender itself, for sync ("UB",
-- relayed) the field mb (last modified by) or by (creator).
-- Unknown (guild list not loaded yet) -> defer and check again on ROSTER.
------------------------------------------------------------------------
local held, heldN = {}, 0
Store.rejected = 0
local function sameName(a, b)
    if ns.Admin and ns.Admin.SameName then return ns.Admin.SameName(a, b) end
    return a == b
end
local function isDemoRec(rec) return rec.demo or tostring(rec.id or ""):find("demo-", 1, true) ~= nil end
-- true | false | nil (defer)
local function authorize(name, rec, actor)
    local A = ns.Admin
    local g = A and A.AUTH and A.AUTH[name]
    if not g then return true end
    if isDemoRec(rec) or rec.sim then return false end   -- Demo/sim data is never sent
    if not actor or actor == "" then return false end
    local ok, r = pcall(g, rec, actor, coll(name)[rec.id])
    if not ok then ns.debug("Urheber-Pruefung", name, r) return false end
    return r
end
Store.Authorize = authorize
function Store.HeldCount() return heldN end

------------------------------------------------------------------------
-- Hardening on receive (threat: manipulated clients in guild/group/whisper)
--  * timestamp u at most FUTURE_SLACK in the future (otherwise "eternal win" over every later change)
--  * Relayed records (UB) carry an unverifiable mb/by. For leadership data (STRICT_RELAY)
--    the RELAYER must therefore be at least an officer too - otherwise any member could
--    inject guild settings/appointments/announcements "in the name of the guild master".
--  * OWNED: personal collections - only the author (or officers) may change/delete others' records,
--    the author (by) of an existing record is immutable.
--  * Amounts: at most COLL_MAX records per collection and AUTHOR_MAX per author (memory/SavedVariables).
------------------------------------------------------------------------
local FUTURE_SLACK = 900
local MAX_ID = 160
local COLL_MAX, AUTHOR_MAX = 8000, 800
local DAY_NEW, newToday = 300, {}   -- Flood brake for the save file
Store.FUTURE_SLACK = FUTURE_SLACK
-- Collection -> right the RELAYER must have itself (raid leader data: raid assistant and up).
-- So that authorized members answer first during sync, members without rights wait longer (SYNCREQ).
-- 0.5.643: polls no longer - otherwise a poll never arrived if the creator was offline and only members
-- had it. The creator is still checked (AUTH polls), changing/deleting others' records stays reserved to officers.
local STRICT_RELAY = {raidroles="officer", events="officer", raidplan="officer", tactics="officer", rpreq="officer", points="officer", kader="officer", guildcfg="officer", raidteams="officer", dkp="officer", loot="officer", attend="officer"}
local OWNED = {absent=true, signups=true, sres=true, raidint=true}
-- Relayed records (sync): whoever is not the author may only pass on NEW, non-critical records.
-- Changing/deleting others' records and everything in here only by officers (or the author).
-- (bank/ranks only: everything else MUST be relayable, otherwise offline members never get
--  Deathroll results, sign-ups, votes, loot etc. - the author check (AUTH) still runs)
local RELAY_SENSITIVE = { bank = true, banklog = true, bankworth = true, rank = true }
Store.STRICT_RELAY, Store.OWNED = STRICT_RELAY, OWNED
Store.future, Store.capped = 0, 0
local curNet, curRelay = false, false   -- Context of the record currently being checked (for the suspicion monitor)
Store.rejectWhy = {}   -- collection + reason -> count (for /vpsraid abgleich)
local function reject(why, name, rec, actor)
    Store.rejected = Store.rejected + 1
    local wk = tostring(name) .. ": " .. tostring(why)
    Store.rejectWhy[wk] = (Store.rejectWhy[wk] or 0) + 1
    -- only count directly sent records: relayed ones (sync) don't come from the sender itself
    if curNet and not curRelay and actor and ns.Suspect and ns.Suspect.Note then
        pcall(ns.Suspect.Note, actor, why, name)
    end
    ns.debug("verworfen (" .. why .. ")", name, rec and rec.id, actor)
    return false
end
local function isOfficer(name)
    local A = ns.Admin
    if not (A and A.MayAuthor) then return false end
    local ok, r = pcall(A.MayAuthor, name, "officer")
    if not ok then return false end
    return r
end
-- counters per collection (total + per author), built on demand, discarded on prune
local counts = {}
local function countsOf(name)
    local c = counts[name]
    if c then return c end
    c = { total = 0, by = {} }
    local keys = {}
    local started = ns.prof and debugprofilestop()
    for _, r in pairs(coll(name)) do
        c.total = c.total + 1
        local author = type(r) == "table" and type(r.by) == "string" and r.by or ""
        local k = keys[author]
        if k == nil then k = whoKey(author) keys[author] = k end
        c.by[k] = (c.by[k] or 0) + 1
    end
    counts[name] = c
    if started and ns.prof and ns.prof.detail then ns.prof.detail("merge.buildQuotaIndex", debugprofilestop()-started) end
    return c
end
-- deferred records per collection (for /vpsraid abgleich)
function Store.HeldByColl()
    local out = {}
    for _, h in pairs(held) do out[h.name] = (out[h.name] or 0) + 1 end
    return out
end
local function holdRec(name, rec, sender, relay)
    local key = name .. "|" .. tostring(rec.id)
    local h = held[key]
    if not h then heldN = heldN + 1 end
    if not h or RULES.Compare(rec, h.rec) > 0 then
        held[key] = { name = name, rec = rec, sender = sender, relay = relay, t = h and h.t or GetTime() }
    end
    if heldN > 3000 then held, heldN = {}, 0 end
    return false
end

-- apply locally if newer
local function merge(name, rec, fromNet, actor, relay, origin)
    if name == "orders" then return false end
    local profile = fromNet and ns.prof
    local started = profile and debugprofilestop()
    local guild = fromNet and type(rec) == "table" and rec.gn and myGuild()
    if type(rec) ~= "table" then return false end
    if fromNet and (not guild or rec.gn ~= guild) then return false end
    local id = rec.id
    if (type(id) ~= "string" and type(id) ~= "number") or id == "" then return false end
    curNet, curRelay = fromNet and true or false, relay and true or false
    -- ignore senders sending masses of forged data for a while
    if fromNet and actor and ns.Suspect and ns.Suspect.Ignored and ns.Suspect.Ignored(actor) then return false end
    if fromNet then
        -- Basic check of foreign data: types, lengths, timestamps
        if #tostring(id) > MAX_ID then return reject("id zu lang", name, rec, actor) end
        if rec.u ~= nil and not finite(rec.u) then return reject("u kein Zahlwert", name, rec, actor) end
        if (rec.u or 0) > ns.now() + FUTURE_SLACK then
            Store.future = Store.future + 1
            return reject("Zeitstempel in der Zukunft", name, rec, actor)
        end
        if rec.by ~= nil and type(rec.by) ~= "string" then return reject("by", name, rec, actor) end
        if rec.mb ~= nil and type(rec.mb) ~= "string" then return reject("mb", name, rec, actor) end
        if rec.rv ~= nil and (type(rec.rv) ~= "string" or #rec.rv > 160 or rec.rv:find("[%c|]")) then return reject("rv", name, rec, actor) end
        if started and profile.detail then
            local tick = debugprofilestop()
            profile.detail("merge.shape", tick - started)
            started = tick
        end
        for k, v in pairs(rec) do
            if type(k) ~= "string" then rec[k] = nil
            elseif type(v) == "string" then rec[k] = ns.CleanText(v, REC_MAX_VAL)
            elseif type(v) == "number" and not finite(v) then rec[k] = nil
            elseif type(v) == "table" or type(v) == "function" or type(v) == "userdata" then rec[k] = nil end
        end
    end
    if started and profile.detail then
        local tick = debugprofilestop()
        profile.detail("merge.normalize", tick - started)
        started = tick
    end
    if fromNet and actor ~= nil then
        local sender = actor
        if not relay then
            -- forgery: "last modified by" doesn't match the sender
            if rec.mb and rec.mb ~= "" and not sameName(rec.mb, actor) then return reject("mb~=Absender", name, rec, actor) end
            -- fill missing mb (older clients) with the real sender - otherwise a later
            -- relay could present the creator (by) as the author
            if not rec.mb or rec.mb == "" then rec.mb = actor end
        else
            actor = (rec.mb ~= nil and rec.mb ~= "") and rec.mb or rec.by
            if name == "avotes" then actor = sender end
        end
        local cur = coll(name)[id]
        if relay then
            -- guild settings are only passed on by their owner (otherwise officers could forge the guild leadership)
            if name == "guildcfg" and not (rec.by and sameName(rec.by, sender)) then
                return reject("guildcfg nur vom Besitzer", name, rec, sender)
            end
            -- claimed author is not the relayer: only officers may change others' records,
            -- delete them or pass on critical collections
            -- existing record: relaying a newer version is ok as long as the creator (by) stays the same
            local authorSwap = cur and cur.by and rec.by and not sameName(cur.by, rec.by)
            if actor and actor ~= "" and not sameName(actor, sender) and (authorSwap or rec.del or RELAY_SENSITIVE[name]) then
                local off = isOfficer(sender)
                if off == nil then return holdRec(name, rec, sender, relay) end
                if not off then return reject("fremder Satz weitergereicht", name, rec, sender) end
            end
        end
        if started and profile.detail then
            local tick = debugprofilestop()
            profile.detail("merge.relay", tick - started)
            started = tick
        end
        if cur and (cur.u or 0) > (rec.u or 0) then
            if ns.prof and ns.prof.count then ns.prof.count("comm.older") ns.prof.count("merge.outcome." .. (origin or "other") .. ".older") end
            return false,"covered"
        end
        -- let only officers relay leadership data
        if relay and STRICT_RELAY[name] then
            local okR = ns.Admin.CanRelay(name, rec, sender, actor)
            if okR == nil then return holdRec(name, rec, sender, relay) end
            if not okR then return reject("Weiterreichen von Leitungsdaten ohne Rechte", name, rec, sender) end
        end
        -- personal records: only the author (or officers)
        if OWNED[name] then
            local owner = (cur and cur.by) or rec.by
            local mine = actor and actor ~= "" and owner and owner ~= "" and sameName(owner, actor)
            if mine and cur and cur.by and rec.by and not sameName(cur.by, rec.by) then mine = false end
            if not mine then
                local off = isOfficer(actor)
                if off == nil then return holdRec(name, rec, sender, relay) end
                if not off then return reject("fremder Datensatz", name, rec, actor) end
            end
        end
        if STRICT_RELAY[name] and rec.by then
            local author = cur and cur.by or actor
            if (cur or rec.mb == nil or sameName(rec.mb, actor)) and not sameName(rec.by, author) and not relay then
                return reject("invalid record author", name, rec, sender)
            end
            if cur and cur.by and not sameName(cur.by,rec.by) then
                return reject("changed record author",name,rec,sender)
            end
        end
        local ok = authorize(name, rec, actor)
        if ok == nil then return holdRec(name, rec, sender, relay)
        elseif not ok then return reject("keine Rechte", name, rec, actor) end
        if started and profile.detail then
            local tick = debugprofilestop()
            profile.detail("merge.authority", tick - started)
            started = tick
        end
        -- amount limits only for NEW records
        if not cur then
            local cnt = countsOf(name)
            -- additionally: per author and collection at most DAY_NEW freshly created records (last 24 h)
            -- (older records from sync don't count, otherwise the first login sync gets throttled)
            local fresh = (tonumber(rec.u) or 0) > ns.now() - 86400
            local dk = name .. "|" .. whoKey(rec.by or actor or "")
            if fresh then newToday[dk] = (newToday[dk] or 0) + 1 end
            if fresh and newToday[dk] > DAY_NEW and isOfficer(rec.by or actor) == false then
                Store.capped = Store.capped + 1
                return reject("Tages-Grenze", name, rec, actor)
            end
            if cnt.total >= COLL_MAX or (cnt.by[whoKey(rec.by or actor or "")] or 0) >= AUTHOR_MAX
                or (cnt.by[whoKey(sender or "")] or 0) >= AUTHOR_MAX then
                Store.capped = Store.capped + 1
                return reject("Mengen-Grenze", name, rec, actor)
            end
        end
    end
    if started and profile.detail then
        local tick = debugprofilestop()
        profile.detail("merge.limits", tick - started)
        started = tick
    end
    local c = coll(name)
    local old = c[id]
    -- For comparison use the same anonymized content as in storage.
    if name == "avotes" then rec.by, rec.mb = nil, nil end
    if old and old ~= rec then
        local order = RULES.Compare(rec, old)
        if started and profile.detail then
            local tick = debugprofilestop()
            profile.detail("merge.compare", tick - started)
            started = tick
        end
        if order <= 0 then
            if ns.prof and ns.prof.count then
                ns.prof.count(order == 0 and "comm.equal" or "comm.older")
                ns.prof.count("merge.outcome." .. (origin or "other") .. (order == 0 and ".equal" or ".older"))
            end
            return false,"covered"
        end
    end
    -- secret votes: never store a name
    if name == "avotes" then rec.by, rec.mb = nil, nil end
    c[id] = rec
    if fromNet and ns.prof and ns.prof.count then ns.prof.count("comm.recordsChanged") ns.prof.count("merge.outcome." .. (origin or "other") .. ".changed") end
    if not old and counts[name] then
        local cnt = counts[name]
        cnt.total = cnt.total + 1
        local k = whoKey(type(rec.by) == "string" and rec.by or "")
        cnt.by[k] = (cnt.by[k] or 0) + 1
    end
    if started and profile.detail then
        local tick = debugprofilestop()
        profile.detail("merge.commit", tick - started)
        started = tick
    end
    ns.Fire("STORE", name, rec, old)
    if started and profile.detail then profile.detail("merge.storeListeners", debugprofilestop() - started) end
    return true
end
Store.merge = merge

-- recheck deferred records (guild list/leadership settings loaded)
local recheckDue = false
function Store.Recheck()
    recheckDue = false
    local now = GetTime()
    -- collect first, then check (merge may defer again)
    local list = {}
    for key, h in pairs(held) do list[#list + 1] = h held[key] = nil end
    heldN = 0
    for _, h in ipairs(list) do
        if now - h.t <= 1800 then
            merge(h.name, h.rec, true, h.sender, h.relay)
            -- still unknown -> keep the original waiting time
            local k = h.name .. "|" .. tostring(h.rec.id)
            if held[k] then held[k].t = h.t end
        end
    end
end
local function recheckSoon()
    if recheckDue or heldN == 0 then return end
    recheckDue = true
    ns.After(0.5, function() pcall(Store.Recheck) end)
end
ns.Listen("ROSTER", recheckSoon, "Pending authorization")
ns.Listen("STORE", function(name) if name == "guildcfg" then recheckSoon() end end)

-- create/change and send to the guild
function Store.Put(name, rec)
    -- no guild data without a guild (otherwise an alt using the same account file would later distribute it to its guild)
    if not myGuild() or not RETENTION[name] then return nil end
    if authorize(name, rec, ns.me()) ~= true then return nil end
    if OFFICER_ONLY[name] and not amOfficer() then return rec end
    rec.gn = rec.gn or myGuild()
    local previous = coll(name)[rec.id]
    rec.u = math.max(ns.now(), (rec.u or 0) + 1, ((previous and previous.u) or 0) + 1)
    ns.db.meta.revSeq = (ns.db.meta.revSeq or 0) + 1
    -- Anonymous votes also get a revision without character name.
    rec.rv = ("%08x%08x:%d"):format(math.random(0, 2147483646), math.random(0, 2147483646), ns.db.meta.revSeq)
    rec.by = (previous and previous.by) or ns.me()
    rec.mb = ns.me()   -- last modified by (author check on receive)
    if name == "avotes" then rec.by, rec.mb = nil, nil end
    if not merge(name, rec) then return nil end
    -- demo data (/vpsraid demo) stays local
    if rec.demo or tostring(rec.id):find("demo-", 1, true) then return rec end
    -- send groups/requests/pins immediately, don't wait behind sync packets
    -- 0.5.708: deaths too - otherwise they waited behind sync packets (up to minutes) and the notice came far too late
    local fast = name == "raidroles" or name == "events" or name == "signups" or name == "loot" or name == "dkp"
    if IsInGuild() then Comm.SendEx({ ch = OFFICER_ONLY[name] and "OFFICER" or "GUILD", prio = fast }, "U", name, Comm.encodeRecord(rec)) end
    return rec
end
function Store.Delete(name, id)
    local r = coll(name)[id]
    if not r then return end
    local copy = {}
    for k, v in pairs(r) do copy[k] = v end
    copy.del = true
    Store.Put(name, copy)
end

-- guild collections only from guild members (guild channel or sender in the guild list),
-- never from strangers via real whisper/group/raid
Comm.On("U", function(sender, channel, name, recStr)
    if type(name) ~= "string" or not RETENTION[name] or type(recStr) ~= "string" then return end
    if OFFICER_ONLY[name] and not amOfficer() then return end
    if not Comm.FromGuild(sender) then Store.rejected = Store.rejected + 1 return end
    merge(name, Comm.decodeRecord(recStr), true, sender, false, "direct")
end)
-- bulk message on sync: UB^coll^rec^rec^...
local request
local function observed(token, sender)
    local p = ns.prof
    if not p or type(token) ~= "string" or #token > 64 then return end
    if not p.syncAudit then p.syncAudit = { order = {}, sessions = {} } end
    local audit = p.syncAudit
    local session = audit.sessions[token]
    if not session then
        if #audit.order >= 16 then audit.sessions[table.remove(audit.order,1)] = nil end
        session = { responders = {}, fingerprints = {}, peers = 0, batches = 0 }
        audit.sessions[token] = session
        audit.order[#audit.order+1] = token
    end
    local peer = session.responders[sender]
    if not peer then
        if session.peers >= 32 then return end
        peer = { ack=0, batch=0, records=0, covered=0, coveredBytes=0, bytes=0, sameBatch=0, done=0 }
        session.responders[sender] = peer
        session.peers = session.peers + 1
    end
    return peer, session
end
function Comm.SyncReport(out, profile)
    local audit = profile.syncAudit
    if not audit then return end
    for _, token in ipairs(audit.order) do
        out[#out+1] = "Sync " .. token
        for sender, peer in pairs(audit.sessions[token].responders) do
            out[#out+1] = ("%s ACK %d batches %d done %d applied/checked %d covered %d payload %d B covered %d B matching batches %d"):format(
                sender, peer.ack, peer.batch, peer.done, peer.records, peer.covered, peer.bytes, peer.coveredBytes, peer.sameBatch)
        end
    end
end
local function applyBatch(sender,channel,origin,name,...)
    local auditPeer = request and request.auditPeer
    if type(name)~="string" or not RETENTION[name] or not Comm.FromGuild(sender) then return false end
    if OFFICER_ONLY[name] and not amOfficer() then return false end
    local valid=select("#",...)>0
    for i=1,select("#",...) do
        local wire=select(i,...)
        local rec=type(wire)=="string" and profileCall("comm.decodeRecord", Comm.decodeRecord, wire)
        local ok,why=profileCall("comm.merge", merge, name,rec,true,sender,true,origin)
        if auditPeer then
            auditPeer.records = auditPeer.records + 1
            if why == "covered" then
                auditPeer.covered = auditPeer.covered + 1
                auditPeer.coveredBytes = auditPeer.coveredBytes + #wire
            end
        end
        if not ok and why~="covered" then
            valid=false
            if ns.prof and ns.prof.count then ns.prof.count("merge.outcome." .. origin .. ".notApplied") end
        end
    end
    if channel=="WHISPER" then Comm.BusyPeer(sender) end
    profileCall("comm.syncListeners", ns.Fire, "SYNCED")
    return valid
end
Comm.On("UB",function(sender,channel,name,...)
    if ns.prof and ns.prof.count and channel == "WHISPER" then ns.prof.count("sync.legacyUBUnattributed") end
    local origin = channel ~= "WHISPER" and "UB.broadcast" or (request and "UB.duringRequest" or "UB.unattributed")
    if channel == "WHISPER" and ns.prof and ns.prof.digestRequests then
        local sentAt = ns.prof.digestRequests[whoKey(sender) .. "|" .. tostring(name)]
        if sentAt and GetTime() - sentAt <= 60 then origin = "UB.possibleDigest" end
    end
    if ns.prof and ns.prof.count then ns.prof.count("sync.origin." .. origin) end
    if applyBatch(sender,channel,origin,name,...) and request and channel=="WHISPER"
        and not request.peer and Comm.FromGuild(sender) then request.legacy=true end
end)
-- New envelopes are sent only in response to a token-bearing request.
local function session(sender,token)
    local r=request
    if not r or r.token~=token or not r.guild or myGuild()~=r.guild or not Comm.FromGuild(sender)
        or (r.peer and not sameName(sender,r.peer)) then return end
    r.peer=sender
    return r
end
local function checksum(name,seq,rows)
    return ns.hash(name.."^"..seq.."^"..table.concat(rows,"^"))
end
Comm.On("UB2",function(sender,channel,token,seq,fp,name,...)
    if channel~="WHISPER" then return end
    local live = request
    local peer, audit
    if live and live.token == token and Comm.FromGuild(sender) then
        peer, audit = observed(token, sender)
    end
    if peer then
        peer.batch = peer.batch + 1
        local fields, size = {...}, 0
        for _, field in ipairs(fields) do size = size + #field end
        peer.bytes = peer.bytes + size
        if audit.batches < 256 and type(name) == "string" then
            local key = name .. ":" .. ns.hash(table.concat(fields, "^"))
            local first = audit.fingerprints[key]
            if first and first ~= sender then peer.sameBatch = peer.sameBatch + 1 end
            audit.fingerprints[key] = first or sender
            audit.batches = audit.batches + 1
        end
    end
    local r=session(sender,token)
    if not r then return end
    local n=tonumber(seq)
    if not n or n<1 or n%1~=0 or n>1000000 or (not RETENTION[name] and name ~= "orders") then r.bad=true return end
    if checksum(name,seq,{...})~=fp then r.bad=true return end
    if n<=r.seq then return end
    if n~=r.seq+1 then r.bad=true end
    -- A legacy peer includes retired batches in SYNCDONE. Verify the
    -- checksum and sequence above, then advance over this batch without decoding it.
    if name == "orders" then
        if select("#", ...) == 0 then r.bad = true end
        r.seq,r.progress=n,GetTime()
        return
    end
    -- An exception in a validator/listener must leave this request unverified.
    r.auditPeer = peer
    local ok,valid=pcall(applyBatch,sender,channel,"UB2",name,...)
    r.auditPeer = nil
    if not ok or not valid then r.bad=true count("syncRejected") end
    if not ok then ns.err("Comm UB2",valid) end
    r.seq,r.progress=n,GetTime()
end)

-- 0.5.617: non-officers delete previously received leadership data (once per session, when the guild list is there)
local officerPurged = false
ns.Listen("ROSTER", function()
    if officerPurged or not IsInGuild() then return end
    if not (ns.Radar and ns.Radar.roster and #ns.Radar.roster > 0) then return end
    officerPurged = true
    ns.After(10, function()
        if amOfficer() then return end
        for name in pairs(OFFICER_ONLY) do
            if ns.db.store[name] and next(ns.db.store[name]) then ns.db.store[name] = {} end
        end
    end)
end, "Officer-only migration")

local function prune()
    local now = ns.now()
    counts = {}
    for name, keep in pairs(RETENTION) do
        local c = coll(name)
        for id, r in pairs(c) do
            if type(r) ~= "table" then c[id] = nil
            else
                -- legacy: set timestamps far in the future (accepted before hardening) to now
                if type(r.u) ~= "number" or not finite(r.u) then r.u = 0 end
                if r.u > now + FUTURE_SLACK then r.u = now end
                local ref = r.u
                -- event time/expiry only within reasonable limits (otherwise a record lives forever)
                if name == "events" and type(r.ts) == "number" and r.ts < now + 400 * 86400 then ref = math.max(ref, r.ts) end
                if (name == "campfires" or name == "lfg") and type(r.exp) == "number" then ref = math.min(r.exp, r.u + 7 * 86400) end
                if now - ref > keep then c[id] = nil end
            end
        end
    end
end

-- once: sanitize existing texts in storage (data received before hardening)
local SEC_CLEAN = 1
local function cleanStored()
    if ns.db.meta.secClean == SEC_CLEAN then return end
    for name in pairs(RETENTION) do
        for _, r in pairs(coll(name)) do
            if type(r) == "table" then
                for k, v in pairs(r) do
                    if type(v) == "string" and v:find("|", 1, true) then r[k] = ns.CleanText(v, REC_MAX_VAL) end
                end
            end
        end
    end
    ns.db.meta.secClean = SEC_CLEAN
end

------------------------------------------------------------------------
-- Sync: newly logged-in members ask, a randomly chosen member answers
------------------------------------------------------------------------
local pendingReply = {}

-- broadcast = to ALL online members (guild channel) instead of only the asker:
-- so those already online also get a newcomer's data
-- always send small, important collections completely (not just "since last sync"):
-- a record that was missed once would otherwise never arrive
local ALWAYS_FULL = { polls = true, votes = true, events = true, signups = true, notices = true, guildcfg = true,
    raidplan = true, chatpin = true, softres = true, sres = true }
-- Shared round-robin producer. Snapshot keys only, read current revisions at use.
-- One producer or digest slice per timer turn. FIFO prevents starvation.
local pendingSlices,armed={},false
local function turn()
    local profile = ns.prof
    local started = profile and debugprofilestop()
    local job = table.remove(pendingSlices, 1)
    local beginWork = profile and debugprofilestop()
    local ok, err = pcall(job.fn)
    local endWork = profile and debugprofilestop()
    armed = #pendingSlices > 0
    if armed then ns.After(0, turn, "Shared work: dispatch next turn", true) end
    if profile and ns.prof == profile then
        local elapsed = endWork - beginWork
        if profile.add then
            profile.add(nil, "Shared work " .. job.label, elapsed)
            profile.add(nil, "Shared work scheduler", (beginWork - started) + (debugprofilestop() - endWork))
        end
        if profile.count then profile.queuePeak = math.max(profile.queuePeak or 0, #pendingSlices) end
        if profile.detail then profile.detail("work.wait " .. job.label, beginWork - (job.queuedAt or started)) end
        if profile.count and elapsed > 2 then profile.count("work.over2 " .. job.label) end
        if profile.count and not ok then profile.count("work.callbackError " .. job.label) end
    end
    if not ok then ns.err(job.label, err) end
end
local function later(delay, fn, label)
    if delay > 0 then ns.After(delay, function() later(0, fn, label) end, "Shared work: delayed " .. (label or "work")) return end
    pendingSlices[#pendingSlices+1] = {
        fn = fn, label = label or "Other", queuedAt = ns.prof and debugprofilestop(),
    }
    if not armed then armed = true ns.After(0, turn, "Shared work: dispatch next turn", true) end
end
ns.WorkLater = later
-- Resume one coroutine per scheduler turn. Never yield through pcall or a native API.
function ns.RunWork(label, work, onError)
    local clock = debugprofilestop
    local started, operations, lastUnit
    local worker = coroutine.create(function()
        work(function(phase)
            operations = operations + 1
            if phase and ns.prof and ns.prof.detail and clock then
                local now = clock()
                ns.prof.detail("phase " .. phase, now - lastUnit)
                lastUnit = now
            end
            local low = (label == "Badges.full" or label == "QuestItems.helpNotice" or label == "GearMatch.notice")
                and ns.db and ns.db.settings and ns.db.settings.lowPerformance
            if operations >= (low and 16 or 32) or (clock and clock() - started >= (low and 0.8 or 1.5)) then
                coroutine.yield()
            end
        end)
    end)
    local function step()
        started, operations = clock and clock(), 0
        lastUnit = started
        local ok, err = coroutine.resume(worker)
        if ns.prof and ns.prof.count then ns.prof.count("work.units " .. label, operations) end
        if not ok then
            if ns.prof and ns.prof.count then ns.prof.count("work.coroutineError " .. label) end
            if onError then onError() end
            ns.err(label, err)
        elseif coroutine.status(worker) ~= "dead" then
            later(0, step, label)
        end
    end
    later(0, step, label)
end
local function allowance(ms)
    if ns.CheapUpgrades and ns.CheapUpgrades.scanning then return math.min(0.5,ms) end
    return ms
end
local jobs, running={},false
local function advance(j)
    if j.failed or not IsInGuild() or myGuild()~=j.guild then j.failed=true count("cancelled") return true end
    if not j.name then
        j.name=table.remove(j.names)
        if not j.name then
            if j.done then j.done(j) end
            return true
        end
        j.off=OFFICER_ONLY[j.name]
        if j.off and not (amOfficer() and (j.broadcast or isOfficerName(j.target))) then j.name=nil if j.privileged then j.failed=true end return end
        j.keys,j.batch,j.size={}, {},0
        for k in pairs(coll(j.name)) do j.keys[#j.keys+1]=k end
        j.floor=(not j.only and ALWAYS_FULL[j.name] and not j.broadcast) and 0 or j.since
        return
    end
    local records=coll(j.name)
    for i=1,8 do
        local k=table.remove(j.keys)
        local r=k and records[k]
        if type(r)=="table" and (r.u or 0)>j.floor and not isDemoRec(r) and ownGuild(r) then
            local v=Comm.encodeRecord(r)
            j.batch[#j.batch+1]=v
            j.size=j.size+#v
        end
        if #j.keys==0 or j.size>1500 then
            if #j.batch>0 then
                if j.off and not (amOfficer() and (j.broadcast or isOfficerName(j.target))) then j.failed=true return true end
                local opts={ch=j.off and "OFFICER" or "GUILD",bulk=true,job=j}
                local ok
                j.seq=j.seq+1
                if j.broadcast then ok=Comm.SendEx(opts,"UB",j.name,unpack(j.batch))
                elseif j.token then
                    ok=Comm.SendEx(opts,"W",whoKey(j.target),"UB2",j.token,j.seq,checksum(j.name,j.seq,j.batch),j.name,unpack(j.batch))
                else ok=Comm.SendEx(opts,"W",whoKey(j.target),"UB",j.name,unpack(j.batch)) end
                if not ok then j.failed=true count("syncAdmission") return true end
            end
            j.batch,j.size={},0
            if #j.keys==0 then j.name=nil end
            return
        end
    end
end
local function work()
    local t=debugprofilestop and debugprofilestop()
    local combat=InCombatLockdown and InCombatLockdown()
    for i=1,combat and 2 or 16 do
        if queued>=96 or #jobs==0 then break end
        local j=table.remove(jobs,1)
        local ok,finished=pcall(advance,j)
        if not ok then j.failed=true ns.err("Comm sync",finished)
        elseif not finished then jobs[#jobs+1]=j end
        if t and debugprofilestop()-t>=allowance(combat and 0.5 or 1.5) then break end
    end
    if ns.prof then measure("sync",t) end
    running=#jobs>0
    if running then later(queued>=96 and 0.5 or combat and 0.1 or 0,work,"Sync.send") end
end
local function sendAllTo(target,since,broadcast,only,done,token)
    for _,j in ipairs(jobs) do
        if not j.failed and j.token==token and j.target==target and j.only==only and j.broadcast==broadcast and j.since<=since then return true end
    end
    if #jobs>=64 then count("busy") return false end
    local names={}
    if only then
        names[1]=only
    else
        names={"raidteams","raidroles"}
        for name in pairs(RETENTION) do
            if name~="raidteams" and name~="raidroles" then names[#names+1]=name end
        end
    end
    jobs[#jobs+1]={target=target,since=since,broadcast=broadcast,only=only,names=names,privileged=amOfficer() and (broadcast or isOfficerName(target)),seq=0,token=token,done=done,guild=myGuild()}
    if not running then running=true later(0,work,"Sync.send") end
    return true
end


local askedBack = {}
-- guild data only to guild members; per sender at most one full sync every 2 minutes
-- (otherwise a manipulated client could flood everyone's send queue with continuous SYNCREQs)
local syncServed = {}
local syncWin, syncWinN = 0, 0
Comm.On("SYNCREQ", function(sender, channel, since, back, retry, token)
    if not Comm.FromGuild(sender) then return end
    -- retry (first request went unanswered): only authorized members answer, abort messages don't count
    retry = retry == "1"
    if retry and not (ns.isOfficer() or (ns.Admin and ns.Admin.Can and ns.Admin.Can("raid.plan.sort"))) then return end
    since = tonumber(since) or 0
    if not finite(since) or since < 0 then since = 0 end
    if pendingReply[sender] then return end
    if syncServed[sender] and GetTime() - syncServed[sender] < 120 then return end
    -- serve at most 6 full syncs per minute in total (many senders at once = flood)
    if GetTime() - syncWin > 60 then syncWin, syncWinN = GetTime(), 0 end
    if syncWinN >= 6 then return end
    syncWinN = syncWinN + 1
    local direct = channel == "WHISPER"
    -- authorized members (raid assistant and up) answer first: only their relaying of leadership/raid data counts
    local priv = ns.isOfficer() or (ns.Admin and ns.Admin.Can and ns.Admin.Can("raid.plan.sort"))
    local delay = direct and 0.3 or (math.random(3, 20) / 10 + (priv and 0 or 2.5))
    pendingReply[sender] = true
    ns.After(delay, function()
        if pendingReply[sender] ~= true and not retry then pendingReply[sender] = nil return end
        pendingReply[sender] = nil
        if back=="1" or type(token)~="string" or #token>48 or not token:match("^v2%d+%-%d+%-%d+$") then token=nil end
        if not sendAllTo(sender,since,back=="1",nil,function(j)
            local opts={ch="GUILD",bulk=true,job=j,final=true}
            local ok
            if token then ok=Comm.SendEx(opts,"W",whoKey(sender),"SYNCDONE",token,j.seq,j.privileged and "1" or "0")
            else ok=Comm.SendEx(opts,"W",whoKey(sender),"SYNCDONE") end
            if not ok then j.failed=true count("syncAdmission") end
        end,token) then return end
        if not direct then Comm.Guild("SYNCACK", sender,token or "") end
        syncServed[sender] = GetTime()
        -- counter-request ("back"): I'm the newcomer and may have data that ALL present members
        -- don't know yet (e.g. changed offline) -> to the whole guild, not only to the asker
        Comm.BusyPeer(sender)
        if back ~= "1" and not askedBack[sender] then
            askedBack[sender] = true
            local mine = math.max(0, (Comm.prevAlive or 0) - 3600)
            ns.After(3, function() Comm.Whisper(sender, "SYNCREQ", mine, "1") end)
        end
    end)
end)
-- remember sync per member (0.5.515): i = got data from them, o = sent data to them
-- key = first name (Forever: sender "First-Realm", guild list "First Last-Realm")
local function peerKey(name) return ns.NameKey(name) end
function Comm.MarkPeer(sender, dir)
    if not sender or not ns.db then return end
    ns.db.meta.peers = ns.db.meta.peers or {}
    local k = peerKey(sender)
    if k == "" then return end
    local e = ns.db.meta.peers[k] or {}
    e[dir] = ns.now()
    ns.db.meta.peers[k] = e
    Comm.peerFresh = Comm.peerFresh or {}
    Comm.peerFresh[k] = GetTime()
    ns.Debounce("peerRefresh", 0.5, function() if ns.Radar and ns.Radar.RefreshRows then ns.Radar.RefreshRows() else ns.RefreshPage("radar") end end)
end
-- is a sync with them running right now? (data coming/going, until 3 s after the last packet)
Comm.peerBusy = {}
function Comm.BusyPeer(sender)
    local k = peerKey(sender)
    if k ~= "" then Comm.peerBusy[k] = GetTime() end
    ns.Debounce("peerRefresh", 0.3, function() if ns.Radar and ns.Radar.RefreshRows then ns.Radar.RefreshRows() else ns.RefreshPage("radar") end end)
end
function Comm.PeerBusy(name)
    local t = Comm.peerBusy[peerKey(name)]
    return t ~= nil and GetTime() - t < 3
end
-- last sync with a member: time (max), received, sent, just now (animation)
function Comm.PeerSync(name)
    local e = ns.db and ns.db.meta.peers and ns.db.meta.peers[peerKey(name)]
    if not e then return nil end
    local fr = Comm.peerFresh and Comm.peerFresh[peerKey(name)]
    return math.max(e.i or 0, e.o or 0), e.i, e.o, fr and GetTime() - fr < 4
end
local serial=0
local function failed(r, reason)
    if request~=r then return end
    request=nil
    Comm.syncing,Comm.noAnswer=nil,true
    Comm.syncStatus = reason or "Guild sync incomplete. Try again."
    count("syncIncomplete")
    ns.Fire("SYNCED")
    if r.peer and not r.repair then
        local generation=serial
        ns.After(125+math.random(0,15),function()
            if serial==generation and myGuild()==r.guild then Comm.RequestSync(true,true) end
        end)
    end
end
Comm.On("SYNCDONE",function(sender,channel,token,total,privileged)
    if channel~="WHISPER" or not Comm.FromGuild(sender) then return end
    if not token or token=="" then
        count("legacyDone")
        if request and not request.peer then request.legacy=true end
        return
    end
    if request and request.token == token then
        local peer = observed(token, sender)
        if peer then peer.done = peer.done + 1 end
    end
    local r=session(sender,token)
    if not r then return end
    if r.bad or tonumber(total)~=r.seq or amOfficer()~=r.off then failed(r) return end
    request=nil
    Comm.MarkPeer(sender,"i")
    -- Changes made while generating the snapshot must remain eligible next time.
    ns.db.meta.lastSync,ns.db.meta.lastSyncFrom=r.wall,sender
    ns.db.meta.syncVerifiedGuild=r.guild
    ns.db.meta.syncVerifiedAt=r.wall
    ns.db.meta.syncVerifiedOfficer=r.off and privileged=="1" and isOfficerName(sender) or false
    ns.db.meta.syncPending=nil
    Comm.syncing,Comm.noAnswer=nil,nil
    Comm.syncStatus = nil
    count("syncVerified")
    ns.Fire("SYNCED")
end)
Comm.On("SYNCACK",function(sender,channel,target,token)
    if Comm.rawChannel~="GUILD" or not Comm.FromGuild(sender) or not target or sameName(sender,target) then return end
    if pendingReply[target] then pendingReply[target]="cancel" end
    if sameName(target,ns.me()) and request and token==request.token then
        local peer = observed(token, sender)
        if peer then peer.ack = peer.ack + 1 end
        local r=session(sender,token)
        if r then r.progress=GetTime() end
    end
end)
function Comm.RequestSync(full,repair,manual)
    if not IsInGuild() then return false, "You are not in a guild." end
    local meta,guild=ns.db.meta,myGuild()
    if request and request.guild==guild and (not full or request.floor==0) then
        return false, "Guild sync is already running."
    end
    local since=(full or meta.syncPending or meta.syncVerifiedGuild~=guild or (amOfficer() and not meta.syncVerifiedOfficer)) and 0 or math.max(0,(meta.syncVerifiedAt or 0)-3600)
    serial=serial+1
    local r={guild=guild,off=amOfficer(),wall=ns.now(),progress=GetTime(),seq=0,floor=since,repair=repair,
        token=("v2%d-%d-%d"):format(ns.now(),math.random(1,99999999),serial)}
    request=r
    meta.syncPending=true
    if ns.prof and ns.prof.count then ns.prof.count(since == 0 and "comm.fullSync" or "comm.deltaSync") end
    Comm.syncing,Comm.noAnswer=GetTime(),nil
    Comm.syncStatus = nil
    if not Comm.Guild("SYNCREQ",since,"","",r.token) then
        failed(r, "Guild sync could not be sent.")
        return false, Comm.syncStatus
    end
    ns.Fire("SYNCED")
    ns.After(8,function()
        if request==r and not r.peer and not r.legacy then Comm.Guild("SYNCREQ",since,"","1",r.token) end
    end)
    if manual then
        -- A peer that served a recent request ignores new ones for two minutes.
        ns.After(125, function()
            if request == r and not r.peer and IsInGuild() and myGuild() == r.guild then
                Comm.Guild("SYNCREQ",since,"","",r.token)
            end
        end)
    end
    local replyTimeout = manual and 180 or 120
    local function check()
        if request~=r then return end
        if myGuild()~=r.guild or not IsInGuild() then failed(r) return end
        local idle=GetTime()-r.progress
        if not r.peer and idle>=replyTimeout and r.legacy then
            request=nil
            Comm.syncing,Comm.noAnswer=nil,nil
            Comm.syncStatus = "A peer answered, but the sync could not be verified."
            count("syncUnverified")
            ns.Fire("SYNCED")
        elseif idle>=(r.peer and 900 or replyTimeout) then
            failed(r, not r.peer and "No guild member answered the sync request." or nil)
        else ns.After(30,check) end
    end
    ns.After(30,check)
    return true
end

------------------------------------------------------------------------
-- Sync tick (safety net): every ~10 minutes everyone sends a tiny summary

-- per collection ("count:latest time"). Whoever sees that someone else is ahead in a collection

-- fetches only that collection. This way everything lost on the way arrives

-- (loading screen, connection lost, full send queue, incomplete login sync).

-- Brakes: not in combat/instances, per collection at most one request every 5 min,

-- per asker and collection at most one answer every 2 min.

------------------------------------------------------------------------

-- After login: request important small collections individually and COMPLETELY (since 0) - "DIGREQ" is understood by
-- older Oasis versions too. This way e.g. a poll created on another PC arrives.
function Comm.PullImportant(target)
    if not IsInGuild() then return end
    target = target or (ns.db.meta and ns.db.meta.lastSyncFrom)
    if not target or ns.isMe(target) then
        for _, m in ipairs((ns.Radar and ns.Radar.roster) or {}) do
            if m.online and not ns.isMe(m.name) and ns.Radar.HasAddon and ns.Radar.HasAddon(m.name) then target = m.name break end
        end
    end
    if not target or ns.isMe(target) then return end
    local i = 0
    for _, name in ipairs({ "raidroles", "raidteams", "events", "signups", "raidplan", "sres" }) do
        if RETENTION[name] then
            i = i + 1
            ns.After(i * 1.5, function() Comm.Whisper(target, "DIGREQ", name, 0) end)
        end
    end
    return target
end
ns.Listen("LOGIN", function() ns.After(75, function() pcall(Comm.PullImportant) end) end)

local function digestNow(name)
    if name == "orders" then return 0, 0, nil end
    local n, top, rows = 0, 0, {}
    for _, r in pairs(coll(name)) do
        if type(r) == "table" and not r.demo and not tostring(r.id):find("demo-", 1, true) and ownGuild(r) then
            n = n + 1
            top = math.max(top, tonumber(r.u) or 0)
            rows[#rows + 1] = tostring(r.id) .. ":" .. ns.hash(Comm.encodeRecord(r))
        end
    end
    table.sort(rows)
    return n, top, ns.hash(table.concat(rows, ","))
end
Comm.DigestOf = digestNow
-- 0.6.685: a fingerprint encodes and hashes every record of a collection, and every guild member's DIG asked for
-- all of them at once - a spike of 100+ ms in one frame. Now cached; a slightly old value at worst asks for a sync.
local DIG_FRESH, DIG_BUSY, DIG_STAGGER = 600, 60, 0.25
local digCache, revisions = {}, {}
local function digestOf(name)
    local c, now = digCache[name], GetTime()
    if c and now - c.at < (c.dirty and DIG_BUSY or DIG_FRESH) then return c.n, c.top, c.fp end
    local n, top, fp = digestNow(name)
    digCache[name] = { n = n, top = top, fp = fp, at = now }
    return n, top, fp
end
ns.Listen("STORE", function(name)
    local c = digCache[name]
    revisions[name]=(revisions[name] or 0)+1
    if c then c.dirty = true end
end)

function Comm.Digest()

    local parts, i = {}, 0

    for name in pairs(RETENTION) do

        local n, top, fingerprint = digestOf(name)

        if n > 0 then

            i = i + 1

            parts[i] = name .. ":" .. n .. ":" .. math.floor(top) .. ":" .. fingerprint

        end

    end

    table.sort(parts)

    return table.concat(parts, ",")

end

local function quietNow()

    if ns.inCombat and ns.inCombat() then return true end

    local inInst, kind = IsInInstance()

    return inInst and (kind == "raid" or kind == "party" or kind == "pvp" or kind == "arena") or false

end

-- A big collection must not cost one long frame either: the same fingerprint as digestNow, but computed in slices of at
-- most DIG_SLICE_MS, paused while in combat or an instance. Several askers for one collection share a single run.
local DIG_SLICE_MS = 2
local digRuns = {}
local function digestAsync(name, done, needsFingerprint)
    if name == "orders" then return done(0, 0, nil) end
    local c, t = digCache[name], GetTime()
    if c and t - c.at < (c.dirty and DIG_BUSY or DIG_FRESH) then return done(c.n, c.top, c.fp) end
    local run = digRuns[name]
    local waiter = { done = done, needsFingerprint = needsFingerprint }
    if run then run[#run + 1] = waiter return end
    run = { waiter }
    digRuns[name] = run
    local rev=revisions[name]
    local keys = {}
    local i, n, top, rows = 1, 0, 0, {}
    local candidates = needsFingerprint and {} or nil
    local function row(r)
        rows[#rows + 1] = tostring(r.id) .. ":" .. ns.hash(Comm.encodeRecord(r))
    end
    local function notify(fp)
        digRuns[name] = nil
        for _, request in ipairs(run) do request.done(n, top, fp) end
    end
    local clock = debugprofilestop
    local step
    local function summarize()
        if quietNow() then later(2, summarize, "Digest.summary") return end
        local start, records = clock and clock(), coll(name)
        while i <= #keys do
            local r = records[keys[i]]
            i = i + 1
            if type(r) == "table" and not r.demo and not tostring(r.id):find("demo-", 1, true) and ownGuild(r) then
                n = n + 1
                top = math.max(top, tonumber(r.u) or 0)
                candidates[n] = r
            end
            if i % 64 == 0 or (start and clock() - start >= allowance(DIG_SLICE_MS)) then
                later(0, summarize, "Digest.summary")
                return
            end
        end
        for _, request in ipairs(run) do
            if not request.needsFingerprint or request.needsFingerprint(n, top) then
                i = 1
                later(0, step, "Digest.step")
                return
            end
        end
        if ns.prof then ns.prof.count("digest.fingerprintSkipped") end
        notify(nil)
    end
    step = function()
        if quietNow() then later(2, step, "Digest.step") return end
        local t0, records = clock and clock(), coll(name)
        local count = candidates and #candidates or #keys
        while i <= count do
            local r = candidates and candidates[i] or records[keys[i]]
            i = i + 1
            if candidates then
                row(r)
            elseif type(r) == "table" and not r.demo and not tostring(r.id):find("demo-", 1, true) and ownGuild(r) then
                n = n + 1
                top = math.max(top, tonumber(r.u) or 0)
                row(r)
            end
            if i % 64 == 0 or (t0 and clock() - t0 >= allowance(DIG_SLICE_MS)) then later(0, step, "Digest.step") return end
        end
        -- Same djb2 modulo as Core.hash, including comma separators.
        local h,pos=5381,1
        local function finish()
            if quietNow() then later(2, finish, "Digest.finish") return end
            local start=clock and clock()
            while pos<=#rows do
                if pos>1 then h=(h*33+44)%2147483647 end
                local row=rows[pos]
                for b=1,#row do h=(h*33+row:byte(b))%2147483647 end
                pos=pos+1
                if pos%128==0 or (start and clock()-start>=allowance(DIG_SLICE_MS)) then later(0, finish, "Digest.finish") return end
            end
            local fp=("%08x"):format(h)
            digCache[name]={n=n,top=top,fp=fp,at=GetTime(),dirty=revisions[name]~=rev}
            notify(fp)
        end
        -- Bounded merge passes for large digests. Identical Lua string ordering.
        if #rows<=256 then table.sort(rows) later(0, finish, "Digest.finish") return end
        local tmp,width,base,out,left,right,mid,last={},1,1
        local function sortStep()
            if quietNow() then later(2, sortStep, "Digest.sortStep") return end
            local start=clock and clock()
            for k=1,2048 do
                if not out then
                    if base>n then
                        rows,tmp=tmp,rows
                        width,base=width*2,1
                        if width>=n then later(0, finish, "Digest.finish") return end
                    end
                    mid,last=math.min(base+width-1,n),math.min(base+2*width-1,n)
                    left,right,out=base,mid+1,base
                end
                if right>last or (left<=mid and rows[left]<=rows[right]) then
                    tmp[out]=rows[left] left=left+1
                else tmp[out]=rows[right] right=right+1 end
                out=out+1
                if out>last then base,out=last+1,nil end
                if k%32==0 and start and clock()-start>=allowance(DIG_SLICE_MS) then break end
            end
            later(0, sortStep, "Digest.sortStep")
        end
        later(0, sortStep, "Digest.sortStep")
    end
    later(0,function()
        for k in pairs(coll(name)) do keys[#keys+1]=k end
        later(0, candidates and summarize or step, candidates and "Digest.summary" or "Digest.step")
    end, "Digest.snapshot")
end
Comm.DigestAsync = digestAsync

local digAsked = {}     -- collection -> GetTime() of the last own request

local digServed = {}    -- "Name|Collection" -> GetTime() of the last answer

Comm.digStats = { sent = 0, asked = 0, served = 0 }

function Comm.SendDigest()

    if not IsInGuild() or quietNow() then return end
    -- one run at a time; a run that never finished (error in a slice) is given up after 5 minutes
    if Comm.digSendAt and GetTime() - Comm.digSendAt < 300 then return end
    Comm.digSendAt = GetTime()
    local names, parts, i = {}, {}, 0
    for name in pairs(RETENTION) do names[#names + 1] = name end
    local function nextName()
        i = i + 1
        local name = names[i]
        if not name then
            Comm.digSendAt = nil
            if quietNow() or #parts == 0 then return end
            table.sort(parts)
            Comm.SendEx({ ch = "GUILD", bulk = true }, "DIG", table.concat(parts, ","))
            Comm.digStats.sent = Comm.digStats.sent + 1
            return
        end
        digestAsync(name, function(n, top, fingerprint)
            if n > 0 then parts[#parts + 1] = name .. ":" .. n .. ":" .. math.floor(top) .. ":" .. fingerprint end
            ns.After(DIG_STAGGER, nextName)
        end)
    end
    nextName()

end

Comm.On("DIG", function(sender, channel, d)

    if type(d) ~= "string" or #d > 4000 or Comm.rawChannel ~= "GUILD" or not Comm.FromGuild(sender) then return end

    if quietNow() then return end

    local function checkEntry(entry)
        local name, n, top, fingerprint = entry:match("^([%w_]+):(%d+):(%d+):?(%x*)$")

        n, top = tonumber(n), tonumber(top)

        if RETENTION[name] and finite(n) and finite(top) and top <= ns.now() + 600
            and GetTime() - (digAsked[name] or -999) > 300 then

            digestAsync(name, function(myN, myTop, myFingerprint)

            -- they're ahead: newer changes, or equally new but more entries (I'm missing older ones)

            local newer = top > myTop + 2

            local more = (not newer) and n > myN and top >= myTop

            local different = myFingerprint and fingerprint and fingerprint ~= "" and fingerprint ~= myFingerprint and n == myN and top == myTop
            if (newer or more or different) and GetTime() - (digAsked[name] or -999) > 300 then

                digAsked[name] = GetTime()

                local since = newer and math.max(0, myTop - 3600) or 0

                -- wait briefly at random: if more than one sees the same gap, not everyone asks at once

                ns.After(math.random(2, 12), function()

                    Comm.Whisper(sender, "DIGREQ", name, since)

                    Comm.digStats.asked = Comm.digStats.asked + 1

                end)

            end

            end, function(myN, myTop)
                return fingerprint and fingerprint ~= "" and n == myN and top == myTop
            end)

        end

    end

    -- 0.6.685: one collection at a time, spread over frames
    local step = 0
    for entry in d:gmatch("[^,]+") do
        step = step + 1
        if step == 1 then
            checkEntry(entry)
        else
            ns.After((step - 1) * DIG_STAGGER, function()
                if not quietNow() then checkEntry(entry) end
            end)
        end
    end

end)

Comm.On("DIGREQ", function(sender, channel, name, since)

    if type(name) ~= "string" or not RETENTION[name] or not Comm.FromGuild(sender) then return end

    since = tonumber(since) or 0

    if not finite(since) or since < 0 then since = 0 end

    local key = tostring(sender) .. "|" .. name

    if GetTime() - (digServed[key] or -999) < 120 then return end

    if not sendAllTo(sender,since,false,name) then return end
    digServed[key]=GetTime()
    Comm.digStats.served = Comm.digStats.served + 1

end)

ns.Listen("LOGIN", function()

    -- first tick after the login sync, then every ~10 min (randomized so not everyone sends at once)

    local function loop()

        pcall(Comm.SendDigest)

        ns.After(ns.BackgroundMinutes("raidDigestMinutes") * 60 + math.random(0, 120), loop)

    end

    ns.After(180 + math.random(0, 120), loop)

end)

ns.slash.digest = function()

    local st = Comm.digStats

    ns.print(("Abgleich-Takt: gesendet %d  Â·  nachgefragt %d  Â·  beantwortet %d"):format(st.sent, st.asked, st.served))

    ns.print("  " .. Comm.Digest():sub(1, 240))

end



ns.slash.sync = function()
    local sent, reason = Comm.RequestSync(true, nil, true)
    ns.print(L[sent and "Full sync requested." or reason])
end

-- Do not store helper fields ("_src", "_makers" ...) that pages attach to records for display
ns.On("PLAYER_LOGOUT", function()
    for _, c in pairs(ns.db.store or {}) do
        for _, r in pairs(c) do
            if type(r) == "table" then
                for k in pairs(r) do
                    if type(k) == "string" and k:sub(1, 1) == "_" then r[k] = nil end
                end
            end
        end
    end
end)

ns.Listen("LOGIN", function()
    prune()
    pcall(cleanStored)
    -- when was I last online? (for the counter-request to others)
    Comm.prevAlive = ns.db.meta.lastAlive or ns.db.meta.lastSync or 0
    ns.db.meta.lastAlive = ns.now()
    ns.Every(60, function() ns.db.meta.lastAlive = ns.now() end)
    ns.After(12, function() Comm.SendDigest() end)
    ns.Every(600, prune)
end)

function Comm.Perf(reset)
    if reset then stats={} return end
    print("VPS Raid TX/RX",Comm.sent,Comm.received,"queue/jobs",queued,#jobs,"partial/bytes",openN,bytes,"bad",Comm.badMsg,"zipSaved",Comm.zipSaved)
    for k,v in pairs(stats) do print(k,("%.2f"):format(v)) end
end
