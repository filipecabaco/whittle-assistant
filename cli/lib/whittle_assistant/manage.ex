defmodule WhittleAssistant.Manage do
  @moduledoc """
  Looking after Whittle from the page: what it has, how it's doing and what can
  be changed, through Whittle's public commands.

  Only a person on the page changes anything. `plan/1` turns one of the actions
  here into the command it runs and what that does, which the page shows;
  `act/1` runs it once they've said yes. Nothing else is ever run: each action's
  arguments are checked, and the chat and the models have no way in.
  """

  alias WhittleAssistant.{History, Whittle}

  @update "This needs a newer Whittle. Update it: curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh"

  # What each section of the page reads.
  @reads %{
    "overview" => [
      check: ["check", "--json"],
      stats: ["stats", "--json"],
      large: ["large", "--json"],
      sessions: ["stats", "sessions", "--json"]
    ],
    "models" => [models: ["list", "--json"]],
    "large" => [large: ["large", "--json"]],
    "settings" => [settings: ["settings", "--rows", "--json"]],
    "missed" => [retro: ["retro", "--json"], rules: ["rules", "--json"]],
    "memory" => [memory: ["memory", "--json"]]
  }

  @doc """
  A section's data, `{:ok, %{name => value}}`. A part that can't be read is
  `%{"error" => why}`, so the rest of the section still shows. `q` searches
  the shared models, or memory, or is the session to read: its id, or the
  number of one of its requests.
  """
  def read(section, q \\ "")

  def read("shared", q), do: read_all(shared: ["search", "--json" | words(q)])
  def read("memory", q) when q != "", do: read_all(memory: ["memory", "search", "--json" | words(q)])

  # An id is one word that can't be an option.
  def read("session", q) do
    if is_binary(q) and q =~ ~r/\A[A-Za-z0-9][\w.:-]{0,127}\z/,
      do: read_all(session: ["stats", "session", q, "--json"]),
      else: {:error, "There's no session like that."}
  end

  def read(section, _) do
    case @reads[section] do
      nil -> {:error, "There's no such page."}
      commands -> read_all(commands)
    end
  end

  # Words for a search: never an option.
  defp words(q), do: q |> to_string() |> String.slice(0, 200) |> String.split() |> Enum.reject(&String.starts_with?(&1, "-"))

  defp read_all(commands) do
    parts =
      commands
      |> Task.async_stream(fn {name, args} -> {name, json(args)} end, timeout: :infinity)
      |> Map.new(fn {:ok, {name, got}} -> {to_string(name), name |> known(got) |> part()} end)

    {:ok, parts}
  end

  # A Whittle from before sessions takes the word for a model's name, and gives that model's stats.
  defp known(:sessions, {:ok, value}) when not is_list(value), do: {:error, @update}
  defp known(:session, {:ok, value}) when not is_map_key(value, "requests"), do: {:error, @update}
  defp known(:sessions, {:ok, list}), do: {:ok, titled(list)}
  defp known(:session, {:ok, session}), do: {:ok, hd(titled([session]))}
  defp known(_, got), do: got

  # Whittle has the whole prompt the assistant sent it, which starts the same each
  # time. A chat's session is called what the person asked instead.
  defp titled(sessions) do
    asked = if Enum.any?(sessions, &ours?/1), do: History.sessions(), else: %{}

    Enum.map(sessions, fn s ->
      if ours?(s),
        do: Map.merge(s, %{"title" => asked[s["id"]] || "A question from Whittle Assistant", "client" => "Whittle Assistant"}),
        else: s
    end)
  end

  defp ours?(s), do: String.starts_with?(to_string(s["title"]), "You are Whittle Assistant")

  defp part({:ok, value}), do: value
  defp part({:error, why}), do: %{"error" => why}

  defp json(args) do
    with {:ok, out} <- Whittle.text(args) do
      case out |> String.split("\n", trim: true) |> List.last() |> to_string() |> JSON.decode() do
        {:ok, value} when is_map(value) or is_list(value) -> {:ok, value}
        _ -> {:error, @update}
      end
    else
      {:error, why} -> {:error, if(older?(why), do: @update, else: why)}
    end
  end

  # What a Whittle without the command says.
  defp older?(why), do: why =~ ~r/\A(Try:|There's no command|Say which|unknown)/

  @doc """
  What an action would do: `{:ok, %{"title", "says", "command", "danger"}}`,
  and, for adding a model, `"agree"`, naming exactly what was shown.
  """
  def plan(params) do
    with {:ok, plan} <- planned(params["do"], params), do: {:ok, plan |> Map.delete(:args) |> Map.new(fn {k, v} -> {to_string(k), v} end)}
  end

  @doc "Runs an action the person agreed to (`\"yes\": true`): `{:ok, %{\"said\" => text}}`."
  def act(%{"yes" => true} = params) do
    with {:ok, %{args: args}} <- planned(params["do"], params),
         {:ok, out} <- Whittle.text(args) do
      {:ok, %{"said" => String.trim(out)}}
    else
      {:ok, %{terminal: true, command: command}} -> {:error, "That one is done in a terminal: #{command}"}
      {:error, why} -> {:error, why}
    end
  end

  def act(_), do: {:error, "Nothing was changed: it wasn't agreed to."}

  defp step(title, says, args, more \\ []) do
    command = "whittle " <> Enum.map_join(args, " ", &quoted/1)
    {:ok, Map.merge(%{title: title, says: says, command: command, args: args, danger: false}, Map.new(more))}
  end

  defp quoted(arg), do: if(arg =~ ~r/\A[\w.:\/=-]+\z/, do: arg, else: "'" <> String.replace(arg, "'", "'\\''") <> "'")

  # ---- The actions. Each argument is checked: none can be an option or anything else. ----

  defp planned("orchestrator", %{"on" => on}) when is_boolean(on),
    do:
      step("Turn the orchestrator #{on_off(on)}?", "It looks into what Whittle isn't sure of with several small models.", [
        "orchestrator",
        on_off(on)
      ])

  defp planned("auto", %{"on" => true}),
    do:
      step(
        "Turn auto mode on?",
        "Commands and changes go ahead without asking, here and in every app that uses Whittle. It still asks before what could lose something: deleting, writing over a file, dropping data, sudo, reading keys, publishing. What a script does isn't read, so one could do any of those.",
        ["auto", "on"],
        danger: true
      )

  defp planned("auto", %{"on" => false}),
    do: step("Turn auto mode off?", "Whittle asks before each command or change again.", ["auto", "off"])

  defp planned("specialists", %{"on" => on}) when is_boolean(on),
    do:
      step("Turn specialists in whittle serve #{on_off(on)}?", "Whether small models may answer short /v1 requests first.", [
        "serve",
        "specialists",
        on_off(on)
      ])

  defp planned("stats", %{"on" => on}) when is_boolean(on),
    do:
      step("Turn stats #{on_off(on)}?", "Whether Whittle notes each request and which model took it, on this Mac only.", [
        "stats",
        on_off(on)
      ])

  defp planned("stats_keep", p),
    do: number(p, 1..3650, &step("Keep stats for #{&1} days?", "Anything older is dropped.", ["stats", "keep", &1]))

  defp planned("engine_idle", p),
    do:
      number(
        p,
        1..1440,
        &step("Stop idle models after #{&1} minutes?", "A loaded model frees its memory after that long unused.", ["engine", "idle", &1])
      )

  defp planned("large_default", p),
    do: named(p["value"], &step("Use #{&1} as the default large model?", "It takes what no small model does.", ["large", "default", &1]))

  defp planned("large_effort", %{"value" => level} = p) when level in ~w(default none on low medium high xhigh),
    do:
      named(
        p["name"],
        &step("Set #{&1}'s effort to #{level}?", "How much it thinks before it answers. More is slower.", ["large", "effort", &1, level])
      )

  defp planned("websearch", %{"value" => "duckduckgo"}),
    do: step("Search the web with DuckDuckGo?", "What agents' web searches go to.", ["websearch", "duckduckgo"])

  defp planned("websearch", %{"value" => url}) when is_binary(url) do
    if url =~ ~r<\Ahttps?://[A-Za-z0-9.-]+(:\d{1,5})?(/[\w./%~-]*)?\z>,
      do: step("Search the web with your SearXNG?", "Agents' web searches go to #{url}.", ["websearch", url]),
      else: {:error, "Give an address such as https://searx.example"}
  end

  defp planned("stop", _),
    do:
      step(
        "Unload every model?",
        "Stops the model servers and whittle serve, which frees their memory. Each starts again when it's needed.",
        ["stop"]
      )

  # Whittle's own words say what adding it does, and only that version is added.
  defp planned("add", %{"agree" => agree} = p) when is_binary(agree) do
    named(p["name"], fn name ->
      if agree =~ ~r/\A[0-9a-f]{16,128}\z/,
        do: step("Add #{name}?", "Adds what you just read.", ["add", name, "--agree", agree]),
        else: {:error, "Look at it again before adding it."}
    end)
  end

  defp planned("add", p) do
    named(p["name"], fn name ->
      case json(["add", name, "--json"]) do
        {:ok, %{"lab" => true, "about" => about}} ->
          {:ok,
           %{
             title: "Add #{name} in a terminal",
             says: about <> "\n\nIt has a lab, which runs code on this Mac, so it's only added in a terminal.",
             command: "whittle add #{name}",
             terminal: true
           }}

        {:ok, %{"about" => about, "question" => question, "agree" => agree}} ->
          step(question, about, ["add", name], agree: agree)

        {:error, why} ->
          {:error, why}
      end
    end)
  end

  defp planned("remove", p),
    do:
      named(
        p["name"],
        &step("Remove #{&1}?", "Whittle stops using it. You can add it again from the shared models.", ["remove", &1], danger: true)
      )

  defp planned("forget_missed", %{"ids" => [_ | _] = ids}) do
    if Enum.all?(ids, &(is_integer(&1) and &1 > 0)),
      do:
        step(
          "Forget #{length(ids)} missed #{if length(ids) == 1, do: "request", else: "requests"}?",
          "They're dropped from this list for good.",
          ["retro", "forget" | Enum.map(ids, &to_string/1)],
          danger: true
        ),
      else: {:error, "Say which requests."}
  end

  defp planned("remove_rules", p),
    do:
      named(
        p["name"],
        &step("Forget the rules learned for #{&1}?", "whittle rules learn can propose them again.", ["rules", "remove", &1], danger: true)
      )

  defp planned("forget_memory", %{"id" => id}) when is_integer(id) and id > 0,
    do:
      step("Forget memory #{id}?", "Every agent on this Mac shares it, and it can't be brought back.", ["memory", "forget", to_string(id)],
        danger: true
      )

  defp planned(_, _), do: {:error, "That isn't something the page can do."}

  defp named(name, then) do
    if is_binary(name) and name =~ ~r/\A[A-Za-z0-9][\w.-]{0,39}\z/, do: then.(name), else: {:error, "That isn't a model's name."}
  end

  defp number(%{"value" => value}, range, then) do
    case Integer.parse(to_string(value)) do
      {n, ""} -> if n in range, do: then.(to_string(n)), else: {:error, "Give a number from #{range.first} to #{range.last}."}
      _ -> {:error, "Give a number from #{range.first} to #{range.last}."}
    end
  end

  defp number(_, range, _), do: {:error, "Give a number from #{range.first} to #{range.last}."}

  defp on_off(true), do: "on"
  defp on_off(false), do: "off"
end
