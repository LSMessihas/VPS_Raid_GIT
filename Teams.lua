local _, ns = ...
local Store, K, L = ns.Store, ns.K, ns.L
local T = {}
ns.Teams = T
local methods = {roll=true,softres=true,epgp=true,council=true,gdkp=true,dkp=true}
local function team(id) return Store.Get("raidteams",id) end
function T.CanManage(id,name)
    local rec = team(id)
    return rec and not rec.del and ns.Admin.MayAuthor(name or ns.me(),"teams.edit",id) == true
end
function T.List()
    local rows = Store.List("raidteams")
    table.sort(rows,function(a,b) return a.title < b.title end)
    return rows
end
function T.Selected()
    local rec=ns.db.settings.team and team(ns.db.settings.team)
    return rec and not rec.del and rec or nil
end
function T.SelectedID()
    local selected=T.Selected()
    return selected and selected.id
end
function T.LootHistory(teamID, filter)
    return Store.List("loot",function(row)
        return row.team==teamID and (not filter or filter(row))
    end)
end
function T.Balance(id,name)
    if not team(id) then return nil end
    local points=0
    for _, rec in ipairs(Store.List("dkp",function(r) return r.team==id and ns.SameName(r.who,name) end)) do
        points=points+rec.amount
    end
    return points
end
local function whole(value,min,max)
    value=tonumber(value)
    if not value or value~=math.floor(value) or value<min or value>max then return nil end
    return value
end
local function text(value,limit)
    return ns.CleanText(tostring(value or ""),limit):match("^%s*(.-)%s*$")
end
local function canSwitch()
    local old=ns.Raid and ns.Raid.session
    if old and not old.awarded and ns.isMe(old.leader) and ns.now()-old.t<120 then return false end
    local loot=ns.LootMaster and ns.LootMaster.session
    if loot and not loot.closed and ns.isMe(loot.leader) then return false end
    return not (ns.Points and ns.Points.Active())
end
function T.Create(title,method)
    title=text(title,48)
    if title=="" or not methods[method] or not ns.Admin.CanManage() then return end
    local id=ns.newId("team")
    if Store.Put("raidteams",{id=id,title=title,method=method}) then
        if canSwitch() then ns.db.settings.team=id end
        return id
    end
end
function T.Edit(id,title,method,archive)
    local old=team(id)
    if not old then return end
    return Store.Put("raidteams",{id=id,title=text(title,48),method=method,del=archive or nil})
end
ns.Admin.AUTH.raidteams=function(rec,actor,old)
    if type(rec.title)~="string" or rec.title=="" or not methods[rec.method] then return false end
    if old and rec.by and not ns.SameName(old.by,rec.by) then return false end
    return ns.Admin.MayAuthor(actor,rec.del and "teams.archive" or old and "teams.edit" or "teams.create",rec.id)
end
local function canLoot(id,feature)
    local row=team(id)
    return row and not row.del and ns.Admin.Can(feature,id)
end
ns.Admin.AUTH.dkp=function(rec,actor,old)
    if old or rec.del or type(rec.team)~="string" or type(rec.who)~="string" or
        not whole(rec.amount,-1000000,1000000) or rec.amount==0 then return false end
    local entry=team(rec.team)
    if not entry then return nil end
    if entry.del then return false end
    local charge=rec.kind=="delivery" and rec.amount<0 and rec.id:match("^auction")
    return ns.Admin.MayAuthor(actor,charge and "points.charge" or "points.adjust",rec.team)
end
ns.Listen("STORE",function(collection)
    if collection=="raidteams" or collection=="raidroles" then ns.Debounce("dkpAuth",.2,Store.Recheck) end
end)
local function record(id,turn,who,amount,reason,kind)
    if Store.Get("dkp",turn) then return nil end
    return Store.Put("dkp",{id=turn,team=id,who=who,amount=amount,kind=kind,reason=text(reason,100)})
end
local function rounds()
    local m=ns.db.meta
    m.dkpRounds=m.dkpRounds or {}
    return m.dkpRounds
end
local function reserved(id,who)
    local round=rounds()[id]
    if not round then return 0 end
    if round.winner and ns.SameName(who,round.winner) then return round.price end
    local bid=round.bids[ns.NameKey(who)]
    return bid and bid.amount or 0
end
function T.Adjust(id,who,amount,reason)
    who=ns.ResolveName(who)
    amount=whole(amount,-1000000,1000000)
    if not who or not amount or amount==0 or text(reason,100)=="" or not ns.Admin.Can("points.adjust",id) then return end
    if (T.Balance(id,who) or 0)+amount<reserved(id,who) then return end
    return record(id,ns.newId("dkp"),who,amount,reason)
end
function T.Start(id,item,min,step,duration)
    min,step,duration=whole(min,1,1000000),whole(step,1,1000000),whole(duration,10,600)
    if not min or not step or not duration or not canLoot(id,"loot.start") or team(id).method~="dkp" or rounds()[id] then return end
    if not ns.Group.IsLeader() or not ns.Group.IsInRaid() then return end
    if type(item)~="string" or #item>300 or not item:match("|Hitem:%d+[:|]") then return end
    rounds()[id]={id=ns.newId("auction"),item=item,min=min,step=step,deadline=ns.now()+duration,
        hardDeadline=ns.now()+duration+30,bids={},choices={}}
    return rounds()[id]
end
local priorities={need=3,offspec=2,transmog=1,pass=0}
function T.Choose(id,who,choice)
    local round=rounds()[id]
    if not round or not canLoot(id,"loot.start") or not ns.Group.IsLeader() or round.deadline<=ns.now() or not priorities[choice] then return end
    local member=ns.Group.Member(who)
    if not member or not member.name then return end
    local key=ns.NameKey(member.name)
    if round.bids[key] then return end
    round.choices[key]=choice
    return true
end
local function best(round)
    local winner
    for _, bid in pairs(round.bids) do
        if not winner or bid.priority>winner.priority or
            (bid.priority==winner.priority and bid.amount>winner.amount) then winner=bid end
    end
    return winner
end
function T.Bid(id,who,amount)
    local round=rounds()[id]
    amount=whole(amount,1,1000000)
    if not round or not amount or not canLoot(id,"loot.start") or not ns.Group.IsLeader() or round.deadline<=ns.now() then return end
    local member=ns.Group.Member(who)
    if not member or not member.name then return end
    local key=ns.NameKey(member.name)
    local priority=priorities[round.choices[key]]
    if not priority or priority==0 then return end
    for _, choice in pairs(round.choices) do if priorities[choice]>priority then return end end
    local current=best(round)
    local floor=current and current.priority==priority and current.amount+round.step or round.min
    if amount<floor or amount>(T.Balance(id,member.name) or 0) then return end
    round.bids[key]={who=member.name,amount=amount,priority=priority}
    if round.deadline-ns.now()<5 then round.deadline=math.min(round.hardDeadline,ns.now()+5) end
    return true
end
function T.Finish(id)
    local round=rounds()[id]
    if not round or not canLoot(id,"loot.start") or not ns.Group.IsLeader() or round.deadline>ns.now() then return end
    if round.winner then return round.winner,round.price end
    local bid=best(round)
    if not bid then rounds()[id]=nil return end
    round.winner,round.price=bid.who,bid.amount
    return round.winner,round.price
end
function T.ConfirmDelivery(id)
    local round=rounds()[id]
    if not round or not round.winner or not canLoot(id,"loot.award") or not ns.Group.IsLeader() then return end
    if not Store.Get("dkp",round.id) then
        if (T.Balance(id,round.winner) or 0)<round.price then return end
        if not record(id,round.id,round.winner,-round.price,round.item,"delivery") then return end
    end
    rounds()[id]=nil
    return true
end
function T.Cancel(id)
    if not canLoot(id,"loot.cancel") then return end
    rounds()[id]=nil
    return true
end
local function activeChatRound()
    local id
    for candidate,round in pairs(rounds()) do
        if round.deadline>ns.now() and canLoot(candidate,"loot.start") then
            if id then return nil end
            id=candidate
        end
    end
    return id
end
local recent={}
ns.On("CHAT_MSG_RAID",function(message,sender)
    if type(message)~="string" or message:sub(1,1)~="!" or not ns.Group.IsLeader() then return end
    local command,args=message:match("^!(%a+)%s*(.-)%s*$")
    if not priorities[command] and command~="bid" then return end
    local member=ns.Group.Member(sender)
    if not member or not member.name then return end
    local key=ns.NameKey(member.name)
    if recent[key] and ns.now()-recent[key]<2 then return end
    local id=activeChatRound()
    if not id then return end
    recent[key]=ns.now()
    if command=="bid" then T.Bid(id,member.name,args) else T.Choose(id,member.name,command) end
    ns.RefreshPage("dkp")
end)

local function caption(p,title,x,y)
    local f=K.Text(p,14,K.C.text)
    f:SetPoint("TOPLEFT",x,y)
    f:SetText(L[title])
    return f
end
local function edit(p,title,x,y,w)
    caption(p,title,x,y)
    local e=CreateFrame("EditBox",nil,p,"InputBoxTemplate")
    e:SetAutoFocus(false)
    e:SetSize(w,26)
    e:SetPoint("TOPLEFT",x+5,y-23)
    e:SetScript("OnEscapePressed",function(self) self:ClearFocus() end)
    return e
end
local function button(p,title,x,y,fn)
    local b=K.Button(p,L[title],138,27,"ghost",fn)
    b:SetPoint("TOPLEFT",x,y)
    return b
end
ns.RegisterPage({key="teamsettings",title="Raid teams",build=function(p)
    local name=edit(p,"New team",8,-12,235)
    p.method=1
    local choices={"roll","softres","epgp","council","gdkp","dkp"}
    local method=button(p,"Loot method",260,-34,function(self)
        p.method=p.method%#choices+1
        self:SetLabel(choices[p.method]:upper())
    end)
    method:SetLabel(choices[1]:upper())
    button(p,"Create",412,-34,function()
        if T.Create(name:GetText(),choices[p.method]) then name:SetText("") ns.RefreshPage("teamsettings") end
    end)
    p.selection=caption(p,"Selected team",8,-86)
    button(p,"Switch team",8,-113,function()
        if not canSwitch() then ns.print(L["Finish the current loot or EPGP session before switching teams."]) return end
        local rows=T.List()
        if #rows==0 then return end
        local selected=1
        for i,line in ipairs(rows) do if line.id==ns.db.settings.team then selected=i%#rows+1 break end end
        ns.db.settings.team=rows[selected].id
        ns.RefreshPage("teamsettings")
    end)
end,refresh=function(p)
    local rec=T.Selected()
    p.selection:SetText(L["Selected team"] .. "  " .. (rec and (rec.title .. " · " .. rec.method:upper()) or "—"))
end})
ns.RegisterPage({key="dkp",title="DKP",build=function(p)
    p.summary=caption(p,"My DKP",8,-12)
    p.round=caption(p,"No active auction",8,-47)
    local name=edit(p,"Player",8,-96,175)
    local amount=edit(p,"DKP",198,-96,100)
    local reason=edit(p,"Reason",318,-96,255)
    button(p,"Adjust points",8,-154,function()
        local rec=T.Selected()
        if rec then T.Adjust(rec.id,name:GetText(),amount:GetText(),reason:GetText()) ns.RefreshPage("dkp") end
    end)
    local item=edit(p,"Item link",8,-205,235)
    local min=edit(p,"Starting bid",265,-205,85)
    local step=edit(p,"Increment",374,-205,85)
    local duration=edit(p,"Seconds",484,-205,85)
    min:SetText("10") step:SetText("5") duration:SetText("30")
    button(p,"Start auction",8,-266,function()
        local rec=T.Selected()
        if rec and T.Start(rec.id,item:GetText(),min:GetText(),step:GetText(),duration:GetText()) then
            ns.SendChat(L["DKP auction: use !need, !offspec, !transmog or !pass, then !bid amount."],"RAID")
        end
        ns.RefreshPage("dkp")
    end)
    for i, action in ipairs({{"Close bidding",T.Finish},{"Confirm delivery",T.ConfirmDelivery},{"Cancel",T.Cancel}}) do
        button(p,action[1],8+(i-1)*151,-308,function()
            local rec=T.Selected()
            if rec then action[2](rec.id) end
            ns.RefreshPage("dkp")
        end)
    end
    caption(p,"Confirm delivery after handing the item to the winner in WoW.",8,-355)
    p.history=caption(p,"DKP history",8,-390)
end,refresh=function(p)
    local rec=T.Selected()
    p.summary:SetText(L["My DKP"] .. "  " .. (rec and (rec.title .. " · " .. T.Balance(rec.id,ns.me())) or "—"))
    local rows=rec and Store.List("dkp",function(line)
        return line.team==rec.id and (T.CanManage(rec.id) or ns.isMe(line.who))
    end) or {}
    table.sort(rows,function(a,b) return (a.u or 0)>(b.u or 0) end)
    local history={L["DKP history"]}
    for index=1,math.min(4,#rows) do
        local line=rows[index]
        history[#history+1]=("%s  %+d  %s"):format(ns.displayName(line.who),line.amount,line.reason or "")
    end
    p.history:SetText(table.concat(history,"\n"))
    local r=rec and rounds()[rec.id]
    local bid=r and best(r)
    p.round:SetText(r and (r.item .. "  ·  " .. (r.winner or bid and bid.who or "—") .. "  ·  " ..
        tostring(r.price or bid and bid.amount or r.min) .. " DKP") or L["No active auction"])
end})

ns.Officer = {}
function ns.Officer.Attendance(name,days,team)
    if not name then return nil,0,0 end
    local since=ns.now()-(days or 28)*86400
    local present,total=0,0
    local key="," .. ns.Alts.Main(name) .. ","
    for _,row in ipairs(ns.Store.List("attend",function(r) return r.ts>=since and (not team or team==r.team) end)) do
        total=total+1
        if ("," .. row.n .. ","):find(key,1,true) then present=present+1 end
    end
    return total>0 and present/total or nil,present,total
end
ns.On("ENCOUNTER_END",function(_,boss,_,_,success)
    if ns.safe(success)~=1 or not ns.Group.IsInRaid() or not ns.Group.IsLeader() or not ns.Admin.CanManage() then return end
    local inInstance,kind=ns.Group.InInstance()
    if not inInstance or kind~="raid" then return end
    local team=ns.Teams.Selected()
    local instance=ns.Group.Instance()
    local name=instance and instance.name or "?"
    local day=date("%Y-%m-%d")
    local id="att-" .. ns.hash((team and team.id or ns.me()).."@"..day.."@"..name)
    local old=ns.Store.Get("attend",id)
    local set,list={},{}
    if old and old.n then for member in old.n:gmatch("[^,]+") do set[member]=true end end
    for _,member in ipairs(ns.Group.Members()) do if member.online then set[member.name]=true end end
    for member in pairs(set) do list[#list+1]=member end
    table.sort(list)
    ns.Store.Put("attend",{id=id,team=team and team.id,n=table.concat(list,","),ts=ns.now(),b=(old and old.b or 0)+1,last=ns.safe(boss)})
end)
