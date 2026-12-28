defmodule WhittleAssistant.Feed do
  @moduledoc """
  Keeps a large model's widget up to date without the model. The model writes one
  command that prints the data as JSON, and a tree that reads it from
  `{{result.data}}`. The person sees the command and agrees to it once. From then
  on only that command runs, word for word, every so often or when asked.

  It's kept in the widget as `"feed"`: `%{"command", "tree"}`. A command is only
  taken if the model ran it just now through Whittle, which asks first about what
  could lose something: one that asks isn't one to repeat with nobody there.
  """

  alias WhittleAssistant.{Design, Kit, Large, Once, Terminal, Widgets}

  # What a widget keeps and a page draws, and how much of it the model is shown.
  @most 200_000
  @shown 3_000
  @lists ~w(rows items data)

  @doc """
  Gives the widget `app` a command and a tree that reads it, run again every
  `seconds`, or only when asked (nil). `wanted` is a change asked for with it.
  `approve:` and `ran:` are `WhittleAssistant.Large.ask/2`'s; with no one to
  agree, nothing is kept.
  """
  def make(app, seconds, wanted, opts) do
    saw = :ets.new(:saw, [:private])
    note = &:ets.insert(saw, {String.trim(&1["command"]), &1})
    follow = fn said, _, last? -> follow(said, last?, saw, app, seconds, opts[:approve]) end

    ask =
      [words: "Keep this up to date with one command: #{app["request"]}", whole: true, again: 4, saw: note, follow: follow] ++
        if(app["folder"], do: [folder: app["folder"]], else: []) ++ Keyword.take(opts, [:approve, :ran, :opened, :files, :named])

    try do
      with {:ok, said} <- Large.ask(prompt(app, wanted) <> (opts[:with] || ""), ask) do
        case :ets.lookup(saw, :made) do
          [{:made, made}] -> keep(app, seconds, made)
          [] -> {:error, refused(saw, said)}
        end
      end
    after
      :ets.delete(saw)
    end
  end

  defp refused(saw, said) do
    case {:ets.lookup(saw, :why), read(said)} do
      {[{:why, why}], _} -> why
      {_, {:cant, why}} -> "It can't be kept up to date with one command: #{why}"
      _ -> "The large model didn't find one command that gets it."
    end
  end

  defp keep(app, seconds, {command, tree, data}) do
    with {:ok, now} <- Widgets.get(app["name"]) do
      now
      |> own()
      |> Map.merge(%{"feed" => %{"command" => command, "tree" => tree}, "every" => seconds, "answer" => answer(tree, data)})
      |> Widgets.keep()
    end
  end

  # A board that gets a command of its own no longer asks its small model, nor has the look designed for that.
  defp own(%{"block" => "board"} = app),
    do: app |> Map.drop(~w(designed look note)) |> Map.merge(%{"block" => "answer", "model" => "large", "kind" => "large"})

  defp own(app), do: app

  defp answer(tree, data), do: %{"status" => "done", "model" => "large", "text" => "", "tree" => tree, "data" => data}

  @doc "Runs the widget's command again and keeps what it printed: `{:ok, answer}` or why not."
  def refresh(%{"name" => name, "feed" => %{"command" => command} = feed}) do
    Once.run({:feed, name, command}, fn ->
      with {:ok, folder} <- folder(name), {:ok, data} <- fetch(command, folder) do
        answer = answer(feed["tree"], data)

        # Changed or removed while it ran: this answer is for what it was.
        with {:ok, %{"feed" => ^feed} = now} <- Widgets.get(name), do: Widgets.keep(Map.put(now, "answer", answer))
        {:ok, answer}
      end
    end)
  end

  # Where it ran when it was agreed to: its project's folder, or an empty one.
  defp folder(name) do
    case Widgets.get(name) do
      {:ok, %{"folder" => folder}} ->
        if File.dir?(folder), do: {:ok, folder}, else: {:error, "The folder #{folder} isn't there any more."}

      _ ->
        folder = Path.join(WhittleAssistant.home(), "large")
        File.mkdir_p!(folder)
        {:ok, folder}
    end
  end

  defp fetch(command, folder), do: "/bin/sh" |> Terminal.run(["-c", command], folder) |> parsed()

  defp parsed(%{"exit" => %{"exitCode" => 0}, "output" => output, "truncated" => false}) when byte_size(output) <= @most do
    case JSON.decode(String.trim(output)) do
      {:ok, data} when is_map(data) or is_list(data) -> {:ok, data}
      _ -> {:error, "What the command printed isn't a JSON list or object: #{brief(output)}"}
    end
  end

  defp parsed(%{"exit" => %{"exitCode" => 0}}),
    do: {:error, "The command printed more than a widget keeps (#{@most} bytes). Ask it for fewer fields or rows."}

  defp parsed(%{"output" => output}), do: {:error, "The command didn't work: #{brief(output)}"}

  defp brief(text), do: Widgets.start(String.trim(text), 300)

  # ---- What the model said ----

  # In the session it answered in: put right until it works, then agreed to.
  defp follow(said, last?, saw, app, seconds, approve) do
    with {:ok, command, tree} <- read(said),
         :ok <- seen(command, saw),
         {:ok, data} <- parsed(elem(hd(:ets.lookup(saw, command)), 1)),
         :ok <- fits(tree, data) do
      if agreed?(approve, command, app, seconds),
        do: :ets.insert(saw, {:made, {command, tree, data}}),
        else: :ets.insert(saw, {:why, "You didn't allow the command, so nothing changed."})

      {:done, said}
    else
      {:cant, _} -> {:done, said}
      {:error, _} when last? -> nil
      {:error, why} -> {:ask, "That can't be used yet. #{why}\nPut it right, and reply again with the JSON only."}
    end
  end

  defp agreed?(nil, _, _, _), do: false

  defp agreed?(approve, command, app, seconds) do
    often = if seconds, do: Design.every(seconds), else: "when you refresh it"
    title = "Let “#{app["title"]}” run this #{often}?"
    approve.(%{"title" => title, "command" => command, "detail" => nil, "why" => nil, "every" => often}) in [:once, :always]
  end

  defp seen(command, saw) do
    case :ets.lookup(saw, command) do
      [{_, %{"why" => why}}] when is_binary(why) ->
        {:error, "That command can't be repeated with nobody there: #{why}. Use one that only reads."}

      [_] ->
        :ok

      [] ->
        {:error, "Run exactly that command with run_command first, so it's known to work."}
    end
  end

  defp read(said) do
    json = Regex.run(~r/\{.*\}/s, said)

    case json && JSON.decode(hd(json)) do
      {:ok, %{"cant" => why}} -> {:cant, to_string(why)}
      {:ok, %{"command" => command, "tree" => tree}} when is_binary(command) -> tree(String.trim(command), List.wrap(tree))
      _ -> {:error, ~s(Reply with {"command": "...", "tree": [...]} or {"cant": "why"}.)}
    end
  end

  defp tree(command, tree), do: with(:ok <- Kit.check_display(tree), do: {:ok, command, tree})

  # ---- Whether the tree reads the data ----

  @doc false
  def fits(tree, data) do
    paths = paths(tree)
    ours = Enum.filter(paths, &(&1 =~ ~r/^result\.data(\.|$)/))
    ctx = %{"result" => %{"data" => data}}

    cond do
      why = copied(tree) -> {:error, why}
      ours == [] -> {:error, "The tree has to read what the command prints, from {{result.data}}."}
      gone = Enum.find(ours, &(get(ctx, &1) == nil)) -> {:error, "The tree reads #{gone}, which isn't in what the command prints."}
      why = columns(tree, ctx) -> {:error, why}
      true -> :ok
    end
  end

  defp paths(text) when is_binary(text), do: for([_, path] <- Regex.scan(~r/\{\{\s*([^{}]+?)\s*\}\}/, text), do: path)
  defp paths(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &paths/1)

  defp paths(%{} = node),
    do: Enum.flat_map(node, fn {key, value} -> if key in ~w(each if) and is_binary(value), do: [value], else: paths(value) end)

  defp paths(_), do: []

  # Rows written out in the tree would stay as they are now for good.
  defp copied(nodes) when is_list(nodes), do: Enum.find_value(nodes, &copied/1)

  defp copied(%{} = node) do
    key = Enum.find(@lists, &match?([_ | _], get_in(node, ["props", &1])))

    if key,
      do: "The #{node["type"]} has its #{key} written out. Read them from {{result.data}}, so they change with it.",
      else: copied(List.wrap(node["children"]) ++ List.wrap(node["else"]))
  end

  defp copied(_), do: nil

  # A column or a filter on a key no row has would always be empty.
  defp columns(nodes, ctx) when is_list(nodes), do: Enum.find_value(nodes, &columns(&1, ctx))

  defp columns(%{} = node, ctx) do
    props = node["props"] || %{}

    rows =
      with "{{" <> _ = text <- props["rows"],
           [path] <- paths(text),
           rows when is_list(rows) <- get(ctx, path),
           do: Enum.filter(rows, &is_map/1),
           else: (_ -> [])

    keys = for prop <- ~w(columns filters sort group), %{"key" => key} <- List.wrap(props[prop]), do: key
    gone = rows != [] && Enum.find(keys, fn key -> not Enum.any?(rows, &there?(&1, String.split(key, "."))) end)

    if gone,
      do: "The #{node["type"]} reads #{gone}, which no row has. They have #{rows |> hd() |> Map.keys() |> Enum.join(", ")}.",
      else: columns(List.wrap(node["children"]) ++ List.wrap(node["else"]), ctx)
  end

  defp columns(_, _), do: nil

  # Whether a row has a path, though nothing may be at it yet, such as who reviewed what nobody has.
  defp there?(nil, _), do: true
  defp there?(_, []), do: true
  defp there?(%{} = row, [key | rest]), do: is_map_key(row, key) and there?(row[key], rest)
  defp there?(row, path), do: get(row, Enum.join(path, ".")) != nil

  # As the page reads a path.
  defp get(value, path) do
    path
    |> String.split(".")
    |> Enum.reduce(value, fn
      "length", value when is_list(value) -> length(value)
      key, %{} = value -> value[key]
      key, value when is_list(value) -> with({n, ""} <- Integer.parse(key), do: Enum.at(value, n), else: (_ -> nil))
      _, _ -> nil
    end)
  end

  # ---- What it's asked ----

  defp prompt(app, wanted) do
    now =
      case app["feed"] || app["answer"] do
        %{"command" => command, "tree" => tree} ->
          "It runs this now:\n#{command}\nand draws it with this tree:\n#{JSON.encode!(tree)}\nThe start of what it printed:\n" <>
            Widgets.start(JSON.encode!(app["answer"]["data"]), @shown)

        %{"now" => _} ->
          "It draws rows with this tree, from {{result.view.rows}}:\n#{JSON.encode!(app["answer"]["tree"])}\n" <>
            if(app["answer"]["shown"], do: "They come from this command, which a small model chose:\n#{app["answer"]["shown"]}\n", else: "") <>
            "The start of what it gets:\n#{app["answer"]["now"]}\n" <>
            "Yours prints rows of its own, so change every path in the tree to match. Run again, how often and when it last ran are drawn above the tree already: leave those and `result` out."

        _ ->
          "It shows this now, written out once:\n" <>
            Widgets.start(JSON.encode!(app["answer"]["tree"] || app["answer"]["text"] || ""), @shown)
      end

    asked =
      case Widgets.asked(app["name"]) do
        [] -> ""
        all -> "\nAsked since, oldest first. A later one wins:\n" <> Enum.map_join(all, "\n", &"- #{&1}") <> "\n"
      end

    """
    A widget on a Mac, "#{app["title"]}", was made for: #{app["request"]}
    #{asked}
    #{now}

    #{if wanted, do: "Change it: #{wanted}\n"}
    From now on it's kept up to date by running one command again and again, with no model and nobody there. Write that command, and a tree of components that draws what it prints.

    The command:
    - is one shell line that only reads, never changes anything, and prints JSON: a list or an object. Use a tool's own JSON output, such as gh's --json, or jq.
    - prints only what the widget shows, with a limit on how many.
    - works at any time: no dates or ids from today written in it, unless they're what was asked for.
    - holds no password, token or key.
    Run it with run_command first, exactly as you'll give it.

    The tree reads what it printed from {{result.data}}, such as {{result.data.items}} or {{result.data.length}}. Never write the data itself in the tree. A column's key can be a path in the row, such as repository.name. A row's `url` opens from its title.
    A node is text, a component {"type", "props", "children"}, {"each": "result.data", "as": "row", "children": [...]} with {{row.NAME}} inside, or {"if": "PATH", "children": [...], "else": [...]}.
    Keep how it looks now as far as you can.

    The components:
    #{Kit.brief(only: Kit.display())}

    #{Kit.choosing()}

    Reply with JSON only, nothing else:
    {"command": "gh search issues --author @me --state open --limit 50 --json number,title,url,repository", "tree": [{"type": "table", "props": {"rows": "{{result.data}}", "columns": [{"key": "repository.name", "label": "Repository"}, {"key": "title", "label": "Title"}], "empty": "None open.", "search": true}}]}
    If no single command can get it, such as something found by reading web pages: {"cant": "why, in one short sentence"}
    """
  end
end
