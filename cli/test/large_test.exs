defmodule WhittleAssistant.LargeTest do
  use ExUnit.Case, async: false
  import Plug.Conn
  import Plug.Test

  alias WhittleAssistant.{Allow, Asks, Large, Server, Terminal}

  @options [%{"optionId" => "allow_once"}, %{"optionId" => "allow_always", "name" => "Always allow x here"}, %{"optionId" => "reject_once"}]

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-large-#{System.unique_integer([:positive])}")
    before = System.get_env("WHITTLE_ASSISTANT_HOME")
    System.put_env("WHITTLE_ASSISTANT_HOME", home)

    on_exit(fn ->
      File.rm_rf(home)
      if before, do: System.put_env("WHITTLE_ASSISTANT_HOME", before), else: System.delete_env("WHITTLE_ASSISTANT_HOME")
    end)

    %{home: home}
  end

  defp run(command), do: %{"kind" => "execute", "title" => "Run", "content" => [%{"content" => %{"text" => "```sh\n#{command}\n```"}}]}
  defp picked(%{"optionId" => id}), do: id

  test "an entry allows itself and more words, never a second command" do
    Allow.add("gh pr list")

    assert Allow.allowed?("gh pr list --limit 5")
    refute Allow.allowed?("gh pr merge 1")
    refute Allow.allowed?("gh pr listing")

    for second <- ["; rm -rf x", " && rm x", " | sh", " > f", " $(rm x)", " `rm x`", "\nrm x"] do
      refute Allow.allowed?("gh pr list" <> second), second
    end

    Allow.add("ls | wc -l")
    assert Allow.allowed?("ls | wc -l")
    refute Allow.allowed?("ls | wc -l -c")
  end

  test "what isn't listed is asked, and with no one to ask it doesn't run" do
    assert picked(Large.permission(run("gh pr list"), @options, nil)) == "reject_once"
    assert picked(Large.permission(run("gh pr list"), @options, fn %{"command" => "gh pr list"} -> :once end)) == "allow_once"
    assert Allow.list() == []
    assert picked(Large.permission(run("gh pr list"), @options, fn _ -> :no end)) == "reject_once"
    assert picked(Large.permission(run("gh pr list"), @options, fn _ -> :always end)) == "allow_once"
    assert Allow.list() == ["gh pr list"]
    assert picked(Large.permission(run("gh pr list"), @options, nil)) == "allow_once"
  end

  test "what Whittle says could lose something is only allowed word for word" do
    risky = fn command -> Map.put(run(command), "_meta", %{"whittle" => %{"why" => "it deletes files"}}) end
    Allow.add("rm -r build")

    assert picked(Large.permission(risky.("rm -r build"), @options, nil)) == "allow_once"
    assert picked(Large.permission(risky.("rm -r build src"), @options, nil)) == "reject_once"
    assert picked(Large.permission(risky.("rm -r build src"), @options, fn %{"why" => "it deletes files"} -> :once end)) == "allow_once"
  end

  test "a command that's allowed isn't allowed a token" do
    with_token = fn command, more -> Map.put(run(command), "_meta", %{"whittle" => Map.merge(%{"secrets" => ["GITHUB_TOKEN"]}, more)}) end
    for command <- ["gh", "env"], do: Allow.add(command)
    outside = %{"why" => "GITHUB_TOKEN isn't for env"}

    assert picked(Large.permission(with_token.("gh pr list", %{}), @options, nil)) == "reject_once"
    assert picked(Large.permission(with_token.("env", outside), @options, nil)) == "reject_once"

    # Outside what it's for, nothing is remembered, whatever's answered.
    ask = fn %{"secrets" => ["GITHUB_TOKEN"], "why" => _} -> :always end
    assert picked(Large.permission(with_token.("env", outside), @options, ask)) == "allow_once"
    assert Allow.list() == ["gh", "env"]

    # For what it's for, a yes for good is for the token, by Whittle's name for that.
    assert picked(Large.permission(with_token.("gh pr list", %{}), @options, fn _ -> :always end)) == "allow_once"
    assert Allow.list() == ["gh", "env", "Always allow x here"]
    assert picked(Large.permission(with_token.("gh issue list", %{}), @options, nil)) == "allow_once"
    assert picked(Large.permission(with_token.("env", outside), @options, nil)) == "reject_once"
  end

  test "what isn't a command is remembered by Whittle's name for it, and a question is left" do
    fetch = %{"kind" => "fetch", "title" => "Fetch example.com"}
    assert picked(Large.permission(fetch, @options, fn _ -> :always end)) == "allow_once"
    assert Allow.list() == ["Always allow x here"]
    assert Large.permission(fetch, [%{"optionId" => "answer-0"}], nil) == %{"outcome" => "cancelled"}
  end

  test "an MCP tool that auto mode asks about says which it is, and allowing it for a chat isn't for good" do
    tool = fn title, more -> %{"kind" => "other", "title" => title, "_meta" => %{"whittle" => Map.put(more, "tool", "vitro__evaluate")}} end
    risky = tool.("vitro: Evaluate", %{"why" => "its server says that tool may delete or overwrite things"})
    assert picked(Large.permission(risky, @options, fn %{"tool" => "vitro__evaluate"} -> :chat end)) == "allow_once"
    assert Allow.list() == []
    assert picked(Large.permission(risky, @options, nil)) == "reject_once"

    # With auto mode off there's no why, and Always allow is there instead.
    plain = tool.("vitro: Evaluate", %{})
    assert picked(Large.permission(plain, @options, fn ask -> if is_map_key(ask, "tool"), do: :no, else: :once end)) == "allow_once"
  end

  test "an answer that takes longer than opening a session does isn't stopped", %{home: home} do
    bin = Path.join(home, "bin")
    File.mkdir_p!(bin)

    # Whittle's ACP, as far as one prompt goes: it opens at once, and answers late.
    File.write!(Path.join(bin, "whittle"), """
    #!/bin/sh
    read -r _; echo '{"id":1,"result":{}}'
    read -r _; echo '{"id":2,"result":{"sessionId":"s"}}'
    read -r _; sleep 3
    echo '{"method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"late"}}}}'
    echo '{"id":3,"result":{}}'
    """)

    File.chmod!(Path.join(bin, "whittle"), 0o755)
    path = System.get_env("PATH")
    large = Application.get_env(:whittle_assistant, :large)
    System.put_env("PATH", bin <> ":" <> path)
    Application.delete_env(:whittle_assistant, :large)
    Application.put_env(:whittle_assistant, :opening, 2_000)

    on_exit(fn ->
      System.put_env("PATH", path)
      Application.delete_env(:whittle_assistant, :opening)
      if large, do: Application.put_env(:whittle_assistant, :large, large)
    end)

    me = self()
    assert Large.ask("hi", opened: &send(me, {:opened, &1})) == {:ok, "late"}
    assert_received {:opened, "s"}

    # Whittle has gone by the time the answer has been looked at, and the answer is still given.
    assert Large.ask("hi", follow: fn text, _, _ -> Process.sleep(300) && {:done, text <> "r"} end) == {:ok, "later"}
  end

  test "a session is opened again if Whittle can, with nothing told of what was in it, or else a new one has it all", %{home: home} do
    bin = Path.join(home, "bin")
    File.mkdir_p!(bin)

    # Whittle's ACP: what it can do is in `can`, and with `gone` there, it has no such session.
    File.write!(Path.join(bin, "whittle"), """
    #!/bin/sh
    say() { echo "{\\"method\\":\\"session/update\\",\\"params\\":{\\"update\\":{\\"sessionUpdate\\":\\"agent_message_chunk\\",\\"content\\":{\\"type\\":\\"text\\",\\"text\\":\\"$1\\"}}}}"; }
    : > '#{home}/got'
    while read -r line; do
      printf "%s\\n" "$line" >> '#{home}/got'
      case "$line" in
        *initialize*) echo "{\\"id\\":1,\\"result\\":{\\"agentCapabilities\\":$(cat '#{home}/can')}}";;
        *session/load*) if [ -e '#{home}/gone' ]; then echo '{"id":2,"error":{"message":"There is no session called that."}}'; else say old; echo '{"id":2,"result":{}}'; fi;;
        *session/new*) echo '{"id":2,"result":{"sessionId":"new"}}';;
        *session/prompt*) say answered; echo '{"id":3,"result":{}}';;
      esac
    done
    """)

    File.chmod!(Path.join(bin, "whittle"), 0o755)
    path = System.get_env("PATH")
    System.put_env("PATH", bin <> ":" <> path)
    large = Application.get_env(:whittle_assistant, :large)
    Application.delete_env(:whittle_assistant, :large)

    on_exit(fn ->
      System.put_env("PATH", path)
      Application.put_env(:whittle_assistant, :large, large)
    end)

    me = self()

    ask = fn resume ->
      opts = [words: "why?", system: "How to answer.", resume: resume, opened: &send(me, {:opened, &1})]
      assert {:ok, "answered"} = Large.ask("All of it.", opts)
      assert_received {:opened, id}
      got = Path.join(home, "got") |> File.read!() |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)
      open = Enum.filter(got, &(&1["method"] in ["session/load", "session/new"]))
      prompt = List.last(got)["params"]
      assert prompt["sessionId"] == id

      {id, Enum.map(open, & &1["method"]), get_in(List.last(open), ["params", "systemPrompt", "content"]),
       Enum.map(prompt["prompt"], & &1["text"])}
    end

    old = %{session: "old", prompt: "", files: []}
    system = [%{"type" => "text", "text" => "How to answer."}]
    whole = "All of it.\n\nWhat they say now, to answer or act on:"

    File.write!(Path.join(home, "can"), ~s({"loadSession":true,"sessionCapabilities":{"systemPrompt":{}}}))
    assert ask.(nil) == {"new", ["session/new"], system, [whole, "/large why?"]}
    assert ask.(old) == {"old", ["session/load"], system, ["/large why?"]}
    assert {"old", _, _, ["Since." <> _, "/large why?"]} = ask.(%{old | prompt: "Since."})

    File.touch!(Path.join(home, "gone"))
    assert ask.(old) == {"new", ["session/load", "session/new"], system, [whole, "/large why?"]}

    # One that can do neither has it all in the prompt, as before.
    File.write!(Path.join(home, "can"), "{}")
    assert ask.(old) == {"new", ["session/new"], nil, ["How to answer.\n\n" <> whole, "/large why?"]}
  end

  test "a slow reply is started before it's ready, and says so if it fails" do
    large = Application.get_env(:whittle_assistant, :large)
    Application.put_env(:whittle_assistant, :beat, 20)

    on_exit(fn ->
      Application.delete_env(:whittle_assistant, :beat)
      if large, do: Application.put_env(:whittle_assistant, :large, large), else: Application.delete_env(:whittle_assistant, :large)
    end)

    {:ok, _} = WhittleAssistant.Widgets.make("slow", model: "large", as: "ask")
    key = Server.prepare(4749, write: false)

    run = fn answer ->
      Application.put_env(:whittle_assistant, :large, fn :ask, _ ->
        Process.sleep(100)
        answer
      end)

      conn(:post, "/api/widgets/slow/run", JSON.encode!(%{"input" => "hi"}))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("x-assistant-key", key)
      |> Map.merge(%{host: "127.0.0.1", port: 4749})
      |> Server.call([])
    end

    assert %{status: 200, state: :chunked, resp_body: "  " <> _ = body} = run.({:ok, "late"})
    assert %{"answer" => "late"} = JSON.decode!(String.trim(body))

    assert %{status: 200, resp_body: body} = run.({:error, "It broke."})
    assert %{"status" => "error", "failed" => true, "why" => "It broke."} = JSON.decode!(String.trim(body))
  end

  test "a waiting question is listed and answered" do
    task = Task.async(fn -> Asks.wait(%{"title" => "t"}) end)
    id = Enum.find_value(1..100, fn _ -> Process.sleep(5) && match?([_], Asks.list()) && hd(Asks.list())["id"] end)

    assert {:ok, _} = Asks.answer(id, "once")
    assert Task.await(task) == :once
    assert Asks.list() == []
    assert {:error, _} = Asks.answer(id, "once")
  end

  test "the terminal keeps what a command said and how it ended", %{home: home} do
    File.mkdir_p!(home)
    assert %{"output" => "hi\n", "exit" => %{"exitCode" => 0}, "truncated" => false} = Terminal.run("/bin/sh", ["-c", "echo hi"], home)
    assert %{"output" => "lo\n", "truncated" => true} = Terminal.run("/bin/sh", ["-c", "echo hello"], home, 3)
    assert %{"exit" => %{"exitCode" => 127}} = Terminal.run("no-such-program", [], home)
  end
end
