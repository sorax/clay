defmodule Clay.Media.Book.Import.CSVTest do
  use ExUnit.Case, async: true

  alias Clay.Media.Book.Import.CSV

  test "reads a semicolon export with BOM and ignores unknown columns" do
    csv =
      "\uFEFF" <>
        ~s("id";"author";"series";"episode";"title";"rating";"list_id";"progress"\n) <>
        ~s("x";"Slaughter, Karin";"Georgia";2;"Dunkle Sühne";5;"A1";"read"\n)

    assert {:ok, [row]} = CSV.parse(csv)

    assert row == %{
             line: 2,
             list_id: "a1",
             attrs: %{
               author: "Slaughter, Karin",
               series: "Georgia",
               episode: 2,
               title: "Dunkle Sühne",
               rating: 5,
               progress: :read
             },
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

  test "does not import rows with more values than columns" do
    assert {:ok, [shifted, padded]} = CSV.parse("author,title\nSlaughter, Karin,Titel\nA,T,,\n")
    assert shifted.notes == [:too_many_fields]
    refute CSV.importable?(shifted)
    assert padded.attrs == %{author: "A", title: "T"}
    assert padded.notes == []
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
end
