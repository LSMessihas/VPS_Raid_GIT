local addon, ns = ...
local L = ns.L
ns.ART = true
ns.slash = {}
ns.IsDev = function() return false end
ns.ModuleFile = function(_, load) load() end
ns.ModuleLoader = { RegisterBundledFile = function(_, load) load(addon, ns) end }
ns.path = function(path) return ns.MEDIA .. path end
function ns.EscClose(name) table.insert(UISpecialFrames,name) end
ns.Radar = { roster = {}, byName = {} }
local R = ns.Radar
local addonUsers = {}
local function rosterName(name)
    return ns.NameKey(ns.fullName(name))
end

function R.Rebuild()
    local rows, index = {}, {}
    for i = 1, (IsInGuild() and GetNumGuildMembers() or 0) do
        local name, rank, ri, level, class, zone, _, _, online, _, file = GetGuildRosterInfo(i)
        if name then
            local full = ns.fullName(name)
            local rec = {name=full, rank=rank, rankIndex=ri, ri=ri, level=level, class=file or class, zone=zone, online=online, i=i}
            rows[#rows+1] = rec
            index[full], index[rosterName(full)] = rec, rec
            if ns.isMe(full) then ns._meRoster = full end
        end
    end
    R.roster, R.byName = rows, index
    ns.Fire("ROSTER")
    ns.Fire("ROSTER_SAMPLE")
end
function R.ClassOf(name) local rec = R.byName[rosterName(name)] return rec and rec.class end
function R.Colored(name) return ns.colorName(name, R.ClassOf(name)) end
function R.IsOnline(name) local rec = R.byName[rosterName(name)] return rec and rec.online end
function R.Label(name) return ns.displayName(name) end
function R.AliasOf(name) return ns.fullName(name) end
function R.MyRoleString()
    return ({TANK="tank", HEALER="heal", DAMAGER="dps"})[UnitGroupRolesAssigned and UnitGroupRolesAssigned("player") or ""]
end
function R.myProfile() return {role=R.MyRoleString(),lvl=UnitLevel("player")} end
function R.HasAddon(name) return addonUsers[rosterName(name)] ~= nil end
R.UsesOasis = R.HasAddon
ns.Listen("VPSRAID_SEEN", function(sender) addonUsers[rosterName(sender)] = true end)
ns.On("GUILD_ROSTER_UPDATE", function() ns.Debounce("guildRoster", 0.25, R.Rebuild) end)

local admin = { AUTH = {}, SameName = ns.SameName }
ns.Admin = admin
function admin.RankOf(name)
    local cached = R.byName[rosterName(name)]
    if not cached then return nil end
    local actual, _, rank = GetGuildRosterInfo(cached.i)
    if actual and ns.SameName(actual, name) then return rank end
end
function admin.InGuildList(name) return admin.RankOf(name) ~= nil end
function admin.RankNames()
    local ranks = {}
    for _, m in ipairs(R.roster) do ranks[m.rankIndex] = m.rank end
    return ranks
end
local function owned(field)
    return function(rec, actor, old)
        if not admin.InGuildList(actor) then
            if #R.roster == 0 then return nil end
            return false
        end
        local owner = (old and (old[field] or old.by)) or rec[field] or rec.by
        return owner ~= nil and ns.SameName(owner, actor) and
            (not rec[field] or ns.SameName(rec[field], actor))
    end
end
admin.AUTH.signups, admin.AUTH.sres = owned("who"), owned("char")
admin.AUTH.raidint, admin.AUTH.absent = owned("who"), owned("who")

ns.Profile = {ROLE_COLORS = { tank={.48,.67,.85}, heal={.47,.76,.64}, dps={.91,.54,.48} }}
local P = ns.Profile
function P.RolesOf(profile)
    local role = type(profile)=="table" and profile.role or ns.isMe(profile) and R.MyRoleString()
    return role and {[role]=true} or {}
end
local roleAtlas = {tank="roleicon-tiny-tank", heal="roleicon-tiny-healer", dps="roleicon-tiny-dps",
    TANK="roleicon-tiny-tank", HEALER="roleicon-tiny-healer", DAMAGER="roleicon-tiny-dps"}
function P.RoleIcon(role, size)
    return roleAtlas[role] and ("|A:" .. roleAtlas[role] .. ":" .. (size or 14) .. ":" .. (size or 14) .. "|a") or ""
end
function P.RoleTexture(tex, role)
    if tex and tex.SetAtlas and roleAtlas[role] then tex:SetAtlas(roleAtlas[role]) end
end

ns.Alts = {}
function ns.Alts.Main(name) return ns.fullName(name) end
ns.Alts.Canon = ns.Alts.Main
function ns.Alts.MyMain() return ns.me() end
function ns.Alts.IsAlt() return false end
function ns.Alts.Shareable() return {} end

function ns.Whisper(name, message) return ns.SendChat(message, "WHISPER", ns.ChatName(name)) end


function ns.DungeonsList()
    local out = {}
    for _, entry in ipairs(ns.DungeonData or {}) do
        if entry.raid or entry.type == "raid" then out[#out+1] = entry end
    end
    return out
end

function ns.GuildScope(requireGuild)
    local guild, _, _, realm = GetGuildInfo("player")
    if not IsInGuild() or not guild or guild=="" then
        if not requireGuild then return "unguilded" end
        return nil
    end
    realm = realm or (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName()
    return (tostring(realm):gsub("[%s%-]",""):lower()) .. ":" .. guild
end

function R.ShowMemberTip(anchor,m)
    if not GameTooltip then return end
    GameTooltip:SetOwner(anchor,"ANCHOR_RIGHT")
    GameTooltip:SetText(R.Colored(m.name))
    if m.rank then GameTooltip:AddLine(m.rank) end
    GameTooltip:Show()
end

ns.Sound = {}
function ns.Sound.Play()
    if ns.db.settings.raidSound ~= false and PlaySound and SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    end
end
ns.Sound.Next=ns.Sound.Play

local raidCatalog
local function raids()
    if raidCatalog then return raidCatalog end
    local rows,seen={},{}
    if EJ_GetInstanceByIndex and EJ_GetNumTiers and EJ_SelectTier then
        local previous=EJ_GetCurrentTier and EJ_GetCurrentTier()
        for tier=1,(EJ_GetNumTiers() or 0) do
            local name=EJ_GetTierInfo and EJ_GetTierInfo(tier) or ""
            if tier==1 or name:find("Forever",1,true) or name:find("Classic",1,true) then
                EJ_SelectTier(tier)
                for i=1,100 do
                    local id,title,_,_,icon,_,mapID=EJ_GetInstanceByIndex(i,true)
                    if not id then break end
                    if title and not seen[id] then
                        seen[id]=true
                        rows[#rows+1]={key="ej:"..id,ejID=id,name=title,raid=true,icon=icon,mapID=mapID}
                    end
                end
            end
        end
        if previous then EJ_SelectTier(previous) end
    end
    if #rows==0 then
        for _, name in ipairs({"Barrow Deeps","Hyjal Summit","Onyxia's Lair","Molten Core","Blackwing Lair","Zul'Gurub","Ruins of Ahn'Qiraj","Temple of Ahn'Qiraj","Naxxramas"}) do
            rows[#rows+1]={name=L[name],raid=true}
        end
    end
    raidCatalog=rows
    return rows
end
ns.Dungeons = {List=raids,Match=function(name)
    if not name or name=="" then return end
    for _, rec in ipairs(raids()) do
        if name:find(rec.name,1,true)==1 then return rec end
    end
end}
