defmodule WhittleAssistant.Drawn do
  @moduledoc """
  Sees that the large model draws what it found. A widget shows only its kit
  block, and a model that fetched twenty rows often just says how many there
  were.

  `follow/1` is `WhittleAssistant.Large.ask/2`'s `follow:`. With no tree the
  kit can draw, the model is asked once more, in the same session, and told
  what was wrong. If it still draws none, the tree is built here from the rows
  a command printed as JSON, so they're the command's and not the model's.
  """

  alias WhittleAssistant.Kit

  # How much of a command's output goes back to the model.
  @shown 6_000
  @rows 50

  @doc "`widget: true` wants a tree always; otherwise only when a command printed a list as JSON."
  def follow(opts \\ []) do
    fn said, outputs, last? ->
      cond do
        drawn(said) == :ok -> nil
        !opts[:widget] and said_only?(said) and from_data(outputs) == nil -> nil
        !last? -> {:ask, again(said, outputs)}
        tree = from_data(outputs) -> {:done, with_tree(said, tree)}
        true -> nil
      end
    end
  end

  # An answer in words is one, unless what a command found was a list. A file it read isn't.
  defp said_only?(said), do: not (said =~ "```kit")

  # :ok, or why there's nothing to draw.
  defp drawn(said) do
    case Regex.run(~r/```kit\s*\n(.*?)\n?```/s, said) do
      [_, json] ->
        case JSON.decode(json) do
          {:ok, tree} -> Kit.check_display(tree)
          {:error, _} -> {:error, "The kit block isn't valid JSON."}
        end

      nil ->
        {:error, "There was no kit block."}
    end
  end

  defp again(said, outputs) do
    {:error, why} = drawn(said)

    found =
      case List.last(outputs) do
        nil -> ""
        output -> "\n\nWhat the last command printed:\n#{String.slice(output, 0, @shown)}"
      end

    """
    Nothing could be drawn from that. #{why}
    Reply with one short sentence and then a ```kit block. Put every item you found in it, a table with one row for each, not a summary or a count. Don't run anything again unless you have no data.
    A table is {"type": "table", "props": {"rows": [{"title": "..", "state": "..", "url": ".."}], "columns": [{"key": "title", "label": "Title"}, {"key": "state", "label": "State", "badge": true}]}}. A row's `url` opens from its title, so it needs no column.#{found}
    """
  end

  defp with_tree(said, tree) do
    words = said |> String.replace(~r/```kit.*?```/s, "") |> String.trim()
    "#{words}\n\n```kit\n#{JSON.encode!(tree)}\n```"
  end

  @doc false
  # A card with a count for each state and a table, from the latest output that
  # is a JSON list of objects; nil when none is.
  def from_data(outputs) do
    outputs
    |> Enum.reverse()
    |> Enum.find_value(fn output ->
      with {:ok, data} <- JSON.decode(String.trim(output)),
           [_ | _] = rows <- rows(data),
           [_ | _] = columns <- columns(rows) do
        card(Enum.map(rows, &Map.merge(flat(&1), address(&1))), columns)
      else
        _ -> nil
      end
    end)
  end

  defp rows(list) when is_list(list), do: if(Enum.all?(list, &is_map/1), do: list, else: [])

  defp rows(%{} = map),
    do: Enum.find_value(Map.values(map), [], fn value -> is_list(value) && value != [] && rows(value) != [] && value end)

  defp rows(_), do: []

  @first ~w(title name number state status repository updatedAt createdAt)

  # Up to four, the ones that say most first. A row's address isn't a column: its title links there.
  defp columns(rows) do
    keys =
      rows
      |> Enum.flat_map(fn row -> for {k, v} <- flat(row), v != "", not String.starts_with?(v, "http"), do: k end)
      |> Enum.uniq()

    Enum.take(Enum.filter(@first, &(&1 in keys)) ++ Enum.sort(keys -- @first), 4)
  end

  # Where a row leads, in full, as `url`: the page links its title there.
  defp address(row) do
    url = Enum.find_value(~w(url html_url webUrl web_url permalink link), &(is_binary(row[&1]) && row[&1] =~ ~r{^https?://\S+$} && row[&1]))
    if url, do: %{"url" => url}, else: %{}
  end

  # Every value as short text: an object by its name, a time by its day.
  defp flat(row), do: Map.new(row, fn {k, v} -> {k, said(v)} end)

  defp said(v) when is_binary(v) do
    if v =~ ~r/^\d{4}-\d\d-\d\dT/, do: String.slice(v, 0, 10), else: String.slice(v, 0, 200)
  end

  defp said(v) when is_number(v) or is_boolean(v), do: to_string(v)

  defp said(%{} = v), do: said(v["nameWithOwner"] || v["name"] || v["login"] || v["title"] || "")
  defp said(_), do: ""

  defp card(rows, columns) do
    shown = Enum.take(rows, @rows)
    state = Enum.find(~w(state status), &(&1 in columns))

    counts =
      if state do
        by = rows |> Enum.frequencies_by(& &1[state]) |> Enum.sort_by(&(-elem(&1, 1))) |> Enum.take(4)
        for {name, n} <- by, name not in [nil, ""], do: %{"type" => "stat", "props" => %{"label" => name, "value" => n}}
      else
        []
      end

    table = %{
      "type" => "table",
      "props" => %{
        "rows" => Enum.map(shown, &Map.take(&1, ["url" | columns])),
        "columns" => for(c <- columns, do: %{"key" => c, "label" => label(c), "badge" => c == state})
      }
    }

    about = if length(rows) > @rows, do: "The first #{@rows} of #{length(rows)}", else: "#{length(rows)} found"
    grid = if counts == [], do: [], else: [%{"type" => "grid", "props" => %{"columns" => length(counts)}, "children" => counts}]

    [%{"type" => "card", "props" => %{"description" => about}, "children" => grid ++ [table]}]
  end

  defp label("updatedAt"), do: "Updated"
  defp label("createdAt"), do: "Created"
  defp label(key), do: String.capitalize(key)
end
