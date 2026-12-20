# Padly

Padly ist eine Menüleisten-App für macOS ab 14, die aus jedem Gerät im selben WLAN ein Tastenfeld für den Mac macht. Auf dem Gerät wird nichts installiert, es genügt der Browser.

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

Geräte lassen sich unter „Geräte“ entfernen. Das Token ist dann sofort ungültig und offene Verbindungen werden getrennt.

## Berechtigungen

| Berechtigung | Wofür | Ohne sie |
|---|---|---|
| Bedienungshilfen | Kurzbefehle, Lautstärke, Medientasten, Sperren | Die Taste zeigt „Gesperrt“ und nennt den Grund |
| Lokales Netzwerk, Firewall | Geräte erreichen den Server | Keine Verbindung |
| Mitteilungen | Nur für Plugins mit diesem Recht | Das Plugin meldet einen Fehler |

Apps starten, Skripte und „Bildschirm aus“ funktionieren ohne Bedienungshilfen.

## Tasten und Seiten

- Seiten haben ein eigenes Raster und eine Vorlage: Leer, Medien, Entwicklung, Präsentation.
- Aktionen: Tastenkürzel, App starten, Systemaktion, Skript, Mehrfachaktion mit Verzögerungen, Plugin-Aktion.
- Aktionen werden ausschließlich am Mac festgelegt. Der Browser kann Titel, Symbol und Farbe ändern sowie Tasten anlegen, verschieben, duplizieren und löschen. Neue Tasten haben keine Aktion, Duplikate übernehmen die vorhandene.
- „Bearbeiten im Browser sperren“ unter „Allgemein“ schaltet das Bearbeiten im Browser ab.

Die Konfiguration liegt in `~/Library/Application Support/Padly/config.json`. Vor jedem Import entsteht eine Sicherung im Unterordner `Backups`. Eine beschädigte Datei wird umbenannt und nicht überschrieben.

## Sicherheitsmodell

- Angenommen werden nur Verbindungen von Loopback und privaten IPv4-Netzen (10/8, 172.16/12, 192.168/16).
- Der `Host`-Header muss eine solche Adresse, `localhost` oder ein `.local`-Name sein. Fremde `Origin`-Header werden abgelehnt.
- Ohne gültiges Token wird nichts ausgeführt. Jede Nachricht prüft, ob das Gerät noch gekoppelt ist.
- Pairing-Code: 5 Fehlversuche sperren die Adresse für 5 Minuten, 10 Fehlversuche insgesamt erneuern den Code und sperren alle für 1 Minute. Nach jeder Kopplung gibt es einen neuen Code.
- Tokens haben 256 Bit. Am Mac liegt im Schlüsselbund nur der SHA-256-Wert, im Browser das Token im `localStorage`.
- Der Browser schickt nur Tasten-IDs. Befehle, Pfade oder Argumente nimmt der Server nicht an.
- Skripte laufen ohne Shell-Interpretation der Argumente, mit Zeitlimit. Nicht ausführbare Dateien startet `/bin/zsh`.
- Die App läuft ohne App Sandbox, weil sie Tastendrücke erzeugt und Skripte startet.
- **Die Verbindung ist unverschlüsselt (HTTP).** Wer im selben Netz mitlesen kann, sieht Code und Token. Nur in vertrauenswürdigen Netzen verwenden.

## Abhängigkeiten

Keine Drittanbieter. Verwendet werden Network, JavaScriptCore, CryptoKit, Security, Compression, CoreImage und UserNotifications aus macOS.

## Plugins

Ein Plugin ist ein ZIP-Archiv mit der Endung `.padplug`:

```
manifest.json
plugin.js
assets/        optional, PNG-Icons
ui/            optional, wird nicht ausgeführt
```

Das Beispiel liegt in `Examples/uhr`. Paket bauen (berechnet die Prüfsummen):

```bash
python3 Examples/build-plugin.py Examples/uhr Examples/Uhr.padplug
```

### Lebenszyklus

1. Import unter „Plugins“ oder per Doppelklick. Padly prüft Aufbau, Manifest und Prüfsummen.
2. Ein Dialog zeigt Rechte, Server, Autor, Herkunft und Dateipfad. Erst „Installieren“ schreibt etwas auf die Platte.
3. Padly startet den Worker und ruft `initialize`, danach `onStart`.
4. Tastendrücke kommen als `invoke`, geänderte Einstellungen als `settingsChanged`.
5. Alle 5 Sekunden folgt `ping`. Antwortet der Worker nicht oder stürzt er ab, wird er beendet und mit wachsender Pause neu gestartet. Nach 5 Abstürzen in 5 Minuten bleibt das Plugin angehalten.
6. Ausschalten beendet den Prozess. Entfernen löscht Dateien, Einstellungen und Geheimnisse.

Weichen installierte Dateien von den bestätigten ab, wird das Plugin nicht gestartet. Die Prüfsummen belegen nur Unversehrtheit, nicht den Urheber. Eine Signaturprüfung gibt es noch nicht.

### Manifest

| Feld | Pflicht | Bedeutung |
|---|---|---|
| `id` | ja | Reverse-DNS, klein, z. B. `de.jan-luca.uhr` |
| `name` | ja | bis 60 Zeichen |
| `version`, `minAppVersion` | ja | Form `1.2.3` |
| `description`, `author`, `origin` | nein | werden angezeigt, nicht geprüft |
| `main` | ja | Pfad der JavaScript-Datei, höchstens 300 KB |
| `permissions` | ja | `keyboard`, `media`, `apps`, `shell`, `network`, `notifications` |
| `networkHosts` | bei `network` | höchstens 10 Servernamen |
| `actions` | ja | 1 bis 30: `id`, `title`, `symbol` (SF Symbol), `icon`, `permissions`, `parameters` |
| `settings` | nein | Felder der Einstellungen |
| `files` | ja | `{ "pfad": "sha256" }` für jede Datei außer `manifest.json` |

Felder: `key`, `type` (`text`, `number`, `choice`, `toggle`, `file`), `title`, `default`, `options` (`value`, `title`), `min`, `max`, `secret`. `secret` und `file` sind nur in `settings` erlaubt. Geheimnisse liegen im Schlüsselbund, alles andere in `Application Support/Padly/PluginData`. Beide Arten sowie Dateipfade lassen sich nur am Mac ändern, nie im Browser.

Grenzen des Pakets: 5 MB, entpackt 8 MB, 200 Dateien, keine Verknüpfungen, keine verschlüsselten Einträge.

### JavaScript-Schnittstelle

```js
padly.register({
  onStart(settings) {},
  onSettings(settings) {},
  actions: {
    name(parameter) { return { ok: true, message: "" }; }
  }
});
padly.settings;
padly.setState("name", { title: "12:00", symbol: "stop.fill" });
padly.every(500, () => {});
padly.cancel(id);
padly.log("Text");
```

Zustände gelten je Aktion und erscheinen sofort auf allen Tasten mit dieser Aktion. `every` hat ein Mindestintervall von 250 ms, höchstens 8 Zeitgeber. Es gibt weder `require` noch Dateizugriff, `fetch` oder Prozesse.

`padly.host` enthält nur die Funktionen der bestätigten Rechte. Alle liefern ein Promise.

| Funktion | Recht | Nur während eines Tastendrucks |
|---|---|---|
| `sendKey(keyCode, modifiers)` | `keyboard` | ja |
| `media(command)` (`playPause`, `nextTrack`, `previousTrack`, `volumeUp`, `volumeDown`, `mute`) | `media` | ja |
| `openApp(bundleIdentifier)` | `apps` | ja |
| `runScript(einstellungsSchlüssel)` startet die am Mac gewählte Datei, ohne Argumente | `shell` | ja |
| `fetch(url, { method, headers, body })` nur HTTPS zu `networkHosts`, Antwort bis 256 KB | `network` | nein |
| `notify(title, body)` | `notifications` | nein |

### RPC-Protokoll

JSON-RPC 2.0, eine Nachricht je Zeile, über stdin und stdout des Workers. Der Worker ist ein eigener Prozess der App (`--plugin-worker`) mit leerer Umgebung.

Host an Worker:

| Methode | Parameter | Ergebnis | Zeitlimit |
|---|---|---|---|
| `initialize` | `code`, `permissions`, `settings` | `true` | 5 s |
| `invoke` | `action`, `params` | `{ ok, message }` | 10 s |
| `settingsChanged` | `settings` | `true` | 5 s |
| `ping` | keine | `true` | 5 s |

Worker an Host, als Anfrage: `host.keyboard.send` `{ keyCode, modifiers }`, `host.media` `{ command }`, `host.app.open` `{ bundleIdentifier }`, `host.shell.run` `{ setting }`, `host.network.fetch` `{ url, method, headers, body }` mit Ergebnis `{ status, body }`, `host.notify` `{ title, body }`.

Worker an Host, als Benachrichtigung: `state.set` `{ action, title, symbol }`, `log` `{ message }`.

Der Host prüft jedes Recht selbst und erlaubt höchstens 30 Aufrufe in 10 Sekunden. Fehler: `-32601` unbekannte Methode, `-32000` Start fehlgeschlagen, `-32001` Aufruf abgelehnt.

## Bekannte Grenzen

- Globale Kurzbefehle, die macOS selbst abfängt (z. B. ⌘Leertaste), lassen sich nicht aufnehmen.
- Symbole werden am Mac gerendert und als Bild an den Browser geschickt.
- Speicherverbrauch eines Plugin-Workers ist nicht begrenzt, und der Worker selbst läuft ohne Sandbox. Die Trennung beruht darauf, dass JavaScriptCore ohne Ein- und Ausgabe läuft.
