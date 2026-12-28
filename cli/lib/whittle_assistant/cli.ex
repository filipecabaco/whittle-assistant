defmodule WhittleAssistant.CLI do
  @moduledoc "The `whittle-assistant` command."

  alias WhittleAssistant.{Chat, Panel, Server, Whittle, Widgets}

  @app "Whittle Assistant"

  @help """
  whittle-assistant: a panel of widgets and a chat, on Whittle's models on this Mac.

    whittle-assistant open             open the assistant: the Whittle Assistant app if it's installed,
                                       otherwise the browser, starting the server if it isn't running
        --browser                      the browser, even with the app installed
    whittle-assistant serve            serve the assistant at http://127.0.0.1:4749 (--idle MINUTES, 0: never stop)
    whittle-assistant chat "TEXT"      ask in the chat, as the assistant would answer (--json)
    whittle-assistant widget ...       widgets: make, list, run, move, remove, change how they look
    whittle-assistant panel ...        panels, such as "My Machine" and "Work": list, add, rename, remove
    whittle-assistant status           what's installed: Whittle, the app, the Raycast extension, widgets
    whittle-assistant raycast          have Raycast import the extension again (Raycast asks first)
    whittle-assistant version

  Install or update everything:
    #{WhittleAssistant.install()}

  See: whittle-assistant widget help, whittle-assistant panel help
  """

  @panel """
  whittle-assistant panel keeps panels: named sets of widgets, such as
  "My Machine", "Docker" and "Work", each with its own order and sizes.
  A widget made with no panel goes on the first.

    whittle-assistant panel [--json]           every panel, and how many widgets show on it
    whittle-assistant panel add "NAME"         a new panel, last
    whittle-assistant panel rename ID "NAME"   give a panel a new name
    whittle-assistant panel remove ID          remove a panel; its widgets move to the first
    whittle-assistant widget move NAME ID      move a widget to another panel

  Open one: http://127.0.0.1:4749/p/ID
  """

  @widget """
  whittle-assistant widget makes the panel's widgets: each asks one of Whittle's
  models on this Mac. Making one writes no code: Whittle picks the model, and
  the model's kind picks how the widget looks. A board is designed from what
  its model first answers. When Whittle's sorting finds no small model, its
  large model picks one and the short request to send it, or, if none can, the
  widget asks the large model itself. The chat makes them the same way.

    whittle-assistant widget make "REQUEST"   make a widget, such as "which docker containers are running"
        --name NAME                     what to call it (lowercase, numbers, dashes)
        --as board|ask|paste            how it looks: board runs the request and again every so often,
                                        ask takes what you type, paste takes text you paste
        --model NAME                    which model, rather than the one Whittle picks (large: Whittle's large model)
        --every SECONDS                 how often a board runs again (30)
        --view FILE                     how it looks, as a tree of components (- reads it from stdin)
        --plain                         keep the block's look, rather than design a board's
        --panel ID                      which panel it goes on (the first, without it)
        --json                          print the widget as JSON
    whittle-assistant widget pin              keep an answer from the chat: the "pin" in what chat --json prints,
                                        on stdin (--panel ID, --json)
    whittle-assistant widget list [--json]    every widget, panel by panel, in order (--panel ID: one panel)
    whittle-assistant widget run NAME --json  ask a widget's model once, as the panel would
    whittle-assistant widget open NAME        open a widget on a page of its own
    whittle-assistant widget size NAME SIZE   columns x rows on its panel, such as 3x2 (1-6 by 1-3),
                                        or small (2x1), medium (3x1), wide (6x1), tall (3x2), large (6x2)
    whittle-assistant widget every NAME SECONDS   how often a board runs again (5 to 86400)
    whittle-assistant widget hide NAME        keep it off its panel; show NAME puts it back
                                        (size, hide and show take --panel ID, for a widget on more than one)
    whittle-assistant widget move NAME ID     move it to another panel
    whittle-assistant widget position NAME first|last|N   where it is on its panel (--panel ID)
    whittle-assistant widget remove NAME      forget a widget

  How widgets look: a tree of components, like shadcn/ui's.
    whittle-assistant widget components [--json]   every component, its props and an example
    whittle-assistant widget view NAME             a widget's tree, as JSON
    whittle-assistant widget view NAME FILE        give a widget a new tree (- reads it from stdin), checked first
    whittle-assistant widget design NAME           design a board again, from what its model answers now
    whittle-assistant widget check FILE            check a tree without keeping it
    whittle-assistant widget refused [--json]      changes you asked for that nothing here can do (--clear forgets them)
    The gallery, with System, Light and Dark: http://127.0.0.1:4749/kit

  In the chat, "@NAME make it a table of names only" changes a widget's look.
  """

  def main(argv) do
    Logger.configure(level: :warning)
    if pwd = System.get_env("PWD"), do: File.cd(pwd)

    case run(argv) do
      :ok -> :ok
      {:ok, message} -> IO.puts(message)
      {:error, why} -> fail(why)
    end
  end

  defp fail(why) do
    IO.puts(:stderr, why)
    System.halt(1)
  end

  defp run([]), do: run(["help"])
  defp run([help]) when help in ["help", "--help", "-h"], do: {:ok, @help}
  defp run([version]) when version in ["version", "--version"], do: {:ok, version()}
  defp run(["status"]), do: {:ok, status()}

  defp run(["raycast"]) do
    case WhittleAssistant.raycast_version() do
      {:ok, _} ->
        browse(WhittleAssistant.import_link())

        {:ok,
         """
         Raycast will ask to import Whittle.
         If nothing opens, run Import Extension in Raycast and choose:
           #{WhittleAssistant.raycast()}
         Raycast keeps its own copy. To update it: #{WhittleAssistant.install()}\
         """}

      :error ->
        {:error, "The Raycast extension isn't installed. Install it: #{WhittleAssistant.install()}"}
    end
  end

  defp run(["open" | rest]) do
    case OptionParser.parse(rest, strict: [browser: :boolean]) do
      {opts, [], []} -> open("/", opts[:browser])
      _ -> {:error, "Try: whittle-assistant open, or whittle-assistant open --browser"}
    end
  end

  defp run(["serve" | rest]) do
    case OptionParser.parse(rest, strict: [port: :integer, idle: :integer]) do
      {opts, [], []} -> serve(opts[:port] || Server.port(), opts[:idle] || 60, nil)
      _ -> {:error, "Try: whittle-assistant serve, or whittle-assistant serve --idle 0"}
    end
  end

  defp run(["chat" | rest]) do
    case OptionParser.parse(rest, strict: [json: :boolean, panel: :string]) do
      {opts, [text], []} ->
        with {:ok, reply} <- Chat.say(text, [], opts[:panel]) do
          if opts[:json], do: {:ok, JSON.encode!(reply)}, else: {:ok, said(reply)}
        end

      _ ->
        {:error, ~s(Try: whittle-assistant chat "which docker containers are running")}
    end
  end

  # Widgets were micro apps until the assistant: `micro` still works.
  defp run([group]) when group in ["widget", "micro"], do: {:ok, @widget}
  defp run([group, help]) when group in ["widget", "micro"] and help in ["help", "--help", "-h"], do: {:ok, @widget}
  defp run([group | rest]) when group in ["widget", "micro"], do: micro(rest)

  defp run(["panel"]), do: run(["panel", "list"])
  defp run(["panel", help]) when help in ["help", "--help", "-h"], do: {:ok, @panel}
  defp run(["panel", "--json"]), do: {:ok, JSON.encode!(Panel.list())}
  defp run(["panel", "list" | json]) when json in [[], ["--json"]], do: if(json == [], do: {:ok, panels()}, else: run(["panel", "--json"]))

  defp run(["panel", "add", name]),
    do: with({:ok, p} <- Panel.add(name), do: {:ok, "Made #{p["name"]}: http://127.0.0.1:4749/p/#{p["id"]}"})

  defp run(["panel", "rename", id, name]),
    do: with({:ok, p} <- Panel.put(id, %{"name" => name}), do: {:ok, "#{p["id"]} is called #{p["name"]} now."})

  defp run(["panel", "remove", id]) do
    with {:ok, p} <- Panel.remove(id) do
      {:ok, "Removed #{p["name"]}.#{if p["widgets"] != [], do: " Its widgets are on #{hd(Panel.list())["name"]} now.", else: ""}"}
    end
  end

  defp run(["panel" | _]), do: {:error, "Try: whittle-assistant panel help"}

  # The commands micro apps had when they were whittle-micro, so they say where they went.
  defp run([old | _]) when old in ~w(make list remove components view design check),
    do: {:error, "That's a widget command now: whittle-assistant widget #{old}"}

  defp run(_), do: {:error, "Try: whittle-assistant help"}

  # A chat reply in a terminal: the words, then what the model answered.
  defp said(%{"kind" => "confirm", "text" => text, "action" => action}), do: text <> "\n" <> agree(action)
  defp said(%{"text" => text} = reply) when is_binary(text) and text != "", do: text <> pinned(reply)
  defp said(%{"result" => %{"status" => "error", "why" => why}}), do: why
  defp said(%{"result" => %{"view" => %{"rows" => [_ | _] = rows}}} = reply), do: Enum.map_join(rows, "\n", &row/1) <> pinned(reply)
  defp said(%{"result" => result} = reply), do: to_string(result["answer"] || result["output"] || result["shown"] || "") <> pinned(reply)
  defp said(_), do: ""

  defp row(r), do: [r["title"], r["subtitle"], r["tag"]] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join("  ")

  defp pinned(%{"pin" => %{"model" => model}}), do: "\n\nAnswered by #{model}. Pin it to the panel from the chat: whittle-assistant open"
  defp pinned(_), do: ""

  # What to run to agree, in a terminal: the command that does the same.
  defp agree(%{"do" => "remove-panel", "panel" => id}), do: "To remove it: whittle-assistant panel remove #{id}"
  defp agree(%{"do" => "remove", "widget" => name}), do: "To remove it: whittle-assistant widget remove #{name}"
  defp agree(_), do: ""

  defp version, do: to_string(Application.spec(:whittle_assistant, :vsn))

  defp status do
    whittle =
      case Whittle.run(["list", "--json"]) do
        {:ok, models} when is_list(models) -> "answers, with #{length(models)} models"
        {:error, why} -> why
        _ -> "answered in a way whittle-assistant doesn't know. Update it."
      end

    raycast =
      case WhittleAssistant.raycast_version() do
        {:ok, version} -> "#{version}, in #{WhittleAssistant.raycast()}. Import it again: whittle-assistant raycast"
        :error -> "not installed"
      end

    widgets = Widgets.list()
    serving = if Server.serving?(), do: "serving at http://127.0.0.1:#{Server.port()}", else: "not serving. Open it: whittle-assistant open"

    # The sandbox doesn't show Applications, so this is where the installer says it put the app.
    app =
      case File.read(Path.join(WhittleAssistant.home(), "app")) do
        {:ok, path} -> "installed in #{path |> String.trim() |> Path.dirname()}. Open it: whittle-assistant open"
        _ -> "not installed by the installer. Install it: #{WhittleAssistant.install()}"
      end

    """
    whittle-assistant  #{version()}
    Whittle            #{whittle}
    Mac app            #{app}
    Raycast            #{raycast}
    Widgets            #{length(widgets)} in #{Widgets.home()}
    Assistant          #{serving}

    Update everything: #{WhittleAssistant.install()}\
    """
  end

  defp micro(["make" | rest]) do
    case OptionParser.parse(rest,
           strict: [
             panel: :string,
             name: :string,
             as: :string,
             model: :string,
             every: :integer,
             title: :string,
             view: :string,
             plain: :boolean,
             json: :boolean
           ]
         ) do
      {opts, [request], []} ->
        with {:ok, view} <- if(opts[:view], do: tree(opts[:view]), else: {:ok, nil}),
             {:ok, on} <- Panel.get(opts[:panel]),
             # What the options say counts over what the words do.
             {what, wishes} = if(opts[:model], do: {request, []}, else: WhittleAssistant.Wishes.read(request)),
             {:ok, app} <-
               Widgets.make(what, (opts |> Keyword.delete(:panel) |> Keyword.put(:view, view)) ++ Keyword.take(wishes, [:look, :every])),
             {:ok, _} <- Panel.place(app["name"], on["id"]),
             {:ok, _} <- WhittleAssistant.Chat.resize(app, on, wishes[:size]) do
          if opts[:json],
            do: {:ok, JSON.encode!(app)},
            else:
              {:ok,
               "Made #{app["name"]}, #{looks(app)}, asking #{app["model"]}#{routed(app)}.#{designed(app)}#{WhittleAssistant.Chat.unsuited(app, wishes[:look])}#{note(app)}\nIt's on #{on["name"]}: whittle-assistant open"}
        end

      _ ->
        {:error, ~s(Try: whittle-assistant widget make "which docker containers are running")}
    end
  end

  defp micro(["list" | rest]) do
    case OptionParser.parse(rest, strict: [json: :boolean, panel: :string]) do
      {opts, [], []} ->
        with {:ok, only} <- if(opts[:panel], do: with({:ok, p} <- Panel.get(opts[:panel]), do: {:ok, p["id"]}), else: {:ok, nil}) do
          widgets = Panel.placed(only)

          if opts[:json], do: {:ok, JSON.encode!(widgets)}, else: {:ok, listed(widgets)}
        end

      _ ->
        {:error, "Try: whittle-assistant widget list [--panel ID] [--json]"}
    end
  end

  defp micro(["components", "--json"]), do: {:ok, JSON.encode!(WhittleAssistant.Kit.catalog())}

  defp micro(["components"]) do
    lines =
      for c <- WhittleAssistant.Kit.catalog() do
        props = c["props"] |> Map.keys() |> Enum.sort() |> Enum.join(", ")

        "#{String.pad_trailing(c["name"], 11)} #{c["about"]}#{if props != "", do: "\n            props: #{props}"}#{if c["children"], do: " (takes children)"}"
      end

    {:ok,
     Enum.join(lines, "\n") <> "\n\nAs JSON, with examples: whittle-assistant widget components --json. Drawn: http://127.0.0.1:4749/kit"}
  end

  defp micro(["view", name]), do: with({:ok, w} <- Widgets.get(name), do: {:ok, JSON.encode!(w["view"])})

  defp micro(["view", name, file]) do
    with {:ok, view} <- tree(file),
         {:ok, w} <- Widgets.put_view(name, view),
         do: {:ok, "#{w["name"]} looks new. Reload the assistant to see it."}
  end

  defp micro(["design", name]) do
    with {:ok, w} <- Widgets.design(name) do
      {:ok,
       if(w["designed"],
         do: "Designed #{w["name"]}.#{designed(w)} Reload the assistant to see it.",
         else: "#{w["name"]} has nothing to design from, so it keeps its block's look."
       )}
    end
  end

  defp micro(["refused", "--clear"]), do: with(:ok <- WhittleAssistant.Refused.clear(), do: {:ok, "Forgotten."})
  defp micro(["refused", "--json"]), do: {:ok, JSON.encode!(WhittleAssistant.Refused.list())}

  defp micro(["refused"]) do
    case WhittleAssistant.Refused.list() do
      [] -> {:ok, "Nothing has been refused."}
      all -> {:ok, Enum.map_join(all, "\n", &"#{String.slice(&1["at"], 0, 10)}  @#{&1["widget"]} #{&1["asked"]}\n            #{&1["why"]}")}
    end
  end

  defp micro(["check", file]),
    do: with({:ok, view} <- tree(file), :ok <- WhittleAssistant.Kit.check(view), do: {:ok, "It's a view the kit can draw."})

  # Once, as the panel would. Nothing that changes anything runs without --yes.
  defp micro(["run", name | rest]) do
    case OptionParser.parse(rest, strict: [json: :boolean, input: :string]) do
      {opts, [], []} ->
        with {:ok, w} <- Widgets.get(name), {:ok, result} <- Widgets.run(w, %{"input" => opts[:input]}) do
          {:ok, JSON.encode!(Map.put(result, "widget", Map.take(w, ~w(name title model block every))))}
        end

      _ ->
        {:error, "Try: whittle-assistant widget run NAME --json"}
    end
  end

  defp micro(["pin" | rest]) do
    with {opts, [], []} <- OptionParser.parse(rest, strict: [json: :boolean, panel: :string]),
         {:ok, what} <- tree("-"),
         {:ok, reply} <- Chat.keep(what, opts[:panel]) do
      {:ok, if(opts[:json], do: JSON.encode!(reply), else: reply["text"])}
    else
      {:error, why} -> {:error, why}
      _ -> {:error, "Try: whittle-assistant widget pin --json, with the pin on stdin"}
    end
  end

  defp micro([verb | rest]) when verb in ~w(size hide show) do
    with {:ok, panel, args} <- on_panel(rest),
         {:ok, w} <- Widgets.get(hd(args ++ [""])),
         {:ok, p} <- panel_of(w["name"], panel) do
      case {verb, args} do
        {"size", [_, size]} ->
          with {:ok, panel} <- Panel.put(p["id"], %{"sizes" => %{w["name"] => size}}),
               do: {:ok, "#{w["name"]} is #{panel["sizes"][w["name"]]} on #{p["name"]}."}

        {"hide", [_]} ->
          with {:ok, _} <- Panel.hide(p["id"], w["name"], true),
               do: {:ok, "#{w["name"]} is off #{p["name"]}. Put it back: whittle-assistant widget show #{w["name"]}"}

        {"show", [_]} ->
          with {:ok, _} <- Panel.hide(p["id"], w["name"], false), do: {:ok, "#{w["name"]} is on #{p["name"]}."}

        _ ->
          {:error, "Try: whittle-assistant widget #{verb} NAME#{if verb == "size", do: " COLUMNSxROWS"}"}
      end
    end
  end

  defp micro(["every", name, seconds]) do
    with {:ok, app} <- Widgets.put_every(name, seconds),
         do: {:ok, "#{app["name"]} runs again #{WhittleAssistant.Design.every(app["every"])}."}
  end

  defp micro(["every" | _]), do: {:error, "Try: whittle-assistant widget every NAME SECONDS"}

  defp micro(["position", name, at | rest]) do
    with {:ok, panel, []} <- on_panel(rest),
         {:ok, w} <- Widgets.get(name),
         {:ok, p} <- panel_of(w["name"], panel),
         at =
           if(at in ["first", "last"],
             do: at,
             else:
               case Integer.parse(at) do
                 {n, ""} -> n
                 _ -> at
               end
           ),
         {:ok, _} <- Panel.position(p["id"], w["name"], at) do
      {:ok, "#{w["name"]} is #{if is_integer(at), do: "number #{at}", else: at} on #{p["name"]}."}
    else
      {:ok, _, _} -> {:error, "Try: whittle-assistant widget position NAME first|last|NUMBER"}
      error -> error
    end
  end

  defp micro(["move", name, id]) do
    with {:ok, w} <- Widgets.get(name), {:ok, p} <- Panel.place(w["name"], id), do: {:ok, "#{w["name"]} is on #{p["name"]} now."}
  end

  defp micro(["remove", name]), do: with({:ok, w} <- Widgets.remove(name), do: {:ok, "Removed #{w["name"]}."})

  defp micro(["open", name]), do: with({:ok, w} <- Widgets.get(name), do: open("/w/#{w["name"]}", true))

  # Serving was a micro app command before the assistant.
  defp micro(["serve" | rest]), do: run(["serve" | rest])

  defp micro(_), do: {:error, "Try: whittle-assistant widget help"}

  defp on_panel(args) do
    case OptionParser.parse(args, strict: [panel: :string]) do
      {opts, rest, []} -> {:ok, opts[:panel], rest}
      _ -> {:error, "Only --panel ID goes with that."}
    end
  end

  # The panel a widget is on: the one named, which it must be on, or the first it's on.
  defp panel_of(name, nil), do: Panel.get(Panel.of(name))

  defp panel_of(name, id) do
    with {:ok, p} <- Panel.get(id) do
      if name in p["widgets"], do: {:ok, p}, else: {:error, "#{name} isn't on #{p["name"]}."}
    end
  end

  defp listed([]), do: ~s(No widgets yet. Make one: whittle-assistant widget make "which docker containers are running")

  defp listed(widgets) do
    widgets
    |> Enum.chunk_by(& &1["panel"])
    |> Enum.map_join("\n\n", fn [first | _] = ws ->
      "#{first["panel_name"]} (#{first["panel"]})\n" <>
        Enum.map_join(ws, "\n", fn w ->
          "  #{String.pad_trailing(w["name"], 26)} #{w["block"]}, asks #{w["model"]}, #{if w["hidden"], do: "hidden", else: w["size"]}: #{w["title"]}"
        end)
    end)
  end

  defp panels do
    Enum.map_join(Panel.list(), "\n", fn p ->
      "#{String.pad_trailing(p["id"], 24)} #{p["name"]}, #{p["count"]} #{if p["count"] == 1, do: "widget", else: "widgets"}"
    end) <> "\n\nAdd one: whittle-assistant panel add \"Work\""
  end

  # The app, when it's installed and the whole assistant is wanted; otherwise the browser.
  defp open(path, browser) do
    case if(browser, do: :browser, else: System.cmd("/usr/bin/open", ["-a", @app], stderr_to_stdout: true)) do
      {_, 0} ->
        {:ok, "Opened #{@app}."}

      _ ->
        url = "http://127.0.0.1:#{Server.port()}#{path}"

        if Server.serving?() do
          browse(url)
          {:ok, "Opened #{url}"}
        else
          serve(Server.port(), 60, url)
        end
    end
  end

  @doc "What's said when a port can't be served on. The installed command's sandbox allows one port (ampoule.toml)."
  def unserved(port, :eaddrinuse), do: "Something else is using port #{port}. Stop it, then try again. To see what it is: lsof -i :#{port}"

  def unserved(port, why) do
    if port == Server.port(),
      do: "This Mac didn't allow serving on port #{port} (#{why}).",
      else: "whittle-assistant can't serve on port #{port} (#{why}). Once installed it only serves on #{Server.port()}: leave out --port."
  end

  defp serve(port, idle, url) do
    {:ok, _} = Application.ensure_all_started(:bandit)

    case Server.start(port, if(idle > 0, do: idle)) do
      {:ok, _} ->
        IO.puts(
          "Serving the assistant at http://127.0.0.1:#{port}#{if idle > 0, do: ", until #{idle} minutes pass unused"}. Ctrl-C stops it."
        )

        if url, do: browse(url)
        Process.sleep(:infinity)

      {:error, why} ->
        {:error, unserved(port, why)}
    end
  end

  # A tree of components from a file, or from stdin with -.
  defp tree(file) do
    read = if file == "-", do: {:ok, IO.read(:stdio, :eof)}, else: File.read(file)

    with {:ok, body} when is_binary(body) <- read, {:ok, tree} <- JSON.decode(body) do
      {:ok, tree}
    else
      {:error, %JSON.DecodeError{}} -> {:error, "#{file} isn't JSON."}
      {:error, reason} when is_atom(reason) -> {:error, "Couldn't read #{file}: #{:file.format_error(reason)}"}
      _ -> {:error, "Couldn't read #{file}."}
    end
  end

  defp routed(%{"described" => d, "request" => r}) when is_binary(d), do: " with \"#{r}\", as the large model put it"
  defp routed(_), do: ""

  defp note(%{"note" => note, "name" => name}) when is_binary(note),
    do: "\nIt can't run yet. #{note}\nThen design it from real data: whittle-assistant widget design #{name}"

  defp note(_), do: ""

  defp designed(%{"designed" => about}), do: " Its page shows #{about}."
  defp designed(_), do: ""

  defp looks(%{"block" => "board", "every" => every}), do: "a board that runs every #{every} seconds"
  defp looks(%{"block" => "ask"}), do: "a field to type in"
  defp looks(%{"block" => "paste"}), do: "a box to paste text in"

  defp browse(url), do: System.cmd("/usr/bin/open", [url], stderr_to_stdout: true)
end
