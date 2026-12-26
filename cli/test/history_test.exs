defmodule WhittleAssistant.HistoryTest do
  use ExUnit.Case, async: false

  alias WhittleAssistant.{History, Kit, Widgets}

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-history-#{System.unique_integer([:positive])}")
    before = System.get_env("WHITTLE_ASSISTANT_HOME")
    System.put_env("WHITTLE_ASSISTANT_HOME", home)

    on_exit(fn ->
      File.rm_rf(home)
      if before, do: System.put_env("WHITTLE_ASSISTANT_HOME", before), else: System.delete_env("WHITTLE_ASSISTANT_HOME")
    end)
  end

  test "the last turns come first, earlier ones when asked, and each widget has its own" do
    for n <- 1..8, do: History.add_both("message #{n}", %{"kind" => "answer", "text" => "reply #{n}"})
    History.add_both("@clock bigger", %{"kind" => "edited", "widget" => %{"name" => "clock"}})

    assert %{"turns" => turns, "more" => true} = History.page()
    assert [%{"id" => 9} | _] = turns
    assert %{"id" => 18, "widget" => "clock"} = List.last(turns)
    assert %{"turns" => [%{"id" => 1} | _], "more" => false} = History.page(before: 9)
    assert %{"turns" => [%{"reply" => "@clock bigger"}, %{"who" => "whittle"}]} = History.page(widget: "clock")

    History.clear()
    assert %{"turns" => [], "more" => false} = History.page()
  end

  test "every change asked of a widget is kept, and goes with the next one" do
    {:ok, %{"name" => name}} = Widgets.make("battery", model: "large")
    view = [%{"type" => "heading", "props" => %{"text" => "new"}}, %{"type" => "result"}]
    asks = for n <- 1..12, do: "change #{n}"
    for ask <- asks, do: {:ok, _} = Widgets.put_view(name, view, ask)

    assert Widgets.asked(name) == asks
    {:ok, widget} = Widgets.get(name)
    prompt = WhittleAssistant.Chat.edit_prompt(widget, "take back change 2", Widgets.asked(name))
    assert prompt =~ "- change 1\n- change 2\n"
    assert prompt =~ "- change 12\n"
  end

  test "a widget's title changes, from the page or the chat, and its name stays" do
    {:ok, %{"name" => name}} = Widgets.make("battery", model: "large")

    assert {:ok, %{"title" => "Power", "name" => ^name}} = Widgets.put_title(name, "  Power ")
    assert {:error, _} = Widgets.put_title(name, " ")
    assert {:ok, %{"widget" => %{"title" => "Energy"}}} = WhittleAssistant.Chat.say("@#{name} rename to Energy")
    refute WhittleAssistant.Chat.new_title("make the title bigger")
  end

  test "pinning the large model's answer keeps what it drew, under its own title" do
    tree = [%{"type" => "card", "props" => %{"title" => "My open PRs"}, "children" => ["None."]}]
    what = %{"request" => "show my open PRs\nmake that a widget", "model" => "large", "text" => "Here.", "tree" => tree}

    assert {:ok, %{"widget" => widget}} = WhittleAssistant.Chat.pin_answer(what, nil)
    assert %{"block" => "answer", "title" => "My open PRs", "answer" => %{"tree" => ^tree, "text" => ""}} = widget
    assert {:ok, %{"answer" => %{"tree" => ^tree}}} = Widgets.get(widget["name"])
    assert {:error, _} = WhittleAssistant.Chat.pin_answer(%{what | "tree" => [%{"type" => "button"}]}, nil)
  end

  test "asking a pinned answer again keeps what was drawn in the widget and the words in the chat" do
    before = Application.get_env(:whittle_assistant, :large)
    said = fn text -> Application.put_env(:whittle_assistant, :large, fn :ask, _ -> {:ok, text} end) end

    on_exit(fn ->
      if before,
        do: Application.put_env(:whittle_assistant, :large, before),
        else: Application.delete_env(:whittle_assistant, :large)
    end)

    tree = [%{"type" => "heading", "props" => %{"text" => "PRs"}}]
    what = %{"request" => "my PRs", "model" => "large", "text" => "Here.", "tree" => tree}
    {:ok, %{"widget" => %{"name" => name, "answer" => %{"text" => ""}}}} = WhittleAssistant.Chat.pin_answer(what, nil)

    said.("The command was declined.")
    assert {:ok, %{"kind" => "answer", "text" => text}} = WhittleAssistant.Chat.say("@#{name} refresh")
    assert text =~ "declined" and text =~ "stays as it was"
    assert {:ok, %{"answer" => %{"tree" => ^tree}}} = Widgets.get(name)

    said.(~s(Found two.\n```kit\n[{"type":"text","props":{"text":"two"}}]\n```))
    assert {:ok, %{"kind" => "edited", "text" => "Found two.", "view" => [_]}} = WhittleAssistant.Chat.say("@#{name} refresh")
    assert {:ok, %{"answer" => %{"text" => "", "tree" => [%{"type" => "text"}]}}} = Widgets.get(name)
    assert Widgets.asked(name) == []
  end

  test "every new component's example is a view a reply may hold" do
    for name <- ~w(chart gauge steps checklist accordion markdown json diff tree) do
      assert %{"example" => example} = Enum.find(Kit.catalog(), &(&1["name"] == name))
      assert Kit.check_display(example) == :ok
    end
  end
end
