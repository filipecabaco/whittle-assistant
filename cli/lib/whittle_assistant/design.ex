defmodule WhittleAssistant.Design do
  @moduledoc """
  Designs a board's page from what its model answered the first time, so
  `whittle-assistant widget make` alone gives an app a page that fits its data. It writes
  no code and asks no model: it reads the answer's shape and composes the kit's
  components, which the page then fills with every new answer.

  - A few readings, each a name and a value (battery, the time somewhere): a
    grid of stats.
  - A list (containers, pull requests): a count, then a table whose columns are
    the fields Whittle chose to show, named as the command named them.
  - Anything else, or no answer: the block's own look.

  Someone can ask for another look ("as a gauge", see `WhittleAssistant.Wishes`).
  It's used only when the answer has what it needs, such as a number in each
  row for a chart, so nothing is drawn that the answer doesn't say.
  """

  alias WhittleAssistant.Kit

  @slots ~w(title subtitle tag date group)
  @few 8

  @doc """
  A tree for `app` from `answer`, a `whittle run --json` reply, and a few words
  on what it shows: `{tree, about}`, or nil when the block's own look fits better.
  """
  def board(app, %{"status" => "done", "view" => %{"rows" => [_ | _] = rows}}) do
    {tree, about} =
      if readings?(rows),
        do: {readings(app, rows), "#{Enum.map_join(rows, ", ", & &1["title"])} as #{plural(length(rows), "stat")}"},
        else: {table(app, rows), "a count and a table, with #{columns(rows) |> Enum.map_join(", ", & &1["label"])}"}

    if Kit.check(tree) == :ok, do: {tree, about}
  end

  def board(_, _), do: nil

  @doc """
  The same, drawn as `look`, one of `WhittleAssistant.Wishes`'s; nil when the
  answer doesn't have what that look needs.
  """
  def board(app, answer, nil), do: board(app, answer)

  def board(app, %{"status" => "done", "view" => %{"rows" => [_ | _] = rows}}, look) do
    with %{} = part <- drawn(look, rows) do
      tree = [header(app), answered([part])]
      if Kit.check(tree) == :ok, do: {tree, "its rows as #{called(look)}"}
    end
  end

  def board(_, _, _), do: nil

  @doc "A look, as it's said to someone."
  def called("rank"), do: "bars"
  def called("parts"), do: "parts of a whole"
  def called(look) when look in ~w(line area), do: "a chart (#{look})"
  def called(look) when look in ~w(stats tags), do: look
  def called("progress"), do: "progress bars"
  def called("gauge"), do: "gauges"
  def called(look), do: "a #{look}"

  @doc "The size a look needs to be read, unless another is asked for."
  def size("kanban"), do: %{"columns" => 6, "rows" => 2}
  def size(look) when look in ~w(timeline table list), do: %{"columns" => 3, "rows" => 2}
  def size(_), do: nil

  @rows "{{result.view.rows}}"

  defp drawn("table", rows), do: rows_table(rows)
  defp drawn("list", _), do: %{"type" => "list", "props" => %{"rows" => @rows, "empty" => "Nothing right now.", "search" => true}}
  defp drawn("timeline", _), do: %{"type" => "timeline", "props" => %{"items" => @rows, "empty" => "Nothing right now.", "search" => true}}
  defp drawn("tags", _), do: %{"type" => "tags", "props" => %{"items" => @rows, "empty" => "Nothing right now."}}
  defp drawn("stats", rows), do: if(readings?(rows), do: stats(rows, clocks: true))

  defp drawn("kanban", rows) do
    if by = by(rows),
      do: %{"type" => "kanban", "props" => %{"rows" => @rows, "by" => by, "empty" => "Nothing right now.", "search" => true}}
  end

  defp drawn("heatmap", rows) do
    if Enum.all?(rows, &(to_string(&1["date"]) =~ ~r/^\d{4}-\d\d-\d\d/)),
      do: %{"type" => "heatmap", "props" => %{"data" => @rows, "by" => "date"}}
  end

  # One for each row, so there can't be many, and each must say how full it is.
  defp drawn(look, rows) when look in ~w(gauge progress) do
    with true <- length(rows) <= @few, {path, "%"} <- number(rows) do
      part = %{"type" => look, "props" => %{"label" => "{{row.title}}", "value" => "{{row.#{path}}}"}}

      %{
        "type" => "grid",
        "props" => %{"columns" => if(look == "gauge", do: min(length(rows), 4), else: 1)},
        "children" => [%{"each" => "result.view.rows", "as" => "row", "children" => [part]}]
      }
    else
      _ -> nil
    end
  end

  # The number in each row, or, with none, how many rows are in each state.
  defp drawn(look, rows) when look in ~w(rank parts line area) do
    kind = if look == "parts", do: %{}, else: %{"kind" => look}
    type = if look == "parts", do: "parts", else: "chart"

    case {number(rows), by(rows)} do
      # Percentages of different things aren't parts of one.
      {{_, "%"}, _} when look == "parts" ->
        nil

      {{path, unit}, _} ->
        props = %{"data" => @rows, "value" => path, "label" => "title"}
        %{"type" => type, "props" => props |> Map.merge(kind) |> Map.merge(if unit == "", do: %{}, else: %{"unit" => unit})}

      {nil, by} when is_binary(by) and look in ~w(rank parts) ->
        %{"type" => type, "props" => Map.merge(%{"data" => @rows, "by" => by}, kind)}

      _ ->
        nil
    end
  end

  defp drawn(_, _), do: nil

  # What the rows can be grouped by: their group or their state, if any two share one.
  defp by(rows) do
    Enum.find(~w(group tag), fn slot ->
      values = Enum.map(rows, & &1[slot])
      Enum.all?(values, &(&1 not in [nil, ""])) and (length(Enum.uniq(values)) < length(values) or length(rows) == 1)
    end)
  end

  # A slot with a number in every row, all in the same unit: {path, unit}. Sizes
  # may differ, as the page turns them all into the one given.
  defp number(rows) do
    Enum.find_value(~w(main tag subtitle), fn slot ->
      units = Enum.map(rows, &unit(&1[slot]))

      cond do
        nil in units -> nil
        match?([_], Enum.uniq(units)) -> {slot, hd(units)}
        Enum.all?(units, &(&1 =~ ~r/^ ?[KMGT]?i?B$/i)) -> {slot, " GB"}
        true -> nil
      end
    end)
  end

  defp unit(n) when is_number(n), do: ""

  defp unit(text) when is_binary(text) do
    case Regex.run(~r/^-?\d[\d,]*(?:\.\d+)?(\s?(?:%|[A-Za-z°\/]{1,6}))?$/u, String.trim(text)) do
      [_] -> ""
      [_, unit] -> unit
      _ -> nil
    end
  end

  defp unit(_), do: nil

  @doc """
  Each reading in a `whittle run --json` answer (a row of Name and Value) with
  its value in two: `main`, before the first comma, to show large, and `detail`,
  the rest, to show under it. "40%, charging" is 40% and charging. A row with no
  short tag gets `main` as its tag, so a widget made before shows it too.
  """
  def shape({:ok, %{"view" => %{"rows" => rows} = view} = answer}) when is_list(rows) do
    zones = Map.new(answer["clocks"] || [], &{&1["name"], &1["zone"]})
    zoned = fn row -> if zone = zones[row["title"]], do: Map.put(row, "zone", zone), else: row end
    {:ok, %{answer | "view" => %{view | "rows" => Enum.map(rows, &(&1 |> shape_row() |> zoned.()))}}}
  end

  def shape(other), do: other

  defp shape_row(%{"fields" => [["Name", _], ["Value", value]]} = row) when is_binary(value) do
    {main, detail} =
      case String.split(value, ", ", parts: 2) do
        [main, detail] -> {main, detail}
        [main] -> {main, nil}
      end

    row |> Map.put("main", main) |> Map.put("detail", detail) |> Map.update("tag", main, &(&1 || main))
  end

  defp shape_row(row), do: row

  @doc """
  A tree for one answer in the chat: readings as stats, a list as a table, both
  filled from `result`, and anything else (text, an error, a question, a change
  to agree to) as Whittle gave it.
  """
  def inline(%{"status" => "done", "view" => %{"rows" => [_ | _] = rows}}),
    do: [if(readings?(rows), do: stats(rows), else: rows_table(rows))]

  def inline(_), do: [%{"type" => "result"}]

  # Whittle gives a reading exactly two fields, Name and Value (battery, the time
  # in a city); a list keeps the command's own columns (Names, Status).
  defp readings?(rows), do: length(rows) <= @few and Enum.all?(rows, &match?([["Name", _], ["Value", _]], &1["fields"]))

  defp readings(app, rows), do: [header(app), answered([stats(rows, clocks: true)])]

  # On a panel the time somewhere keeps going. In the chat it stays the answer it was.
  defp stats(rows, opts \\ []) do
    stat = %{"type" => "stat", "props" => %{"label" => "{{row.title}}", "value" => "{{row.main}}", "hint" => "{{row.detail}}"}}
    clock = %{"type" => "clock", "props" => %{"label" => "{{row.title}}", "zone" => "{{row.zone}}"}}
    one = if opts[:clocks] && Enum.any?(rows, & &1["zone"]), do: %{"if" => "row.zone", "children" => [clock], "else" => [stat]}, else: stat

    %{
      "type" => "grid",
      "props" => %{"columns" => min(length(rows), 4)},
      "children" => [
        %{
          "each" => "result.view.rows",
          "as" => "row",
          "children" => [one]
        }
      ]
    }
  end

  defp rows_table(rows),
    do: %{
      "type" => "table",
      "props" => %{"rows" => "{{result.view.rows}}", "columns" => columns(rows), "empty" => "Nothing right now.", "search" => true}
    }

  defp table(app, rows) do
    [
      header(app),
      answered([
        %{"type" => "text", "props" => %{"text" => "{{result.view.rows.length}} right now", "tone" => "muted", "size" => "sm"}},
        rows_table(rows)
      ])
    ]
  end

  # The designed part, when there's an answer with rows (or none left) to fill it.
  # Anything else, such as an error, a question or a change waiting for a yes, is
  # shown as Whittle gave it, in the same place, so it's never out of sight.
  defp answered(parts), do: %{"if" => "result.view", "children" => parts, "else" => [%{"type" => "result"}]}

  @doc """
  A tree without the tabs widgets used to have: the design in one, and the same
  answer again, "As Whittle said it", in the other, which hid questions and errors.
  """
  def untabbed(%{
        "type" => "tabs",
        "children" => [
          %{"type" => "tab", "children" => parts},
          %{"type" => "tab", "props" => %{"label" => "As Whittle said it"}, "children" => [%{"type" => "result"}]}
        ]
      }),
      do: answered(parts)

  def untabbed(%{} = node), do: Map.new(node, fn {k, v} -> {k, if(k in ~w(children else), do: untabbed(v), else: v)} end)
  def untabbed(nodes) when is_list(nodes), do: Enum.map(nodes, &untabbed/1)
  def untabbed(node), do: node

  defp header(app) do
    %{
      "type" => "stack",
      "props" => %{"direction" => "row", "gap" => "sm", "align" => "center"},
      "children" => [
        %{"type" => "button", "props" => %{"label" => "Run again", "action" => "refresh", "variant" => "outline"}},
        %{"type" => "updated"},
        %{"type" => "badge", "props" => %{"text" => every(app["every"]), "variant" => "outline"}}
      ]
    }
  end

  @doc "How often a board runs again, as its badge says it: every 30 s, every 5 min, every 1 h."
  def every(seconds) when is_integer(seconds) and seconds >= 3600 and rem(seconds, 3600) == 0, do: "every #{div(seconds, 3600)} h"
  def every(seconds) when is_integer(seconds) and seconds >= 60 and rem(seconds, 60) == 0, do: "every #{div(seconds, 60)} min"
  def every(seconds), do: "every #{seconds} s"

  @doc "Whether a badge's text is one `every/1` wrote."
  def every?(text), do: is_binary(text) and Regex.match?(~r/^every \d+ (s|min|h)$/, text)

  # A column for each slot some row fills; the state or kind as a badge.
  defp columns(rows) do
    @slots
    |> Enum.filter(fn slot -> Enum.any?(rows, &filled(&1, slot)) end)
    |> Enum.map(fn slot ->
      column = %{"key" => slot, "label" => label(rows, slot) || String.capitalize(slot)}
      if slot == "tag", do: Map.put(column, "badge", true), else: column
    end)
  end

  defp plural(1, word), do: "a #{word}"
  defp plural(n, word), do: "#{n} #{word}s"

  defp filled(row, slot), do: row[slot] not in [nil, ""]

  # The name the command gave the field Whittle put in this slot, such as Names or Status:
  # the one that holds the same in the most rows, as two fields may agree in some.
  defp label(rows, slot) do
    names = for row <- rows, filled(row, slot), value = row[slot], [name, ^value] <- List.wrap(row["fields"]), do: name
    counts = Enum.frequencies(names)
    names |> Enum.uniq() |> Enum.max_by(&counts[&1], fn -> nil end)
  end
end
