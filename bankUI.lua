-- Casino Bank | terminal layout. One character per cell, CC's Latin-1 glyphs.
-- Draw into rows and only blit changed rows, including during animations.
local ink, base, surface, raised = "f", "7", "b", "9"
local white, dim, mint, aqua, violet = "0", "8", "5", "3", "2"
local rose, amber, teal, deep, plum, wine = "6", "4", "d", "c", "a", "e"
local palette = {
    0xf1f6ff, 0xf5a762, 0xc3acf9, 0x85e2ff,
    0xffcb70, 0x65efc3, 0xff9198, 0x101725,
    0xa2b4cf, 0x293953, 0x433567, 0x1b2840,
    0x21564f, 0x40ceb6, 0x582e42, 0x08121e,
}
if term.isColor() then
    for i, rgb in ipairs(palette) do term.setPaletteColor(2^(i - 1), rgb) end
end

local W, H, L, R, width, half
local rows, previous, buttons, focus, flash, cursor = {}, {}
local function put(x, y, text, fg, bg)
    if y < 1 or y > H or x > W or x < 1 then return end
    local row = rows[y]
    local str = tostring(text):sub(1, W - x + 1)
    local after = x + #str
    row[1] = row[1]:sub(1, x - 1)..str..row[1]:sub(after)
    row[2] = row[2]:sub(1, x - 1)..(fg or white):rep(#str)..row[2]:sub(after)
    if bg then row[3] = row[3]:sub(1, x - 1)..bg:rep(#str)..row[3]:sub(after) end
end

local function fill(x, y, w, h, bg)
    for i = 0, h - 1 do put(x, y + i, (" "):rep(w), white, bg) end
end

local function center(x, y, w, text, fg)
    text = text:sub(1, w)
    put(x + math.floor((w - #text) / 2), y, text, fg)
end

local function right(x, y, text, fg)
    put(x - #text + 1, y, text, fg)
end

local function money(v)
    local integer, decimals = string.format("%.2f", math.abs(v)):match("^(%d+)%.(%d+)$")
    integer = integer:reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", "")
    return (v < 0 and "-" or "")..integer..","..decimals.." $"
end

local function region(action, x, y, w, h)
    buttons[#buttons+1] = {id=action, x=x, y=y, w=w, h=h}
    return focus == action
end

local function button(id, x, y, w, h, label, bg, fg)
    local active = region(id, x, y, w, h)
    local pressed = id == flash
    fill(x, y, w, h, pressed and mint or active and white or bg or surface)
    center(x, y + math.floor(h / 2), w, label, (active or pressed) and ink or fg or white)
    if active and #label + 2 <= w then put(x, y + math.floor(h / 2), ">", ink) end
end

local function pair(y, h, a, b)
    button(a[1], L, y, half, h, a[2], a[3], a[4])
    button(b[1], L + half + 1, y, width-half-1, h, b[2], b[3], b[4])
end

local function field(x, y, w, text, placeholder, mask)
    fill(x, y, w, 1, raised)
    put(x, y, "\149", mint)
    local t = mask and ("*"):rep(#text) or text
    if #t > w - 4 then t = t:sub(-(w - 4)) end
    put(x+2, y, t == "" and placeholder:sub(1, w-3) or t, t == "" and dim or white)
    cursor = {x + 2 + #t, y}
end

-- A sweeping light travels across a folded ribbon on the right of each card.
local function ribbon(tick, y, h, size)
    local shine = math.floor(tick / 2) % (size + h + 18)
    for dy = 0, h - 1 do
        for dx = 0, size - 1 do
            local d = dx - math.abs(dy - math.floor(h/2)) * 2
            local color = d >= 10 and deep or d >= 6 and teal or d >= 4 and deep or d >= 0 and teal
            if color then
                if dx + dy == shine then color = color == deep and teal or mint end
                put(R - size + 1 + dx, y + dy, " ", white, color)
            end
        end
    end
end

local function fit(text, room)
    if room <= 3 then return text:sub(1, math.max(0, room)) end
    if #text <= room then return text end
    return text:sub(1, room-3).."..."
end

local function card(s, label, value, caption, name)
    fill(L, 3, width, 5, mint)
    ribbon(s.tick, 3, 5, 16)
    put(L+2, 4, label, ink)
    put(L+2, 6, value, ink)
    if name then put(L+2, 5, name, ink, mint) end
    if caption then
        local n = #caption
        local y = name and 4 or 5
        fill(R-n-2, y, n+2, 1, ink)
        put(R-n-1, y, caption, mint)
    end
end

local function header(s, title, back)
    fill(1, 1, W, 1, surface)
    if back then
        button("back", L, 1, 10, 1, "< "..back, raised, aqua)
        put(L+12, 1, title, white)
    else
        put(L, 1, " // ", ink, mint)
        put(L+5, 1, "CASINO BANK", white)
    end
    if s.unlocked then
        button("lock", R-8, 1, 9, 1, "Sperren", raised, white)
        if not back then
            local status = s.online and "ONLINE" or "LOKAL"
            local id = "#"..os.getComputerID()
            if #id + #status + 29 <= width then status = id.."  "..status end
            right(R-11, 1, status, s.online and mint or amber)
        end
    else
        right(R, 1, "ADMIN", dim)
    end
end

local function footer(s, hint)
    local msg = s.message or hint or ""
    local fg = s.message and (s.problem and rose or mint) or dim
    if s.message then fill(L, H, width, 1, s.problem and wine or deep) end
    center(L, H, width, msg, fg)
end

local function login(s)
    header(s)
    card(s, "CASINO BANK   /   ADMIN", s.setup and "Zugang einrichten" or "Konsole gesperrt")
    local prompt = s.setup and (s.first and "Passwort wiederholen" or "Neues Passwort  /  mind. 8 Zeichen")
        or "Admin-Passwort"
    put(L+2, 9, prompt, dim)
    field(L+2, 10, width-4, s.input, "Passwort eingeben", true)
    if s.progress then
        local length = math.floor((width-4)*s.progress)
        fill(L+2, 13, width-4, 3, surface)
        fill(L+2, 13, length, 3, deep)
        center(L+2, 14, width-4, "Pr\252fung  "..math.floor(s.progress*100).."%", mint)
        cursor = nil
    else
        local label = s.setup and (s.first and "Zugang anlegen" or "Weiter") or "Entsperren"
        button("submit", L+2, 13, width-4, 3, label.."  >", mint, ink)
    end
    footer(s, s.setup and "Nur f\252r den Bankcomputer" or "Mit Enter best\228tigen")
end

local function home(s)
    header(s)
    card(s, "GESAMTGUTHABEN", money(s.total), #s.cards.." aktiv")
    pair(9, 3, {"scan","Karte lesen  >",deep,mint},{"create","+  Konto anlegen",plum,violet})
    pair(13, 3, {"list","Aktive ID-Karten",raised,white},{"log","Protokoll",surface,aqua})
    local renameX = s.disk and R-20 or R-10
    button("rename", renameX, 17, 10, 1, "Rename", plum, violet)
    if s.disk then
        local name = s.diskName or "Ohne Namen"
        put(L, 17, fit("#"..s.disk.."  "..name, renameX-L-1), mint)
        button("eject", R-9, 17, 10, 1, "Auswerfen", surface, amber)
    else
        put(L+1, 17, s.drive and "Karte einlegen zum \214ffnen" or "Kein Laufwerk verbunden", s.drive and aqua or amber)
    end
    footer(s, s.skipped > 0 and (s.skipped.." Kontodateien nicht lesbar") or "Pfeiltasten + Enter    /    F12 sperrt")
end

local function waiting(s)
    header(s, s.create and "Konto anlegen" or "Karte lesen", "Start")
    fill(L, 4, width, 10, surface)
    local x = math.floor((W-14)/2)
    local offset = math.floor(1.5 + 1.5 * math.sin(s.tick * 0.4))
    fill(x, 5+offset, 15, 4, mint)
    fill(x, 6+offset, 15, 1, deep)
    put(x+1, 7+offset, "ID", ink)
    fill(x-2, 10, 19, 1, ink)
    center(L, 12, width, s.drive and "Bitte Karte einlegen" or "Laufwerk fehlt", white)
    button("backWait", L, 16, width, 1, "Abbrechen")
    footer(s, "Laufwerk  /  "..s.driveName)
end

local function pager(s)
    local y = H-2
    if s.pageNo > 1 then button("prev", L, y, 10, 1, "< Zur\252ck", raised, aqua) end
    if s.pageNo < s.pages then button("next", R-9, y, 10, 1, "Weiter >", raised, aqua) end
    center(L+10, y, width-20, s.pageNo.." / "..s.pages, dim)
end

local function list(s)
    header(s, s.renameList and "Rename" or "Aktive ID-Karten", "Start")
    field(L, 3, width-18, s.input, "ID oder Name suchen", false)
    button("sort", R-16, 3, 17, 1, s.byMoney and "Guthaben  v" or "Karten-ID  ^", plum, violet)
    local nameX = L + 9
    for n = 1, s.perPage do
        local item = s.filtered[(s.pageNo-1)*s.perPage+n]
        if item then nameX = math.max(nameX, L+4+#tostring(item.id)) end
    end
    put(L+1, 5, "ID", dim)
    put(nameX, 5, "NAME", dim)
    right(R-3, 5, "GUTHABEN", dim)
    for n = 1, s.perPage do
        local item = s.filtered[(s.pageNo-1)*s.perPage+n]
        if not item then break end
        local y = 5+n
        local active = region("id"..item.id, L, y, width, 1)
        fill(L, y, width, 1, active and mint or n%2==1 and surface or base)
        put(L+1, y, "#"..item.id, active and ink or white)
        local amount = money(item.balance)
        put(nameX, y, fit(item.name or "Ohne Namen", R-3-#amount-nameX), active and ink or item.name and white or dim)
        right(R-3, y, amount, active and ink or mint)
        put(R-1, y, ">", active and ink or dim)
    end
    if #s.filtered == 0 then
        center(L, 9, width, s.input == "" and "Keine aktiven Karten" or "Keine passende ID", dim)
    end
    pager(s)
    footer(s, s.renameList and "Karte zum Umbenennen ausw\228hlen" or
        s.skipped > 0 and s.skipped.." Kontodateien nicht lesbar" or "Karte ausw\228hlen zum Bearbeiten")
end

local function detail(s)
    header(s, "Konto", s.physical and "Start" or "Liste")
    card(s, "KARTE  #"..s.id, money(s.balance), s.physical and "Laufwerk" or "Liste", s.name or "Ohne Namen")
    if s.physical then
        button("eject", R-10, 7, 11, 1, "Auswerfen", deep, white)
    end
    put(L, 9, "Betrag", white)
    field(L+8, 9, width-14, s.input, "0,00 $", false)
    button("clear", R-4, 9, 5, 1, "C", surface, rose)
    local quick = {"+10", "+50", "+100", "+500", "Max."}
    for i, label in ipairs(quick) do
        local x = math.floor((i-1)*(width+1)/5)
        local last = math.floor(i*(width+1)/5)
        button("add"..i, L+x, 11, last-x-1, 1, label, surface, aqua)
    end
    pair(13, 3, {"dep","+ Einzahlen",mint,ink},{"wit","- Abbuchen",wine,rose})
    local compact = width < 43
    local actions = {{"tra",compact and "Transfer" or "\220berweisen",aqua},
        {"pin",compact and "Neue PIN" or "PIN \228ndern",violet}}
    actions[#actions+1] = {"rename","Rename",white}
    actions[#actions+1] = {"delete","L\246schen",rose}
    for i, item in ipairs(actions) do
        local x = math.floor((i-1)*(width+1)/#actions)
        local last = math.floor(i*(width+1)/#actions)
        button(item[1], L+x, 17, last-x-1, 1, item[2], surface, item[3])
    end
    footer(s, "Betrag eingeben und Aktion w\228hlen")
end

local verbs = {dep="Einzahlen", wit="Abbuchen", tra="\220berweisen", cre="Anlegen",
    pin="PIN \228ndern", delete="L\246schen", bal="Abfrage", rename="Rename"}
local function form(s)
    local mode = s.page
    local isPin = mode == "pin" or mode == "cre"
    header(s, verbs[mode], "Zur\252ck")
    local value = mode == "cre" and "Neues Konto" or s.balance and money(s.balance) or "Ohne Konto"
    card(s, "KARTE  #"..s.id, value, nil, s.name or "Ohne Namen")
    local labels = {
        pin = "Neue PIN  /  5 Ziffern",
        cre = "PIN vergeben  /  5 Ziffern",
        tra = "Ziel-ID f\252r "..money(s.amount or 0),
        delete = "Zum L\246schen DELETE eingeben",
        rename = "Neuer Kartenname  /  max. 32 Zeichen",
    }
    put(L+1, 9, s.first and "PIN wiederholen" or labels[mode], mode == "delete" and rose or dim)
    field(L+1, 10, width-2, s.input, isPin and "_ _ _ _ _" or "", isPin)
    local label = (isPin and not s.first or mode == "tra") and "Weiter" or verbs[mode]
    if mode == "rename" then label = "Speichern" end
    pair(13, 3, {"cancel","Abbrechen"}, {"submit",label,mode=="delete" and rose or mint,ink})
    footer(s, mode == "delete" and "Konto und Guthaben gehen verloren!" or
        mode == "cre" and "Startguthaben  0,00 $" or
        mode == "rename" and s.balance and "Anzeigename auf dem Leaderboard" or "Mit Enter best\228tigen")
end

local function confirm(s)
    header(s, "Buchung pr\252fen", "Zur\252ck")
    local positive = s.action == "dep"
    local title = verbs[s.action].."  /  #"..s.id
    if s.target then title = "Transfer  #"..s.id.." > #"..s.target end
    fill(L, 3, width, 9, surface)
    put(L+2, 4, title, white)
    local name = s.name or "Ohne Namen"
    if s.target then
        local room = math.floor((width-7)/2)
        name = fit(name, room).." > "..fit(s.targetName or "Ohne Namen", room)
    end
    put(L+2, 5, name, aqua)
    put(L+2, 6, "Bisher", dim)
    right(R-2, 6, money(s.expected), white)
    put(L+2, 7, "Betrag", dim)
    right(R-2, 7, (positive and "+ " or "- ")..money(s.amount), positive and mint or rose)
    fill(L, 9, width, 3, deep)
    put(L+2, 10, "Danach", mint)
    right(R-2, 10, money(s.expected + (positive and s.amount or -s.amount)), mint)
    pair(13, 3, {"cancel","Abbrechen"}, {"submit","Jetzt buchen",positive and mint or rose,ink})
    footer(s, "Bitte ID und Betrag pr\252fen")
end

local function logView(s)
    header(s, "Protokoll", "Start")
    put(L, 3, "ZEIT   AKTION       ID", dim)
    right(R, 3, "BETRAG", dim)
    for n = 1, s.perPage do
        local e = s.log[(s.pageNo-1)*s.perPage+n]
        if not e then break end
        local y = 4+n
        fill(L, y, width, 1, n%2==1 and surface or base)
        local fg = not e.result and rose or e.admin and mint or white
        put(L, y, e.time, dim)
        put(L+6, y, e.admin and "*" or " ", fg)
        put(L+7, y, (verbs[e.type] or "-"):sub(1,10), fg)
        put(L+18, y, "#"..e.id, fg)
        local suffix = e.result and e.amount and money(e.amount) or e.result and "OK" or "Fehler"
        if #suffix > width - 20 - #e.id then suffix = "..."..suffix:sub(-(width-23-#e.id)) end
        right(R, y, suffix, fg)
    end
    if #s.log == 0 then center(L, 9, width, "Keine Eintr\228ge", dim) end
    pager(s)
    footer(s, "* Admin    /    Neueste zuerst")
end

local function maintenance(s)
    header(s, "Wartung", "Start")
    center(L, 3, width, "Bank-ID  #"..os.getComputerID(), aqua)
    fill(L, 4, width, 7, surface)
    center(L, 5, width, "Bankdienst beenden?", amber)
    center(L, 7, width, "Die Automaten gehen offline.", white)
    center(L, 9, width, "CraftOS gibt den Computer frei.", white)
    pair(13, 3, {"cancel","Abbrechen"}, {"stop","Zu CraftOS",wine,rose})
    footer(s, "Mit reboot die Bank neu starten")
end

local screens = {login=login, home=home, wait=waiting, list=list, detail=detail,
    confirm=confirm, log=logView, cre=form, pin=form, tra=form, delete=form, rename=form,
    maintenance=maintenance}

return function(s)
    W, H = term.getSize()
    width = math.min(W-2, 61)
    half = math.floor((width-1)/2)
    L = math.floor((W-width)/2)+1
    R = L+width-1
    focus, buttons, rows, cursor = s.focus, {}, {}, nil
    flash = s.flashUntil and s.tick < s.flashUntil and s.flash
    for y = 1, H do rows[y] = {(" "):rep(W), white:rep(W), base:rep(W)} end
    if W < 42 or H < 18 then
        center(1, 1, W, "Mindestens 42 x 18 Zeichen", rose)
    else
        screens[s.page](s)
        -- Short page transition which never blocks input.
        local age = s.tick - s.entered
        if age < 4 then fill(L, 2, math.floor(width*(age+1)/4), 1, age < 2 and teal or deep) end
    end
    term.setCursorBlink(false)
    for y, row in ipairs(rows) do
        local old = previous[y]
        if not old or old[1] ~= row[1] or old[2] ~= row[2] or old[3] ~= row[3] then
            term.setCursorPos(1, y)
            term.blit(row[1],row[2],row[3])
        end
    end
    previous = rows
    if cursor then
        term.setTextColor(colors.white)
        term.setCursorPos(cursor[1], cursor[2])
        term.setCursorBlink(true)
    end
    return buttons
end
