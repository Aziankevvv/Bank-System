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
    integer = integer:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (v < 0 and "-$" or "$")..integer.."."..decimals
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
    if s.player then
        if s.token and s.page ~= "playerAccount" then button("logout", R-9, 1, 10, 1, "Sign out", wine, rose)
        else right(R, 1, "PLAYER", aqua) end
    elseif s.unlocked then
        button("lock", R-8, 1, 9, 1, "Lock", raised, white)
        if not back then
            local status = s.online and "ONLINE" or "LOCAL"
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
    card(s, "CASINO BANK   /   ADMIN", s.setup and "Set up admin access" or "Console locked")
    local prompt = s.setup and (s.first and "Confirm password" or "New password  /  at least 8 characters")
        or "Admin password"
    put(L+2, 9, prompt, dim)
    field(L+2, 10, width-4, s.input, "Enter password", true)
    if s.progress then
        local length = math.floor((width-4)*s.progress)
        fill(L+2, 13, width-4, 3, surface)
        fill(L+2, 13, length, 3, deep)
        center(L+2, 14, width-4, "Verifying  "..math.floor(s.progress*100).."%", mint)
        cursor = nil
    else
        local label = s.setup and (s.first and "Create login" or "Next") or "Unlock"
        button("submit", L+2, 13, width-4, 3, label.."  >", mint, ink)
    end
    footer(s, s.setup and "For this bank computer only" or "Press Enter to confirm")
end

local function home(s)
    header(s)
    card(s, "TOTAL BALANCE", money(s.total), #s.cards.." active")
    pair(9, 3, {"scan","Read card  >",deep,mint},{"create","+  Create account",plum,violet})
    pair(13, 3, {"list","Active ID cards",raised,white},{"log","Activity log",surface,aqua})
    local renameX = s.disk and R-20 or R-10
    button("rename", renameX, 17, 10, 1, "Rename", plum, violet)
    if s.disk then
        local name = s.diskName or "Unnamed"
        put(L, 17, fit("#"..s.disk.."  "..name, renameX-L-1), mint)
        button("eject", R-9, 17, 10, 1, "Eject", surface, amber)
    else
        put(L+1, 17, s.drive and "Insert a card to open it" or "No drive connected", s.drive and aqua or amber)
    end
    footer(s, s.skipped > 0 and (s.skipped.." unreadable account files") or "Arrow keys + Enter    /    F12 to lock")
end

local function waiting(s)
    header(s, s.create and "Create account" or "Read card", "Home")
    fill(L, 4, width, 10, surface)
    local x = math.floor((W-14)/2)
    local offset = math.floor(1.5 + 1.5 * math.sin(s.tick * 0.4))
    fill(x, 5+offset, 15, 4, mint)
    fill(x, 6+offset, 15, 1, deep)
    put(x+1, 7+offset, "ID", ink)
    fill(x-2, 10, 19, 1, ink)
    center(L, 12, width, s.drive and "Insert a card" or "Drive not found", white)
    button("backWait", L, 16, width, 1, "Cancel")
    footer(s, "Drive  /  "..s.driveName)
end

local function pager(s)
    local y = H-2
    if s.pageNo > 1 then button("prev", L, y, 10, 1, "< Back", raised, aqua) end
    if s.pageNo < s.pages then button("next", R-9, y, 10, 1, "Next >", raised, aqua) end
    center(L+10, y, width-20, s.pageNo.." / "..s.pages, dim)
end

local function list(s)
    header(s, s.renameList and "Rename" or "Active ID cards", "Home")
    field(L, 3, width-18, s.input, "Search ID or name", false)
    button("sort", R-16, 3, 17, 1, s.byMoney and "Balance  v" or "Card ID  ^", plum, violet)
    local nameX = L + 9
    for n = 1, s.perPage do
        local item = s.filtered[(s.pageNo-1)*s.perPage+n]
        if item then nameX = math.max(nameX, L+4+#tostring(item.id)) end
    end
    put(L+1, 5, "ID", dim)
    put(nameX, 5, "NAME", dim)
    right(R-3, 5, "BALANCE", dim)
    for n = 1, s.perPage do
        local item = s.filtered[(s.pageNo-1)*s.perPage+n]
        if not item then break end
        local y = 5+n
        local active = region("id"..item.id, L, y, width, 1)
        fill(L, y, width, 1, active and mint or n%2==1 and surface or base)
        put(L+1, y, "#"..item.id, active and ink or white)
        local amount = money(item.balance)
        put(nameX, y, fit(item.name or "Unnamed", R-3-#amount-nameX), active and ink or item.name and white or dim)
        right(R-3, y, amount, active and ink or mint)
        put(R-1, y, ">", active and ink or dim)
    end
    if #s.filtered == 0 then
        center(L, 9, width, s.input == "" and "No active cards" or "No matching cards", dim)
    end
    pager(s)
    footer(s, s.renameList and "Select a card to rename" or
        s.skipped > 0 and s.skipped.." unreadable account files" or "Select a card to edit")
end

local function detail(s)
    header(s, "Account", s.physical and "Home" or "List")
    card(s, "CARD  #"..s.id, money(s.balance), s.physical and "Drive" or "List", s.name or "Unnamed")
    if s.physical then
        button("eject", R-10, 7, 11, 1, "Eject", deep, white)
    end
    put(L, 9, "Amount", white)
    field(L+8, 9, width-14, s.input, "$0.00", false)
    button("clear", R-4, 9, 5, 1, "Clear", surface, rose)
    local quick = {"+10", "+50", "+100", "+500", "Max."}
    for i, label in ipairs(quick) do
        local x = math.floor((i-1)*(width+1)/5)
        local last = math.floor(i*(width+1)/5)
        button("add"..i, L+x, 11, last-x-1, 1, label, surface, aqua)
    end
    pair(13, 3, {"dep","+ Deposit",mint,ink},{"wit","- Withdraw",wine,rose})
    local compact = width < 43
    local actions = {{"tra","Transfer",aqua},
        {"pin",compact and "New PIN" or "Change PIN",violet}}
    actions[#actions+1] = {"rename","Rename",white}
    actions[#actions+1] = {"delete","Delete",rose}
    for i, item in ipairs(actions) do
        local x = math.floor((i-1)*(width+1)/#actions)
        local last = math.floor(i*(width+1)/#actions)
        button(item[1], L+x, 17, last-x-1, 1, item[2], surface, item[3])
    end
    footer(s, "Enter an amount and choose an action")
end

local verbs = {dep="Deposit", wit="Withdraw", tra="Transfer", cre="Create",
    pin="Change PIN", delete="Delete", bal="Balance", rename="Rename"}
local function form(s)
    local mode = s.page
    local isPin = mode == "pin" or mode == "cre"
    header(s, verbs[mode], "Back")
    local value = mode == "cre" and "New account" or s.balance and money(s.balance) or "No account"
    card(s, "CARD  #"..s.id, value, nil, s.name or "Unnamed")
    local labels = {
        pin = "New PIN  /  5 digits",
        cre = "Set PIN  /  5 digits",
        tra = "Recipient ID for "..money(s.amount or 0),
        delete = "Type DELETE to confirm",
        rename = "New card name  /  up to 32 characters",
    }
    put(L+1, 9, s.first and "Confirm PIN" or labels[mode], mode == "delete" and rose or dim)
    field(L+1, 10, width-2, s.input, isPin and "_ _ _ _ _" or "", isPin)
    if mode=="delete" and s.diskOwner then
        center(L,11,width,"New "..money(s.starter).." card for "..s.diskOwner,amber)
    end
    local label = (isPin and not s.first or mode == "tra") and "Next" or verbs[mode]
    if mode == "rename" then label = "Save" end
    pair(13, 3, {"cancel","Cancel"}, {"submit",label,mode=="delete" and rose or mint,ink})
    footer(s, mode == "delete" and "Deletes the account and all its funds!" or
        mode == "cre" and "Opening balance  $0.00" or
        mode == "rename" and s.balance and "Display name on the leaderboard" or "Press Enter to confirm")
end

local function confirm(s)
    header(s, s.player and "Review transfer" or "Review", "Back")
    local positive = s.action == "dep"
    local title = verbs[s.action].."  /  #"..s.id
    if s.target then title = "Transfer  #"..s.id.." > #"..s.target end
    fill(L, 3, width, 9, surface)
    put(L+2, 4, title, white)
    local name = s.name or "Unnamed"
    if s.target then
        local room = math.floor((width-7)/2)
        name = fit(name, room).." > "..fit(s.targetName or "Unnamed", room)
    end
    put(L+2, 5, name, aqua)
    put(L+2, 6, "Before", dim)
    right(R-2, 6, money(s.expected), white)
    put(L+2, 7, "Amount", dim)
    right(R-2, 7, (positive and "+ " or "- ")..money(s.amount), positive and mint or rose)
    fill(L, 9, width, 3, deep)
    put(L+2, 10, "After", mint)
    right(R-2, 10, money(s.expected + (positive and s.amount or -s.amount)), mint)
    pair(13, 3, {"cancel","Cancel"}, {"submit",s.player and "Send money" or "Confirm",positive and mint or rose,ink})
    footer(s, "Check the card ID and amount")
end

local function playerIdle(s)
    header(s)
    card(s, "PLAYER BANKING", s.visitor and "Welcome, "..s.visitor.name.."!" or "Welcome")
    center(L, 9, width, s.drive and "Insert your ID card" or "Connect a disk drive", white)
    center(L, 10, width, s.eligible and s.starter and ("New card  /  "..money(s.starter).." included")
        or "Check your balance or send money", dim)
    if s.eligible and not s.claim and s.online then
        button("getDisk",L,12,width,3,"Get Floppy Disk",mint,ink)
    else
        fill(L,12,width,3,surface)
        local label = s.claim and "Please wait..." or s.resume and "Finish setup"
            or s.eligible==false and "Disk already issued" or "Get Floppy Disk"
        center(L,13,width,label,dim)
    end
    center(L,16,width,fit(s.diskHint or "",width),s.eligible and aqua or amber)
    local status = "CASINO BANK   /   SELF SERVICE"
    if s.hardware then
        local target = " / Drive "..fit(s.hardware.drive or "missing",15)
        status = "Chest "..fit(s.hardware.chest or "missing",width-6-#target)..target
    end
    footer(s, s.online and status or "Modem offline")
end

local function playerIssued(s)
    header(s)
    card(s, "FLOPPY DISK ISSUED", money(s.balance).."  /  #"..s.id, nil, s.visitor.name)
    center(L,8,width,s.ejected and "Collect your floppy disk" or
        s.ejected==nil and "Ejecting your disk..." or "Check the drive for your card",aqua)
    fill(L,9,width,5,surface)
    center(L,10,width,"Don't lose your floppy disk!",amber)
    center(L,11,width,"If you lose it, ask the Casino Owner",white)
    center(L,12,width,"for a replacement card.",white)
    button("done",L,15,width,2,"Done",mint,ink)
    footer(s,"Reinsert the disk and sign in with PIN")
end

local function playerAccount(s)
    header(s)
    card(s, "CARD  #"..s.id, money(s.balance), "Balance", s.name or "Unnamed")
    button("transfer", L, 9, width, 3, "Transfer money  >", mint, ink)
    pair(13, 3, {"refresh","Refresh balance",surface,aqua},{"logout","Sign out",wine,rose})
    footer(s, "Auto sign-out after 60 seconds idle")
end

local function playerInput(s)
    local setup = s.page == "playerSetup"
    local pin = s.page == "playerPin" or setup
    local amount = s.page == "playerAmount"
    header(s)
    if setup then
        card(s,"NEW CARD  #"..s.id,s.first and "Confirm your PIN" or "Choose a 5-digit PIN",
            money(s.starter),s.visitor.name)
    else
        card(s, "CARD  #"..s.id, pin and "Enter your 5-digit PIN" or money(s.balance),
            nil, not pin and (s.name or "Unnamed") or nil)
    end
    local prompt = pin and "PIN" or amount and "Amount" or "To ID"
    put(L, 8, prompt, white)
    field(L+8, 8, width-8, s.input, pin and "_ _ _ _ _" or amount and "$0.00" or "Recipient card ID", pin)
    local labels = {"1","2","3","4","5","6","7","8","9",amount and "." or "Clear","0","< Del"}
    for i, label in ipairs(labels) do
        local col = (i-1)%3
        local x = math.floor(col*(width+1)/3)
        local w = math.floor((col+1)*(width+1)/3)-x-1
        button(label, L+x, 10+math.floor((i-1)/3), w, 1, label, i%2==0 and raised or surface, aqua)
    end
    local action = setup and (s.first and "Activate & eject" or "Next")
        or pin and "Sign in" or amount and "Review" or "Next"
    pair(15, 3, {"cancel",setup and "Pause & eject" or pin and "Cancel" or "Back"}, {"submit",action,mint,ink})
    footer(s, setup and "Leave the disk in until setup finishes"
        or pin and "Collect your disk and enter your PIN"
        or amount and "Sending to card #"..s.target or "Enter the recipient's card ID")
end

local function playerWait(s)
    header(s)
    local text = s.setup and (s.claim and s.claim.op=="activate" and "Activating your card" or "Preparing your card")
        or "Waiting for the bank"
    center(L, 8, width, text..("."):rep(1+s.tick%3), mint)
    footer(s, s.setup and "Keep your card in the drive" or "Your PIN stays hidden")
end

local function logView(s)
    header(s, "Activity log", "Home")
    put(L, 3, "TIME   ACTION     ID", dim)
    right(R, 3, "AMOUNT", dim)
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
        local suffix = e.result and e.amount and money(e.amount) or e.result and "OK" or "Failed"
        if #suffix > width - 20 - #e.id then suffix = "..."..suffix:sub(-(width-23-#e.id)) end
        right(R, y, suffix, fg)
    end
    if #s.log == 0 then center(L, 9, width, "No entries", dim) end
    pager(s)
    footer(s, "* Admin    /    Newest first")
end

local function maintenance(s)
    header(s, "Maintenance", "Home")
    center(L, 3, width, "Bank ID  #"..os.getComputerID(), aqua)
    fill(L, 4, width, 7, surface)
    center(L, 5, width, "Stop the bank service?", amber)
    center(L, 7, width, "ATMs will go offline.", white)
    center(L, 9, width, "The CraftOS shell will open.", white)
    pair(13, 3, {"cancel","Cancel"}, {"stop","Open CraftOS",wine,rose})
    footer(s, "Run reboot to restart the bank")
end

local screens = {login=login, home=home, wait=waiting, list=list, detail=detail,
    playerIdle=playerIdle, playerIssued=playerIssued, playerAccount=playerAccount, playerPin=playerInput,
    playerSetup=playerInput, playerTarget=playerInput, playerAmount=playerInput, playerWait=playerWait,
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
        center(1, 1, W, "Minimum size 42 x 18 characters", rose)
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
