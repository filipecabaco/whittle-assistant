defmodule WhittleAssistant.KitTest do
  use ExUnit.Case, async: false
  import Plug.Test

  alias WhittleAssistant.{Widgets, Kit, Server}

  @result %{"type" => "result"}

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-kit-#{System.unique_integer([:positive])}")
    System.put_env("WHITTLE_WIDGETS_HOME", home)

    Application.put_env(:whittle_assistant, :exec, fn
      ["list", "--json"], _ -> {~s([{"name":"emoji","kind":"text"},{"name":"docker","kind":"cli"}]), 0}
      ["run", "--why", "--json" | _], _ -> {~s({"model":"emoji","why":"rules"}), 0}
      _, _ -> {~s({"model":"emoji","answer":"ok"}), 0}
    end)

    on_exit(fn ->
      File.rm_rf!(home)
      System.delete_env("WHITTLE_WIDGETS_HOME")
      Application.delete_env(:whittle_assistant, :exec)
    end)
  end

  test "every component's example is a view the kit takes" do
    for c <- Kit.catalog(), c["example"] do
      assert Kit.check([c["example"], @result]) == :ok, "#{c["name"]}'s example: #{inspect(Kit.check([c["example"], @result]))}"
    end

    for c <- Kit.catalog(), %{"about" => about, "view" => view} <- c["examples"] do
      assert {^about, :ok} = {about, Kit.check([view, @result])}
    end
  end

  test "each block starts with a view the kit takes" do
    for block <- Widgets.blocks(), do: assert(Kit.check(Kit.view(block, %{"request" => "r", "model" => "m"})) == :ok)
  end

  test "bindings, each and if are taken" do
    view = [
      %{
        "type" => "grid",
        "props" => %{"columns" => 2},
        "children" => [
          %{"type" => "stat", "props" => %{"label" => "Running", "value" => "{{result.view.rows.length}}"}},
          %{"type" => "progress", "props" => %{"label" => "Disk", "value" => "{{result.view.rows.0.field.Used}}"}}
        ]
      },
      %{"each" => "result.view.rows", "as" => "row", "children" => [%{"type" => "badge", "props" => %{"text" => "{{row.tag}}"}}]},
      %{"if" => "result.answer", "children" => [%{"type" => "code", "props" => %{"text" => "{{result.answer}}"}}], "else" => [@result]}
    ]

    assert Kit.check(view) == :ok
  end

  test "one row can be named by its number, either way models write it" do
    for path <- ["result.view.rows[0].fields", "result.view.rows.0.fields", "result.view.rows[0]"],
        do: assert(:ok = Kit.check([%{"each" => path, "children" => []}, @result]))

    for path <- ["rows[x]", "rows[0", "[0].title", "rows[0]title"],
        do: assert({:error, _} = Kit.check([%{"each" => path, "children" => []}, @result]))
  end

  test "it says what's wrong, and where" do
    assert {:error, "view[0]: there's no component called \"marquee\"" <> _} = Kit.check([%{"type" => "marquee"}, @result])
    assert {:error, "view[0] (card) has no prop onclick" <> _} = Kit.check([%{"type" => "card", "props" => %{"onclick" => "x"}}, @result])

    assert {:error, "view[0] (input).name is \"password\"" <> _} =
             Kit.check([%{"type" => "input", "props" => %{"name" => "password"}}, @result])

    assert {:error, "view[0]: a badge has no children."} = Kit.check([%{"type" => "badge", "children" => ["x"]}, @result])
    assert {:error, "view[0].each should be a path" <> _} = Kit.check([%{"each" => "rows; alert(1)", "children" => []}, @result])
    assert {:error, "view[0] has script" <> _} = Kit.check([%{"type" => "text", "script" => "x"}, @result])
  end

  test "rows can be searched and filtered, in a reply too, and what's wrong with a filter is said" do
    list = fn filters -> %{"type" => "list", "props" => %{"rows" => [%{"title" => "a"}], "search" => true, "filters" => filters}} end
    ok = [%{"label" => "Only failing", "key" => "tag", "is" => "failed"}, %{"label" => "State", "key" => "field.State"}]
    assert Kit.check([list.(ok), @result]) == :ok
    assert Kit.check_display([list.(ok)]) == :ok

    assert {:error, "view[0] (list).filters[0] takes one of" <> _} =
             Kit.check([list.([%{"label" => "x", "key" => "tag", "is" => "a", "not" => "b"}]), @result])

    # A field has the name its command gave it.
    assert :ok = Kit.check([list.([%{"label" => "Branch", "key" => "field.Head branch"}]), @result])
    assert {:error, _} = Kit.check([list.([%{"label" => "Branch", "key" => "field.{{x}}"}]), @result])

    assert {:error, "view[0] (list).filters[0].key should be a path" <> _} =
             Kit.check([list.([%{"label" => "x", "key" => "a b"}]), @result])

    assert {:error, "view[0] (list).filters[0] has run" <> _} =
             Kit.check([list.([%{"label" => "x", "key" => "tag", "run" => "y"}]), @result])

    assert {:error, "view[0] (list).filters should be" <> _} = Kit.check([list.("{{result.filters}}"), @result])
  end

  test "a filter can be typed in, and go by a part of a value" do
    check = fn filters ->
      Kit.check([%{"type" => "table", "props" => %{"rows" => "{{result.view.rows}}", "filters" => filters}}, @result])
    end

    repo = %{"label" => "Repository", "key" => "field.Repository"}
    owner = %{repo | "label" => "Owner"}

    assert :ok =
             check.([
               Map.put(repo, "find", true),
               Map.put(owner, "before", "/"),
               %{"label" => "Mine", "key" => "field.Repository", "before" => "/", "is" => "me"},
               %{"label" => "Second word", "key" => "title", "after" => " ", "find" => true}
             ])

    assert {:error, "view[0] (table).filters[0].find can only be true" <> _} = check.([Map.put(repo, "find", "web")])
    assert {:error, "view[0] (table).filters[0] takes one of is" <> _} = check.([Map.merge(repo, %{"find" => true, "is" => "web"})])
    assert {:error, "view[0] (table).filters[0] takes one of before" <> _} = check.([Map.merge(repo, %{"before" => "/", "after" => "/"})])
    assert {:error, "view[0] (table).filters[0].before should be" <> _} = check.([Map.put(repo, "before", "")])
    assert {:error, "view[0] (table).filters has two called \"Repository\"" <> _} = check.([repo, Map.put(repo, "find", true)])
    assert :ok = check.([repo, repo])
  end

  test "switches can start on, and go by numbers and dates; several values and ranges can be chosen" do
    check = fn filter ->
      Kit.check([%{"type" => "list", "props" => %{"filters" => [Map.merge(%{"label" => "A", "key" => "field.A"}, filter)]}}, @result])
    end

    for ok <- [
          %{"not" => "Draft", "on" => true},
          %{"above" => 100},
          %{"above" => "1.5 GB", "below" => "2 TB", "on" => false},
          %{"last" => 7},
          %{"next" => 0},
          %{"many" => true, "before" => "/"},
          %{"range" => true}
        ],
        do: assert({ok, :ok} == {ok, check.(ok)})

    assert {:error, "view[0] (list).filters[0].on is only for a switch" <> _} = check.(%{"on" => true})
    assert {:error, "view[0] (list).filters[0].on should be true or false."} = check.(%{"is" => "a", "on" => "yes"})
    assert {:error, "view[0] (list).filters[0].above should be a number" <> _} = check.(%{"above" => "a lot"})
    assert {:error, "view[0] (list).filters[0].last should be a number of days."} = check.(%{"last" => "week"})
    assert {:error, "view[0] (list).filters[0].many can only be true" <> _} = check.(%{"many" => ["a"]})
    assert {:error, "view[0] (list).filters[0] takes one of" <> _} = check.(%{"above" => 1, "is" => "a"})
  end

  test "a number is read with what's around it, as the page reads it" do
    for {text, n} <- [{"$1,200", 1200.0}, {"42%", 42.0}, {"1.5 GB", 1.5e9}, {"900 MiB", 9.0e8}, {"-.5", -0.5}, {7, 7}],
        do: assert({text, n} == {text, Kit.quantity(text)})

    for text <- ["", "3 hours", "v1.2", "2026-12-28", nil], do: assert({text, nil} == {text, Kit.quantity(text)})
  end

  test "rows can be ordered, grouped and shown some at a time, and up to 12 filters fit" do
    check = fn type, props -> Kit.check([%{"type" => type, "props" => props}, @result]) end
    many = fn n -> for i <- 1..n, do: %{"label" => "F#{i}", "key" => "tag"} end
    group = [%{"label" => "Owner", "key" => "field.Repo", "before" => "/", "on" => true}]

    assert :ok =
             check.("table", %{
               "sort" => %{"key" => "date", "down" => true},
               "group" => group,
               "page" => 25,
               "details" => true,
               "pick" => true
             })

    assert :ok = check.("list", %{"filters" => many.(12)})
    assert {:error, "view[0] (list).filters should be a list of up to 12" <> _} = check.("list", %{"filters" => many.(13)})
    assert {:error, "view[0] (table).sort should be" <> _} = check.("table", %{"sort" => "date"})
    assert {:error, "view[0] (table).sort.down is" <> _} = check.("table", %{"sort" => %{"key" => "date", "down" => "yes"}})
    assert {:error, "view[0] (table).group[0] should have" <> _} = check.("table", %{"group" => ["tag"]})
    assert {:error, "view[0] (kanban) has no prop group" <> _} = check.("kanban", %{"group" => group})
    assert {:error, "view[0] (table).page is 30" <> _} = check.("table", %{"page" => 30})
  end

  test "the changes a model is shown are for the components it has, or that were named" do
    assert Kit.changes(["table"], "newest first") =~ ~s("change":"table")
    assert Kit.changes(["stack", "kanban"], "x") =~ ~s("change":"kanban")
    refute Kit.changes(["kanban"], "x") =~ ~s("group")
    assert Kit.changes(["stat"], "x") == ""
    assert Kit.changes(["stat"], "as a line chart") =~ ~s("kind":"line")
  end

  test "a board asks one of its tree's choices, and nothing else a page sends" do
    test = self()

    Application.put_env(:whittle_assistant, :exec, fn
      ["list", "--json"], _ ->
        {~s([{"name":"docker","kind":"cli"}]), 0}

      ["run", "--why", "--json" | _], _ ->
        {~s({"model":"docker","why":"rules"}), 0}

      ["run", "--json" | args], _ ->
        send(test, {:asked, List.last(args)})
        {~s({"model":"docker","answer":"ok"}), 0}
    end)

    choice = &%{"type" => "choice", "props" => %{"options" => &1}}
    two = [%{"label" => "Running", "request" => "which run"}, %{"label" => "All", "request" => "list all"}]
    {:ok, _} = Widgets.make("which run", name: "boxes", plain: true)
    {:ok, app} = Widgets.put_view("boxes", [%{"type" => "card", "children" => [choice.(two)]}, @result])

    for {input, asked} <- [{"list all", "list all"}, {"remove them all", "which run"}, {nil, "which run"}] do
      {:ok, _} = Widgets.run(app, %{"input" => input})
      assert_received {:asked, ^asked}
    end

    assert {:error, "A reply can't hold a choice."} = Kit.check_display([choice.(two)])
    assert {:error, "The view has more than one choice" <> _} = Kit.check([choice.(two), choice.(two), @result])
    assert {:error, "view[0] (choice).options should be" <> _} = Kit.check([choice.([hd(two)]), @result])
    # What it asks can't come from an answer.
    said = %{"label" => "x", "request" => "{{result.answer}}"}
    assert {:error, "view[0] (choice).options[1].request should be" <> _} = Kit.check([choice.([hd(two), said]), @result])
  end

  test "a view must show Whittle's answer, so a change is never run unseen" do
    assert {:error, "The view needs a" <> _} = Kit.check([%{"type" => "button", "props" => %{"label" => "Go"}}])
    assert Kit.check([%{"type" => "card", "children" => [@result]}]) == :ok
  end

  test "a tree can't be too big or too deep" do
    assert {:error, _} = Kit.check([@result | List.duplicate(%{"type" => "separator"}, 500)])
    deep = Enum.reduce(1..30, @result, fn _, inner -> %{"type" => "stack", "children" => [inner]} end)
    assert {:error, _} = Kit.check([deep])
  end

  test "an app keeps its view, a new one is checked, and one made before views gets its block's" do
    {:ok, app} = Widgets.make("an emoji for a word", name: "emo")
    assert app["view"] == Kit.view("ask", app)

    mine = [
      %{"type" => "card", "props" => %{"title" => "Emoji"}, "children" => [%{"type" => "input", "props" => %{"name" => "input"}}, @result]}
    ]

    assert {:ok, %{"view" => ^mine}} = Widgets.put_view("emo", mine)
    assert {:error, _} = Widgets.put_view("emo", [%{"type" => "nope"}])
    assert {:ok, %{"view" => ^mine}} = Widgets.get("emo")

    File.write!(
      Path.join(Widgets.home(), "old.json"),
      JSON.encode!(%{"name" => "old", "block" => "board", "model" => "docker", "request" => "r"})
    )

    assert {:ok, %{"view" => [_ | _]}} = Widgets.get("old")
  end

  test "the server gives the kit and its gallery" do
    Server.prepare(4749)
    get = fn path -> conn(:get, path) |> Map.merge(%{host: "127.0.0.1", port: 4749}) |> Server.call(Server.init([])) end

    assert %{status: 200, resp_body: css} = get.("/kit.css")
    assert css =~ ~s(:root[data-theme="dark"])
    assert %{status: 200, resp_body: js} = get.("/kit.js")
    assert js =~ "WhittleKit"
    assert %{status: 200, resp_body: gallery} = get.("/kit")
    assert gallery =~ "kit-data" and gallery =~ "data-kit-theme"
  end

  test "pages ask for the kit at its version, which is kept; asked again unchanged, it's a 304" do
    Server.prepare(4749)

    get = fn path, headers ->
      Enum.reduce(headers, conn(:get, path), fn {k, v}, c -> Plug.Conn.put_req_header(c, k, v) end)
      |> Map.merge(%{host: "127.0.0.1", port: 4749})
      |> Server.call(Server.init([]))
    end

    for {file, name} <- [css: "/kit.css", js: "/kit.js", assistant_js: "/assistant.js"] do
      version = WhittleAssistant.Page.version(file)
      assert get.("/", []).resp_body =~ "#{name}?v=#{version}"

      kept = get.("#{name}?v=#{version}", [])
      assert kept.status == 200
      assert Plug.Conn.get_resp_header(kept, "cache-control") == ["public, max-age=31536000, immutable"]
      assert Plug.Conn.get_resp_header(kept, "etag") == [~s("#{version}")]

      # Any other version, or none, is checked each time.
      assert Plug.Conn.get_resp_header(get.("#{name}?v=old", []), "cache-control") == ["no-cache"]
      assert %{status: 304, resp_body: ""} = get.(name, [{"if-none-match", ~s("#{version}")}])
      assert %{status: 200} = get.(name, [{"if-none-match", ~s("old")}])
    end
  end
end
