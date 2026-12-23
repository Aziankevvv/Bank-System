-- Casino Bank | CC:Tweaked | Offline-Installation
local files = {
    ["player.lua"] = [====[
-- Casino Bank | Dedicated player terminal. Install on a separate computer.
local bankServer = 6829
local reader, modem = "bottom", "top"
-- Leave names unset for one automatic supply chest and one wired drive.
local dispenserConfig = {radius=3, stockChest=nil, outputDrive=nil, blankNbt=nil}
local drive = reader
local protocol = "casino_player_v1"
local draw = dofile("/bankUI.lua")
local s, buttons, pending, sequence = {}, {}, nil, 0
local function now() return os.epoch("utc") end
local function diskID()
    if peripheral.getType(drive) == "drive" then
        local id = disk.getID(drive)
        if type(id)=="number" and id>=0 then return id end
    end
end
local function connect()
    drive = reader
    if peripheral.getType(reader) ~= "drive" and peripheral.getNames then
        local found
        for _, name in ipairs(peripheral.getNames()) do
            if peripheral.getType(name)=="drive" then
                if found then found=nil break end
                found=name
            end
        end
        drive = found or reader
    end
    s.online = peripheral.getType(modem) == "modem" and pcall(rednet.open,modem) and rednet.isOpen(modem)
    s.drive = peripheral.getType(drive) == "drive"
end
local function page(name)
    s.page, s.input, s.entered, s.focus = name, "", s.tick, nil
    s.message, s.problem, s.flash = nil, false, nil
end
local function notice(text, problem)
    s.message, s.problem, s.untilTime = text, problem, now()+5000
end
local function send(data)
    local ok, sent = pcall(rednet.send,bankServer,data,protocol)
    return ok and sent
end
local dispenser = dofile("/floppy.lua")(dispenserConfig, send, now, page)
-- Ejection happens on the next game tick. Remember which card is leaving
-- so the wired and direct views of a drive cannot trigger a second login.
local returning
local function reset()
    if s.setup or s.page=="playerIssued" then returning=s.id end
    dispenser.cancel(s)
    if s.token then send({action="logout",token=s.token,request="logout"}) end
    local old=s
    pending = nil
    s = {player=true,tick=0,last=now()}
    connect()
    local id = diskID()
    if not id then returning=nil end
    if id and id~=returning then
        s.id = id
        if old.page=="playerIdle" and old.resume==id then
            s.visitor,s.resume,s.ticket,s.starter = old.visitor,old.resume,old.ticket,old.starter
            s.scanAt=now()+800
            if dispenser.resume(s,drive) then return end
        end
        returning=id
        local ok=pcall(disk.eject,drive)
        page("playerPin")
        if not ok then notice("Please take your card",true) end
    else
        page("playerIdle")
        dispenser.poll(s)
    end
end
local function checkIssue(problem)
    if problem then
        reset()
        notice(problem,true)
    end
end
local function request(action)
    if not s.online then connect() end
    if not s.online then notice("Modem offline",true) return end
    sequence = sequence+1
    local id = tostring(now()).."-"..sequence
    local msg = {action=action,request=id,token=s.token}
    if action=="login" then msg.card,msg.pin=s.id,s.input end
    if action=="review" then msg.target,msg.amount=s.target,s.amount end
    if action=="send" then msg.review=s.review end
    if not send(msg) then notice("Bank unavailable",true) return end
    pending = {id=id,action=action,deadline=now()+6000}
    page("playerWait")
end
local function response(msg)
    if not pending or type(msg)~="table" or msg.request~=pending.id then return end
    local action = pending.action
    if msg.error then
        pending=nil
        if action=="login" then
            if msg.locked then s.attempts=(s.attempts or 0)+1 end
            if (s.attempts or 0)>=3 then reset() else page("playerPin") end
        elseif msg.locked then reset()
        else
            if type(msg.balance)=="number" then s.balance=msg.balance end
            page("playerAccount")
        end
        notice(tostring(msg.error),true)
        return
    end
    if type(msg.balance)~="number" or not (msg.balance>=0 and msg.balance<1e12) then return end
    if action=="login" and type(msg.token)~="string" then return end
    pending=nil
    if action=="login" then
        s.token=msg.token
        dispenser.observeLogin(s)
    end
    s.balance = msg.balance
    s.name = type(msg.name)=="string" and msg.name:sub(1,32) or nil
    if action=="review" then
        s.review,s.expected,s.action=msg.request,s.balance,"tra"
        s.targetName=type(msg.targetName)=="string" and msg.targetName:sub(1,32) or nil
        page("confirm")
    else
        page("playerAccount")
        if action=="send" then notice("Money sent to card #"..s.target)
        elseif action=="refresh" then notice("Balance updated") end
    end
end
local function edit(text)
    if s.page=="playerPin" or s.page=="playerSetup" then
        if text:find("%D") or #text>5 then notice("Enter 5 digits",true) return end
    elseif s.page=="playerTarget" then
        if text:find("%D") or #text>10 then notice("Enter a numeric card ID",true) return end
    elseif s.page=="playerAmount" then
        text=text:gsub(",",".")
        local whole=text:match("^(%d*)%.?%d?%d?$")
        if not whole or #whole>12 then notice("Use up to two decimal places",true) return end
    else return end
    s.input,s.message,s.focus=text,nil,nil
end
local function submit()
    if s.page=="playerSetup" then
        if #s.input~=5 then notice("Choose a 5-digit PIN",true) return end
        if not s.first then
            s.first=s.input
            page("playerSetup")
        elseif s.first~=s.input then
            s.first=nil
            page("playerSetup")
            notice("PINs do not match. Try again.",true)
        else
            checkIssue(dispenser.activate(s,s.input))
        end
    elseif s.page=="playerPin" then
        if #s.input~=5 then notice("Enter your 5-digit PIN",true) return end
        request("login")
    elseif s.page=="playerTarget" then
        local id = tonumber(s.input)
        if not id or id>2147483647 then notice("Enter a valid card ID",true) return end
        if id==s.id then notice("Choose another card",true) return end
        s.target=id
        page("playerAmount")
    elseif s.page=="playerAmount" then
        local amount=tonumber(s.input)
        if not amount or amount<=0 then notice("Enter a positive amount",true) return end
        if amount>s.balance then notice("Insufficient funds",true) return end
        s.amount=amount
        request("review")
    elseif s.page=="confirm" then
        request("send")
    end
end
local function activate(id)
    if id=="getDisk" then dispenser.start(s,drive) return end
    if id=="done" and s.page=="playerIssued" then reset() return end
    if id=="logout" then reset() return end
    if pending or not s.id then return end
    s.flash,s.flashUntil=id,s.tick+2
    if id=="submit" then submit()
    elseif id=="cancel" or id=="back" then
        if s.page=="playerPin" or s.page=="playerSetup" then reset()
        elseif s.page=="playerAmount" then page("playerTarget")
        elseif s.page=="confirm" then page("playerAmount")
        else page("playerAccount") end
    elseif id=="refresh" then request("refresh")
    elseif id=="transfer" then page("playerTarget")
    elseif id=="< Del" then edit(s.input:sub(1,-2))
    elseif id=="Clear" then edit("")
    elseif id:match("^[%d.]$") then edit(s.input..id) end
end
local function input(event,a,b,c)
    if #buttons==0 then return end
    s.last=now()
    if event=="mouse_click" and a==1 then
        s.focus=nil
        for _,button in ipairs(buttons) do
            if b>=button.x and b<button.x+button.w and c>=button.y and c<button.y+button.h then
                activate(button.id)
                return
            end
        end
    elseif event=="char" or event=="paste" then edit(s.input..a)
    elseif event=="key" then
        if a==keys.backspace then edit(s.input:sub(1,-2))
        elseif a==keys.escape then activate("cancel")
        elseif a==keys.tab or a==keys.right or a==keys.left or a==keys.down or a==keys.up then
            local index=0
            for i,button in ipairs(buttons) do if button.id==s.focus then index=i break end end
            local step=(a==keys.left or a==keys.up) and -1 or 1
            s.focus=buttons[(index+step-1)%#buttons+1].id
        elseif (a==keys.enter or a==keys.numPadEnter) and not b then
            activate(s.focus or (s.page=="playerIdle" and "getDisk" or s.page=="playerIssued" and "done"
                or s.page=="playerAccount" and "transfer" or "submit"))
        end
    end
end
reset()
local timer=os.startTimer(0.13)
buttons=draw(s)
while true do
    local event,a,b,c=os.pullEventRaw()
    local tick=event=="timer" and a==timer
    if tick then timer=os.startTimer(0.13) end
    local redraw=true
    if (event=="terminate" or (event=="key" and a==keys.f8)) and peripheral.getType(modem)~="modem" then
        -- Maintenance requires physical access to the bank modem. A customer
        -- at the keyboard should only be able to sign out.
        dispenser.cancel(s)
        if s.token then send({action="logout",token=s.token,request="logout"}) end
        if term.isColor() and term.nativePaletteColor then
            for i=0,15 do term.setPaletteColor(2^i,term.nativePaletteColor(2^i)) end
        end
        term.setCursorBlink(false)
        term.setBackgroundColor(colors.black)
        term.setTextColor(colors.white)
        term.clear()
        term.setCursorPos(1,1)
        print("Player bank stopped for maintenance.")
        return
    elseif event=="terminate" or (event=="key" and a==keys.f12) then
        reset()
    elseif event=="key" and a==keys.f8 and s.page=="playerIdle" then
        notice("Remove the top modem, then press F8")
    elseif event=="rednet_message" and a==bankServer and c=="casino_bank_accounts_v1"
        and type(b)=="table" and b.active==false and type(b.account)=="number"
        and not s.setup and (s.id==b.account or (s.page=="playerIdle" and s.claimedCard==b.account)) then
        -- A deletion only triggers a fresh bank check. The terminal never
        -- grants a replacement or credits an account from a broadcast.
        reset()
        notice("Your previous card was deleted.")
    elseif s.page=="playerIssued" then
        -- Ignore the outgoing disk's automatic insert and eject events.
        if tick then
            s.tick=s.tick+1
            dispenser.eject(s)
            if now()-s.issuedAt>=20000 or (s.cleared and diskID()) then
                if s.cleared then s.id=nil end
                reset()
            end
        elseif event=="disk_eject" and (a==drive or a==s.output) then
            dispenser.eject(s)
        elseif event=="disk" and a==drive and s.cleared and diskID() then
            s.id=nil
            reset()
        elseif (event=="mouse_click" or event=="key") and now()-s.issuedAt>500 then
            input(event,a,b,c)
        end
    elseif (s.id or s.setup) and now()-s.last>=60000 then
        reset()
        notice("Signed out due to inactivity")
    elseif pending and now()>=pending.deadline then
        local transfer=pending.action=="send"
        reset()
        notice(transfer and "Check balance before sending again" or "Bank did not respond",true)
    elseif event=="rednet_message" and a==bankServer and c==protocol then
        if s.claim then checkIssue(dispenser.response(s,b,drive))
        else response(b) end
    elseif event=="disk_eject" and (a==drive or a==s.output) then
        returning=nil
        if s.setup then checkIssue(dispenser.poll(s)) end
    elseif event=="disk" and (a==drive or a==s.output) then
        if s.setup then checkIssue(dispenser.poll(s))
        elseif diskID() and diskID()~=returning then reset()
        elseif not diskID() and not s.id then notice("Please insert an ID card",true) end
    elseif event=="peripheral" or event=="peripheral_detach" then
        if a==drive or a==modem or (s.page=="playerIdle" and not s.claim) then reset() end
    elseif tick then
        s.tick=s.tick+1
        if s.message and now()>=s.untilTime then s.message=nil end
        if not s.setup then
            local id=diskID()
            if not id then returning=nil
            elseif id~=returning then reset() end
        end
        checkIssue(dispenser.poll(s))
    elseif event=="mouse_click" or event=="key" or event=="char" or event=="paste" then
        input(event,a,b,c)
    elseif event~="term_resize" then redraw=false end
    if redraw then buttons=draw(s) end
end
]====],
    ["bankUI.lua"] = [====[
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
]====],
    ["floppy.lua"] = [====[
-- Casino Bank | Optional first-card dispenser for the player terminal.
-- The local hardware handles items. The bank coordinates one claim per player.
local function safe(fn, ...)
    if not fn then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return value end
end

local function validName(name)
    return type(name)=="string" and #name<=16 and name:match("^[%w_]+$")
end

-- Plethora also sees items, pets and mobs. Older versions omit the entity
-- type, so verify their UUID through the player-only name lookup.
local function sensePlayers(sensor, range)
    local entities = safe(sensor.sense)
    if type(entities)~="table" then return nil, "Check the Entity Sensor" end
    local person
    for _, e in pairs(entities) do
        if type(e)=="table" and validName(e.name) and type(e.id)=="string" and
            type(e.x)=="number" and type(e.y)=="number" and type(e.z)=="number" and
            e.x*e.x + e.y*e.y + e.z*e.z <= range*range then
            local kind = e.key or e.type
            local player = kind=="minecraft:player" or kind=="Player" or kind=="player"
            if not player and (type(kind)~="string" or not kind:find(":",1,true)) then
                local meta = safe(sensor.getMetaByName, e.name)
                player = type(meta)=="table" and (meta.id or meta.uuid)==e.id
            end
            if player then
                if person then return nil, "One player at a time, please" end
                person = {name=e.name, uuid=e.id}
            end
        end
    end
    if person then return person end
    return nil, "Stand near the terminal for a free disk"
end

local function visitor(range)
    local detector = safe(peripheral.find, "playerDetector")
    if not detector then
        for _, name in ipairs(safe(peripheral.getNames) or {}) do
            local sensor = safe(peripheral.wrap,name)
            if sensor and sensor.sense then return sensePlayers(sensor, range) end
        end
        return nil, "Connect a Manipulator + Entity Sensor"
    end
    local names = safe(detector.getPlayersInRange, range)
    if type(names) ~= "table" then return nil, "Check the Player Detector" end
    if #names == 0 then return nil, "Stand near the terminal for a free disk" end
    if #names ~= 1 then return nil, "One player at a time, please" end
    local name = names[1]
    if not validName(name) then
        return nil, "Player name unavailable"
    end
    local info = safe(detector.getPlayerPos or detector.getPlayer, name)
    local id = type(info) == "table" and info.uuid or nil
    return {name=name, uuid=id}
end

local function same(a, b)
    return a and b and a.name == b.name and a.uuid == b.uuid
end

local sides = {left=true,right=true,top=true,bottom=true,front=true,back=true}
local function output(reader, config)
    if config.outputDrive then return config.outputDrive end
    if not sides[reader] then return reader end
    -- A directly attached reader may also have an inventory address on the cable.
    local remote
    for _, name in ipairs(safe(peripheral.getNames) or {}) do
        if not sides[name] and peripheral.getType(name) == "drive" then
            if remote then return nil, "Set outputDrive in startup.lua" end
            remote = name
        end
    end
    return remote or reader
end

local function isFloppy(item)
    return type(item) == "table" and
        (item.name=="computercraft:disk" or item.name=="computercraft:disk_expanded") and
        type(item.count) == "number" and item.count > 0
end

-- CC:Tweaked 1.20.x exposes an opaque NBT fingerprint. These are the
-- factory Color-only tags for the 16 standard dyes (including default blue).
-- A DiskId, label, or any extra tag changes the fingerprint.
local blankColours = {
    ["164a0e69223ea0895327ee480f324764"]=true, -- 111111
    ["8f03cf44cdfdb5237ab0d6d217cefe1c"]=true, -- cc4c4c
    ["7c6f18cd14c7caf1a7d612798e79bc31"]=true, -- 57A64E
    ["88b5691f0152886fd8cdb9a467c91bc6"]=true, -- 7f664c
    ["a173fab385adf67a4a1d4bb333d028e3"]=true, -- 3366cc
    ["6d6d33e7a328c00722fceaf04f12a354"]=true, -- b266e5
    ["ac04d99d3943c93d8f45aaf79b855098"]=true, -- 4c99b2
    ["eb6d00f7b4de2fb69c76d535734deba6"]=true, -- 999999
    ["969c9644f97657f243626eeae1b1ce8e"]=true, -- 4c4c4c
    ["e5406d61b7a0bebe5963c089b034ee21"]=true, -- f2b2cc
    ["0e617ecf6b31f409c79ebde0a7d0654c"]=true, -- 7fcc19
    ["7f2e62b3f2901a1382d89e3f4faf8a01"]=true, -- dede6c
    ["d170a7ec9c996d3533718fe2463e9957"]=true, -- 99b2f2
    ["17816fdc60581e1d177e4f6d22a513e2"]=true, -- e57fd8
    ["3db0d9762838bf56b00f7afe205dae3e"]=true, -- f2b233
    ["9154bed8ac3284522cd8aa595b4cab20"]=true, -- f0f0f0
    -- Plethora on 1.12 uses a lowercase "color" tag on disk_expanded.
    ["3a728686c303740ee71d58c4278364cf"]=true, -- 111111
    ["9cfe9515271fd9a082d86c53aafcd54a"]=true, -- cc4c4c
    ["31ce21194e4275bab486b8c25b088975"]=true, -- 57A64E
    ["ab4e6dedb6a4aca89df9545dbb13253d"]=true, -- 7f664c
    ["27e3120fac06bb35c87b11851d07bd20"]=true, -- 3366cc
    ["905fa30f626c35bc779c2eb857a7135e"]=true, -- b266e5
    ["af6f71409c892b0fba497e1662cfbef2"]=true, -- 4c99b2
    ["4349b4c12ff059b417e511707f167f02"]=true, -- 999999
    ["1412f1bf740c207389a5ffcc7960da71"]=true, -- 4c4c4c
    ["7ff3d9b9e1a6f2286a411c36a2947a75"]=true, -- f2b2cc
    ["bb76360f7c7e8029522b5247dba68670"]=true, -- 7fcc19
    ["af7464bc477da469cfafe8d480d93dd7"]=true, -- dede6c
    ["44c7611159ffaca44703eeedf0ad6d44"]=true, -- 99b2f2
    ["bb1f21b48932863528e1b51d6fff7cac"]=true, -- e57fd8
    ["49e582ef1ad9388a2d7c84414973a854"]=true, -- f2b233
    ["767c6e0ebfc3503c087d1faed866d70b"]=true, -- f0f0f0
}

local function blank(chest, slot, item, config)
    if not isFloppy(item) then return false end
    local inspect = chest.getItemDetail or chest.getItemMeta
    local detail = item
    if inspect then detail = safe(inspect, slot) end
    if not isFloppy(detail) or item.name~=detail.name then return false end
    for _, data in ipairs({item,detail}) do
        local assigned = data.diskID or data.diskId or data.DiskId
        if (assigned~=nil and assigned~=-1) or (data.label and data.label~="") or data.components then return false end
        if data.damage and data.damage~=0 then return false end
        local tag = data.nbt or data.nbtHash
        if tag and not blankColours[tag] and tag ~= config.blankNbt then return false end
    end
    if item.name=="computercraft:disk_expanded" and not
        (item.nbtHash or detail.nbtHash or item.nbt or detail.nbt) then return false end
    return true
end

-- A remote inventory sees the drive's cable address ("drive_7"), while an
-- adjacent inventory may see a computer side ("bottom"). Never mix them.
local function stock(config, reader, drive, hw)
    local wired, adjacent, missing = {}, {}, nil
    for _, name in ipairs(safe(peripheral.getNames) or {}) do
        local kind = safe(peripheral.getType,name)
        if kind and kind~="drive" and (not config.stockChest or name==config.stockChest) then
            local chest = safe(peripheral.wrap,name)
            -- Modded containers can have a generic name. Detect inventory
            -- methods, and never move anything from a drive or a turtle.
            if chest and type(chest.list)=="function" and not chest.getDiskID and kind~="turtle" then
                hw.chest = name
                if not chest.pushItems then
                    missing = "Chest needs item transfer support"
                elseif not sides[name] then
                    if not sides[drive] then wired[#wired+1] = {name=name, device=chest}
                    else missing = "Right-click the drive's wired modem" end
                elseif sides[reader] and (not config.outputDrive or sides[drive]) then
                    adjacent[#adjacent+1] = {name=name, device=chest}
                else
                    missing = "Right-click the chest's wired modem"
                end
            end
        end
    end
    if #wired==0 and #adjacent==0 then
        return nil, missing or (config.stockChest and "Check stockChest in startup.lua"
            or "Right-click the chest's wired modem")
    end
    local choices = #wired>0 and wired or adjacent
    local target = #wired>0 and drive or config.outputDrive or reader
    local result
    hw.drive = target
    for _, source in ipairs(choices) do
        local chest = source.device
        local items = safe(chest.list)
        if type(items)~="table" then return nil, "Check the chest connection" end
        for slot, item in pairs(items) do
            if type(slot)=="number" and blank(chest,slot,item,config) then
                if result then
                    hw.chest="multiple"
                    return nil,"Set stockChest in startup.lua"
                end
                result = {chest=chest, name=source.name, slot=slot, drive=target}
                break
            end
        end
    end
    if not result then return nil, "Out of disks. Load unused blanks." end
    hw.chest=result.name
    return result
end

local function ready(config, reader, s)
    s.hardware = {}
    local drive, err = output(reader, config)
    if not drive then return nil, err end
    if peripheral.getType(drive) ~= "drive" then return nil, "Connect the disk drive" end
    s.hardware.drive=drive
    local supply, problem = stock(config,reader,drive,s.hardware)
    if not supply then return nil, problem end
    if safe(disk.isPresent, supply.drive) ~= false then return nil, "Empty the disk drive first" end
    return supply
end

local function emptyDisk(drive)
    local path = safe(disk.getMountPath,drive)
    if not path then return nil end
    local contents = safe(fs.list,path)
    local ok, label = pcall(disk.getLabel,drive)
    return ok and (label==nil or label=="") and type(contents)=="table" and next(contents)==nil
end

return function(config, send, now, page)
    local service, seq = {}, 0
    local function transmit(person, op, ticket, card, pin)
        seq = seq+1
        local request = "disk-"..tostring(now()).."-"..seq
        local sent = send({action="floppy", op=op, version=2, player=person.name, uuid=person.uuid,
            request=request, ticket=ticket, card=card, pin=pin})
        return sent and request or nil
    end

    function service.cancel(s)
        local p = s.claim
        s.claim = nil
        if p and p.op=="reserve" then transmit(p.person, "release", p.id) end
        -- A moved disk never frees up a second item. A bound disk can resume.
        if s.setup and s.id and safe(disk.getID,s.output)==s.id then
            safe(disk.eject,s.output)
        end
    end

    local function ask(s, op, pin)
        local id = transmit(s.visitor, op, s.ticket, s.id, pin)
        if id then
            s.claim = {id=id, person=s.visitor, op=op, deadline=now()+6000}
            s.diskHint = op=="status" and "Checking eligibility..." or "Preparing your disk..."
        else
            s.diskHint, s.retryAt = "Bank unavailable", now()+5000
            if s.setup then return s.diskHint end
        end
    end

    local function checkSetup(s)
        if not same(s.visitor,visitor(config.radius)) then return "Stand here alone to set your PIN" end
        if safe(disk.getID,s.output)~=s.id or not emptyDisk(s.output) then
            return "Card changed. Ask the Casino Owner."
        end
    end

    function service.resume(s, reader)
        if not s.resume or s.resume~=s.id or not same(s.visitor,visitor(config.radius)) then return false end
        local drive = output(reader,config)
        if not drive or safe(disk.getID,drive)~=s.id or not emptyDisk(drive) then return false end
        s.output,s.setup,s.last = drive,true,now()
        page("playerSetup")
        return true
    end

    function service.activate(s, pin)
        local problem = checkSetup(s)
        if problem then return problem end
        s.first=nil
        page("playerWait")
        return ask(s,"activate",pin)
    end

    -- After automatic ejection the drive can no longer signal that the
    -- customer has left. Use the sensor when a single visitor is known.
    function service.observeLogin(s)
        s.customer=visitor(config.radius)
        s.scanAt=now()+800
    end

    function service.poll(s)
        if s.token and s.customer and now()>=s.scanAt then
            s.scanAt=now()+800
            if not same(s.customer,visitor(config.radius)) then return "Signed out for privacy" end
        end
        if not s.setup and s.page~="playerIdle" then return end
        if s.claim and now() >= s.claim.deadline then
            if s.setup then return "No reply. Check with the Casino Owner." end
            service.cancel(s)
            s.diskHint,s.retryAt = "No reply. Check the bank update.",now()+6000
            s.eligible = nil
        end
        if s.setup then
            if not s.id then
                local id = safe(disk.getID,s.output)
                if type(id)=="number" and id>=0 and safe(disk.getMountPath,s.output) then
                    s.id = id
                    local problem = checkSetup(s)
                    if problem then return problem end
                    return ask(s,"bind")
                end
                if now()>=s.mountDeadline then return "Drive error. Ask the Casino Owner." end
            elseif safe(disk.getID,s.output)~=s.id then
                return "Card removed. Setup paused."
            elseif now()>=s.scanAt then
                s.scanAt=now()+800
                if not same(s.visitor,visitor(config.radius)) then return "Player changed. Setup paused." end
            end
            return
        end
        if s.scanAt and now()<s.scanAt then return end
        s.scanAt = now()+800
        local person, hint = visitor(config.radius)
        if not person and not s.visitor then s.diskHint=hint return end
        if not same(person,s.visitor) then
            service.cancel(s)
            s.visitor, s.eligible, s.retryAt, s.message, s.claimedCard = person,nil,nil,nil,nil
            s.diskHint, s.resume, s.ticket, s.starter, s.hardware = hint,nil,nil,nil,nil
        end
        if not person then return end
        if not s.online then s.diskHint = "Modem offline" return end
        if s.eligible==nil and not s.claim and (not s.retryAt or now()>=s.retryAt) then
            ask(s, "status")
        end
    end

    function service.start(s, reader)
        if s.page~="playerIdle" or not s.eligible or s.claim then return end
        if not same(visitor(config.radius),s.visitor) then
            s.eligible,s.scanAt = nil,nil
            service.poll(s)
            return
        end
        local supply, problem = ready(config, reader, s)
        if not supply then s.diskHint=problem return end
        ask(s,"reserve")
        if s.claim then s.claim.output,s.claim.source=supply.drive,supply.name end
    end

    local function loadDisk(s, p, reader)
        -- Check both the visitor and the actual stock slot after the round trip.
        local supply, problem = ready(config, reader, s)
        if supply and (supply.drive~=p.output or supply.name~=p.source) then
            supply, problem = nil,"Hardware changed. Try again."
        end
        if not same(visitor(config.radius), p.person) then
            supply, problem = nil,"Player changed. Try again."
        end
        local moved = 0
        if supply then
            local items = safe(supply.chest.list)
            if items and blank(supply.chest,supply.slot,items[supply.slot],config)
                and safe(disk.isPresent,supply.drive)==false then
                local ok, count = pcall(supply.chest.pushItems, supply.drive, supply.slot, 1, 1)
                if ok then moved=count
                else
                    -- Losing the connection mid-transfer makes delivery uncertain.
                    local after=safe(supply.chest.list)
                    local item=after and after[supply.slot]
                    if not isFloppy(item) or item.count~=items[supply.slot].count then moved=nil
                    else problem="Wire chest and drive to the same cable" end
                end
            end
        end
        if moved==0 then
            transmit(p.person, "release", p.id)
            s.diskHint=problem or "Check chest and drive wiring"
            s.eligible=true
            return
        end
        s.eligible=false
        if moved~=1 then
            s.diskHint="Check delivery with the Casino Owner"
            return
        end
        s.setup,s.ticket,s.output = true,p.id,supply.drive
        s.last,s.mountDeadline = now(),now()+6000
        page("playerWait")
        return service.poll(s)
    end

    -- eject() queues the physical drop for a later game tick. Only report
    -- delivery once the output drive is empty, and retry only the same ID.
    function service.eject(s)
        if s.cleared then return end
        if safe(disk.isPresent,s.output)==false then
            s.ejected,s.cleared=true,true
        elseif safe(disk.getID,s.output)~=s.id then
            s.ejected=false
        elseif now()-s.issuedAt>=3000 then
            s.ejected=false
        elseif not s.nextEject or now()>=s.nextEject then
            s.nextEject=now()+1000
            safe(disk.eject,s.output)
            if safe(disk.isPresent,s.output)==false then s.ejected,s.cleared=true,true end
        end
    end

    function service.response(s, msg, reader)
        local p = s.claim
        if not p or type(msg)~="table" or msg.request~=p.id then return end
        s.claim = nil
        if msg.error or not msg.status then
            if s.setup then return msg.error or "Check with the Casino Owner" end
            s.eligible, s.retryAt = nil, now()+6000
            s.diskHint = msg.error or "Update the bank computer"
        elseif p.op=="status" and msg.status=="available" and type(msg.starter)=="number" then
            s.eligible,s.starter,s.claimedCard = true,msg.starter,nil
            local supply, problem=ready(config,reader,s)
            s.diskHint=supply and "One free floppy disk per player" or problem
        elseif msg.status=="claimed" then
            s.eligible,s.claimedCard=false,msg.claimedCard
            s.resume,s.ticket,s.starter=msg.resume,msg.ticket,msg.starter
            s.diskHint=s.resume and "Reinsert your new disk to set the PIN" or "Already claimed. Ask the Casino Owner."
        elseif p.op=="reserve" and msg.status=="reserved" then
            return loadDisk(s,p,reader)
        elseif p.op=="bind" and msg.status=="bound" then
            local problem=checkSetup(s)
            if problem then return problem end
            s.last=now()
            page("playerSetup")
        elseif p.op=="activate" and msg.status=="issued" and msg.card==s.id and msg.balance==s.starter then
            if safe(disk.getID,s.output)==s.id then
                safe(disk.setLabel,s.output,s.visitor.name)
            end
            s.setup,s.ticket,s.resume,s.first=nil,nil,nil,nil
            s.issuedAt,s.balance=now(),msg.balance
            service.eject(s)
            page("playerIssued")
        else
            if s.setup then return "Check with the Casino Owner" end
            s.eligible,s.diskHint=false,"Update the bank computer"
        end
    end
    return service
end
]====],
}
local function install(...)
-- CC:Tweaked. Run with Pastebin, via bank-downloader.lua, or as a bundled release.
local source, target = ...
local hashModule = {"sha256.lua", "0x428a2f98, 0x71374491"}
local files = {
    {"bankAPI.lua", "function adminDiskOwner"},
    {"bankUI.lua", "s.diskOwner"},
    hashModule,
    {"control.lua", "bankAPI.adminDiskOwner"},
    {"startup.lua", "local function revokeCardSessions"},
}
local bankID
local function chooseBank(default)
    default=default or "6829"
    write("Bank computer ID ["..default.."] > ")
    local input = read()
    if input == "" then input = default end
    assert(input:match("^%d+$") and tonumber(input)<=2147483647, "Invalid bank ID")
    bankID = tostring(tonumber(input))
end
local function choosePlayer()
    local previous
    if fs.exists("/startup.lua") then
        local old=assert(fs.open("/startup.lua","r"))
        local code=old.readAll()
        old.close()
        if code and code:find("casino_player_v1",1,true) then
            previous=code:match("local bankServer%s*=%s*(%d+)")
        end
    end
    chooseBank(previous)
    print("Player terminal ID  #"..os.getComputerID())
    files = {{"bankUI.lua","s.hardware"},
        {"floppy.lua","msg.claimedCard"},
        {"player.lua","s.claimedCard","/startup.lua"}}
end
local function chooseLeaderboard()
    write("Install as startup.lua? (y/n) > ")
    local boot = read():lower()
    assert(boot=="j" or boot=="y" or boot=="n", "Canceled")
    chooseBank()
    files = {{"leaderboard.lua", "casino_bank_names_v1", boot=="n" and "/leaderboard.lua" or "/startup.lua"}}
end
print("CASINO BANK  /  Installation")
if target == "bank" and fs.exists("/startup.lua") and fs.exists("/sha256.lua") then
    local old = assert(fs.open("/sha256.lua", "r"))
    local code = old.readAll()
    old.close()
    if code and code:find("math.fmod(2 ^ p, p)", 1, true) then
        print("Found a version that can freeze on boot.")
        print("Repair keeps all settings and player IDs.")
        write("Repair sha256.lua only? [Y/n] > ")
        local answer = read():lower()
        if answer=="" or answer=="y" or answer=="j" then
            files = {hashModule}
        elseif answer~="n" then
            error("Canceled", 0)
        end
    end
elseif target == "leaderboard" then
    chooseLeaderboard()
elseif target == "player" then
    choosePlayer()
elseif type(source) ~= "function" then
    print("1  Bank computer")
    print("2  Leaderboard")
    print("3  Player terminal")
    write("Choose > ")
    local choice = read()
    if choice == "2" then
        chooseLeaderboard()
    elseif choice == "3" then
        choosePlayer()
    elseif choice ~= "1" then
        error("Canceled", 0)
    end
    assert(http and http.get, "HTTP is disabled")
    source = function(name)
        write("Pastebin ID for "..name.." > ")
        local input = read():gsub("^%s+", ""):gsub("%s+$", "")
        local id = input:match("pastebin%.com/raw/([%w]+)") or input:match("pastebin%.com/([%w]+)") or input:match("^([%w]+)$")
        assert(id and #id==8, "Invalid Pastebin ID")
        local response = assert(http.get("https://pastebin.com/raw/"..id))
        local data = response.readAll()
        response.close()
        return data
    end
end

local terminalList
if files[1][1]=="bankAPI.lua" then
    print("Allow player terminals to issue $10,000 cards.")
    print("Enter terminal IDs separated by spaces.")
    write("Player IDs [Enter to disable issuance] > ")
    local ids = {}
    for id in read():gmatch("%S+") do
        assert(id:match("^%d+$") and tonumber(id)<=2147483647, "Invalid terminal ID")
        ids[#ids+1] = "["..tonumber(id).."]=true"
    end
    if #ids>0 then terminalList = "{"..table.concat(ids,",").."}" end
end

-- Validate everything before changing installed files. Only replace programs.
for _, file in ipairs(files) do
    local name, marker = file[1], file[2]
    file.path = file[3] or "/"..name
    file.data = source(name)
    assert(file.data and file.data:find(marker, 1, true), "Wrong file - "..name)
    if bankID and (name == "player.lua" or name == "leaderboard.lua") then
        local count
        file.data, count = file.data:gsub("bankServer%s*=%s*%d+", "bankServer = "..bankID, 1)
        assert(count==1, "Could not set the bank ID")
    end
    if terminalList and name=="startup.lua" then
        local count
        file.data, count = file.data:gsub("playerComputers = nil", "playerComputers = "..terminalList, 1)
        assert(count==1, "Could not set the player terminal IDs")
    end
    assert(load(file.data, "@"..name, "t", {}))
    assert(not fs.isDir(file.path) and not fs.isReadOnly(file.path), "Cannot write to "..file.path)
end

local backup = "/casino-update-backup-"..tostring(os.epoch("utc"))
while fs.exists(backup) do backup = backup.."-1" end
fs.makeDir(backup)
local function deploy()
    for i, file in ipairs(files) do
        file.staged = fs.combine(backup, "new-"..i)
        local f = assert(fs.open(file.staged, "w"))
        f.write(file.data)
        f.close()
        if fs.exists(file.path) then
            file.copy = fs.combine(backup, fs.getName(file.path))
            fs.copy(file.path, file.copy)
        end
    end
    for _, file in ipairs(files) do
        if file.copy then fs.delete(file.path) end
        file.changed = true
        fs.move(file.staged, file.path)
    end
end
local ok, err = pcall(deploy)
if not ok then
    for _, file in ipairs(files) do
        if file.changed then
            if fs.exists(file.path) then fs.delete(file.path) end
            if file.copy then fs.copy(file.copy, file.path) end
        end
    end
    printError("Installation failed - "..tostring(err))
    printError("Backup saved in "..backup)
    return
end
print("Installation complete.")
print("Backup saved in "..backup)
print("Accounts and data kept intact.")
if files[1][1]=="bankUI.lua" then
    print("Before reboot, run the following command")
    print("set shell.allow_disk_startup false")
end
print("Remove the disk and type reboot.")
end
install(function(name) return files[name] end, "player")
