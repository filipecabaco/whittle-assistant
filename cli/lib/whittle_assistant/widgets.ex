defmodule WhittleAssistant.Widgets do
  @moduledoc """
  Widgets: each is a small JSON file that says which Whittle model it asks,
  and which of three tested building blocks shows it.

  - `board`: runs the request it was made from, and again every so often, such
    as "which docker containers are running". For models that run commands.
  - `ask`: a field; what's typed goes to the model, such as a timezone or an
    emoji model.
  - `paste`: a box for text and a question about it, for models that read
    text, such as the leak guard or jq.

  Making one writes no code. Whittle decides which model takes the request
  (`whittle run --why --json`), and the model's kind decides the block. A board
  asks its model once while it's made, and its page is designed from the answer
  (`WhittleAssistant.Design`); `plain: true` keeps the block's own look.
  """

  alias WhittleAssistant.{Feed, Design, Drawn, Kit, Large, Look, Once, Projects, Route, Whittle}

  @blocks ~w(board ask paste answer)
  @name ~r/^[a-z0-9][a-z0-9-]{0,39}$/
  @input 2_000
  @text 200_000

  def blocks, do: @blocks

  @doc "Where widgets are kept: `widgets` in the assistant's folder, or `WHITTLE_WIDGETS_HOME`."
  def home, do: System.get_env("WHITTLE_WIDGETS_HOME") || Path.join(WhittleAssistant.home(), "widgets")

  @doc """
  Makes an app from a request. Options: `:name`, `:as` (a block), `:every`
  (seconds between a board's runs), `:title`, `:view`, a tree of the kit's
  components to show it with, `:look`, how a board's design should draw it
  (`WhittleAssistant.Wishes`), and `:plain`, to keep the block's own look
  rather than design one from a board's first answer.
  """
  def make(request, opts \\ []) do
    request = request |> to_string() |> String.trim()

    with :ok <- given(request),
         {:ok, name} <- name(opts[:name] || unused(slug(request), opts[:unique])),
         :ok <- free(name),
         :ok <- if(opts[:view], do: Kit.check(opts[:view]), else: :ok),
         {:ok, model, asks, note} <- picked(request, opts[:model]),
         {:ok, kind} <- kind(model),
         {:ok, block} <- block(opts[:as], kind) do
      app = %{
        "name" => name,
        "title" => opts[:title] || sentence(request),
        # What the app sends its model; "described" keeps the words it was made from, when they differ.
        "request" => asks,
        "described" => if(asks != request, do: request),
        # What the model said when it was tried, if it can't run yet, such as Linear not being connected.
        "note" => note,
        "model" => model,
        "kind" => kind,
        "block" => block,
        "every" => if(block == "board", do: max(opts[:every] || WhittleAssistant.every(), 5)),
        "made" => Date.to_iso8601(Date.utc_today())
      }

      app = if opts[:answer], do: Map.put(app, "answer", opts[:answer]), else: app
      app = Map.merge(app, of(opts[:project]))

      save(if opts[:view], do: Map.put(app, "view", opts[:view]), else: designed(app, opts[:plain], opts[:look]))
    end
  end

  # Made in a project, it works in that project's folder from then on, also if the project is removed.
  defp of(id) do
    case Projects.get(id) do
      nil -> %{}
      %{"folders" => [folder | _]} -> %{"project" => id, "folder" => folder}
      _ -> %{"project" => id}
    end
  end

  # Where the large model answers for it, as `WhittleAssistant.Large.ask/2` takes it.
  defp place(app) do
    case Projects.place(app["project"]) do
      {:ok, []} -> {:ok, if(app["folder"], do: [folder: app["folder"]], else: [])}
      place -> place
    end
  end

  @doc "Designs a board's page again, from what its model answers now."
  def design(name) do
    with {:ok, app} <- get(name), do: save(designed(Map.drop(app, ~w(designed look)), false, app["look"]))
  end

  @doc """
  Draws a board as `look` (`WhittleAssistant.Wishes`) from what its model
  answers now. An error, and no change, when it isn't a board or its answer
  doesn't have what that look needs.
  """
  def put_look(name, look) do
    with {:ok, app} <- get(name),
         %{"look" => ^look} = app <- designed(Map.drop(app, ~w(designed look)), false, look) do
      save(app)
    else
      %{"title" => title} -> {:error, "What #{title} gets can't be drawn as #{Design.called(look)}."}
      error -> error
    end
  end

  # A board asks once, as its page would, and its page is designed from the
  # answer, with "designed" saying what it shows. Nothing changes: without
  # --yes, Whittle only says what it would do. Otherwise, the block's own look.
  # A look that was asked for is kept as "look" when the answer suits it;
  # otherwise the design is what it would have been.
  defp designed(%{"block" => "board"} = app, plain, look) when plain != true do
    with {:ok, answer} <- run(app),
         {{view, about}, look} <- wanted(app, answer, look) || {Design.board(app, answer), nil} do
      app = Map.merge(app, %{"view" => view, "designed" => about})
      if look, do: Map.put(app, "look", look), else: app
    else
      _ -> Map.put(app, "view", Kit.view(app["block"], app))
    end
  end

  defp designed(app, _, _), do: Map.put(app, "view", Kit.view(app["block"], app))

  defp wanted(_, _, nil), do: nil
  defp wanted(app, answer, look), do: with({_, _} = design <- Design.board(app, answer, look), do: {design, look})

  @doc """
  How often a board runs again, in seconds: 5 at the least, a day at the most.
  Its badge says the new time too.
  """
  def put_every(name, never) when never in [:never, 0, "0"] do
    with {:ok, app} <- get(name) do
      if app["feed"],
        do: keep(Map.put(app, "every", nil)),
        else: {:error, "#{app["title"]} can't stop refreshing. Say how often instead, up to a day."}
    end
  end

  def put_every(name, seconds) do
    with {:ok, app} <- get(name),
         :ok <- repeats(app),
         {:ok, seconds} <- seconds(seconds) do
      if app["feed"],
        do: keep(Map.put(app, "every", seconds)),
        else: save(app |> Map.put("every", seconds) |> Map.update("view", nil, &badged(&1, Design.every(seconds))))
    end
  end

  defp repeats(%{"block" => "board"}), do: :ok
  defp repeats(%{"feed" => %{}}), do: :ok

  defp repeats(%{"block" => "answer"} = app),
    do: {:error, "#{app["title"]} needs a command to repeat first. Ask for one in the chat: @#{app["name"]} every 10 minutes"}

  defp repeats(app), do: {:error, "#{app["title"]} runs when someone asks it, not on its own."}

  @doc false
  # A widget with a command of its own (`WhittleAssistant.Feed`), as changed: its header says how often it runs.
  def keep(%{"feed" => _} = app), do: save(Map.put(app, "view", Kit.view("answer", app)))

  @most 86_400

  @doc false
  def seconds(s) when is_binary(s) do
    case Integer.parse(String.trim(s)) do
      {n, ""} -> seconds(n)
      _ -> seconds(nil)
    end
  end

  def seconds(s) when is_integer(s) and s >= 5 and s <= @most, do: {:ok, s}
  def seconds(_), do: {:error, "How often is a number of seconds, from 5 to #{@most} (a day)."}

  # The "every 30 s" badge in a view, wherever it is, says the new time.
  defp badged(%{"type" => "badge", "props" => %{"text" => text} = props} = node, label) do
    if Design.every?(text), do: %{node | "props" => %{props | "text" => label}}, else: node
  end

  defp badged(%{"children" => kids} = node, label) when is_list(kids), do: %{node | "children" => Enum.map(kids, &badged(&1, label))}
  defp badged(nodes, label) when is_list(nodes), do: Enum.map(nodes, &badged(&1, label))
  defp badged(node, _), do: node

  @doc """
  Gives an app a new look: a tree of the kit's components, checked first. The
  `asked` that led to it joins the widget's history.
  """
  def put_view(name, view, asked \\ nil) do
    with {:ok, app} <- get(name), :ok <- Kit.check(view) do
      if asked, do: note(app["name"], asked)
      # It's no longer the design made for it.
      save(app |> Map.drop(~w(look designed)) |> Map.put("view", view))
    end
  end

  @doc "Gives a widget another title. Its name, which `@name` and the panels use, stays."
  def put_title(name, title) do
    title = title |> to_string() |> String.trim()

    with {:ok, app} <- get(name),
         :ok <- if(title != "" and String.length(title) <= 80, do: :ok, else: {:error, "A title is 1 to 80 characters."}),
         do: save(Map.put(app, "title", title))
  end

  @doc "A large model's answer as a widget keeps it and the page draws it."
  # A widget shows what was drawn; the words stay in the chat, unless there's only words.
  def answer(text, tree), do: %{"status" => "done", "model" => "large", "text" => if(tree == [], do: text, else: ""), "tree" => tree}

  @doc """
  Asks a pinned answer again, with one more thing wanted of it, if `wanted`.
  Everything asked of it since it was made goes with it, so a later wish can
  take an earlier one back. `{:ok, widget, words}` with what was drawn now
  kept. `{:kept, widget, words}` when nothing was drawn, such as
  when a command wasn't allowed: the widget stays as it was. `approve:` is
  `WhittleAssistant.Large.ask/2`'s.
  """
  def ask_again(name, wanted, opts \\ []) do
    with {:ok, app} <- get(name),
         wishes = asked(app["name"]) ++ List.wrap(wanted),
         {:ok, words, tree} <- answered(app, wishes, [change: wanted != nil] ++ opts) do
      if tree == [] do
        {:kept, app, words}
      else
        if wanted, do: note(app["name"], wanted)
        with {:ok, app} <- save(Map.put(app, "answer", answer(words, tree))), do: {:ok, app, words}
      end
    end
  end

  defp answered(app, wanted, opts) do
    also =
      if wanted == [],
        do: "",
        else:
          "\n\nAsked since, oldest first. A later one wins, and may take an earlier one back:\n" <> Enum.map_join(wanted, "\n", &"- #{&1}")

    note = """
    Answer what they say again, with what's true now. This is a widget, and the kit block is all it shows, so end with one. Put \
    every item you found in it, such as a table with a row for each, not a count or what you did to get it. Only if you \
    couldn't get the data, say why in words and give no kit block.\
    """

    # Asked for a change, one that sees is shown it before and after. A refresh is only new data.
    camera = if opts[:change], do: Look.camera(app, opts)
    photo = camera && fn tree -> camera.(app["view"], answer("", tree)) end
    picture = if photo && app["answer"]["tree"] not in [nil, []], do: photo.(app["answer"]["tree"])
    about = also <> shows(app["answer"]) <> Look.before(picture) <> (opts[:with] || "") <> "\n\n" <> note
    prompt = WhittleAssistant.Chat.large_prompt(opts[:history] || [], [], project: app["project"], save: false) <> about
    follow = Look.follow(Drawn.follow(widget: true), photo, &tree/1)

    with {:ok, place} <- place(app),
         {:ok, said} <-
           Large.ask(
             prompt,
             [words: app["request"], picture: picture[:png], again: if(camera, do: 2, else: 1), follow: follow] ++ place ++ opts
           ) do
      {words, tree} = WhittleAssistant.Chat.split(said)
      {:ok, words, List.wrap(tree)}
    end
  end

  defp tree(said) do
    case WhittleAssistant.Chat.split(said) do
      {_, [_ | _] = tree} -> {:ok, tree}
      _ -> {:error, "Nothing was drawn."}
    end
  end

  # So "with this information" has something to mean.
  defp shows(%{"tree" => [_ | _] = tree}), do: "\n\nIt shows now:\n" <> start(JSON.encode!(tree), 4_000)
  defp shows(%{"text" => text}) when is_binary(text) and text != "", do: "\n\nIt says now:\n" <> start(text, 2_000)
  defp shows(_), do: ""

  @doc false
  # The start of a text for a model, which says how much more there was.
  def start(text, most) do
    case String.length(text) - most do
      more when more > 0 -> String.slice(text, 0, most) <> "… (#{more} more characters, not shown here)"
      _ -> text
    end
  end

  @doc "Everything asked of a widget since it was made, oldest first."
  def asked(name) do
    with {:ok, name} <- name(name),
         {:ok, body} <- File.read(history_file(name)),
         {:ok, list} when is_list(list) <- JSON.decode(body) do
      # Once each was kept with the look it replaced.
      Enum.flat_map(list, fn
        %{"asked" => asked} when is_binary(asked) -> [asked]
        asked when is_binary(asked) -> [asked]
        _ -> []
      end)
    else
      _ -> []
    end
  end

  # Beside the widgets, not among them.
  defp history_file(name), do: Path.join([home(), "versions", name <> ".json"])

  @doc false
  def note(name, asked), do: WhittleAssistant.write!(history_file(name), JSON.encode!(asked(name) ++ [asked]))

  def list do
    home()
    |> Path.join("*.json")
    |> Path.wildcard()
    |> Enum.flat_map(fn file -> with {:ok, app} <- read(file), do: [app], else: (_ -> []) end)
    |> Enum.sort_by(& &1["name"])
  end

  def get(name) do
    with {:ok, name} <- name(name),
         {:ok, app} <- read(path(name)),
         do: {:ok, app},
         else: (_ -> {:error, "There's no widget called #{name}. See them all: whittle-assistant widget list"})
  end

  def remove(name) do
    with {:ok, app} <- get(name) do
      File.rm!(path(app["name"]))
      File.rm(history_file(app["name"]))
      WhittleAssistant.Panel.forget(app["name"])
      {:ok, app}
    end
  end

  @doc """
  Runs an app once, with what the page sent: `"input"` (what was typed),
  `"text"` (what was pasted), `"settle"` (what an earlier answer settled, such
  as which container) and `"yes"` (someone agreed to a change).
  """
  def run(app, params \\ %{})

  # One with a command of its own runs that, and asks no model.
  def run(%{"block" => "answer", "feed" => %{}} = app, _), do: Feed.refresh(app)

  # A pinned answer is asked again only when someone says so; what it draws is kept.
  def run(%{"block" => "answer"} = app, _) do
    case ask_again(app["name"], nil) do
      {:ok, app, _} -> {:ok, app["answer"]}
      {:kept, _, words} -> {:error, words}
      error -> error
    end
  end

  # On the large model, the app's request says what it's for, and what was typed or pasted follows.
  # A board asks the request it was made from, or another its tree has a choice of, and no other.
  def run(%{"block" => "board"} = app, %{"input" => input} = params) do
    app = if input in Kit.requests(app["view"]), do: %{app | "request" => input}, else: app
    run(app, Map.delete(params, "input"))
  end

  def run(%{"model" => "large"} = app, params) do
    typed = [params["input"], params["text"]] |> Enum.filter(&(is_binary(&1) and String.trim(&1) != "")) |> Enum.join("\n\n")

    if app["block"] != "board" and typed == "" do
      {:error, "Type something first."}
    else
      prompt = if typed == "", do: app["request"], else: "#{app["request"]}\n\n#{typed}"

      ask = fn ->
        with {:ok, place} <- place(app), {:ok, answer} <- Large.ask(prompt, place), do: {:ok, %{"model" => "large", "answer" => answer}}
      end

      # Only a board asks with nothing typed, the same each time.
      if typed == "", do: Once.run({:large, prompt, app["project"]}, ask), else: ask.()
    end
  end

  def run(app, params) do
    with {:ok, request} <- request(app, params), {:ok, settle} <- settle(params["settle"]) do
      yes = params["yes"] == true
      args = ["run", "--json", "--model", app["model"]] ++ settle ++ if(yes, do: ["--yes"], else: [])
      asked = args ++ ["--", request]

      case app["block"] do
        "paste" -> pasted(args, request, params["text"])
        # A board asks the same each time: while one asks it, another waits for that answer.
        "board" when not yes -> Once.run({:whittle, asked, app["folder"]}, fn -> Whittle.run(asked, folder: app["folder"]) end)
        _ -> Whittle.run(asked, folder: app["folder"])
      end
    end
  end

  # A board always asks what it was made from. The others ask what was typed.
  defp request(%{"block" => "board", "request" => request}, _), do: {:ok, request}
  defp request(%{"block" => "paste", "request" => request}, params), do: typed(params["input"], request)
  defp request(_, params), do: typed(params["input"], nil)

  defp typed(input, default) do
    case String.trim(to_string(input || "")) do
      "" when is_binary(default) -> {:ok, default}
      "" -> {:error, "Type something first."}
      text when byte_size(text) > @input -> {:error, "That's too long. Keep it under #{@input} characters."}
      text -> {:ok, text}
    end
  end

  # Only what a command's answer said, each as --name=VALUE, so nothing in it is taken as another option.
  defp settle(nil), do: {:ok, []}

  defp settle(%{} = given) do
    args =
      for key <- ~w(command target repo), value = given[key], is_binary(value) and value != "", do: "--#{key}=#{value}"

    case given["count"] do
      nil -> {:ok, args}
      n when is_integer(n) and n > 0 -> {:ok, args ++ ["--count", Integer.to_string(n)]}
      _ -> {:error, "That count isn't a number."}
    end
  end

  defp settle(_), do: {:error, "That isn't something Whittle said."}

  # Pasted text goes to Whittle as a file in a folder of its own, which is all it can read.
  defp pasted(args, question, text) do
    text = to_string(text || "")

    cond do
      String.trim(text) == "" ->
        {:error, "Paste some text first."}

      byte_size(text) > @text ->
        {:error, "That's too long. Paste a smaller piece."}

      true ->
        folder = Path.join([home(), "tmp", Base.url_encode64(:crypto.strong_rand_bytes(9))])
        File.mkdir_p!(folder)

        try do
          # Pasted text is often private: only this user can open the folder or the file.
          File.chmod!(folder, 0o700)
          WhittleAssistant.write!(Path.join(folder, "pasted.txt"), text)
          (args ++ ["--file", "pasted.txt", "--", question]) |> Whittle.run(folder: folder) |> noted()
        after
          File.rm_rf(folder)
        end
    end
  end

  # What Whittle says wasn't read, or checked, is shown with the answer: it looks whole without it.
  defp noted({:ok, %{"answer" => answer, "note" => note} = said}) when is_binary(answer) and is_binary(note),
    do: {:ok, %{said | "answer" => "#{answer}\n\n#{note}"}}

  defp noted(said), do: said

  defp given(""), do: {:error, ~s(Say what the widget is for, such as: whittle-assistant widget make "which docker containers are running")}
  defp given(text) when byte_size(text) > @input, do: {:error, "That's too long for a widget. Keep it under #{@input} characters."}
  defp given(_), do: :ok

  defp name(name) do
    if is_binary(name) and name =~ @name,
      do: {:ok, name},
      else: {:error, "A name is lowercase letters, numbers and dashes, such as docker-board."}
  end

  # With unique: true, a name that's taken gets a number: containers-2, containers-3.
  defp unused(slug, true),
    do: Enum.find([slug | for(n <- 2..99, do: "#{String.slice(slug, 0, 36)}-#{n}")], &(not File.exists?(path(&1)))) || slug

  defp unused(slug, _), do: slug

  defp free(name) do
    if File.exists?(path(name)),
      do:
        {:error,
         "There's already a widget called #{name}. Give this one another with --name, or remove that one: whittle-assistant widget remove #{name}"},
      else: :ok
  end

  # What Whittle would do with it, as it would decide for any request: the model,
  # and what to send it. When Whittle's sorting finds no small model, the large
  # model finds one (WhittleAssistant.Route), or the app is built on the large model.
  defp picked(request, model) when is_binary(model), do: {:ok, model, request, nil}

  defp picked(request, nil) do
    case Whittle.run(["run", "--why", "--json", "--", request]) do
      {:ok, %{"model" => model}} when is_binary(model) -> {:ok, model, request, nil}
      {:ok, %{"why" => _}} -> Route.find(request)
      {:ok, _} -> {:error, "Whittle didn't say which model takes that."}
      error -> error
    end
  end

  # The large model is Whittle's, through ACP; it's there if one was added with whittle large add.
  defp kind("large"), do: {:ok, "large"}

  defp kind(model) do
    case Whittle.run(["list", "--json"]) do
      {:ok, models} when is_list(models) ->
        case Enum.find(models, &(&1["name"] == model)) do
          %{"draft" => true} -> {:error, "#{model} is still being built, so it can't answer yet."}
          %{"kind" => kind} -> {:ok, kind}
          _ -> {:error, "There's no model called #{model}. See them all: whittle list"}
        end

      {:ok, _} ->
        {:error, "Whittle didn't list its models."}

      error ->
        error
    end
  end

  defp block(nil, "cli"), do: {:ok, "board"}
  defp block(nil, "tool"), do: {:ok, "paste"}
  defp block(nil, _), do: {:ok, "ask"}
  defp block(as, _) when as in @blocks, do: {:ok, as}
  defp block(as, _), do: {:error, "#{as} isn't a block. It's one of: #{Enum.join(@blocks, ", ")}"}

  @small ~w(a an the my me i is are of for to in on and or that what which show shows tell me please app)

  # A name from the request's first few words that say something.
  defp slug(request) do
    words =
      request
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, " ")
      |> String.split()

    case Enum.reject(words, &(&1 in @small)) do
      [] -> Enum.take(words, 3)
      meaningful -> Enum.take(meaningful, 3)
    end
    |> Enum.join("-")
    |> String.slice(0, 40)
    |> String.trim("-")
    |> case do
      "" -> "app"
      slug -> slug
    end
  end

  defp sentence(request) do
    {first, rest} = String.split_at(request, 1)
    String.slice(String.upcase(first) <> rest, 0, 80)
  end

  defp path(name), do: Path.join(home(), name <> ".json")

  defp read(file) do
    with {:ok, body} <- File.read(file), {:ok, %{"name" => _, "block" => block} = app} when block in @blocks <- JSON.decode(body) do
      # An app made before views, or one whose view was edited by hand into something the kit can't draw, gets its block's.
      case app["view"] && Kit.check(app["view"]) do
        :ok -> {:ok, Map.update!(app, "view", &(&1 |> readings() |> Design.untabbed()))}
        _ -> {:ok, Map.put(app, "view", Kit.view(block, app))}
      end
    else
      _ -> :error
    end
  end

  # A reading shown by its tag alone, from before readings had a main value and a
  # detail: the same stat, with both.
  @old_stat %{"label" => "{{row.title}}", "value" => "{{row.tag}}"}
  @new_stat %{"label" => "{{row.title}}", "value" => "{{row.main}}", "hint" => "{{row.detail}}"}

  defp readings(%{"type" => "stat", "props" => @old_stat} = node), do: %{node | "props" => @new_stat}
  defp readings(%{"children" => children} = node) when is_list(children), do: %{node | "children" => readings(children)}
  defp readings(nodes) when is_list(nodes), do: Enum.map(nodes, &readings/1)
  defp readings(node), do: node

  defp save(app) do
    WhittleAssistant.write!(path(app["name"]), JSON.encode!(app))
    {:ok, app}
  end
end
