local _, ns = ...
local A, Store, L = ns.Admin, ns.Store, ns.L
A.roles = {
    administrator = "Raid Administrator", leader = "Raid Leader",
    assistant = "Raid Assistant", looter = "Loot Master", council = "Loot Council",
}
local roleFeatures = {
    leader = "raid.events.create raid.events.edit raid.events.cancel raid.roster.edit raid.plan.sort raid.invite raid.readycheck raid.prep raid.board raid.tactics.edit raid.attendance.manage",
    assistant = "raid.plan.sort raid.invite raid.readycheck raid.prep raid.board",
    looter = "loot.start loot.award loot.cancel points.charge",
    council = "loot.council.vote",
}
A.FEATURES = {}
for role, list in pairs(roleFeatures) do
    A.FEATURES[role] = {}
    for feature in list:gmatch("%S+") do A.FEATURES[role][feature] = true end
end
local known = {}
for _, features in pairs(A.FEATURES) do for feature in pairs(features) do known[feature] = true end end
for feature in ("admin.access admin.roles.assign admin.roles.revoke teams.create teams.edit teams.archive teams.staff.manage loot.config points.view points.adjust points.award points.reverse audit.view"):gmatch("%S+") do
    known[feature] = true
end
local aliases = { ["raid.events"]="raid.events.create", ["raid.tactics"]="raid.tactics.edit", officer="admin.access" }
local function assignmentID(name, role, team)
    return role .. ":" .. (team or "") .. ":" .. ns.NameKey(name)
end
local function active(name, role, team)
    local rec = Store.Get("raidroles", assignmentID(name, role, team))
    return rec and not rec.revoked and not rec.del
end
function A.IsGM(name) return A.RankOf(name or ns.me()) == 0 end
function A.MayAuthor(name, feature, team)
    if not name or not ns.db then return false end
    local rank = A.RankOf(name)
    if rank == nil then
        if IsInGuild() and #ns.Radar.roster == 0 then return nil end
        return false
    end
    if rank == 0 then return true end
    feature = aliases[feature or "admin.access"] or feature or "admin.access"
    if feature == "points.view" then return true end
    if active(name,"administrator") then return known[feature] == true end
    if team and team ~= "" then
        for role, features in pairs(A.FEATURES) do
            if features[feature] and active(name,role,team) then return true end
        end
    end
    return false
end
function A.Can(feature, team)
    if team == nil and ns.Teams then team = ns.Teams.SelectedID() end
    return A.MayAuthor(ns.me(),feature,team) == true
end
function A.CanManage() return A.Can("admin.access") end
function A.CanRaidPlan(team) return A.Can("raid.plan.sort",team) end
function A.Need(feature)
    if A.Can(feature) then return true end
    ns.print(L["You do not have permission for this action."])
    return false
end
function A.RoleOf(name)
    if A.IsGM(name) then return "lead" end
    if A.MayAuthor(name,"admin.access") then return "officer" end
    if A.InGuildList(name) then return "member" end
end
function A.Role() return A.RoleOf(ns.me()) end
function ns.isOfficer() return A.CanManage() end
function A.RaidRole(name, team)
    name = name or ns.me()
    team = team or (ns.Teams and ns.Teams.SelectedID())
    if A.MayAuthor(name,"raid.events.create",team) then return "lead" end
    if A.MayAuthor(name,"raid.plan.sort",team) then return "assist" end
end
function A.RaidStaffText()
    local names = {}
    for _, rec in ipairs(Store.List("raidroles",function(r) return not r.revoked end)) do
        names[#names+1] = ns.displayName(rec.who) .. " Â· " .. L[A.roles[rec.role] or rec.role]
    end
    table.sort(names)
    return table.concat(names,", ")
end
A.AUTH.raidroles = function(rec,actor,old)
    if rec.del or type(rec.who)~="string" or not A.roles[rec.role] or type(rec.revoked)~="boolean" then return false end
    local global = rec.role=="administrator"
    if global and rec.team or not global and type(rec.team)~="string" then return false end
    if rec.id~=assignmentID(rec.who,rec.role,rec.team) then return false end
    local ok = A.MayAuthor(actor,global and "admin.admins.manage" or (rec.revoked and "admin.roles.revoke" or "admin.roles.assign"))
    if ok~=true then return ok end
    if not rec.revoked and not A.InGuildList(rec.who) then return false end
    if not global then
        local team = Store.Get("raidteams",rec.team)
        if not team then return nil end
        if team.del and not rec.revoked then return false end
    end
    return true
end
function A.Assign(who,role,team,revoked)
    who = ns.ResolveName(who,true)
    if not who or not A.roles[role] then return end
    if role=="administrator" then team=nil end
    return Store.Put("raidroles",{id=assignmentID(who,role,team),who=who,role=role,team=team,revoked=revoked==true})
end
function A.RecordTeam(rec,old)
    local source = old or rec
    local id = source.team
    if not id and source.ev then
        local event = Store.Get("events",source.ev)
        id = event and event.team
    end
    return id
end
local function authorization(feature)
    return function(rec,actor,old)
        if old and rec.team~=old.team then return false end
        return A.MayAuthor(actor,feature,A.RecordTeam(rec,old))
    end
end
A.AUTH.events = function(rec,actor,old)
    if old and rec.team~=old.team then return false end
    local key = rec.del and "raid.events.cancel" or old and "raid.events.edit" or "raid.events.create"
    return A.MayAuthor(actor,key,rec.team)
end
A.AUTH.raidplan = authorization("raid.plan.sort")
A.AUTH.rpreq = authorization("raid.prep")
A.AUTH.attend = authorization("raid.attendance.manage")
A.AUTH.kader = authorization("raid.roster.edit")
A.AUTH.tactics = authorization("raid.tactics.edit")
A.AUTH.guildcfg = authorization("admin.access")
A.AUTH.points = function(rec,actor,old)
    if old and rec.team~=old.team then return false end
    if rec.kind=="gp" and (rec.del or old or type(rec.amount)~="number" or rec.amount<=0) then return false end
    local feature = rec.kind=="gp" and "points.charge" or rec.kind=="ep" and "points.award" or "points.adjust"
    return A.MayAuthor(actor,feature,rec.team)
end
A.AUTH.loot = function(rec,actor,old)
    if old and rec.team~=old.team then return false end
    if rec.src=="Beute" and not rec.team and rec.who and ns.SameName(rec.who,actor) and not rec.del then
        return A.InGuildList(actor)
    end
    return A.MayAuthor(actor,"loot.award",rec.team)
end
local relayFeatures = {events="raid.events.edit",raidplan="raid.plan.sort",tactics="raid.tactics.edit",
    rpreq="raid.prep",points="points.adjust",kader="raid.roster.edit",guildcfg="admin.access",
    raidteams="teams.edit",dkp="points.adjust",loot="loot.award",attend="raid.attendance.manage"}
function A.CanRelay(collection,rec,sender,actor)
    if collection=="raidroles" then
        -- Only the verified current GM may forward another character's assignment.
        if ns.SameName(sender,actor) then return true end
        return A.IsGM(sender)
    end
    if ns.SameName(sender,actor) then return true end
    return A.MayAuthor(sender,relayFeatures[collection],A.RecordTeam(rec))
end

local audited = {raidroles=true,raidteams=true,guildcfg=true,dkp=true}
ns.Listen("STORE",function(collection,rec,previous)
    if not audited[collection] then return end
    local audit = ns.db.meta.raidAdminAudit or {}
    ns.db.meta.raidAdminAudit = audit
    local function value(row)
        if not row then return nil end
        if collection=="raidroles" then return row.revoked and "Revoked" or A.roles[row.role] end
        if collection=="raidteams" then return row.del and "Archived" or row.title .. " / " .. row.method end
        if collection=="dkp" then return tostring(row.amount) end
        return nil
    end
    audit[#audit+1] = {
        ts=rec.u, collection=collection, who=rec.who or rec.title, team=rec.team,
        actor=rec.mb or rec.by, old=value(previous), new=value(rec), reason=rec.reason,
    }
    if #audit>300 then table.remove(audit,1) end
end,"Raid administration audit")
