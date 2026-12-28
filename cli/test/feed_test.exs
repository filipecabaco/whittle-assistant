defmodule WhittleAssistant.FeedTest do
  use ExUnit.Case, async: false

  alias WhittleAssistant.{Chat, Feed, Widgets}

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-feed-#{System.unique_integer([:positive])}")
    homes = Map.new(~w(WHITTLE_ASSISTANT_HOME WHITTLE_WIDGETS_HOME), &{&1, System.get_env(&1)})
    large = Application.get_env(:whittle_assistant, :large)
    System.put_env("WHITTLE_ASSISTANT_HOME", home)
    System.delete_env("WHITTLE_WIDGETS_HOME")
    File.mkdir_p!(home)

    on_exit(fn ->
      File.rm_rf(home)
      for {k, v} <- homes, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
      if large, do: Application.put_env(:whittle_assistant, :large, large), else: Application.delete_env(:whittle_assistant, :large)
    end)

    tree = [%{"type" => "table", "props" => %{"rows" => [%{"title" => "Old"}]}}]
    what = %{"request" => "my open PRs", "model" => "large", "text" => "", "tree" => tree}
    {:ok, %{"widget" => %{"name" => name}}} = Chat.pin_answer(what, nil)
    file = Path.join(home, "prs.json")
    File.write!(file, ~s([{"title":"One","repo":{"name":"a"}}]))
    %{name: name, data: file, command: "cat #{file}", tree: tree}
  end

  @table [
    %{
      "type" => "table",
      "props" => %{
        "rows" => "{{result.data}}",
        "columns" => [%{"key" => "repo.name", "label" => "Repository"}, %{"key" => "title", "label" => "Title"}]
      }
    }
  ]

  # A large model that says each of `replies` in turn, after running `ran`, as Whittle's session would go.
  defp model(ran, replies) do
    me = self()

    Application.put_env(:whittle_assistant, :large, fn :ask, {prompt, opts} ->
      send(me, {:asked, prompt})

      for {command, why} <- ran do
        {output, code} = System.cmd("/bin/sh", ["-c", command], stderr_to_stdout: true)
        opts[:saw].(%{"command" => command, "output" => output, "truncated" => false, "exit" => %{"exitCode" => code}, "why" => why})
      end

      say(Enum.map(replies, &if(is_binary(&1), do: &1, else: JSON.encode!(&1))), opts, me)
    end)
  end

  defp say([said | rest], opts, me) do
    case opts[:follow].(said, [], rest == []) do
      {:ask, why} ->
        send(me, {:again, why})
        say(rest, opts, me)

      {:done, said} ->
        {:ok, said}

      nil ->
        {:ok, said}
    end
  end

  defp yes do
    me = self()

    fn ask ->
      send(me, {:agree, ask})
      :once
    end
  end

  test "asked for a timer, a large model's widget gets a command the person agrees to, and runs it with no model", c do
    model([{c.command, nil}], [%{"command" => c.command, "tree" => @table}])

    assert {:ok, %{"kind" => "edited", "text" => text}} = Chat.say("@#{c.name} it should auto refresh every 10min", [], nil, approve: yes())
    assert text =~ "every 10 min" and text =~ c.command
    assert_received {:agree, %{"command" => command, "every" => "every 10 min", "title" => "Let “" <> _}} when command == c.command

    assert {:ok, %{"every" => 600, "answer" => %{"data" => [%{"title" => "One"}]}, "view" => view} = app} = Widgets.get(c.name)
    assert JSON.encode!(view) =~ "every 10 min"

    Application.put_env(:whittle_assistant, :large, fn _, _ -> flunk("a refresh asked the large model") end)
    File.write!(c.data, ~s([{"title":"Two","repo":{"name":"b"}}]))
    assert {:ok, %{"status" => "done", "data" => [%{"title" => "Two"}]}} = Widgets.run(app)
    assert {:ok, %{"answer" => %{"data" => [%{"title" => "Two"}]}}} = Widgets.get(c.name)
    assert {:ok, %{"text" => "my open PRs is up to date."}} = Chat.say("@#{c.name} refresh")

    # How often is only a number by now, and it can be stopped.
    assert {:ok, %{"text" => text}} = Chat.say("@#{c.name} every hour")
    assert text =~ "every 1 h"
    assert {:ok, %{"text" => text}} = Chat.say("@#{c.name} stop refreshing")
    assert text =~ "only when you ask"
    assert {:ok, %{"every" => nil, "view" => view}} = Widgets.get(c.name)
    refute JSON.encode!(view) =~ "badge"

    # What didn't work is said, and what it had is kept.
    File.write!(c.data, "gh: not logged in")
    assert {:error, "What the command printed isn't" <> _} = Widgets.run(app)
    File.rm!(c.data)
    assert {:error, "The command didn't work" <> _} = Widgets.run(app)
    assert {:ok, %{"answer" => %{"data" => [%{"title" => "Two"}]}}} = Widgets.get(c.name)
  end

  # A board whose rows, from a small model, don't say who approved what.
  defp board do
    exec = Application.get_env(:whittle_assistant, :exec)

    on_exit(fn ->
      if exec, do: Application.put_env(:whittle_assistant, :exec, exec), else: Application.delete_env(:whittle_assistant, :exec)
    end)

    rows = [%{"title" => "One", "tag" => "Open", "fields" => [["Repository", "a"]]}]

    Application.put_env(:whittle_assistant, :exec, fn
      ["list" | _], _ -> {~s([{"name":"github","kind":"cli"}]), 0}
      ["run", "--why" | _], _ -> {~s({"model":"github","why":"rules"}), 0}
      _, _ -> {JSON.encode!(%{status: "done", shown: "gh search prs --author=@me", view: %{rows: rows}}), 0}
    end)

    {:ok, %{"name" => name}} = Widgets.make("prs of mine")
    name
  end

  # The change is asked first, and answered with `said`; what's asked after it goes to `model/2`.
  defp model_after(said, ran, replies) do
    model(ran, replies)
    then = Application.get_env(:whittle_assistant, :large)
    me = self()

    Application.put_env(:whittle_assistant, :large, fn :ask, {prompt, opts} ->
      if prompt =~ "Change how it looks" do
        send(me, {:change, prompt})
        {:ok, JSON.encode!(said)}
      else
        then.(:ask, {prompt, opts})
      end
    end)
  end

  test "a board that's asked for what its rows don't have gets a command that has it, once the person agrees", c do
    name = board()
    File.write!(c.data, ~s([{"title":"One","review":null}]))

    toggle = %{"label" => "Approved", "key" => "review", "is" => "APPROVED"}
    tree = [%{"type" => "table", "props" => %{"rows" => "{{result.data}}", "columns" => [%{"key" => "title"}], "filters" => [toggle]}}]
    model_after(%{"needs" => "whether each one is approved."}, [{c.command, nil}], [%{"command" => c.command, "tree" => tree}])

    assert {:ok, %{"kind" => "edited", "text" => text}} = Chat.say("@#{name} a toggle for approved", [], nil, approve: yes())
    assert text =~ "gets whether each one is approved too now. It no longer asks the github model" and text =~ c.command
    assert_received {:change, prompt}
    assert prompt =~ ~s(reply with {"needs") and prompt =~ "\n4. If the components"
    assert_received {:asked, prompt}
    assert prompt =~ "gh search prs --author=@me" and prompt =~ "a toggle for approved" and prompt =~ ~s("Repository":"a")
    assert_received {:agree, %{"command" => _, "every" => "every 30 s"}}

    # Nobody has reviewed it yet, and the switch is kept all the same.
    assert {:ok, %{"block" => "answer", "every" => 30, "feed" => %{"tree" => ^tree}, "request" => "prs of mine"} = app} = Widgets.get(name)
    assert {:ok, %{"data" => [%{"title" => "One"}]}} = Widgets.run(app)
    assert Widgets.asked(name) == ["a toggle for approved"]
  end

  test "a board stays as it was when what it needs isn't agreed to, or can't be got", c do
    name = board()
    {:ok, before} = Widgets.get(name)
    needs = %{"needs" => "who approved it"}

    model_after(needs, [{c.command, nil}], [%{"command" => c.command, "tree" => @table}])
    assert {:ok, %{"kind" => "answer", "text" => text}} = Chat.say("@#{name} who approved it", [], nil, approve: fn _ -> :no end)
    assert text =~ "didn't change. Its rows don't have who approved it" and text =~ "You didn't allow the command"

    model_after(needs, [], [%{"cant" => "Nothing says."}])
    assert {:ok, %{"kind" => "answer", "text" => text}} = Chat.say("@#{name} who approved it", [], nil, approve: yes())
    assert text =~ "Nothing says."
    assert {:ok, ^before} = Widgets.get(name)
  end

  test "without a name, it's about the widget last spoken of", c do
    model([{c.command, nil}], [%{"command" => c.command, "tree" => @table}])
    history = [%{"role" => "you", "text" => "@#{c.name} refresh"}, %{"role" => "whittle", "text" => "Up to date."}]
    assert {:ok, %{"kind" => "edited"}} = Chat.say("it should auto refresh every 10min", history, nil, approve: yes())
    assert {:ok, %{"every" => 600}} = Widgets.get(c.name)
  end

  test "nothing is kept unless the person agrees", c do
    model([{c.command, nil}], [%{"command" => c.command, "tree" => @table}])
    assert {:error, why} = Chat.say("@#{c.name} every 5 minutes", [], nil, approve: fn _ -> :no end)
    assert why =~ "didn't allow"
    assert {:error, _} = Chat.say("@#{c.name} every 5 minutes")
    assert {:ok, app} = Widgets.get(c.name)
    assert app["feed"] == nil and app["every"] == nil and app["answer"]["tree"] == c.tree
  end

  test "a command that wasn't run, or that auto mode asks first about, isn't taken", c do
    model([{c.command, "it deletes files"}], [
      %{"command" => "echo []", "tree" => @table},
      %{"command" => c.command, "tree" => @table},
      %{"cant" => "It's on a web page."}
    ])

    assert {:error, why} = Chat.say("@#{c.name} every 5 minutes", [], nil, approve: yes())
    assert why =~ "It's on a web page."
    assert_received {:again, first}
    assert first =~ "Run exactly that command"
    assert_received {:again, second}
    assert second =~ "it deletes files"
    refute_received {:agree, _}
  end

  test "a change to one that has a command writes both again, and keeps how often", c do
    model([{c.command, nil}], [%{"command" => c.command, "tree" => @table}])
    {:ok, _} = Chat.say("@#{c.name} every 5 minutes", [], nil, approve: yes())
    list = [%{"type" => "list", "props" => %{"rows" => "{{result.data}}"}}]
    model([{c.command, nil}], [%{"command" => c.command, "tree" => list}])
    assert {:ok, _} = Chat.say("@#{c.name} as a plain list please", [], nil, approve: yes())
    assert_received {:asked, prompt}
    assert_received {:asked, prompt2}
    refute prompt =~ "Change it:"
    assert prompt2 =~ "Change it: as a plain list please" and prompt2 =~ c.command
    assert {:ok, %{"every" => 300, "feed" => %{"tree" => ^list}}} = Widgets.get(c.name)
    assert Widgets.asked(c.name) == ["as a plain list please"]
  end

  test "a tree has to read the data, at paths that are there" do
    data = [%{"title" => "One", "repo" => %{"name" => "a"}}]
    assert Feed.fits(@table, data) == :ok
    assert Feed.fits(@table, []) == :ok
    assert {:error, "The tree has to read" <> _} = Feed.fits([%{"type" => "text", "props" => %{"text" => "1 open"}}], data)
    assert {:error, "The table has its rows written out" <> _} = Feed.fits([%{"type" => "table", "props" => %{"rows" => data}}], data)

    assert {:error, "The tree reads result.data.items" <> _} =
             Feed.fits([%{"type" => "list", "props" => %{"rows" => "{{result.data.items}}"}}], data)

    wrong = [%{"type" => "table", "props" => %{"rows" => "{{result.data}}", "columns" => [%{"key" => "state", "label" => "State"}]}}]
    assert {:error, "The table reads state, which no row has. They have repo, title."} = Feed.fits(wrong, data)

    assert Feed.fits([%{"each" => "result.data", "as" => "row", "children" => ["{{row.title}}"]}, "{{result.data.length}} open"], data) ==
             :ok
  end
end
