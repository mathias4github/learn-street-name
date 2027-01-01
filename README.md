# Straßennamen lernen

Eine kleine Web-App fürs Handy, mit der man die Straßennamen eines Ortsteils auswendig lernt –
gedacht für Gruppen wie Feuerwehr, Rettungsdienst oder Zusteller, die alle dasselbe Gebiet kennen müssen.

## Funktionen

- **Gebiet anlegen:** Ortsteil per Namen suchen (Grenze aus OpenStreetMap) oder die Grenze selbst in die Karte zeichnen.
  Geladen werden alle benannten, befahrbaren Straßen sowie Fußgängerzonen.
- **Kerngebiet plus Umgebung:** Optional lässt sich eine umgebende Stadt hinzufügen, von der nur die
  Hauptverkehrsstraßen gelernt werden. Welche Straßenklassen dazuzählen (Bundes-, Landes-, Kreis- und
  Sammelstraßen), ist nachträglich einstellbar; pro Runde wählt man Kerngebiet, Umgebung oder beides.
- **Link teilen:** Der Link enthält nur die Gebietsdefinition. Wer ihn öffnet, bekommt dasselbe Gebiet.
  Es gibt keine Konten; der Lernstand bleibt auf dem eigenen Gerät.
- **Lernmodi**
  - *Straße auf der Karte finden* – ein Name wird genannt, die Straße wird angetippt.
  - *Markierte Straße benennen* – Auswahl aus vier benachbarten Straßen oder Eintippen des Namens.
  - *Gemischt* – beide Formen im Wechsel.
  - *Karte erkunden* – Straßen antippen und Namen ansehen, eingefärbt nach Lernstand.
- **Wiederholung nach Lernstand:** Karteikasten-Prinzip mit fünf Stufen (Pausen 0, 1, 3, 7, 21 Tage).
  Eine Runde hat zehn Straßen: fällige Wiederholungen zuerst, dazu bis zu fünf neue. Falsch beantwortete
  Straßen kommen in derselben Runde noch einmal.
- **Karteikarten drucken:** A7-Karten auf A4, vorne Kartenausschnitt mit markierter Straße und Lageübersicht,
  hinten der Name – beidseitig oder einseitig zum Falten. Auf Wunsch sind die umliegenden Straßen beschriftet und in der gesuchten Straße die erste und letzte Hausnummer je Straßenseite eingetragen (ungerade hell, gerade dunkel), bei verzweigten Straßen zusätzlich die Nummern an jedem Ende.
- **Street View:** Nach jeder Antwort und beim Erkunden öffnet ein Knopf Google Street View an der jeweiligen Straße.
- **Offline:** Nach dem ersten Laden funktioniert das Lernen ohne Netz; die App lässt sich auf dem Startbildschirm installieren.

Die Lernkarte wird aus den Straßengeometrien selbst gezeichnet und enthält deshalb keine Beschriftungen.

## Entwicklung

Kein Build-Schritt, nur statische Dateien.

```bash
npm start
```

startet einen lokalen Server auf Port 8080.

```bash
npm test
```

prüft die Lernlogik (Wiederholungsplanung, Datenaufbereitung, Karteikarten).

| Pfad | Inhalt |
| --- | --- |
| `js/app.js` | Oberfläche und Ablauf der Ansichten |
| `js/osm.js` | Ortssuche (Nominatim) und Straßenabruf (Overpass) |
| `js/srs.js` | Wiederholungslogik |
| `js/print.js` | Karteikarten als SVG |
| `js/geo.js`, `js/store.js` | Geometrie-Helfer, Speicherung im Gerät |
| `vendor/leaflet` | Kartenbibliothek Leaflet 1.9.4 (BSD-2-Clause) |

## Veröffentlichung

Der Workflow `.github/workflows/pages.yml` veröffentlicht den Stand von `main` auf GitHub Pages.
Dazu einmalig unter *Settings → Pages → Source* „GitHub Actions“ auswählen.

## Daten

Kartendaten © [OpenStreetMap](https://www.openstreetmap.org/copyright)-Mitwirkende (ODbL).
Die App nutzt die öffentlichen Dienste Nominatim und Overpass; sie sind für gelegentliche Abrufe gedacht.
Geladene Gebiete werden deshalb im Gerät gespeichert und nicht bei jedem Start neu abgerufen.

## Gebiete vorab aufbereiten

Damit die Geräte nicht auf die öffentlichen Kartenserver angewiesen sind, lassen sich Gebiete einmal
aufbereiten und unter `data/` ablegen. Beide Apps laden ein Gebiet zuerst von dort.

- Auf GitHub: Actions → „Gebiet aufbereiten“ → „Run workflow“. Gebiet (Suchtext oder Kennung),
  optional Umgebung, Name, Stufe und wegzulassende Straßen eintragen. Danach wird die Seite neu
  veröffentlicht; das Gebiet erscheint auf der Startseite unter „Vorbereitete Gebiete“.
- Ohne Eingaben (oder automatisch am 1. jedes Monats) werden alle vorhandenen Gebiete aktualisiert.
- Lokal: `node tools/build-area.mjs --area "Weißkirchen, Oberursel" --around "Oberursel"`

Die Daten stammen von OpenStreetMap (© OpenStreetMap-Mitwirkende, ODbL).
