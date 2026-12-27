defmodule WhittleAssistant.WishesTest do
  use ExUnit.Case, async: false

  alias WhittleAssistant.{Chat, Design, Kit, Panel, Widgets, Wishes}

  test "how to draw it, how often and how big come off the end, in any order" do
    assert {"my battery", wishes} = Wishes.read("my battery as a gauge, every 5 minutes, small")
    assert Enum.sort(wishes) == [every: 300, look: "gauge", size: %{"columns" => 2, "rows" => nil}]

    assert {"disk by folder", [look: "rank"]} = Wishes.read("disk by folder as a bar chart.")
    assert {"open issues", [look: "table", every: 60]} = Wishes.read("open issues in a table every minute")
    assert {"battery", [every: 30]} = Wishes.read("battery, refreshed every 30 seconds")
    assert {"pods", [size: %{"columns" => 3, "rows" => 2}]} = Wishes.read("pods, 3 by 2")
  end

  test "words that are part of what's asked for stay" do
    for text <- [
          "cron jobs that run every minute",
          "backups scheduled every hour",
          "events in my calendar",
          "what's in the list",
          "tasks in list",
          "as a table",
          "my apple stock chart",
          "what is 3 by 2",
          "is my screen wide"
        ] do
      assert Wishes.read(text) == {text, []}
    end
  end

  test "a change that's only a look, a time or a size is known, and nothing else is" do
    assert Wishes.only("as a table") == {:look, "table"}
    assert Wishes.only("show it as a line chart") == {:look, "line"}
    assert Wishes.only("make it a kanban board") == {:look, "kanban"}
    assert Wishes.only("Refresh every 5 minutes.") == {:every, "every 5 minutes"}
    assert Wishes.only("it should auto refresh every 10min") == {:every, "every 10min"}
    assert Wishes.only("Can you refresh it every 5 minutes?") == {:every, "every 5 minutes"}
    assert Wishes.only("make it update every half hour") == {:every, "every half hour"}
    assert Wishes.only("stop refreshing") == {:every, "never"}
    assert Wishes.only("it should show every 10 minutes of traffic") == nil
    assert Wishes.only("make it wider") == {:size, "wider"}
    assert Wishes.only("4 by 2") == {:size, "4 by 2"}

    for text <- ["only show the names", "add a table of the stopped ones", "remove the chart", "make the title bigger", "refresh"],
        do: assert(Wishes.only(text) == nil, text)
  end

  test "a widget request may say its look or size before the word widget" do
    assert Chat.widget_request("make a wide widget that shows my containers") == "my containers, wide"
    assert Chat.widget_request("add a gauge widget for battery") == "battery as a gauge"
    assert Chat.widget_request("make me a bar chart widget of disk by folder") == "disk by folder as a bar chart"
    assert Chat.widget_request("make the battery widget wide") == nil
  end

  @app %{"name" => "w", "model" => "m", "block" => "board", "every" => 30}
  defp done(rows), do: %{"status" => "done", "view" => %{"rows" => rows}}
  defp reading(name, value), do: %{"title" => name, "main" => value, "tag" => value, "fields" => [["Name", name], ["Value", value]]}
  defp part(answer, look), do: with({[_, %{"children" => [part]}], _} <- Design.board(@app, answer, look), do: part)

  test "each look is drawn only from an answer that has what it needs" do
    full = done([reading("Battery", "80%"), reading("Disk", "40%")])
    sizes = done([reading("Apps", "120 GB"), reading("Caches", "900 MB")])
    states = done(for {t, s} <- [{"a", "Todo"}, {"b", "Done"}, {"c", "Todo"}], do: %{"title" => t, "tag" => s, "fields" => []})

    assert %{"type" => "grid", "children" => [%{"children" => [%{"type" => "gauge", "props" => %{"value" => "{{row.main}}"}}]}]} =
             part(full, "gauge")

    assert part(states, "gauge") == nil
    assert part(sizes, "gauge") == nil

    assert %{"type" => "parts", "props" => %{"value" => "main", "unit" => " GB"}} = part(sizes, "parts")
    assert part(full, "parts") == nil
    assert %{"type" => "chart", "props" => %{"by" => "tag", "kind" => "rank"}} = part(states, "rank")
    assert part(states, "line") == nil

    assert %{"type" => "kanban", "props" => %{"by" => "tag"}} = part(states, "kanban")
    assert part(states, "heatmap") == nil
    assert %{"type" => "heatmap"} = part(done([%{"title" => "a", "date" => "2026-12-01"}]), "heatmap")
  end

  describe "with Whittle" do
    setup do
      home = Path.join(System.tmp_dir!(), "whittle-assistant-wishes-#{System.unique_integer([:positive])}")
      before = System.get_env("WHITTLE_ASSISTANT_HOME")
      large = Application.get_env(:whittle_assistant, :large)
      System.put_env("WHITTLE_ASSISTANT_HOME", home)
      System.put_env("WHITTLE_WIDGETS_HOME", Path.join(home, "widgets"))
      test = self()

      Application.put_env(:whittle_assistant, :exec, fn
        ["list", "--json"], _ ->
          {~s([{"name":"mac","kind":"cli"}]), 0}

        ["run", "--why", "--json" | _], _ ->
          {~s({"model":"mac","why":"rules"}), 0}

        ["run", "--json", "--model", "mac", "--", asked], _ ->
          send(test, {:asked, asked})
          {JSON.encode!(done([Map.drop(reading("Battery", "80%, charging"), ["main"])])), 0}
      end)

      Application.put_env(:whittle_assistant, :large, fn :ask, _ -> flunk("The large model wasn't needed.") end)

      on_exit(fn ->
        File.rm_rf!(home)
        System.delete_env("WHITTLE_WIDGETS_HOME")
        if before, do: System.put_env("WHITTLE_ASSISTANT_HOME", before), else: System.delete_env("WHITTLE_ASSISTANT_HOME")
        Application.delete_env(:whittle_assistant, :exec)
        if large, do: Application.put_env(:whittle_assistant, :large, large), else: Application.delete_env(:whittle_assistant, :large)
      end)
    end

    test "a widget is made as it was asked for, and its model asked only for what it shows" do
      assert {:ok, %{"widget" => w, "text" => text}} = Chat.say("make a widget that shows my battery as a gauge, every 5 minutes, small")
      assert %{"name" => "battery", "look" => "gauge", "every" => 300, "request" => "my battery"} = w
      assert_received {:asked, "my battery"}
      refute text =~ "can't be drawn"
      assert JSON.encode!(w["view"]) =~ "gauge"
      assert [%{"size" => "2x1"}] = Panel.layout()

      # Designed again, it keeps the look.
      assert {:ok, %{"look" => "gauge"}} = Widgets.design("battery")
    end

    test "a look its answer doesn't suit is said, and it has the usual one" do
      assert {:ok, %{"widget" => w, "text" => text}} = Chat.say("/widget my battery as a heatmap")
      assert text =~ "can't be drawn as a heatmap"
      refute w["look"]
      assert JSON.encode!(w["view"]) =~ ~s("stat")
    end

    test "a look, a time or a size changes at once, with no large model" do
      {:ok, _} = Chat.say("/widget my battery")
      assert {:ok, %{"kind" => "edited", "widget" => %{"look" => "progress"}}} = Chat.say("@battery show it as a progress bar")
      assert {:ok, %{"kind" => "done"}} = Chat.say("@battery every 2 minutes")
      assert {:ok, %{"kind" => "done"}} = Chat.say("@battery wider")
      assert {:ok, %{"every" => 120, "look" => "progress"}} = Widgets.get("battery")
      assert [%{"size" => "6x1"}] = Panel.layout()
    end

    test "the large model sees what the widget gets, and a tree that can't be drawn goes back once" do
      {:ok, _} = Chat.say("/widget my battery")
      test = self()
      good = JSON.encode!([%{"type" => "heading", "props" => %{"text" => "Power"}}, %{"type" => "result"}])

      Application.put_env(:whittle_assistant, :large, fn :ask, {prompt, opts} ->
        send(test, {:prompt, prompt})
        assert {:ask, again} = opts[:follow].(~s([{"type":"marquee"}]), [], false)
        assert again =~ "marquee"
        assert opts[:follow].(good, [], false) == nil
        {:ok, good}
      end)

      assert {:ok, %{"kind" => "edited"}} = Chat.say("@battery put Power above it")
      assert_received {:prompt, prompt}
      assert prompt =~ "80%" and prompt =~ ~s("field":{) and prompt =~ "Which to use"
    end
  end

  test "every component a model is told to choose is one the kit has" do
    names = Enum.map(Kit.catalog(), & &1["name"])

    for name <- ~w(stat grid gauge progress chart parts heatmap table kanban timeline text markdown clock countdown tabs accordion),
        do: assert(name in names)
  end
end
