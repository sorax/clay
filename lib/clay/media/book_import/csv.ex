defmodule Clay.Media.BookImport.CSV do
  @moduledoc """
  Turns an uploaded CSV file into checked rows, without touching the database.

  Values that cannot be used are left out of `attrs` and recorded in `notes`.
  """

  alias Clay.Media.Book

  NimbleCSV.define(__MODULE__.Semicolon, separator: ";", escape: "\"", moduledoc: false)
  NimbleCSV.define(__MODULE__.Comma, separator: ",", escape: "\"", moduledoc: false)

  @required_columns ~w(author title)
  @progress_by_name Map.new(Book.progress_values(), &{to_string(&1), &1})
  @episodes 0..2_147_483_647
  @ratings 1..5
  @max_examples 3

  @type note ::
          :missing_author
          | :missing_title
          | :episode_without_series
          | :invalid_episode
          | :invalid_rating
          | :invalid_progress
          | :too_many_fields
          | :same_as_earlier_row

  @type row :: %{
          line: pos_integer(),
          list_id: String.t() | nil,
          attrs: map(),
          source_episode: integer() | nil,
          notes: [note()]
        }

  @type group :: %{
          list_id: String.t() | nil,
          count: non_neg_integer(),
          examples: [String.t()]
        }

  @type error :: :invalid_encoding | :invalid_csv | :missing_columns | :empty

  @spec parse(binary()) :: {:ok, [row()]} | {:error, error()}
  def parse(content) do
    with {:ok, content} <- check_encoding(content),
         {:ok, header, records} <- read_records(content),
         :ok <- check_columns(header) do
      build_rows(header, records)
    end
  end

  @doc "Groups importable rows by `list_id`, in order of first appearance."
  @spec groups([row()]) :: [group()]
  def groups(rows) do
    rows = Enum.reject(rows, &shifted?/1)
    rows_by_list = Enum.group_by(rows, & &1.list_id)

    for list_id <- rows |> Enum.map(& &1.list_id) |> Enum.uniq() do
      importable = rows_by_list |> Map.fetch!(list_id) |> Enum.filter(&importable?/1)

      %{
        list_id: list_id,
        count: length(importable),
        examples: importable |> Enum.take(@max_examples) |> Enum.map(& &1.attrs.title)
      }
    end
  end

  @doc "A choice is only needed when the file names more than one list."
  @spec selection_required?([group()]) :: boolean()
  def selection_required?(groups), do: Enum.count(groups, & &1.list_id) > 1

  @doc "Whether the values do not match the columns, so that even the `list_id` is unknown."
  @spec shifted?(row()) :: boolean()
  def shifted?(%{notes: notes}), do: :too_many_fields in notes

  @spec importable?(row()) :: boolean()
  def importable?(%{attrs: attrs}), do: is_map_key(attrs, :author) and is_map_key(attrs, :title)

  defp check_encoding(content) do
    content = String.trim_leading(content, "\uFEFF")

    # Postgres cannot store NUL bytes, although they are valid UTF-8.
    if String.valid?(content) and not String.contains?(content, <<0>>) do
      {:ok, content}
    else
      {:error, :invalid_encoding}
    end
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

    if count(header, ";") >= count(header, ","),
      do: __MODULE__.Semicolon,
      else: __MODULE__.Comma
  end

  defp count(string, separator), do: string |> :binary.matches(separator) |> length()

  defp check_columns(header) do
    if Enum.all?(@required_columns, &(&1 in header)), do: :ok, else: {:error, :missing_columns}
  end

  defp build_rows(header, records) do
    rows =
      for {record, line} <- Enum.with_index(records, 2),
          values = Enum.map(record, &String.trim/1),
          Enum.any?(values, &(&1 != "")) do
        {values, extra} = Enum.split(values, length(header))
        fields = header |> Enum.zip(values) |> Map.new()

        if Enum.all?(extra, &(&1 == "")),
          do: build_row(fields, line),
          else: shifted_row(line)
      end

    if rows == [], do: {:error, :empty}, else: {:ok, rows}
  end

  # An unquoted separator shifts the values, so none of them can be trusted.
  defp shifted_row(line) do
    %{line: line, list_id: nil, attrs: %{}, source_episode: nil, notes: [:too_many_fields]}
  end

  defp build_row(fields, line) do
    {author, author_notes} = required(fields["author"], :missing_author)
    {title, title_notes} = required(fields["title"], :missing_title)
    {source_episode, episode_notes} = integer(fields["episode"], @episodes, :invalid_episode)
    {rating, rating_notes} = integer(fields["rating"], @ratings, :invalid_rating)
    {progress, progress_notes} = progress(fields["progress"])

    series = presence(fields["series"])
    {episode, series_notes} = episode_in_series(source_episode, series)

    attrs =
      %{
        author: author,
        series: series,
        episode: episode,
        title: title,
        rating: rating,
        progress: progress
      }
      |> Map.reject(fn {_field, value} -> is_nil(value) end)

    %{
      line: line,
      list_id: fields["list_id"] |> presence() |> then(&(&1 && normalize(&1))),
      attrs: attrs,
      source_episode: source_episode,
      notes:
        author_notes ++
          title_notes ++ series_notes ++ episode_notes ++ rating_notes ++ progress_notes
    }
  end

  defp required(value, note) do
    case presence(value) do
      nil -> {nil, [note]}
      value -> {value, []}
    end
  end

  # Books with an episode but no series are rejected by `Clay.Media.Book`.
  defp episode_in_series(episode, nil) when is_integer(episode),
    do: {nil, [:episode_without_series]}

  defp episode_in_series(episode, _series), do: {episode, []}

  defp integer(value, first..last//1, note) do
    with value when is_binary(value) <- presence(value),
         {integer, ""} when integer in first..last//1 <- Integer.parse(value) do
      {integer, []}
    else
      nil -> {nil, []}
      _invalid -> {nil, [note]}
    end
  end

  defp progress(value) do
    case presence(value) do
      nil -> {nil, []}
      value -> value |> normalize() |> progress_by_name()
    end
  end

  defp progress_by_name(name) do
    case @progress_by_name do
      %{^name => progress} -> {progress, []}
      _unknown -> {nil, [:invalid_progress]}
    end
  end

  defp presence(value) when value in [nil, ""], do: nil
  defp presence(value), do: value

  defp normalize(value), do: value |> String.trim() |> String.downcase()
end
