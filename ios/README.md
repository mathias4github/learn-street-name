# Straßen lernen – iOS-App

Native SwiftUI-App (iPhone und iPad, ab iOS 17) mit demselben Funktionsumfang wie die Web-App.

- `Core/` – Logik ohne Oberfläche: Geometrie, OpenStreetMap-Abruf, Wiederholung, Speicher, Kartenlayout
- `App/` – Oberfläche
- `Tests/`, `UITests/` – Tests; die UI-Tests speichern Bildschirmfotos

Das Xcode-Projekt wird aus `project.yml` erzeugt:

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

## Automatische Prüfung

`.github/workflows/ios.yml` baut die App bei jeder Änderung im Simulator, führt alle Tests aus und
legt Protokoll und Bildschirmfotos im Branch `ci-results` ab.

## TestFlight

`.github/workflows/testflight.yml` (von Hand unter Actions starten) lädt einen signierten Build zu
TestFlight hoch. Voraussetzungen:

1. Apple Developer Program (Mitgliedschaft).
2. In App Store Connect eine App mit der Bundle-ID `io.github.mathias4github.strassenlernen` anlegen.
3. Unter „Benutzer und Zugriff → Integrationen → App Store Connect API“ einen Schlüssel mit der
   Rolle „App-Manager“ erzeugen und die `.p8`-Datei herunterladen.
4. Im GitHub-Repository unter Settings → Secrets and variables → Actions vier Secrets anlegen:
   `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (Inhalt der `.p8`-Datei) und `APPLE_TEAM_ID`.

Der Schlüssel gehört ausschließlich in die GitHub-Secrets, nie in das Repository oder einen Chat.
