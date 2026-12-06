local _, addon = ...
local Recipients = addon.Recipients
local Autocomplete = {}
addon.Autocomplete = Autocomplete

local MAX_SUGGESTIONS = 8
local SUGGESTION_EVENTS = { "PLAYER_TARGET_CHANGED", "GROUP_ROSTER_UPDATE", "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE" }
local input, suggestions, selectedSuggestion
local guildSuggestions = {}

local function Suggestion(name, class, source)
    if not name or not Recipients.IsFullName(name) then return end
    local key = strlower(name)
    if not Recipients.IsCurrentPlayer(key) then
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
    local query = strlower(Recipients.NormalizeName(input:GetText()))
    local seen, results, count = {}, {}, 0
    local function Include(entry)
        if not entry or seen[entry.key] or Recipients.HasFavorite(entry.key) or not entry.key:find(query, 1, true) then return end
        seen[entry.key] = true
        count = count + 1
        if count <= MAX_SUGGESTIONS then results[count] = entry end
    end

    local isPlayer = UnitIsPlayer("target")
    if not issecretvalue(isPlayer) and isPlayer then
        Include(Suggestion(Recipients.FullName("target"), Recipients.ClassFor("target"), "Target"))
    end
    if not IsInRaid() then
        for i = 1, GetNumSubgroupMembers() do
            local unit = "party" .. i
            Include(Suggestion(Recipients.FullName(unit), Recipients.ClassFor(unit), "Party"))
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

function Autocomplete.Attach(panel, editBox, width)
    input = editBox
    suggestions = CreateFrame("Frame", nil, panel, "AutoCompletePopupListTemplate")
    suggestions.maximumEntries = MAX_SUGGESTIONS
    suggestions:SetWidth(width)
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

function Autocomplete.GetSelectedClass(key)
    if selectedSuggestion and selectedSuggestion.key == key then return selectedSuggestion.class end
end

function Autocomplete.Clear()
    selectedSuggestion = nil
    input:SetText("")
    input:ClearFocus()
end
