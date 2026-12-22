-- Local admin console. Rednet packets never enter this state machine.
local draw = dofile("/bankUI.lua")
local sha256 = dofile("/sha256.lua")
local adminFile = "/bank_admin"
local rounds = 10000
local function now() return os.epoch("utc") end

local function verify(password, setup, progress)
    local salt, saved
    if setup then
        salt = ("%d-%.0f-%d-%d"):format(os.getComputerID(), now(), math.random(1000000000), math.random(1000000000))
    else
        local f = assert(fs.open(adminFile, "r"))
        salt, saved = f.readLine(), f.readLine()
        f.close()
        assert(salt and saved and #saved == 64, "Admin file damaged")
    end
    local hash = sha256.pbkdf2(password, salt, rounds, progress)
    local hex = hash:gsub(".", function(c) return string.format("%02x", c:byte()) end)
    if not setup then return hex == saved end
    assert(not fs.exists(adminFile))
    local f = assert(fs.open(adminFile..".new", "w"))
    f.writeLine(salt)
    f.writeLine(hex)
    f.close()
    fs.move(adminFile..".new", adminFile)
    return true
end

-- Project older logs onto an explicit set of display fields. Legacy logs
-- may contain PINs, so never display a raw line, even when decoding fails.
local function history()
    local entries = {}
    for _, path in ipairs({"/log.old", "/log"}) do
        if fs.exists(path) then
            local file = fs.open(path, "r")
            if file then
                while true do
                    local line = file.readLine()
                    if not line then break end
                    local ok, e = pcall(textutils.unserializeJSON, line)
                    if ok and type(e) == "table" and type(e.type) == "string" then
                        local id = tostring(e.account)
                        local amount = tonumber(e.amount)
                        entries[#entries+1] = {
                            id = id:match("^%d+$") and id:sub(1,10) or "?",
                            time = tostring(e.date):match("%d%d:%d%d") or "--:--",
                            type = e.type, result = e.result == true, admin = e.admin == true,
                            amount = amount and amount >= 0 and amount < 1e12 and amount or nil,
                        }
                    end
                end
                file.close()
            end
        end
    end
    local newest = {}
    for i = #entries, 1, -1 do newest[#newest+1] = entries[i] end
    return newest
end

local messages = {
    ["Account not found"]="Konto nicht gefunden",
    ["Invalid account data"]="Kontodatei pr\252fen",
    ["Already an account"]="Konto existiert bereits",
    ["Invalid PIN"]="PIN muss 5 Ziffern haben",
    ["Invalid amount"]="Betrag pr\252fen",
    ["Invalid card ID"]="Ung\252ltige Karten-ID",
    ["Invalid name"]="Name mit 1 bis 32 Zeichen eingeben",
    ["Balance to low"]="Guthaben reicht nicht",
    ["Balance limit"]="Guthaben zu hoch",
    ["Same account"]="Anderes Zielkonto w\228hlen",
    ["Balance changed"]="Saldo ge\228ndert. Bitte erneut pr\252fen.",
}

return function(config, audit)
    local drive = config.drive
    local s, buttons, checking, blockedUntil = {}, {}, nil, 0
    local timer = os.startTimer(0.13)
    local function notice(text, problem)
        s.message, s.problem, s.untilTime = text, problem, now() + 4000
    end
    local function fail(key)
        notice(messages[key] or key, true)
    end
    local function page(name, input)
        s.page, s.input, s.entered = name, input or "", s.tick
        s.focus, s.message, s.first, s.flash = nil, nil, nil, nil
    end
    local function lock()
        checking = nil
        s = {setup = not fs.exists(adminFile), unlocked = false, tick = 0, last = now()}
        page("login")
    end
    local function diskID()
        if peripheral.getType(drive) ~= "drive" then return nil end
        return disk.getID(drive)
    end
    local function updateDrive()
        s.driveName = drive
        s.drive = peripheral.getType(drive) == "drive"
        s.disk = diskID()
        s.diskName = s.disk and (bankAPI.adminName(s.disk) or disk.getLabel(drive)) or nil
    end
    local function diskName(id)
        if not id or diskID() ~= id then return nil end
        local label = disk.getLabel(drive)
        if label and not label:find("%c") and #label <= 32 then
            return label:match("^%s*(%S.-)%s*$")
        end
    end
    local function syncLabel(id, name)
        if diskID() ~= id then return false end
        if disk.getLabel(drive) == name then return true end
        local ok = pcall(disk.setLabel, drive, name)
        return ok and diskID() == id and disk.getLabel(drive) == name
    end
    local function paginate()
        local _, h = term.getSize()
        s.perPage = math.max(1, h - 9)
        local count = s.page == "list" and #s.filtered or #s.log
        s.pages = math.max(1, math.ceil(count / s.perPage))
        s.pageNo = math.min(s.pages, math.max(1, s.pageNo))
    end
    local function filter()
        s.filtered = {}
        local query = s.input:lower()
        for _, item in ipairs(s.cards) do
            if tostring(item.id):find(query, 1, true) or
                (item.name and item.name:lower():find(query, 1, true)) then
                s.filtered[#s.filtered+1] = item
            end
        end
        if s.byMoney then
            table.sort(s.filtered, function(a,b)
                if a.balance == b.balance then return a.id < b.id end
                return a.balance > b.balance
            end)
        end
        paginate()
    end
    local function refresh()
        s.cards, s.total, s.skipped = bankAPI.listAccounts()
        if s.page == "list" then filter() end
    end
    local function home()
        s.id, s.physical, s.amount, s.target, s.balance = nil, false, nil, nil, nil
        s.name, s.renameList, s.renameOrigin = nil, nil, nil
        s.query, s.pageNo, s.log, s.filtered = "", 1, nil, nil
        page("home")
        updateDrive()
        refresh()
    end
    local function openList()
        s.physical, s.id, s.name = false, nil, nil
        page("list", s.query)
        refresh()
    end
    local function detail(input)
        local balance, reason = bankAPI.adminBalance(s.id)
        if not balance then
            if s.physical then home() else openList() end
            fail(reason)
            return
        end
        s.balance, s.amount, s.target = balance, nil, nil
        s.name = bankAPI.adminName(s.id)
        page("detail", input)
    end
    local function scan(create)
        updateDrive()
        if not s.disk then
            s.create = create
            page("wait")
            if s.drive and disk.isPresent(drive) then
                fail("Bitte eine Diskette einlegen")
            end
            return
        end
        s.id, s.physical = s.disk, true
        local balance, reason = bankAPI.adminBalance(s.id)
        local stored, canImport = bankAPI.adminName(s.id)
        local label = canImport and diskName(s.id) or nil
        if balance then
            if label then bankAPI.adminRename(s.id, label) end
            detail()
            if stored and not syncLabel(s.id, stored) then
                fail("Diskettenname konnte nicht gesetzt werden")
            elseif create then notice("Konto existiert bereits") end
        elseif reason == "Account not found" then
            s.name = label
            page("cre")
        else
            home()
            fail(reason)
        end
    end
    local function checkCard()
        if not s.physical or diskID() == s.id then return true end
        home()
        fail("Karte gewechselt. Vorgang abgebrochen.")
        return false
    end
    local function back()
        if s.page == "login" then
            if not checking then page("login") end
        elseif s.page == "detail" and not s.physical then
            openList()
        elseif s.page == "confirm" or s.page == "tra" then
            detail(s.original)
        elseif s.page == "rename" and s.renameOrigin == "list" then
            openList()
        elseif s.page == "pin" or s.page == "delete" or (s.page == "rename" and s.renameOrigin == "detail") then
            detail()
        else
            home()
        end
    end

    local function authenticate()
        if now() < blockedUntil then fail("Kurz warten und erneut versuchen") return end
        local password = s.input
        if s.setup and not s.first then
            if #password < 8 or not password:find("%S") then fail("Mindestens 8 Zeichen") return end
            s.first, s.input, s.message = password, "", nil
            return
        end
        if s.setup and password ~= s.first then
            page("login")
            fail("Passw\246rter stimmen nicht \252berein")
            return
        end
        s.input, s.first, s.progress, s.message = "", nil, 0, nil
        checking = coroutine.create(function()
            return verify(password, s.setup, function(i)
                if i % 100 == 0 then coroutine.yield(i / rounds) end
            end)
        end)
        os.queueEvent("bank_auth")
    end
    local function stepAuth()
        local ok, result = coroutine.resume(checking)
        if not ok then
            lock()
            fail("Admin-Datei pr\252fen")
        elseif coroutine.status(checking) ~= "dead" then
            s.progress = result
            os.queueEvent("bank_auth")
        else
            checking, s.progress = nil, nil
            if result then
                s.unlocked, s.setup, s.last = true, false, now()
                home()
                if s.disk then scan(false) end
            else
                blockedUntil = now() + 2000
                fail("Passwort falsch")
            end
        end
    end

    local function record(kind, label)
        local ok = audit({type = kind, account = s.id, account2 = s.target,
            amount = s.amount, before = s.balance, result = true})
        if kind == "delete" then
            if s.physical then home() else openList() end
        elseif kind == "rename" and s.renameOrigin == "home" then
            home()
        else
            detail()
        end
        if ok then notice(label) else fail("Gespeichert, aber Log nicht verf\252gbar") end
    end
    local function savePin()
        if not s.input:match("^%d%d%d%d%d$") then fail("Invalid PIN") return end
        if not s.first then
            s.first, s.input, s.message = s.input, "", nil
        elseif s.first ~= s.input then
            page(s.page)
            fail("PINs stimmen nicht \252berein")
        else
            local ok, reason
            if s.page == "cre" then
                ok, reason = bankAPI.create(s.id, "server", s.input, s.name)
            else
                ok, reason = bankAPI.adminSetPin(s.id, s.input)
            end
            s.first, s.input = nil, ""
            if ok then
                record(s.page, s.page == "cre" and "Konto angelegt" or "PIN ge\228ndert")
            else
                if reason == "Already an account" then detail() end
                fail(reason)
            end
        end
    end
    local function amount()
        local n = tonumber((s.input:gsub(",", ".")))
        if n and n > 0 and n < 1e12 then return n end
    end
    local function prepare(action)
        local n = amount()
        if not n then fail("Positiven Betrag eingeben") return end
        if action ~= "dep" and n > s.balance then fail("Balance to low") return end
        if action == "dep" and s.balance + n >= 1e12 then fail("Balance limit") return end
        s.original, s.expected, s.action, s.amount = s.input, s.balance, action, n
        page(action == "tra" and "tra" or "confirm")
    end
    local function beginRename(origin)
        s.renameOrigin = origin
        if origin == "home" then
            if not s.disk then
                s.renameList = true
                openList()
                return
            end
            if diskID() ~= s.disk then home() fail("Karte erneut einlegen") return end
            s.id, s.physical = s.disk, true
            s.balance = bankAPI.adminBalance(s.id)
            s.name = bankAPI.adminName(s.id) or diskName(s.id)
        end
        page("rename")
    end
    local function rename()
        local name = s.input:match("^%s*(%S.-)%s*$")
        if not name then fail("Invalid name") return end
        -- An unissued floppy can still be labelled before creating its account.
        if s.balance == nil then
            if syncLabel(s.id, name) then record("rename", "Karte umbenannt")
            else fail("Umbenennen fehlgeschlagen") end
            return
        end
        local ok, err = bankAPI.adminRename(s.id, name)
        if not ok then fail(err) return end
        local present = diskID() == s.id
        local synced = present and syncLabel(s.id, name)
        s.renameList = false
        if not tostring(s.id):find(s.query, 1, true) and not name:lower():find(s.query:lower(), 1, true) then
            s.query, s.pageNo = "", 1
        end
        record("rename", synced and "Karte umbenannt" or "Name gespeichert. Karte sp\228ter einlegen.")
        if present and not synced then fail("Name gespeichert. Diskette pr\252fen.") end
    end
    local function submit()
        if s.page == "login" then
            authenticate()
        elseif s.page == "cre" or s.page == "pin" then
            savePin()
        elseif s.page == "tra" then
            local id = tonumber(s.input)
            if id == s.id then fail("Same account") return end
            local ok, err = bankAPI.isAccount(id)
            if not ok then fail(err) return end
            s.target = id
            s.targetName = bankAPI.adminName(id)
            page("confirm")
        elseif s.page == "confirm" then
            local ok, res = bankAPI.adminBook(s.id, s.expected, s.action, s.amount, s.target)
            if ok then
                record(s.action, "Buchung gespeichert")
            else
                detail(s.original)
                fail(res)
            end
        elseif s.page == "delete" then
            if s.input ~= "DELETE" then fail("Zum L\246schen DELETE eingeben") return end
            local ok, res = bankAPI.removeAccount(s.id, s.balance)
            if ok then record("delete", "Konto gel\246scht") else detail() fail(res) end
        elseif s.page == "rename" then
            rename()
        end
    end

    local function activate(id)
        s.flash, s.flashUntil = id, s.tick + 2
        if id == "lock" then lock() return end
        if id == "back" or id == "cancel" or id == "backWait" then back() return end
        if not checkCard() then return end
        if id == "submit" then submit() return end
        if not s.unlocked then return end
        if id == "scan" or id == "create" then
            scan(id == "create")
        elseif id == "list" then
            openList()
        elseif id == "log" then
            page("log")
            s.log, s.pageNo = history(), 1
            paginate()
        elseif id == "stop" and s.page == "maintenance" then
            s.stop = true
        elseif id == "eject" then
            if diskID() == s.disk then disk.eject(drive) end
            home()
        elseif id == "rename" then
            beginRename(s.page)
        elseif id == "sort" then
            s.byMoney, s.pageNo = not s.byMoney, 1
            filter()
        elseif id == "next" or id == "prev" then
            s.pageNo = s.pageNo + (id == "next" and 1 or -1)
            paginate()
        elseif id:match("^id%d+$") then
            s.query, s.id, s.physical = s.input, tonumber(id:sub(3)), false
            detail()
            if s.renameList and s.page == "detail" then beginRename("list") end
        elseif id == "pin" or id == "delete" then
            page(id)
        elseif id == "dep" or id == "wit" or id == "tra" then
            prepare(id)
        elseif id == "clear" then
            s.input, s.message = "", nil
        elseif id:match("^add%d$") then
            local i = tonumber(id:sub(4))
            local n = i == 5 and s.balance or (amount() or 0) + ({10,50,100,500})[i]
            if n >= 1e12 then fail("Balance limit") return end
            s.input, s.message = string.format("%.2f",n):gsub("%.",","), nil
        end
    end

    local function edit(text)
        if s.page == "login" then
            if #text > 64 or text:find("%c") then fail("Maximal 64 Zeichen") return end
        elseif s.page == "detail" then
            text = text:gsub("%.", ",")
            local whole = text:match("^(%d*),?%d?%d?$")
            if not whole or #whole > 12 then fail("Betrag mit maximal 2 Dezimalstellen") return end
        elseif s.page == "cre" or s.page == "pin" then
            if #text > 5 or text:find("%D") then fail("Invalid PIN") return end
        elseif s.page == "tra" then
            if #text > 10 or text:find("%D") then fail("Invalid card ID") return end
        elseif s.page == "rename" or s.page == "list" then
            if #text > 32 or text:find("%c") then fail("Maximal 32 Zeichen") return end
        elseif s.page == "delete" then
            if #text > 6 then return end
        else
            return
        end
        s.input, s.focus, s.message = text, nil, nil
        if s.page == "list" then s.pageNo = 1 filter() end
    end

    local function defaultAction()
        if s.page == "home" then return "scan" end
        if s.page == "detail" then return "dep" end
        if s.page == "list" then
            local item = s.filtered[(s.pageNo-1)*s.perPage+1]
            if s.input ~= "" then
                for _, card in ipairs(s.filtered) do
                    if tostring(card.id) == s.input then return "id"..card.id end
                end
            end
            return item and "id"..item.id or "sort"
        end
        if s.page == "log" or s.page == "wait" or s.page == "maintenance" then return "back" end
        return "submit"
    end

    local function navigate(key)
        local current, index
        for i, b in ipairs(buttons) do
            if b.id == s.focus then current, index = b, i break end
        end
        if not current then s.focus = defaultAction() return end
        if key == keys.tab then s.focus = buttons[index % #buttons + 1].id return end
        local best = math.huge
        for _, b in ipairs(buttons) do
            local dx = (b.x + b.w/2) - (current.x + current.w/2)
            local dy = (b.y + b.h/2) - (current.y + current.h/2)
            local horizontal = key == keys.left or key == keys.right
            local forward = horizontal and dx or dy
            if key == keys.left or key == keys.up then forward = -forward end
            local cost = forward + math.abs(horizontal and dy*12 or dx/4)
            if forward > 0 and cost < best then s.focus, best = b.id, cost end
        end
    end

    local function input(event, a, b, c)
        s.last = now()
        if event == "mouse_click" and a == 1 then
            s.focus = nil
            for _, item in ipairs(buttons) do
                if b >= item.x and b < item.x+item.w and c >= item.y and c < item.y+item.h then
                    activate(item.id)
                    return
                end
            end
        elseif event == "mouse_scroll" and (s.page == "list" or s.page == "log") then
            s.focus = nil
            activate(a == 1 and "next" or "prev")
        elseif event == "char" or event == "paste" then
            edit(s.input..a)
        elseif event == "key" then
            if a == keys.backspace then
                edit(s.input:sub(1, -2))
            elseif a == keys.enter or a == keys.numPadEnter then
                if not b then activate(s.focus or defaultAction()) end
            elseif a == keys.escape then
                back()
            elseif a == keys.f8 and s.unlocked and s.page == "home" then
                page("maintenance")
            elseif a == keys.tab or a == keys.left or a == keys.right or a == keys.up or a == keys.down then
                navigate(a)
            elseif (s.page == "list" or s.page == "log") and (a == keys.pageUp or a == keys.pageDown) then
                s.focus = nil
                activate(a == keys.pageUp and "prev" or "next")
            end
        end
    end

    local function handle(event, a, b, c)
        if event == "terminate" or (event == "key" and a == keys.f12) then
            lock()
        elseif (s.unlocked or s.first or s.input ~= "") and now()-s.last >= config.idleSeconds*1000 then
            lock()
            notice("Automatisch gesperrt")
        elseif event == "timer" and a == timer then
            s.tick = s.tick + 1
            local expired = s.message and now() >= s.untilTime
            if expired then s.message = nil end
            if s.tick % 8 == 0 and s.physical then checkCard() end
            local static = s.page == "list" or s.page == "log" or s.page == "confirm" or s.page == "maintenance"
            if static and s.tick - s.entered > 4 and not expired and
                (not s.flash or s.tick > s.flashUntil) then return false end
        elseif event == "bank_auth" and checking then
            stepAuth()
            if s.progress and math.floor(s.progress * 100 + 0.5) % 5 ~= 0 then return false end
        elseif event == "term_resize" then
            if s.page == "list" or s.page == "log" then paginate() end
        elseif event == "bank_error" and s.unlocked then
            fail("Bankdaten oder Speicherplatz pr\252fen")
        elseif event == "bank_changed" and s.unlocked then
            if s.page == "home" or s.page == "list" then
                refresh()
            elseif s.page == "detail" then
                detail(s.input)
            elseif s.page == "cre" and bankAPI.isAccount(s.id) then
                detail()
                notice("Konto existiert bereits")
            end
        elseif s.unlocked and (event == "disk" or event == "disk_eject"
                or event == "peripheral" or event == "peripheral_detach") and a == drive then
            updateDrive()
            if s.physical and (event == "disk_eject" or event == "peripheral_detach" or s.disk ~= s.id) then
                home()
                if event == "disk" then fail("Karte gewechselt. Vorgang abgebrochen.") end
            elseif event == "disk" and (s.page == "home" or s.page == "wait") then
                scan(s.page == "wait" and s.create)
            elseif event == "disk" and s.page == "detail" and not s.physical
                and s.disk == s.id and s.name then
                if syncLabel(s.id, s.name) then notice("Diskettenname aktualisiert")
                else fail("Diskette pr\252fen") end
            end
        elseif not checking and (event == "mouse_click" or event == "mouse_scroll"
                or event == "char" or event == "paste" or event == "key") then
            if #buttons == 0 then return false end
            input(event, a, b, c)
        else
            return false
        end
        return true
    end

    lock()
    buttons = draw(s)
    return function(event, a, b, c)
        local ok, redraw = pcall(handle, event, a, b, c)
        -- Reschedule even if a disk operation fails or the session times out.
        if event == "timer" and a == timer then timer = os.startTimer(0.13) end
        if not ok then
            lock()
            fail("Bankdaten und Laufwerk pr\252fen")
        elseif not redraw then
            return
        end
        if s.stop then return "stop" end
        s.online = config.online
        buttons = draw(s)
    end
end
