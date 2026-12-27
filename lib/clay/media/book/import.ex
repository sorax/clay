defmodule Clay.Media.Book.Import do
  @moduledoc """
  Adds the books of a parsed CSV file that are missing in a list.

  Books that are already in the list are never changed.
  """

  alias Clay.Media
  alias Clay.Media.Book.Import.CSV
  alias Clay.Media.List

  @doc """
  Imports the rows of `CSV.parse/1` and returns how many books were `imported` and how many
  were `existing`. `problems` holds the rows the user should know about, with their `notes`.

  If a book cannot be saved, nothing is imported.
  """
  def run(rows, %List{} = list, actor) do
    known = known_books(list, actor)

    {importable, skipped} = Enum.split_with(rows, &CSV.importable?/1)
    {existing, new} = Enum.split_with(importable, &known?(&1, known))

    missing = unique_books(new)
    duplicates = Enum.map(new -- missing, &%{&1 | notes: [:same_as_earlier_row]})

    with :ok <- save(missing, list, actor) do
      problems = problems(skipped ++ missing ++ duplicates)

      {:ok, %{imported: length(missing), existing: length(existing), problems: problems}}
    end
  end

  defp known_books(list, actor) do
    list.id
    |> Media.filter_books!(%{}, actor: actor)
    |> MapSet.new(&{&1.author, &1.title, &1.episode})
  end

  # A row may have lost its episode, while the book in the list still has it.
  defp known?(row, known) do
    key(row, row.attrs[:episode]) in known or key(row, row.source_episode) in known
  end

  # Volumes that lose their episode can turn into the same book, hence the second key.
  defp unique_books(rows) do
    rows
    |> Enum.uniq_by(&key(&1, &1.source_episode))
    |> Enum.uniq_by(&key(&1, &1.attrs[:episode]))
  end

  defp problems(rows) do
    rows
    |> Enum.reject(&(&1.notes == []))
    |> Enum.sort_by(& &1.line)
  end

  defp key(%{attrs: attrs}, episode), do: {attrs.author, attrs.title, episode}

  # An empty list would be taken for the options of `upsert_book`.
  defp save([], _list, _actor), do: :ok

  defp save(rows, list, actor) do
    bulk_options = [transaction: :all, stop_on_error?: true, return_errors?: true]

    rows
    |> Enum.map(&Map.put(&1.attrs, :list_id, list.id))
    |> Media.upsert_book(actor: actor, bulk_options: bulk_options)
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end
end
