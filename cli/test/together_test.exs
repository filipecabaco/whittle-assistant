defmodule WhittleAssistant.TogetherTest do
  @moduledoc """
  The assistant with the real `whittle acp`, and a model server that only
  writes down what reaches it. Each side passes its own tests with the other
  made up, so this is what says they still work together. No model runs.

      WHITTLE_SOURCE=~/whittle mix test --only whittle
  """
  use ExUnit.Case, async: false
  @moduletag :whittle

  alias WhittleAssistant.{Allow, Chat, Files, History, Jobs, Large, Lent, Manage, Projects, Server, Widgets}

  # A large model's server: says what it was sent, and gives the next of `answers`, each `{text, why it stopped}`.
  defmodule Model do
    import Plug.Conn
    def init(opts), do: opts

    def call(%{method: "GET"} = conn, _),
      do: conn |> put_resp_content_type("application/json") |> send_resp(200, ~s({"data":[{"id":"big"}]}))

    def call(conn, {test, answers}) do
      {:ok, body, conn} = read_body(conn, length: 10_000_000)
      send(test, {:model, JSON.decode!(body)})

      {text, why} =
        Agent.get_and_update(answers, fn
          [last] -> {last, [last]}
          [next | rest] -> {next, rest}
        end)

      said = &"data: #{JSON.encode!(%{choices: [%{delta: &1, finish_reason: &2}]})}\n\n"

      # `{:run, command}` is a call of run_command, and `{:call, name, arguments}` of any tool.
      text = with {:run, command} <- text, do: {:call, "run_command", %{command: command}}

      {first, why} =
        case text do
          {:call, name, args} ->
            call = %{
              index: 0,
              id: "c#{System.unique_integer([:positive])}",
              type: "function",
              function: %{name: name, arguments: JSON.encode!(args)}
            }

            {%{tool_calls: [call]}, "tool_calls"}

          _ ->
            {%{content: text}, why}
        end

      conn
      |> put_resp_content_type("text/event-stream")
      |> send_resp(200, said.(first, nil) <> said.(%{}, why) <> "data: [DONE]\n\n")
    end
  end

  @keychain ~S"""
  Application.put_env(:whittle, :secrets_keychain, fn what ->
    at = &Path.join(System.fetch_env!("WHITTLE_HOME"), "keychain-" <> &1)
    case what do
      {:get, n} -> with {:error, _} <- File.read(at.(n)), do: :error
      {:put, n, kept} -> File.write!(at.(n), kept)
      {:delete, n} -> File.rm(at.(n))
    end
  end)
  """

  setup do
    dir = Path.join(System.tmp_dir!(), "whittle-together-#{System.unique_integer([:positive])}")
    bin = Path.join(dir, "bin")
    # The number starts again each run, so an earlier one's may still be there.
    File.rm_rf!(dir)
    File.mkdir_p!(bin)
    source = Path.expand(System.fetch_env!("WHITTLE_SOURCE"))

    # Whittle as it's compiled there, with a home of its own, and a folder in place of the Keychain.
    File.write!(Path.join(bin, "whittle"), """
    #!/bin/sh
    export WHITTLE_HOME='#{dir}/whittle'
    exec elixir -pa '#{source}/_build/dev/lib/*/ebin' -e 'Logger.configure(level: :none); {:ok, _} = Application.ensure_all_started(:whittle)
    #{@keychain}Whittle.CLI.main(System.argv())' -- "$@"
    """)

    File.chmod!(Path.join(bin, "whittle"), 0o755)
    was = Map.new(~w(PATH WHITTLE_ASSISTANT_HOME WHITTLE_WIDGETS_HOME), &{&1, System.get_env(&1)})
    large = Application.get_env(:whittle_assistant, :large)
    System.put_env("PATH", bin <> ":" <> was["PATH"])
    System.put_env("WHITTLE_ASSISTANT_HOME", Path.join(dir, "assistant"))
    System.put_env("WHITTLE_WIDGETS_HOME", Path.join(dir, "widgets"))
    Application.delete_env(:whittle_assistant, :large)

    on_exit(fn ->
      for {key, value} <- was, do: if(value, do: System.put_env(key, value), else: System.delete_env(key))
      Application.put_env(:whittle_assistant, :large, large)
      File.rm_rf(dir)
    end)

    :ok
  end

  defp model(answers) do
    {:ok, answers} = Agent.start_link(fn -> answers end)
    server = start_supervised!({Bandit, plug: {Model, {self(), answers}}, port: 0, ip: :loopback, startup_log: false})
    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    {_, 0} = System.cmd("whittle", ~w(large add big openai big --at http://127.0.0.1:#{port}/v1), stderr_to_stdout: true)
  end

  defp asked do
    assert_receive {:model, %{"messages" => messages}}, 5_000
    List.last(messages)["content"]
  end

  @tree [
    %{
      "type" => "card",
      "props" => %{"title" => "Runs"},
      "children" => [%{"type" => "result"}]
    }
  ]

  test "a skill in a project's folder is listed, and used when it's named" do
    model([{"Done.", "stop"}])
    folder = Path.join(System.fetch_env!("WHITTLE_ASSISTANT_HOME"), "work")
    skill = Path.join(folder, ".claude/skills/our-notes")
    File.mkdir_p!(skill)
    File.write!(Path.join(skill, "SKILL.md"), "---\nname: our-notes\ndescription: How we write notes.\n---\nStart with a verb.")

    assert {:ok, listed} = Large.commands(folder: folder)
    assert %{about: "How we write notes.", kind: "skill"} = Enum.find(listed, &(&1.name == "our-notes"))
    assert Enum.all?(listed, &(&1.kind == "skill"))

    assert {:ok, "Done."} = Large.ask("How to answer.", words: "for today", named: "/our-notes ", folder: folder, skills: true)
    assert_receive {:model, %{"messages" => messages}}, 5_000
    assert Enum.any?(messages, &(&1["role"] == "tool" and &1["content"] =~ "Start with a verb."))
    assert Enum.any?(messages, &(&1["role"] == "user" and &1["content"] =~ "for today"))

    assert {:ok, said} = Large.ask("How to answer.", words: "for today", named: "/our-note ", folder: folder, skills: true)
    assert said =~ "no command or skill called /our-note." and said =~ "/our-notes"
  end

  test "a picture an MCP server's tool gives comes back with its step" do
    model([{{:call, "browser__screenshot", %{}}, "tool_calls"}, {"It looks right.", "stop"}])
    png = Base.encode64(<<0x89, "PNG\r\n", 0x1A, "\n", "a page">>)
    server = Path.join(Path.dirname(WhittleAssistant.home()), "browser")

    File.write!(server, """
    #!/bin/sh
    while IFS= read -r line; do
      id=$(printf '%s' "$line" | sed -n 's/.*"id":\\([0-9]*\\).*/\\1/p')
      case "$line" in
        *'"initialize"'*) echo "{\\"jsonrpc\\":\\"2.0\\",\\"id\\":$id,\\"result\\":{\\"protocolVersion\\":\\"2025-06-18\\"}}" ;;
        *'"tools/list"'*) echo "{\\"jsonrpc\\":\\"2.0\\",\\"id\\":$id,\\"result\\":{\\"tools\\":[{\\"name\\":\\"screenshot\\"}]}}" ;;
        *'"tools/call"'*) echo "{\\"jsonrpc\\":\\"2.0\\",\\"id\\":$id,\\"result\\":{\\"content\\":[{\\"type\\":\\"image\\",\\"mimeType\\":\\"image/png\\",\\"data\\":\\"#{png}\\"}]}}" ;;
      esac
    done
    """)

    File.chmod!(server, 0o755)
    {:ok, %{"agree" => agree}} = WhittleAssistant.Whittle.run(["servers", "add", "browser", "--json", "--", server])
    {:ok, _} = WhittleAssistant.Whittle.text(["servers", "add", "browser", "--agree", agree, "--", server])

    me = self()
    opts = [words: "test the page", skills: true, approve: fn _ -> :once end, pictured: &send(me, {:pictured, &1, &2})]
    assert {:ok, "It looks right."} = Large.ask("How to answer.", opts)
    assert_received {:pictured, "browser: screenshot", bytes}
    assert Base.encode64(bytes) == png
  end

  test "a prompt of any length reaches the model whole, and its answer comes back" do
    model([{"ok", "stop"}])

    for size <- [10, 3_400, 3_600, 4_100, 15_000] do
      prompt = "START " <> String.duplicate("é", size) <> " END"
      assert {:ok, "ok"} = Large.ask(prompt)
      assert asked() =~ prompt
      assert {:ok, "ok"} = Large.ask(prompt, words: "make it so")
      assert (said = asked()) =~ prompt
      assert said =~ "make it so"
    end
  end

  test "what the model's told a command printed is a command's, never a file Whittle read, and the chat isn't listed" do
    folder = Path.join(WhittleAssistant.home(), "notes")
    File.mkdir_p!(folder)
    File.write!(Path.join(folder, "a.txt"), "plain words in a file")
    read = {{:call, "read_file", %{path: Path.join(folder, "a.txt")}}, "tool_calls"}
    drawn = {"Here.\n\n```kit\n{\"type\": \"nothing\"}\n```", "stop"}
    model([{{:run, "echo two words"}, "tool_calls"}, read, drawn])

    opts = [folder: folder, follow: WhittleAssistant.Drawn.follow(), approve: fn _ -> :once end, words: "what's in it?"]
    assert {:ok, _} = Large.ask("Look at it.", opts)
    [_, _, _, again] = for _ <- 1..4, do: asked()
    assert again =~ "What the last command printed:\ntwo words"
    refute again =~ Base.encode64("plain words in a file")

    assert [kept] = Path.wildcard(Path.join(Path.dirname(WhittleAssistant.home()), "whittle/acp/sessions/*.json"))
    assert %{"listed" => false} = kept |> File.read!() |> JSON.decode!()
  end

  test "one that's more than the model reads keeps its start and end, and says what's missing" do
    model([{"ok", "stop"}])
    assert {:ok, "ok"} = Large.ask("START " <> String.duplicate("word ", 60_000) <> " END", words: "make it so")
    said = asked()
    assert said =~ "START" and said =~ "END" and said =~ "make it so"
    assert said =~ "The middle is left out to make room"
    assert String.length(said) < 100_000
  end

  test "a widget's change reaches the model with every instruction, and is made" do
    change = JSON.encode!(%{"change" => "card", "props" => %{"title" => "Builds"}})
    # The first is cut off, so it isn't used, and it's asked for again.
    model([{String.slice(change, 0, 30), "length"}, {change, "stop"}])
    name = widget()

    assert {:ok, _} = Chat.say("@#{name} say what these are in the heading")
    said = asked()
    # The end of what the kit offers, and the forms a reply takes.
    assert said =~ "filters" and said =~ "JSON only" and said =~ ~s({"cant")
    assert said =~ "say what these are in the heading"
    assert asked() =~ "cut off"
    assert {:ok, %{"view" => [%{"props" => %{"title" => "Builds"}}]}} = Widgets.get(name)
  end

  test "in auto mode a command goes ahead and says so, one that deletes still asks, and with nobody there all of them do" do
    {_, 0} = System.cmd("whittle", ~w(auto on))
    kept = Path.join([System.get_env("WHITTLE_ASSISTANT_HOME"), "large", "kept.txt"])
    File.mkdir_p!(Path.dirname(kept))
    File.write!(kept, "kept")
    me = self()

    steps = [{{:run, "echo one > new.txt"}, nil}, {{:run, "ls && rm kept.txt"}, nil}, {"Done.", "stop"}]
    model(steps ++ steps)

    approve = fn ask ->
      send(me, {:asked, ask})
      :no
    end

    assert {:ok, "Done."} = Large.ask("go", approve: approve, ran: &send(me, {:ran, &1}))
    assert_received {:ran, %{"command" => "echo one > new.txt"}}
    assert_received {:asked, %{"command" => "ls && rm kept.txt", "why" => "it deletes files"}}
    refute_received {:asked, _}
    refute_received {:ran, _}
    assert File.read!(Path.join(Path.dirname(kept), "new.txt")) == "one\n"
    assert File.read!(kept) == "kept"

    # A widget that refreshes itself has nobody to say yes, so nothing runs.
    File.rm!(Path.join(Path.dirname(kept), "new.txt"))
    assert {:ok, "Done."} = Large.ask("go")
    refute File.exists?(Path.join(Path.dirname(kept), "new.txt"))
    assert File.read!(kept) == "kept"
  end

  test "a token saved on the page is used by its name, asked about past what it's for, and kept nowhere" do
    {_, 0} = System.cmd("whittle", ~w(auto on))
    home = System.get_env("WHITTLE_ASSISTANT_HOME")
    bin = Path.join(Path.dirname(home), "bin")
    File.write!(Path.join(bin, "shipyard"), "#!/bin/sh\necho \"signed in with $SHIPYARD_TOKEN, 3 apps\"\n")
    File.chmod!(Path.join(bin, "shipyard"), 0o755)
    value = "madeup-" <> Base.encode16(:crypto.strong_rand_bytes(12), case: :lower)
    me = self()

    assert {:ok, _} = Manage.token(%{"name" => "SHIPYARD_TOKEN", "value" => value, "programs" => "shipyard", "sites" => ""})
    given = &{:call, "run_command", %{command: &1, secrets: ["SHIPYARD_TOKEN"]}}

    model([
      {given.("shipyard apps"), nil},
      {given.("printenv SHIPYARD_TOKEN"), nil},
      {{:call, "memory_save", %{text: "The shop deploys with shipyard. Its token is #{value}", kind: "fact"}}, nil},
      {"3 apps.", "stop"}
    ])

    # Allowing it before, without a token, isn't allowing it one.
    {:ok, _} = Allow.add("printenv SHIPYARD_TOKEN")

    approve = fn ask ->
      send(me, {:asked, ask})
      :no
    end

    assert {:ok, _} = Chat.say("how many apps do I have", [], nil, approve: approve, ran: &send(me, {:ran, &1}))
    assert_received {:ran, %{"command" => "shipyard apps", "secrets" => ["SHIPYARD_TOKEN"]}}
    assert_received {:asked, %{"command" => "printenv SHIPYARD_TOKEN", "secrets" => ["SHIPYARD_TOKEN"], "why" => _}}
    refute_received {:ran, %{"command" => "printenv" <> _}}

    asked()
    assert asked() =~ "signed in with [SHIPYARD_TOKEN, hidden by Whittle], 3 apps"

    # The test's own Keychain is the one place that has it.
    for file <- Path.wildcard(Path.join(Path.dirname(home), "**"), match_dot: true),
        File.regular?(file) and not (Path.basename(file) =~ "keychain-"),
        do: refute(File.read!(file) =~ value, "it's in #{file}")
  end

  test "a project's chat works in its folder, starts with what's remembered, and says what it saved" do
    {_, 0} = System.cmd("whittle", ~w(auto on))
    work = Path.join(System.get_env("WHITTLE_ASSISTANT_HOME"), "work")
    File.mkdir_p!(work)
    {:ok, %{"id" => id}} = Projects.add("Kitchen Plans")
    {:ok, _} = Projects.put(id, %{"folders" => [work], "brief" => "Nothing over 900 wide."})
    me = self()

    model([
      {{:call, "memory_save", %{text: "Oak, not pine\n\nIt matches the floor.", kind: "decision"}}, nil},
      {{:run, "pwd > here.txt"}, nil},
      {"Oak it is.", "stop"},
      {"Oak.", "stop"}
    ])

    opts = [project: id, approve: fn _ -> :no end, ran: &send(me, {:ran, &1}), kept: &send(me, {:kept, &1})]
    assert {:ok, %{"text" => "Oak it is."}} = Chat.say("let's go with oak for all of the doors", [], nil, opts)
    assert_received {:kept, %{"title" => "Remembered", "detail" => "Oak, not pine\n\nIt matches the floor.", "memory" => n}}
    assert_received {:ran, %{"command" => "pwd > here.txt"}}
    refute_received {:ran, _}
    assert File.exists?(Path.join(work, "here.txt"))
    assert {:ok, [%{"id" => ^n, "efforts" => ["kitchen-plans"]}]} = Projects.memories(Projects.get(id))
    for _ <- 1..3, do: asked()

    assert {:ok, _} = Chat.say("so which wood did we settle on for them?", [], nil, opts)
    assert (said = asked()) =~ "Nothing over 900 wide."
    assert said =~ "- decision ##{n}, " and said =~ "Oak, not pine"

    assert {:ok, _} = Projects.forget(n)
    assert {:ok, []} = Projects.memories(Projects.get(id))
  end

  test "a chat goes on in the same session, with what was done and said in it, and in a new one if that's gone" do
    {_, 0} = System.cmd("whittle", ~w(auto on))
    me = self()

    model([
      {{:call, "memory_save", %{text: "Likes oak", kind: "fact"}}, nil},
      {{:run, "echo forty-two-doors"}, nil},
      {"There are 42.", "stop"},
      {"As I said, 42.", "stop"},
      {"Still 42.", "stop"}
    ])

    %{"id" => chat} = History.create("doors")
    {:ok, note} = Files.add("note.txt", "The hinges are brass")

    say = fn text, files ->
      thread = History.said(chat, :all)
      recent = Files.get(Enum.map(History.recent_files(chat), & &1["id"]))
      History.ask(chat, text, files)
      opts = [ran: &send(me, {:ran, &1}), kept: &send(me, {:kept, &1}), approve: fn _ -> :no end]
      {:ok, reply} = Chat.say(text, [], nil, [thread: thread, files: files, recent: recent] ++ opts)
      History.answer(chat, reply)
      reply["session"]
    end

    sent = fn ->
      assert_receive {:model, %{"messages" => messages}}, 5_000
      {messages, Enum.map_join(messages, "\n", &to_string(&1["content"]))}
    end

    times = fn all, part -> length(String.split(all, part)) - 1 end

    session = say.("how many doors are there", [note])
    for _ <- 1..3, do: sent.()
    assert_received {:kept, _}
    assert_received {:ran, %{"command" => "echo forty-two-doors"}}

    # A small model's answer meanwhile, which the session hasn't seen.
    History.add_both("battery", %{"kind" => "answer", "model" => "mac", "text" => "80 percent"}, chat)

    assert say.("/large and how many did you say", []) == session
    {[system | _], all} = sent.()
    assert system["role"] == "system" and system["content"] =~ "You are Whittle Assistant"
    assert times.(all, "You are Whittle Assistant") == 1
    assert all =~ "forty-two-doors" and all =~ "There are 42."
    assert times.(all, "The hinges are brass") == 1
    assert all =~ "since your last answer" and all =~ "Person: battery\nYou: 80 percent"
    refute all =~ "The conversation so far"
    # What was done before isn't told again.
    refute_received {:kept, _}
    refute_received {:ran, _}

    file = Path.join([System.get_env("WHITTLE_ASSISTANT_HOME"), "../whittle/acp/sessions", session <> ".json"])
    # A Whittle up to 0.1.188 keeps a turn just after it says it's done, which would bring the file back.
    assert Enum.any?(1..100, fn _ -> File.read!(file) =~ "As I said, 42." or Process.sleep(50) == :never end)
    File.rm!(file)
    assert say.("/large once more", []) != session
    {_, all} = sent.()
    assert all =~ "The conversation so far:\nPerson: how many doors are there" and all =~ "You: As I said, 42."
    assert times.(all, "The hinges are brass") == 1
    assert %{^session => "how many doors are there"} = History.sessions()
  end

  test "a project's chat changes its brief through the assistant's own tools, asking when auto mode is off" do
    {_, 0} = System.cmd("whittle", ~w(auto off))
    {:ok, %{"id" => id}} = Projects.add("Kitchen Plans")
    {:ok, _} = Projects.put(id, %{"brief" => "Pine doors."})
    %{"id" => chat} = History.create("doors", id)
    History.ask(chat, "oak for all of the doors")
    port = 40_000 + :rand.uniform(9_000)
    key = Server.prepare(port, write: false)
    start_supervised!({Bandit, plug: Server, port: port, ip: {127, 0, 0, 1}, startup_log: false})
    me = self()

    change = &{{:call, "whittle_project__change_brief", &1}, nil}

    model([
      change.(%{old: "Pine doors.", new: "Oak doors."}),
      {"Oak it is.", "stop"},
      change.(%{old: "Oak doors.", new: "Birch doors."}),
      {"Left as it was.", "stop"},
      change.(%{new: "Brass handles."}),
      {"Brass.", "stop"}
    ])

    say = fn text, answer ->
      opts = [
        project: id,
        lend: Lent.server(key, port, chat, id),
        approve: fn ask ->
          send(me, {:asked, ask})
          answer
        end,
        ran: &send(me, {:ran, &1})
      ]

      History.working(chat, fn -> Chat.say(text, [], nil, opts) end)
    end

    assert {:ok, %{"text" => "Oak it is."}} = say.("let's go with oak for all of the doors", :once)
    assert_received {:asked, %{"title" => "Change this project's brief", "detail" => "Replace:\nPine doors.\n\nWith:\nOak doors."}}
    assert Projects.get(id)["brief"] == "Oak doors."

    assert {:ok, _} = say.("or would birch be better for all of the doors", :no)
    assert_received {:asked, _}
    assert Projects.get(id)["brief"] == "Oak doors."

    # In auto mode it goes ahead, and only the change itself is shown.
    {_, 0} = System.cmd("whittle", ~w(auto on))
    assert {:ok, _} = say.("and let's have brass handles on all of them", :no)
    refute_received {:asked, _}
    refute_received {:ran, _}
    assert Projects.get(id)["brief"] == "Oak doors.\n\nBrass handles."
    assert [%{"steps" => [%{"choice" => "brief"}, %{"choice" => "brief"}]}] = History.page(chat: chat)["turns"]
  end

  # Nothing is set here, as that asks macOS's own scheduler: a job is put where Whittle keeps them.
  test "what's scheduled is listed, shown before it's set, done now and read" do
    model([{"3.52 is out.", "stop"}])
    assert {:ok, %{"jobs" => [], "runs" => []}} = Jobs.page()

    new = %{"when" => "every friday at 16:00", "what" => "--what's new in SQLite this week"}
    assert {:ok, %{"agreed" => false, "does" => does}} = Jobs.set(new)
    assert does =~ "--what's new in SQLite this week" and does =~ "look online"

    work = System.get_env("WHITTLE_ASSISTANT_HOME")
    File.mkdir_p!(work)
    assert {:ok, %{"does" => does}} = Jobs.set(Map.put(new, "folder", work))
    assert does =~ "It can read "
    assert {:error, "Say when" <> _} = Jobs.set(%{new | "when" => "whenever"})
    assert {:ok, %{"jobs" => []}} = Jobs.page()

    job = %{
      "id" => "4a3edb39",
      "kind" => "remind",
      "what" => "stretch",
      "when" => %{"each" => [%{"Hour" => 9, "Minute" => 0}], "says" => "every day at 9:00"}
    }

    File.write!(Path.join([Path.dirname(work), "whittle", "jobs.json"]), JSON.encode!([job]))
    assert {:ok, %{"agreed" => false, "does" => does}} = Jobs.set(%{"id" => "4a3edb39", "when" => "every day at 8"})
    assert does =~ "every day at 8:00"

    assert {:ok, _} = Jobs.act("4a3edb39", "now")
    assert %{"jobs" => [%{"next" => <<_::binary>>}], "runs" => [%{"id" => id, "state" => "done", "timed" => false}]} = ran(50)
    assert {:ok, %{"said" => "stretch"}} = Jobs.run(id)
  end

  defp ran(tries) do
    case Jobs.page() do
      {:ok, %{"runs" => [%{"state" => "done"} | _]} = page} -> page
      _ when tries > 0 -> Process.sleep(200) && ran(tries - 1)
    end
  end

  defp widget do
    {:ok, widget} = Widgets.make("which runs failed", model: "large", as: "ask", view: @tree)
    widget["name"]
  end
end
