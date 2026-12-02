local addonName = ...
local WIDTH, HEIGHT, GAP = 220, 260, 8
local ROW_HEIGHT = 22
local MAX_SUGGESTIONS = 8
local SUGGESTION_EVENTS = { "PLAYER_TARGET_CHANGED", "GROUP_ROSTER_UPDATE", "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE" }
local INPUT_HINT = "Enter a full name to add a favorite."
local DRAG_HINT = "Drag the Recipients header to move."
local NICKNAME_DIALOG = "EASYALTMAILER_NICKNAME"
local CLEAR_DIALOG = "EASYALTMAILER_CLEAR_FAVORITES"
local CLASSIC_BACKDROP = {
    bgFile = "Interface\\FrameGeneral\\UI-Background-Rock",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 24,
    insets = { left = 6, right = 6, top = 6, bottom = 6 },
}
local ELLESMERE_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Buttons\\WHITE8X8",
    edgeSize = 1,
}

local db, playerKey
local panel, scroll, input, status
local dragHeader, moving
local recipientDrag
local providerSkin, activeSkin
local appliedStyle
local suggestions, selectedSuggestion
local guildSuggestions = {}

local function FullName(unit)
    local first, surname = (UnitNameUnmodified or UnitName)(unit)
    if issecretvalue(first) or issecretvalue(surname) or not first or first == UNKNOWNOBJECT then return end
    if not surname or surname == "" then return first end
    local tail = " " .. surname
    return first:sub(-#tail) == tail and first or first .. tail
end

local function ClassFor(unit)
    local _, class = UnitClass(unit)
    if not issecretvalue(class) then return class end
end

local function IsFullName(name)
    return name:match("^%S+ %S+$") and not name:find("[%c|]")
end

local function Suggestion(name, class, source)
    if not name or not IsFullName(name) then return end
    local key = strlower(name)
    if key ~= playerKey then
        return { text = name, key = key, class = class, source = source }
    end
end

local function RefreshGuildSuggestions(requestIfEmpty)
    wipe(guildSuggestions)
    if not IsInGuild() then return end

    local count = GetNumGuildMembers()
    if count == 0 and requestIfEmpty then C_GuildInfo.GuildRoster() end
    for i = 1, count do
        local name, _, _, _, _, _, _, _, _, _, class = GetGuildRosterInfo(i)
        if not issecretvalue(name) and name then
            if issecretvalue(class) then class = nil end
            local entry = Suggestion(Ambiguate(name, "mail"), class, "Guild")
            if entry then guildSuggestions[#guildSuggestions + 1] = entry end
        end
    end
    table.sort(guildSuggestions, function(a, b) return a.key < b.key end)
end

local function DisplaySuggestion(entry)
    return entry.text, entry.source
end

local function RefreshSuggestions()
    if selectedSuggestion or not input:HasFocus() then return end
    local query = strlower(strtrim(input:GetText()):gsub("%s+", " "))
    local seen, results, count = {}, {}, 0
    local function Include(entry)
        if not entry or seen[entry.key] or db.favorites[entry.key] or not entry.key:find(query, 1, true) then return end
        seen[entry.key] = true
        count = count + 1
        if count <= MAX_SUGGESTIONS then results[count] = entry end
    end

    local isPlayer = UnitIsPlayer("target")
    if not issecretvalue(isPlayer) and isPlayer then
        Include(Suggestion(FullName("target"), ClassFor("target"), "Target"))
    end
    if not IsInRaid() then
        for i = 1, GetNumSubgroupMembers() do
            local unit = "party" .. i
            Include(Suggestion(FullName(unit), ClassFor(unit), "Party"))
        end
    end
    for _, entry in ipairs(guildSuggestions) do Include(entry) end

    suggestions:SetResults(count, results, DisplaySuggestion)
    if count > 0 then
        suggestions:ClearAllPoints()
        if input:GetBottom() >= suggestions:GetHeight() + 8 then
            suggestions:SetPoint("TOPLEFT", input, "BOTTOMLEFT", 0, -4)
        else
            suggestions:SetPoint("BOTTOMLEFT", input, "TOPLEFT", 0, 4)
        end
        suggestions:HighlightResult(1)
    end
end

local function SetupSuggestions()
    suggestions = CreateFrame("Frame", nil, panel, "AutoCompletePopupListTemplate")
    suggestions.maximumEntries = MAX_SUGGESTIONS
    suggestions:SetWidth(WIDTH - 36)
    suggestions:SetFrameStrata("DIALOG")
    suggestions:SetClampedToScreen(true)
    suggestions:Hide()
    -- Let the result receive its click before the edit box loses focus.
    EventRegistry:RegisterCallback("UI.QueryStickyFocusFrames", function(popup, request)
        if input:HasFocus() then request:AddFrame(popup) end
    end, suggestions)
    suggestions:SetSelectResultCallback(function(entry)
        selectedSuggestion = entry
        input:SetText(entry.text)
        input:SetCursorPosition(#entry.text)
        suggestions:ClearResults()
    end)
    suggestions:SetScript("OnEvent", function(_, event, unit)
        if event == "GUILD_ROSTER_UPDATE" then
            RefreshGuildSuggestions(false)
        elseif event == "PLAYER_GUILD_UPDATE" then
            if unit and unit ~= "player" then return end
            RefreshGuildSuggestions(true)
        end
        RefreshSuggestions()
    end)
    input:SetAltArrowKeyMode(false)
    input:SetScript("OnEditFocusGained", function()
        for _, event in ipairs(SUGGESTION_EVENTS) do suggestions:RegisterEvent(event) end
        RefreshGuildSuggestions(true)
        RefreshSuggestions()
    end)
    input:SetScript("OnEditFocusLost", function()
        suggestions:ClearResults()
        for _, event in ipairs(SUGGESTION_EVENTS) do suggestions:UnregisterEvent(event) end
        wipe(guildSuggestions)
    end)
    input:SetScript("OnTextChanged", function(_, userInput)
        if not userInput then return end
        selectedSuggestion = nil
        RefreshSuggestions()
    end)
    input:SetScript("OnArrowPressed", function(_, key)
        if not suggestions:IsShown() then return end
        if key == "UP" then
            suggestions:CycleHighlightedResultUp()
        elseif key == "DOWN" then
            suggestions:CycleHighlightedResultDown()
        end
    end)
    input:SetScript("OnTabPressed", function()
        if suggestions:IsShown() then suggestions:SelectHighlightedResult() end
    end)
end

local function RecordPlayer()
    local name = FullName("player")
    if not name then return end
    playerKey = strlower(name)
    local alt = db.alts[playerKey] or {}
    alt.name = name
    alt.class = ClassFor("player") or alt.class
    db.alts[playerKey] = alt
end

local function OrderedKeys(group)
    local sorted = {}
    for key in pairs(group) do sorted[#sorted + 1] = key end
    table.sort(sorted, function(a, b)
        local aOrder, bOrder = group[a].order or math.huge, group[b].order or math.huge
        if aOrder ~= bOrder then return aOrder < bOrder end
        return a < b
    end)
    return sorted
end

local function IsListed(key, entry, favorite)
    return key ~= playerKey and not entry.removed and (favorite or not db.favorites[key])
end

local function AppendGroup(rows, group, favorite)
    for _, key in ipairs(OrderedKeys(group)) do
        local entry = group[key]
        if IsListed(key, entry, favorite) then
            rows[#rows + 1] = { key = key, entry = entry, favorite = favorite }
        end
    end
end

local function CancelRecipientDrag()
    if recipientDrag:GetDragging() then
        recipientDrag:ClearCandidate()
        recipientDrag:AbortDrag()
    end
end

local function RenderList()
    CancelRecipientDrag()
    local hasFavorites = false
    for key, entry in pairs(db.favorites) do
        if IsListed(key, entry, true) then
            hasFavorites = true
            break
        end
    end

    local rows = { { heading = "Alts", section = "alts" } }
    if not db.collapsed.alts then
        AppendGroup(rows, db.alts, false)
        if #rows == 1 then
            rows[2] = { note = hasFavorites and "No alts listed" or "Log into an alt to list it here." }
        end
    end
    if hasFavorites then
        rows[#rows + 1] = { heading = "Favorites", section = "favorites", favorite = true }
        if not db.collapsed.favorites then AppendGroup(rows, db.favorites, true) end
    end
    scroll:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
end

StaticPopupDialogs[NICKNAME_DIALOG] = {
    text = "Nickname for %s\nLeave blank to use the character name.",
    button1 = SAVE,
    button2 = CANCEL,
    hasEditBox = 1,
    maxLetters = 48,
    timeout = 0,
    hideOnEscape = 1,
    OnShow = function(dialog, item)
        local box = dialog:GetEditBox()
        box:SetText(db.nicknames[item.key] or "")
        box:SetFocus()
        box:HighlightText()
    end,
    OnAccept = function(dialog, item)
        local group = item.favorite and db.favorites or db.alts
        if not MailFrame:IsVisible() or group[item.key] ~= item.entry or item.entry.removed then return end
        local nickname = strtrim((dialog:GetEditBox():GetText():gsub("%c", " ")))
        db.nicknames[item.key] = nickname ~= "" and nickname or nil
        RenderList()
    end,
    EditBoxOnEnterPressed = function(box)
        box:GetParent():GetButton1():Click()
    end,
}

StaticPopupDialogs[CLEAR_DIALOG] = {
    text = "Clear all Favorites? Your Alts will stay on the list.",
    button1 = "Clear Favorites",
    button2 = CANCEL,
    timeout = 0,
    hideOnEscape = 1,
    OnAccept = function()
        if not MailFrame:IsVisible() then return end
        for key in pairs(db.favorites) do
            local alt = db.alts[key]
            if not alt or alt.removed then db.nicknames[key] = nil end
        end
        wipe(db.favorites)
        RenderList()
    end,
}

local function SetRecipient(name)
    if not MailFrame:IsVisible() then return end
    if not SendMailFrame:IsVisible() or SendMailFrame.sendMode == "reply" then
        if not MailFrameTab2:IsVisible() or not MailFrameTab2:IsEnabled() then return end
        MailFrameTab2:Click()
    end
    if SendMailFrame:IsVisible() and SendMailFrame.sendMode ~= "reply" then
        SendMailNameEditBox:SetText(name)
        SendMailNameEditBox:ClearFocus()
    end
end

local function AssignClass(owner, entry)
    MenuUtil.CreateContextMenu(owner, function(_, menu)
        menu:CreateTitle("Favorite class")
        local function IsSelected(class) return (entry.override or false) == class end
        local function SetClass(class)
            entry.override = class or nil
            RenderList()
        end
        menu:CreateRadio("Automatic", IsSelected, SetClass, false)
        local classes = {}
        for class, name in pairs(LOCALIZED_CLASS_NAMES_MALE) do
            if RAID_CLASS_COLORS[class] then classes[#classes + 1] = { class = class, name = name } end
        end
        table.sort(classes, function(a, b) return a.name < b.name end)
        for _, option in ipairs(classes) do
            menu:CreateRadio(option.name, IsSelected, SetClass, option.class)
        end
    end)
end

local function HideTooltip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

local function ShowTooltip(owner, text, detail)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(text)
    if detail then GameTooltip:AddLine(detail, 1, 1, 1) end
    GameTooltip:Show()
end

local function DecorateIcon(button, width, height)
    local icon = button:GetNormalTexture()
    icon:ClearAllPoints()
    icon:SetPoint("CENTER")
    icon:SetSize(width, height or width)
    icon:SetAlpha(0.85)
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    return icon
end

local function StyleScrollBar(bar, ellesmere)
    bar.Background:Hide()
    bar.Backplate:Hide()
    bar:GetBackStepper():Hide()
    bar:GetForwardStepper():Hide()

    local track = bar:GetTrack()
    track:ClearAllPoints()
    track:SetPoint("TOPLEFT", bar, "TOPLEFT", 4, -2)
    track:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -4, 2)

    local thumb = bar:GetThumb()
    if not ellesmere then thumb:SetWidth(10) end
    for _, texture in ipairs({ thumb:GetRegions() }) do texture:SetAlpha(0) end
    local line = thumb:CreateTexture(nil, "ARTWORK")
    line:SetPoint("TOP", thumb, "TOP")
    line:SetPoint("BOTTOM", thumb, "BOTTOM")
    line:SetWidth(ellesmere and 3 or 5)

    if not ellesmere then
        line:SetColorTexture(0.82, 0.68, 0.45)
    elseif activeSkin then
        local function ApplyAccent()
            line:SetColorTexture(activeSkin.GetAccentColor())
        end
        ApplyAccent()
        activeSkin.OnLooksChanged(ApplyAccent)
    else
        local accent = EllesmereUI and EllesmereUI.ELLESMERE_GREEN
        line:SetColorTexture(accent and accent.r or 12/255, accent and accent.g or 210/255, accent and accent.b or 157/255)
        if EllesmereUI and EllesmereUI.RegAccent then
            EllesmereUI.RegAccent({ type = "solid", obj = line, a = 1 })
        end
    end
end

local function SaveRecipientOrder(drop)
    local favorite = drop.sourceData.elementData.favorite
    local group = favorite and db.favorites or db.alts
    local slots = {}
    for position, key in ipairs(OrderedKeys(group)) do
        local entry = group[key]
        if IsListed(key, entry, favorite) then
            slots[#slots + 1] = position
        else
            -- A hidden alt keeps its slot when another character reorders the visible names.
            entry.order = position
        end
    end

    local index = 0
    for _, data in drop.dataProvider:Enumerate() do
        if data.entry and data.favorite == favorite then
            index = index + 1
            data.entry.order = slots[index]
        end
    end
end

local function InitializeDragCursor(cursor, source)
    if not cursor.label then
        local label = cursor:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("LEFT", 8, 0)
        label:SetPoint("RIGHT", -8, 0)
        label:SetJustifyH("LEFT")
        label:SetWordWrap(false)
        cursor.label = label
        if activeSkin then activeSkin.Font(label) end
    end
    cursor:SetSize(source:GetWidth() - 42, ROW_HEIGHT)
    cursor.label:SetText(source.label:GetText())
    cursor.label:SetTextColor(source.label:GetTextColor())
    HideTooltip(source)
end

local function SetupRecipientDrag()
    recipientDrag = ScrollUtil.InitDefaultLinearDragBehavior(scroll)
    recipientDrag:SetReorderable(true)
    recipientDrag:SetDragPredicate(function(_, data) return data.entry ~= nil end)
    recipientDrag:SetDropPredicate(function(source, target)
        local data = target.elementData
        if data.entry then return data.favorite == source.favorite end
        -- Blizzard represents the end of Alts as the insertion point before the next heading.
        return data.heading ~= nil and data.favorite and not source.favorite and target.area == DragIntersectionArea.Above
    end)
    -- Split each row into before/after drop zones instead of swapping on its center.
    recipientDrag:SetAreaIntersectMargin(function() return ROW_HEIGHT / 2 + 0.01 end)
    recipientDrag:SetCursorFactory(function() return "TooltipBackdropTemplate", InitializeDragCursor end)
    recipientDrag:SetPostDrop(SaveRecipientOrder)
    panel:HookScript("OnHide", CancelRecipientDrag)
end

local function InitializeRow(row, data)
    local classic = appliedStyle == "classic"
    if not row.label then
        local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("RIGHT", -44, 0)
        label:SetJustifyH("LEFT")
        label:SetWordWrap(false)
        row.label = label
        local toggle = row:CreateTexture(nil, "ARTWORK")
        toggle:SetSize(12, 12)
        toggle:SetPoint("LEFT", 5, 0)
        row.sectionToggle = toggle
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight", "ADD")
        if classic then
            row:GetHighlightTexture():SetVertexColor(0.65, 0.48, 0.24)
            local rule = row:CreateTexture(nil, "BACKGROUND")
            rule:SetPoint("BOTTOMLEFT", 5, 0)
            rule:SetPoint("BOTTOMRIGHT", -2, 0)
            rule:SetHeight(1)
            rule:SetColorTexture(0.72, 0.54, 0.27, 0.32)
            row.sectionRule = rule
        end
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, button)
            local section = self.section
            if section then
                if button == "LeftButton" then
                    db.collapsed[section] = not db.collapsed[section] or nil
                    RenderList()
                end
                return
            end
            local item = self.recipient
            if not item then return end
            if button == "RightButton" then
                if item.favorite then
                    HideTooltip(self)
                    AssignClass(self, item.entry)
                end
            else
                SetRecipient(item.entry.name)
            end
        end)
        row:SetScript("OnEnter", function(self)
            local item = self.recipient
            if item then
                local actions = "Click to address mail. Drag to reorder."
                if item.favorite then actions = actions .. "\nRight-click to set class." end
                ShowTooltip(self, item.entry.name, actions)
            end
        end)
        row:SetScript("OnLeave", HideTooltip)

        local remove = CreateFrame("Button", nil, row, not classic and "UIPanelCloseButton" or nil)
        remove:SetSize(20, 20)
        remove:SetPoint("RIGHT", -1, 0)
        if classic then
            remove:SetNormalAtlas("common-search-clearbutton")
            DecorateIcon(remove, 12):SetVertexColor(0.93, 0.80, 0.59)
        end
        remove:SetScript("OnClick", function(self)
            local item = row.recipient
            if not item then return end
            HideTooltip(self)
            if item.favorite then db.favorites[item.key] = nil end
            local alt = db.alts[item.key]
            if alt then alt.removed = true end
            db.nicknames[item.key] = nil
            RenderList()
        end)
        remove:SetScript("OnEnter", function(self)
            if row.recipient then ShowTooltip(self, "Remove " .. row.recipient.entry.name) end
        end)
        remove:SetScript("OnLeave", HideTooltip)
        row.remove = remove

        local note = CreateFrame("Button", nil, row)
        note:SetSize(20, 20)
        note:SetPoint("RIGHT", remove, "LEFT", 0, 0)
        if classic then
            note:SetNormalTexture("Interface\\FriendsFrame\\UI-FriendsFrame-Note")
            DecorateIcon(note, 14, 12):SetVertexColor(0.96, 0.79, 0.44)
        else
            note:SetNormalTexture("Interface\\Icons\\INV_Misc_Note_01")
            DecorateIcon(note, 13):SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
        note:SetScript("OnClick", function(self)
            local item = row.recipient
            if item then
                HideTooltip(self)
                StaticPopup_Show(NICKNAME_DIALOG, item.entry.name, nil, item)
            end
        end)
        note:SetScript("OnEnter", function(self)
            if row.recipient then ShowTooltip(self, "Edit nickname", row.recipient.entry.name) end
        end)
        note:SetScript("OnLeave", HideTooltip)
        row.noteButton = note
        if activeSkin then
            activeSkin.Font(label)
            activeSkin.CloseButton(remove)
        end
    end

    row.recipient = data.entry and data or nil
    row.section = data.section
    row:EnableMouse(data.entry ~= nil or data.section ~= nil)
    row.sectionToggle:SetShown(data.section ~= nil)
    row.label:SetPoint("LEFT", data.section and 22 or 5, 0)
    row.remove:SetShown(data.entry ~= nil)
    row.noteButton:SetShown(data.entry ~= nil)
    if classic then row.sectionRule:SetShown(data.heading ~= nil) end
    if data.entry then
        local alt = db.alts[data.key]
        local class = data.entry.override or (alt and alt.class) or data.entry.class
        local color = RAID_CLASS_COLORS[class]
        local nickname = db.nicknames[data.key]
        row.label:SetText(nickname and nickname:gsub("|", "||") or data.entry.name)
        if color then
            row.label:SetTextColor(color.r, color.g, color.b)
        else
            row.label:SetTextColor(1, 1, 1)
        end
    elseif data.heading then
        row.sectionToggle:SetTexture(db.collapsed[data.section]
            and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
        row.label:SetText(data.heading)
        row.label:SetTextColor(1, 0.82, 0)
    else
        row.label:SetText(data.note)
        row.label:SetTextColor(0.7, 0.7, 0.7)
    end
end

local function GetStyle()
    return db.style or (C_AddOns.IsAddOnLoaded("EllesmereUI") and "ellesmere" or "classic")
end

local function UpdateStatus()
    if GetStyle() ~= appliedStyle then
        status:SetText("Style saved. Reload UI to apply.")
    else
        status:SetText(db.unlocked and DRAG_HINT or INPUT_HINT)
    end
end

local function AddFavorite()
    local name = strtrim(input:GetText()):gsub("%s+", " ")
    if not IsFullName(name) then
        status:SetText(INPUT_HINT)
        return
    end
    local key = strlower(name)
    if key == playerKey then
        status:SetText("You can't mail your current character.")
        return
    end
    local favorite = db.favorites[key] or { name = name }
    local class = selectedSuggestion and selectedSuggestion.key == key and selectedSuggestion.class
    if not class then
        local isPlayer = UnitIsPlayer("target")
        if not issecretvalue(isPlayer) and isPlayer then
            local target = FullName("target")
            if target and strlower(target) == key then class = ClassFor("target") end
        end
    end
    favorite.class = class or favorite.class
    db.favorites[key] = favorite
    selectedSuggestion = nil
    input:SetText("")
    input:ClearFocus()
    UpdateStatus()
    RenderList()
end

local PlacePanel

local function StopMove()
    if not moving then return end
    panel:StopMovingOrSizing()
    panel:SetUserPlaced(false)
    moving = nil
    db.position = { x = panel:GetLeft() - UIParent:GetLeft(), y = panel:GetTop() - UIParent:GetTop() }
end

local function ApplyLock()
    panel:SetMovable(db.unlocked == true)
    dragHeader:EnableMouse(db.unlocked == true)
end

local function ShowOptions(owner)
    HideTooltip(owner)
    MenuUtil.CreateContextMenu(owner, function(_, menu)
        menu:CreateTitle("Style")
        local function IsSelected(style) return (db.style or "auto") == style end
        local function SetStyle(style)
            db.style = style ~= "auto" and style or nil
            UpdateStatus()
        end
        menu:CreateRadio("Automatic", IsSelected, SetStyle, "auto")
        menu:CreateRadio("Classic", IsSelected, SetStyle, "classic")
        menu:CreateRadio("Ellesmere", IsSelected, SetStyle, "ellesmere")
        menu:CreateDivider()
        menu:CreateButton(db.unlocked and "Lock Frame" or "Unlock Frame", function()
            StopMove()
            db.unlocked = not db.unlocked
            ApplyLock()
            UpdateStatus()
        end)
        if db.position then
            menu:CreateButton("Reset Position", function()
                StopMove()
                db.position = nil
                PlacePanel()
            end)
        end
        local clear = menu:CreateButton("Clear All Favorites", function() StaticPopup_Show(CLEAR_DIALOG) end)
        clear:SetEnabled(next(db.favorites) ~= nil)
    end)
end

local function BuildPanel()
    appliedStyle = GetStyle()
    local ellesmere = appliedStyle == "ellesmere"
    activeSkin = ellesmere and providerSkin and providerSkin.IsEnabled() and providerSkin or nil
    panel = CreateFrame("Frame", "EasyAltMailerPanel", UIParent, not activeSkin and "BackdropTemplate" or nil)
    panel:Hide()
    panel:SetSize(WIDTH, HEIGHT)
    panel:SetFrameStrata(MailFrame:GetFrameStrata())
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)

    dragHeader = CreateFrame("Frame", nil, panel)
    dragHeader:SetPoint("TOPLEFT", 10, -5)
    dragHeader:SetPoint("TOPRIGHT", -40, -5)
    dragHeader:SetHeight(26)
    dragHeader:RegisterForDrag("LeftButton")
    dragHeader:SetScript("OnDragStart", function()
        if not db.unlocked then return end
        panel:StartMoving()
        moving = true
    end)
    dragHeader:SetScript("OnDragStop", StopMove)
    ApplyLock()

    local title = dragHeader:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if ellesmere then
        title:SetPoint("LEFT", 5, 0)
    else
        local mailIcon = dragHeader:CreateTexture(nil, "ARTWORK")
        mailIcon:SetTexture("Interface\\MailFrame\\Mail-Icon")
        mailIcon:SetSize(20, 20)
        mailIcon:SetPoint("LEFT", 3, 0)
        title:SetPoint("LEFT", mailIcon, "RIGHT", 6, 0)
    end
    title:SetText("Recipients")

    local gear = CreateFrame("Button", nil, panel)
    gear:SetSize(24, 24)
    gear:SetPoint("TOPRIGHT", -11, -6)
    gear:SetNormalAtlas("OptionsIcon-Brown")
    DecorateIcon(gear, 16):SetDesaturated(ellesmere)
    gear:SetScript("OnClick", ShowOptions)
    gear:SetScript("OnEnter", function(self) ShowTooltip(self, "Recipient options") end)
    gear:SetScript("OnLeave", HideTooltip)

    scroll = CreateFrame("Frame", nil, panel, "WowScrollBoxList")
    scroll:SetPoint("TOPLEFT", 12, -36)
    scroll:SetPoint("BOTTOMRIGHT", -26, 59)
    local bar = CreateFrame("EventFrame", nil, panel, "WowTrimScrollBar")
    local barOffset = ellesmere and 2 or 0
    if not ellesmere then bar:SetWidth(18) end
    bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", barOffset, 0)
    bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", barOffset, 0)
    StyleScrollBar(bar, ellesmere)
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_HEIGHT)
    view:SetElementInitializer("Button", InitializeRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(scroll, bar, view)
    ScrollUtil.AddManagedScrollBarVisibilityBehavior(scroll, bar)
    SetupRecipientDrag()

    local add = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    add:SetSize(46, 22)
    add:SetPoint("BOTTOMRIGHT", -12, 30)
    add:SetText("Add")
    add:SetScript("OnClick", AddFavorite)

    input = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    input:SetSize(134, 22)
    input:SetPoint("BOTTOMLEFT", 19, 30)
    input:SetAutoFocus(false)
    input:SetMaxLetters(77)
    input:SetScript("OnEnterPressed", AddFavorite)
    input:SetScript("OnEscapePressed", input.ClearFocus)
    SetupSuggestions()

    status = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    status:SetPoint("BOTTOMLEFT", 15, 12)
    status:SetPoint("BOTTOMRIGHT", -12, 12)
    status:SetJustifyH("LEFT")
    status:SetWordWrap(false)
    UpdateStatus()

    if activeSkin then
        activeSkin.Shell(panel, { noTopBar = true })
        activeSkin.Font(title, 1, 1, 1)
        activeSkin.Font(status)
        activeSkin.Button(add)
        activeSkin.EditBox(input)
    elseif ellesmere then
        panel:SetBackdrop(ELLESMERE_BACKDROP)
        panel:SetBackdropColor(0.075, 0.075, 0.08, 0.98)
        panel:SetBackdropBorderColor(0.22, 0.22, 0.24, 1)
        title:SetTextColor(1, 1, 1)
    else
        panel:SetBackdrop(CLASSIC_BACKDROP)
        panel:SetBackdropColor(0.53, 0.43, 0.33, 1)
        panel:SetBackdropBorderColor(0.87, 0.76, 0.59, 1)
        status:SetTextColor(0.82, 0.75, 0.62)
    end
end

PlacePanel = function()
    if moving then return end
    panel:ClearAllPoints()
    if db.position then
        panel:SetPoint("TOPLEFT", UIParent, "TOPLEFT", db.position.x, db.position.y)
        return
    end
    -- An open letter occupies the mailbox's right edge on Forever.
    local anchor = OpenMailFrame:IsVisible() and OpenMailFrame or MailFrame
    local right = anchor:GetRight()
    local screenRight = UIParent:GetRight()
    local left = MailFrame:GetLeft()
    local scale = panel:GetEffectiveScale()
    if right and screenRight and left and right * anchor:GetEffectiveScale() + (WIDTH + GAP) * scale > screenRight * UIParent:GetEffectiveScale()
        and left * MailFrame:GetEffectiveScale() >= (WIDTH + GAP) * scale then
        panel:SetPoint("TOPRIGHT", MailFrame, "TOPLEFT", -GAP, 0)
    else
        panel:SetPoint("TOPLEFT", anchor, "TOPRIGHT", GAP, 0)
    end
end

local syncQueued
local function QueueSync()
    if syncQueued then return end
    syncQueued = true
    -- Keep rendering and layout out of Blizzard's mail frame scripts.
    C_Timer.After(0, function()
        syncQueued = false
        if not MailFrame:IsVisible() then
            if panel and panel:IsShown() then
                StopMove()
                StaticPopup_Hide(NICKNAME_DIALOG)
                StaticPopup_Hide(CLEAR_DIALOG)
                input:ClearFocus()
                panel:Hide()
            end
            return
        end
        local firstOpen = not panel
        if firstOpen then BuildPanel() end
        PlacePanel()
        panel:Show()
        if firstOpen then RenderList() end
    end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, event, name)
    if event == "PLAYER_LOGIN" then
        EasyAltMailerDB = EasyAltMailerDB or { alts = {}, favorites = {} }
        db = EasyAltMailerDB
        db.nicknames = db.nicknames or {}
        db.collapsed = db.collapsed or {}
        RecordPlayer()
        self:UnregisterEvent(event)
    elseif name ~= "Blizzard_MailFrame" then
        return
    end
    if db and MailFrame and OpenMailFrame then
        self:UnregisterEvent("ADDON_LOADED")
        MailFrame:HookScript("OnShow", QueueSync)
        MailFrame:HookScript("OnHide", QueueSync)
        OpenMailFrame:HookScript("OnShow", QueueSync)
        OpenMailFrame:HookScript("OnHide", QueueSync)
        if MailFrame:IsVisible() then QueueSync() end
    end
end)

if EllesmereUI and EllesmereUI.RegisterSkin then
    EllesmereUI.RegisterSkin(addonName, function(skin) providerSkin = skin end)
end
