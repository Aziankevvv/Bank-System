--Made by Mavric on YouTube--

--do "pastebin run JPkppFZV"--
print("Installing Bank server")
sleep(1)
fs.makeDir("/saves")
fs.makeDir("/atms")
shell.run("pastebin get mw0fcpvq startup.lua")
shell.run("pastebin get 4U3LyfVh bankAPI.lua")
shell.run("pastebin get 6udyg1Fu control.lua")
shell.run("pastebin get vem35AgE json.lua")
sleep(1)
term.clear()
term.setCursorPos(1,1)
printError("Installed bank server, you can do CTRL+R to use the atm")
printError("or edit startup, bankAPi, and control for settings.")
printError("Got to Mavric on YouTube for more information.")