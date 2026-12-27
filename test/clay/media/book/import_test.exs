defmodule Clay.Media.Book.ImportTest do
  use Clay.DataCase, async: true

  import Clay.Generator

  alias Clay.Media
  alias Clay.Media.Book
  alias Clay.Media.Book.Import.CSV

  setup do
    user = generate(user())
    %{user: user, list: generate(list(user))}
  end

  test "imports missing books with defaults", %{user: user, list: list} do
    assert {:ok, %{imported: 1, existing: 0, problems: []}} =
             Book.Import.run(rows("author;title;list_id\nEnde;Momo;fremd\n"), list, user)

    assert [
             %{
               author: "Ende",
               title: "Momo",
               series: nil,
               episode: nil,
               rating: nil,
               progress: :unread
             }
           ] = books(list, user)
  end

  test "never changes an existing book", %{user: user, list: list} do
    generate(
      book(list, user,
        author: "Ende",
        title: "Momo",
        series: "Alt",
        episode: 1,
        progress: :unread,
        rating: 2
      )
    )

    before = books(list, user)

    csv = "author;series;episode;title;rating;progress\n Ende ;Neu;1; Momo ;5;read\n"
    assert {:ok, %{imported: 0, existing: 1}} = Book.Import.run(rows(csv), list, user)

    fields = [:id, :series, :rating, :progress, :updated_at]

    assert Enum.map(books(list, user), &Map.take(&1, fields)) ==
             Enum.map(before, &Map.take(&1, fields))
  end

  test "adds nothing on a second run", %{user: user, list: list} do
    rows = rows("author;series;episode;title\nA;S;1;T\nA;S;2;T\nBjørk;;2;Engelskalt\n")

    assert {:ok, %{imported: 3, problems: [problem]}} = Book.Import.run(rows, list, user)
    assert problem.notes == [:episode_without_series]

    assert {:ok, %{imported: 0, existing: 3, problems: []}} = Book.Import.run(rows, list, user)
    assert length(books(list, user)) == 3
  end

  test "recognises a book that already has the dropped episode", %{user: user, list: list} do
    generate(book(list, user, author: "Bjørk", title: "Engelskalt", series: "Munch", episode: 2))
    rows = rows("author;series;episode;title\nBjørk;;2;Engelskalt\n")
    assert {:ok, %{imported: 0, existing: 1}} = Book.Import.run(rows, list, user)
  end

  test "keeps the first of duplicate rows and reports the others", %{user: user, list: list} do
    rows = rows("author;title;rating\nA;T;4\nA;T;1\n")

    assert {:ok, %{imported: 1, existing: 0, problems: [problem]}} =
             Book.Import.run(rows, list, user)

    assert %{line: 3, notes: [:same_as_earlier_row]} = problem
    assert [%{rating: 4}] = books(list, user)
  end

  test "imports a book once when only one of its rows has the series", %{user: user, list: list} do
    rows = rows("author;series;episode;title\nA;;2;T\nA;S;2;T\n")

    assert {:ok, %{imported: 1, existing: 0, problems: [_first, second]}} =
             Book.Import.run(rows, list, user)

    assert %{line: 3, notes: [:same_as_earlier_row]} = second
    assert [_only_one] = books(list, user)
  end

  test "reports a volume that becomes equal to an earlier one", %{user: user, list: list} do
    rows = rows("author;series;episode;title\nA;;1;T\nA;;2;T\n")

    assert {:ok, %{imported: 1, existing: 0, problems: [first, second]}} =
             Book.Import.run(rows, list, user)

    assert first.notes == [:episode_without_series]
    assert %{line: 3, notes: [:same_as_earlier_row]} = second
  end

  test "reports skipped rows", %{user: user, list: list} do
    rows = rows("author;title\n;T\nA;T\n")

    assert {:ok, %{imported: 1, existing: 0, problems: [problem]}} =
             Book.Import.run(rows, list, user)

    assert %{line: 2, notes: [:missing_author]} = problem
  end

  test "saves nothing when one book fails", %{user: user, list: list} do
    [good, bad] = rows("author;title\nA;T1\nA;T2\n")
    bad = put_in(bad.attrs[:rating], "kaputt")
    assert {:error, _} = Book.Import.run([good, bad], list, user)
    assert books(list, user) == []
  end

  defp rows(csv) do
    {:ok, rows} = CSV.parse(csv)
    rows
  end

  defp books(list, user), do: Media.filter_books!(list.id, %{}, actor: user)
end
