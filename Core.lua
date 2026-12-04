-- Modified by Messihas and Momon for VPS Raid on 2026-11-30; see CHANGES.md. Upstream: OASIS 0.6.715.
-- Modified for VPS Raid, an independent fork of OASIS 0.6.715 (2026-11-30).
-- Oasis guild hub - core: database, events, helper functions
local ADDON, ns = ...
local L = ns.L
VPSRaid = ns
ns.version = "0.1.9-alpha"
ns.versionDate = "02.12.2026"
ns.SUPPORT_URL = ""   -- Link for "Copy report" (e.g. Discord invite); empty = text only
ns.WAGO_ID = ""       -- Wago project ID for Wago Analytics (empty = off)   -- Version date: update with EVERY new version (update notice in guild chat)
ns.MEDIA = "Interface\\AddOns\\VPSRaid\\Media\\"

local issecret = issecretvalue or function() return false end
function ns.safe(v)
    if v == nil then return nil end
    if issecret(v) then return nil end
    return v
end
-- defuse several return values at once
function ns.safeAll(...)
    local n = select("#", ...)
    local t = {}
    for i = 1, n do t[i] = ns.safe((select(i, ...))) end
    return unpack(t, 1, n)
end

------------------------------------------------------------------------
-- Area settings registry (0.6.694): each module registers the settings of its own area while loading,
-- Settings.lua reads them when a section is built. Defined here so the load order does not matter
-- (core files before Settings.lua, modules and add-ons at ADDON_LOADED). Off/missing module = nothing registered.
------------------------------------------------------------------------
do
    local R = { base = {}, app = {}, opts = {} }
    ns.PageSettingsRegistry = R
    -- build(frame, y) -> new y; a second call replaces the base build, appended builds stay
    function ns.AddPageSettings(key, build) R.base[key] = build end
    -- attach extra toggles to a section (e.g. Discord to "chat"), before or after its base build is registered
    function ns.AppendPageSettings(key, build)
        R.app[key] = R.app[key] or {}
        table.insert(R.app[key], build)
    end
    -- tiles shown at the top of a section: { { text, key, desc, onChange, defaultOn }, ... }
    function ns.AddPageOptions(key, opts) R.opts[key] = opts end
    function ns.HasPageSettings(key) return (R.base[key] or R.app[key] or R.opts[key]) and true or false end
    -- combined build (base + appended) or nil
    function ns.PageSettingsBuild(key)
        local base, app = R.base[key], R.app[key]
        if not app then return base end
        return function(det, y)
            local ny = y
            if base then ny = base(det, y) if type(ny) ~= "number" then ny = y end end
            for _, build in ipairs(app) do
                local ok, r = pcall(build, det, ny)
                if ok and type(r) == "number" then ny = r end
            end
            return ny
        end
    end
end

-- Output
------------------------------------------------------------------------
-- Color gradient over a short ASCII text (one color code per letter); from/to = { r, g, b } in 0..255
function ns.GradientText(text, from, to)
    local n, out = #text, {}
    for i = 1, n do
        local t = n > 1 and (i - 1) / (n - 1) or 0
        out[i] = ("|cff%02x%02x%02x%s"):format(
            math.floor(from[1] + (to[1] - from[1]) * t + 0.5), math.floor(from[2] + (to[2] - from[2]) * t + 0.5),
            math.floor(from[3] + (to[3] - from[3]) * t + 0.5), text:sub(i, i))
    end
    return table.concat(out) .. "|r"
end
-- Name in chat: Oasis red to warm orange, preceded by a thin bar instead of square brackets
ns.BRAND = ns.GradientText("VPS Raid", { 255, 40, 20 }, { 255, 170, 70 })
local PREFIX = "|cffff2814|||r " .. ns.BRAND   -- "||" = one visible bar, then |r (previously a bar was missing: chat showed "|r")
function ns.print(...)
    print(PREFIX, ...)
end
function ns.debug(...)
    if ns.db and ns.db.settings.debug then
        print(L["|cffff3fbf[VPS Raid-Debug]|r"], ...)
    end
end
local errSeen = {}
-- Record the error location (0.5.505): pcall loses the call stack, xpcall with this handler keeps it
-- -> error reports show the real code line instead of just "Core.lua (Timer)".
local function errTrace(e)
    ns.lastErrStack = debugstack and debugstack(2, 10, 0) or nil
    ns.lastErrAt = GetTime and GetTime() or 0
    return e
end
ns.errTrace = errTrace
function ns.err(where, msg)
    local key = tostring(where) .. tostring(msg)
    if errSeen[key] then return end
    errSeen[key] = true
    print(L["|cffff5060[VPS Raid error]|r "] .. tostring(where) .. ": " .. tostring(msg))
end

------------------------------------------------------------------------
-- Names
------------------------------------------------------------------------
-- While loading, WoW sometimes returns "Unbekannt"/"Unknown" instead of the real name -> never store it
local function validName(n)
    return type(n) == "string" and n ~= "" and n ~= UNKNOWNOBJECT and n ~= UNKNOWN and n ~= "Unknown" and n ~= "Unknown"
end
ns.validName = validName

local realmCache
local function myRealm()
    if realmCache then return realmCache end
    local r = ns.safe(GetNormalizedRealmName and GetNormalizedRealmName())
    if not r or r == "" then
        r = ns.safe(GetRealmName())
        r = r and r:gsub("[%s%-]", "") or nil
    end
    if r and r ~= "" then realmCache = r end
    return r or "Realm"
end
function ns.fullName(name)
    name = ns.safe(name)
    if type(name) ~= "string" or name == "" then return nil end
    if name:find("-", 1, true) then return name end
    return name .. "-" .. myRealm()
end
-- Forever: UnitName returns first name AND last name, not name and realm.
-- Addon's own adapter: do not replace Blizzard globals.
function ns.UnitName(unit)
    local name, second = UnitName(unit)
    name, second = ns.safe(name), ns.safe(second)
    if not name then return nil end
    local regional = RegionalUniqueNamesEnabled and ns.safe(RegionalUniqueNamesEnabled())
    if regional then
        local sep = Constants and Constants.CharacterNameSeparatorConsts
            and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
        if second and second ~= "" and not name:find(sep, 1, true) then name = name .. sep .. second end
        return name
    end
    return name, second
end
function ns.UnitFullName(unit)
    local name, realm = ns.UnitName(unit)
    if not name then return nil end
    return name, realm or myRealm()
end
-- Only for FontString:SetText: the client may display secret names directly.
function ns.UnitDisplayName(unit)
    if NameUtil and NameUtil.FormatUnitNameForDisplay then
        local ok, name = pcall(NameUtil.FormatUnitNameForDisplay, unit, true)
        if ok then return name end
    end
    local name = ns.UnitName(unit)
    if name then return name end
    return UnitName(unit)
end
-- Resolve old first-name keys only via unambiguously linked roster entries.
function ns.ResolveName(name, fromGuild)
    local full = ns.fullName(name)
    if not full then return nil end
    local R = ns.Radar
    local member = R and R.byName and R.byName[full]
    if not member and R and R.byNameLower then member = R.byNameLower[full:lower()] end
    -- Forever (regionally unique names): "First Last" is unique across the whole region, the realm suffix is not.
    -- Every client appends ITS realm to realmless names - the same character arrives as "...-ClassicBetaPvE" and
    -- "...-ClassicBetaPvE2" (group messages, profiles, senders). If the realm doesn't match, resolve by name alone
    -- - but only if exactly ONE guild member has that name.
    if not member and R and R.roster and RegionalUniqueNamesEnabled and ns.safe(RegionalUniqueNamesEnabled()) then
        local idx = ns._baseIdx
        if not idx or idx.src ~= R.roster or idx.n ~= #R.roster then
            idx = { src = R.roster, n = #R.roster, map = {}, first = {} }
            for _, m in ipairs(R.roster) do
                local base = type(m.name) == "string" and (m.name:match("^(.*)%-[^%-]+$") or m.name):lower()
                if base and base ~= "" then
                    if idx.map[base] == nil then idx.map[base] = m else idx.map[base] = false end   -- false = ambiguous
                    local first = base:match("^(%S+)%s")
                    if first then
                        if idx.first[first] == nil then idx.first[first] = m else idx.first[first] = false end
                    end
                end
            end
            ns._baseIdx = idx
        end
        local base = (full:match("^(.*)%-[^%-]+$") or full):lower()
        local hit = idx.map[base]
        -- Addon messages sometimes carry only the FIRST NAME ("Mira-ClassicBetaPvE2"). That is not regionally unique,
        -- so only for senders from the guild channel (definitely a guild member) and only with exactly one match.
        if not hit and fromGuild and not base:find("%s") then hit = idx.first[base] end
        if hit then member = hit end
    end
    return member and member.name or full
end
function ns.NameKey(name)
    return (ns.ResolveName(name) or ""):lower()
end
function ns.SameName(a, b)
    a, b = ns.safe(a), ns.safe(b)
    return type(a) == "string" and type(b) == "string" and a ~= "" and b ~= ""
        and ns.NameKey(a) == ns.NameKey(b)
end

-- 0.5.774: C_GuildInfo.GuildRoster() is protected in the Forever client ("Oasis has been blocked ... UNKNOWN()", trace: GuildRoster right before).
function ns.me()
    if not ns._me then
        local n = ns.UnitName("player")
        if validName(n) and myRealm() ~= "Realm" then ns._me = ns.fullName(n) end
    end
    return ns._me
end
function ns.short(name)
    name = ns.safe(name)
    if type(name) ~= "string" then return "?" end
    return (name:gsub("%-.*$", ""))
end
-- Full character name for whispering and inviting (realm only internally).
function ns.ChatName(name)
    if not name then return "?" end
    return ns.short(ns.ResolveName(name))
end
-- Whispering: WoW does not understand "/w First Last" (takes only the first word) ->
-- WoW's own function sets the full name as target
function ns.Whisper(name, text)
    if not name then return end
    if ns.inCombat() then ns.print(L["Not possible in combat - try again shortly."]) return end
    local n = ns.ChatName(name)
    if ChatFrame_SendTell then
        ns.Trace("ChatFrame_SendTell")
        ChatFrame_SendTell(n)
        if text and text ~= "" then
            local eb = (ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow())
            if eb then eb:Insert(text) end
        end
    else
        ns.OpenChat("/w " .. n .. " " .. (text or ""))
    end
end
-- ns._meRoster: own name as the guild list has it (Forever: "First Last-Realm")
function ns.isMe(name)
    return ns.SameName(name, ns.me()) or ns.SameName(name, ns._meRoster)
end

------------------------------------------------------------------------
-- Time
------------------------------------------------------------------------
function ns.now()
    return GetServerTime and GetServerTime() or time()
end
function ns.ago(ts)
    if not ts then return "-" end
    local d = ns.now() - ts
    if d < 0 then d = 0 end
    if d < 60 then return L["just now"] end
    if d < 3600 then return (L["%d min ago"]):format(d / 60) end
    if d < 86400 then return (L["%dh ago"]):format(d / 3600) end
    if d < 86400 * 14 then return (L["%d d ago"]):format(d / 86400) end
    return date(ns.L["%m/%d/%y"], ts)
end
function ns.fmtDate(ts) return ts and date(ns.L["%m/%d %H:%M"], ts) or "-" end
-- date() always returns weekdays in English -> translate ourselves
local WEEKDAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
function ns.weekday(ts, short)
    local w = ns.L[WEEKDAYS[tonumber(date("%w", ts)) + 1]]
    if not short then return w end
    -- short: the first 2 characters (UTF-8 safe); Chinese "星期二" -> "周二", Korean "화요일" -> "화"
    local chars = {}
    for ch in w:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
    if chars[1] and #chars[1] >= 3 then
        if chars[1] == "星" and #chars >= 3 then return "周" .. chars[#chars] end
        return chars[1]
    end
    return table.concat(chars, "", 1, math.min(2, #chars))
end
function ns.fmtWhen(ts) return ns.weekday(ts) .. ", " .. date(ns.L["%m/%d at %H:%M"], ts) end
-- Zone name in the own language (from the map ID), otherwise the stored text
function ns.zoneName(mapID, fallback)
    if mapID and mapID ~= 0 and C_Map and C_Map.GetMapInfo then
        local info = C_Map.GetMapInfo(mapID)
        if info and info.name then return info.name end
    end
    return fallback or ""
end
function ns.newId(tag)
    return (tag or "x") .. "-" .. ns.short(ns.me() or "?") .. "-" .. ns.now() .. "-" .. math.random(1000, 9999)
end

------------------------------------------------------------------------
-- Class colors
------------------------------------------------------------------------
function ns.classColor(classFile)
    if classFile and C_ClassColor and C_ClassColor.GetClassColor then
        local c = C_ClassColor.GetClassColor(classFile)
        if c then return c.r, c.g, c.b end
    end
    if classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile] then
        local c = RAID_CLASS_COLORS[classFile]
        return c.r, c.g, c.b
    end
    return 0.85, 0.82, 0.95
end
function ns.classHex(classFile)
    local r, g, b = ns.classColor(classFile)
    return ("ff%02x%02x%02x"):format(r * 255, g * 255, b * 255)
end
-- Display name: WoW Forever uses double names ("Mira Stern"). Always use this for DISPLAY,
-- for comparisons/keys/whispering/inviting keep using ns.short or ns.isMe/Radar.byName.
function ns.displayName(name)
    if not name or name == "" then return name or "?" end
    local full = ns.ResolveName(name)
    return ns.short(full)
end
------------------------------------------------------------------------
-- Guild options: settings the guild leadership sets for the whole guild.
-- Modules register them (when the file loads), the guild leadership shows them in the module's gear menu.
-- def = { page = "chat", key = "chPin", default = true, kind = "bool"|"num"|"choice", label = "Text", desc = "Text",
--         min =, max =, step =, fmt = function(v) end, choices = { { key = ..., text = "..." }, ... }, lead = true (guild master only) }
-- Read: ns.GuildOpt("chPin") -> stored guild value or default (= previous behavior)
------------------------------------------------------------------------
ns.GuildOpts, ns.GuildOptsByKey = {}, {}
function ns.GuildOption(def)
    if not def or not def.key or ns.GuildOptsByKey[def.key] then return end
    def.kind = def.kind or (type(def.default) == "boolean" and "bool") or (type(def.default) == "number" and "num") or "choice"
    ns.GuildOpts[#ns.GuildOpts + 1] = def
    ns.GuildOptsByKey[def.key] = def
    if ns.Admin and ns.Admin.RegisterOptionDefault then ns.Admin.RegisterOptionDefault(def) end
end
function ns.GuildOpt(key)
    local def = ns.GuildOptsByKey[key]
    local v
    if ns.Admin and ns.Admin.Cfg then
        local ok, cfg = pcall(ns.Admin.Cfg)
        if ok and cfg then v = cfg[key] end
    end
    if v == nil and def then v = def.default end
    return v
end
function ns.colorName(name, classFile)
    -- WoW Forever: always show the full name ("Mira Stern" instead of "Mira")
    local full = ns.ResolveName(name)
    return L["|c"] .. ns.classHex(classFile) .. ns.short(full) .. "|r"
end

------------------------------------------------------------------------
-- Combat / instance
------------------------------------------------------------------------
function ns.inCombat()
    return (InCombatLockdown and InCombatLockdown()) or (ns.safe(UnitAffectingCombat("player")) == true)
end
function ns.inInstance()
    local inInst = IsInInstance()
    return inInst and true or false
end
function ns.isOfficer()
    if ns.db and ns.db.settings.adminTest ~= false and ns.IsDev() then return true end   -- Guild leadership test mode (developers only)
    return C_GuildInfo and C_GuildInfo.IsGuildOfficer and C_GuildInfo.IsGuildOfficer() or false
end
function ns.groupChannel()
    if IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
    if IsInRaid() then return "RAID" end
    if IsInGroup() then return "PARTY" end
    return nil
end
function ns.isGroupLead()
    if not IsInGroup() then return true end
    return UnitIsGroupLeader("player") or (IsInRaid() and UnitIsGroupAssistant and UnitIsGroupAssistant("player"))
end

------------------------------------------------------------------------
-- Trace: the last Oasis actions (for the error recorder "blocked from an action")
------------------------------------------------------------------------
ns.trail = {}
function ns.Trace(what)
    local t = ns.trail
    t[#t + 1] = { t = GetTime(), w = tostring(what), c = ns.inCombat() }
    if #t > 25 then table.remove(t, 1) end
end

------------------------------------------------------------------------
-- Using chat safely
-- SendChatMessage is protected during chat lockdowns (boss, Mythic+, PvP, "secret" combat phases):
-- a call then triggers "Oasis has been blocked" - pcall doesn't help. So check beforehand.
------------------------------------------------------------------------
function ns.ChatLocked()
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
        local ok, r = pcall(C_ChatInfo.InChatMessagingLockdown)
        -- Beta sometimes reports this permanently -> only take it seriously when we really are in an instance + combat
        if ok and r == true and ns.inInstance() and ns.inCombat() then return true end
    end
    return false
end
function ns.SendChat(msg, channel, target)
    if type(msg) ~= "string" or msg == "" then return false end
    channel = channel or "GUILD"
    if ns.ChatLocked() then
        ns.debug("Chat gesperrt, nicht gesendet:", channel)
        return false
    end
    ns.Trace("SendChatMessage " .. channel)
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    return pcall(send, msg, channel, nil, target)
end
-- Open chat input ("/w Name ") - not in combat: that touches the Blizzard edit box
function ns.OpenChat(text)
    if ns.inCombat() then
        ns.print(L["Not possible in combat - try again shortly."])
        return
    end
    ns.Trace("ChatFrame_OpenChat")
    ChatFrame_OpenChat(text)
end

------------------------------------------------------------------------
-- Items
------------------------------------------------------------------------
local QHEX = { [0] = "ff9d9d9d", [1] = "ffffffff", [2] = "ff1eff00", [3] = "ff0070dd", [4] = "ffa335ee", [5] = "ffff8000", [6] = "ffe6cc80", [7] = "ff00ccff" }
function ns.fixColors(s)
    if type(s) ~= "string" or not s:find("|cn", 1, true) then return s end
    s = s:gsub("|cnIQ(%d):", function(q) return "|c" .. (QHEX[tonumber(q)] or "ffffffff") end)
    return (s:gsub("|cn[%w_]+:", "|cffffffff"))
end
function ns.itemID(link)
    if type(link) == "number" then return link end
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end
-- calls cb(link, name, quality, icon, ilvl, equipLoc) once the item is in the cache
function ns.withItem(idOrLink, cb)
    local id = ns.itemID(idOrLink)
    if not id then return end
    local function done()
        local name, link, quality, ilvl, _, _, _, _, equipLoc, icon = C_Item.GetItemInfo(idOrLink)
        if name then cb(link, name, quality, icon, ilvl, equipLoc) return true end
    end
    if done() then return end
    if Item and Item.CreateFromItemID then
        local item = Item:CreateFromItemID(id)
        item:ContinueOnItemLoad(function() done() end)
    else
        C_Timer.After(1, done)
    end
end

------------------------------------------------------------------------
-- Simple hash (for "did something change?")
------------------------------------------------------------------------
function ns.hash(str)
    -- 2026-12-02: three djb2 steps; intermediate integer stays below 2^47.
    local h = 5381
    local stop=#str-#str%3
    for i=1,stop,3 do
        local a,b,c=str:byte(i,i+2)
        h=(h*35937+a*1089+b*33+c)%2147483647
    end
    for i = stop+1, #str do
        -- stay below 2^31 so %x formats safely even with 32-bit long
        h = (h * 33 + str:byte(i)) % 2147483647
    end
    return ("%08x"):format(h)
end

------------------------------------------------------------------------
-- Sanitize foreign texts (addon messages from other players):
--  * allowed: colors |cAARRGGBB ... |r, links to items/spells/quests/achievements/players (well-formed),
--    icons |T...|t only up to 64 pixels (huge textures covering the screen are shrunk)
--  * everything else (|K, |A, |n, other |H kinds, broken sequences) becomes "||" = visible "|", without effect
--  * length limited (cut UTF-8 safely). Idempotent: sanitizing twice = sanitizing once.
------------------------------------------------------------------------
function ns.Utf8Cut(s, maxLen)
    if type(s) ~= "string" or not maxLen or #s <= maxLen then return s end
    local cut = maxLen
    -- don't cut in the middle of a multibyte character
    while cut > 0 do
        local b = s:byte(cut + 1)
        if not b or b < 128 or b >= 192 then break end
        cut = cut - 1
    end
    return s:sub(1, cut)
end
local LINK_OK = { item = true, spell = true, enchant = true, quest = true, achievement = true, currency = true,
    talent = true, player = true, addon = true }
local function texOk(rest)
    if rest == "" then return true end
    if not rest:match("^[%d:%-%.]*$") then return false end
    local n = 0
    for v in rest:gmatch("[^:]+") do
        n = n + 1
        local x = tonumber(v)
        if not x or (n <= 4 and (x > 64 or x < -64)) then return false end
    end
    return true
end
-- Item links: take the displayed name and color from the real item
-- (otherwise a manipulated client could write "[Thunderfury]" on a gray item)
local itemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
function ns.FixItemLinks(t)
    if type(t) ~= "string" or not t:find("|Hitem:", 1, true) then return t end
    return (t:gsub("|c([^|]-)|Hitem:(%d+)([^|]*)|h%[([^|%]]*)%]|h|r", function(col, id, rest, text)
        local name, link = itemInfo(tonumber(id))
        if name and link then
            local realCol = link:match("^|c([^|]-)|H")
            return "|c" .. (realCol or col) .. "|Hitem:" .. id .. rest .. "|h[" .. name .. "]|h|r"
        end
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, tonumber(id)) end
        -- not in the cache yet: neutral gray with number instead of an unverified name
        return "|cff9d9d9d|Hitem:" .. id .. rest .. "|h[#" .. id .. "]|h|r"
    end))
end
function ns.CleanText(s, maxLen)
    if type(s) ~= "string" then return s end
    if maxLen then s = ns.Utf8Cut(s, maxLen) end
    if not s:find("|", 1, true) then return s end
    local out, i, n = {}, 1, #s
    while i <= n do
        local p = s:find("|", i, true)
        if not p then out[#out + 1] = s:sub(i) break end
        if p > i then out[#out + 1] = s:sub(i, p - 1) end
        local c = s:sub(p + 1, p + 1)
        if c == "|" then
            out[#out + 1] = "||"
            i = p + 2
        elseif c == "c" and s:find("^%x%x%x%x%x%x%x%x", p + 2) then
            out[#out + 1] = s:sub(p, p + 9)
            i = p + 10
        elseif c == "r" then
            out[#out + 1] = "|r"
            i = p + 2
        elseif c == "H" then
            local data, text, e = s:match("^|H([^|]*)|h(%[[^|%]]*%])|h()", p)
            local typ = data and data:match("^(%a+):")
            if data and LINK_OK[typ] and #data <= 200 and not data:find("[^%w:%-%._]")
                and (typ ~= "addon" or data:find("^addon:VPSRaid:")) then
                out[#out + 1] = "|H" .. data .. "|h" .. text .. "|h"
                i = e
            else
                out[#out + 1] = "||"
                i = p + 1
            end
        elseif c == "T" then
            local path, rest, e = s:match("^|T([^:|]+)([^|]*)|t()", p)
            if path and #path <= 200 then
                if not texOk(rest) then rest = ":0" end
                out[#out + 1] = "|T" .. path .. rest .. "|t"
                i = e
            else
                out[#out + 1] = "||"
                i = p + 1
            end
        else
            out[#out + 1] = "||"
            i = p + 1
        end
    end
    -- close open color codes (otherwise a text colors the following display too)
    local open = 0
    for _, part in ipairs(out) do
        if part:sub(1, 2) == "|c" then open = open + 1 elseif part == "|r" and open > 0 then open = open - 1 end
    end
    if open > 0 then out[#out + 1] = string.rep("|r", open) end
    return table.concat(out)
end

------------------------------------------------------------------------
-- Events (WoW) and internal messages
------------------------------------------------------------------------
local evFrame = CreateFrame("Frame")
local evHandlers = {}
-- Register unit events only for the units Oasis really needs (otherwise hundreds per second in a raid)
local PLAYER_UNIT_EVENTS = { UNIT_SPELLCAST_SENT = "player", UNIT_SPELLCAST_SUCCEEDED = "player", UNIT_HEALTH = "target" }
function ns.On(event, fn)
    local list = evHandlers[event]
    if not list then
        list = {}
        evHandlers[event] = list
        -- unknown events throw errors in the beta -> catch them
        -- Register spell events only for the own character (all Oasis handlers check unit == "player" anyway;
-- otherwise they fire in a raid for every unit, hundreds of times per second) - performance 0.5.482
        local ok
        if PLAYER_UNIT_EVENTS[event] and evFrame.RegisterUnitEvent then ok = pcall(evFrame.RegisterUnitEvent, evFrame, event, PLAYER_UNIT_EVENTS[event])
        else ok = pcall(evFrame.RegisterEvent, evFrame, event) end
        if not ok then ns.debug(L["Event not available: "] .. event) end
    end
    list[#list + 1] = fn
    if not ns.handlerSrc then ns.handlerSrc = setmetatable({}, { __mode = "k" }) end
    ns.handlerSrc[fn] = ns.Caller and ns.Caller() or nil
end
-- Error diagnosis (0.5.504): the last events Oasis processed (ring buffer, almost free).
-- If WoW blocks Oasis, the error report automatically shows which event ran just before.
local EV_N, evRingE, evRingT, evRingI = 24, {}, {}, 0
function ns.LastEvents(maxAge)
    local now, out, seen = GetTime(), {}, {}
    for k = 0, EV_N - 1 do
        local i = (evRingI - k - 1) % EV_N + 1
        local e, t = evRingE[i], evRingT[i]
        if not e or now - t > (maxAge or 3) then break end
        if not seen[e] and not e:find("^ADDON_ACTION") then
            seen[e] = true
            out[#out + 1] = ("%s (vor %.1fs)"):format(e, now - t)
            if #out >= 8 then break end
        end
    end
    return table.concat(out, ", ")
end
evFrame:SetScript("OnEvent", function(_, event, ...)
    -- before startup (player name still unknown) only process loading/login
    if not ns.loggedIn and event ~= "ADDON_LOADED" and event ~= "PLAYER_LOGIN" then return end
    local list = evHandlers[event]
    if not list then return end
    evRingI = evRingI % EV_N + 1
    evRingE[evRingI], evRingT[evRingI] = event, GetTime()
    if ns.prof then
        for i = 1, #list do
            local t0 = debugprofilestop()
            local ok, e = xpcall(list[i], errTrace, ...)
            if ns.prof then ns.prof.add(list[i], event, debugprofilestop() - t0) end
            if not ok then ns.err(event, e) end
        end
        return
    end
    for i = 1, #list do
        local ok, e = xpcall(list[i], errTrace, ...)
        if not ok then ns.err(event, e) end
    end
end)

local listeners = {}
local listenerLabels = setmetatable({}, { __mode = "k" })
function ns.Listen(msg, fn, label)
    listeners[msg] = listeners[msg] or {}
    table.insert(listeners[msg], fn)
    if label then listenerLabels[fn] = label end
end
function ns.Fire(msg, ...)
    local list = listeners[msg]
    if not list then return end
    for i = 1, #list do
        local start = ns.prof and (msg == "ROSTER" or msg == "ROSTER_SAMPLE" or msg == "STORE" or msg == "PROFILE") and debugprofilestop()
        local ok, e = xpcall(list[i], errTrace, ...)
        if start and ns.prof and ns.prof.detail then
            ns.prof.detail(msg .. " " .. (listenerLabels[list[i]] or ("subscriber " .. i)), debugprofilestop()-start)
        end
        if not ok then ns.err(msg, e) end
    end
end

-- Timer with error protection
-- Caller line for performance measurement (WoW doesn't give addons the source line of a function)
local function caller()
    local st = debugstack and debugstack(3, 1, 0) or ""
    local f, l = st:match("([%w_]+[/\\][%w_]+%.lua)[\"%]]*:(%d+)")
    if not f then f, l = st:match("([%w_]+%.lua)[\"%]]*:(%d+)") end
    return f and (f:gsub("\\", "/") .. ":" .. l) or nil
end
ns.Caller = caller
local function timed(fn, what)
    if not ns.prof then return xpcall(fn, errTrace) end
    local t0 = debugprofilestop()
    local ok, e = xpcall(fn, errTrace)
    if ns.prof then ns.prof.add(fn, what, debugprofilestop() - t0) end
    return ok, e
end
function ns.After(sec, fn, label, ownProfile)
    local lbl = label or ((ns.prof or (type(sec) == "number" and sec > 0)) and caller() or nil)
    sec = tonumber(sec) or 0
    if sec ~= sec or sec < 0 then sec = 0 end   -- 0.5.660: C_Timer.After lehnt negative Zeiten ab (Fehlerbericht Comm GCREQ)
    C_Timer.After(sec, function()
        local ok, e
        if ownProfile then
            ok, e = xpcall(fn, errTrace)
        else
            ok, e = timed(fn, lbl and ("Timer " .. lbl) or "Timer (callback)")
        end
        if not ok then ns.err("Timer", e) end
    end)
end
function ns.Every(sec, fn)
    local lbl = "Ticker " .. (caller() or "?")
    return C_Timer.NewTicker(sec, function()
        local ok, e = timed(fn, lbl)
        if not ok then ns.err("Ticker", e) end
    end)
end
-- Cadences cover periodic background reads only. Direct actions and protocol repair bypass them.
function ns.BackgroundMinutes(key)
    local settings = ns.db.settings
    local mode = settings.syncCadence
    if mode == "frequent" then return 5 end
    if mode == "low" then return 30 end
    if mode == "custom" then
        local minutes = tonumber(settings[key]) or 15
        if minutes == minutes then return math.max(5, math.min(30, math.floor(minutes))) end
    end
    return 15
end

function ns.PeriodicGuildQuery(key, query, initialDelay)
    local last
    local function run()
        if IsInGuild() and query and pcall(query) then last = GetTime() end
    end
    ns.After(initialDelay, run)
    ns.After(math.random(1, 15), function()
        ns.Every(60, function()
            if not last or GetTime() - last >= ns.BackgroundMinutes(key) * 60 - 1 then run() end
        end)
    end)
    return run
end

-- Performance measurement (0.5.528): /vpsraid leistung -> 60 s of CPU time per Oasis function (events, timers)
do
    local src = setmetatable({}, { __mode = "k" })
    local function where(fn)
        if not fn then return "?" end
        local w = src[fn]
        if w then return w end
        local info = debug and debug.getinfo and debug.getinfo(fn, "S")
        w = info and ((info.short_src or "?"):gsub("^.-AddOns[/\\]VPSRaid[/\\]", ""):gsub("^%[string \"", ""):gsub("\"%]$", "") .. ":" .. (info.linedefined or 0)) or "?"
        src[fn] = w
        return w
    end
    function ns.PerfStart(sec)
        sec = sec or 60
        local P = { t0 = debugprofilestop(), rows = {} }
        P.counters, P.details, P.frameWork, P.framePeak = {}, {}, 0, 0
        P.slowFrames, P.activeCallbacks = {}, {}
        P.lowPerformance = ns.db and ns.db.settings and ns.db.settings.lowPerformance == true
        P.frameBins = {}
        local previousSlow
        local function clientState()
            local pieces = {}
            local get = (C_CVar and C_CVar.GetCVar) or GetCVar
            for _, key in ipairs({"maxFPS","maxFPSBk","useMaxFPS","useMaxFPSBk"}) do
                local ok, value
                if get then ok, value = pcall(get, key) end
                pieces[#pieces+1] = key .. "=" .. ((ok and ns.safe(value)) or "?")
            end
            local focused = "?"
            if type(IsWindowFocused) == "function" then
                local ok, value = pcall(IsWindowFocused)
                if ok and ns.safe(value) ~= nil then focused = tostring(value) end
            end
            return table.concat(pieces, " ") .. " focus=" .. focused
        end
        P.clientState = clientState
        P.startClientState = clientState()
        P.memory = {}
        P.traceCounts = {}
        local memoryRead
        if type(collectgarbage) == "function" then
            local ok, kb = pcall(collectgarbage, "count")
            if ok and type(kb) == "number" then memoryRead = function() return collectgarbage("count") end end
        end
        local previousBoundary = P.t0
        local sampleAt = P.t0
        function P.activity(key, n)
            P.traceCounts[key] = (P.traceCounts[key] or 0) + (n or 1)
        end
        function P.count(key, n)
            P.counters[key] = (P.counters[key] or 0) + (n or 1)
        end
        function P.detail(key, ms)
            local row = P.details[key] or { n = 0, ms = 0, max = 0 }
            P.details[key] = row
            row.n, row.ms, row.max = row.n + 1, row.ms + ms, math.max(row.max, ms)
        end
        function P.add(fn, what, ms)
            P.frameWork = P.frameWork + ms
            local w = where(fn)
            if w == "?" and ns.handlerSrc and ns.handlerSrc[fn] then w = ns.handlerSrc[fn] end
            if w == "?" and what == "Timer (callback)" then w = tostring(fn) end
            local k = (w ~= "?" and (w .. "  ") or "") .. tostring(what)
            if not P.rows[k] then P.keys=(P.keys or 0)+1 if P.keys>512 then k="..." end end
            local r = P.rows[k]
            if not r then r = { k = k, ms = 0, n = 0, max = 0, frameMS = 0, frameN = 0 } P.rows[k] = r end
            if r.frameN == 0 then P.activeCallbacks[#P.activeCallbacks+1] = r end
            r.frameMS, r.frameN = r.frameMS + ms, r.frameN + 1
            r.ms, r.n = r.ms + ms, r.n + 1
            if ms > r.max then r.max = ms end
        end
        ns.prof = P
        -- 0.5.625: count frame times (stutter = frame takes longer than 33 or 50 ms)
        P.frames, P.h33, P.h50, P.maxEl, P.sumEl = 0, 0, 0, 0, 0
        ns.perfFrame = ns.perfFrame or CreateFrame("Frame")
        P.fr=ns.perfFrame
        P.fr:Show()
        P.fr:SetScript("OnUpdate", function(_, el)
            if ns.prof ~= P then return end
            local boundary = debugprofilestop()
            local interval = boundary - previousBoundary
            if memoryRead and boundary - sampleAt >= 500 then
                local ok, kb = pcall(memoryRead)
                if ok and type(kb) == "number" then
                    local last = P.memory[#P.memory]
                    local entry = { time = boundary - P.t0, kb = kb, delta = last and (kb - last.kb) or 0,
                        activities = P.traceCounts }
                    if #P.memory >= 120 then table.remove(P.memory,1) end
                    P.memory[#P.memory+1] = entry
                    P.traceCounts = {}
                    sampleAt = boundary
                else memoryRead = nil end
            end
            if el > 0.033 then
                local duration = el * 1000
                local bin = math.min(101, math.floor(duration + 0.5))
                local hist = P.frameBins[bin]
                if not hist then hist = { n = 0, gaps = 0, gapSum = 0 } P.frameBins[bin] = hist end
                hist.n = hist.n + 1
                if previousSlow and previousSlow.bin == bin then
                    hist.gaps = hist.gaps + 1
                    hist.gapSum = hist.gapSum + boundary - previousSlow.at
                end
                P.lastSlow = P.lastSlow or {}
                P.lastSlow.bin, P.lastSlow.at = bin, boundary
                previousSlow = P.lastSlow
                local frames = P.slowFrames
                local slot = #frames + 1
                if #frames >= 12 then
                    slot = 1
                    for i=2,#frames do if frames[i].ms < frames[slot].ms then slot = i end end
                    if duration <= frames[slot].ms then slot = nil end
                end
                if slot then
                    local top = {}
                    for _, r in ipairs(P.activeCallbacks) do
                        local pos = #top + 1
                        while pos > 1 and top[pos-1].ms < r.frameMS do pos = pos - 1 end
                        if pos <= 4 then
                            table.insert(top, pos, { name = r.k, ms = r.frameMS, n = r.frameN })
                            top[5] = nil
                        end
                    end
                    frames[slot] = { ms = duration, work = P.frameWork, callbacks = top,
                        at = boundary - P.t0, interval = interval, mem = P.memory[#P.memory],
                        rx = P.traceCounts.rxBytes or 0, items = P.traceCounts.itemRequests or 0,
                        refreshes = P.traceCounts.pageRefreshes or 0 }
                end
            end
            previousBoundary = boundary
            for i = #P.activeCallbacks, 1, -1 do
                local r = P.activeCallbacks[i]
                r.frameMS, r.frameN = 0, 0
                P.activeCallbacks[i] = nil
            end
            P.boundaryOverhead = math.max(P.boundaryOverhead or 0, debugprofilestop() - boundary)
            P.framePeak = math.max(P.framePeak, P.frameWork)
            P.frameWork = 0
            P.frames, P.sumEl = P.frames + 1, P.sumEl + el
            if el > 0.033 then P.h33 = P.h33 + 1 end
            if el > 0.05 then P.h50 = P.h50 + 1 end
            if el > P.maxEl then P.maxEl = el end
        end)
        local m0
        if C_AddOnProfiler and C_AddOnProfiler.GetAddOnMetric and Enum and Enum.AddOnProfilerMetric then
            pcall(function() m0 = C_AddOnProfiler.GetAddOnMetric(ADDON, Enum.AddOnProfilerMetric.SessionAverageTime) end)
        end
        ns.print((tostring(ns.lang):lower():match("^en") and "Measuring for %d seconds. Keep playing." or "Midiendo durante %d segundos. Sigue jugando."):format(sec))
        C_Timer.After(sec, function() if ns.prof==P then ns.PerfStop(m0) end end)
    end
    function ns.PerfStop()
        local P = ns.prof
        if not P then return end
        ns.prof = nil
        local dur = (debugprofilestop() - P.t0) / 1000
        local list, total = {}, 0
        for _, r in pairs(P.rows) do list[#list + 1] = r total = total + r.ms end
        table.sort(list, function(a, b) return a.ms > b.ms end)
        local out = { (tostring(ns.lang):lower():match("^en") and "VPS Raid %.0f s, events and timers %.1f ms (%.2f ms/s)" or "VPS Raid %.0f s, eventos y temporizadores %.1f ms (%.2f ms/s)"):format(dur, total, total / math.max(1, dur)) }
        if P.fr then P.fr:SetScript("OnUpdate", nil) end
        if (P.frames or 0) > 0 then
            out[#out + 1] = (tostring(ns.lang):lower():match("^en") and "Mean %.0f FPS, %d frames >33 ms, %d >50 ms, max %.0f ms" or "Media %.0f FPS, %d fotogramas >33 ms, %d >50 ms, máximo %.0f ms"):format(
                P.frames / math.max(0.001, P.sumEl), P.h33, P.h50, P.maxEl * 1000)
        end
        if C_AddOnProfiler and C_AddOnProfiler.GetAddOnMetric and Enum and Enum.AddOnProfilerMetric then
            local M = Enum.AddOnProfilerMetric
            local function m(k) local ok, v = pcall(C_AddOnProfiler.GetAddOnMetric, ADDON, M[k]) return ok and v or nil end
            local ra, pk = m("RecentAverageTime"), m("PeakTime")
            if ra or pk then out[#out + 1] = (tostring(ns.lang):lower():match("^en") and "Blizzard recent %.3f ms/frame, API peak %.1f ms" or "Blizzard reciente %.3f ms/fotograma, pico API %.1f ms"):format(ra or 0, pk or 0) end
        end
        for i = 1, math.min(15, #list) do
            local r = list[i]
            out[#out + 1] = ("%2d. %6.1f ms  %5dx  max %5.1f  %s"):format(i, r.ms, r.n, r.max, r.k)
        end
        pcall(function()
            local api=C_AddOns or {}
            local update=api.UpdateAddOnMemoryUsage or UpdateAddOnMemoryUsage
            local get=api.GetAddOnMemoryUsage or GetAddOnMemoryUsage
            if update and get then update() out[#out+1]=("VPS Raid %.0f KiB"):format(get(ADDON)) end
        end)
        out[#out+1] = ("Roster API: count=%s row=%s lastOnline=%s modernRequest=%s legacyRequest=%s"):format(
            type(GetNumGuildMembers), type(GetGuildRosterInfo), type(GetGuildRosterLastOnline),
            type(C_GuildInfo and C_GuildInfo.GuildRoster), type(GuildRoster))
        out[#out+1] = ("VPS Raid profile frame bucket max %.2f ms (nested callbacks may overlap)"):format(math.max(P.framePeak, P.frameWork))
        local keys = {}
        for key in pairs(P.counters) do keys[#keys+1]=key end
        table.sort(keys)
        for _, key in ipairs(keys) do out[#out+1] = key .. " " .. P.counters[key] end
        for key, row in pairs(P.details) do
            out[#out+1] = ("%s %.2f ms / %d max %.2f"):format(key,row.ms,row.n,row.max)
        end
        out[#out+1] = ("Capture mode %s | profiler marker max %.2f ms"):format(
            P.lowPerformance and "low" or "normal", P.boundaryOverhead or 0)
        out[#out+1] = "Client start " .. P.startClientState
        out[#out+1] = "Client end " .. P.clientState()
        for ms=33,101 do
            local bin = P.frameBins[ms]
            if bin then out[#out+1] = ("Slow elapsed rounded bin %s ms: %d samples, consecutive mean spacing %.1f ms"):format(
                ms == 101 and "101+" or ms, bin.n, bin.gaps > 0 and bin.gapSum / bin.gaps or 0) end
        end
        table.sort(P.slowFrames, function(a,b) return a.at < b.at end)
        for _, frame in ipairs(P.slowFrames) do
            out[#out+1] = ("Slow frame +%.0f ms, elapsed %.3f ms, marker interval %.3f ms, work %.2f ms, last heap sample +%.0f ms, traffic %d B, item %d, refresh %d"):format(
                frame.at, frame.ms, frame.interval, frame.work, frame.mem and frame.mem.time or -1,
                frame.rx, frame.items, frame.refreshes)
            for _, r in ipairs(frame.callbacks) do out[#out+1] = ("  %.2f ms / %d %s"):format(r.ms,r.n,r.name) end
        end
        if P.queuePeak then out[#out+1] = ("Shared work peak pending after dispatch %d"):format(P.queuePeak) end
        for _, reading in ipairs(P.memory) do
            local a = reading.activities
            out[#out+1] = ("Lua heap +%.0f ms %.0f KiB delta %+.1f KiB | received %d B, item requests %d, page refreshes %d"):format(
                reading.time, reading.kb, reading.delta, a.rxBytes or 0, a.itemRequests or 0, a.pageRefreshes or 0)
        end
        if ns.Comm and ns.Comm.SyncReport then ns.Comm.SyncReport(out, P) end
        ns.db.perfReport = { ts = ns.now(), v = ns.version, lines = out }
        for i = 1, math.min(8, #out) do ns.print(out[i]) end
        if ns.Bugs and ns.Bugs.ShowCopy then pcall(ns.Bugs.ShowCopy, table.concat(out, "\n")) end
    end
end
-- Bundle repeated calls: fn runs once, "sec" after the first call (performance 0.5.482:
-- during login sync hundreds of records arrive, counters/pages were previously recalculated for each)
local debounced = {}
function ns.Debounce(key, sec, fn)
    if debounced[key] then return end
    -- 0.5.876: catch negative/invalid times. Otherwise C_Timer.After throws an error - and because the flag
    -- was already set, this bundle never ran again until the next /reload.
    sec = tonumber(sec) or 0
    if sec ~= sec or sec < 0 then sec = 0 end
    debounced[key] = true
    C_Timer.After(sec, function()
        debounced[key] = nil
        local ok, e = timed(fn, "Buendel " .. tostring(key))
        if not ok then ns.err(key, e) end
    end)
end

------------------------------------------------------------------------
-- Invite player to the group (with feedback; full group -> raid)
function ns.InviteName(name)
    if not name then return false end
    local n = ns.ChatName(name)
    if GetNumGroupMembers and GetNumGroupMembers() >= 5 and not IsInRaid() and C_PartyInfo and C_PartyInfo.ConvertToRaid then
        pcall(C_PartyInfo.ConvertToRaid)
    end
    local ok
    if C_PartyInfo and C_PartyInfo.InviteUnit then ok = pcall(C_PartyInfo.InviteUnit, n) end
    if not ok and InviteUnit then ok = pcall(InviteUnit, n) end
    if not ok and n ~= ns.short(name) and C_PartyInfo and C_PartyInfo.InviteUnit then ok = pcall(C_PartyInfo.InviteUnit, ns.short(name)) end
    ns.print(ok and (L["Invite sent to %s."]):format(ns.short(name)) or (L["Inviting %s failed."]):format(ns.short(name)))
    return ok
end
