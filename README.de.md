# Mic Remote für DJI Mic 2

**[Mac-App herunterladen](https://github.com/jenstools/dji-mic-remote/releases/download/v1.5/Mic-Remote-1.5-macOS-arm64.zip)** · [Version 1.5 und Prüfsumme](https://github.com/jenstools/dji-mic-remote/releases/tag/v1.5) · [Drei praktische Arbeitsabläufe](Mit-dem-Mikro-arbeiten.md) · [English](README.md)

Mit dem DJI Mic 2 kannst du direkt in ChatGPT, Claude, Codex und Texteditoren diktieren. **TinyASR · DE** verarbeitet deutsche Sprache lokal auf deinem Mac. Das Modell ist im Download enthalten. Du brauchst einen Mac mit Apple Silicon und macOS 13 oder neuer.

## Auf einem Mac wiederherstellen

1. Bei GitHub als berechtigter Nutzer anmelden. Die [App als ZIP](https://github.com/jenstools/dji-mic-remote/releases/download/v1.5/Mic-Remote-1.5-macOS-arm64.zip) herunterladen und entpacken. Eine laufende Mic Remote vorher mit **Disconnect** vom Sender trennen und beenden. Bei einer vorhandenen neueren Version zuerst deren Stand sichern.
2. **Mic Remote.app** in den Ordner **Programme** ziehen. Die Kopie ist lokal signiert und nicht von Apple notarisiert. Sollte macOS sie blockieren, lässt sich die App mit der Anleitung unten aus diesem Repository lokal bauen.
3. Ein als Laufwerk verbundenes DJI Mic 2 auswerfen und das USB-Kabel abziehen. Den Empfänger ausgeschaltet lassen. Leuchtet der Sender grün, **Record** drei Sekunden gedrückt halten. Dann **Link** zwei Sekunden halten, bis die LED schnell blau blinkt. In den Bluetooth-Einstellungen des Mac mit **DJI-MIC2** verbinden. Die LED leuchtet dann durchgehend blau. Der Mac sollte seine normalen Lautsprecher und sein bisheriges Standardmikrofon weiterverwenden.
4. App starten, **Connect Mic 2** wählen und auf **Controls ready** warten. Für Deutsch unter **Dictation → TinyASR · DE** auswählen. **Use in apps** ist der Live-Modus. In **Practice** bleibt das Diktat im Fenster.
5. Bluetooth und für das Einfügen in andere Apps die von macOS erfragte Bedienungshilfen-Freigabe erteilen. Je nach macOS-Version findest du sie unter **Datenschutz & Sicherheit → Bedienungshilfen** oder unter **Datenschutz & Sicherheit → Umgehen von Schutzfunktionen für System und Apps → + → Zuletzt angefordert**. Diese Freigabe erlaubt weitreichende Steuerung des Mac. Nur der selbst geprüften App erteilen. **Accessibility allowed** bestätigt die Freigabe.
6. Für den Autostart in **Systemeinstellungen → Allgemein → Anmeldeobjekte → Bei der Anmeldung öffnen** die installierte App hinzufügen. Der Autostart öffnet die App. Nach dem Einschalten des Senders bleibt **Connect Mic 2** nötig.

Beim ersten Test ein leeres TextEdit-Dokument verwenden. **Record** drücken, einen Satz sprechen, **Record** erneut drücken, den Text abwarten und kurz **Power** drücken. Das sollte die letzte Bearbeitung zurücknehmen. Im Terminal vor **Link** den Text prüfen, da Return dort einen Befehl ausführen kann.

## Bedienung

| Kurzer Tastendruck | Use in apps | Collect |
| --- | --- | --- |
| Record | Diktat starten und stoppen | Einen Punkt aufnehmen |
| Link | Nach Prüfung Return auslösen | Nummerierte Liste einfügen, ohne Return |
| Power | Letzte Bearbeitung zurücknehmen oder laufendes Diktat abbrechen | Letzten Punkt zurücknehmen |

**Customize buttons** ändert die Belegung. **Statistics** zeigt lokale Tageswerte und Zeiträume. **Show in menu bar** lässt das Menüleistensymbol ausblenden. Über das Dock lässt sich das Hauptfenster wieder öffnen. Die Akkuanzeige bleibt im Fenster sichtbar.

Bei einer Bluetooth-Störung mit der Meldung **MTU 666** den Sender ausschalten, fünf Sekunden warten und erneut verbinden. Die ausführliche Anleitung liegt auch in der App unter **Quick guide**.

## Wiederaufbau aus den Quellen

Der Quellstand enthält die Dateien aus dem Quellarchiv der installierten App sowie den für den Build nötigen TinyASR-Code, die komprimierten Modelle und das App-Symbol. Es sind keine Git-Submodule und keine zusätzlichen Modell-Downloads für TinyASR erforderlich.

Für den Build werden Apple Silicon, macOS, die Apple Command Line Tools mit Swift sowie Rust mit Cargo ab 1.87 benötigt. Der Build wurde mit Swift 6.1.2 getestet. Im Terminal im ausgecheckten Projektverzeichnis ausführen.

```bash
./test.command
./build.command
```

Der zweite Befehl erstellt ein neues App-Paket unter `dist/restore.XXXXXXXX/Mic Remote.app` und zeigt den genauen Pfad. Die installierte Version bleibt dabei unberührt. Für diesen Weg sind die Swift-Quellen unter [MicBridge/Sources/MicRemote](MicBridge/Sources/MicRemote), die [Tests](MicBridge/Tests/MicRemoteTests) und die Ressourcen im Repository maßgeblich. Das mitgelieferte Skript `MicBridge/build-remote.sh` allein würde standardmäßig nach /Applications schreiben. Das Startskript auf oberster Ebene wählt stattdessen einen separaten Ausgabeordner.

## Umfang des Backups

- Der Release enthält die App 1.5 mit TinyASR, Spracherkennung für Deutsch, Hilfetexten und Lizenzen. Für das öffentliche ZIP wurden lokale Debug-Pfade entfernt und die App erneut signiert. Die Prüfsumme steht im Release unter **SHA256SUMS.txt**.
- Optionales **Whisper** nutzt ein separat installiertes `/opt/homebrew/bin/whisper-cli` und eine lokale Modelldatei. Die [unterstützten Pfade](MicBridge/Sources/MicRemote/LocalSpeech.swift) stehen im Quellcode. **FluidVoice** benötigt eine eigene Installation und Konfiguration mit BlackHole 2ch. Diese externen Installationen gehören nicht zum Backup.
- Freigaben, Bluetooth-Kopplung, Autostart, geänderte Tastenbelegungen, weitere persönliche Einstellungen und Nutzungsstatistiken bleiben auf dem jeweiligen Mac. Es werden keine persönlichen Audioaufnahmen, Diktate oder Diagnosedaten mitgesichert.
- Das optionale Werkzeug [tools/routes.swift](tools/routes.swift) zeigt die Audiogeräte an. Mit `--restore` stellt es DJI-Standardgeräte auf die im Skript angegebenen Geräte um, sofern diese eindeutig verfügbar sind. Prüfe deshalb zuerst die Gerätenamen im Skript. Die App startet es nicht.
- Dieses Repository sichert einen Versionsstand. Spätere Änderungen müssen erneut mit Git übertragen werden. Ein neuer App-Release erfordert ein neu gepacktes ZIP und eine neue Prüfsumme.

## Herkunft und Lizenzen

- [DJI-Mic-Bridge](https://github.com/conradwhitmore/DJI-Mic-Bridge/tree/71d5ab88043ef87fb64f71b503ad8e1de511adeb) mit zusätzlichem MicRemote-Target. [MIT-Lizenz](MicBridge/LICENSE) und [Hinweise des Ursprungsprojekts](MicBridge/THIRD_PARTY_NOTICES.md). Der eigenständige HAL-Treiber des Ursprungsprojekts ist kein Bestandteil dieses Builds.
- [Google liblc3](MicBridge/Vendor/liblc3/UPSTREAM.md) mit [Apache-2.0-Lizenz](MicBridge/Vendor/liblc3/LICENSE).
- [TinyASR](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84) mit dem Sprachpaket fr-de, [Apache-2.0-Lizenz](TinyASR/LICENSE) und [Silero VAD unter MIT](MicBridge/Resources/MicRemote/Silero-LICENSE.txt).
