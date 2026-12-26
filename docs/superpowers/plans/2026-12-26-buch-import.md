# Buch-Import Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Auf `/medien/:list_id/import` fehlende Bücher aus einer CSV in die aktuelle Liste importieren.

**Architecture:** `Clay.Media.BookImport.CSV` macht aus dem Dateiinhalt geprüfte Zeilen und Gruppen, ohne Datenbank. `Clay.Media.BookImport` vergleicht die Zeilen mit der Liste und speichert die fehlenden Bücher in einer Transaktion. `ClayWeb.MediaLive.Import` zeigt Upload, Auswahl und Ergebnis.

**Tech Stack:** Elixir, Ash, Phoenix LiveView (Uploads), NimbleCSV, PhoenixTest

**Spec:** `docs/superpowers/specs/2026-12-26-buch-import-design.md`

## Global Constraints

- Ein vorhandenes Buch wird nie geändert, auch nicht `updated_at`.
- Übernommen werden nur `author`, `series`, `episode`, `title`, `rating`, `progress`. Fehlendes und Leeres bekommt den Standardwert.
- „Vorhanden“ heißt: gleicher Autor, Titel und Teil in der aktuellen Liste.
- Datei: UTF-8 mit oder ohne BOM, Trennzeichen `;` oder `,`, höchstens 5 MB (`5_000_000`).
- Neue Abhängigkeit nur `{:nimble_csv, "~> 1.3"}`. Keine Migration.
- `books.csv` nie committen. Tests nutzen eigene kleine Daten.
- Oberflächentexte auf Deutsch. Regeln aus `AGENTS.md` beachten, am Ende läuft `mix precommit` durch.

## Review Focus

1. Komma im Autorennamen (`"Slaughter, Karin"`) bei Trennzeichen `;`: Der Name bleibt ganz (Task 1).
2. Leerzeichen um Autor oder Titel: Das Buch gilt trotzdem als vorhanden (Task 2).
3. Datei aus Excel in Windows-1252 oder mit NUL-Bytes: Fehlermeldung statt Absturz (Task 1).
4. Zweite, unlesbare Datei nach einer guten: Die alte Vorschau verschwindet und lässt sich nicht mehr importieren (Task 3).
5. Datei ohne Datenzeilen: Meldung statt leerer Vorschau (Task 1).

---

### Task 1: CSV lesen und gruppieren

**Files:**
- Modify: `mix.exs`, `mix.lock`
- Create: `lib/clay/media/book_import/csv.ex`
- Test: `test/clay/media/book_import/csv_test.exs`

**Interfaces:**
- Produces: Modul `Clay.Media.BookImport.CSV`
  - `parse(binary) :: {:ok, [row]} | {:error, :invalid_encoding | :invalid_csv | :missing_columns | :empty}`
  - `groups([row]) :: [%{list_id: String.t() | nil, count: non_neg_integer, examples: [String.t()]}]`
  - `selection_required?([group]) :: boolean`
  - `importable?(row) :: boolean`
  - `row :: %{line: pos_integer, list_id: String.t() | nil, attrs: map, source_episode: integer | nil, notes: [note]}`
  - `note :: :missing_author | :missing_title | :episode_without_series | :invalid_episode | :invalid_rating | :invalid_progress`

Regeln, die Signatur und Tests nicht festlegen:

- `attrs` hat Atom-Schlüssel und enthält nur Felder mit gültigem Wert. `progress` ist ein Atom aus `Book.progress_values/0`; nie `String.to_atom/1` verwenden.
- `line` ist die laufende Nummer des Datensatzes, die Kopfzeile ist 1.
- Alle Felder werden getrimmt, `list_id` und Spaltennamen zusätzlich kleingeschrieben. Komplett leere Zeilen fallen weg.
- `episode` ist gültig von 0 bis 2_147_483_647, `rating` von 1 bis 5, jeweils nur als reine Ganzzahl.
- `source_episode` ist der gültige Teil aus der Datei, auch wenn er wegen fehlender Reihe nicht in `attrs` steht.
- Das Trennzeichen ist das häufigere von `;` und `,` in der Kopfzeile. Dafür zwei Parser mit `NimbleCSV.define/2` anlegen, nicht einen mit beiden Trennzeichen. `NimbleCSV.ParseError` wird zu `:invalid_csv`.
- Gruppen stehen in der Reihenfolge des ersten Auftretens. `count` und `examples` (höchstens 3 Titel) zählen nur importierbare Zeilen.

- [ ] **Step 1: `{:nimble_csv, "~> 1.3"}` in `mix.exs` alphabetisch einsortieren und `mix deps.get` ausführen**

- [ ] **Step 2: Fehlschlagende Tests schreiben** (`use ExUnit.Case, async: true`)

```elixir
test "reads a semicolon export with BOM and ignores unknown columns" do
  csv = "\uFEFF" <> ~s("id";"author";"series";"episode";"title";"rating";"list_id";"progress"\n) <>
          ~s("x";"Slaughter, Karin";"Georgia";2;"Dunkle Sühne";5;"A1";"read"\n)

  assert {:ok, [row]} = CSV.parse(csv)

  assert row == %{
           line: 2,
           list_id: "a1",
           attrs: %{author: "Slaughter, Karin", series: "Georgia", episode: 2,
                    title: "Dunkle Sühne", rating: 5, progress: :read},
           source_episode: 2,
           notes: []
         }
end

test "reads commas, any column order and only author and title" do
  assert {:ok, [row]} = CSV.parse("title,author\r\n  Momo ,\"Ende, Michael\"\r\n")
  assert row.attrs == %{author: "Ende, Michael", title: "Momo"}
  assert row.list_id == nil
end

test "drops empty fields and blank rows" do
  assert {:ok, [row]} = CSV.parse("author;title;rating;progress\nEnde;Momo;;\n;;;\n")
  assert row.attrs == %{author: "Ende", title: "Momo"}
  assert row.notes == []
end

test "drops the episode when the series is missing" do
  assert {:ok, [row]} = CSV.parse("author;series;episode;title\nBjørk;;2;Engelskalt\n")
  refute Map.has_key?(row.attrs, :episode)
  assert row.source_episode == 2
  assert row.notes == [:episode_without_series]
  assert CSV.importable?(row)
end

test "notes invalid values and keeps the book" do
  assert {:ok, [row]} =
           CSV.parse("author;series;episode;title;rating;progress\nA;S;zwei;T;9;verliehen\n")

  assert row.attrs == %{author: "A", series: "S", title: "T"}
  assert Enum.sort(row.notes) == [:invalid_episode, :invalid_progress, :invalid_rating]
end

test "marks rows without author or title as not importable" do
  assert {:ok, [no_author, no_title]} = CSV.parse("author;title\n;T\nA;\n")
  assert no_author.notes == [:missing_author]
  assert no_title.notes == [:missing_title]
  refute CSV.importable?(no_author)
  refute CSV.importable?(no_title)
end

test "rejects unusable files" do
  assert CSV.parse(<<"author;title\nBj", 0xF8, "rk;T\n">>) == {:error, :invalid_encoding}
  assert CSV.parse("author;title\nA\0;T\n") == {:error, :invalid_encoding}
  assert CSV.parse("author;title\nA;\"offen\n") == {:error, :invalid_csv}
  assert CSV.parse("author;name\nA;T\n") == {:error, :missing_columns}
  assert CSV.parse("") == {:error, :empty}
  assert CSV.parse("author;title\n") == {:error, :empty}
end

test "groups rows by list_id" do
  {:ok, rows} = CSV.parse("author;title;list_id\nA;T1;x\nA;T2;y\nA;T3;x\nA;T4;\nA;;x\n")

  assert CSV.groups(rows) == [
           %{list_id: "x", count: 2, examples: ["T1", "T3"]},
           %{list_id: "y", count: 1, examples: ["T2"]},
           %{list_id: nil, count: 1, examples: ["T4"]}
         ]

  assert rows |> CSV.groups() |> CSV.selection_required?()
end

test "needs no selection for one list_id, even with rows lacking it" do
  {:ok, rows} = CSV.parse("author;title;list_id\nA;T1;x\nA;T2;\n")
  refute rows |> CSV.groups() |> CSV.selection_required?()
end
```

- [ ] **Step 3: `mix test test/clay/media/book_import/csv_test.exs` ausführen.** Erwartet: FAIL, Modul fehlt.
- [ ] **Step 4: Modul nach Interfaces und Regeln umsetzen**
- [ ] **Step 5: Test erneut ausführen.** Erwartet: PASS.
- [ ] **Step 6: Gegen die echte Datei prüfen, falls `books.csv` vorhanden ist (liest nur)**

```bash
mix run --no-start -e 'alias Clay.Media.BookImport.CSV; {:ok, r} = "books.csv" |> File.read!() |> CSV.parse(); IO.inspect({length(r), Enum.map(CSV.groups(r), & &1.count), Enum.count(r, &(&1.notes != []))})'
```

Erwartet: 733 Zeilen, Gruppen 164 und 569 (Reihenfolge egal), 2 Hinweise.

- [ ] **Step 7: Commit**

```bash
git add mix.exs mix.lock lib/clay/media/book_import/csv.ex test/clay/media/book_import/csv_test.exs
git commit -m "add csv parser for book import"
```

### Task 2: Fehlende Bücher speichern

**Files:**
- Create: `lib/clay/media/book_import.ex`
- Test: `test/clay/media/book_import_test.exs`

**Interfaces:**
- Consumes: `row` und `CSV.importable?/1` aus Task 1, `Media.filter_books!/3`, `Media.upsert_book/2`
- Produces: `Clay.Media.BookImport.run([row], %Clay.Media.List{}, actor) :: {:ok, %{imported: non_neg_integer, existing: non_neg_integer, problems: [row]}} | {:error, term}`

Regeln:

- Vorhandene Bücher einmal laden und als `MapSet` aus `{author, title, episode}` halten. Die Zeilen der Reihe nach prüfen und jedes neue Buch in das Set aufnehmen, damit die erste Zeile gewinnt.
- Eine Zeile ist vorhanden, wenn der Schlüssel mit `attrs[:episode]` oder der mit `source_episode` im Set steht.
- `problems` enthält Zeilen mit Hinweisen, die übersprungen oder importiert wurden, nicht die vorhandenen. Übersprungene Zeilen zählen weder als `imported` noch als `existing`.
- Speichern mit `Media.upsert_book(inputs, actor: actor, bulk_options: [transaction: :all, stop_on_error?: true, return_errors?: true])`. Die Action schützt zusätzlich, falls der Sync gleichzeitig läuft. Bei leerer Liste nicht aufrufen, weil `[]` als Optionen gelesen werden kann.
- Jeder `Ash.BulkResult`-Status außer `:success` wird zu `{:error, errors}`.

- [ ] **Step 1: Fehlschlagende Tests schreiben** (`use Clay.DataCase, async: true`, `import Clay.Generator`)

`setup` legt `user` und `list` an. Helfer: `rows(csv)` gibt die Zeilen aus `CSV.parse/1` zurück, `books(list, user)` ruft `Media.filter_books!(list.id, %{}, actor: user)` auf.

```elixir
test "imports missing books with defaults", %{user: user, list: list} do
  assert {:ok, %{imported: 1, existing: 0, problems: []}} =
           BookImport.run(rows("author;title;list_id\nEnde;Momo;fremd\n"), list, user)

  assert [%{author: "Ende", title: "Momo", series: nil, episode: nil, rating: nil,
            progress: :unread}] = books(list, user)
end

test "never changes an existing book", %{user: user, list: list} do
  generate(book(list, user, author: "Ende", title: "Momo", series: "Alt", episode: 1,
                progress: :unread, rating: 2))
  before = books(list, user)

  csv = "author;series;episode;title;rating;progress\n Ende ;Neu;1; Momo ;5;read\n"
  assert {:ok, %{imported: 0, existing: 1}} = BookImport.run(rows(csv), list, user)

  fields = [:id, :series, :rating, :progress, :updated_at]
  assert Enum.map(books(list, user), &Map.take(&1, fields)) ==
           Enum.map(before, &Map.take(&1, fields))
end

test "adds nothing on a second run", %{user: user, list: list} do
  rows = rows("author;series;episode;title\nA;S;1;T\nA;S;2;T\nBjørk;;2;Engelskalt\n")
  assert {:ok, %{imported: 3, problems: [%{notes: [:episode_without_series]}]}} =
           BookImport.run(rows, list, user)
  assert {:ok, %{imported: 0, existing: 3, problems: []}} = BookImport.run(rows, list, user)
  assert length(books(list, user)) == 3
end

test "recognises a book that already has the dropped episode", %{user: user, list: list} do
  generate(book(list, user, author: "Bjørk", title: "Engelskalt", series: "Munch", episode: 2))
  rows = rows("author;series;episode;title\nBjørk;;2;Engelskalt\n")
  assert {:ok, %{imported: 0, existing: 1}} = BookImport.run(rows, list, user)
end

test "keeps the first of duplicate rows", %{user: user, list: list} do
  assert {:ok, %{imported: 1, existing: 1}} =
           BookImport.run(rows("author;title;rating\nA;T;4\nA;T;1\n"), list, user)
  assert [%{rating: 4}] = books(list, user)
end

test "reports skipped rows", %{user: user, list: list} do
  assert {:ok, %{imported: 1, existing: 0, problems: [%{line: 2, notes: [:missing_author]}]}} =
           BookImport.run(rows("author;title\n;T\nA;T\n"), list, user)
end

test "saves nothing when one book fails", %{user: user, list: list} do
  [good, bad] = rows("author;title\nA;T1\nA;T2\n")
  bad = put_in(bad.attrs[:rating], "kaputt")
  assert {:error, _} = BookImport.run([good, bad], list, user)
  assert books(list, user) == []
end
```

- [ ] **Step 2: `mix test test/clay/media/book_import_test.exs` ausführen.** Erwartet: FAIL, `BookImport.run/3` fehlt.
- [ ] **Step 3: `run/3` umsetzen**
- [ ] **Step 4: Test erneut ausführen.** Erwartet: PASS.
- [ ] **Step 5: Commit**

```bash
git add lib/clay/media/book_import.ex test/clay/media/book_import_test.exs
git commit -m "import missing books into a list"
```

### Task 3: Importseite

**Files:**
- Create: `lib/clay_web/live/media_live/import.ex`, `lib/clay_web/live/media_live/import.html.heex`
- Modify: `lib/clay_web/router.ex` (nach der Route `/medien/:list_id/neu`), `lib/clay_web/live/media_live/show.html.heex:4-8`
- Test: `test/clay_web/live/media_live/import_test.exs`

**Interfaces:**
- Consumes: `CSV.parse/1`, `CSV.groups/1`, `CSV.selection_required?/1`, `CSV.importable?/1`, `BookImport.run/3`
- Produces: `live "/medien/:list_id/import", MediaLive.Import, :import`

Verhalten:

- `mount` lädt die Liste mit `Media.get_list_by_id!/2` und `actor: current_user`, wie in `show.ex`. Seitentitel: „Bücher importieren“.
- `allow_upload(:csv, accept: ~w(.csv), max_entries: 1, max_file_size: 5_000_000, auto_upload: true, progress: ...)`. Ist der Upload fertig, wird die Datei gelesen und geparst. Jede neue Datei ersetzt Vorschau, Fehler und Ergebnis der alten.
- Zwei getrennte Formulare: `#upload-form` (`phx-change="validate"`, Label „CSV-Datei“) und `#import-form` (`phx-change="select"`, `phx-submit="import"`). `validate` leert die Vorschau nur, wenn der Upload-Eintrag ungültig ist, denn das Ereignis kann auch nach dem fertigen Upload eintreffen.
- `#import-form` zeigt, wie viele importierbare Bücher die Datei enthält. Nur bei `selection_required?/1` folgt je Gruppe eine Checkbox `#group-<index>` mit Name `groups[<index>]`. Label: `<Name> (<Anzahl> Bücher)`. Der Name ist der Titel der eigenen Liste aus `Media.read_lists!/1`, sonst „Unbekannte Liste“, ohne ID „Ohne Liste“. Darunter stehen Beispieltitel und ID.
- Vorausgewählt ist nur die Gruppe mit der ID der aktuellen Liste.
- Der Button „Importieren“ (`#import-button`, mit `phx-disable-with`) ist gesperrt, wenn eine Auswahl nötig, aber leer ist. Auch der Server importiert dann nichts.
- `#import-result` ersetzt nach dem Import die Vorschau: „N Bücher importiert“, „N schon vorhanden“, `#import-problems` mit Zeilennummer, Autor, Titel und Hinweistexten sowie ein Link „Zur Liste“.
- Fehler stehen in `#import-error`.

Texte (bei Anzahl 1 überall „1 Buch“ statt „1 Bücher“):

| Fall | Text |
|---|---|
| `:invalid_encoding` | Die Datei ist nicht als UTF-8 gespeichert. |
| `:invalid_csv` | Die Datei ist keine gültige CSV. |
| `:missing_columns` | In der Datei fehlt die Spalte author oder title. |
| `:empty` | Die Datei enthält keine Bücher. |
| `:too_large` | Die Datei ist größer als 5 MB. |
| `:not_accepted` | Bitte wähle eine CSV-Datei aus. |
| sonstiger Upload-Fehler | Die Datei konnte nicht hochgeladen werden. |
| Fehler von `run/3` (zusätzlich loggen) | Der Import ist fehlgeschlagen. Es wurde nichts importiert. |
| `:missing_author` | übersprungen, Autor fehlt |
| `:missing_title` | übersprungen, Titel fehlt |
| `:episode_without_series` | ohne Teil importiert, weil die Reihe fehlt |
| `:invalid_episode` | ungültiger Teil, nicht übernommen |
| `:invalid_rating` | ungültige Bewertung, nicht übernommen |
| `:invalid_progress` | ungültiger Status, als ungelesen importiert |

- [ ] **Step 1: Fehlschlagende Tests schreiben** (`use ClayWeb.FeatureCase, async: true`, `import Clay.Generator`, `@moduletag :tmp_dir`)

`setup` meldet den Nutzer an und legt `list` an. Der Helfer `upload_csv(session, tmp_dir, content)` schreibt eine Datei mit eindeutigem Namen und ruft `upload(session, "CSV-Datei", path)` auf.

```elixir
test "imports a file with one foreign list_id without asking", ctx do
  ctx.conn
  |> visit(~p"/medien/#{ctx.list}")
  |> click_link("Import")
  |> assert_path(~p"/medien/#{ctx.list}/import")
  |> upload_csv(ctx.tmp_dir, "author;title;list_id\nEnde;Momo;fremd\n;Ohne Autor;fremd\n")
  |> refute_has("#group-0")
  |> click_button("Importieren")
  |> assert_has("#import-result", text: "1 Buch importiert")
  |> assert_has("#import-problems", text: "übersprungen, Autor fehlt")
  |> click_link("Zur Liste")
  |> assert_has("#books", text: "Momo")
end

test "imports only the selected list_ids", ctx do
  ctx.conn
  |> visit(~p"/medien/#{ctx.list}/import")
  |> upload_csv(ctx.tmp_dir, "author;title;list_id\nA;Eins;x\nB;Zwei;y\n")
  |> assert_has("#import-button[disabled]")
  |> check("#group-1", "Unbekannte Liste (1 Buch)")
  |> refute_has("#import-button[disabled]")
  |> click_button("Importieren")
  |> assert_has("#import-result", text: "1 Buch importiert")

  assert [%{title: "Zwei"}] = Media.filter_books!(ctx.list.id, %{}, actor: ctx.user)
end

test "names and preselects the current list", ctx do
  ctx.conn
  |> visit(~p"/medien/#{ctx.list}/import")
  |> upload_csv(ctx.tmp_dir, "author;title;list_id\nA;Eins;x\nB;Zwei;#{ctx.list.id}\n")
  |> assert_has("#import-form", text: ctx.list.title)
  |> assert_has("#group-1[checked]")
  |> refute_has("#group-0[checked]")
end

test "a broken second file removes the preview", ctx do
  ctx.conn
  |> visit(~p"/medien/#{ctx.list}/import")
  |> upload_csv(ctx.tmp_dir, "author;title\nA;T\n")
  |> assert_has("#import-form")
  |> upload_csv(ctx.tmp_dir, "author;name\nA;T\n")
  |> assert_has("#import-error", text: "In der Datei fehlt die Spalte author oder title.")
  |> refute_has("#import-form")
end

test "does not open another user's list", ctx do
  other = generate(user())
  foreign = generate(list(other))
  assert_raise Ash.Error.Invalid, fn -> visit(ctx.conn, ~p"/medien/#{foreign}/import") end
end
```

Dazu ein Test `"rejects files over 5 MB"` mit `Phoenix.LiveViewTest` (`live/2`, `file_input/4`, `render_upload/2`; `@endpoint ClayWeb.Endpoint` setzen, Funktionen einzeln importieren): Eine Datei mit `size: 5_000_001` ergibt nach `render_change` auf `#upload-form` den Text aus der Tabelle in `#import-error`, und `#import-form` fehlt.

- [ ] **Step 2: `mix test test/clay_web/live/media_live/import_test.exs` ausführen.** Erwartet: FAIL, Route fehlt.
- [ ] **Step 3: Route, LiveView und Template umsetzen.** Auf der Listenseite steht `<.button navigate={~p"/medien/#{@list}/import"}>` mit Icon `hero-arrow-up-tray` und Text „Import“ vor „Neu“, beide in `<div class="flex gap-2">`. Gestaltung wie in `book_form.html.heex`.
- [ ] **Step 4: Test erneut ausführen.** Erwartet: PASS.
- [ ] **Step 5: `mix format` und `mix precommit` ausführen.** Erwartet: ohne Fehler, alle Tests grün.
- [ ] **Step 6: Commit**

```bash
git add lib/clay_web test/clay_web/live/media_live/import_test.exs
git commit -m "add book import page"
```
