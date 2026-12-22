defmodule WhittleAssistant.LargeTest do
  use ExUnit.Case, async: false

  alias WhittleAssistant.{Allow, Asks, Large, Terminal}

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

  test "what isn't a command is remembered by Whittle's name for it, and a question is left" do
    fetch = %{"kind" => "fetch", "title" => "Fetch example.com"}
    assert picked(Large.permission(fetch, @options, fn _ -> :always end)) == "allow_once"
    assert Allow.list() == ["Always allow x here"]
    assert Large.permission(fetch, [%{"optionId" => "answer-0"}], nil) == %{"outcome" => "cancelled"}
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
