# Casino Bank für CC:Tweaked

Die Bank läuft am **Bankcomputer**. Verwende für Farben und Mausklicks einen Advanced Computer. Die Oberfläche benötigt mindestens 42 × 18 Zeichen. Ein angeschlossener Monitor zeigt nur Summen und Münzbestand.

Für **Name und ID auf der Rangliste** aktualisiere beide Rechner. `Bank-Setup.lua` gehört auf den Bankcomputer und `Leaderboard-Setup.lua` auf den separaten Leaderboard-Computer.

## Installieren oder aktualisieren

1. Sichere vor dem Update den Bankcomputer, insbesondere `/saves`, `/atms`, `/bank_account_lifecycle` samt Sicherung, `/log` und bei späteren Updates `/bank_admin`. Notiere abweichende Einstellungen in `startup.lua`. Beende den bisherigen Bankdienst und lass während der Umstellung keine Automaten buchen.
2. Schließe das Diskettenlaufwerk unten und das Modem oben an. Für die lokale Kartenliste brauchst du weder Karte noch Modem.
3. Kopiere **nur `Bank-Setup.lua`** aus dem ZIP oder dem Ordner `dist` auf eine Datendiskette. Lege sie in den laufenden Bankcomputer ein und gib in CraftOS den folgenden Befehl ein. Ersetze bei Bedarf `disk` durch den tatsächlichen Laufwerksnamen.

   ```text
   disk/Bank-Setup.lua
   ```

   Liegt die Datei direkt auf dem Bankcomputer, genügt `Bank-Setup.lua`. Der Installer funktioniert offline. Er prüft die Programme und sichert alte Versionen in `/casino-update-backup-…`. Er ersetzt die fünf Bankprogramme und lässt die Datenordner unangetastet.
4. Entferne die Installationsdiskette. Passe bei Bedarf den Block `config` ganz oben in `/startup.lua` an. Bei Kundenkarten empfiehlt es sich, den Start von fremden Disketten zu deaktivieren. So startet auch mit gesteckter Karte die lokale Bank. Siehe [CC:Tweaked zum Startvorgang](https://tweaked.cc/reference/startup.html).

   ```text
   set shell.allow_disk_startup false
   reboot
   ```

5. Richte beim ersten Start **selbst** ein neues Admin-Passwort mit 8 bis 64 Zeichen ein und wiederhole es. Wer zuerst vor dem Rechner sitzt, kann den Zugang einrichten. Das alte fest im Programm hinterlegte Passwort entfällt. Verwende ein eigenes Spielpasswort. Der Prüfwert liegt in `/bank_admin` und bleibt beim nächsten Update erhalten.

**Alternative mit direktem Dateizugriff.** Kopiere den Inhalt von `Bankcomputer/` aus dem ZIP direkt ins Hauptverzeichnis des Computers. Die fünf Dateien heißen `startup.lua`, `control.lua`, `bankAPI.lua`, `bankUI.lua` und `sha256.lua`. Bei diesem Weg musst du die alten Programme selbst sichern. Dann weiter mit Schritt 4.

Im Quellprojekt kannst du auch `bank-downloader.lua` mit `install.txt` und den fünf Dateien aus demselben Verzeichnis starten. Das Skript `install.txt` unterstützt separat den bisherigen Pastebin-Ablauf mit einzelnen Datei-IDs. Keine alten Pastebin-Installer verwenden, da sie die alten Programme zurückspielen.

## Namen auf dem Leaderboard einrichten

1. Melde dich an der Bank an und notiere die Bank-ID oben in der Startansicht. Mit F8 siehst du die ID auch im Wartungsfenster. Kehre mit **Abbrechen** zurück.
2. Sichere auf dem Leaderboard-Computer `/leaderboard_data`, die zugehörige `.bak` und das bisherige Programm. Notiere eigene Einstellungen für Monitor und Spielecomputer. Beende die Rangliste.
3. Starte dort `disk/Leaderboard-Setup.lua` von der Datendiskette oder `Leaderboard-Setup.lua` direkt vom Rechner. Wähle **j**, falls die Rangliste als `/startup.lua` automatisch startet. Mit **n** landet sie unter `/leaderboard.lua`. Gib die ID des **Bankcomputers** ohne Raute ein. Enter übernimmt die Voreinstellung 6829.
4. Stelle bei Bedarf die Monitor- und Spieleinstellungen in `CONFIG` wieder her, entferne die Diskette und starte das Leaderboard mit `reboot` bzw. `leaderboard.lua`. Alternativ kannst du `Leaderboard/leaderboard.lua` aus dem ZIP selbst kopieren und oben `bankServer` eintragen.
5. Verbinde die Rechner über das vorhandene Rednet. Wähle an der Bank **Rename**, dann eine ID und **Speichern**. Bei einer bereits gelisteten Karte ändert sich der Name, der Spielstand bleibt bestehen. Neue Karten erscheinen nach der ersten Spielmeldung. Die Bank wiederholt den Abgleich alle drei Sekunden, auch wenn die Konsole gesperrt ist.

Die Bank speichert den Anzeigenamen in `/bank_account_lifecycle`. Bewahre diese Datei zusammen mit den Konten auf. Ein bestehender Diskettenname wird beim ersten Einlesen übernommen, sofern die ID noch keinen Bankeintrag in dieser Datei hat. Bei einer neu ausgegebenen, ehemals gelöschten ID vergib den Namen neu. Ein gespeicherter Bankname hat Vorrang vor abweichenden Namen aus den Spielen.

## Im Betrieb

| Aufgabe | So geht es |
| --- | --- |
| Konto erstellen | **Konto anlegen** wählen, Diskette einlegen und die fünfstellige PIN zweimal eingeben. Führende Nullen bleiben erhalten. Ein neues Konto startet mit 0,00 $. |
| Vorhandene Karte | Auf der Startseite Karte einlegen oder **Karte lesen** drücken. Das Konto öffnet sich ohne Kunden-PIN. Mit **Auswerfen** beendest du die Bearbeitung dieser Karte. |
| Ohne Karte korrigieren | **Aktive ID-Karten** öffnen. Die Liste zeigt ID, Name und Guthaben. Nach Namen oder ID suchen oder über **Karten-ID** nach höchstem Guthaben sortieren. Die gewünschte Zeile anklicken. Zum Blättern Mausrad, Bild hoch oder Bild runter verwenden. |
| Buchen | Betrag mit Komma oder Punkt eingeben oder Schnellbeträge addieren. **C** leert das Feld und **Max.** übernimmt das Guthaben. **Einzahlen** oder **Abbuchen** wählen, ID und neuen Saldo prüfen, dann **Jetzt buchen** drücken. |
| Überweisen | Betrag eingeben, **Überweisen** wählen, die Ziel-ID eingeben und beide IDs prüfen. |
| PIN neu vergeben | Im Konto **PIN ändern** wählen und die neue PIN zweimal eingeben. Die bisherige PIN wird nie angezeigt. |
| Karte umbenennen | **Rename** im Konto oder auf der Startseite drücken. Ohne Karte die ID aus der Liste auswählen. Namen mit 1 bis 32 Zeichen eingeben und **Speichern** drücken. Die Bank aktualisiert die Beschriftung der passenden Diskette sofort oder beim nächsten Einlesen am Bankcomputer. ID, Guthaben und PIN bleiben gleich. |
| Konto entfernen | Im Konto **Löschen** drücken und `DELETE` eingeben. Das löscht auch das Guthaben. Für eine reine Korrektur **Abbuchen** verwenden. |
| Buchungen nachsehen | **Protokoll** zeigt die neuesten Einträge zuerst. Ein Stern markiert Admin-Aktionen. |
| Sperren | **Sperren**, F12 oder Strg+T. Nach fünf Minuten ohne Eingabe sperrt sich die Konsole von selbst. Die Automaten bleiben erreichbar. |
| Wartung | Nach der Anmeldung auf der Startseite F8 drücken und **Zu CraftOS** bestätigen. Damit stoppst du die Bank und öffnest die Shell. Mit `reboot` neu starten. |

Die Anmeldung gilt für mehrere Karten und Buchungen. Die Pfeiltasten oder Tab wählen eine Schaltfläche, Enter bestätigt. Die Eingabefelder sind direkt aktiv. Entfernst du eine physische Karte vor der Bestätigung, bricht der Vorgang ab. Eine Auswahl über die Liste bleibt unabhängig vom Laufwerk. Ändert sich der Saldo vor dem endgültigen Buchen, musst du den Betrag erneut prüfen.

## Konfiguration und Grenzen

* In `/startup.lua` bestimmen `drive` und `modem` die Anschlüsse. Die Voreinstellungen sind `"bottom"` und `"top"`. `idleSeconds = 300` legt die Zeit bis zur Sperre fest.
* Bestehende Automaten verwenden weiter das Protokoll `banking`. Ihre Abfragen und Buchungen brauchen die Kunden-PIN. Setze `allowATMCreation = false`, wenn nur die Admin-Konsole Konten erstellen darf. `trustedComputers = {[12]=true, [14]=true}` beschränkt Anfragen auf die angegebenen Computer-IDs. Trage dafür die IDs deiner Automaten und Spiele ein. Standardmäßig ist diese Liste ausgeschaltet.
* **Schütze den Bankcomputer und sein Netzwerk.** Die Konsole ist für Spielgeld gedacht. Wer auf die Dateien zugreifen kann, kann auch die bisherigen Kontodaten einschließlich PIN lesen. [Rednet](https://tweaked.cc/module/rednet.html) schützt Nachrichten und Absender-IDs nicht vor Mitlesen oder Fälschung. Eine ID-Liste allein verhindert daher keinen Betrug. Verwende möglichst ein separates, kontrolliertes Netzwerk.
* Neue Protokolle enthalten keine PIN-Felder. Alte Protokolle und Sicherungen können PINs enthalten. Das Programm behält `/log` und die vorherige Datei `/log.old`. Ab rund 64 kB wird die ältere Generation ersetzt. Sichere benötigte Nachweise vorher.
* Konten bleiben in `/saves/<ID>` mit Guthaben in der ersten und PIN in der zweiten Zeile. Beträge müssen positiv sein und höchstens zwei Nachkommastellen haben. Der maximale Saldo ist 999.999.999.999,99 $. Unlesbare oder ungültige Kontodateien werden gezählt und übersprungen. Prüfe in diesem Fall die gesicherten Originaldateien. Laufende Schreibvorgänge verwenden `/bank_pending` und Dateien mit Endung `.new`. Bewahre sie bei einem Abbruch für den Neustart auf.
* Das separate Leaderboard läuft wie bisher auf seinem eigenen Rechner. Prüfe dort `bankServer = 6829` in `leaderboard.lua` und passe den Wert an die ID des Bankcomputers an. Löschungen und Neuanlagen werden weiter über Rednet gemeldet. Das Leaderboard zeigt den zuletzt von den Spielen gemeldeten Saldo. Für eine Korrektur gilt der aktuelle Stand in **Aktive ID-Karten**.
* Die Datei `bank.lua` im ursprünglichen Repository gehört zu Blackjack. Sie wird für die Bankinstallation nicht gebraucht. Die Passwortprüfung verwendet eine für Lua 5.2 angepasste Version von [CCryptoLib](https://github.com/migeyel/ccryptolib) mit MIT-Lizenz in `sha256.lua`.

## Paket und Tests aus den Quellen

Mit `python tools/package.py` entstehen `dist/Bank-Setup.lua`, `dist/Leaderboard-Setup.lua` und `dist/Casino-Bank.zip`. Die Tests laufen im Projektverzeichnis mit Lua 5.2 gegen ein simuliertes Terminal, Laufwerk, Rednet und Dateisystem. Der letzte Befehl prüft auch das Leaderboard, beide Installer und die Wiederherstellung bei einem Fehler.

```text
python tools/package.py
lua -e "checkRelease=true" tests/bank_spec.lua
```
