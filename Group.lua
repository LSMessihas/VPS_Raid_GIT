-- Modified by Messihas and Momon for VPS Hub on 2026-11-30; see CHANGES.md. Upstream: OASIS 0.6.715.
local _, ns = ...
local G = {}
ns.Group = G
local function realInGroup() return (IsInGroup and IsInGroup()) and true or false end
local function realInRaid() return (IsInRaid and IsInRaid()) and true or false end
function G.IsInGroup() return realInGroup() end
function G.IsInRaid() return realInRaid() end
function G.Num()
    return (GetNumGroupMembers and GetNumGroupMembers()) or 0
end
function G.InInstance()
    if not IsInInstance then return false, "none" end
    return IsInInstance()
end
local function keyOfName(n)
    n = type(n) == "string" and n:lower() or ""
    if n:find("onyxia", 1, true) then return "onyxia" end
    if n:find("hyjal", 1, true) then return "hyjal" end
    if n:find("barrow", 1, true) or n:find("túmulo", 1, true) or n:find("tumulo", 1, true) then return "barrow" end
    return nil
end
function G.Instance()
    local inInst = IsInInstance and IsInInstance()
    if not inInst then return nil end
    local name
    if GetInstanceInfo then
        local ok, n = pcall(GetInstanceInfo)
        if ok then name = ns.safe(n) end
    end
    local mid
    if C_Map and C_Map.GetBestMapForUnit then
        local ok, m = pcall(C_Map.GetBestMapForUnit, "player")
        if ok then mid = ns.safe(m) end
    end
    return { name = name, mapID = mid, key = keyOfName(name) }
end
-- real member list (without a group: empty)
local function realMembers()
    local out = {}
    if realInRaid() then
        for i = 1, ((GetNumGroupMembers and GetNumGroupMembers()) or 0) do
            local ok, name, rank, sub, lvl, _, cls, zone, online, dead, _, _, combatRole = pcall(GetRaidRosterInfo, i)
            name = ok and ns.safe(name) or nil
            if name then
                local u = "raid" .. i
                local full = ns.fullName(name)
                out[#out + 1] = { unit = u, name = full, class = ns.safe(cls), role = ns.safe(combatRole) or (UnitGroupRolesAssigned and ns.safe(UnitGroupRolesAssigned(u))),
                    group = ns.safe(sub) or 1, online = ns.safe(online) and true or false, isLeader = ns.safe(rank) == 2, isAssist = ns.safe(rank) == 1,
                    level = ns.safe(lvl) or 0, dead = ns.safe(dead) and true or false, zone = ns.safe(zone), isMe = ns.isMe(full) }
            end
        end
    elseif realInGroup() then
        local units = { "player" }
        for i = 1, 4 do units[#units + 1] = "party" .. i end
        for _, u in ipairs(units) do
            if UnitExists(u) then
                local n = ns.safe(ns.UnitName(u))
                if n then
                    local _, cls = UnitClass(u)
                    local full = ns.fullName(n)
                    out[#out + 1] = { unit = u, name = full, class = cls, role = UnitGroupRolesAssigned and ns.safe(UnitGroupRolesAssigned(u)) or nil,
                        group = 1, online = ns.safe(UnitIsConnected(u)) and true or false, isLeader = ns.safe(UnitIsGroupLeader(u)) and true or false,
                        isAssist = false, level = ns.safe(UnitLevel(u)) or 0, dead = ns.safe(UnitIsDeadOrGhost(u)) and true or false, isMe = u == "player" }
                end
            end
        end
    end
    return out
end
function G.Members()
    return realMembers()
end
function G.Member(name)
    if not name then return nil end
    local want = ns.fullName(name)
    for _, m in ipairs(realMembers()) do if m.name == want or ns.short(m.name) == ns.short(want) then return m end end
end
function G.IsLeader(name)
    if not name or ns.isMe(name) then return (UnitIsGroupLeader and UnitIsGroupLeader("player")) and true or false end
    local m = G.Member(name)
    return m and m.isLeader or false
end
function G.IsAssist(name)
    local m = G.Member(name or ns.me())
    return m and (m.isAssist or m.isLeader) or false
end
