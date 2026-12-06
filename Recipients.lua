local _, addon = ...
local Recipients = {}
addon.Recipients = Recipients

local db, playerKey

function Recipients.FullName(unit)
    local first, surname = (UnitNameUnmodified or UnitName)(unit)
    if issecretvalue(first) or issecretvalue(surname) or not first or first == UNKNOWNOBJECT then return end
    if not surname or surname == "" then return first end
    local tail = " " .. surname
    return first:sub(-#tail) == tail and first or first .. tail
end

function Recipients.ClassFor(unit)
    local _, class = UnitClass(unit)
    if not issecretvalue(class) then return class end
end

function Recipients.NormalizeName(text)
    return (strtrim(text):gsub("%s+", " "))
end

function Recipients.IsFullName(name)
    return name:match("^%S+ %S+$") and not name:find("[%c|]")
end

function Recipients.Initialize(saved)
    db = saved
    db.nicknames = db.nicknames or {}
    db.collapsed = db.collapsed or {}
    local name = Recipients.FullName("player")
    playerKey = name and strlower(name)
    if not playerKey then return end
    local alt = db.alts[playerKey] or {}
    alt.name = name
    alt.class = Recipients.ClassFor("player") or alt.class
    db.alts[playerKey] = alt
end

function Recipients.IsCurrentPlayer(key)
    return key == playerKey
end

function Recipients.HasFavorite(key)
    return not not db.favorites[key]
end

function Recipients.HasFavorites()
    return next(db.favorites) ~= nil
end

function Recipients.AddFavorite(key, name, class)
    local favorite = db.favorites[key] or { name = name }
    if not class then
        local isPlayer = UnitIsPlayer("target")
        if not issecretvalue(isPlayer) and isPlayer then
            local target = Recipients.FullName("target")
            if target and strlower(target) == key then class = Recipients.ClassFor("target") end
        end
    end
    favorite.class = class or favorite.class
    db.favorites[key] = favorite
end

function Recipients.ClearFavorites()
    for key in pairs(db.favorites) do
        local alt = db.alts[key]
        if not alt or alt.removed then db.nicknames[key] = nil end
    end
    wipe(db.favorites)
end

function Recipients.Remove(item)
    local key = item.key
    if item.favorite then db.favorites[key] = nil end
    local alt = db.alts[key]
    if alt then alt.removed = true end
    db.nicknames[key] = nil
end

function Recipients.IsCurrent(item)
    local group = item.favorite and db.favorites or db.alts
    return group[item.key] == item.entry and not item.entry.removed
end

function Recipients.GetNickname(key)
    return db.nicknames[key]
end

function Recipients.SetNickname(key, text)
    local nickname = strtrim((text:gsub("%c", " ")))
    db.nicknames[key] = nickname ~= "" and nickname or nil
end

function Recipients.GetClass(item)
    local alt = db.alts[item.key]
    return item.entry.override or (alt and alt.class) or item.entry.class
end

function Recipients.SetClass(entry, class)
    entry.override = class or nil
end

function Recipients.IsCollapsed(section)
    return db.collapsed[section]
end

function Recipients.ToggleSection(section)
    db.collapsed[section] = not db.collapsed[section] or nil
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

function Recipients.BuildRows()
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
    return rows
end

function Recipients.SaveOrder(favorite, keys)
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

    for index, key in ipairs(keys) do
        group[key].order = slots[index]
    end
end
