-- Cadence Autoplayer v3 (real keybind presses) + serverhop auto-load toggle
-- Paste/run this in your executor.

local SRC = [==[
-- Cadence Autoplayer v3 (actual keybind presses, no preview mode)
local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")

local plr = Players.LocalPlayer
local pg = plr:WaitForChild("PlayerGui")

_G.__cadence_ap_version = (_G.__cadence_ap_version or 0) + 1
local VERSION = _G.__cadence_ap_version

pcall(function() if _G.__cadence_autoplay_ui then _G.__cadence_autoplay_ui:Destroy() end end)
pcall(function() local old = CoreGui:FindFirstChild("CadenceAutoplayUI") if old then old:Destroy() end end)
pcall(function() local old = pg:FindFirstChild("CadenceAutoplayUI") if old then old:Destroy() end end)

local function getGenEnv()
    local ok, env = pcall(function() return getgenv() end)
    if ok and type(env) == "table" then return env end
    return _G
end
local genv = getGenEnv()
genv.__cadence_ap = genv.__cadence_ap or _G.__cadence_ap or {}
local cfg = genv.__cadence_ap
_G.__cadence_ap = cfg

if cfg.enabled == nil then cfg.enabled = false end
if cfg.maxOffsetMs == nil then cfg.maxOffsetMs = 0 end
if cfg.missChance == nil then cfg.missChance = 0 end
if cfg.modeName == nil then cfg.modeName = "Perfect" end
if cfg.autoLoadOnTeleport == nil then cfg.autoLoadOnTeleport = true end

local state = { gameplay=nil, hooked=false, holding={}, planned=setmetatable({}, {__mode="k"}), rng=Random.new() }
local gcScanDone = false

local function getGameplayModule()
    if _G.__cadence_gameplay_mod and type(_G.__cadence_gameplay_mod.new) == "function" then return _G.__cadence_gameplay_mod end
    if gcScanDone or not getgc then return nil end
    -- One-time scan only (expensive). Never repeat it.
    gcScanDone = true
    local ok, res = pcall(function()
        for _,obj in ipairs(getgc(true)) do
            if type(obj)=="table" and type(rawget(obj,"new"))=="function" and type(rawget(obj,"autoplayLane"))=="function" and type(rawget(obj,"finishSong"))=="function" then
                return obj
            end
        end
        return nil
    end)
    if ok and res then
        _G.__cadence_gameplay_mod = res
        return res
    end
    return nil
end

local function hookGameplay()
    if state.hooked then return true end
    if _G.__cadence_ap_hooked_mod and _G.__cadence_ap_wrapped_new then
        pcall(function() _G.__cadence_ap_hooked_mod.new = _G.__cadence_ap_wrapped_new end)
        state.hooked = true
        return true
    end
    local mod = getGameplayModule()
    if not mod then return false end
    local orig = _G.__cadence_ap_orig_new or mod.new
    _G.__cadence_ap_orig_new = orig
    _G.__cadence_ap_hooked_mod = mod
    local wrapped = function(...)
        local inst = orig(...)
        _G.__cadence_gameplay = inst
        state.gameplay = inst
        state.holding = {}
        pcall(function() inst.autoplay = false end) -- never preview mode
        return inst
    end
    _G.__cadence_ap_wrapped_new = wrapped
    mod.new = wrapped
    state.hooked = true
    return true
end

local function findActiveGameplay()
    -- No getgc scan here (causes FPS hitch). Rely on hook + cached refs.
    local g = state.gameplay
    if g and type(g)=="table" and g.root and g.root.Parent then return g end
    g = _G.__cadence_gameplay
    if g and type(g)=="table" and g.root and g.root.Parent then state.gameplay=g return g end
    return nil
end

local function getLaneKeys(g)
    local keys = {}
    if type(g)=="table" and type(g.laneKeys)=="table" then
        for lane,kc in pairs(g.laneKeys) do if typeof(kc)=="EnumItem" then keys[lane]=kc end end
    end
    return keys
end

local function keyName(kc)
    if typeof(kc)~="EnumItem" then return "?" end
    local n=kc.Name
    local map={LeftBracket="[",RightBracket="]",Semicolon=";",Quote="'",Comma=",",Period=".",Slash="/",BackSlash="\\",Minus="-",Equals="="}
    return map[n] or n
end

local function sendKey(keyCode,isDown)
    if typeof(keyCode)~="EnumItem" then return false end
    return pcall(function() VIM:SendKeyEvent(isDown,keyCode,false,game) end)
end

local function releaseLane(g,lane)
    local h=state.holding[lane]; if not h then return end
    state.holding[lane]=nil
    local kc=h.key
    if not kc and g then kc=getLaneKeys(g)[lane] end
    if kc then sendKey(kc,false) end
end
local function releaseAllHeld(g)
    for lane,_ in pairs(state.holding) do releaseLane(g,lane) end
    state.holding={}
end

local function getPlan(note)
    local p=state.planned[note]; if p then return p end
    local miss = (state.rng:NextNumber(0,100) < (tonumber(cfg.missChance) or 0))
    local maxMs = math.max(0, tonumber(cfg.maxOffsetMs) or 0)
    local offset = (maxMs>0) and state.rng:NextNumber(-maxMs,maxMs) or 0
    local tailOffset = (maxMs>0) and state.rng:NextNumber(-math.min(maxMs,30), math.min(maxMs,30)) or 0
    p={headOffset=offset, tailOffset=tailOffset, willMiss=miss}
    state.planned[note]=p
    return p
end

local function nowPressMs(g)
    local ok,v = pcall(function()
        if type(g.pressTime)=="function" then return g:pressTime() end
        if type(g.hitTime)=="function" then return g:hitTime() end
        if type(g.gameTime)=="function" then return g:gameTime() end
        return nil
    end)
    if ok and type(v)=="number" then return v end
    return nil
end

local function canAct(g)
    if not cfg.enabled then return false end
    if not g or not g.root or not g.root.Parent then return false end
    if g.finished or g.paused or g.lagPaused then return false end
    if g.autoplay then pcall(function() g.autoplay=false end) end -- force off preview mode
    return true
end

-- UI
local gui = Instance.new("ScreenGui")
gui.Name="CadenceAutoplayUI"; gui.ResetOnSpawn=false; gui.IgnoreGuiInset=true; gui.ZIndexBehavior=Enum.ZIndexBehavior.Sibling
pcall(function() gui.Parent=CoreGui end); if not gui.Parent then gui.Parent=pg end
_G.__cadence_autoplay_ui = gui

local frame=Instance.new("Frame",gui)
frame.Size=UDim2.new(0,270,0,312); frame.Position=UDim2.new(1,-290,0,110)
frame.BackgroundColor3=Color3.fromRGB(20,20,26); frame.BackgroundTransparency=0.08; frame.BorderSizePixel=0
Instance.new("UICorner",frame).CornerRadius=UDim.new(0,10)
local stroke=Instance.new("UIStroke",frame); stroke.Color=Color3.fromRGB(255,120,180); stroke.Transparency=0.45; stroke.Thickness=1.2

local title=Instance.new("TextLabel",frame); title.BackgroundTransparency=1; title.Size=UDim2.new(1,-20,0,22); title.Position=UDim2.new(0,10,0,8)
title.Font=Enum.Font.GothamBold; title.TextSize=14; title.TextXAlignment=Enum.TextXAlignment.Left; title.TextColor3=Color3.fromRGB(255,235,245); title.Text="Cadence Autoplayer"

local sub=Instance.new("TextLabel",frame); sub.BackgroundTransparency=1; sub.Size=UDim2.new(1,-20,0,16); sub.Position=UDim2.new(0,10,0,28)
sub.Font=Enum.Font.Gotham; sub.TextSize=10; sub.TextXAlignment=Enum.TextXAlignment.Left; sub.TextColor3=Color3.fromRGB(180,170,185); sub.Text="Real keybind presses"

local toggleBtn=Instance.new("TextButton",frame); toggleBtn.Size=UDim2.new(1,-20,0,34); toggleBtn.Position=UDim2.new(0,10,0,50)
toggleBtn.BackgroundColor3=Color3.fromRGB(45,45,55); toggleBtn.BorderSizePixel=0; toggleBtn.AutoButtonColor=false; toggleBtn.Font=Enum.Font.GothamBold; toggleBtn.TextSize=13; toggleBtn.TextColor3=Color3.fromRGB(255,255,255); toggleBtn.Text="  Autoplay: OFF"
Instance.new("UICorner",toggleBtn).CornerRadius=UDim.new(0,8)
local indicator=Instance.new("Frame",toggleBtn); indicator.Size=UDim2.new(0,40,0,20); indicator.Position=UDim2.new(1,-50,0.5,-10); indicator.BackgroundColor3=Color3.fromRGB(90,90,95); indicator.BorderSizePixel=0
Instance.new("UICorner",indicator).CornerRadius=UDim.new(1,0)
local dot=Instance.new("Frame",indicator); dot.Size=UDim2.new(0,14,0,14); dot.Position=UDim2.new(0,3,0.5,-7); dot.BackgroundColor3=Color3.fromRGB(255,255,255); dot.BorderSizePixel=0
Instance.new("UICorner",dot).CornerRadius=UDim.new(1,0)

local keysLbl=Instance.new("TextLabel",frame); keysLbl.BackgroundTransparency=1; keysLbl.Size=UDim2.new(1,-20,0,16); keysLbl.Position=UDim2.new(0,10,0,90)
keysLbl.Font=Enum.Font.Gotham; keysLbl.TextSize=10; keysLbl.TextXAlignment=Enum.TextXAlignment.Left; keysLbl.TextColor3=Color3.fromRGB(200,200,210); keysLbl.Text="Detected keybinds: ..."

local modeLbl=Instance.new("TextLabel",frame); modeLbl.BackgroundTransparency=1; modeLbl.Size=UDim2.new(1,-20,0,16); modeLbl.Position=UDim2.new(0,10,0,112)
modeLbl.Font=Enum.Font.GothamBold; modeLbl.TextSize=11; modeLbl.TextXAlignment=Enum.TextXAlignment.Left; modeLbl.TextColor3=Color3.fromRGB(255,210,230); modeLbl.Text="Skill: Perfect"

local function mkSmall(x,y,w,h,text)
    local b=Instance.new("TextButton",frame); b.Size=UDim2.new(0,w,0,h); b.Position=UDim2.new(0,x,0,y); b.BackgroundColor3=Color3.fromRGB(45,45,55); b.BorderSizePixel=0; b.AutoButtonColor=false
    b.Font=Enum.Font.Gotham; b.TextSize=10; b.TextColor3=Color3.fromRGB(235,235,235); b.Text=text; Instance.new("UICorner",b).CornerRadius=UDim.new(0,6); return b
end

local presets={{name="Perfect",offset=0,miss=0},{name="Amazing",offset=12,miss=0},{name="Good",offset=35,miss=1},{name="Okay",offset=65,miss=4},{name="Bad",offset=110,miss=10}}
local presetBtns={}

local timingLbl=Instance.new("TextLabel",frame); timingLbl.BackgroundTransparency=1; timingLbl.Size=UDim2.new(1,-20,0,14); timingLbl.Position=UDim2.new(0,10,0,160)
timingLbl.Font=Enum.Font.Gotham; timingLbl.TextSize=10; timingLbl.TextXAlignment=Enum.TextXAlignment.Left; timingLbl.TextColor3=Color3.fromRGB(210,210,210)

local missLbl=Instance.new("TextLabel",frame); missLbl.BackgroundTransparency=1; missLbl.Size=UDim2.new(1,-20,0,14); missLbl.Position=UDim2.new(0,10,0,194)
missLbl.Font=Enum.Font.Gotham; missLbl.TextSize=10; missLbl.TextXAlignment=Enum.TextXAlignment.Left; missLbl.TextColor3=Color3.fromRGB(210,210,210)

-- Auto-load on hop toggle
local hopBtn=Instance.new("TextButton",frame); hopBtn.Size=UDim2.new(1,-20,0,28); hopBtn.Position=UDim2.new(0,10,0,216)
hopBtn.BackgroundColor3=Color3.fromRGB(45,45,55); hopBtn.BorderSizePixel=0; hopBtn.AutoButtonColor=false; hopBtn.Font=Enum.Font.GothamBold; hopBtn.TextSize=11; hopBtn.TextColor3=Color3.fromRGB(255,255,255); hopBtn.Text="  Auto-load on hop: ON"
Instance.new("UICorner",hopBtn).CornerRadius=UDim.new(0,8)
local hopInd=Instance.new("Frame",hopBtn); hopInd.Size=UDim2.new(0,36,0,18); hopInd.Position=UDim2.new(1,-46,0.5,-9); hopInd.BackgroundColor3=Color3.fromRGB(90,90,95); hopInd.BorderSizePixel=0
Instance.new("UICorner",hopInd).CornerRadius=UDim.new(1,0)
local hopDot=Instance.new("Frame",hopInd); hopDot.Size=UDim2.new(0,12,0,12); hopDot.Position=UDim2.new(0,3,0.5,-6); hopDot.BackgroundColor3=Color3.fromRGB(255,255,255); hopDot.BorderSizePixel=0
Instance.new("UICorner",hopDot).CornerRadius=UDim.new(1,0)

local unloadBtn=Instance.new("TextButton",frame); unloadBtn.Size=UDim2.new(0,54,0,18); unloadBtn.Position=UDim2.new(1,-64,1,-24)
unloadBtn.BackgroundColor3=Color3.fromRGB(70,40,45); unloadBtn.BorderSizePixel=0; unloadBtn.AutoButtonColor=false; unloadBtn.Font=Enum.Font.GothamBold; unloadBtn.TextSize=9; unloadBtn.TextColor3=Color3.fromRGB(255,210,210); unloadBtn.Text="Unload"
Instance.new("UICorner",unloadBtn).CornerRadius=UDim.new(0,5)

local statusLbl=Instance.new("TextLabel",frame); statusLbl.BackgroundTransparency=1; statusLbl.Size=UDim2.new(1,-80,0,28); statusLbl.Position=UDim2.new(0,10,0,252)
statusLbl.Font=Enum.Font.Gotham; statusLbl.TextSize=10; statusLbl.TextWrapped=true; statusLbl.TextXAlignment=Enum.TextXAlignment.Left; statusLbl.TextYAlignment=Enum.TextYAlignment.Top; statusLbl.TextColor3=Color3.fromRGB(170,200,170); statusLbl.Text="Waiting for song..."

local function refresh()
    if cfg.enabled then
        toggleBtn.Text="  Autoplay: ON"; toggleBtn.BackgroundColor3=Color3.fromRGB(60,40,58); indicator.BackgroundColor3=Color3.fromRGB(255,120,180); dot.Position=UDim2.new(1,-17,0.5,-7); stroke.Color=Color3.fromRGB(255,120,180)
    else
        toggleBtn.Text="  Autoplay: OFF"; toggleBtn.BackgroundColor3=Color3.fromRGB(45,45,55); indicator.BackgroundColor3=Color3.fromRGB(90,90,95); dot.Position=UDim2.new(0,3,0.5,-7); stroke.Color=Color3.fromRGB(140,140,150)
    end

    if cfg.autoLoadOnTeleport then
        hopBtn.Text="  Auto-load on hop: ON"; hopInd.BackgroundColor3=Color3.fromRGB(140,220,120); hopDot.Position=UDim2.new(1,-15,0.5,-6)
    else
        hopBtn.Text="  Auto-load on hop: OFF"; hopInd.BackgroundColor3=Color3.fromRGB(90,90,95); hopDot.Position=UDim2.new(0,3,0.5,-6)
    end

    modeLbl.Text="Skill: "..tostring(cfg.modeName or "Custom")
    timingLbl.Text="Timing jitter: ±"..tostring(tonumber(cfg.maxOffsetMs) or 0).." ms"
    missLbl.Text="Miss chance: "..tostring(tonumber(cfg.missChance) or 0).."%"
    for i,p in ipairs(presets) do local b=presetBtns[i]; if b then local active=(cfg.modeName==p.name); b.BackgroundColor3=active and Color3.fromRGB(255,120,180) or Color3.fromRGB(45,45,55); b.TextColor3=active and Color3.fromRGB(25,20,25) or Color3.fromRGB(235,235,235) end end
end
_G.__cadence_ap_refresh = refresh

for i,p in ipairs(presets) do
    local b=mkSmall(10+(i-1)*50,132,48,22,p.name); presetBtns[i]=b
    b.MouseButton1Click:Connect(function() cfg.modeName=p.name; cfg.maxOffsetMs=p.offset; cfg.missChance=p.miss; refresh() end)
end

local function mkAdj(y,get,set,minV,maxV,step)
    local minus=mkSmall(190,y-2,26,20,"-"); local plus=mkSmall(220,y-2,26,20,"+")
    minus.MouseButton1Click:Connect(function() set(math.clamp(get()-step,minV,maxV)); refresh() end)
    plus.MouseButton1Click:Connect(function() set(math.clamp(get()+step,minV,maxV)); refresh() end)
end
mkAdj(160,function() return tonumber(cfg.maxOffsetMs) or 0 end,function(v) cfg.maxOffsetMs=v; cfg.modeName="Custom" end,0,180,5)
mkAdj(194,function() return tonumber(cfg.missChance) or 0 end,function(v) cfg.missChance=v; cfg.modeName="Custom" end,0,100,1)

toggleBtn.MouseButton1Click:Connect(function()
    cfg.enabled = not cfg.enabled
    if not cfg.enabled then
        releaseAllHeld(findActiveGameplay())
    else
        local g=findActiveGameplay()
        if g and g.autoplay then pcall(function() g.autoplay=false end) end
    end
    refresh()
end)

hopBtn.MouseButton1Click:Connect(function()
    cfg.autoLoadOnTeleport = not cfg.autoLoadOnTeleport
    refresh()
    if cfg.autoLoadOnTeleport then
        pcall(function() _G.__cadence_queue_autoload() end)
    end
end)

unloadBtn.MouseButton1Click:Connect(function()
    cfg.enabled = false
    pcall(function() releaseAllHeld(findActiveGameplay()) end)
    _G.__cadence_ap_version = (_G.__cadence_ap_version or 0) + 1
    pcall(function()
        if _G.__cadence_ap_hooked_mod and _G.__cadence_ap_orig_new then
            _G.__cadence_ap_hooked_mod.new = _G.__cadence_ap_orig_new
        end
    end)
    state.hooked = false
    pcall(function() if gui then gui:Destroy() end end)
    _G.__cadence_autoplay_ui = nil
    print("[Cadence Autoplayer] Unloaded.")
end)

-- drag
do
    local dragging,dragStart,startPos
    frame.InputBegan:Connect(function(input)
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then dragging=true; dragStart=input.Position; startPos=frame.Position end
    end)
    frame.InputEnded:Connect(function(input)
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then dragging=false end
    end)
    UIS.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType==Enum.UserInputType.MouseMovement or input.UserInputType==Enum.UserInputType.Touch) then
            local d=input.Position-dragStart
            frame.Position=UDim2.new(startPos.X.Scale,startPos.X.Offset+d.X,startPos.Y.Scale,startPos.Y.Offset+d.Y)
        end
    end)
end

refresh(); hookGameplay(); findActiveGameplay()

local function getTargetNote(queue)
    -- Only inspect the front of the queue (notes near the hit circle).
    -- Judged notes can pile up at the front, so skip a few but never scan the whole queue.
    local limit = math.min(#queue, 6)
    for i = 1, limit do
        local note = queue[i]
        if not note.headJudged then return note end
        if note.endTime and note.holding and not note.tailJudged then return note end
    end
    return nil
end

-- main autoplay loop (mobile-safe: no full-queue scan, no repeated getgc, sleeps when idle)
task.spawn(function()
    while gui.Parent and _G.__cadence_ap_version == VERSION do
        local g = state.gameplay
        if not (g and g.root and g.root.Parent) then
            g = findActiveGameplay() -- cheap ref check only (no getgc)
            if not g and not state.hooked and not gcScanDone then
                -- Try hook once (one-time GC scan). Never repeat to avoid FPS hitch.
                hookGameplay()
                g = findActiveGameplay()
            end
        end

        if g and g.root and g.root.Parent then
            state.gameplay = g
            if canAct(g) then
                local t=nowPressMs(g)
                if type(t)=="number" then
                    -- releases
                    for lane,hold in pairs(state.holding) do
                        local note=hold.note
                        if note then
                            if note.tailJudged or (not note.holding and note.headJudged and note.endTime) then
                                releaseLane(g,lane)
                            elseif note.endTime then
                                local plan=getPlan(note)
                                if t >= (note.endTime + (plan.tailOffset or 0)) then releaseLane(g,lane) end
                            else
                                if t >= (hold.releaseAt or (note.time + 35)) then releaseLane(g,lane) end
                            end
                        else
                            if t >= (hold.releaseAt or t) then releaseLane(g,lane) end
                        end
                    end
                    -- presses (front notes only, near the hit circle)
                    local queues=g.laneQueues
                    if type(queues)=="table" then
                        local keys = nil -- lazy: only fetch when we actually need to press
                        for lane,queue in pairs(queues) do
                            if not state.holding[lane] and type(queue)=="table" and #queue > 0 then
                                local targetNote = getTargetNote(queue)
                                if targetNote and not targetNote.headJudged then
                                    local plan=getPlan(targetNote)
                                    local hitAt = targetNote.time + (plan.headOffset or 0)
                                    if t >= hitAt then
                                        if not plan.willMiss then
                                            if not keys then keys = getLaneKeys(g) end
                                            local kc = keys[lane]
                                            if kc then
                                                local releaseAt
                                                if targetNote.endTime then
                                                    releaseAt = targetNote.endTime + (plan.tailOffset or 0)
                                                else
                                                    local holdMs = 28
                                                    if (tonumber(cfg.maxOffsetMs) or 0) > 0 then holdMs = 28 + math.floor(math.abs(plan.headOffset or 0)*0.2) end
                                                    releaseAt = t + holdMs
                                                end
                                                state.holding[lane] = {key=kc, note=targetNote, releaseAt=releaseAt}
                                                sendKey(kc,true)
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            else
                if next(state.holding) ~= nil then releaseAllHeld(g) end
            end
            -- Check ~60fps while a song is active (light work: front notes only).
            task.wait(0.016)
        else
            if next(state.holding) ~= nil then
                for lane,hold in pairs(state.holding) do if hold.key then pcall(function() sendKey(hold.key,false) end) end; state.holding[lane]=nil end
            end
            -- Idle (no song): sleep longer so we don't waste mobile CPU.
            task.wait(0.25)
        end
    end
end)

-- status loop
task.spawn(function()
    while gui.Parent and _G.__cadence_ap_version == VERSION do
        pcall(function()
            local g = state.gameplay
            if not (g and g.root and g.root.Parent) then g = findActiveGameplay() end
            if g and g.root and g.root.Parent then
                local keys=getLaneKeys(g); local ordered={} ; for lane,kc in pairs(keys) do table.insert(ordered,{lane=lane,kc=kc}) end; table.sort(ordered,function(a,b) return a.lane<b.lane end)
                local names={} ; for _,it in ipairs(ordered) do table.insert(names,keyName(it.kc)) end
                keysLbl.Text=(#names>0) and ("Detected keybinds: "..table.concat(names,"  ")) or "Detected keybinds: (start a song)"
                if cfg.enabled then
                    statusLbl.Text = "Active: real key presses (no preview mode)."
                    statusLbl.TextColor3 = Color3.fromRGB(255,190,220)
                else
                    statusLbl.Text = "Ready. Toggle ON and play normally."
                    statusLbl.TextColor3 = Color3.fromRGB(170,200,170)
                end
            else
                statusLbl.Text = state.hooked and "Hooked. Start a song." or "Waiting for gameplay module..."
                statusLbl.TextColor3 = Color3.fromRGB(200,200,160)
                keysLbl.Text = "Detected keybinds: (waiting for song/settings)"
            end
        end)
        task.wait(1.0)
    end
end)

print("[Cadence Autoplayer v3] Loaded. Real keybind presses, no preview mode.")
]==]

-- Save source for reuse
_G.__cadence_autoplayer_src = SRC

-- Queue-on-teleport installer (persists settings across server hop)
local function installQueue()
    local src = _G.__cadence_autoplayer_src
    if type(src) ~= "string" or #src < 50 then return false end

    local q = rawget(_G, "queue_on_teleport") or rawget(getfenv(), "queue_on_teleport")
    if type(q) ~= "function" then
        local ok, v = pcall(function() return syn and syn.queue_on_teleport end)
        if ok and type(v) == "function" then q = v end
    end
    if type(q) ~= "function" then
        local ok, v = pcall(function() return queueonteleport end)
        if ok and type(v) == "function" then q = v end
    end
    if type(q) ~= "function" then return false end

    local cfg = (getgenv and getgenv().__cadence_ap) or _G.__cadence_ap or {}
    local cfgTable = string.format("{enabled=%s,autoLoadOnTeleport=%s,maxOffsetMs=%s,missChance=%s,modeName=%q}",
        tostring(cfg.enabled == true),
        tostring(cfg.autoLoadOnTeleport ~= false),
        tostring(tonumber(cfg.maxOffsetMs) or 0),
        tostring(tonumber(cfg.missChance) or 0),
        tostring(cfg.modeName or "Perfect")
    )

    local queuedSrc =
        "local __cfg=" .. cfgTable .. "\n" ..
        "local __g=(getgenv and getgenv()) or _G\n" ..
        "__g.__cadence_ap=__g.__cadence_ap or {}\n" ..
        "for k,v in pairs(__cfg) do __g.__cadence_ap[k]=v end\n" ..
        "_G.__cadence_ap=__g.__cadence_ap\n" ..
        "if __g.__cadence_ap.autoLoadOnTeleport==false then return end\n" ..
        src

    local ok = pcall(function() q(queuedSrc) end)
    return ok
end

_G.__cadence_queue_autoload = installQueue

-- Run now
local fn, err = loadstring(SRC)
if not fn then error(err) end
fn()

-- Install teleport queue (after cfg exists)
local queued = installQueue()
print("[Cadence Autoplayer] Loaded. queue_on_teleport=" .. tostring(queued))
return {loaded=true, queued_on_teleport=queued}
