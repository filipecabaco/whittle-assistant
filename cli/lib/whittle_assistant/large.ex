defmodule WhittleAssistant.Large do
  @moduledoc """
  Whittle's large model, through `whittle acp`, one of Whittle's public
  interfaces. Each call starts `whittle acp`, opens a session in a folder of its
  own with no files in it, or in a project's, sends one prompt with `/large`, and closes it. ACP
  stops when its input ends, so nothing is left running.

  The large model is lent a terminal, so it can look things up and use
  Whittle's small models. Whittle asks before anything changes or goes online,
  and each of those runs only if it's on the list (`WhittleAssistant.Allow`)
  or the person says so (`approve:`). With no one to ask, only the list counts.

  Whittle starts the large model's engine when it's wanted and stops it after an
  hour unused. The first answer can take a while, and a model on this Mac can
  think for many minutes, so an answer has no time limit: it ends when Whittle
  replies or stops. Only opening the session has one.

  Tests swap it for a fake with `config :whittle_assistant, :large`.
  """

  alias WhittleAssistant.{Allow, Lent, Terminal, Whittle}

  # How long Whittle has to open a session, which asks no model.
  @opening 300_000

  # Whittle reads what's asked up to 4,000 characters, and all of what comes before it, so a longer prompt goes before.
  @whole 3_500

  @doc """
  The large model's answer to `prompt`: `{:ok, text}` or `{:error, why}`.
  `approve:` puts what isn't on the list to the person: given
  `%{"title", "command", "detail"}`, it answers `:once`, `:always` or `:no`.
  With a `"tool"`, one of an MCP server's that auto mode asks about, also `:chat`.
  `ran:` is told, the same way, what Whittle's auto mode did without asking.
  Without `approve:` nobody is there, so auto mode isn't used.
  `follow:` looks at the answer: given it, what the commands printed and
  whether it's the last chance, it gives `{:ask, prompt}` to ask once more in
  the same session, `{:done, text}` to answer with that instead, or nil.
  `{:ask, prompt, picture: png, follow: next}` also shows a picture, and has
  `next` look at the answer. `again:` is how many times it may ask more: 1
  unless said. `picture:` is a PNG, as base64, that goes with the prompt: only
  for one that sees (`sees?/0`).
  `whole: true` is for an answer that's no use without its end, such as JSON: one
  that's cut off is asked for again, shorter, and is an error the last time.
  `words:` is what the person said, on its own after the prompt, so Whittle can
  tell what's asked and calls the session that. `files:` are ACP content blocks
  (`WhittleAssistant.Files.blocks/1`), which come after it: a picture whose
  words are all that's wanted is read with no model.
  `saw:` is given each command once it has run: `%{"command", "output",
  "truncated", "exit", "why"}`, where `why` is what auto mode asked first for.
  `folder:` is where it works, rather than an empty folder of its own, `folders:`
  others it can use, and `effort:` what its memories are about: nothing in
  particular, unless said. `kept:` is told what it saved to Whittle's memory:
  `%{"memory", "detail", "title"}`, the memory's id and words.
  `skills: true` has Whittle choose the skill that suits `words`, if any does, for
  the model to read first, and gives it the person's MCP servers.
  `named:` is what the words start with instead of `/large `, such as `/NAME ` for a skill
  they asked for by name.
  `lend:` is an MCP server of the assistant's own for this chat (`WhittleAssistant.Lent.server/4`).
  `pictured:` is given each picture a tool gave back, such as a browser's screenshot:
  the step's title and the picture's bytes.
  `opened:` is given the session's id once it's open, which `whittle stats
  session` knows it by.
  `system:` is how to answer, kept apart from what's said, so a session that's opened
  again doesn't have it once for each question. A Whittle that takes none has it first in the prompt.
  `resume: %{session: id, prompt: text, files: blocks}` opens that session again, with all that
  was said and done in it, and sends that prompt and those files instead. If it's gone, or Whittle
  can't, a new one has `prompt` and `files:`.
  """
  def ask(prompt, opts \\ []), do: impl().(:ask, {prompt, opts})

  @doc """
  The skills a message can name after a `/`, in the folders `opts` has (`folder:`,
  `folders:`): `[%{name, about, kind}]`, where `kind` is `"skill"`. Asks no model.
  """
  def commands(opts \\ []), do: impl().(:commands, opts)

  @doc """
  Whether the large model Whittle uses by default sees images. ACP can't say: a
  Whittle that reads the words in a picture itself takes one either way.
  """
  def sees?, do: impl().(:sees, nil) == {:ok, true}

  # Tests swap these for a fake: a function of (:ask, {prompt, opts}), (:commands, opts) and (:sees, nil).
  defp impl, do: Application.get_env(:whittle_assistant, :large, &real/2)

  defp real(:ask, {prompt, opts}) do
    case session({prompt, opts}) do
      {:ok, %{text: ""}} -> {:error, "The large model didn't answer."}
      {:ok, %{text: text}} -> {:ok, String.trim(text)}
      error -> error
    end
  end

  defp real(:commands, opts) do
    case session({:commands, Keyword.take(opts, [:folder, :folders])}) do
      {:ok, %{skills: found}} -> {:ok, found || []}
      error -> error
    end
  end

  defp real(:sees, nil) do
    with {:ok, %{"models" => models}} when is_list(models) <- Whittle.run(["large", "--json"]) do
      {:ok, Enum.any?(models, &(&1["default"] == true and to_string(&1["what"]) =~ "sees images"))}
    end
  end

  # A session starts with nothing said, and what `ask/2` was given to follow it with.
  defp fresh(folder, opts) do
    followed = Map.new([:approve, :ran, :saw, :kept, :pictured], &{&1, opts[&1]})

    Map.merge(followed, %{
      skills: nil,
      pictures: false,
      text: "",
      folder: folder,
      titles: %{},
      saving: %{},
      risky: %{},
      terminals: %{}
    })
  end

  defp launched(bin, folder) do
    Port.open({:spawn_executable, bin}, [
      :binary,
      :exit_status,
      :use_stdio,
      args: ["acp"],
      cd: folder,
      env: [{~c"PWD", String.to_charlist(folder)}]
    ])
  end

  # One session: initialize, open it, maybe send the prompt, then close.
  defp session(what) do
    with bin when is_binary(bin) <- Whittle.program() || {:error, "Whittle isn't installed."} do
      opts = with {_, opts} <- what, do: opts, else: (_ -> [])
      own = Path.join(WhittleAssistant.home(), "large")
      File.mkdir_p!(own)
      folder = opts[:folder] || own
      Process.delete({__MODULE__, :buffer})
      Process.delete({__MODULE__, :partial})

      port = launched(bin, folder)
      deadline = System.monotonic_time(:millisecond) + opening()
      state = fresh(folder, opts)

      try do
        send_msg(port, 1, "initialize", %{"protocolVersion" => 1, "clientCapabilities" => %{"terminal" => true}})

        with {:ok, said, state} <- await(port, 1, deadline, state),
             state = %{state | pictures: get_in(said, ["agentCapabilities", "promptCapabilities", "image"]) == true},
             {:ok, id, what, state} <- opened(port, folder, what, said["agentCapabilities"] || %{}, deadline, state) do
          case what do
            # Skills are looked for once it's open, and all of them are listed again then.
            {:commands, _} ->
              {:ok, wait_skills(port, state, deadline)}

            {prompt, opts} ->
              if opts[:opened], do: opts[:opened].(id)
              turn(port, id, 3, prompt, opts, state)
          end
        else
          {:error, _} = error -> error
          _ -> {:error, "Whittle's ACP didn't open a session."}
        end
      after
        shut(port)
      end
    end
  end

  # The session it was asked to go on with, or else a new one: `{:ok, id, what's sent there, state}`.
  defp opened(port, folder, {prompt, opts}, can, deadline, state) when prompt != :commands do
    system? = is_map_key(can["sessionCapabilities"] || %{}, "systemPrompt")
    first = &if(opts[:system] && !system?, do: String.trim_trailing(opts[:system]) <> "\n\n" <> &1, else: &1)
    params = new(folder, opts)

    params =
      if opts[:system] && system?,
        do: Map.put(params, "systemPrompt", %{"mode" => "append", "content" => [%{"type" => "text", "text" => opts[:system]}]}),
        else: params

    case if(can["loadSession"] == true, do: resumed(port, opts[:resume], params, deadline, state), else: :new) do
      {:ok, id, state} ->
        {:ok, id, {first.(opts[:resume].prompt), Keyword.put(opts, :files, opts[:resume][:files])}, state}

      :new ->
        with {:ok, id, state} <- started(port, params, deadline, state), do: {:ok, id, {first.(prompt), opts}, state}

      error ->
        error
    end
  end

  defp opened(port, folder, {:commands, opts} = what, _, deadline, state),
    do: with({:ok, id, state} <- started(port, new(folder, opts), deadline, state), do: {:ok, id, what, state})

  defp started(port, params, deadline, state) do
    send_msg(port, 2, "session/new", params)

    with {:ok, said, state} <- await(port, 2, deadline, state) do
      case said do
        %{"sessionId" => id} -> {:ok, id, state}
        _ -> {:error, "Whittle's ACP didn't open a session."}
      end
    end
  end

  # Whittle says all of a session again as it opens it. The chat has shown that already, so nothing's told of it.
  defp resumed(port, %{session: id}, params, deadline, state) when is_binary(id) do
    quiet = Map.merge(state, %{approve: nil, ran: nil, saw: nil, kept: nil, pictured: nil})
    send_msg(port, 2, "session/load", Map.put(params, "sessionId", id))

    case await(port, 2, deadline, quiet) do
      {:ok, _, heard} -> {:ok, id, %{state | skills: heard.skills}}
      # Gone, or not one Whittle can open. Any other error is Whittle's own, and a new session would have it too.
      {:error, "Whittle said: " <> _} -> :new
      error -> error
    end
  end

  defp resumed(_, _, _, _, _), do: :new

  defp opening, do: Application.get_env(:whittle_assistant, :opening, @opening)

  # One prompt, and more if `follow` wants them. Each takes as long as it takes.
  defp turn(port, session, request, prompt, opts, state) do
    picture = if png = opts[:picture], do: [%{"type" => "image", "mimeType" => "image/png", "data" => png}], else: []
    send_msg(port, request, "session/prompt", %{"sessionId" => session, "prompt" => said(prompt, opts, state) ++ picture})

    with {:ok, ended, state} <- await(port, request, :infinity, state) do
      last? = request - 3 >= Keyword.get(opts, :again, 1)
      # It wrote the most it can at once, so the end is missing.
      cut? = opts[:whole] == true and ended["stopReason"] == "max_tokens"
      follow = opts[:follow]

      again = fn prompt, more ->
        turn(port, session, request + 1, prompt, Keyword.merge(Keyword.drop(opts, [:picture, :files, :words]), more), %{state | text: ""})
      end

      case if(cut?, do: :cut, else: follow && follow.(state.text, printed(state.terminals), last?)) do
        :cut when last? -> {:error, "Its answer was too long, so the end was cut off."}
        :cut -> again.("Your answer was too long, and its end was cut off, so none of it was used. Give all of it again, shorter.", [])
        {:ask, prompt} when not last? -> again.(prompt, [])
        {:ask, prompt, more} when not last? -> again.(prompt, more)
        {:done, text} -> {:ok, %{state | text: text}}
        _ -> {:ok, state}
      end
    end
  end

  # What's sent. The person's words come last, on their own: Whittle goes by them, and lists the session by them.
  # It's said where they start: after a page of how to answer, "Remember: …" read as more of that.
  defp said(prompt, opts, state) do
    text = &%{"type" => "text", "text" => &1}
    to = opts[:named] || "/large "
    before = if opts[:words], do: String.trim_trailing(prompt) <> "\n\nWhat they say now, to answer or act on:", else: prompt
    # With nothing before them, as in a chat that goes on, the words are all there is.
    alone? = String.trim(prompt) == ""

    case opts[:files] do
      files when files in [nil, []] ->
        cond do
          opts[:words] && alone? -> [text.(to <> opts[:words])]
          opts[:words] -> [text.(before), text.(to <> opts[:words])]
          String.length(prompt) > @whole -> [text.(prompt), text.("/large Do what's asked above.")]
          true -> [text.("/large " <> prompt)]
        end

      files ->
        # Whittle takes a picture to the right place itself. Anything else is for the large model.
        picture? = state.pictures and Enum.any?(files, &(&1["type"] == "image"))
        [text.(before), text.(if(picture? and opts[:named] == nil, do: opts[:words], else: to <> opts[:words])) | files]
    end
  end

  # What the model's commands that worked printed, in the order they ran. Whittle reads files
  # and pages in the same terminal, and those aren't: a file comes as base64.
  defp printed(terminals) do
    terminals
    |> Enum.sort_by(fn {"term-" <> n, _} -> String.to_integer(n) end)
    |> Enum.flat_map(fn {_, ran} -> if ran["asked"] && ran["exit"]["exitCode"] == 0, do: [ran["output"]], else: [] end)
  end

  defp send_msg(port, id, method, params) do
    write(port, %{"id" => id, "method" => method, "params" => params})
  end

  # Whittle may be gone by the time it's written to or closed, and a port that is raises.
  # What it had said still counts, and `await/4` finds that it ended.
  defp write(port, message) do
    Port.command(port, JSON.encode!(Map.put(message, "jsonrpc", "2.0")) <> "\n")
    :ok
  rescue
    ArgumentError -> :ok
  end

  defp shut(port) do
    Port.close(port)
  rescue
    ArgumentError -> true
  end

  # Reads messages until the reply to `id`, keeping what the session says on the way.
  defp await(port, id, deadline, state) do
    case next(port, deadline) do
      {:ok, %{"id" => ^id, "result" => result}} ->
        {:ok, result, state}

      {:ok, %{"id" => ^id, "error" => error}} ->
        {:error, "Whittle said: #{error["message"] || inspect(error)}"}

      {:ok, msg} ->
        await(port, id, deadline, handle(port, msg, state))

      error ->
        error
    end
  end

  # Until the skills are listed, which is nil before that.
  defp wait_skills(port, %{skills: nil} = state, deadline) do
    case next(port, min(deadline, System.monotonic_time(:millisecond) + 5_000)) do
      {:ok, msg} -> wait_skills(port, handle(port, msg, state), deadline)
      _ -> state
    end
  end

  defp wait_skills(_, state, _), do: state

  defp handle(_port, %{"method" => "session/update", "params" => %{"update" => update}}, state) do
    state = pictures(update, state)

    case update do
      %{"sessionUpdate" => "agent_message_chunk", "content" => %{"type" => "text", "text" => text}} ->
        %{state | text: state.text <> text}

      %{"availableCommands" => commands} when is_list(commands) ->
        # Whittle lists them again once it has looked for skills, and says so until then.
        if get_in(update, ["_meta", "whittle", "finding"]) == true do
          state
        else
          skills =
            for %{"_meta" => %{"whittle" => %{"kind" => "skill"}}} = c <- commands,
                do: %{name: c["name"], about: c["description"], kind: "skill"}

          %{state | skills: skills}
        end

      # In auto mode, what would have asked and didn't.
      %{"_meta" => %{"whittle" => %{"auto" => true}}} = tool ->
        case saving(tool) do
          nil ->
            # What the assistant's own tools change, the chat shows itself.
            if state.ran && !own?(tool), do: state.ran.(shown(tool))
            state

          saving ->
            put_in(state.saving[tool["toolCallId"]], saving)
        end

      %{"toolCallId" => id, "status" => "completed", "content" => content} when is_map_key(state.saving, id) ->
        {saving, state} = pop_in(state.saving[id])

        with [_, n] <- Regex.run(~r/\ARemembered, as (\d+)\./, said_in(content)),
             do: state.kept && state.kept.(Map.put(saving, "memory", String.to_integer(n)))

        state

      _ ->
        state
    end
  end

  # What Whittle asks of its client: a yes or no, or its terminal. The rest isn't offered.
  defp handle(port, %{"id" => id, "method" => "session/request_permission", "params" => params}, state) do
    outcome = permission(params["toolCall"] || %{}, params["options"] || [], state.approve)
    reply(port, id, %{"outcome" => outcome})
    tool = params["toolCall"] || %{}
    state = if saving = saving(tool), do: put_in(state.saving[tool["toolCallId"]], saving), else: state
    %{"command" => command, "why" => why} = shown(tool)
    if command && why, do: put_in(state.risky[command], why), else: state
  end

  defp handle(port, %{"id" => id, "method" => "terminal/create", "params" => p}, state) do
    terminal = "term-#{map_size(state.terminals) + 1}"
    ran = Terminal.run(p["command"], p["args"] || [], state.folder, p["outputByteLimit"])
    reply(port, id, %{"terminalId" => terminal})
    command = with ["-c", command] <- p["args"], do: command, else: (_ -> nil)
    if state.saw && command, do: state.saw.(Map.merge(ran, %{"command" => command, "why" => state.risky[command]}))
    put_in(state.terminals[terminal], Map.put(ran, "asked", command != nil))
  end

  defp handle(port, %{"id" => id, "method" => "terminal/" <> what, "params" => p}, state) do
    ran = state.terminals[p["terminalId"]] || %{"output" => "", "truncated" => false, "exit" => %{"exitCode" => 1}}

    result =
      case what do
        "wait_for_exit" -> ran["exit"]
        "output" -> %{"output" => ran["output"], "truncated" => ran["truncated"], "exitStatus" => ran["exit"]}
        _ -> %{}
      end

    reply(port, id, result)
    state
  end

  defp handle(port, %{"id" => id, "method" => _}, state) do
    write(port, %{"id" => id, "error" => %{"code" => -32601, "message" => "Not offered."}})
    state
  end

  defp handle(_, _, state), do: state

  # A step says its title as it starts, and what it gave once it's done.
  defp pictures(%{"toolCallId" => id, "title" => title}, state) when is_binary(title), do: put_in(state.titles[id], title)

  defp pictures(%{"toolCallId" => id, "content" => content}, %{pictured: pictured} = state) when is_function(pictured, 2) do
    for %{"content" => %{"type" => "image", "data" => data}} <- List.wrap(content), {:ok, bytes} <- [Base.decode64(to_string(data))] do
      pictured.(state.titles[id] || "A picture", bytes)
    end

    state
  end

  defp pictures(_, state), do: state

  defp reply(port, id, result), do: write(port, %{"id" => id, "result" => result})

  @doc false
  # The answer to a permission request. Whittle is only ever told "once": what's
  # always allowed is the assistant's list, so one yes never covers other commands.
  def permission(tool, options, approve) do
    ids = Enum.map(options, & &1["optionId"])

    cond do
      # A question with answers of its own, not a yes or no: left unanswered.
      "allow_once" not in ids -> %{"outcome" => "cancelled"}
      agreed?(tool, options, approve) -> %{"outcome" => "selected", "optionId" => "allow_once"}
      true -> %{"outcome" => "selected", "optionId" => "reject_once"}
    end
  end

  # With nobody there to say yes, such as a widget that refreshes itself, Whittle's auto mode isn't for it.
  defp new(folder, opts) do
    # The app keeps its own chats, so Whittle needn't list these among the person's.
    # Nor choose a skill, or start the person's MCP servers, for how a widget is to be made, only for what's said in a chat.
    chat? = opts[:skills] == true
    says = %{"effort" => opts[:effort] || "", "listed" => false, "skills" => chat?, "servers" => chat?}
    says = if opts[:approve], do: says, else: Map.put(says, "auto", false)
    also = if opts[:folders] in [nil, []], do: %{}, else: %{"additionalDirectories" => opts[:folders]}
    Map.merge(%{"cwd" => folder, "mcpServers" => List.wrap(opts[:lend]), "_meta" => %{"whittle" => says}}, also)
  end

  # What a tool would save to the memory, or nil for any other. Its text comes after its kind and tags.
  defp saving(%{"title" => title, "content" => content}) when is_binary(title) do
    case Regex.run(~r/\A(?:(Remember)|Change memory \d+)(?: \[[^\]]*\])?: /, title) do
      nil ->
        nil

      match ->
        %{"title" => if(match(match), do: "Remembered", else: "Changed what's remembered"), "detail" => content |> said_in() |> body()}
    end
  end

  defp saving(_), do: nil

  defp match([_, "Remember"]), do: true
  defp match(_), do: false

  defp body(text), do: text |> String.split("\n\n", parts: 2) |> List.last()
  defp said_in(content), do: Enum.map_join(List.wrap(content), "\n", &to_string(get_in(&1, ["content", "text"])))

  defp own?(tool), do: String.starts_with?(to_string(tool["title"]), Lent.name() <> ": ")

  # A change to the project's brief, in words.
  defp brief(text) do
    with [_, json] <- Regex.run(~r/```json\n(.*?)\n```/s, text), {:ok, %{"new" => new} = change} <- JSON.decode(json) do
      case change["old"] do
        old when old in [nil, ""] -> "Add:\n#{new}"
        old when new == "" -> "Take out:\n#{old}"
        old -> "Replace:\n#{old}\n\nWith:\n#{new}"
      end
    else
      _ -> text
    end
  end

  # What a tool would do: its command, or else what it says of itself, and why auto mode asks first, if it does.
  defp shown(tool) do
    text = Enum.map_join(List.wrap(tool["content"]), "\n", &to_string(get_in(&1, ["content", "text"]) || diff(&1)))

    command =
      with "execute" <- tool["kind"],
           [_, command] <- Regex.run(~r/```[a-z]*\n(.*)\n```/s, text) do
        command
      else
        _ -> nil
      end

    why = get_in(tool, ["_meta", "whittle", "why"])
    shown = %{"title" => tool["title"], "command" => command, "detail" => if(!command, do: text), "why" => why}
    shown = if own?(tool), do: %{shown | "title" => "Change this project's brief", "detail" => brief(text)}, else: shown

    # Which of an MCP server's tools it is, which can be allowed for a chat.
    name = get_in(tool, ["_meta", "whittle", "tool"])
    shown = if name && why && !own?(tool), do: Map.put(shown, "tool", name), else: shown

    # The saved tokens it's given, by name.
    case get_in(tool, ["_meta", "whittle", "secrets"]) do
      [_ | _] = names -> Map.put(shown, "secrets", names)
      _ -> shown
    end
  end

  defp agreed?(tool, options, approve) do
    shown = shown(tool)
    always = Enum.find_value(options, &(&1["optionId"] == "allow_always" && &1["name"]))
    # A command allowed before isn't allowed a token: that's its own entry, by Whittle's name for it.
    entry = if is_map_key(shown, "secrets"), do: always, else: shown["command"] || always

    cond do
      allowed?(shown, entry) -> true
      approve == nil -> false
      true -> answered?(approve.(shown), entry, each_time?(shown))
    end
  end

  # Something the token isn't for is asked each time.
  defp each_time?(shown), do: is_map_key(shown, "secrets") and shown["why"] != nil

  # What was allowed for good before.
  defp allowed?(%{"secrets" => _} = shown, entry), do: not each_time?(shown) and entry in Allow.list()
  defp allowed?(%{"command" => nil}, entry), do: entry in Allow.list()
  # What could lose something is only allowed word for word: more words after it could be more to lose.
  defp allowed?(%{"command" => command, "why" => why}, _) when why != nil, do: command in Allow.list()
  defp allowed?(%{"command" => command}, _), do: Allow.allowed?(command)

  defp answered?(:no, _, _), do: false
  defp answered?(:always, entry, false) when entry != nil, do: match?({:ok, _}, Allow.add(entry))
  defp answered?(said, _, _) when said in [:once, :always, :chat], do: true

  # A file's change, as the person is shown it.
  defp diff(%{"type" => "diff", "path" => path, "newText" => new}), do: "#{path}:\n#{new}"
  defp diff(_), do: ""

  # The next message, one JSON object per line, by `deadline`, or whenever it comes (`:infinity`).
  defp next(port, deadline) do
    case Process.get({__MODULE__, :buffer}, []) do
      [msg | rest] ->
        Process.put({__MODULE__, :buffer}, rest)
        {:ok, msg}

      [] ->
        wait = if deadline == :infinity, do: :infinity, else: max(deadline - System.monotonic_time(:millisecond), 0)

        receive do
          {^port, {:data, data}} ->
            Process.put({__MODULE__, :buffer}, lines(data))
            next(port, deadline)

          {^port, {:exit_status, _}} ->
            {:error, "Whittle's ACP stopped."}
        after
          wait -> {:error, "Whittle took longer than #{div(opening(), 60_000)} minutes to open a session, so it was stopped."}
        end
    end
  end

  # Data comes in pieces; a line is whole once its newline has come.
  defp lines(data) do
    pending = Process.get({__MODULE__, :partial}, "") <> data
    parts = String.split(pending, "\n")
    {whole, [rest]} = Enum.split(parts, -1)
    Process.put({__MODULE__, :partial}, rest)

    for line <- whole, line != "", {:ok, msg} <- [JSON.decode(line)], do: msg
  end
end
