-- Modified by Messihas and Momon for VPS Raid on 2026-11-30; see CHANGES.md. Upstream: OASIS 0.6.715.
local _, hub = ...
hub.ModuleLoader.RegisterBundledFile("VPSRaid_GroupsRaids", function(...)
-- Modified for VPS Raid, an independent fork of OASIS 0.6.715 (2026-11-30).
-- Oasis: points for fair loot distribution (EPGP principle, no bidding)
--  Effort   = points for attending (on time, per boss, until the end, bench)
--  Loot     = points for received items (main spec full, offspec a quarter, transmog free)
--  Priority = effort / (loot + base value). Highest priority on "Need" gets the item.
--  Each week x % decays (default 10) so newcomers can catch up.
-- Officers may award points (rank configurable). Each booking is its own record,
-- all clients compute the state themselves -> nothing gets lost, everything is traceable.
local ADDON, ns = ...
ns.ModuleFile("VPSRaid_RaidTools", function()   -- Module Raid tools (can be disabled, see ModuleLoader.lua)
local L = ns.L
local K, C, Store = ns.K, ns.K.C, ns.Store

local Points = {}
ns.Points = Points

local function scope()
    local t=ns.Teams and ns.Teams.Selected()
    return t and t.id or ""
end
local function cfgId() local id=scope() return id=="" and "points-cfg" or "points-cfg-"..id end
local function sessionStore()
    ns.db.meta.epgpRaids=ns.db.meta.epgpRaids or {}
    return ns.db.meta.epgpRaids
end

local DEFAULTS = {
    onTime = 10, boss = 10, finish = 10, bench = 1, base = 100,
    epic = 100, rare = 40, uncommon = 10, weapon = 1.5, offspec = 0.25, decay = 10, rank = 1,
}

function Points.Cfg()
    local c = Store.Get("points", cfgId()) or Store.Get("points", "demo-points-cfg")
    local out = {}
    for k, v in pairs(DEFAULTS) do out[k] = (c and tonumber(c[k])) or v end
    return out
end
function Points.SetCfg(changes)
    local c = Store.Get("points", cfgId()) or {}
    local r = { id = cfgId(), team=scope(), kind = "cfg" }
    for k in pairs(DEFAULTS) do r[k] = c[k] end
    for k, v in pairs(changes) do r[k] = v end
    Store.Put("points", r)
end

------------------------------------------------------------------------
-- Who may book?
------------------------------------------------------------------------
function Points.CanManage()
    return ns.Admin.Can("points.adjust", scope())
end
local function trusted(rec)
    -- Store validates new writes. A later rank change must not alter historical standings.
    return rec.kind ~= nil
end

------------------------------------------------------------------------
-- Compute state
------------------------------------------------------------------------
local function mainOf(name) return ns.Alts and ns.Alts.Main(name) or name end
local cache, cacheKey

function Points.Records()
    local selected=scope()
    local list = Store.List("points", function(r) return r.kind and r.kind ~= "cfg" and (r.team or "")==selected end)
    table.sort(list, function(a, b) return (a.ts or 0) < (b.ts or 0) end)
    return list
end

function Points.Standings()
    local list = Points.Records()
    local key = ns.GuildScope() .. ":" .. scope() .. ":" .. #list .. ":" .. (list[#list] and (list[#list].u or 0) or 0)
    if cache and cacheKey == key then return cache end
    local cfg = Points.Cfg()
    local by = {}
    local function get(n)
        local m = mainOf(n)
        local e = by[m]
        if not e then e = { name = m, ep = 0, gp = 0, items = 0, raids = 0, log = {} } by[m] = e end
        return e
    end
    for _, r in ipairs(list) do
        if trusted(r) then
            if r.kind == "ep" or r.kind == "adj" then
                for n in (r.who or ""):gmatch("[^,]+") do
                    local e = get(n)
                    if r.kind == "ep" then e.ep = e.ep + (r.amount or 0) else e.ep = e.ep + (r.ep or 0) e.gp = e.gp + (r.gp or 0) end
                    if r.start then e.raids = e.raids + 1 end
                    table.insert(e.log, r)
                end
            elseif r.kind == "gp" then
                local e = get(r.who or "?")
                e.gp = e.gp + (r.amount or 0)
                if (r.amount or 0) > 0 then e.items = e.items + 1 end
                table.insert(e.log, r)
            elseif r.kind == "decay" then
                local f = 1 - (r.pct or 0) / 100
                for _, e in pairs(by) do e.ep, e.gp = e.ep * f, e.gp * f end
            end
        end
    end
    local out = {}
    for _, e in pairs(by) do
        e.pr = e.ep / (e.gp + cfg.base)
        -- Raid attendance of the last 4 weeks (guild upkeep): decides on equal PR
        e.att = ns.Officer and ns.Officer.Attendance and ns.Officer.Attendance(e.name, 28, scope()~="" and scope() or nil) or nil
        out[#out + 1] = e
    end
    table.sort(out, function(a, b)
        if a.pr ~= b.pr then return a.pr > b.pr end
        if (a.att or 0) ~= (b.att or 0) then return (a.att or 0) > (b.att or 0) end
        return a.name < b.name
    end)
    for i, e in ipairs(out) do e.rank = i end
    local byName = {}
    for _, e in ipairs(out) do byName[e.name] = e end
    cache, cacheKey = { list = out, by = byName }, key
    return cache
end
function Points.Of(name)
    local s = Points.Standings()
    return s.by[mainOf(name)] or { name = mainOf(name), ep = 0, gp = 0, pr = 0, items = 0, raids = 0, log = {}, rank = #s.list + 1 }
end
function Points.FmtPR(pr) return ("%.2f"):format(pr or 0) end

------------------------------------------------------------------------
-- Book
------------------------------------------------------------------------
function Points.Award(names, amount, reason, id, extra)
    if #names == 0 or not amount or amount == 0 then return end
    local rec = { id = id or ns.newId("pts"), kind = "ep", team=scope(), who = table.concat(names, ","), amount = amount, reason = reason or "", ts = ns.now() }
    for k, v in pairs(extra or {}) do rec[k] = v end
    Store.Put("points", rec)
    return rec
end
function Points.Charge(name, amount, item, choice, teamID)
    return Store.Put("points", { id = ns.newId("pts"), kind = "gp", team=teamID or scope(), who = name, amount = amount or 0, item = item, choice = choice, ts = ns.now() })
end
function Points.Adjust(name, ep, gp, reason)
    return Store.Put("points", { id = ns.newId("pts"), kind = "adj", team=scope(), who = name, ep = ep or 0, gp = gp or 0, reason = reason or "", ts = ns.now() })
end

-- Price of an item depending on choice
function Points.ItemCost(link, choice)
    local cfg = Points.Cfg()
    if choice == "mog" or choice == "pass" then return 0 end
    local _, _, q, _, _, _, _, _, equipLoc = C_Item.GetItemInfo(link or "")
    q = ns.safe(q) or 4
    local base = (q >= 4 and cfg.epic) or (q == 3 and cfg.rare) or cfg.uncommon
    if equipLoc == "INVTYPE_2HWEAPON" or equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONMAINHAND" then base = base * cfg.weapon end
    if choice == "greed" then base = base * cfg.offspec end
    return math.floor(base + 0.5)
end

------------------------------------------------------------------------
-- Raid-Abend: Start / Bosse / Ende / Ersatzbank
------------------------------------------------------------------------
Points.bench = {}
local function groupNames()
    local out = {}
    local n = GetNumGroupMembers and GetNumGroupMembers() or 0
    if n == 0 then return { ns.me() } end
    if IsInRaid() then
        for i = 1, n do
            local name = ns.safe(GetRaidRosterInfo(i))
            if name then out[#out + 1] = ns.fullName(name) end
        end
    else
        out[1] = ns.me()
        for i = 1, n - 1 do
            local name = ns.safe(GetUnitName and GetUnitName("party" .. i, true) or ns.UnitName("party" .. i))
            if name then out[#out + 1] = ns.fullName(name) end
        end
    end
    return out
end
local function withBench(names)
    local cfg = Points.Cfg()
    if cfg.bench <= 0 then return names end
    local seen, out = {}, {}
    for _, n in ipairs(names) do seen[n] = true out[#out + 1] = n end
    for n in pairs(Points.bench) do if not seen[n] then out[#out + 1] = n end end
    return out
end
Points.GroupNames = groupNames

function Points.Active()
    local r = sessionStore()[scope()]
    if r and ns.now() - (r.t or 0) < 8 * 3600 then return r end
end
function Points.StartRaid(title)
    if not Points.CanManage() then ns.print(L["Only officers can award points."]) return end
    local cfg = Points.Cfg()
    local rid = ns.newId("epgp")
    sessionStore()[scope()] = { id = rid, t = ns.now(), title = title or (ns.safe(GetRealZoneText()) or ""), bosses = 0 }
    Points.Award(withBench(groupNames()), cfg.onTime, L["On time"], "pts-start-" .. rid, { start = true, raid = title })
    K.Toast(L["Raid started"], (L["+%d effort for everyone present"]):format(cfg.onTime), C.mint)
    ns.RefreshPage("raid")
end
function Points.BossKill(bossName, encounterID)
    local r = Points.Active()
    if not r or not Points.CanManage() then return end
    local cfg = Points.Cfg()
    local id = "pts-boss-" .. r.id .. "-" .. (encounterID or bossName or "?")
    if Store.Get("points", id) then return end
    r.bosses = (r.bosses or 0) + 1
    Points.Award(withBench(groupNames()), cfg.boss, bossName or L["Boss"], id, { raid = r.title })
    K.Toast((L["%s defeated"]):format(bossName or L["Boss"]), (L["+%d effort for the raid"]):format(cfg.boss), C.mint)
    ns.RefreshPage("raid")
end
function Points.EndRaid()
    local r = Points.Active()
    if not r then return end
    local cfg = Points.Cfg()
    Points.Award(withBench(groupNames()), cfg.finish, L["Stayed until the end"], "pts-end-" .. r.id, { raid = r.title })
    sessionStore()[scope()] = nil
    wipe(Points.bench)
    K.Toast(L["Raid ended"], (L["+%d effort for everyone who stayed"]):format(cfg.finish), C.mint)
    ns.RefreshPage("raid")
end
-- Officer enters a raid instance with a raid: remind to start
local reminded
ns.On("PLAYER_ENTERING_WORLD", function()
    ns.After(5, function()
        local inInst, kind = IsInInstance()
        if not (inInst and kind == "raid" and IsInRaid() and Points.CanManage()) or Points.Active() then return end
        local zone = ns.safe(GetRealZoneText()) or ""
        if reminded == zone or ns.db.settings.raidPointsPrompt == false then return end
        reminded = zone
        K.Toast(L["Start raid points?"], (L["%s  –  click: +%d effort for everyone present"]):format(zone, Points.Cfg().onTime), C.accent,
            function() Points.StartRaid(zone) end)
    end)
end)
ns.On("ENCOUNTER_END", function(encounterID, name, _, _, success)
    if ns.safe(success) == 1 then pcall(Points.BossKill, ns.safe(name), ns.safe(encounterID)) end
end)

-- weekly decay: one fixed ID per week so it applies only once
local function weekKey() return date("%Y-%W") end
local function weeklyDecay()
    if not Points.CanManage() then return end
    local cfg = Points.Cfg()
    if cfg.decay <= 0 then return end
    local id = "pts-decay-" .. scope() .. "-" .. weekKey()
    if Store.Get("points", id) then return end
    if #Points.Records() == 0 then return end
    Store.Put("points", { id = id, kind = "decay", team=scope(), pct = cfg.decay, ts = ns.now() })
end
ns.Listen("LOGIN", function()
    ns.After(60, function() pcall(weeklyDecay) end)
    ns.Every(3600, function() pcall(weeklyDecay) end)
end)
ns.Listen("STORE", function(coll) if coll == "points" then cache = nil ns.RefreshPage("raid") end end)
end)
end)
