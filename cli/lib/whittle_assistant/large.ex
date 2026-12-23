defmodule WhittleAssistant.Large do
  @moduledoc """
  Whittle's large model, through `whittle acp`, one of Whittle's public
  interfaces. Each call starts `whittle acp`, opens a session in a folder of its
  own with no files in it, sends one prompt with `/large`, and closes it. ACP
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

  alias WhittleAssistant.{Allow, Terminal, Whittle}

  # How long Whittle has to open a session, which asks no model.
  @opening 300_000

  @doc """
  The large model's answer to `prompt`: `{:ok, text}` or `{:error, why}`.
  `approve:` puts what isn't on the list to the person: given
  `%{"title", "command", "detail"}`, it answers `:once`, `:always` or `:no`.
  `follow:` looks at the answer: given it, what the commands printed and
  whether it's the last chance, it gives `{:ask, prompt}` to ask once more in
  the same session, `{:done, text}` to answer with that instead, or nil.
  """
  def ask(prompt, opts \\ []), do: impl().(:ask, {prompt, opts})

  @doc """
  The small models a request could go to, as ACP lists them: `[%{name, about, hint}]`,
  where `hint` is a request it takes. Asks no model.
  """
  def models, do: impl().(:models, nil)

  # Tests swap these for a fake: a function of (:ask, {prompt, opts}) and (:models, nil).
  defp impl, do: Application.get_env(:whittle_assistant, :large, &real/2)

  defp real(:ask, {prompt, opts}) do
    case session(prompt, opts[:approve], opts[:follow]) do
      {:ok, %{text: ""}} -> {:error, "The large model didn't answer."}
      {:ok, %{text: text}} -> {:ok, String.trim(text)}
      error -> error
    end
  end

  defp real(:models, nil) do
    case session(nil, nil, nil) do
      {:ok, %{models: models}} -> {:ok, models}
      error -> error
    end
  end

  # One session: initialize, open it, maybe send the prompt, then close.
  defp session(prompt, approve, follow) do
    with bin when is_binary(bin) <- Whittle.program() || {:error, "Whittle isn't installed."} do
      folder = Path.join(WhittleAssistant.home(), "large")
      File.mkdir_p!(folder)
      Process.delete({__MODULE__, :buffer})
      Process.delete({__MODULE__, :partial})

      port =
        Port.open({:spawn_executable, bin}, [
          :binary,
          :exit_status,
          :use_stdio,
          args: ["acp"],
          cd: folder,
          env: [{~c"PWD", String.to_charlist(folder)}]
        ])

      deadline = System.monotonic_time(:millisecond) + opening()
      state = %{models: [], text: "", folder: folder, approve: approve, terminals: %{}}

      try do
        send_msg(port, 1, "initialize", %{"protocolVersion" => 1, "clientCapabilities" => %{"terminal" => true}})

        with {:ok, _, state} <- await(port, 1, deadline, state),
             :ok <- send_msg(port, 2, "session/new", %{"cwd" => folder, "mcpServers" => []}),
             {:ok, %{"sessionId" => id}, state} <- await(port, 2, deadline, state) do
          if prompt do
            turn(port, id, 3, prompt, follow, state)
          else
            # The models are listed right after the session opens.
            {:ok, wait_models(port, state, deadline)}
          end
        else
          {:error, _} = error -> error
          _ -> {:error, "Whittle's ACP didn't open a session."}
        end
      after
        Port.close(port)
      end
    end
  end

  defp opening, do: Application.get_env(:whittle_assistant, :opening, @opening)

  # One prompt, and one more if `follow` wants it. Each takes as long as it takes.
  defp turn(port, session, request, prompt, follow, state) do
    send_msg(port, request, "session/prompt", %{"sessionId" => session, "prompt" => [%{"type" => "text", "text" => "/large " <> prompt}]})

    with {:ok, _, state} <- await(port, request, :infinity, state) do
      last? = request > 3

      case follow && follow.(state.text, printed(state.terminals), last?) do
        {:ask, again} when not last? -> turn(port, session, request + 1, again, follow, %{state | text: ""})
        {:done, text} -> {:ok, %{state | text: text}}
        _ -> {:ok, state}
      end
    end
  end

  # What the commands that worked printed, in the order they ran.
  defp printed(terminals) do
    terminals
    |> Enum.sort_by(fn {"term-" <> n, _} -> String.to_integer(n) end)
    |> Enum.flat_map(fn {_, ran} -> if ran["exit"]["exitCode"] == 0, do: [ran["output"]], else: [] end)
  end

  defp send_msg(port, id, method, params) do
    Port.command(port, JSON.encode!(%{"jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params}) <> "\n")
    :ok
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

  defp wait_models(port, %{models: []} = state, deadline) do
    case next(port, min(deadline, System.monotonic_time(:millisecond) + 5_000)) do
      {:ok, msg} -> wait_models(port, handle(port, msg, state), deadline)
      _ -> state
    end
  end

  defp wait_models(_, state, _), do: state

  defp handle(_port, %{"method" => "session/update", "params" => %{"update" => update}}, state) do
    case update do
      %{"sessionUpdate" => "agent_message_chunk", "content" => %{"type" => "text", "text" => text}} ->
        %{state | text: state.text <> text}

      %{"availableCommands" => commands} when is_list(commands) ->
        %{state | models: Enum.map(commands, &%{name: &1["name"], about: &1["description"], hint: get_in(&1, ["input", "hint"])})}

      _ ->
        state
    end
  end

  # What Whittle asks of its client: a yes or no, or its terminal. The rest isn't offered.
  defp handle(port, %{"id" => id, "method" => "session/request_permission", "params" => params}, state) do
    outcome = permission(params["toolCall"] || %{}, params["options"] || [], state.approve)
    reply(port, id, %{"outcome" => outcome})
    state
  end

  defp handle(port, %{"id" => id, "method" => "terminal/create", "params" => p}, state) do
    terminal = "term-#{map_size(state.terminals) + 1}"
    ran = Terminal.run(p["command"], p["args"] || [], state.folder, p["outputByteLimit"])
    reply(port, id, %{"terminalId" => terminal})
    put_in(state.terminals[terminal], ran)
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
    Port.command(port, JSON.encode!(%{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => -32601, "message" => "Not offered."}}) <> "\n")
    state
  end

  defp handle(_, _, state), do: state

  defp reply(port, id, result), do: Port.command(port, JSON.encode!(%{"jsonrpc" => "2.0", "id" => id, "result" => result}) <> "\n")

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

  defp agreed?(tool, options, approve) do
    text = Enum.map_join(List.wrap(tool["content"]), "\n", &to_string(get_in(&1, ["content", "text"]) || diff(&1)))

    command =
      with "execute" <- tool["kind"],
           [_, command] <- Regex.run(~r/```[a-z]*\n(.*)\n```/s, text) do
        command
      else
        _ -> nil
      end

    always = Enum.find_value(options, &(&1["optionId"] == "allow_always" && &1["name"]))
    entry = command || always

    cond do
      command && Allow.allowed?(command) ->
        true

      !command && entry && entry in Allow.list() ->
        true

      !approve ->
        false

      true ->
        case approve.(%{"title" => tool["title"], "command" => command, "detail" => if(!command, do: String.slice(text, 0, 4000))}) do
          :once -> true
          :always -> if(entry, do: match?({:ok, _}, Allow.add(entry)), else: true)
          :no -> false
        end
    end
  end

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
