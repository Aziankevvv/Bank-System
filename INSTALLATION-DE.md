# Bank und Leaderboard aktualisieren

Diese Dateien basieren auf dem Bank-Installer `JPkppFZV` und dem vorhandenen
Casino-Leaderboard. Vor dem Austausch die bisherigen Programme sowie die
Bankdaten im Ordner `/saves` und die Datei `/leaderboard_data` sichern.

Auf dem Bankcomputer die folgenden Dateien ersetzen:

* `bank-startup.lua` als `/startup.lua` speichern.
* `bankAPI.lua` als `/bankAPI.lua` speichern.
* `control.lua` als `/control.lua` speichern.

`json.lua`, `/saves` und `/atms` bleiben erhalten. Der ursprüngliche Installer
lädt die alten Programmdateien herunter und darf nach dem Austausch nicht erneut
ausgeführt werden. Danach den Bankcomputer neu starten.

Auf dem Leaderboard-Computer die Datei `leaderboard.lua` ersetzen und das
Leaderboard neu starten. Falls es dort als `/startup.lua` automatisch startet,
die neue Datei unter diesem Namen speichern. Der Leaderboard-Computer und die
Bank müssen über ihr vorhandenes Rednet-Netz verbunden sein. Die Bank-ID ist im
Leaderboard auf 6829 eingestellt.

Im Bankmenü mit `Filipp` anmelden und `Remove account` anklicken. Die
numerische Floppy-ID eingeben und nach Prüfung
von ID und Guthaben mit `DELETE` bestätigen. Dabei werden das Bankkonto und
sein Guthaben gelöscht. Das Leaderboard entfernt den Eintrag normalerweise
innerhalb weniger Sekunden; falls es offline ist, geschieht dies nach seiner
Rückkehr ins Netzwerk. Die Bank speichert den Zustand in
`/bank_account_lifecycle`: Diese Datei und ihre `.bak`-Sicherung aufbewahren.

Später kann dieselbe Floppy über `Create account` wieder als neues
Konto angelegt werden. Alte, verspätet eintreffende Spielergebnisse stellen den
gelöschten Ranglisteneintrag nicht wieder her.

Mit `Rename floppy` eine eingelegte Floppy umbenennen. Dabei bleiben ihre ID,
das Bankkonto und das Guthaben erhalten. Nach jeder Menüaktion ist erneut das
Passwort erforderlich. Die Schaltflächen lassen sich auf einem Advanced
Computer anklicken; alternativ funktionieren Pfeiltasten und Enter.
