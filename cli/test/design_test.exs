defmodule WhittleAssistant.DesignTest do
  use ExUnit.Case, async: false

  alias WhittleAssistant.{Widgets, Design, Kit}

  @app %{"name" => "containers", "model" => "docker", "block" => "board", "every" => 30}

  # As whittle run --json gives them: a row per thing, its fields, and the slots screen-maker filled.
  defp row(title, tag, fields, extra \\ %{}),
    do: Map.merge(%{"title" => title, "tag" => tag, "subtitle" => nil, "date" => nil, "group" => nil, "fields" => fields}, extra)

  test "the time somewhere is a clock that keeps going on a panel, and stays the answer it was in the chat" do
    reading = fn name, value -> row(name, nil, [["Name", name], ["Value", value]]) end
    rows = [reading.("Tokyo", "00:06, Mon 28 Dec"), reading.("Difference", "Tokyo is 9 hours ahead of here")]
    answer = %{"status" => "done", "clocks" => [%{"name" => "Tokyo", "zone" => "Asia/Tokyo"}], "view" => %{"rows" => rows}}
    {:ok, answer} = Design.shape({:ok, answer})

    {tree, _} = Design.board(@app, answer)
    assert Kit.check(tree) == :ok
    assert "clock" in types(tree)
    assert JSON.encode!(tree) =~ "{{row.zone}}"
    refute "clock" in types(Design.inline(answer))

    # A Whittle that says no zones gets what it had.
    {:ok, plain} = Design.shape({:ok, Map.put(answer, "clocks", []) |> put_in(["view", "rows"], rows)})
    {tree, _} = Design.board(@app, plain)
    refute "clock" in types(tree)
  end

  @containers %{
    "status" => "done",
    "model" => "docker",
    "view" => %{
      "rows" => [
        %{
          "title" => "web",
          "tag" => "Up 3 hours",
          "subtitle" => "nginx",
          "date" => nil,
          "group" => nil,
          "fields" => [["Names", "web"], ["Image", "nginx"], ["Status", "Up 3 hours"]]
        },
        %{
          "title" => "db",
          "tag" => "Exited (1)",
          "subtitle" => "postgres",
          "date" => nil,
          "group" => nil,
          "fields" => [["Names", "db"], ["Image", "postgres"], ["Status", "Exited (1)"]]
        }
      ]
    }
  }

  defp types(tree), do: tree |> List.wrap() |> Enum.flat_map(&types_in/1)
  defp types_in(%{"type" => t} = n), do: [t | types(n["children"] || [])]
  defp types_in(%{} = n), do: types(n["children"] || [])
  defp types_in(_), do: []

  defp find(tree, type), do: tree |> List.wrap() |> Enum.find_value(&find_in(&1, type))
  defp find_in(%{"type" => type} = n, type), do: n
  defp find_in(%{} = n, type), do: find(n["children"] || [], type)
  defp find_in(_, _), do: nil

  test "a column is named after the field it holds in every row, not one that's the same in the first" do
    rows =
      for {title, flow} <- [{"macOS", "macOS"}, {"Fix the menu", "CI"}],
          do: %{
            "title" => title,
            "group" => flow,
            "tag" => "success",
            "fields" => [["Display title", title], ["Workflow name", flow], ["Conclusion", "success"]]
          }

    {tree, _} = Design.board(@app, %{"status" => "done", "view" => %{"rows" => rows}})
    assert ["Display title", "Conclusion", "Workflow name"] = for(c <- find(tree, "table")["props"]["columns"], do: c["label"])
  end

  test "a list is a count and a table, its columns named as the command named them" do
    {tree, about} = Design.board(@app, @containers)

    assert Kit.check(tree) == :ok
    assert "table" in types(tree) and "text" in types(tree)

    table = find(tree, "table")
    assert table["props"]["rows"] == "{{result.view.rows}}"

    assert table["props"]["columns"] == [
             %{"key" => "title", "label" => "Names"},
             %{"key" => "subtitle", "label" => "Image"},
             %{"key" => "tag", "label" => "Status", "badge" => true}
           ]

    assert about == "a count and a table, with Names, Image, Status"
  end

  test "a few readings, each a name and a value, are stats" do
    answer = %{"status" => "done", "view" => %{"rows" => [row("Battery", "100%", [["Name", "Battery"], ["Value", "100%"]])]}}
    {tree, about} = Design.board(@app, answer)

    assert Kit.check(tree) == :ok
    refute "table" in types(tree)
    assert "stat" in types(tree)
    assert about == "Battery as a stat"
  end

  test "what isn't an answer to draw, such as a question, takes the design's place" do
    {tree, _} = Design.board(@app, @containers)

    assert [_header, %{"if" => "result.view", "children" => designed, "else" => [%{"type" => "result"}]}] = tree
    assert "table" in types(designed)
    refute "tabs" in types(tree)
  end

  test "a widget from when the answer was also in a tab of its own loses the tabs, and keeps its design" do
    stats = %{"type" => "stat", "props" => %{"label" => "Battery", "value" => "40%"}}

    old = [
      %{"type" => "updated"},
      %{
        "type" => "tabs",
        "children" => [
          %{"type" => "tab", "props" => %{"label" => "Now"}, "children" => [stats]},
          %{"type" => "tab", "props" => %{"label" => "As Whittle said it"}, "children" => [%{"type" => "result"}]}
        ]
      }
    ]

    assert [%{"type" => "updated"}, %{"if" => "result.view", "children" => [^stats], "else" => [%{"type" => "result"}]}] =
             new = Design.untabbed(old)

    assert Kit.check(new) == :ok

    # Tabs someone made are theirs.
    mine = [%{"type" => "tabs", "children" => [%{"type" => "tab", "props" => %{"label" => "A"}, "children" => [%{"type" => "result"}]}]}]
    assert Design.untabbed(mine) == mine
  end

  test "a short list of things with a state is still a table, not stats" do
    rows = for n <- ~w(web db), do: row(n, "Up 3 hours", [["Names", n], ["Status", "Up 3 hours"]])
    {tree, _} = Design.board(@app, %{"status" => "done", "view" => %{"rows" => rows}})

    assert "table" in types(tree)
  end

  test "an answer with no rows, a question or an error keeps the block's look" do
    assert Design.board(@app, %{"status" => "done", "answer" => "ok"}) == nil
    assert Design.board(@app, %{"status" => "done", "view" => %{"rows" => []}}) == nil
    assert Design.board(@app, %{"status" => "choose", "view" => %{"rows" => [row("a", "b", [])]}}) == nil
    assert Design.board(@app, %{"status" => "error", "why" => "no"}) == nil
  end

  describe "making a board" do
    setup do
      home = Path.join(System.tmp_dir!(), "whittle-assistant-design-#{System.unique_integer([:positive])}")
      System.put_env("WHITTLE_WIDGETS_HOME", home)
      test = self()

      Application.put_env(:whittle_assistant, :exec, fn args, _ ->
        send(test, {:whittle, args})

        case args do
          ["list", "--json"] -> {~s([{"name":"docker","kind":"cli"},{"name":"emoji","kind":"text"}]), 0}
          ["run", "--why", "--json" | _] -> {~s({"model":"docker","why":"rules"}), 0}
          ["run", "--json" | _] -> {JSON.encode!(@containers), 0}
        end
      end)

      on_exit(fn ->
        File.rm_rf!(home)
        System.delete_env("WHITTLE_WIDGETS_HOME")
        Application.delete_env(:whittle_assistant, :exec)
      end)
    end

    test "asks once, without --yes, and keeps the page designed from the answer" do
      {:ok, app} = Widgets.make("which docker containers are running")

      assert_received {:whittle, ["run", "--json", "--model", "docker", "--", "which docker containers are running"]}
      assert app["designed"] =~ "table, with Names"
      assert "table" in types(app["view"])
      assert {:ok, ^app} = Widgets.get(app["name"])
    end

    test "--plain keeps the block's look, and asks nothing" do
      {:ok, app} = Widgets.make("which docker containers are running", plain: true)

      refute_received {:whittle, ["run", "--json" | _]}
      assert app["view"] == Kit.view("board", app)
      refute app["designed"]
    end

    test "design draws it again from a new answer" do
      {:ok, app} = Widgets.make("which docker containers are running", plain: true)
      {:ok, again} = Widgets.design(app["name"])

      assert "table" in types(again["view"])
      assert {:ok, ^again} = Widgets.get(app["name"])
    end
  end
end
