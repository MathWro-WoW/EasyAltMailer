local addonName, addon = ...
local Recipients, Autocomplete = addon.Recipients, addon.Autocomplete
local WIDTH, HEIGHT, GAP = 220, 260, 8
local ROW_HEIGHT = 22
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

local db
local panel, scroll, input, status
local dragHeader, moving
local recipientDrag
local providerSkin, activeSkin
local appliedStyle

local function CancelRecipientDrag()
    if recipientDrag:GetDragging() then
        recipientDrag:ClearCandidate()
        recipientDrag:AbortDrag()
    end
end

local function RenderList()
    CancelRecipientDrag()
    scroll:SetDataProvider(CreateDataProvider(Recipients.BuildRows()), ScrollBoxConstants.RetainScrollPosition)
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
        box:SetText(Recipients.GetNickname(item.key) or "")
        box:SetFocus()
        box:HighlightText()
    end,
    OnAccept = function(dialog, item)
        if not MailFrame:IsVisible() or not Recipients.IsCurrent(item) then return end
        Recipients.SetNickname(item.key, dialog:GetEditBox():GetText())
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
        Recipients.ClearFavorites()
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
            Recipients.SetClass(entry, class)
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
    local keys = {}
    for _, data in drop.dataProvider:Enumerate() do
        if data.entry and data.favorite == favorite then
            keys[#keys + 1] = data.key
        end
    end
    Recipients.SaveOrder(favorite, keys)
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
                    Recipients.ToggleSection(section)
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
            Recipients.Remove(item)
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
        local color = RAID_CLASS_COLORS[Recipients.GetClass(data)]
        local nickname = Recipients.GetNickname(data.key)
        row.label:SetText(nickname and nickname:gsub("|", "||") or data.entry.name)
        if color then
            row.label:SetTextColor(color.r, color.g, color.b)
        else
            row.label:SetTextColor(1, 1, 1)
        end
    elseif data.heading then
        row.sectionToggle:SetTexture(Recipients.IsCollapsed(data.section)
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
    local name = Recipients.NormalizeName(input:GetText())
    if not Recipients.IsFullName(name) then
        status:SetText(INPUT_HINT)
        return
    end
    local key = strlower(name)
    if Recipients.IsCurrentPlayer(key) then
        status:SetText("You can't mail your current character.")
        return
    end
    Recipients.AddFavorite(key, name, Autocomplete.GetSelectedClass(key))
    Autocomplete.Clear()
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
        clear:SetEnabled(Recipients.HasFavorites())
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
    Autocomplete.Attach(panel, input, WIDTH - 36)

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
        Recipients.Initialize(db)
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
