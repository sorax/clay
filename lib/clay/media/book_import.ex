defmodule Clay.Media.BookImport do
  @moduledoc """
  Adds the books of a parsed CSV file that are missing in a list.

  Books that are already in the list are never changed.
  """

  alias Clay.Media
  alias Clay.Media.BookImport.CSV
  alias Clay.Media.List

  @type result :: %{
          imported: non_neg_integer(),
          existing: non_neg_integer(),
          problems: [CSV.row()]
        }

  @spec run([CSV.row()], List.t(), Ash.Resource.record()) :: {:ok, result()} | {:error, term()}
  def run(rows, %List{} = list, actor) do
    {importable, skipped} = Enum.split_with(rows, &CSV.importable?/1)
    {missing, existing} = split_missing(importable, known_books(list, actor))

    with :ok <- save(missing, list, actor) do
      problems =
        (skipped ++ missing)
        |> Enum.reject(&(&1.notes == []))
        |> Enum.sort_by(& &1.line)

      {:ok, %{imported: length(missing), existing: length(existing), problems: problems}}
    end
  end

  defp known_books(list, actor) do
    list.id
    |> Media.filter_books!(%{}, actor: actor)
    |> MapSet.new(&{&1.author, &1.title, &1.episode})
  end

  defp split_missing(rows, known) do
    {missing, existing, _known} =
      Enum.reduce(rows, {[], [], known}, fn row, {missing, existing, known} ->
        if known?(row, known) do
          {missing, [row | existing], known}
        else
          {[row | missing], existing, MapSet.put(known, key(row, row.attrs[:episode]))}
        end
      end)

    {Enum.reverse(missing), Enum.reverse(existing)}
  end

  # A row may have lost its episode, while the book in the list still has it.
  defp known?(row, known) do
    key(row, row.attrs[:episode]) in known or key(row, row.source_episode) in known
  end

  defp key(%{attrs: attrs}, episode), do: {attrs.author, attrs.title, episode}

  # An empty list would be taken for the options of `upsert_book`.
  defp save([], _list, _actor), do: :ok

  defp save(rows, list, actor) do
    rows
    |> Enum.map(&Map.put(&1.attrs, :list_id, list.id))
    |> Media.upsert_book(
      actor: actor,
      bulk_options: [transaction: :all, stop_on_error?: true, return_errors?: true]
    )
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end
end
