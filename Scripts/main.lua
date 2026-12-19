-- EasyAtlas 0.2.11 | Личные метки из Палпедии
local path = "/Game/Pal/Blueprint/UI/UserInterface/Map/WBP_MapMarker_Win"
local classPath = path .. ".WBP_MapMarker_Win_C"
local utility = StaticFindObject("/Script/Pal.Default__PalUtility")
local slate = StaticFindObject("/Script/UMG.Default__SlateBlueprintLibrary")
local layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
local widgets = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
local session, icons, hooks, errors = nil, {}, {}, {}

local function valid(w) return w and w:IsValid() end
local function addr(w) if valid(w) then return w:GetAddress() end end
local function visible(w)
    while valid(w) do
        if not w:IsVisible() then return false end
        w = w:GetParent()
    end
    return true
end

local function close()
    local s = session
    session = nil
    if s and valid(s.win) then s.win:RemoveFromParent() end
end

local function guarded(fn, keepWindow)
    local ok, err = pcall(fn)
    if not ok then
        if not keepWindow then pcall(close) end
        local message = tostring(err)
        if not errors[message] then
            errors[message] = true
            print("[EasyAtlasMap] "..message.."\n")
        end
    end
end

-- Обратное преобразование BP_PalUIFunctionLibrary.WorldLocationToWidgetOffset.
local function world(m, u, v)
    return {X=m.x+(1-v)*m.dx, Y=m.y+u*m.dy, Z=0}
end

local function project(m, p)
    return (p.Y-m.y)/m.dy, 1-(p.X-m.x)/m.dx
end

local function current()
    for _, dex in ipairs(FindAllOf("WBP_Paldex_Map_C") or {}) do
        if valid(dex) and valid(dex.Canvas_Distribution) and valid(dex.Canvas_MapRoot)
            and valid(dex.RetainerBox_Map) and visible(dex)
            and visible(dex.Canvas_Distribution) then
            local pc = dex:GetOwningPlayer()
            if valid(pc) and pc:IsLocalController() and valid(pc.Pawn) then
                local a,b = dex.MinLandscapePosXY, dex.MaxLandscapePosXY
                local name = dex.CurrentDisplayMapName:ToString()
                local manager = utility:GetLocationManager(dex)
                local data = utility:GetLocalWorldMapData(dex)
                if valid(manager) and valid(data) and name~="None" and name~=""
                    and b.X>a.X and b.Y>a.Y then
                    return {dex=dex, pc=pc, panel=dex.Canvas_MapRoot, manager=manager,
                        data=data, name=name, x=a.X, y=a.Y, dx=b.X-a.X, dy=b.Y-a.Y}
                end
            end
        end
    end
end

local function inRegion(m,p)
    return m.data:GetMapNameByWorldLocation(p):ToString()==m.name
end

-- После обхода TMap сохраняем только копии полей, включая GUID.
local function read(m)
    local list, count = {}, 0
    local markers = m.manager:GetCustomMarkers()
    local function collect(id,d)
        count=count+1
        -- UE4SS 30afe5ff выдаёт LocalUnrealParam и в копии таблицы.
        if d.IconLocation==nil and type(d.get)=="function" then d=d:get() end
        if id.A==nil and type(id.get)=="function" then id=id:get() end
        local p = d.IconLocation
        if not p or not (p.X and p.Y and p.Z and id.A and id.B and id.C and id.D and d.IconType) then
            return
        end
        local pos = {X=p.X,Y=p.Y,Z=p.Z}
        local u,v = project(m,pos)
        if u>=0 and u<=1 and v>=0 and v<=1 and inRegion(m,pos) then
            local k = table.concat({id.A,id.B,id.C,id.D},"/")
            list[k] = {guid={A=id.A,B=id.B,C=id.C,D=id.D},pos=pos,
                u=u,v=v,kind=d.IconType,key=k}
        end
    end
    -- Возвращаемая копия может быть таблицей Lua, а не обёрткой TMap.
    if type(markers)=="table" and type(markers.ForEach)~="function" then
        for id,d in pairs(markers) do collect(id,d) end
    else
        markers:ForEach(function(key,value) collect(key:get(),value:get()) end)
    end
    return list,count
end

local function same(m,s)
    return m and addr(m.dex)==s.dex and addr(m.pc)==s.pc and addr(m.manager)==s.manager
        and addr(m.pc.Pawn)==s.pawn and addr(m.data)==s.data and addr(m.panel)==s.panel
        and m.name==s.name and m.x==s.x and m.y==s.y and m.dx==s.dx and m.dy==s.dy
end

local function commit(s, edit)
    if session~=s then return end
    if not valid(s.win) or not s.win:IsInViewport() or s.win.NowGuildMarker~=false then return close() end
    local m = current()
    if not same(m,s) then return close() end
    local list,count = read(m)
    local index = s.win.CurrentIndex
    local old = s.old
    local locked = s.win.NowTypeLocking
    local allowed = s.win["Can Confirm"]
    local limit = #s.win.Markers
    local max = utility:GetGameSetting(m.dex).worldmapUIMaxMarker
    close()
    if old then
        local live = list[old.key]
        if not live or locked~=true or live.kind~=old.kind or live.pos.X~=old.pos.X
            or live.pos.Y~=old.pos.Y or live.pos.Z~=old.pos.Z then return end
        if edit then
            if index>=0 and index<limit and index~=old.kind then
                m.manager:ChangeCustomMarkerType(live.guid,index)
            end
        else
            m.manager:RemoveLocalCustomMarker(live.guid)
        end
    elseif not edit and locked==false and allowed==true and index>=0 and index<limit
        and count==s.count and count<max
        and inRegion(m,s.pos) then
        m.manager:AddLocalCustomMarker(s.pos,index)
    end
end

-- Не перехватываем действия на основной карте. Обрабатываем только своё окно.
local function hook(name,edit)
    local full = classPath..":"..name
    local address = assert(addr(StaticFindObject(full)),name)
    if hooks[name]==address then return end
    RegisterHook(full,function(context)
        local s = session
        if not s or not s.ready or addr(context:get())~=addr(s.win) or (edit and not s.old) then return end
        s.ready=false
        ExecuteInGameThreadAfterFrames(1,function()
            if session==s then guarded(function() commit(s,edit) end) end
        end)
    end)
    hooks[name]=address
end

local function picker()
    local class = StaticFindObject(classPath)
    if not valid(class) then
        LoadAsset(path)
        class = StaticFindObject(classPath)
    end
    assert(valid(class),"WBP_MapMarker_Win")
    hook("OnConfirmClickButton",false)
    hook("ChangeIconType",true)
    return class
end

-- Координаты окна уже учитывают масштаб интерфейса.
local function popup(mouse,w,h)
    local scale=math.min(1,(w-16)/660,(h-16)/232)
    local width,height=660*scale,232*scale
    local x=math.max(8,math.min(w-width-8,mouse.X-width/2))
    local y=mouse.Y+12
    if y+height>h-8 then y=mouse.Y-12-height end
    return {X=x,Y=math.max(8,math.min(h-height-8,y))},scale
end

local function open()
    if session then return close() end
    local m = current()
    if not m then return end
    -- В UE4SS кэш FGeometry рамки пуст. Слот закреплён по центру окна.
    local mouse = layout:GetMousePositionOnViewport(m.dex)
    local view = layout:GetViewportSize(m.dex)
    local dpi = layout:GetViewportScale(m.dex)
    local frame = m.dex.RetainerBox_Map.Slot
    local extent = frame:GetSize()
    local center = frame:GetPosition()
    if not (dpi>0 and view.X>0 and view.Y>0 and extent.X>0 and extent.Y>0) then
        return
    end
    local point = {X=mouse.X-view.X/(2*dpi)-center.X+extent.X/2,
                   Y=mouse.Y-view.Y/(2*dpi)-center.Y+extent.Y/2}
    if point.X<0 or point.Y<0 or point.X>=extent.X or point.Y>=extent.Y then
        return
    end
    -- В MenuMap кэш геометрии пуст. У Canvas_MapRoot якорь и центр в (0.5, 0.5).
    local slot = m.panel.Slot
    local size = slot:GetSize()
    local offset = slot:GetPosition()
    local transform = m.panel.RenderTransform
    local shift, scale = transform.Translation, transform.Scale
    if scale.X<=0 or scale.Y<=0 then return end
    local p = {
        X=(point.X-extent.X/2-offset.X-shift.X)/scale.X+size.X/2,
        Y=(point.Y-extent.Y/2-offset.Y-shift.Y)/scale.Y+size.Y/2
    }
    if not (p.X>=0 and p.Y>=0 and p.X<size.X and p.Y<size.Y) then
        return
    end
    local list,count = read(m)
    local old,dist = nil,18*18
    for _,item in pairs(list) do
        local d = ((item.u*size.X-p.X)*scale.X)^2+((item.v*size.Y-p.Y)*scale.Y)^2
        if d<dist then old,dist=item,d end
    end
    if old and (not icons[old.key] or not valid(icons[old.key].widget)
        or addr(icons[old.key].widget:GetParent())~=addr(m.panel)) then return end
    local pos = world(m,p.X/size.X,p.Y/size.Y)
    if not old and not inRegion(m,pos) then
        local pawn=m.pc.Pawn:K2_GetActorLocation()
        local player=m.data:GetMapNameByWorldLocation(pawn):ToString()
        if player==m.name then pos.Z=pawn.Z end
        if not inRegion(m,pos) then return end
    end
    local win = widgets:Create(m.dex,picker(),m.pc)
    assert(valid(win),"Create")
    local s = {win=win,old=old,count=count,pos=pos,dex=addr(m.dex),pc=addr(m.pc),
        pawn=addr(m.pc.Pawn),data=addr(m.data),panel=addr(m.panel),
        manager=addr(m.manager),name=m.name,x=m.x,y=m.y,dx=m.dx,dy=m.dy}
    session=s
    local origin,factor=popup(mouse,view.X/dpi,view.Y/dpi)
    win:AddToViewport(90)
    win:SetDesiredSizeInViewport({X=660,Y=232})
    win:SetPositionInViewport(origin,false)
    win:SetRenderTransformPivot({X=0,Y=0})
    win:SetRenderScale({X=factor,Y=factor})
    win:SetLockType(false)
    win:SwitchMarkerType(false)
    -- В Палпедии нет CurrentEdittingIcon основной карты.
    if old then
        win:ChangeIconType(old.kind)
        win:SetLockType(true)
    end
    win.WBP_tab_Guild:SetVisibility(1)
    win.WBP_tab_Guild:SetIsEnabled(false)
    assert(win.NowGuildMarker==false,"Personal")
    -- Аргумент SetUnconfirmable называется CanConfirm и напрямую задаёт Can Confirm.
    local maximum=utility:GetGameSetting(m.dex).worldmapUIMaxMarker
    local canConfirm=old~=nil or count<maximum
    win:SetUnconfirmable(canConfirm)
    local counter=string.format("%d/%d",count,maximum)
    win.Text_Head_MarkerCount:SetText(FText(counter))
    s.ready=true
end

-- Штатное окно переводит игра. Для своих подсказок используем язык интерфейса.
local ru={inline="[ПКМ] Личная метка", separate="ПКМ   Личная метка"}
local en={inline="[RMB] Custom Marker", separate="RMB   Custom Marker"}
local zoomLabels={["Масштаб карты"]=ru, ["Change Map Size"]=en, ["Map Zoom"]=en, ["Zoom Map"]=en}
local function interfaceLanguage()
    local lib=StaticFindObject("/Script/Engine.Default__KismetInternationalizationLibrary")
    local tag=lib:GetCurrentLanguage()
    if type(tag)~="string" then tag=tag:ToString() end
    return tag:lower():match("^[a-z]+")=="ru" and ru or en
end
local hintLanguage
local hint, hintSlot
local label, original, decorated
local function inlineHint(m)
    if valid(label) and label:GetText():ToString()==decorated then
        if m and visible(label) then return true end
        label:SetText(FText(original))
    end
    label=nil
    if not m then return end
    for _,w in ipairs(FindAllOf("BP_PalTextBlock_C") or {}) do
        if valid(w) and w:GetFName():ToString():find("Text_ActionName",1,true) and visible(w) then
            local t=w:GetText():ToString()
            if zoomLabels[t] then
                original=t
                decorated=t.."     "..zoomLabels[t].inline
                label=w
                w:SetText(FText(decorated))
                return true
            end
        end
    end
end
local function updateHint(m)
    if inlineHint(m) then m=nil end
    local parent, left
    if m then
        for _,w in ipairs(FindAllOf("CommonBoundActionBar") or {}) do
            if valid(w) and visible(w) and valid(w:GetParent()) then
                local g=w:GetCachedGeometry()
                local size=slate:GetLocalSize(g)
                if size.X>0 and size.Y>0 then
                    parent=w:GetParent()
                    left=slate:LocalToAbsolute(g,{X=0,Y=size.Y/2})
                    break
                end
            end
        end
    end
    if valid(hint) and (not parent or addr(hint:GetParent())~=addr(parent)) then
        hint:RemoveFromParent()
        hint=nil
    end
    if not valid(parent) then
        return
    end
    local first
    for _,entry in ipairs(FindAllOf("WBP_PalActionBarContent_C") or {}) do
        if valid(entry) and visible(entry) then
            local g=entry:GetCachedGeometry()
            local size=slate:GetLocalSize(g)
            local edge=slate:LocalToAbsolute(g,{X=0,Y=size.Y/2})
            if size.X>0 and math.abs(edge.Y-left.Y)<size.Y and (not first or edge.X<first.X) then
                first=edge
            end
        end
    end
    left=first or left
    if not valid(hint) then
        hint=StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"),m.dex.WidgetTree)
        hint:SetVisibility(3)
        local font=hint.Font
        font.Size=15
        hint:SetFont(font)
        hintLanguage=nil
        hintSlot=parent:AddChildToCanvas(hint)
        hintSlot:SetSize({X=220,Y=32})
        hintSlot:SetAlignment({X=1,Y=0.5})
        hintSlot:SetZOrder(80)
    end
    local ok,lang=pcall(interfaceLanguage)
    if not ok then lang=en end
    if hintLanguage~=lang then
        hint:SetText(FText(lang.separate))
        hintLanguage=lang
    end
    local pos=slate:AbsoluteToLocal(parent:GetCachedGeometry(),left)
    hintSlot:SetPosition({X=pos.X-8,Y=pos.Y})

end

-- Значки на корневой панели карты перемещаются и масштабируются вместе с картой.
local function refresh()
    local m = current()
    if session and (not same(m,session) or not valid(session.win)
        or not session.win:IsInViewport() or session.win.NowGuildMarker~=false) then close() end
    guarded(function() updateHint(m) end,true)
    local list = m and read(m) or {}
    for key,item in pairs(icons) do
        if not list[key] or not valid(item.widget) or not valid(item.slot)
            or addr(item.widget:GetParent())~=addr(m.panel) then
            if valid(item.widget) then item.widget:RemoveFromParent() end
            icons[key]=nil
        end
    end
    if not next(list) then return end
    local defaults = StaticFindObject(path..".Default__WBP_MapMarker_Win_C")
    if not valid(defaults) then
        picker()
        defaults = StaticFindObject(path..".Default__WBP_MapMarker_Win_C")
    end
    assert(valid(defaults),"Textures")
    local size = m.panel.Slot:GetSize()
    local scale=m.panel.RenderTransform.Scale
    local width,height=30/math.max(1,scale.X),30/math.max(1,scale.Y)
    for key,mark in pairs(list) do
        local item = icons[key]
        if not item then
            local image = StaticConstructObject(StaticFindObject("/Script/UMG.Image"),m.dex.WidgetTree)
            image:SetVisibility(3)
            local slot = m.panel:AddChildToCanvas(image)
            item = {widget=image,slot=slot}
            icons[key]=item
            slot:SetAlignment({X=0.5,Y=0.5})
            slot:SetZOrder(70)
        end
        if item.width~=width or item.height~=height then
            item.slot:SetSize({X=width,Y=height})
            item.width,item.height=width,height
        end
        if item.kind~=mark.kind then
            local texture = defaults.Textures[mark.kind+1]
            if valid(texture) then
                item.widget:SetBrushFromTexture(texture,false)
                item.kind=mark.kind
            else
                item.widget:RemoveFromParent()
                icons[key]=nil
            end
        end
        if icons[key] then item.slot:SetPosition({X=size.X*mark.u,Y=size.Y*mark.v}) end
    end
end

-- Если делегат Blueprint не вызвал перехватчик, проверяем кнопку своего окна.
RegisterKeyBind(Key.LEFT_MOUSE_BUTTON,function()
    local s=session
    if not s or not s.ready then return end
    ExecuteInGameThread(function()
        if session~=s or not s.ready then return end
        guarded(function()
            local button=s.win.WBP_MapMarker_Button
            if not valid(button) or not button:IsHovered() then return end
            ExecuteInGameThreadAfterFrames(2,function()
                if session==s and s.ready then
                    s.ready=false
                    guarded(function() commit(s,false) end)
                end
            end)
        end)
    end)
end)
RegisterKeyBind(Key.RIGHT_MOUSE_BUTTON,function() ExecuteInGameThread(function() guarded(open) end) end)
RegisterKeyBind(Key.ESCAPE,function()
    if session then ExecuteInGameThread(function() guarded(close) end) end
end)
local timer = LoopInGameThreadWithDelay(300,function() guarded(refresh) end)
print("[EasyAtlas 0.2.11] Loaded (RU/EN)\n")
