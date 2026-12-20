<div align="center">

<img src="docs/assets/icon.png" width="112" alt="App-Symbol von Padly">

# Padly

**Macht aus jedem Gerät im WLAN ein Tastenfeld für deinen Mac. Ohne Installation, der Browser genügt.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-35383D)
![Swift 6](https://img.shields.io/badge/Swift-6-C4356F)
![Keine Abhängigkeiten](https://img.shields.io/badge/Abh%C3%A4ngigkeiten-keine-2F7050)

<img src="docs/assets/hero.png" alt="Die Padly-Tasten im Browser, links im Querformat, rechts im Hochformat">

[Einrichtung](#einrichtung) · [Kopplung](#kopplung) · [Plugins](#plugins) · [Sicherheit](#sicherheitsmodell)

</div>

- **Tastenkürzel, Apps, Skripte, Medien** auf einen Fingertipp, auch als Mehrfachaktion
- **Eigene Seiten und Farben**, eigene Bilder oder das Symbol der App
- **Nur im lokalen Netz**, gekoppelt mit sechsstelligem Code

## Laden

**[Neueste Version herunterladen](https://github.com/janluca22467/Padly/releases/latest)**, die ZIP entpacken und `Padly.app` in den Programme-Ordner ziehen. Ab macOS 14. Die App ist nicht notarisiert: beim ersten Start in den Systemeinstellungen unter „Datenschutz & Sicherheit“ auf „Dennoch öffnen“ klicken.

## Am Mac

Seiten, Tasten und Aktionen legst du im Padly-Fenster an.

<img src="docs/assets/mac.png" width="760" alt="Das Padly-Fenster am Mac mit der Seitenliste, dem Tastenraster und der Auswahl für die Browser-Anzeige">

## Einrichtung

1. `Padly.xcodeproj` in Xcode öffnen, Schema `Padly`, ausführen.
2. Das Signier-Team ist im Projekt eingetragen. Auf einem anderen Mac unter „Signing & Capabilities“ das eigene Team wählen.
3. Die App erscheint nur in der Menüleiste. Beim ersten Start erklärt ein Fenster die Berechtigungen.
4. Fragt die macOS-Firewall nach eingehenden Verbindungen, erlauben.

Tests:

```bash
xcodebuild -project Padly.xcodeproj -scheme Padly test
```

## Kopplung

1. Im Menüleistenfenster die Adresse (z. B. `http://192.168.1.74:8787`) oder den QR-Code auf dem Gerät öffnen.
2. Den sechsstelligen Code eingeben und dem Gerät einen Namen geben.
3. Das Gerät erhält ein zufälliges Token und bleibt gekoppelt.

Für echtes Vollbild auf iPhone und iPad in Safari „Teilen“ und „Zum Home-Bildschirm“ wählen und Padly von dort öffnen. Diese Web-App hat einen eigenen Speicher, deshalb ist einmal neu zu koppeln. Android, iPad und Desktop-Browser wechseln zusätzlich beim ersten Antippen ins Vollbild.

Geräte lassen sich unter „Geräte“ entfernen. Das Token ist dann sofort ungültig und offene Verbindungen werden getrennt.

## Berechtigungen

| Berechtigung | Wofür | Ohne sie |
|---|---|---|
| Bedienungshilfen | Kurzbefehle, Lautstärke, Medientasten, Sperren | Die Taste zeigt „Gesperrt“ und nennt den Grund |
| Lokales Netzwerk, Firewall | Geräte erreichen den Server | Keine Verbindung |
| Mitteilungen | Nur für Plugins mit diesem Recht | Das Plugin meldet einen Fehler |

Apps starten, Skripte und „Bildschirm aus“ funktionieren ohne Bedienungshilfen.

## Tasten und Seiten

- Der Browser zeigt nur Seiten und Tasten. Angelegt und geändert wird ausschließlich am Mac.
- Das Raster füllt den ganzen Bildschirm, freie Plätze bleiben frei. Pro Seite lässt sich am Mac unter „Im Browser“ stattdessen „Tasten ausfüllen“ wählen, dann fallen leere Zeilen und Spalten weg.
- Im Hochformat werden Spalten und Zeilen getauscht.
- Farben: acht Vorgaben oder eine eigene Farbe. Die Schrift wird je nach Helligkeit hell oder dunkel.
- Symbole: eigener Symbolsatz, eigenes Bild oder bei „App starten“ automatisch das Symbol der App.
- Aktionen: Tastenkürzel, App starten, Systemaktion, Skript, Mehrfachaktion mit Verzögerungen, Plugin-Aktion.

Die Konfiguration liegt in `~/Library/Application Support/Padly/config.json`. Vor jedem Import entsteht eine Sicherung im Unterordner `Backups`. Eine beschädigte Datei wird umbenannt und nicht überschrieben.

## Updates

Padly prüft beim Start und alle sechs Stunden auf neue Versionen, außerdem über „Jetzt prüfen“ unter „Allgemein“.

- **Padly:** fragt vor dem Aktualisieren, sichert die bisherige App und startet neu. Eingespielt wird nur, was zur Update-Signatur und zur Code-Signatur der laufenden App passt.
- **Plugins:** werden mit Sicherung sofort aktualisiert. Bei neuen Rechten fragt Padly vorher.

Ein Release entsteht so (vorher `MARKETING_VERSION` erhöhen):

```bash
swift tools/release.swift "Was ist neu"
gh release create v1.2 dist/release/Padly-1.2.zip dist/release/update.json --title "Padly 1.2"
```

## Sicherheitsmodell

- Angenommen werden nur Verbindungen von Loopback und privaten IPv4-Netzen (10/8, 172.16/12, 192.168/16).
- Der Browser kann nur Tasten auslösen. Es gibt keine Nachricht, die etwas verändert.
- Der `Host`-Header muss eine solche Adresse, `localhost` oder ein `.local`-Name sein. Fremde `Origin`-Header werden abgelehnt.
- Ohne gültiges Token wird nichts ausgeführt. Jede Nachricht prüft, ob das Gerät noch gekoppelt ist.
- Pairing-Code: 5 Fehlversuche sperren die Adresse für 5 Minuten, 10 Fehlversuche insgesamt erneuern den Code und sperren alle für 1 Minute. Nach jeder Kopplung gibt es einen neuen Code.
- Tokens haben 256 Bit. Am Mac liegt im Schlüsselbund nur der SHA-256-Wert, im Browser das Token im `localStorage`.
- Der Browser schickt nur Tasten-IDs. Befehle, Pfade oder Argumente nimmt der Server nicht an.
- Skripte laufen ohne Shell-Interpretation der Argumente, mit Zeitlimit. Nicht ausführbare Dateien startet `/bin/zsh`.
- Die App läuft ohne App Sandbox, weil sie Tastendrücke erzeugt und Skripte startet.
- **Die Verbindung ist unverschlüsselt (HTTP).** Wer im selben Netz mitlesen kann, sieht Code und Token. Nur in vertrauenswürdigen Netzen verwenden.

## Abhängigkeiten

Keine Drittanbieter. Die Symbole in `IconSet.swift` sind selbst gezeichnet. Verwendet werden Network, JavaScriptCore, CryptoKit, Security, Compression, CoreImage und UserNotifications aus macOS.

## Plugins

Ein Plugin ist eine `.padplug`-Datei. Sie läuft in einem eigenen Prozess mit Sandbox und bekommt nur die Rechte, die du beim Import bestätigst.

| Weg | So geht es |
|---|---|
| Bibliothek | In der App „Plugins“ → „Bibliothek…“ ([padly-plugins](https://github.com/janluca22467/padly-plugins)) |
| Selbst bauen lassen | Mit [padly-plugin-builder](https://github.com/janluca22467/padly-plugin-builder) |
| Von Hand | Format und Schnittstelle in [docs/plugins.md](docs/plugins.md) |

## Bekannte Grenzen

- Globale Kurzbefehle, die macOS selbst abfängt (z. B. ⌘Leertaste), lassen sich nicht aufnehmen.
- App-Symbole bei „App starten“ gehören den jeweiligen Herstellern und werden nur an gekoppelte Geräte geschickt.
