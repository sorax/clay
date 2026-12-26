defmodule ClayWeb.MediaLive.Import do
  use ClayWeb, :live_view

  alias Clay.Media
  alias Clay.Media.BookImport
  alias Clay.Media.BookImport.CSV

  require Logger

  @max_file_size 5_000_000

  @impl true
  def mount(%{"list_id" => list_id}, _session, socket) do
    list = Media.get_list_by_id!(list_id, actor: socket.assigns.current_user)

    socket
    |> assign(:page_title, "Bücher importieren")
    |> assign(:list, list)
    |> reset()
    |> allow_upload(:csv,
      accept: ~w(.csv),
      max_entries: 1,
      max_file_size: @max_file_size,
      auto_upload: true,
      progress: &handle_progress/3
    )
    |> ok()
  end

  @impl true
  def handle_event("validate", _params, socket) do
    # This event may also arrive after a finished upload, so a valid preview has to stay.
    if Enum.all?(socket.assigns.uploads.csv.entries, & &1.valid?) do
      noreply(socket)
    else
      socket |> reset() |> noreply()
    end
  end

  def handle_event("select", params, socket) do
    selected =
      for {index, "true"} <- Map.get(params, "groups", %{}), into: MapSet.new(), do: index

    socket |> assign(:selected, selected) |> noreply()
  end

  def handle_event("import", _params, socket) do
    if ready?(socket.assigns) do
      socket |> import_books() |> noreply()
    else
      noreply(socket)
    end
  end

  defp handle_progress(:csv, %{done?: true} = entry, socket) do
    content =
      consume_uploaded_entry(socket, entry, fn %{path: path} -> {:ok, File.read!(path)} end)

    socket = reset(socket)

    case CSV.parse(content) do
      {:ok, rows} -> socket |> assign_preview(rows) |> noreply()
      {:error, reason} -> socket |> assign(:error, error_text(reason)) |> noreply()
    end
  end

  defp handle_progress(:csv, _entry, socket), do: noreply(socket)

  defp reset(socket) do
    assign(socket,
      rows: nil,
      groups: [],
      selection_required?: false,
      selected: MapSet.new(),
      result: nil,
      error: nil
    )
  end

  defp assign_preview(socket, rows) do
    %{list: list, current_user: user} = socket.assigns
    titles = [actor: user] |> Media.read_lists!() |> Map.new(&{&1.id, &1.title})

    groups =
      for {group, index} <- rows |> CSV.groups() |> Enum.with_index() do
        group
        |> Map.put(:index, to_string(index))
        |> Map.put(:name, group_name(group.list_id, titles))
      end

    socket
    |> assign(:rows, rows)
    |> assign(:groups, groups)
    |> assign(:selection_required?, CSV.selection_required?(groups))
    |> assign(
      :selected,
      for(%{list_id: id, index: index} <- groups, id == list.id, into: MapSet.new(), do: index)
    )
  end

  defp import_books(socket) do
    %{list: list, current_user: user} = socket.assigns

    case socket.assigns |> selected_rows() |> BookImport.run(list, user) do
      {:ok, result} ->
        socket |> reset() |> assign(:result, result)

      {:error, reason} ->
        Logger.error("Book import failed: #{inspect(reason)}")

        assign(socket, :error, "Der Import ist fehlgeschlagen. Es wurde nichts importiert.")
    end
  end

  defp selected_rows(%{selection_required?: false, rows: rows}), do: rows

  defp selected_rows(%{rows: rows, groups: groups, selected: selected}) do
    list_ids = for group <- groups, group.index in selected, do: group.list_id
    Enum.filter(rows, &(&1.list_id in list_ids or CSV.shifted?(&1)))
  end

  defp ready?(%{rows: nil}), do: false

  defp ready?(%{selection_required?: required?, selected: selected}),
    do: not required? or MapSet.size(selected) > 0

  defp group_name(nil, _titles), do: "Ohne Liste"
  defp group_name(list_id, titles), do: Map.get(titles, list_id, "Unbekannte Liste")

  defp books_count(1), do: "1 Buch"
  defp books_count(count), do: "#{count} Bücher"

  defp importable_count(groups), do: groups |> Enum.map(& &1.count) |> Enum.sum()

  defp upload_error(upload) do
    entry_errors = Enum.flat_map(upload.entries, &upload_errors(upload, &1))

    case upload_errors(upload) ++ entry_errors do
      [] -> nil
      [reason | _] -> error_text(reason)
    end
  end

  defp error_text(:invalid_encoding), do: "Die Datei ist nicht als UTF-8 gespeichert."
  defp error_text(:invalid_csv), do: "Die Datei ist keine gültige CSV."
  defp error_text(:missing_columns), do: "In der Datei fehlt die Spalte author oder title."
  defp error_text(:empty), do: "Die Datei enthält keine Bücher."
  defp error_text(:too_large), do: "Die Datei ist größer als 5 MB."
  defp error_text(:not_accepted), do: "Bitte wähle eine CSV-Datei aus."
  defp error_text(_reason), do: "Die Datei konnte nicht hochgeladen werden."

  defp note_text(:missing_author), do: "übersprungen, Autor fehlt"
  defp note_text(:missing_title), do: "übersprungen, Titel fehlt"
  defp note_text(:episode_without_series), do: "ohne Teil importiert, weil die Reihe fehlt"
  defp note_text(:invalid_episode), do: "ungültiger Teil, nicht übernommen"
  defp note_text(:invalid_rating), do: "ungültige Bewertung, nicht übernommen"
  defp note_text(:invalid_progress), do: "ungültiger Status, als ungelesen importiert"
  defp note_text(:too_many_fields), do: "übersprungen, mehr Werte als Spalten"

  defp note_text(:same_as_earlier_row),
    do: "übersprungen, ohne Teil gleich mit einem früheren Buch in der Datei"

  defp problem_title(%{line: line, attrs: attrs}) do
    ["Zeile #{line}", attrs[:author], attrs[:title]]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end
end
