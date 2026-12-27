defmodule WhittleAssistant.Ops do
  @moduledoc """
  Changing panels and widgets in plain words, through Whittle's `assistant`
  model (`models/assistant.json` in this repository). The model runs nothing:
  it only turns a message into one action, as JSON, such as

      {"do": "position", "widget": "battery", "position": "first"}

  and the assistant does it here, with the same checks as the page and the
  command. Removing a panel or a widget asks first: it comes back as a reply of
  kind `"confirm"`, done once the person agrees with `yes: true`.

  The model is only asked when the message talks about panels or widgets, and
  only when it's added (`whittle add`). Without it, the chat still makes widgets
  from "make a widget that…".
  """

  alias WhittleAssistant.{Design, Panel, Whittle, Widgets, Wishes}

  @model "assistant"
  @asks_first ~w(remove-panel remove)
  @words ~r/\b(panels?|dashboards?|widgets?|boards?|tiles?)\b/i

  @doc """
  Whether a message is about panels or widgets, so the model may take it: it
  says panel, dashboard or widget, or names one that's there, such as "put
  battery first".
  """
  def about?(text) do
    said = " " <> norm(text |> String.replace(~r/[^\p{L}\p{N}\s-]/u, " ")) <> " "

    Regex.match?(@words, text) or
      Enum.any?(names(), fn name -> String.length(name) >= 3 and String.contains?(said, " " <> name <> " ") end)
  end

  # Words too common to mean a widget on their own.
  @common ~w(what which that this with from show shows running there have when time list open my the and are for)

  # What people call the panels and widgets: names, titles, a widget's name as
  # words, and each of those words that isn't common.
  defp names do
    widgets = Widgets.list()

    words =
      widgets
      |> Enum.flat_map(&String.split(&1["name"], "-"))
      |> Enum.filter(&(String.length(&1) >= 4 and &1 not in @common))

    (Enum.map(Panel.list(), &norm(&1["name"])) ++
       Enum.flat_map(widgets, &[norm(&1["title"] || ""), &1["name"], String.replace(&1["name"], "-", " ")]) ++ words)
    |> Enum.uniq()
  end

  @doc "Whether the `assistant` model is added to Whittle."
  def added? do
    case Whittle.run(["list", "--json"]) do
      {:ok, models} when is_list(models) -> Enum.any?(models, &(&1["name"] == @model and !&1["draft"]))
      _ -> false
    end
  end

  @doc """
  Asks the model what a message wants done, and does it, on `panel` (the one
  the person is looking at) unless it names another. nil when it isn't an
  action, or the model can't be asked, so the chat answers it as usual.
  """
  def ask(text, panel \\ nil) do
    with true <- about?(text) and added?(),
         {:ok, %{"answer" => answer}} when is_binary(answer) <- Whittle.run(["run", "--json", "--model", @model, "--", text]),
         {:ok, %{"do" => what} = action} when what != "none" <- decode(answer),
         true <- meant?(text, action) do
      case act(action, panel) do
        {:ok, reply} -> reply
        {:error, why} -> %{"kind" => "answer", "text" => why}
      end
    else
      _ -> nil
    end
  end

  # A message that only names a widget, such as "battery and storage" with a widget of
  # that name, may just be a question. It's an action only if the model's acts on a
  # widget that's there; anything else is answered as a question.
  defp meant?(text, action) do
    Regex.match?(@words, text) or
      (is_binary(action["widget"]) and
         Enum.any?(Widgets.list(), &(&1["name"] == action["widget"] or norm(to_string(&1["title"])) == norm(action["widget"]))))
  end

  defp decode(answer) do
    answer |> String.trim() |> String.replace(~r/^```(?:json)?\s*|\s*```$/, "") |> JSON.decode()
  end

  @doc """
  Does one action. Removing waits for `yes: true`: until then it's a reply of
  kind `"confirm"`, carrying the action to send back.
  """
  def act(action, panel \\ nil, opts \\ [])

  def act(%{"do" => what} = action, panel, opts) when what in @asks_first do
    if opts[:yes], do: run(action, panel), else: confirm(action, panel)
  end

  def act(%{"do" => _} = action, panel, _), do: run(action, panel)
  def act(_, _, _), do: {:error, "That isn't something the assistant can do."}

  defp confirm(%{"do" => "remove-panel"} = action, _) do
    with {:ok, p} <- panel_named(action["panel"]) do
      first = Panel.list() |> Enum.reject(&(&1["id"] == p["id"])) |> List.first()

      moved =
        if first && p["widgets"] != [],
          do:
            " Its #{count(length(p["widgets"]), "widget")} #{if length(p["widgets"]) == 1, do: "moves", else: "move"} to #{first["name"]}.",
          else: ""

      {:ok,
       %{
         "kind" => "confirm",
         "text" => "Remove the panel #{p["name"]}?#{moved}",
         "yes" => "Remove #{p["name"]}",
         "action" => Map.put(action, "panel", p["id"])
       }}
    end
  end

  defp confirm(%{"do" => "remove"} = action, panel) do
    with {:ok, w} <- widget_named(action["widget"], panel) do
      {:ok,
       %{
         "kind" => "confirm",
         "text" => "Remove the widget #{w["title"]}? It goes from every panel.",
         "yes" => "Remove #{w["title"]}",
         "action" => Map.put(action, "widget", w["name"])
       }}
    end
  end

  defp run(%{"do" => "panels"}, _) do
    lines = for p <- Panel.list(), do: "#{p["name"]}: #{count(p["count"], "widget")}"
    {:ok, done("You have #{count(length(lines), "panel")}.\n" <> Enum.join(lines, "\n"))}
  end

  defp run(%{"do" => "widgets"} = action, _) do
    with {:ok, panels} <- if(action["panel"], do: with({:ok, p} <- panel_named(action["panel"]), do: {:ok, [p]}), else: {:ok, Panel.all()}) do
      text =
        Enum.map_join(panels, "\n\n", fn p ->
          case Panel.layout(p["id"], hidden: true) do
            [] ->
              "#{p["name"]}: nothing yet."

            ws ->
              "#{p["name"]}:\n" <>
                Enum.map_join(ws, "\n", &"#{&1["title"]} (#{&1["name"]}, #{if &1["hidden"], do: "hidden", else: &1["size"]})")
          end
        end)

      {:ok, done(text)}
    end
  end

  defp run(%{"do" => "add-panel", "name" => name}, _) do
    with {:ok, p} <- Panel.add(name), do: {:ok, done("Made the panel #{p["name"]}.", p["id"])}
  end

  defp run(%{"do" => "rename-panel", "name" => name} = action, _) do
    with {:ok, p} <- panel_named(action["panel"]),
         {:ok, p} <- Panel.put(p["id"], %{"name" => name}),
         do: {:ok, done("It's called #{p["name"]} now.", p["id"])}
  end

  defp run(%{"do" => "remove-panel"} = action, _) do
    with {:ok, p} <- panel_named(action["panel"]),
         {:ok, _} <- Panel.remove(p["id"]),
         do: {:ok, done("Removed the panel #{p["name"]}.", hd(Panel.list())["id"])}
  end

  defp run(%{"do" => "make", "request" => request} = action, panel) when is_binary(request) do
    with {:ok, on} <- if(action["panel"], do: panel_named(action["panel"]), else: Panel.get(panel)),
         do: WhittleAssistant.Chat.make_on(request, on)
  end

  defp run(%{"do" => "remove"} = action, panel) do
    with {:ok, w} <- widget_named(action["widget"], panel),
         {:ok, _} <- Widgets.remove(w["name"]),
         do: {:ok, done("Removed #{w["title"]}.", panel)}
  end

  defp run(%{"do" => "move"} = action, panel) do
    with {:ok, w} <- widget_named(action["widget"], panel),
         {:ok, p} <- panel_named(action["panel"]),
         {:ok, _} <- Panel.place(w["name"], p["id"]),
         do: {:ok, done("#{w["title"]} is on #{p["name"]} now.", p["id"], w["name"])}
  end

  # The model copies the person's words for a size ("wide", "3 by 2", "two
  # rows tall"); they become columns and rows here, and what they leave out
  # stays as it is.
  defp run(%{"do" => "size"} = action, panel) do
    with {:ok, w} <- widget_named(action["widget"], panel),
         {:ok, p} <- home_of(w["name"], panel),
         {:ok, said} <- sized(action["size"]),
         now = Enum.find(Panel.layout(p["id"], hidden: true), %{"columns" => 3, "rows" => 1}, &(&1["name"] == w["name"])),
         size = %{"columns" => said["columns"] || now["columns"], "rows" => said["rows"] || now["rows"]},
         {:ok, panel} <- Panel.put(p["id"], %{"sizes" => %{w["name"] => size}}) do
      {c, r} = Panel.span(panel["sizes"][w["name"]])
      {:ok, done("#{w["title"]} is #{count(c, "column")} wide and #{count(r, "row")} tall now.", p["id"], w["name"])}
    end
  end

  defp run(%{"do" => "every"} = action, panel) do
    with {:ok, w} <- widget_named(action["widget"], panel),
         {:ok, seconds} <- often(action["every"]),
         {:ok, app} <- Widgets.put_every(w["name"], seconds) do
      often = if app["every"], do: Design.every(app["every"]), else: "only when you ask"
      {:ok, done("#{app["title"]} runs again #{often} now.", Panel.of(app["name"]), app["name"])}
    end
  end

  # The words for a look are copied too, and only those it knows are drawn.
  defp run(%{"do" => "look"} = action, panel) do
    with {:ok, w} <- widget_named(action["widget"], panel) do
      case Wishes.look(action["look"]) do
        nil -> {:error, "To change how #{w["title"]} looks, say what you want after its name: @#{w["name"]} #{action["look"]}"}
        look -> WhittleAssistant.Chat.look(w["name"], look)
      end
    end
  end

  defp run(%{"do" => "title", "title" => title} = action, panel) do
    with {:ok, w} <- widget_named(action["widget"], panel),
         {:ok, app} <- Widgets.put_title(w["name"], title),
         do: {:ok, done("#{w["title"]} is titled #{app["title"]} now.", Panel.of(app["name"]), app["name"])}
  end

  defp run(%{"do" => verb} = action, panel) when verb in ["hide", "show"] do
    with {:ok, w} <- widget_named(action["widget"], panel),
         {:ok, p} <- home_of(w["name"], panel),
         {:ok, _} <- Panel.hide(p["id"], w["name"], verb == "hide") do
      text =
        if verb == "hide",
          do: "#{w["title"]} is hidden on #{p["name"]}. Say show #{w["name"]} to put it back.",
          else: "#{w["title"]} is back on #{p["name"]}."

      {:ok, done(text, p["id"], if(verb == "show", do: w["name"]))}
    end
  end

  defp run(%{"do" => "position", "position" => at} = action, panel) do
    with {:ok, w} <- widget_named(action["widget"], panel),
         {:ok, p} <- home_of(w["name"], panel),
         {:ok, _} <- Panel.position(p["id"], w["name"], at) do
      where = if is_integer(at), do: "number #{at}", else: at
      {:ok, done("#{w["title"]} is #{where} on #{p["name"]} now.", p["id"], w["name"])}
    end
  end

  defp run(_, _), do: {:error, "The assistant model asked for something the assistant can't do. Try saying it another way."}

  defp done(text, panel \\ nil, widget \\ nil) do
    %{"kind" => "done", "text" => text}
    |> then(&if(panel, do: Map.put(&1, "panel", panel), else: &1))
    |> then(&if(widget, do: Map.put(&1, "highlight", widget), else: &1))
  end

  # ---- Names as people say them ----

  @doc false
  # A panel by its id or name, any case, or a word of its name.
  def panel_named(said) when is_binary(said) do
    panels = Panel.all()
    key = norm(said)

    found =
      Enum.find(panels, &(&1["id"] == said)) || Enum.find(panels, &(norm(&1["name"]) == key)) ||
        Enum.find(panels, &(slug(&1["name"]) == slug(said))) || one(Enum.filter(panels, &String.contains?(norm(&1["name"]), key)))

    if found, do: {:ok, found}, else: {:error, "There's no panel called #{said}. Make it: add a panel called #{said}"}
  end

  def panel_named(_), do: {:error, "Say which panel."}

  @doc false
  # A widget by its name or title, or a word of either: on the panel shown first.
  def widget_named(said, panel \\ nil)

  def widget_named(said, panel) when is_binary(said) do
    widgets = Widgets.list()

    here = with {:ok, p} <- Panel.get(panel), do: p["widgets"], else: (_ -> [])

    key = norm(said)
    s = slug(said)

    exact =
      Enum.find(widgets, &(&1["name"] == said or &1["name"] == s)) || Enum.find(widgets, &(norm(&1["title"] || "") == key))

    loose = Enum.filter(widgets, &(String.contains?(&1["name"], s) or String.contains?(norm(&1["title"] || ""), key)))
    loose = if Enum.any?(loose, &(&1["name"] in here)), do: Enum.filter(loose, &(&1["name"] in here)), else: loose

    cond do
      exact -> {:ok, exact}
      w = one(loose) -> {:ok, w}
      loose == [] -> {:error, "There's no widget called #{said}."}
      true -> {:error, "Which one? #{Enum.map_join(loose, ", ", & &1["name"])}"}
    end
  end

  def widget_named(_, _), do: {:error, "Say which widget."}

  # The panel to change a widget on: the one shown, if it's there, or the first it's on.
  defp home_of(name, panel) do
    case Panel.get(panel) do
      {:ok, p} -> if name in p["widgets"], do: {:ok, p}, else: Panel.get(Panel.of(name))
      error -> error
    end
  end

  defp one([only]), do: only
  defp one(_), do: nil

  defp norm(text), do: text |> String.downcase() |> String.trim() |> String.replace(~r/\s+/, " ")
  defp slug(text), do: text |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-") |> String.trim("-")

  @numbers %{
    "one" => "1",
    "two" => "2",
    "three" => "3",
    "four" => "4",
    "five" => "5",
    "six" => "6",
    "ten" => "10",
    "fifteen" => "15",
    "thirty" => "30"
  }

  @doc """
  Columns and rows from words for a size, each nil when they don't say it:
  "3 by 2", "4 columns wide", "two rows tall", or wide (6 columns), half or
  medium (3), small, narrow or compact (2), tall or taller (2 rows), short
  (1 row), big or large (6 by 2).
  """
  def sized(words) when is_binary(words) do
    w = numbered(words)
    pick = fn re -> with [_, n] <- Regex.run(re, w), do: String.to_integer(n), else: (_ -> nil) end
    by = Regex.run(~r/\b(\d)\s*(?:x|by|×)\s*(\d)\b/, w)

    {c, r} =
      cond do
        by -> {String.to_integer(Enum.at(by, 1)), String.to_integer(Enum.at(by, 2))}
        Regex.match?(~r/\b(big|bigger|large|larger|huge)\b/, w) -> {6, 2}
        true -> {nil, nil}
      end

    c =
      c || pick.(~r/\b(\d)\s*col/) ||
        word(w, [{~r/\b(wide|wider|full)\b/, 6}, {~r/\b(half|medium)\b/, 3}, {~r/\b(small|smaller|narrow|narrower|compact|tiny)\b/, 2}])

    r = r || pick.(~r/\b(\d)\s*rows?\b/) || word(w, [{~r/\b(tall|taller|high|higher)\b/, 2}, {~r/\b(short|shorter|flat)\b/, 1}])

    if c || r,
      do: {:ok, %{"columns" => c, "rows" => r}},
      else: {:error, "I couldn't tell what size you meant. Try 3 by 2, wide or two rows tall."}
  end

  def sized(_), do: {:error, "I couldn't tell what size you meant. Try 3 by 2, wide or two rows tall."}

  @doc "Seconds from words for how often: \"minute\", \"10 seconds\", \"5 minutes\", \"half an hour\", \"hourly\"."
  def often(n) when is_integer(n), do: {:ok, n}
  def often("never"), do: {:ok, :never}

  def often(words) when is_binary(words) do
    w = numbered(words) |> String.replace(~r/\b(an?|every|each|once)\b/, "") |> String.trim()

    unit = %{
      "s" => 1,
      "sec" => 1,
      "second" => 1,
      "m" => 60,
      "min" => 60,
      "minute" => 60,
      "h" => 3600,
      "hr" => 3600,
      "hour" => 3600,
      "day" => 86_400
    }

    cond do
      Regex.match?(~r/half\s*(an\s*)?hour/, w) ->
        {:ok, 1800}

      w in ["hourly"] ->
        {:ok, 3600}

      w in ["daily"] ->
        {:ok, 86_400}

      m = Regex.run(~r/^(\d+)?\s*(s|sec|second|m|min|minute|h|hr|hour|day)s?$/, w) ->
        [_, n, u] = m
        {:ok, if(n == "", do: 1, else: String.to_integer(n)) * unit[u]}

      true ->
        {:error, "I couldn't tell how often you meant. Try every minute or every 30 seconds."}
    end
  end

  def often(_), do: {:error, "I couldn't tell how often you meant. Try every minute or every 30 seconds."}

  defp numbered(words), do: words |> String.downcase() |> String.replace(~r/\b(#{Enum.join(Map.keys(@numbers), "|")})\b/, &@numbers[&1])

  defp word(w, pairs), do: Enum.find_value(pairs, fn {re, n} -> if Regex.match?(re, w), do: n end)

  defp count(1, word), do: "1 #{word}"
  defp count(n, word), do: "#{n} #{word}s"
end
