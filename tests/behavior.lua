-- Run from the addon root: lua tests/behavior.lua
local function Noop() end
local function Frame()
    return {
        scripts = {}, SetScript = function(self, script, fn) self.scripts[script] = fn end,
        RegisterEvent = Noop, UnregisterEvent = Noop,
    }
end

local events, popup = Frame(), Frame()
function CreateFrame(_, _, _, template)
    if template == "AutoCompletePopupListTemplate" then return popup end
    assert(not template, "unexpected frame template")
    return events
end
StaticPopupDialogs = {}
EventRegistry = { RegisterCallback = Noop }
strlower = string.lower
function strtrim(value) return value:match("^%s*(.-)%s*$") end
function wipe(tbl) for key in pairs(tbl) do tbl[key] = nil end end
function issecretvalue() return false end
function UnitName(unit)
    if unit == "player" then return "Hidden", "Alt" end
    if unit == "target" then return "Guild", "Friend" end
end
function UnitClass(unit) return nil, unit == "target" and "MAGE" or "WARRIOR" end
local targetExists = true
function UnitIsPlayer(unit) return unit == "target" and targetExists end
function IsInRaid() return false end
function GetNumSubgroupMembers() return 0 end
function IsInGuild() return false end

local addon = {}
for line in io.lines("EasyAltMailer.toc") do
    local path = line:match("^([^#]+%.lua)%s*$")
    if path then assert(loadfile(path))("EasyAltMailer", addon) end
end
local recipients, autocomplete = addon.Recipients, addon.Autocomplete
assert(recipients and autocomplete, "recipient and autocomplete behavior unavailable")

EasyAltMailerDB = {
    alts = {
        ["first alt"] = { name = "First Alt", order = 1 },
        ["hidden alt"] = { name = "Hidden Alt", order = 2 },
        ["last alt"] = { name = "Last Alt", order = 3 },
    },
    favorites = { ["first alt"] = { name = "First Alt" } },
    nicknames = { ["first alt"] = "Shared nickname" },
}
local saved = EasyAltMailerDB
events.scripts.OnEvent(events, "PLAYER_LOGIN")

-- Clearing a favorite must reveal its alt and keep the shared nickname.
local rows = recipients.BuildRows()
assert(rows[2].key == "last alt" and rows[4].key == "first alt" and rows[4].favorite)
local favorite = rows[4]
recipients.ClearFavorites()
rows = recipients.BuildRows()
assert(rows[2].key == "first alt" and not rows[2].favorite)
assert(recipients.GetNickname("first alt") == "Shared nickname")
assert(not recipients.IsCurrent(favorite), "cleared favorites must not accept stale nickname edits")

-- Reordering visible alts must not change the current character's saved slot.
recipients.SaveOrder(false, { "last alt", "first alt" })
assert(saved.alts["last alt"].order == 1 and saved.alts["hidden alt"].order == 2
    and saved.alts["first alt"].order == 3)
rows = recipients.BuildRows()
assert(rows[2].key == "last alt" and rows[3].key == "first alt")

-- Unlike Clear All, removing one favorite also hides its alt across logins.
recipients.AddFavorite("first alt", "First Alt", nil)
rows = recipients.BuildRows()
recipients.Remove(rows[4])
recipients.Initialize(saved)
rows = recipients.BuildRows()
assert(rows[2].key == "last alt" and rows[3] == nil and saved.alts["first alt"].removed)
assert(recipients.GetNickname("first alt") == nil)

-- Choosing a suggestion sets the input and carries its class through focus loss.
local input = Frame()
local function SetText(self, text)
    self.text = text
    self.scripts.OnTextChanged(self, false)
end
local function Blur(self)
    self.focused = false
    self.scripts.OnEditFocusLost(self)
end
input.text, input.focused = "guild", true
input.SetAltArrowKeyMode, input.SetCursorPosition = Noop, Noop
input.SetText, input.ClearFocus = SetText, Blur
function input:HasFocus() return self.focused end
function input:GetText() return self.text end
function input:GetBottom() return 50 end
popup.SetWidth, popup.SetFrameStrata, popup.SetClampedToScreen, popup.Hide = Noop, Noop, Noop, Noop
popup.ClearAllPoints, popup.SetPoint, popup.HighlightResult = Noop, Noop, Noop
function popup:GetHeight() return 25 end
function popup:SetSelectResultCallback(fn) self.select = fn end
function popup:SetResults(_, results) self.results = results end
function popup:ClearResults() self.results = nil end
autocomplete.Attach({}, input, 184)
input.scripts.OnEditFocusGained(input)
popup.select(popup.results[1])
input:ClearFocus()
assert(input:GetText() == "Guild Friend")
assert(autocomplete.GetSelectedClass("guild friend") == "MAGE")
assert(not autocomplete.GetSelectedClass("first alt"))
targetExists = false
recipients.AddFavorite("guild friend", input:GetText(), autocomplete.GetSelectedClass("guild friend"))
assert(saved.favorites["guild friend"].class == "MAGE")
input.scripts.OnTextChanged(input, true)
assert(not autocomplete.GetSelectedClass("guild friend"))
input.focused = true
autocomplete.Clear()
assert(input:GetText() == "" and not input:HasFocus())
print("PASS: favorite overlap and removal, hidden slot ordering, and autocomplete selection")
