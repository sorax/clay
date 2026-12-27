defmodule ClayWeb.MediaLive.ImportTest do
  use ClayWeb.FeatureCase, async: true

  import Clay.Generator

  import Phoenix.ConnTest, only: [get: 2]

  import Phoenix.LiveViewTest,
    only: [
      element: 2,
      file_input: 4,
      has_element?: 2,
      has_element?: 3,
      live: 2,
      render_change: 1,
      render_upload: 2
    ]

  alias Clay.Media

  @endpoint ClayWeb.Endpoint
  @moduletag :tmp_dir

  setup :register_and_log_in_user

  setup %{user: user} do
    %{list: generate(list(user))}
  end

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

  test "shows how many books already exist and leaves them alone", ctx do
    existing = [author: "Ende", title: "Momo", series: nil, episode: nil, rating: 2]
    generate(book(ctx.list, ctx.user, existing))

    ctx.conn
    |> visit(~p"/medien/#{ctx.list}/import")
    |> upload_csv(ctx.tmp_dir, "author;title;rating\nEnde;Momo;5\nEnde;Jim Knopf;4\n")
    |> click_button("Importieren")
    |> assert_has("#import-result", text: "1 Buch importiert")
    |> assert_has("#import-result", text: "1 Buch schon vorhanden")

    books = Media.filter_books!(ctx.list.id, %{}, actor: ctx.user)
    assert Map.new(books, &{&1.title, &1.rating}) == %{"Momo" => 2, "Jim Knopf" => 4}
  end

  test "imports the books without a list_id when selected", ctx do
    ctx.conn
    |> visit(~p"/medien/#{ctx.list}/import")
    |> upload_csv(ctx.tmp_dir, "author;title;list_id\nA;Eins;x\nB;Zwei;y\nC;Drei;\n")
    |> check("#group-2", "Ohne Liste (1 Buch)")
    |> click_button("Importieren")
    |> assert_has("#import-result", text: "1 Buch importiert")

    assert [%{title: "Drei"}] = Media.filter_books!(ctx.list.id, %{}, actor: ctx.user)
  end

  test "always reports rows whose list is unreadable", ctx do
    ctx.conn
    |> visit(~p"/medien/#{ctx.list}/import")
    |> upload_csv(ctx.tmp_dir, "author,title,list_id\nA,Eins,x\nB,Zwei,y\nC, D,Drei,x\n")
    |> refute_has("#group-2")
    |> check("#group-0", "Unbekannte Liste (1 Buch)")
    |> click_button("Importieren")
    |> assert_has("#import-problems", text: "übersprungen, mehr Werte als Spalten")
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

  test "rejects files over 5 MB", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/medien/#{ctx.list}/import")

    content = String.duplicate("a", 5_000_001)
    file = %{name: "books.csv", content: content, type: "text/csv"}

    assert {:error, [[_ref, :too_large]]} =
             view |> file_input("#upload-form", :csv, [file]) |> render_upload("books.csv")

    view |> element("#upload-form") |> render_change()

    assert has_element?(view, "#import-error", "Die Datei ist größer als 5 MB.")
    refute has_element?(view, "#import-form")
  end

  defp upload_csv(session, tmp_dir, content) do
    path = Path.join(tmp_dir, "books-#{System.unique_integer([:positive])}.csv")
    File.write!(path, content)
    upload(session, "CSV-Datei", path)
  end
end
