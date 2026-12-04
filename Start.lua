local addon, ns = ...
local K, L = ns.K, ns.L
local defaults = {lang="auto", expanded={}, uiFont="inter", headFont="inter", theme="glass",
    syncCadence="balanced", soundVol=10, soundEvents={}, toastDur=6, toastHoldCombat=true}
local currentScope
local function bindGuild()
    local key = ns.GuildScope()
    if currentScope == key and ns.db.store then return end
    currentScope = key
    ns.db.guilds[key] = ns.db.guilds[key] or {store={},meta={}}
    ns.db.store = ns.db.guilds[key].store
    ns.db.meta = ns.db.guilds[key].meta
end

ns.On("ADDON_LOADED", function(name)
    if name ~= addon then return end
    VPSRaidDB = VPSRaidDB or {}
    ns.db = VPSRaidDB
    local db = ns.db
    db.settings, db.chars, db.guilds = db.settings or {}, db.chars or {}, db.guilds or {}
    for key,value in pairs(defaults) do if db.settings[key] == nil then db.settings[key] = value end end
    ns.lang = ns.langByKey[db.settings.lang] and db.settings.lang or ns.ClientLang()
    ns.PrepareLang()
    bindGuild()
    if db.settings.theme == "discord" then db.settings.theme = "glass" end
    K.ApplyTheme()
    K.ApplyUserFonts()
    ns.Fire("DB_READY")
end)

ns.On("PLAYER_LOGIN", function()
    local name = ns.me()
    if not name or ns.loggedIn then return end
    bindGuild()
    ns.db.chars[name] = ns.db.chars[name] or {}
    ns.char = ns.db.chars[name]
    ns.loggedIn = true
    ns.Radar.Rebuild()
    if C_GuildInfo and C_GuildInfo.GuildRoster and IsInGuild() then C_GuildInfo.GuildRoster() end
    ns.Fire("LOGIN")
end)
ns.On("PLAYER_GUILD_UPDATE",function(unit)
    if unit and unit ~= "player" then return end
    local was = currentScope
    bindGuild()
    if currentScope ~= was then
        ns._meRoster = nil
        ns.Fire("GUILD_CHANGED")
        ns.Radar.Rebuild()
        ns.RefreshPage(ns.CurrentPage())
    end
end)

local minimap
local function placeMinimap()
    local angle = math.rad(ns.db.settings.minimapAngle or 225)
    minimap:ClearAllPoints()
    minimap:SetPoint("CENTER",Minimap,"CENTER",math.cos(angle)*78,math.sin(angle)*78)
    minimap:SetShown(ns.db.settings.minimapHidden ~= true)
end
ns.Listen("LOGIN", function()
    if not Minimap then return end
    minimap = CreateFrame("Button","VPSRaidMinimap",Minimap)
    minimap:SetSize(30,30)
    minimap:SetFrameStrata("MEDIUM")
    minimap:SetNormalTexture(ns.MEDIA .. "raid-emblem-minimap")
    minimap:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    minimap:RegisterForClicks("LeftButtonUp","RightButtonUp")
    minimap:RegisterForDrag("LeftButton")
    minimap:SetScript("OnClick",function(_,button)
        if button == "RightButton" then ns.ShowPage("settings") else ns.Toggle() end
    end)
    minimap:SetScript("OnDragStart",function(self)
        self:SetScript("OnUpdate",function()
            local x,y = GetCursorPosition()
            local cx,cy = Minimap:GetCenter()
            local scale = Minimap:GetEffectiveScale()
            ns.db.settings.minimapAngle = math.deg(math.atan2(y/scale-cy,x/scale-cx))
            placeMinimap()
        end)
    end)
    minimap:SetScript("OnDragStop",function(self) self:SetScript("OnUpdate",nil) end)
    placeMinimap()
end)

local function toggle(parent,x,y,title,key,default,after)
    local button = CreateFrame("CheckButton",nil,parent,"UICheckButtonTemplate")
    button:SetPoint("TOPLEFT",x,y)
    local txt = K.Text(parent,13,K.C.text)
    txt:SetPoint("LEFT",button,"RIGHT",4,0)
    txt:SetText(L[title])
    local value = ns.db.settings[key]
    if value == nil then value = default == true end
    button:SetChecked(value)
    button:SetScript("OnClick",function(self)
        ns.db.settings[key] = self:GetChecked() and true or false
        if after then after() end
    end)
    return button
end
ns.SettingsHelpers = {
    S=function() return ns.db.settings end,
    rowLabel=function(parent,title,x,y)
        local f=K.Text(parent,14,K.C.text)
        f:SetPoint("TOPLEFT",x,y)
        f:SetText(title)
        return f
    end,
    toggle=function(p,x,y,title,key) return toggle(p,x,y,title,key,true) end,
    shareBlock=function(items)
        return function(parent,y)
            for _, item in ipairs(items) do
                y = y-32
                toggle(parent,14,y,item[1],item[2],item[5])
            end
            return y-14
        end
    end,
}
ns.RegisterPage({key="settings",title="Settings",build=function(p)
    local y = -8
    for _, setting in ipairs({
        {"Hide minimap button","minimapHidden",false,function() if minimap then placeMinimap() end end},
        {"Reminder 15 min before my raids","raidReminder",true},
        {"Notify about new raid events","raidNewEventToast",true},
        {"Notify when I receive an item","raidWinToast",true},
        {"Share your own online times","rtShare",true},
        {"Share fight reports","wrShare",false},
        {"Share raid IDs","lkShare",false},
        {"Play notification sounds","raidSound",true},
    }) do
        toggle(p,8,y,unpack(setting))
        y=y-33
    end
    local langs = {{"auto","Client language"},{"es","Español"},{"en","English"}}
    for i, lang in ipairs(langs) do
        local b=K.Button(p,L[lang[2]],112,28,"ghost",function()
            ns.db.settings.lang=lang[1]
            StaticPopup_Show("VPSRAID_RELOAD")
        end)
        b:SetPoint("TOPLEFT",8+(i-1)*119,y-8)
    end
    local sync=K.Button(p,L["Synchronize"],130,28,"ghost",function()
        local ok,reason=ns.Comm.RequestSync(true,nil,true)
        ns.print(L[ok and "Full sync requested." or reason])
    end)
    sync:SetPoint("TOPLEFT",8,y-48)
    local profiles={{"frequent","Frequent (5 min)"},{"balanced","Balanced (15 min)"},{"low","Low power (30 min)"}}
    local buttons={}
    local function markActive()
        for _, entry in ipairs(buttons) do
            local selected=ns.db.settings.syncCadence==entry.id
            entry.button:SetLabel((selected and "✓ " or "")..L[entry.label])
        end
    end
    for i, profile in ipairs(profiles) do
        local id,label=profile[1],profile[2]
        local b=K.Button(p,L[label],150,28,"ghost",function()
            ns.db.settings.syncCadence=id
            markActive()
        end)
        b:SetPoint("TOPLEFT",8+(i-1)*158,y-88)
        buttons[i]={id=id,label=label,button=b}
    end
    markActive()
end})
StaticPopupDialogs.VPSRAID_RELOAD = {
    text="",button1=YES,button2="",timeout=0,whileDead=true,hideOnEscape=true,
    OnShow=function(self) self.text:SetText(L["Reload the interface to apply this change?"]) self.button2:SetText(L["Later"]) end,
    OnAccept=function() ReloadUI() end,
}

local function perf(command)
    if command == "stop" then ns.PerfStop()
    elseif command == "report" then
        for _, line in ipairs((ns.db.perfReport or {}).lines or {}) do ns.print(line) end
    elseif command == "reset" then ns.PerfStop() ns.db.perfReport=nil ns.Comm.Perf(true)
    else ns.PerfStart(math.max(5,math.min(300,tonumber(command) or 60))) end
end
SLASH_VPSRAID1 = "/vpsraid"
SlashCmdList.VPSRAID = function(input)
    if not ns.loggedIn then return end
    local command,args = input:match("^%s*(%S*)%s*(.-)%s*$")
    command = command:lower()
    if command == "" then ns.Toggle()
    elseif command == "help" then ns.print("/vpsraid · /vpsraid settings · /vpsraid perf [60|300|start|stop|report|reset]")
    elseif command == "settings" then ns.ShowPage("settings")
    elseif command == "perf" then perf(args)
    elseif ns.slash[command] then ns.slash[command](args) end
end
ns.Listen("STORE",function() ns.RefreshPage("home") end)

local apiCallbacks={}
ns.Listen("STORE",function(collection,record)
    if collection~="events" and collection~="signups" and collection~="dkp" then return end
    for handler in pairs(apiCallbacks) do
        local ok,err=pcall(handler,collection,record.id)
        if not ok then ns.debug("VPSRaidAPI",err) end
    end
end)
VPSRaidAPI = {
    version=ns.version,
    Subscribe=function(handler)
        if type(handler)~="function" then return end
        apiCallbacks[handler]=true
        return function() apiCallbacks[handler]=nil end
    end,
    Open=function(page) return ns.ShowPage(page or "home") end,
    NextEvent=function()
        if not ns.loggedIn then return end
        local e=ns.Raid.NextMine()
        if e then return {id=e.id,title=e.title,startsAt=e.ts,team=e.team} end
    end,
    Signup=function(id)
        if not ns.loggedIn or type(id)~="string" then return end
        local s=ns.Raid.MySignup(id)
        if s and not s.del then return s.status,s.role end
    end,
    DKP=function(id)
        if ns.loggedIn and type(id)=="string" then return ns.Teams.Balance(id,ns.me()) end
    end,
}
