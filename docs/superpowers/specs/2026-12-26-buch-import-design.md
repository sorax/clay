# Bücher aus CSV importieren

## Ziel und Anlass

Auf der Seite einer Liste kann man Bücher aus einer CSV importieren. Die CSV ist ein Export der Tabelle `books` aus der Prod-Datenbank. Sie dient als lokales Backup und dazu, lokal mit echten Daten zu testen und weiterzuarbeiten.

**Nicht-Ziele:** Listen anlegen, Zugangsdaten, IDs oder Zeitstempel wiederherstellen, Bücher löschen, Export.

**Darf nicht passieren:** Der Import ändert oder überschreibt ein vorhandenes Buch.

## Vom Nutzer entschieden

- Übernommen werden `author`, `series`, `episode`, `title`, `rating` und `progress`. Fehlende Spalten und leere Felder bekommen den Standardwert.
- Ohne `list_id` oder mit genau einer `list_id` gehen alle Bücher in die aktuelle Liste.
- Bei mehreren `list_id`s wählt der Nutzer nach dem Hochladen, welche davon in die aktuelle Liste importiert werden. Mehrfachauswahl ist möglich.
- Ein vorhandenes Buch gewinnt immer. Der Import ergänzt nur fehlende Bücher.
- Der Import bekommt eine eigene Seite unter `/medien/:list_id/import`.

## Ansätze

- **Eigene Seite (gewählt):** passt zum Muster von „Neu“ und „Bearbeiten“, hält die Listenseite schlank und bietet Platz für Auswahl und Ergebnis. Kostet einen Seitenwechsel.
- **Dialog auf der Listenseite:** kein Seitenwechsel, vermischt aber Import mit Suche und Filter und führt ein neues Bedienmuster ein.

## Ablauf

1. Auf der Listenseite führt neben „Neu“ ein Button „Import“ zur Importseite.
2. Der Nutzer wählt eine CSV aus. Die App liest sie und zeigt, wie viele Bücher sie enthält.
3. Bei mehreren `list_id`s erscheint je ID eine Checkbox mit Anzahl, Beispieltiteln und ID. Gehört die ID zu einer Liste des Nutzers, steht auch deren Name dabei.
4. „Importieren“ startet den Import. Ohne Auswahl ist der Button gesperrt.
5. Das Ergebnis nennt die Zahl der importierten und der schon vorhandenen Bücher und listet Zeilen mit Problemen auf. Ein Link führt zurück zur Liste.

## Vorschläge aus dem Entwurf

- **Vorhanden** heißt: gleicher Autor, Titel und Teil in der aktuellen Liste, wie im Index `unique_in_list`. Steht ein Buch mehrfach in der Auswahl, zählt die erste Zeile.
- **Teil ohne Reihe** lehnt die App ab. Solche Bücher werden ohne Teil importiert und im Ergebnis genannt. Sie gelten als vorhanden, wenn das Buch mit dem Teil aus der Datei oder ohne Teil schon in der Liste steht.
- **Autor oder Titel leer:** Die Zeile wird übersprungen und im Ergebnis genannt.
- **Ungültige Werte** bei Teil, Bewertung (erlaubt: 1 bis 5) oder Status: Das Buch wird mit dem Standardwert importiert und im Ergebnis genannt.
- **Mehr Werte als Spalten** (etwa ein Komma ohne Anführungszeichen): Die Zeile wird übersprungen und immer im Ergebnis genannt.
- **Ohne Teil gleich mit einem früheren Buch der Datei:** Die Zeile wird übersprungen und im Ergebnis genannt.
- **Zeilen ohne `list_id`** bilden eine eigene Gruppe „Ohne Liste“, wenn die Datei mehrere IDs enthält. Bei nur einer ID werden sie einfach mit importiert.
- **Vorauswahl:** Nur die ID der aktuellen Liste ist vorausgewählt, falls sie vorkommt.
- **Datei:** UTF-8, mit oder ohne BOM, Semikolon oder Komma als Trennzeichen, Spalten in beliebiger Reihenfolge, höchstens 5 MB. Unbekannte Spalten werden ignoriert. Ist die Datei nicht lesbar oder fehlt die Spalte `author` oder `title`, erscheint eine Fehlermeldung und nichts wird importiert.
- **Technischer Fehler beim Speichern:** Es wird nichts importiert.

## Rahmen

- `nimble_csv` kommt als Abhängigkeit zum Lesen der CSV dazu.
- Gespeichert wird über die Domain `Clay.Media` mit dem angemeldeten Nutzer. Die bestehende Action `upsert_book` lässt vorhandene Bücher bereits unverändert.
- Keine Änderung am Datenbankschema.
- `books.csv` enthält echte Daten und wird nicht committet. Tests verwenden kleine eigene Beispieldaten.

## Tests

- **CSV lesen:** Trennzeichen, BOM, fehlende Spalten, ungültige Werte und Gruppierung nach `list_id`.
- **Import:** Vorhandene Bücher bleiben unverändert, ein zweiter Import derselben Datei ergänzt nichts, und Teil ohne Reihe erzeugt kein Duplikat.
- **Seite:** Datei mit einer und mit mehreren `list_id`s, Auswahl, Ergebnis, fremde Liste nicht erreichbar.

## Bleibt dem Umsetzenden überlassen

Zuschnitt der Module, genaue Texte und Gestaltung im Stil der vorhandenen Seiten.
