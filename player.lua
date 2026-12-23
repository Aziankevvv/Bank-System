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
