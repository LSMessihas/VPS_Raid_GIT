local _, ns = ...
local A, K, L, Store = ns.Admin, ns.K, ns.L, ns.Store
local C = K.C
local function text(parent,value,x,y)
    local f=K.Text(parent,13,C.text)
    f:SetPoint("TOPLEFT",x,y)
    f:SetText(value)
    return f
end
local function button(parent,title,x,y,fn,width)
    local b=K.Button(parent,L[title],width or 145,26,"ghost",fn)
    b:SetPoint("TOPLEFT",x,y)
    return b
end
local function listing(parent,top)
    local box=CreateFrame("ScrollFrame",nil,parent,"UIPanelScrollFrameTemplate")
    box:SetPoint("TOPLEFT",8,top)
    box:SetPoint("BOTTOMRIGHT",-26,8)
    local child=CreateFrame("Frame",nil,box)
    child:SetSize(710,1)
    box:SetScrollChild(child)
    local shown={}
    return function(rows,choose)
        for _, b in ipairs(shown) do b:Hide() end
        for i,row in ipairs(rows) do
            local b=shown[i]
            if not b then
                b=button(child,"",0,-(i-1)*25,function(self)
                    if self.choose then self.choose(self.row) end
                end,710)
                b:SetHeight(24)
                shown[i]=b
            end
            b.row,b.choose=row,choose
            b:SetLabel(row.label)
            b:Show()
        end
        child:SetHeight(math.max(1,#rows*25))
    end
end
local function popup(title,onAccept)
    StaticPopupDialogs.VPSRAID_ADMIN_CONFIRM={
        text=title,button1=L["Yes"],button2=L["Cancel"],timeout=0,whileDead=1,hideOnEscape=1,
        OnAccept=onAccept,
    }
    StaticPopup_Show("VPSRAID_ADMIN_CONFIRM")
end
local roles={"leader","assistant","looter","council","administrator"}
local function roleOptions()
    local items={}
    for _, role in ipairs(roles) do
        if role~="administrator" or A.IsGM() then items[#items+1]={key=role,text=L[A.roles[role]]} end
    end
    return items
end
local function teamTitle(id)
    local team=id and Store.Get("raidteams",id)
    return team and team.title or L["Global"]
end
local function teamOptions()
    local items={}
    for _,team in ipairs(ns.Teams.List()) do items[#items+1]={key=team.id,text=team.title} end
    return items
end
local function dropdown(p,label,x,y,options,get,choose)
    local b=K.Dropdown(p,165,L[label],type(options)=="table" and function() return options end or options,get,choose)
    b:SetPoint("TOPLEFT",x,y)
    return b
end
local function result(rec)
    if not rec then ns.print(L["You do not have permission for this action."]) end
end
ns.RegisterPage({key="adminstaff",title="Staff",build=function(p)
    p.search=K.Input(p,200,L["Search guild members"],function() ns.RefreshPage("adminstaff") end)
    p.search:SetPoint("TOPLEFT",8,-8)
    p.status=text(p,"",8,-81)
    p.role="leader"
    dropdown(p,"Role",216,-8,roleOptions,function() return p.role end,function(value) p.role=value end)
    dropdown(p,"Team",388,-8,teamOptions,function() return p.team end,function(value) p.team=value end)
    button(p,"Add staff member",8,-46,function()
        if not p.who then return end
        result(A.Assign(p.who,p.role,p.team,false))
        ns.RefreshPage("adminstaff")
    end)
    button(p,"Revoke assignment",160,-46,function()
        local rec=p.assignment
        if not rec then return end
        popup(L["Revoke this assignment?"],function()
            result(A.Assign(rec.who,rec.role,rec.team,true))
            p.assignment=nil
            ns.RefreshPage("adminstaff")
        end)
    end)
    p.list=listing(p,-107)
end,refresh=function(p)
    local query=p.search:GetText():lower()
    local rows={}
    p.status:SetText(p.who and ns.displayName(p.who) or L["Select a guild member"])
    for _, rec in ipairs(Store.List("raidroles",function(r) return not r.revoked end)) do
        if ns.displayName(rec.who):lower():find(query,1,true) then
            local status = ns.Radar.IsOnline(rec.who) and L["Online"] or L["Offline"]
            rows[#rows+1]={who=rec.who,assignment=rec,label=ns.Radar.Colored(rec.who).."   "..L[A.roles[rec.role]].."   "..
                teamTitle(rec.team).."   "..status.."   "..ns.displayName(rec.mb or rec.by)}
        end
    end
    for _, member in ipairs(ns.Radar.roster) do
        if ns.displayName(member.name):lower():find(query,1,true) then
            local status=member.online and L["Online"] or L["Offline"]
            rows[#rows+1]={who=member.name,label=ns.Radar.Colored(member.name).."   "..(member.rank or "").."   "..status}
        end
    end
    p.list(rows,function(row) p.who,p.assignment=row.who,row.assignment ns.RefreshPage("adminstaff") end)
end})
ns.RegisterPage({key="adminteams",title="Teams",build=function(p)
    p.name=K.Input(p,225,L["Team"])
    p.name:SetPoint("TOPLEFT",8,-8)
    p.method="roll"
    local methods={}
    for _,key in ipairs({"roll","softres","epgp","council","gdkp","dkp"}) do
        methods[#methods+1]={key=key,text=key:upper()}
    end
    dropdown(p,"Loot method",242,-8,methods,function() return p.method end,function(v) p.method=v or "roll" end)
    button(p,"Create",8,-43,function() result(ns.Teams.Create(p.name:GetText(),p.method)) ns.RefreshPage("adminteams") end)
    button(p,"Save",160,-43,function()
        if p.team then result(ns.Teams.Edit(p.team,p.name:GetText(),p.method)) ns.RefreshPage("adminteams") end
    end)
    button(p,"Archive team",312,-43,function()
        local row=p.team and Store.Get("raidteams",p.team)
        if not row then return end
        popup(L["Archive this team?"],function()
            result(ns.Teams.Edit(row.id,row.title,row.method,true))
            p.team=nil
            ns.RefreshPage("adminteams")
        end)
    end)
    p.list=listing(p,-81)
end,refresh=function(p)
    local rows={}
    for _, row in ipairs(ns.Teams.List()) do
        rows[#rows+1]={id=row.id,title=row.title,method=row.method,label=row.title.."   Â·   "..row.method:upper()}
    end
    p.list(rows,function(row) p.team,p.method=row.id,row.method p.name:SetText(row.title) end)
end})
local permissionLabels = {
    {"raid.events.create","Create raid events"},
    {"raid.events.edit","Edit raid events"},
    {"raid.events.cancel","Cancel raid events"},
    {"raid.roster.edit","Manage starters and substitutes"},
    {"raid.plan.sort","Organize raid groups"},
    {"raid.invite","Invite raid members"},
    {"raid.readycheck","Run ready checks"},
    {"raid.prep","Manage raid preparation"},
    {"raid.board","Use the tactical board"},
    {"raid.tactics.edit","Edit raid tactics"},
    {"raid.attendance.manage","Manage raid attendance"},
    {"loot.start","Start loot rounds"},
    {"loot.award","Award loot"},
    {"loot.cancel","Cancel loot rounds"},
    {"loot.council.vote","Vote on loot awards"},
    {"points.charge","Record points charged for loot"},
}

ns.RegisterPage({key="adminpermissions",title="Permissions",build=function(p)
    local selected="leader"
    local options={{key="gm",text=L["Guild Master"]}}
    for _, role in ipairs(roles) do
        options[#options+1]={key=role,text=L[A.roles[role]]}
    end

    local card=CreateFrame("Frame",nil,p)
    card:SetPoint("TOPLEFT",8,-50)
    card:SetPoint("TOPRIGHT",-8,-50)
    card:SetHeight(252)
    K.Fill(card,{C.panel[1],C.panel[2],C.panel[3],1})
    K.Border(card,C.line)
    local heading=K.Title(card,16,C.text)
    heading:SetPoint("TOPLEFT",18,-16)
    local scope=text(card,"",18,-45)
    local actions={}
    for i=1,#permissionLabels do
        local col=(i-1)%2
        actions[i]=text(card,"",18+col*325,-81-math.floor((i-1)/2)*24)
    end

    local function render()
        local gm=selected=="gm"
        local administrator=selected=="administrator"
        heading:SetText(L[gm and "Guild Master" or A.roles[selected]])
        scope:SetText(L[(gm or administrator) and "Applies to the whole guild" or "Applies to the assigned team"])
        for _, row in ipairs(actions) do row:Hide() end
        local labels
        if gm then
            labels={"All raid permissions","Appoint or revoke raid administrators"}
        elseif administrator then
            labels={"Manage teams","Assign or revoke team roles","Manage raid events and lineups",
                "Manage loot and points","View administration audit"}
        else
            labels={}
            local granted=A.FEATURES[selected] or {}
            for _, feature in ipairs(permissionLabels) do
                if granted[feature[1]] then labels[#labels+1]=feature[2] end
            end
        end
        for i,label in ipairs(labels) do
            actions[i]:SetText("•  "..L[label])
            actions[i]:Show()
        end
    end

    dropdown(p,"Role",8,-10,options,function() return selected end,function(value)
        selected=value or "leader"
        render()
    end)
    button(p,"Manage assignments",182,-10,function() ns.ShowPage("adminstaff") end,175)
    render()
end})
ns.RegisterPage({key="admingeneral",title="General settings",build=function(p)
    text(p,L["Raid roles do not change Blizzard guild ranks."],8,-14)
    text(p,L["Guild Master appoints Raid Administrators."],8,-42)
    button(p,"Teams",8,-75,function() ns.ShowPage("adminteams") end)
    button(p,"Settings",160,-75,function() ns.ShowPage("settings") end)
end})
ns.RegisterPage({key="adminaudit",title="Audit",build=function(p)
    p.search=K.Input(p,295,L["Filter by team, player, author or action"],function() ns.RefreshPage("adminaudit") end)
    p.search:SetPoint("TOPLEFT",8,-8)
    p.list=listing(p,-43)
end,refresh=function(p)
    local rows={}
    local query=p.search:GetText():lower()
    local actions={raidroles="Role",raidteams="Team",guildcfg="General settings",dkp="DKP adjustment"}
    for _, entry in ipairs(ns.db.meta.raidAdminAudit or {}) do
        local line=ns.fmtWhen(entry.ts or ns.now()).."  "..L[actions[entry.collection] or "Audit"].."  "..
            (entry.who or "").."  "..teamTitle(entry.team).."  "..(entry.actor or "").."  "..
            L[entry.old or ""].." → "..L[entry.new or ""].."  "..(entry.reason or "")
        if line:lower():find(query,1,true) then rows[#rows+1]={label=line,ts=entry.ts or 0} end
    end
    table.sort(rows,function(a,b) return a.ts>b.ts end)
    for i=#rows,301,-1 do rows[i]=nil end
    p.list(rows)
end})
