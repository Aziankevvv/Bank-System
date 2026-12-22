-- Casino Bank | CC:Tweaked | Offline-Installation
local files = {
    ["player.lua"] = [====[
-- Casino Bank | Dedicated player terminal. Install on a separate computer.
local bankServer = 6829
local drive, modem = "bottom", "top"
local protocol = "casino_player_v1"
local draw = dofile("/bankUI.lua")
local s, buttons, pending, sequence = {}, {}, nil, 0
local function now() return os.epoch("utc") end
local function diskID()
    if peripheral.getType(drive) == "drive" then return disk.getID(drive) end
end
local function connect()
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
local function reset(eject)
    if s.token then send({action="logout",token=s.token,request="logout"}) end
    if eject and s.id and s.id == diskID() then pcall(disk.eject,drive) end
    pending = nil
    s = {player=true,tick=0,last=now()}
    connect()
    s.id = diskID()
    page(s.id and "playerPin" or "playerIdle")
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
        if msg.locked or action=="login" then reset(false)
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
    if action=="login" then s.token=msg.token end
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
    if s.page=="playerPin" then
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
    if s.page=="playerPin" then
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
    if id=="logout" then reset(true) return end
    if pending or not s.id then return end
    s.flash,s.flashUntil=id,s.tick+2
    if id=="submit" then submit()
    elseif id=="cancel" or id=="back" then
        if s.page=="playerPin" then reset(true)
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
    if not s.id or #buttons==0 then return end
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
            activate(s.focus or (s.page=="playerAccount" and "transfer" or "submit"))
        end
    end
end
reset(false)
local timer=os.startTimer(0.13)
buttons=draw(s)
while true do
    local event,a,b,c=os.pullEventRaw()
    local tick=event=="timer" and a==timer
    if tick then timer=os.startTimer(0.13) end
    local redraw=true
    if event=="terminate" or (event=="key" and a==keys.f12) then
        reset(true)
    elseif (event=="disk_eject" and a==drive) or (s.id and diskID()~=s.id) then
        reset(false)
    elseif s.id and now()-s.last>=60000 then
        reset(true)
        notice("Signed out due to inactivity")
    elseif pending and now()>=pending.deadline then
        local transfer=pending.action=="send"
        reset(false)
        notice(transfer and "Check balance before sending again" or "Bank did not respond",true)
    elseif event=="rednet_message" and a==bankServer and c==protocol then
        response(b)
    elseif event=="disk" and a==drive then
        reset(false)
        if not s.id then notice("Please insert an ID card",true) end
    elseif event=="peripheral" or event=="peripheral_detach" then
        if a==drive or a==modem then reset(false) end
    elseif tick then
        s.tick=s.tick+1
        if s.message and now()>=s.untilTime then s.message=nil end
        if not s.id and diskID() then reset(false) end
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
        if s.id and s.page ~= "playerAccount" then button("logout", R-9, 1, 10, 1, "Sign out", wine, rose)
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
    card(s, "PLAYER BANKING", "Welcome")
    local offset = math.floor(1.5+1.5*math.sin(s.tick*0.4))
    local x = math.floor((W-14)/2)
    fill(x, 9+offset, 15, 3, mint)
    fill(x, 10+offset, 15, 1, deep)
    put(x+1, 10+offset, "ID", white)
    fill(x-2, 14, 19, 1, raised)
    center(L, 16, width, s.drive and "Insert your ID card" or "Connect a disk drive", white)
    footer(s, s.online and "Check your balance or send money" or "Modem offline")
end

local function playerAccount(s)
    header(s)
    card(s, "CARD  #"..s.id, money(s.balance), "Balance", s.name or "Unnamed")
    button("transfer", L, 9, width, 3, "Transfer money  >", mint, ink)
    pair(13, 3, {"refresh","Refresh balance",surface,aqua},{"logout","End & eject",wine,rose})
    footer(s, "Auto sign-out after 60 seconds idle")
end

local function playerInput(s)
    local pin = s.page == "playerPin"
    local amount = s.page == "playerAmount"
    header(s)
    card(s, "CARD  #"..s.id, pin and "Enter your 5-digit PIN" or money(s.balance),
        nil, not pin and (s.name or "Unnamed") or nil)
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
    pair(15, 3, {"cancel",pin and "Eject" or "Back"}, {"submit",pin and "Sign in" or amount and "Review" or "Next",mint,ink})
    footer(s, pin and "Your PIN stays hidden" or amount and "Sending to card #"..s.target or "Enter the recipient's card ID")
end

local function playerWait(s)
    header(s)
    center(L, 8, width, "Waiting for the bank"..("."):rep(1+s.tick%3), mint)
    footer(s, "Keep your card in the drive")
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
    playerIdle=playerIdle, playerAccount=playerAccount, playerPin=playerInput,
    playerTarget=playerInput, playerAmount=playerInput, playerWait=playerWait,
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
}
local function install(...)
-- CC:Tweaked. Run with Pastebin, via bank-downloader.lua, or as a bundled release.
local source, target = ...
local files = {
    {"bankAPI.lua", "function adminRename"},
    {"bankUI.lua", "Search ID or name"},
    {"sha256.lua", "pbkdf2 = pbkdf2"},
    {"control.lua", "local function beginRename"},
    {"startup.lua", "bankAPI.broadcastAccounts"},
}
local bankID
local function chooseBank()
    write("Bank computer ID [6829] > ")
    local input = read()
    if input == "" then input = "6829" end
    assert(input:match("^%d+$") and tonumber(input)<=2147483647, "Invalid bank ID")
    bankID = tostring(tonumber(input))
end
local function choosePlayer()
    chooseBank()
    files = {{"bankUI.lua","local function playerAccount"},
        {"player.lua","casino_player_v1","/startup.lua"}}
end
local function chooseLeaderboard()
    write("Install as startup.lua? (y/n) > ")
    local boot = read():lower()
    assert(boot=="j" or boot=="y" or boot=="n", "Canceled")
    chooseBank()
    files = {{"leaderboard.lua", "casino_bank_names_v1", boot=="n" and "/leaderboard.lua" or "/startup.lua"}}
end
print("CASINO BANK  /  Installation")
if target == "leaderboard" then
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

-- Validate everything before changing installed files. Only replace programs.
for _, file in ipairs(files) do
    local name, marker = file[1], file[2]
    file.path = file[3] or "/"..name
    file.data = source(name)
    assert(file.data and file.data:find(marker, 1, true), "Wrong file - "..name)
    if bankID and name ~= "bankUI.lua" then
        local count
        file.data, count = file.data:gsub("bankServer%s*=%s*%d+", "bankServer = "..bankID, 1)
        assert(count==1, "Could not set the bank ID")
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
