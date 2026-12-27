defmodule Clay.Media.Book.Import.CSV do
  @moduledoc """
  Turns an uploaded CSV file into checked rows, without touching the database.

  A row is a map with these keys:

    * `line` - number of the record in the file, the header being 1
    * `list_id` - the list named in the file, or `nil`
    * `attrs` - the usable values, ready for creating a `Clay.Media.Book`
    * `source_episode` - the episode in the file, even if `attrs` had to go without it
    * `notes` - atoms telling which values could not be used, e.g. `:invalid_rating`
  """

  alias Clay.Media.Book

  NimbleCSV.define(__MODULE__.Semicolon, separator: ";", escape: "\"", moduledoc: false)
  NimbleCSV.define(__MODULE__.Comma, separator: ",", escape: "\"", moduledoc: false)

  @required_columns ~w(author title)
  @progress_by_name Map.new(Book.progress_values(), &{to_string(&1), &1})
  @episodes 0..2_147_483_647
  @ratings 1..5
  @max_examples 3

  @doc """
  Returns `{:ok, rows}`, or `{:error, reason}` if the file as a whole cannot be used.
  """
  def parse(content) do
    with {:ok, content} <- check_encoding(content),
         {:ok, header, records} <- read_records(content),
         :ok <- check_columns(header) do
      build_rows(header, records)
    end
  end

  @doc "Groups importable rows by `list_id`, in order of first appearance."
  def groups(rows) do
    rows = Enum.reject(rows, &shifted?/1)
    rows_by_list = Enum.group_by(rows, & &1.list_id)

    for list_id <- rows |> Enum.map(& &1.list_id) |> Enum.uniq() do
      importable = rows_by_list |> Map.fetch!(list_id) |> Enum.filter(&importable?/1)
      examples = importable |> Enum.take(@max_examples) |> Enum.map(& &1.attrs.title)

      %{list_id: list_id, count: length(importable), examples: examples}
    end
  end

  @doc "A choice is only needed when the file names more than one list."
  def selection_required?(groups), do: Enum.count(groups, & &1.list_id) > 1

  @doc "Whether the values do not match the columns, so that even the `list_id` is unknown."
  def shifted?(%{notes: notes}), do: :too_many_fields in notes

  def importable?(%{attrs: attrs}), do: is_map_key(attrs, :author) and is_map_key(attrs, :title)

  defp check_encoding(content) do
    content = String.trim_leading(content, "\uFEFF")

    if storable_text?(content) do
      {:ok, content}
    else
      {:error, :invalid_encoding}
    end
  end

  # Postgres cannot store NUL bytes, although they are valid UTF-8.
  defp storable_text?(content) do
    String.valid?(content) and not String.contains?(content, <<0>>)
  end

  defp read_records(content) do
    case parser(content).parse_string(content, skip_headers: false) do
      [] -> {:error, :empty}
      [header | records] -> {:ok, Enum.map(header, &normalize/1), records}
    end
  rescue
    NimbleCSV.ParseError -> {:error, :invalid_csv}
  end

  defp parser(content) do
    [header | _] = String.split(content, "\n", parts: 2)

    if count(header, ";") >= count(header, ",") do
      __MODULE__.Semicolon
    else
      __MODULE__.Comma
    end
  end

  defp count(string, separator), do: string |> :binary.matches(separator) |> length()

  defp check_columns(header) do
    if Enum.all?(@required_columns, &(&1 in header)), do: :ok, else: {:error, :missing_columns}
  end

  defp build_rows(header, records) do
    records
    |> Enum.map(&trim_values/1)
    |> Enum.with_index(2)
    |> Enum.reject(fn {values, _line} -> blank?(values) end)
    |> Enum.map(fn {values, line} -> build_row(header, values, line) end)
    |> case do
      [] -> {:error, :empty}
      rows -> {:ok, rows}
    end
  end

  defp build_row(header, values, line) do
    {values, extra} = Enum.split(values, length(header))

    if blank?(extra) do
      header |> fields(values) |> book_row(line)
    else
      shifted_row(line)
    end
  end

  defp fields(header, values) do
    header
    |> Enum.zip(values)
    |> Enum.reject(fn {_column, value} -> value == "" end)
    |> Map.new()
  end

  defp trim_values(values), do: Enum.map(values, &String.trim/1)

  defp blank?(values), do: Enum.all?(values, &(&1 == ""))

  # An unquoted separator shifts the values, so none of them can be trusted.
  defp shifted_row(line) do
    %{line: line, list_id: nil, attrs: %{}, source_episode: nil, notes: [:too_many_fields]}
  end

  defp book_row(fields, line) do
    values = %{
      author: fields["author"],
      series: fields["series"],
      episode: parse_integer(fields["episode"], @episodes),
      title: fields["title"],
      rating: parse_integer(fields["rating"], @ratings),
      progress: parse_progress(fields["progress"])
    }

    usable = Map.reject(values, fn {_field, value} -> value in [nil, :invalid] end)

    %{
      line: line,
      list_id: fields["list_id"] && normalize(fields["list_id"]),
      attrs: drop_episode_without_series(usable),
      source_episode: usable[:episode],
      notes: notes(values)
    }
  end

  defp notes(values) do
    checks = [
      missing_author: is_nil(values.author),
      missing_title: is_nil(values.title),
      episode_without_series: is_integer(values.episode) and is_nil(values.series),
      invalid_episode: values.episode == :invalid,
      invalid_rating: values.rating == :invalid,
      invalid_progress: values.progress == :invalid
    ]

    for {note, true} <- checks, do: note
  end

  # `Clay.Media.Book` rejects books with an episode but no series.
  defp drop_episode_without_series(%{series: _series} = attrs), do: attrs
  defp drop_episode_without_series(attrs), do: Map.delete(attrs, :episode)

  defp parse_integer(nil, _range), do: nil

  defp parse_integer(value, range) do
    case Integer.parse(value) do
      {integer, ""} -> if integer in range, do: integer, else: :invalid
      _other -> :invalid
    end
  end

  defp parse_progress(nil), do: nil
  defp parse_progress(value), do: Map.get(@progress_by_name, normalize(value), :invalid)

  defp normalize(value), do: value |> String.trim() |> String.downcase()
end
