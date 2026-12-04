-- Window, navigation and artwork adapted from VPS Hub 2.4.0-beta.20 / OASIS (GPL-2.0).
local _, ns = ...
local K, L = ns.K, ns.L
local pages, categories, current, main = {}, {}, nil, nil
local C = K.C
local muted, gold, green = C.muted, C.amber, C.mint
local background, panel, inset = C.bg, C.panel, C.field
local W, H, SIDEBAR = 1014, 700, 214
local sidebar = {
    {"home","Home","home",{"home"}},
    {"events","Events","polls",{"raid","raidlead","raidtime"}},
    {"teams","Teams","groups",{"teamsettings","kader"}},
    {"prep","Preparation","checklist",{"raidprep","raidprepteam","buffs","raidcheck","lockouts"}},
    {"strategy","Strategies","map",{"tactics","raidboard"}},
    {"loot","Loot","trade",{"loot","softres","lootrules","dkp"}},
    {"reports","Reports","chronicle",{"wipes"}},
    {"settings","Settings","settings",{"settings"}},
}
local adminSection={"admin","Raid Administration","raid",{"adminstaff","adminteams","adminpermissions","admingeneral","adminaudit"}}
for _, key in ipairs(adminSection[4]) do categories[key]=adminSection end
ns.ICONS = {}
for _, section in ipairs(sidebar) do
    ns.ICONS[section[1]] = ns.MEDIA .. "icons\\" .. section[3]
    for _, key in ipairs(section[4]) do categories[key] = section end
end
ns.ICONS.trade = ns.MEDIA .. "icons\\stats"
function ns.RegisterPage(def) pages[def.key] = def end
function ns.CurrentPage() return current end
function ns.MainFrame() return main end
function ns.MainShown() return main and main:IsShown() end
local function run(def, callback)
    if not callback then return end
    local ok, err = pcall(callback, def.frame)
    if not ok then
        ns.err(def.key, err)
        return false
    end
    return true
end
function ns.RefreshPage(key)
    if key ~= current or not ns.MainShown() then return end
    ns.Debounce("refresh:" .. key, .03, function()
        if current == key and ns.MainShown() then run(pages[key], pages[key].refresh) end
    end)
end

local function label(parent, text, size, color, x, y)
    local f = K.Text(parent, size, color)
    f:SetPoint("TOPLEFT", x, -y)
    f:SetText(text)
    return f
end

local function tile(parent, x, y, height, color)
    local f = CreateFrame("Frame", nil, parent)
    f:SetPoint("TOPLEFT", x, -y)
    f:SetPoint("TOPRIGHT", -x, -y)
    f:SetHeight(height)
    K.Fill(f, color or panel)
    K.ApplySkin(f, "panel", color or panel, C.line)
    return f
end

local function buildHome(p)
    local ev = tile(p, 0, 0, 260)
    label(ev, L["Next raid"], 15, gold, 12, 12)
    local art = ev:CreateTexture(nil, "ARTWORK")
    art:SetSize(74, 94)
    art:SetPoint("TOPLEFT", 12, -42)
    p.art = art
    p.title = label(ev, "", 17, K.C.text, 96, 44)
    p.team = label(ev, "", 13, gold, 96, 70)
    p.when = label(ev, "", 14, muted, 96, 91)
    p.signup = label(ev, "", 13, green, 96, 114)
    local bar = CreateFrame("StatusBar", nil, ev)
    bar:SetPoint("TOPLEFT", 12, -145)
    bar:SetPoint("TOPRIGHT", -12, -145)
    bar:SetHeight(7)
    K.Fill(bar, background)
    bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    bar:SetStatusBarColor(unpack(green))
    bar:SetMinMaxValues(0, 1)
    p.bar = bar
    p.count = label(ev, "", 13, muted, 12, 159)
    p.percent = K.Text(ev, 13, muted)
    p.percent:SetPoint("TOPRIGHT", -12, -159)
    p.roles = {}
    local left = tile(ev, 12, 183, 63, inset)
    for i, role in ipairs({"tank","heal","dps"}) do
        local f = K.Text(left, 15, ns.Profile.ROLE_COLORS[role])
        local side = ({"LEFT","CENTER","RIGHT"})[i]
        f:SetPoint(side, left, side, i == 1 and 28 or i == 3 and -28 or 0, 0)
        p.roles[role] = f
    end
    p.openEvent = K.Button(ev, L["Open event"], 94, 23, "ghost", function()
        if p.event then ns.ShowPage("raid") ns.Raid.OpenEvent(p.event.id) end
    end)
    p.openEvent:SetPoint("TOPRIGHT", -12, -12)
    local metrics = tile(p, 0, 268, 107)
    p.pointsLabel = label(metrics, "", 13, muted, 12, 10)
    p.points = label(metrics, "", 31, gold, 12, 34)
    p.pointsTeam = label(metrics, "", 13, muted, 12, 81)
    p.att = K.Text(metrics, 31, green)
    p.att:SetPoint("CENTER", metrics, "CENTER", 90, 0)
    local att = K.Text(metrics, 13, muted)
    att:SetPoint("BOTTOM", p.att, "TOP", 0, 6)
    att:SetText(L["Attendance"])
    local period = K.Text(metrics, 13, muted)
    period:SetPoint("TOP", p.att, "BOTTOM", 0, -6)
    period:SetText(L["Last 4 weeks"])
    local prep = tile(p, 0, 383, 113)
    label(prep, L["Raid preparation"], 14, gold, 12, 10)
    p.durability = label(prep, "", 13, muted, 12, 35)
    local prepButton = K.Button(prep, L["Consumables"], 125, 22, "ghost", function() ns.ShowPage("raidprep") end)
    prepButton:SetPoint("TOPLEFT", 8, -54)
    local reserve = K.Button(prep, L["Reservations"], 125, 22, "ghost", function() ns.ShowPage("softres") end)
    reserve:SetPoint("TOPLEFT", 8, -80)
end

local function refreshHome(p)
    local ev, signup = ns.Raid.NextMine()
    if not ev then
        for _, candidate in ipairs(ns.Raid.Events()) do
            if candidate.ts >= ns.now() then ev = candidate break end
        end
        signup = ev and ns.Raid.MySignup(ev.id)
    end
    p.event = ev
    local instance = ev and ns.Dungeons.Match(ev.inst ~= "" and ev.inst or ev.title)
    p.art:SetTexture(instance and instance.icon or ns.MEDIA .. "icons\\raid")
    p.art:SetShown(ev ~= nil)
    p.title:SetText(ev and ev.title or L["No upcoming raids"])
    local team = ev and ev.team and ns.Store.Get("raidteams",ev.team)
    p.team:SetText(team and team.title or ev and ev.inst or "")
    p.when:SetText(ev and ns.fmtWhen(ev.ts) or "")
    p.signup:SetText(ev and L[({yes="Confirmed",maybe="Tentative",no="Unavailable"})[signup and signup.status] or "Not signed up"] or "")
    p.openEvent:SetShown(ev ~= nil)
    local counts, n = {tank=0,heal=0,dps=0}, 0
    for _, s in ipairs(ev and ns.Raid.Signups(ev.id) or {}) do
        if s.status == "yes" then
            n = n + 1
            if counts[s.role] then counts[s.role] = counts[s.role] + 1 end
        end
    end
    local cap = ev and ev.max or 0
    local ratio = cap > 0 and n / cap or 0
    p.bar:SetValue(math.min(1,ratio))
    p.count:SetText(ev and ("%d/%d %s"):format(n,cap,L["confirmed"]) or "")
    p.percent:SetText(ev and ("%d %%"):format(math.floor(ratio*100+.5)) or "")
    for role, f in pairs(p.roles) do f:SetText(ns.Profile.RoleIcon(role) .. "  " .. counts[role]) end
    p.pointsLabel:SetText(L["My DKP"])
    p.points:SetText(team and tostring(ns.Teams.Balance(team.id,ns.me())) or "—")
    p.pointsTeam:SetText(team and team.title or "")
    local rate = ns.Officer and ns.Officer.Attendance(ns.me(),28,team and team.id)
    p.att:SetText(rate and ("%d %%"):format(math.floor(rate*100+.5)) or "—")
    local durability = ns.Raid.PrepSummary().dura
    p.durability:SetText(L["Durability"] .. "  " .. (durability and (math.floor(durability*100+.5) .. " %") or "—"))
end
ns.RegisterPage({key="home",title="Raid overview",build=buildHome,refresh=refreshHome})

local function buildWindow()
    main = CreateFrame("Frame", "VPSRaidWindow", UIParent)
    main:SetSize(W, H)
    local pos = ns.db.settings.mainPos
    if pos and pos[1] and pos[2] then
        main:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
    else
        main:SetPoint("CENTER")
    end
    main:SetFrameStrata("HIGH")
    main:SetToplevel(true)
    main:SetMovable(true)
    main:SetClampedToScreen(true)
    main:EnableMouse(true)
    ns.EscClose("VPSRaidWindow")
    main.bgTex = K.Fill(main, C.bg)
    -- 0.5.600: surface only right of the sidebar (it has its own surface) -> needs only the right corner masks
    main.bgTex:ClearAllPoints()
    main.bgTex:SetPoint("TOPLEFT", main, "TOPLEFT", SIDEBAR, 0)
    main.bgTex:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", 0, 0)
    K.Border(main, C.line)
    -- 0.6.128: ember graphic in the content area on the right, like the left in the accent color (grayscale mask + ADD), plus
    -- the fine dot grid; corners rounded on the right. Guild module only.
    if ns.ART then
        local art = main:CreateTexture(nil, "ARTWORK", nil, -8)
        art:SetPoint("TOPLEFT", main, "TOPLEFT", SIDEBAR, 0)
        art:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", 0, 0)
        -- 0.6.146: rock image with ember cracks instead of ember gradient - drawn normally, cropped to the aspect ratio
        -- of the content area (image 4:3)
        -- 0.6.154: two layers (Tools/split_glow.py) - rock in gray, on top only the ember in the chosen color
        art:SetTexture("Interface\\AddOns\\VPSRaid\\Media\\art\\content_bg_base")
        local artGlow = main:CreateTexture(nil, "ARTWORK", nil, -8)
        artGlow:SetAllPoints(art)
        artGlow:SetTexture("Interface\\AddOns\\VPSRaid\\Media\\art\\content_bg_glow")
        artGlow:SetBlendMode("ADD")
        local function fitArt()
            local w, h = art:GetWidth() or 0, art:GetHeight() or 0
            if w <= 0 or h <= 0 then return end
            local r = (w / h) / (4 / 3)
            for _, t in ipairs({ art, artGlow }) do
                if r < 1 then pcall(t.SetTexCoord, t, (1 - r) / 2, 1 - (1 - r) / 2, 0, 1)
                else pcall(t.SetTexCoord, t, 0, 1, (1 - 1 / r) / 2, 1 - (1 - 1 / r) / 2) end
            end
        end
        if K.RoundMask then
            pcall(K.RoundMask, art, main, 12, { "tr", "br" })
            pcall(K.RoundMask, artGlow, main, 12, { "tr", "br" })
        end
        main.contentGlow = artGlow
        main.contentArt = art
        art.vpsHubBgNoAlpha = true   -- 0.6.230: tint() handles opacity itself (40 % base value), brightness via BgImg
        if K.BgImg then K.BgImg(art) end
        -- 0.6.147: vignette over the image - darker towards the edges, content in the middle stays calm
        local vig = main:CreateTexture(nil, "ARTWORK", nil, -7)
        vig:SetAllPoints(art)
        vig:SetTexture(ns.MEDIA .. "vignette")
        vig:SetVertexColor(1, 1, 1, 0.9)
        if K.RoundMask then pcall(K.RoundMask, vig, main, 12, { "tr", "br" }) end
        main.contentVig = vig
        local dots = main:CreateTexture(nil, "ARTWORK", nil, -6)
        dots:SetPoint("TOPLEFT", main, "TOPLEFT", SIDEBAR + 4, -4)
        dots:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -4, 4)
        dots:SetTexture(ns.MEDIA .. "dotgrid", "REPEAT", "REPEAT")
        dots:SetVertexColor(1, 1, 1, 0.035)
        local function fitDots()
            local w, h = dots:GetWidth() or 0, dots:GetHeight() or 0
            if w > 0 and h > 0 then dots:SetTexCoord(0, w / 8, 0, h / 8) end   -- 0.6.143: as fine as on the left (K.DotGrid)
        end
        main:HookScript("OnSizeChanged", function() fitDots() fitArt() end)
        fitDots()
        -- 0.6.131: the dashboard has its own background image - no ember and no grid there
        function main.UpdateContentArt()
            local home = ns.CurrentPage and ns.CurrentPage() == "home"
            art:SetShown(not home)
            artGlow:SetShown(not home)
            vig:SetShown(false)   -- 0.6.231: vignette off
            dots:SetShown(not home)
        end
        local last, acc = nil, 0
        local function tint()
            local gh = ns.db and ns.db.settings.glowColor
            local ac = (gh and gh ~= "" and K.FromHex(gh)) or C.accent or { 1, 0.2, 0.2 }   -- 0.6.136: own background color
            local key = ac[1] .. ":" .. ac[2] .. ":" .. ac[3]
            local bv = K.BgBright and K.BgBright() or 1
            local lv = K.BgLight and K.BgLight() or 1
            key = key .. ":" .. bv .. ":" .. lv .. ":" .. tostring(C.accent and C.accent[1]) .. tostring(C.accent and C.accent[2]) .. tostring(C.accent and C.accent[3])
            if key == last then return end
            last = key
            -- 0.6.154: only the ember takes the color, the rock stays gray (40 % as before)
            -- 0.6.227: brightness (bgBright): rock stronger, vignette weaker
            art:SetVertexColor(1, 1, 1, 0.40 * bv)
            vig:Hide()   -- 0.6.231: vignette on the right removed entirely (requested)
            artGlow:SetVertexColor(ac[1], ac[2], ac[3], 1)   -- 0.6.158: strength via SetAlpha (default 0.8 = as before)
        end
        tint()
        main:HookScript("OnUpdate", function(_, el)
            acc = acc + (el or 0)
            if acc < 0.5 then return end
            acc = 0
            tint()
            main.UpdateContentArt()
            if not main.dotsFit then main.dotsFit = true fitDots() fitArt() end
        end)
    end


    -- sidebar
    local side = CreateFrame("Frame", nil, main)
    side:SetPoint("TOPLEFT", 1, -1)
    side:SetPoint("BOTTOMLEFT", 1, 1)
    side:SetWidth(SIDEBAR)
    main.sideTex = K.Fill(side, C.side)
    -- 0.6.126: ember graphic behind the bar in the user's accent color (guild module only).
    -- The file is a grayscale mask (ember bright, ground black); "ADD" + accent color = ember in any color,
    -- the black part doesn't change the bar. Color changes in the settings apply immediately.
    if ns.ART then
        side.art = side:CreateTexture(nil, "ARTWORK", nil, -8)
        if K.BgImg then K.BgImg(side.art, "L") end   -- 0.6.227: brightness adjustable
        side.art:SetAllPoints()
        -- 0.6.148: slate image with fine ember veins instead of ember mask (drawn normally, aspect ratio fits almost exactly)
        -- 0.6.154: two layers like on the right - slate in gray, on top only the ember veins in the chosen color
        side.art:SetTexture("Interface\\AddOns\\VPSRaid\\Media\\art\\sidebar_bg_base")
        side.glow = side:CreateTexture(nil, "ARTWORK", nil, -8)
        side.glow:SetAllPoints(side.art)
        side.glow:SetTexture("Interface\\AddOns\\VPSRaid\\Media\\art\\sidebar_bg_glow")
        side.glow:SetBlendMode("ADD")
        -- 0.6.157: soft light glow in the chosen color, falls into the bar from above and fades downward
        side.wash = side:CreateTexture(nil, "ARTWORK", nil, -7)
        -- 0.6.237: color gradient over the whole bar - colored at the top, fading out downward
        side.wash:SetAllPoints(side.art)
        -- 0.6.149: fitted like on the right instead of stretched (image 668:2000, center-cropped)
        local function fitSide()
            local w, h = side.art:GetWidth() or 0, side.art:GetHeight() or 0
            if w <= 0 or h <= 0 then return end
            local r = (w / h) / (668 / 2000)
            for _, t in ipairs({ side.art, side.glow }) do
                if r < 1 then pcall(t.SetTexCoord, t, (1 - r) / 2, 1 - (1 - r) / 2, 0, 1)
                else pcall(t.SetTexCoord, t, 0, 1, (1 - 1 / r) / 2, 1 - (1 - 1 / r) / 2) end
            end
        end
        side:HookScript("OnSizeChanged", fitSide)
        fitSide()
        if K.RoundMask then
            pcall(K.RoundMask, side.art, main, 12, { "tl", "bl" })
            pcall(K.RoundMask, side.glow, main, 12, { "tl", "bl" })
            pcall(K.RoundMask, side.wash, main, 12, { "tl", "bl" })
        end
        local last
        local function tint()
            -- 0.6.159: left like right - own color (glowColorSide), accent color if none chosen
            local gh = ns.db and ns.db.settings.glowColorSide
            local ac = (gh and gh ~= "" and K.FromHex(gh)) or C.accent or { 1, 0.2, 0.2 }
            local key = ac[1] .. ":" .. ac[2] .. ":" .. ac[3] .. ":" .. tostring(ns.db and ns.db.settings.duoSide)
            if key == last then return end
            last = key
            -- 0.6.154: only the ember veins take the color, the slate stays gray
            -- 0.6.159: "Left bar" (duoSide) tints the slate itself - the image covers the bar surface
            local sh = ns.db and ns.db.settings.duoSide
            local sc = sh and sh ~= "" and K.FromHex(sh)
            if sc then
                local m = math.max(sc[1], sc[2], sc[3], 0.01)
                side.art:SetVertexColor(sc[1] / m, sc[2] / m, sc[3] / m, 1)
            else
                side.art:SetVertexColor(1, 1, 1, 1)
            end
            side.glow:SetVertexColor(ac[1], ac[2], ac[3], 1)
            -- 0.6.237: color gradient in the color "Background left" (otherwise accent color), independent of the ember
            if not K.Gradient(side.wash, "VERTICAL", { ac[1], ac[2], ac[3], 0 }, { ac[1], ac[2], ac[3], 0.11 }) then   -- 0.6.255: halb so stark
                side.wash:SetColorTexture(ac[1], ac[2], ac[3], 0.04)
            end
            side.wash:Show()
        end
        tint()
        if K.DotGrid then side.dots = K.DotGrid(side, 0.045, 4) end
        -- 0.6.158: ember strength left/right (glowStrengthL/R, 0..2) and "Ember breathes" (glowBreath) - each image
        -- once, after that only SetAlpha; when breathing the ember pulses slowly up and down over 5 s
        local gt = 0
        main:HookScript("OnUpdate", function(_, el)
            local st = ns.db and ns.db.settings
            if not st then return end
            local b = 1
            if st.glowBreath then
                gt = (gt + (el or 0)) % 5
                b = 0.55 + 0.45 * (0.5 - 0.5 * math.cos(gt / 5 * math.pi * 2))
            end
            local sl, sr = tonumber(st.glowStrengthL) or 0, tonumber(st.glowStrengthR) or 1   -- 0.6.161: left default 0 (off)
            if side.glow then side.glow:SetAlpha(math.min(1, sl * b)) end
            if main.contentGlow then main.contentGlow:SetAlpha(math.min(1, sr * b * 0.8)) end
        end)
        local acc = 0
        side:HookScript("OnUpdate", function(_, el)
            acc = acc + (el or 0)
            if acc < 0.5 then return end
            acc = 0
            tint()
        end)
    end
    main.side = side
    if K.SkinWindow then pcall(K.SkinWindow, main) end     -- design: real border/sidebar
    if K.StyleWindow then pcall(K.StyleWindow, main) end   -- design: gradient + border color
    -- 0.6.165: decorative border with shimmer - shared with the start window (K.FrameLines in Kit.lua)
    -- 0.6.168: only AFTER the design - take the corner radius from the design (round = 14, otherwise two arcs lay
    -- side by side), pull back the gray design edge; square/metal designs without arcs
    do
        local sk = main.skinDef
        main.frameLines = K.FrameLines(main, (sk and sk.r) or 12)
        main.frameShimmer = main.frameLines.shimmer
        if sk and sk.line ~= "round_line" then for _, t in ipairs(main.frameLines.corners) do t:Hide() end end
        if main.lineFrame then main.lineFrame:SetAlpha(0.35) end
        -- 0.6.186: with guild module image border outside around the window - decorative lines and gray edge then off
        if ns.ART and K.ImageFrame then
            local ok, f = pcall(K.ImageFrame, main, 0.3)
            if ok and f then
                main.imageFrame = f
                K.ApplyFrameStyle(main)   -- 0.6.192: can be turned off (Settings > Details)
            end
        end
    end
    if ns.ApplyWindowAlpha then ns.ApplyWindowAlpha(main) end
    local sep = side:CreateTexture(nil, "ARTWORK")
    sep:SetColorTexture(C.line[1], C.line[2], C.line[3], 1)
    sep:SetPoint("TOPRIGHT")
    sep:SetPoint("BOTTOMRIGHT")
    sep:SetWidth(1)
    if K.Skin and K.Skin("noRules") then sep:Hide() end   -- design with its own border separates bar and content itself


    local logo = side:CreateTexture(nil, "ARTWORK")
    logo:SetSize(SIDEBAR - 20, SIDEBAR - 20)
    logo:SetPoint("TOP", side, "TOP", 0, -10)
    logo:SetTexture(ns.MEDIA .. "raid-emblem")
    main.guild = K.Text(side, 12, C.muted, "CENTER")
    main.guild:SetPoint("TOPLEFT", logo, "BOTTOMLEFT", 0, -3)
    main.guild:SetPoint("TOPRIGHT", logo, "BOTTOMRIGHT", 0, -3)
    main.guild:SetWordWrap(false)
    local sep = K.Divider(side)
    sep:SetPoint("TOPLEFT", 18, -229)
    sep:SetPoint("TOPRIGHT", -18, -229)

    main.nav = {}
    for i, section in ipairs(sidebar) do
        local b = CreateFrame("Button", nil, side)
        b:SetSize(SIDEBAR - 16, 27)
        b:SetPoint("TOPLEFT", 8, -241 - (i - 1) * 32)
        b.bg = K.Fill(b, C.raised)
        b.bar = b:CreateTexture(nil, "ARTWORK")
        b.bar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
        b.bar:SetPoint("TOPLEFT")
        b.bar:SetPoint("BOTTOMLEFT")
        b.bar:SetWidth(2)
        b.icon = K.Glyph(b, 18, ns.MEDIA .. "icons\\" .. (section[3] == "trade" and "stats" or section[3]))
        b.icon:SetPoint("LEFT", 10, 0)
        b.label = K.Text(b, 13, C.muted)
        b.label:SetPoint("LEFT", b.icon, "RIGHT", 9, 0)
        b.label:SetText(L[section[2]])
        b.hl = b:CreateTexture(nil, "HIGHLIGHT")
        b.hl:SetAllPoints()
        b.hl:SetColorTexture(1, 1, 1, 0.035)
        function b:SetActive(on)
            self.isActive = on
            local pill = K.Skin and K.Skin("navPill")   -- design with pill navigation: provides the color
            if pill then
                -- active entry as a colored pill with black text
                if not self.lp then
                    local PM = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
                    local h = self:GetHeight()
                    self.lp = {}
                    for _, k in ipairs({ "l", "r", "m" }) do
                        local t = self:CreateTexture(nil, "BACKGROUND", nil, 2)
                        if k == "m" then t:SetColorTexture(1, 1, 1, 1) else t:SetTexture(PM) t:SetSize(h, h) end
                        self.lp[k] = t
                    end
                    self.lp.l:SetPoint("LEFT") self.lp.r:SetPoint("RIGHT")
                    self.lp.m:SetPoint("TOPLEFT", h / 2, 0) self.lp.m:SetPoint("BOTTOMRIGHT", -h / 2, 0)
                end
                local o = pill()
                self.lp.l:SetVertexColor(o[1], o[2], o[3], 1) self.lp.r:SetVertexColor(o[1], o[2], o[3], 1)
                self.lp.m:SetColorTexture(o[1], o[2], o[3], 1)
                for _, t in pairs(self.lp) do t:SetShown(on) end
                self.bg:SetShown(not self.skinned)
                self.bar:Hide()
                local c = on and { 0, 0, 0 } or (self.tint or C.muted)
                self.label:SetTextColor(c[1], c[2], c[3])
                self.icon:SetVertexColor(c[1], c[2], c[3])
                return
            end
            -- 0.6.202: active entry with gradient in the accent color (strong on the left, fading out to the right), fine edge top/
            -- bottom that also fades out, and a bright bar on the left - like a glowing plate
            if not self.act then
                local a = {}
                a.fill = self:CreateTexture(nil, "BACKGROUND", nil, 2) a.fill:SetAllPoints()
                a.top = self:CreateTexture(nil, "ARTWORK", nil, 1) a.top:SetPoint("TOPLEFT") a.top:SetPoint("TOPRIGHT") a.top:SetHeight(1)
                a.bot = self:CreateTexture(nil, "ARTWORK", nil, 1) a.bot:SetPoint("BOTTOMLEFT") a.bot:SetPoint("BOTTOMRIGHT") a.bot:SetHeight(1)
                a.rgt = self:CreateTexture(nil, "ARTWORK", nil, 1) a.rgt:SetPoint("TOPRIGHT") a.rgt:SetPoint("BOTTOMRIGHT") a.rgt:SetWidth(1)
                a.glow = self:CreateTexture(nil, "BACKGROUND", nil, 3)
                a.glow:SetTexture(ns.MEDIA .. "softglow") a.glow:SetBlendMode("ADD")
                a.glow:SetPoint("CENTER", self.icon, "CENTER") a.glow:SetSize(46, 34)
                self.act = a
            end
            local ac = C.accent
            local a = self.act
            K.Gradient(a.fill, "HORIZONTAL", { ac[1] * 0.55, ac[2] * 0.55, ac[3] * 0.55, 0.75 }, { ac[1] * 0.15, ac[2] * 0.15, ac[3] * 0.15, 0.25 })
            K.Gradient(a.top, "HORIZONTAL", { ac[1], ac[2], ac[3], 0.9 }, { ac[1], ac[2], ac[3], 0.15 })
            K.Gradient(a.bot, "HORIZONTAL", { ac[1], ac[2], ac[3], 0.7 }, { ac[1], ac[2], ac[3], 0.1 })
            a.rgt:SetColorTexture(ac[1], ac[2], ac[3], 0.15)
            a.glow:SetVertexColor(ac[1], ac[2], ac[3])
            a.glow:SetAlpha(0.45)
            for _, t in pairs(a) do t:SetShown(on) end
            self.bg:SetShown(not self.skinned)
            self.bar:SetShown(on)
            -- 0.6.609: entries of an add-on group carry a light tint of the add-on's color (self.tint, set by LayoutNav)
            local c = on and C.text or (self.tint or C.muted)
            self.label:SetTextColor(c[1], c[2], c[3])
            if on then self.icon:SetVertexColor(C.accent[1], C.accent[2], C.accent[3]) else self.icon:SetVertexColor(unpack(self.tint or C.muted)) end
        end
        b.style = "ghost"
        K.Border(b, C.line)
        if K.SkinButton then K.SkinButton(b, C.raised) end
        b:SetActive(false)

        b:SetScript("OnClick", function() ns.ShowPage(section[4][1]) end)
        main.nav[i] = b
    end
    local head = CreateFrame("Frame", nil, main)
    head:SetPoint("TOPLEFT", SIDEBAR + 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(70)
    head:EnableMouse(true)
    head:RegisterForDrag("LeftButton")
    head:SetScript("OnDragStart", function() if not ns.db.settings.lockWindow then main:StartMoving() end end)
    main.dragHead = head   -- 0.6.190: grip strips on the image frame use the same scripts (lock, save position)
    head:SetScript("OnDragStop", function()
        main:StopMovingOrSizing()
        -- remember position (also across /reload and restart)
        local l, t = main:GetLeft(), main:GetTop()
        if l and t then ns.db.settings.mainPos = { math.floor(l + 0.5), math.floor(t + 0.5) } end
    end)
    main.icon = K.Glyph(head, 30, nil, C.accent)
    main.icon:SetPoint("LEFT", 24, 0)
    main.title = K.Title(head, 18, C.text)
    main.title:SetPoint("LEFT", main.icon, "RIGHT", 12, 0)
    main.sub = K.Text(head, 12, C.muted)
    -- 0.6.327: title and subtitle on one line
    main.sub:SetPoint("LEFT", main.title, "RIGHT", 14, -1)
    main.sub:SetWordWrap(false)
    main.sub:SetPoint("RIGHT", head, "RIGHT", -96, 0)
    local hl = K.Divider(head)
    hl:SetPoint("BOTTOMLEFT", 24, 0)
    hl:SetPoint("BOTTOMRIGHT", -24, 0)
    if K.Skin and K.Skin("noRules") then hl:Hide() end   -- design with its own border: its bar instead of a line


    local close = K.CloseButton(head, function() main:Hide() end, function() return L["Close"] end, true)
    close:SetPoint("RIGHT", -12, 0)
    local version = K.Text(head, 11, C.muted)
    version:SetPoint("RIGHT", close, "LEFT", -8, 0)
    version:SetText(ns.version)
    local adminButton = K.Button(head, "", 28, 26, "ghost", function()
        GameTooltip:Hide()
        ns.ShowPage("adminstaff")
    end)
    local crown = K.Glyph(adminButton, 17, ns.MEDIA .. "icons\\admin", C.amber)
    crown:SetPoint("CENTER")
    adminButton:HookScript("OnEnter", function(self)
        K.ShowTip(self, L["Raid Administration"])
    end)
    adminButton:HookScript("OnLeave", function() GameTooltip:Hide() end)
    adminButton:SetPoint("RIGHT", version, "LEFT", -8, 0)
    main.adminButton = adminButton

    main.segments = {}
    main.content = CreateFrame("Frame", nil, main)
    main.content:SetPoint("BOTTOMRIGHT", -24, 18)
end

function ns.ShowPage(key)
    if not ns.loggedIn then return false end
    key = key or "home"
    local def, section = pages[key], categories[key]
    if not def or not section then return false end
    if section==adminSection and not ns.Admin.CanManage() then return false end
    if not main then buildWindow() end
    if current and pages[current].frame then pages[current].frame:Hide() end
    current = key
    main.adminButton:SetShown(ns.Admin.CanManage())
    main.guild:SetText(GetGuildInfo("player") or "")
    main.title:SetText(K.Upper(L[key == "home" and "Raid overview" or section[2]]))
    main.icon:SetTexture(ns.MEDIA .. "icons\\" .. (section[3] == "trade" and "stats" or section[3]))
    if main.UpdateContentArt then main.UpdateContentArt() end
    for i, button in ipairs(main.nav) do button:SetActive(sidebar[i] == section) end
    for _, strip in pairs(main.segments) do strip:Hide() end
    local hasTabs = #section[4] > 1
    if hasTabs then
        local strip = main.segments[section]
        if not strip then
            local items = {}
            for _, pageKey in ipairs(section[4]) do
                items[#items + 1] = { key = pageKey, text = L[pages[pageKey].title] }
            end
            strip = K.Segments(main, items, ns.ShowPage)
            strip:SetPoint("TOPLEFT", SIDEBAR + 25, -78)
            main.segments[section] = strip
        end
        strip:Show()
        strip:Fit(W - SIDEBAR - 49)
        strip:Select(key, false)
    end
    main.content:SetPoint("TOPLEFT", SIDEBAR + 25, hasTabs and -115 or -86)
    main:Show()
    if not def.frame then
        def.frame = CreateFrame("Frame",nil,main.content)
        def.frame:SetAllPoints()
        if run(def,def.build) == false then def.frame:Hide() return false end
    end
    def.frame:Show()
    run(def,def.refresh)
    return true
end
function ns.Toggle() if ns.MainShown() then main:Hide() else ns.ShowPage(current) end end
function ns.RebuildMain() if current and ns.MainShown() then ns.ShowPage(current) end end

local function refreshAuthority()
    if not ns.MainShown() then return end
    local allowed=ns.Admin.CanManage()
    main.adminButton:SetShown(allowed)
    if categories[current]==adminSection then
        if not allowed then ns.ShowPage("home") else ns.RefreshPage(current) end
    end
end
ns.Listen("ROSTER",refreshAuthority)
ns.Listen("STORE",function(collection)
    if collection=="raidroles" or collection=="raidteams" then refreshAuthority() end
end)
