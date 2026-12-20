# Plugins

Ein Plugin ist ein ZIP-Archiv mit der Endung `.padplug`:

```
manifest.json
plugin.js
assets/        optional, PNG-Icons
signature.json Ed25519-Signatur über manifest.json
ui/            optional, wird nicht ausgeführt
```

Das Beispiel liegt in [`Examples/uhr`](../Examples/uhr). Paket bauen, Prüfsummen berechnen und signieren:

```bash
swift tools/plugin.swift build Examples/uhr Examples/Uhr.padplug
```

### Bibliothek

„Plugins“ und „Bibliothek“ lädt das Verzeichnis aus [janluca22467/padly-plugins](https://github.com/janluca22467/padly-plugins). Das Repository muss dafür öffentlich sein.

### Signatur

`signature.json` enthält den öffentlichen Schlüssel und die Signatur über `manifest.json`, das wiederum die Prüfsumme jeder Datei nennt. Eine falsche Signatur wird immer abgelehnt. Aus der Bibliothek und aus dem Internet geladene Dateien installiert Padly nur, wenn sie mit dem eingebauten Schlüssel signiert sind. Lokale Pakete ohne oder mit fremder Signatur sind nach Hinweis möglich. Der private Schlüssel liegt im Schlüsselbund unter `de.janluca.padly.signing`. Geht er verloren, muss ein neuer öffentlicher Schlüssel in `PluginTrust.swift` eingetragen werden.

### Sandbox

Der Worker sperrt sich vor dem Start des Plugin-Codes selbst ein (`sandbox_init`): kein Netz, keine Unterprozesse, keine Nutzerdateien. Gelingt das nicht, startet er nicht. Braucht ein Worker mehr als 300 MB Speicher, wird er neu gestartet. `sandbox_init` ist von Apple als veraltet markiert.

### Lebenszyklus

1. Import unter „Plugins“ oder per Doppelklick. Padly prüft Aufbau, Manifest und Prüfsummen.
2. Ein Dialog zeigt Rechte, Server, Autor, Herkunft und Dateipfad. Erst „Installieren“ schreibt etwas auf die Platte.
3. Padly startet den Worker und ruft `initialize`, danach `onStart`.
4. Tastendrücke kommen als `invoke`, geänderte Einstellungen als `settingsChanged`.
5. Alle 5 Sekunden folgt `ping`. Antwortet der Worker nicht oder stürzt er ab, wird er beendet und mit wachsender Pause neu gestartet. Nach 5 Abstürzen in 5 Minuten bleibt das Plugin angehalten.
6. Ausschalten beendet den Prozess. Entfernen löscht Dateien, Einstellungen und Geheimnisse.

Weichen installierte Dateien von den bestätigten ab, wird das Plugin nicht gestartet.

### Manifest

| Feld | Pflicht | Bedeutung |
|---|---|---|
| `id` | ja | Reverse-DNS, klein, z. B. `de.jan-luca.uhr` |
| `name` | ja | bis 60 Zeichen |
| `version`, `minAppVersion` | ja | Form `1.2.3` |
| `description`, `author`, `origin` | nein | werden angezeigt, nicht geprüft |
| `main` | ja | Pfad der JavaScript-Datei, höchstens 300 KB |
| `permissions` | ja | `keyboard`, `media`, `apps`, `shell`, `network`, `notifications`, `nowPlaying` |
| `networkHosts` | bei `network` | höchstens 10 Einträge (entbehrlich, wenn ein Einstellungsfeld `host` hat): Servernamen, `.local`-Namen oder private IPv4-Adressen (nicht `127.0.0.1`) |
| `actions` | ja | 1 bis 30: `id`, `title`, `symbol` (SF Symbol), `icon`, `permissions`, `parameters` |
| `settings` | nein | Felder der Einstellungen |
| `files` | ja | `{ "pfad": "sha256" }` für jede Datei außer `manifest.json` |

Felder: `key`, `type` (`text`, `number`, `choice`, `toggle`, `file`), `title`, `default`, `options` (`value`, `title`), `min`, `max`, `secret`. `secret`, `file` und `host` sind nur in `settings` erlaubt. Ein Textfeld mit `"host": true` nimmt eine vollständige Adresse auf (`http://192.168.1.20:8123`); ihr Server ist dann zusätzlich zu `networkHosts` erlaubt. Es gelten dieselben Regeln wie dort, und ein Vorgabewert ist nicht möglich, damit nur selbst Eingetragenes zählt. Geheimnisse liegen im Schlüsselbund, alles andere in `Application Support/Padly/PluginData`. Einstellungen ändert man am Mac.

Ein Auswahlfeld mit `"dynamic": true` braucht keine `options`: Das Plugin liefert sie mit `padly.setOptions("key", [{ value, title }])` (höchstens 1000). `padly.setState("aktion", { title, parameters: { key: value } })` gilt nur für Tasten mit genau diesen Parametern, ohne `parameters` für alle Tasten der Aktion.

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
padly.setState("name", { title: "Song", subtitle: "Interpret", image: track.artwork, progress: { position: 42, duration: 210, playing: true } });
padly.every(500, () => {});
padly.cancel(id);
padly.log("Text");
```

Zustände gelten je Aktion und erscheinen sofort auf allen Tasten mit dieser Aktion. `subtitle` erscheint als zweite Zeile. `image` nimmt nur einen Cover-Schlüssel aus `nowPlaying`, dann füllt das Bild die Taste. `progress` zeichnet einen Fortschrittsbalken, den der Browser bei `playing: true` selbst weiterlaufen lässt; sende ihn deshalb nur neu, wenn sich Titel, Wiedergabe oder Position sprunghaft ändern. `every` hat ein Mindestintervall von 250 ms, höchstens 8 Zeitgeber. Es gibt weder `require` noch Dateizugriff, `fetch` oder Prozesse.

`padly.host` enthält nur die Funktionen der bestätigten Rechte. Alle liefern ein Promise.

| Funktion | Recht | Nur während eines Tastendrucks |
|---|---|---|
| `sendKey(keyCode, modifiers)` | `keyboard` | ja |
| `media(command)` (`playPause`, `nextTrack`, `previousTrack`, `volumeUp`, `volumeDown`, `mute`) | `media` | ja |
| `openApp(bundleIdentifier)` | `apps` | ja |
| `runScript(einstellungsSchlüssel)` startet die am Mac gewählte Datei, ohne Argumente | `shell` | ja |
| `fetch(url, { method, headers, body })` HTTPS oder HTTP (unverschlüsselt) zu `networkHosts` und eingetragenen Adressen, Antwort bis 256 KB | `network` | nein |
| `notify(title, body)` | `notifications` | nein |
| `nowPlaying(anbieter)` liefert `{ title, artist, album, duration, position, playing, artwork }` oder `null`. Anbieter: `appleMusic`. Läuft die Musik-App nicht, kommt `null`, sie wird nicht gestartet. | `nowPlaying` | nein |

### RPC-Protokoll

JSON-RPC 2.0, eine Nachricht je Zeile, über stdin und stdout des Workers. Der Worker ist ein eigener Prozess der App (`--plugin-worker`) mit leerer Umgebung.

Host an Worker:

| Methode | Parameter | Ergebnis | Zeitlimit |
|---|---|---|---|
| `initialize` | `code`, `permissions`, `settings` | `true` | 5 s |
| `invoke` | `action`, `params` | `{ ok, message }` | 10 s |
| `settingsChanged` | `settings` | `true` | 5 s |
| `ping` | keine | `true` | 5 s |

Worker an Host, als Anfrage: `host.keyboard.send` `{ keyCode, modifiers }`, `host.media` `{ command }`, `host.app.open` `{ bundleIdentifier }`, `host.shell.run` `{ setting }`, `host.network.fetch` `{ url, method, headers, body }` mit Ergebnis `{ status, body }`, `host.notify` `{ title, body }`, `host.music.nowPlaying` `{ provider }`.

Worker an Host, als Benachrichtigung: `state.set` `{ action, title, symbol, subtitle, image, progress }`, `log` `{ message }`.

Der Host prüft jedes Recht selbst und erlaubt höchstens 30 Aufrufe in 10 Sekunden. Fehler: `-32601` unbekannte Methode, `-32000` Start fehlgeschlagen, `-32001` Aufruf abgelehnt.

## Updates

Padly prüft beim Start und alle sechs Stunden, ob die Bibliothek eine höhere `version` eines installierten Plugins anbietet. Erhöhe deshalb bei jeder Änderung die Version im Manifest.

Ein signiertes Update wird sofort eingespielt. Verlangt es neue Rechte oder neue Server, oder wurde das installierte Plugin nicht aus der Bibliothek installiert, fragt Padly erst nach.

Vorher sichert Padly Dateien und Einstellungen unter `~/Library/Application Support/Padly/Backups/plugins/`. Startet die neue Version nicht, wird die alte wiederhergestellt.
