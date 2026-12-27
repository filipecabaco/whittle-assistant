defmodule WhittleAssistantTest do
  # One home and one fake whittle for every test, so they don't run at once.
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn

  alias WhittleAssistant.{CLI, Server, Widgets}

  @models [
    %{"name" => "docker", "kind" => "cli", "draft" => nil},
    %{"name" => "emoji", "kind" => "text", "draft" => nil},
    %{"name" => "leak-guard", "kind" => "tool", "draft" => nil},
    %{"name" => "repo-stats", "kind" => "chain", "draft" => nil},
    %{"name" => "mac", "kind" => "cli", "draft" => nil},
    %{"name" => "half", "kind" => "text", "draft" => true},
    %{"name" => "assistant", "kind" => "writer", "draft" => nil}
  ]

  # What the assistant model turns a message into.
  @actions %{
    "a new panel called Work" => ~s({"do": "add-panel", "name": "Work"}),
    "put emo first" => ~s({"do": "position", "widget": "emo", "position": "first"}),
    "remove the emo widget" => ~s({"do": "remove", "widget": "emo"}),
    "delete the Work panel" => ~s({"do": "remove-panel", "panel": "Work"}),
    "move docker to the Work dashboard" => ~s({"do": "move", "widget": "docker", "panel": "Work"}),
    "make the emoji widget wide" => ~s({"do": "size", "widget": "emoji", "size": "wide"}),
    "make emo two rows tall" => ~s({"do": "size", "widget": "emo", "size": "two rows tall"}),
    "refresh docker every minute" => ~s({"do": "every", "widget": "docker", "every": "minute"})
  }

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-#{System.unique_integer([:positive])}")
    assistant = System.get_env("WHITTLE_ASSISTANT_HOME")
    System.put_env("WHITTLE_ASSISTANT_HOME", home)
    System.put_env("WHITTLE_WIDGETS_HOME", Path.join(home, "widgets"))
    test = self()

    # What whittle would print, and each call it got, with what it could read.
    Application.put_env(:whittle_assistant, :exec, fn args, folder ->
      # Only a folder the app made for pasted text; whittle's own is left alone.
      files =
        if String.starts_with?(folder, Widgets.home()),
          do: folder |> File.ls!() |> Map.new(&{&1, File.read!(Path.join(folder, &1))}),
          else: %{}

      send(test, {:whittle, args, files})
      reply(args)
    end)

    on_exit(fn ->
      File.rm_rf!(home)
      System.delete_env("WHITTLE_WIDGETS_HOME")
      System.put_env("WHITTLE_ASSISTANT_HOME", assistant)
      Application.delete_env(:whittle_assistant, :exec)
    end)

    :ok
  end

  defp reply(["list", "--json"]), do: {JSON.encode!(@models), 0}
  defp reply(["run", "--why", "--json", "--", "which docker containers are running"]), do: {~s({"model":"docker","why":"plainly"}), 0}
  defp reply(["run", "--why", "--json", "--", "an emoji for a word"]), do: {~s({"model":"emoji","why":"rules"}), 0}
  defp reply(["run", "--why", "--json", "--", "hide private things"]), do: {~s({"model":"leak-guard","why":"rules"}), 0}

  defp reply(["run", "--why", "--json", "--", "write me a poem"]),
    do: {~s({"model":null,"why":"No small model does that.","needs":"large"}), 0}

  defp reply(["run", "--why", "--json", "--", "battery and disk"]), do: {~s({"model":"mac","why":"rules"}), 0}

  defp reply(["run", "--json", "--model", "mac", "--", "battery and disk"]),
    do:
      {JSON.encode!(%{
         "status" => "done",
         "model" => "mac",
         "view" => %{"rows" => [%{"title" => "Battery", "tag" => "80%", "fields" => [["Name", "Battery"], ["Value", "80%"]]}]}
       }), 0}

  defp reply(["run", "--json", "--model", "assistant", "--", text]),
    do: {JSON.encode!(%{"model" => "assistant", "answer" => Map.get(@actions, text, ~s({"do": "none"}))}), 0}

  defp reply(["run", "--json" | _]), do: {"1. a step on stderr\n" <> ~s({"model":"m","answer":"ok"}), 0}
  defp reply(_), do: {"Try: whittle help", 1}

  # Makes an app, then forgets the calls making it took, so a test sees only its own.
  defp made(request, opts \\ []) do
    made = Widgets.make(request, opts)
    flush()
    made
  end

  defp flush do
    receive do
      {:whittle, _, _} -> flush()
    after
      0 -> :ok
    end
  end

  describe "make" do
    test "a model that runs commands is a board, named from the request" do
      assert {:ok, app} = Widgets.make("which docker containers are running")
      assert %{"name" => "docker-containers-running", "block" => "board", "model" => "docker", "every" => 30} = app
      assert {:ok, ^app} = Widgets.get("docker-containers-running")
    end

    test "a text model is a field to type in, and a tool a box to paste in" do
      assert {:ok, %{"block" => "ask", "every" => nil}} = Widgets.make("an emoji for a word")
      assert {:ok, %{"block" => "paste"}} = Widgets.make("hide private things")
    end

    test "with no small model for it and no large model to ask, nothing is made, and it says what to do" do
      assert {:error, why} = Widgets.make("write me a poem")
      assert why =~ "No small model takes that"
      assert why =~ "whittle large add"
      assert Widgets.list() == []
    end

    test "a name is checked, and an app isn't replaced" do
      assert {:error, _} = Widgets.make("an emoji for a word", name: "../../etc")
      assert {:ok, _} = Widgets.make("an emoji for a word", name: "emo")
      assert {:error, why} = Widgets.make("an emoji for a word", name: "emo")
      assert why =~ "already"
    end

    test "a model still being built isn't used, and a block must be one of three" do
      assert {:error, why} = Widgets.make("anything", model: "half")
      assert why =~ "still being built"
      assert {:error, _} = Widgets.make("an emoji for a word", as: "spreadsheet")
    end
  end

  describe "run" do
    test "a board asks what it was made from, pinned to its model" do
      {:ok, app} = made("which docker containers are running")
      assert {:ok, %{"answer" => "ok"}} = Widgets.run(app)
      assert_received {:whittle, ["run", "--json", "--model", "docker", "--", "which docker containers are running"], _}
    end

    test "what an answer settled goes back as --name=VALUE, so it can't become another option" do
      {:ok, app} = made("which docker containers are running")
      Widgets.run(app, %{"settle" => %{"command" => "stop", "target" => "--yes", "count" => 2}, "yes" => true})

      assert_received {:whittle, args, _}

      assert args == [
               "run",
               "--json",
               "--model",
               "docker",
               "--command=stop",
               "--target=--yes",
               "--count",
               "2",
               "--yes",
               "--",
               "which docker containers are running"
             ]
    end

    test "an ask app sends what was typed, after --" do
      {:ok, app} = made("an emoji for a word")
      assert {:error, _} = Widgets.run(app, %{"input" => "  "})
      Widgets.run(app, %{"input" => "--help"})
      assert_received {:whittle, ["run", "--json", "--model", "emoji", "--", "--help"], _}
    end

    test "pasted text is a file in a folder of its own, gone afterwards" do
      {:ok, app} = made("hide private things")
      Widgets.run(app, %{"text" => "mail ana@example.com"})

      assert_received {:whittle, args, %{"pasted.txt" => "mail ana@example.com"}}
      assert args == ["run", "--json", "--model", "leak-guard", "--file", "pasted.txt", "--", "hide private things"]
      assert File.ls!(Path.join(Widgets.home(), "tmp")) == []
    end

    test "pasted text is readable only by this user while whittle reads it" do
      {:ok, app} = made("hide private things")
      test = self()

      Application.put_env(:whittle_assistant, :exec, fn _args, folder ->
        send(test, {:modes, File.stat!(folder).mode, File.stat!(Path.join(folder, "pasted.txt")).mode})
        {~s({"status":"done","answer":"ok"}), 0}
      end)

      Widgets.run(app, %{"text" => "my password is hunter2"})
      assert_received {:modes, folder, file}
      assert Bitwise.band(folder, 0o777) == 0o700
      assert Bitwise.band(file, 0o777) == 0o600
    end

    test "while a board asks, asking it again waits for that answer; agreeing to a change is never shared" do
      {:ok, app} = made("which docker containers are running")
      test = self()

      Application.put_env(:whittle_assistant, :exec, fn args, _ ->
        send(test, {:whittle, args, %{}})
        Process.sleep(200)
        {~s({"status":"done","model":"docker","output":"web"}), 0}
      end)

      {:ok, once} = WhittleAssistant.Once.start_link()
      at_once = fn params -> 1..3 |> Enum.map(fn _ -> Task.async(fn -> Widgets.run(app, params) end) end) |> Task.await_many() end

      assert [{:ok, %{"output" => "web"}} = same, same, same] = at_once.(%{})
      assert_received {:whittle, _, _}
      refute_received {:whittle, _, _}

      # Once it has answered, the next asks again.
      assert {:ok, _} = Widgets.run(app)
      assert_received {:whittle, _, _}

      at_once.(%{"yes" => true})
      for _ <- 1..3, do: assert_received({:whittle, _, _})
      GenServer.stop(once)
    end
  end

  describe "server" do
    setup do
      {:ok, app} = made("an emoji for a word", name: "emo")
      {:ok, app: app, key: Server.prepare(4749)}
    end

    defp call(conn), do: Server.call(conn, Server.init([]))
    defp here(conn), do: %{conn | host: "127.0.0.1", port: 4749}

    test "its pages carry the key, and what's in an app is escaped" do
      {:ok, _} = made("an emoji for a word", name: "xss", title: "</script><b>hi")
      conn = conn(:get, "/w/xss") |> here() |> call()

      assert conn.status == 200
      refute conn.resp_body =~ "</script><b>"
      assert conn.resp_body =~ "&lt;/script&gt;&lt;b&gt;hi"
    end

    test "runs with the key", %{key: key} do
      conn =
        conn(:post, "/w/emo/run", JSON.encode!(%{input: "cat"}))
        |> here()
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-assistant-key", key)
        |> call()

      assert conn.status == 200
      assert JSON.decode!(conn.resp_body)["answer"] == "ok"
    end

    test "runs nothing without the key" do
      conn =
        conn(:post, "/w/emo/run", JSON.encode!(%{input: "cat"})) |> here() |> put_req_header("content-type", "application/json") |> call()

      assert conn.status == 403
      refute_received {:whittle, _, _}
    end

    test "turns away another site, and another host name", %{key: key} do
      other =
        conn(:post, "/w/emo/run", "{}")
        |> here()
        |> put_req_header("origin", "https://evil.example")
        |> put_req_header("x-assistant-key", key)
        |> call()

      assert other.status == 403

      rebound = conn(:get, "/w/emo") |> Map.merge(%{host: "evil.example", port: 4749}) |> call()
      assert rebound.status == 403
      refute_received {:whittle, _, _}
    end
  end

  describe "panel" do
    alias WhittleAssistant.Panel

    test "every widget shows on the first panel, made anywhere, in the order kept, 3x1 unless sized" do
      {:ok, _} = made("an emoji for a word", name: "emo")
      {:ok, _} = made("which docker containers are running", name: "docker")
      assert [%{"id" => "main", "name" => "Main", "count" => 2}] = Panel.list()
      assert Enum.map(Panel.layout(), & &1["name"]) == ["docker", "emo"]

      assert {:ok, _} = Panel.put("main", %{"order" => ["emo", "docker"], "sizes" => %{"docker" => "wide"}})

      assert [%{"name" => "emo", "size" => "3x1", "columns" => 3, "rows" => 1}, %{"name" => "docker", "size" => "6x1", "columns" => 6}] =
               Panel.layout()
    end

    test "a size is columns by rows, or a name for one" do
      {:ok, _} = made("an emoji for a word", name: "emo")

      for {given, size} <- [{"4x2", "4x2"}, {"tall", "3x2"}, {"large", "6x2"}, {"1X3", "1x3"}, {%{"columns" => 2, "rows" => 1}, "2x1"}] do
        assert {:ok, %{"sizes" => %{"emo" => ^size}}} = Panel.put("main", %{"sizes" => %{"emo" => given}})
      end

      assert [%{"size" => "2x1", "columns" => 2, "rows" => 1}] = Panel.layout()

      for bad <- ["7x1", "0x1", "3x4", "3x", "x2", "huge", 3] do
        assert {:error, _} = Panel.put("main", %{"sizes" => %{"emo" => bad}})
      end
    end

    test "panels have names, their own widgets, and keep them when one goes" do
      {:ok, _} = made("an emoji for a word", name: "emo")
      {:ok, _} = made("which docker containers are running", name: "docker")
      assert {:ok, %{"id" => "docker"}} = Panel.add("Docker")
      assert {:ok, %{"id" => "docker-2"}} = Panel.add("  Docker ")
      assert {:error, _} = Panel.add("  ")

      assert {:ok, _} = Panel.place("docker", "docker")
      assert Enum.map(Panel.layout("main"), & &1["name"]) == ["emo"]
      assert Enum.map(Panel.layout("docker"), & &1["name"]) == ["docker"]
      assert Panel.of("docker") == "docker"

      assert {:ok, %{"name" => "My Machine"}} = Panel.put("main", %{"name" => "My Machine"})
      assert {:error, _} = Panel.put("main", %{"order" => ["docker"]})

      assert {:ok, _} = Panel.remove("docker")
      assert Enum.map(Panel.layout("main"), & &1["name"]) == ["emo", "docker"]
      assert {:ok, _} = Panel.remove("docker-2")
      assert {:error, _} = Panel.remove("main")
      assert [%{"id" => "main", "name" => "My Machine"}] = Panel.list()
    end

    test "a hidden widget is off its panel, and a removed one is forgotten" do
      {:ok, _} = made("an emoji for a word", name: "emo")
      {:ok, _} = made("which docker containers are running", name: "docker")
      {:ok, _} = Panel.put("main", %{"hidden" => ["emo"], "order" => ["emo", "docker"]})

      assert Enum.map(Panel.layout(), & &1["name"]) == ["docker"]
      assert [_, %{"name" => "emo", "hidden" => true}] = Panel.layout(nil, hidden: true)
      assert [%{"count" => 1}] = Panel.list()

      {:ok, _} = Widgets.remove("emo")
      assert %{"panels" => [%{"widgets" => ["docker"], "hidden" => []}]} = Panel.path() |> File.read!() |> JSON.decode!()
    end

    test "a page's panel, its widgets and the list of panels are what each call gives, from one read" do
      {:ok, _} = made("an emoji for a word", name: "emo")
      {:ok, _} = made("which docker containers are running", name: "docker")
      {:ok, _} = Panel.add("Work")
      {:ok, _} = Panel.place("docker", "work")
      {:ok, _} = Panel.put("work", %{"hidden" => ["docker"]})

      assert {:ok, board} = Panel.board("work")

      assert board == %{
               "panel" => %{"id" => "work", "name" => "Work"},
               "widgets" => Panel.layout("work", hidden: true),
               "panels" => Panel.list(),
               "sizes" => Panel.sizes()
             }

      assert {:ok, %{"panel" => %{"id" => "main"}, "widgets" => [%{"name" => "emo"}]}} = Panel.board()
      assert Panel.board("nope") == Panel.get("nope")

      everywhere =
        for p <- Panel.list(), w <- Panel.layout(p["id"], hidden: true), do: Map.merge(w, %{"panel" => p["id"], "panel_name" => p["name"]})

      assert Panel.placed() == everywhere
      assert [%{"name" => "docker", "panel" => "work", "panel_name" => "Work", "hidden" => true}] = Panel.placed("work")
    end

    test "the panel from before names is read as the first" do
      {:ok, _} = made("an emoji for a word", name: "emo")
      {:ok, _} = made("which docker containers are running", name: "docker")
      File.write!(Panel.path(), JSON.encode!(%{"order" => ["emo"], "sizes" => %{"emo" => "wide"}, "hidden" => ["docker"]}))

      assert [%{"id" => "main", "name" => "Main", "count" => 1}] = Panel.list()
      assert [%{"name" => "emo", "size" => "6x1"}, %{"name" => "docker", "hidden" => true}] = Panel.layout(nil, hidden: true)
    end

    test "only widgets on the panel, only sizes it knows, only panels that are there" do
      {:ok, _} = made("an emoji for a word", name: "emo")
      assert {:error, _} = Panel.put("main", %{"order" => ["emo", "../x"]})
      assert {:error, _} = Panel.put("main", %{"sizes" => %{"emo" => "huge"}})
      assert {:error, _} = Panel.put("main", %{"hidden" => "emo"})
      assert {:error, _} = Panel.put("main", %{"name" => String.duplicate("x", 41)})
      assert {:error, _} = Panel.put("nope", %{})
      assert {:error, _} = Panel.place("emo", "nope")
      assert {:error, _} = Panel.place("nope", "main")
    end
  end

  describe "chat" do
    alias WhittleAssistant.Chat

    test "asks the model Whittle picks, and readings come back as stats it can pin" do
      assert {:ok, reply} = Chat.say("battery and disk")
      assert %{"kind" => "answer", "model" => "mac", "pin" => %{"model" => "mac", "request" => "battery and disk"}} = reply
      assert [%{"type" => "grid", "children" => [%{"each" => "result.view.rows"}]}] = reply["view"]
      assert reply["result"]["view"]["rows"] |> hd() |> Map.get("tag") == "80%"
    end

    test "asking for a widget makes one, and a name that's taken gets a number" do
      assert {:ok, %{"kind" => "widget", "widget" => %{"name" => "docker-containers-running"}}} =
               Chat.say("make a widget that shows which docker containers are running")

      assert {:ok, %{"widget" => %{"name" => "docker-containers-running-2"}}} = Chat.say("/widget which docker containers are running")
    end

    test "what a widget request says" do
      assert Chat.widget_request("Make me a widget showing battery and disk.") == "battery and disk"
      assert Chat.widget_request("add my open pull requests to the panel") == "my open pull requests"
      assert Chat.widget_request("which widgets do I have") == nil
    end

    test "an answer pins to the panel with the model that gave it" do
      assert {:ok, %{"widget" => %{"model" => "mac", "block" => "board"}}} = Chat.pin("battery and disk", "mac")
      assert [%{"model" => "mac"}] = Widgets.list()
    end

    test "a reply's pin is kept whole: a small model's request, or what a large one drew" do
      {:ok, %{"pin" => pin}} = Chat.say("battery and disk")
      assert {:ok, %{"widget" => %{"model" => "mac", "block" => "board"}}} = Chat.keep(pin, nil)

      tree = [%{"type" => "heading", "props" => %{"text" => "PRs"}}]
      drawn = %{"request" => "my PRs", "model" => "large", "text" => "Here.", "tree" => tree}
      assert {:ok, %{"widget" => %{"block" => "answer", "answer" => %{"tree" => ^tree}}}} = Chat.keep(drawn, nil)

      assert {:error, _} = Chat.keep(%{}, nil)
      assert {:error, _} = Chat.keep("x", nil)
    end

    test "with no small model and no large one, it says so" do
      assert {:error, why} = Chat.say("write me a poem")
      assert why =~ "large model"
    end

    test "the large model's tree is kept only if the kit can draw it, and can't run anything" do
      ok = ~s(Here.\n```kit\n[{"type":"stat","props":{"label":"Disk","value":"40%"}}]\n```)
      assert {"Here.", [%{"type" => "stat"}]} = Chat.split(ok)

      button = ~s(Here.\n```kit\n[{"type":"button","props":{"label":"x"}}]\n```)
      assert {"Here.", nil} = Chat.split(button)

      assert {"Just words.", nil} = Chat.split("Just words.")
    end

    test "@name changes a widget's look, checked first" do
      {:ok, _} = made("which docker containers are running", name: "docker")
      tree = [%{"type" => "heading", "props" => %{"text" => "Containers"}}, %{"type" => "result"}]
      Application.put_env(:whittle_assistant, :large, fn :ask, _ -> {:ok, JSON.encode!(tree)} end)
      on_exit(fn -> Application.put_env(:whittle_assistant, :large, fn _, _ -> {:error, "There's no large model in tests."} end) end)

      assert {:ok, %{"kind" => "edited"}} = Chat.say("@docker add a heading")
      assert {:ok, %{"view" => ^tree}} = Widgets.get("docker")

      Application.put_env(:whittle_assistant, :large, fn :ask, _ -> {:ok, ~s([{"type":"heading","props":{"text":"no result"}}])} end)
      assert {:error, why} = Chat.say("@docker drop the answer")
      assert why =~ "result"
    end
  end

  describe "ops" do
    alias WhittleAssistant.{Chat, Ops, Panel}

    test "a message about panels becomes an action, done with the panel's checks" do
      assert {:ok, %{"kind" => "done", "panel" => "work", "text" => "Made the panel Work."}} = Chat.say("a new panel called Work")
      assert [%{"id" => "main"}, %{"id" => "work", "name" => "Work"}] = Panel.list()
      assert_received {:whittle, ["run", "--json", "--model", "assistant", "--", "a new panel called Work"], _}
    end

    test "a widget's name is enough for the model to be asked, and it moves, sizes and goes first" do
      {:ok, _} = made("which docker containers are running", name: "docker")
      {:ok, _} = made("an emoji for a word", name: "emo")
      {:ok, _} = Panel.add("Work")

      assert {:ok, %{"kind" => "done", "highlight" => "emo"}} = Chat.say("put emo first")
      assert Enum.map(Panel.layout("main"), & &1["name"]) == ["emo", "docker"]

      assert {:ok, %{"panel" => "work"}} = Chat.say("move docker to the Work dashboard")
      assert Enum.map(Panel.layout("work"), & &1["name"]) == ["docker"]

      assert {:ok, %{"text" => text}} = Chat.say("make the emoji widget wide")
      assert text =~ "6 columns wide and 1 row tall"
      assert [%{"name" => "emo", "size" => "6x1"}] = Panel.layout("main")

      # Only the rows change; the columns stay.
      assert {:ok, %{"text" => text}} = Chat.say("make emo two rows tall")
      assert text =~ "6 columns wide and 2 rows tall"
      assert [%{"name" => "emo", "size" => "6x2"}] = Panel.layout("main")
    end

    test "words for a size and how often become numbers" do
      for {words, c, r} <- [
            {"wide", 6, nil},
            {"3 by 2", 3, 2},
            {"4x1", 4, 1},
            {"two rows tall", nil, 2},
            {"big", 6, 2},
            {"small", 2, nil},
            {"4 columns wide", 4, nil},
            {"taller", nil, 2}
          ] do
        assert {:ok, %{"columns" => ^c, "rows" => ^r}} = Ops.sized(words), words
      end

      assert {:error, _} = Ops.sized("purple")

      for {words, s} <- [
            {"minute", 60},
            {"10 seconds", 10},
            {"5 minutes", 300},
            {"hourly", 3600},
            {"half an hour", 1800},
            {"an hour", 3600},
            {"two minutes", 120},
            {"30s", 30}
          ] do
        assert {:ok, ^s} = Ops.often(words), words
      end

      assert {:error, _} = Ops.often("sometimes")
    end

    test "how often a board runs again is a setting, and its badge says so" do
      {:ok, _} = made("which docker containers are running", name: "docker")
      {:ok, _} = made("an emoji for a word", name: "emo")
      badge = %{"type" => "badge", "props" => %{"text" => "every 30 s"}}
      {:ok, _} = Widgets.put_view("docker", [%{"type" => "stack", "children" => [badge]}, %{"type" => "result"}])

      assert {:ok, %{"text" => text, "highlight" => "docker"}} = Chat.say("refresh docker every minute")
      assert text =~ "every 1 min"
      assert {:ok, %{"every" => 60, "view" => view}} = Widgets.get("docker")
      assert JSON.encode!(view) =~ "every 1 min"
      refute JSON.encode!(view) =~ "every 30 s"

      assert {:error, _} = Widgets.put_every("docker", 2)
      assert {:error, _} = Widgets.put_every("docker", "soon")
      assert {:error, _} = Widgets.put_every("emo", 60)
      assert {:ok, %{"every" => 300}} = Widgets.put_every("docker", "300")
    end

    test "removing asks first, and is done only once the person agrees" do
      {:ok, _} = made("an emoji for a word", name: "emo")
      {:ok, _} = Panel.add("Work")

      assert {:ok, %{"kind" => "confirm", "action" => action}} = Chat.say("remove the emo widget")
      assert [%{"name" => "emo"}] = Widgets.list()
      assert {:ok, %{"kind" => "done"}} = Ops.act(action, nil, yes: true)
      assert Widgets.list() == []

      assert {:ok, %{"kind" => "confirm", "action" => %{"panel" => "work"} = action}} = Chat.say("delete the Work panel")
      assert {:ok, %{"kind" => "confirm"}} = Ops.act(action, nil)
      assert length(Panel.list()) == 2
      assert {:ok, _} = Ops.act(action, nil, yes: true)
      assert [%{"id" => "main"}] = Panel.list()
    end

    test "anything else is answered as before" do
      assert {:ok, %{"kind" => "answer", "model" => "mac"}} = Chat.say("battery and disk")
      refute_received {:whittle, ["run", "--json", "--model", "assistant" | _], _}
      assert {:ok, %{"kind" => "widget"}} = Chat.say("make a widget that shows which docker containers are running")
    end

    test "names as people say them, and a name that could be two" do
      {:ok, _} = made("which docker containers are running", name: "docker-containers")
      {:ok, _} = made("which docker containers are running", name: "docker-images")
      {:ok, _} = Panel.add("My Machine")

      assert {:ok, %{"id" => "my-machine"}} = Ops.panel_named("my machine")
      assert {:ok, %{"id" => "my-machine"}} = Ops.panel_named("Machine")
      assert {:error, _} = Ops.panel_named("Work")
      assert {:ok, %{"name" => "docker-images"}} = Ops.widget_named("images")
      assert {:error, "Which one? " <> _} = Ops.widget_named("docker")
    end

    test "a position is first, last or a number" do
      for n <- ~w(a b c), do: {:ok, _} = made("an emoji for a word", name: n)
      assert {:ok, _} = Panel.position("main", "a", "last")
      assert {:ok, _} = Panel.position("main", "c", 2)
      assert Enum.map(Panel.layout(), & &1["name"]) == ["b", "c", "a"]
      assert {:error, _} = Panel.position("main", "a", 0)
      assert {:error, _} = Panel.position("main", "nope", "first")
    end
  end

  describe "api" do
    setup do
      {:ok, key: Server.prepare(4749)}
    end

    defp api(method, path, key, body \\ nil) do
      conn(method, path, body && JSON.encode!(body))
      |> Map.merge(%{host: "127.0.0.1", port: 4749})
      |> put_req_header("content-type", "application/json")
      |> then(&if(key, do: put_req_header(&1, "x-assistant-key", key), else: &1))
      |> Server.call(Server.init([]))
    end

    test "the key is written for Raycast, readable only by this user", %{key: key} do
      assert File.read!(Server.key_file()) == key
      assert File.stat!(Server.key_file()).mode |> Bitwise.band(0o777) == 0o600
    end

    test "chat, pin and change the panel, all with the key", %{key: key} do
      chat = api(:post, "/api/chat", key, %{text: "battery and disk"})
      assert chat.status == 200
      pin = JSON.decode!(chat.resp_body)["pin"]

      made = api(:post, "/api/widgets", key, pin)
      assert %{"widget" => %{"name" => name}} = JSON.decode!(made.resp_body)

      sized = api(:put, "/api/panels/main", key, %{sizes: %{name => "2x2"}})
      assert %{"panel" => %{"id" => "main"}, "widgets" => [%{"size" => "2x2", "columns" => 2, "rows" => 2}]} = JSON.decode!(sized.resp_body)

      every = api(:put, "/api/widgets/#{name}/every", key, %{every: 120})
      assert every.status == 200
      assert %{"every" => 120} = JSON.decode!(every.resp_body)
      assert api(:put, "/api/widgets/#{name}/every", key, %{every: 1}).status == 422

      assert JSON.decode!(api(:get, "/api/panel", key).resp_body)["widgets"] |> Enum.map(& &1["panel"]) == ["main"]
      assert api(:delete, "/api/widgets/#{name}", key).status == 200
      assert JSON.decode!(api(:get, "/api/panels/main", key).resp_body)["widgets"] == []
    end

    test "panels: add one, make and move widgets onto it, rename and remove it", %{key: key} do
      added = api(:post, "/api/panels", key, %{name: "My Machine"})
      assert %{"panel" => %{"id" => "my-machine"}, "panels" => [_, _]} = JSON.decode!(added.resp_body)

      made = api(:post, "/api/widgets", key, %{request: "battery and disk", panel: "my-machine"})
      assert %{"panel" => "my-machine", "widget" => %{"name" => name}} = JSON.decode!(made.resp_body)
      assert %{"widgets" => [%{"name" => ^name}]} = JSON.decode!(api(:get, "/api/panels/my-machine", key).resp_body)
      assert JSON.decode!(api(:get, "/api/panels/main", key).resp_body)["widgets"] == []

      moved = api(:post, "/api/panels/main/widgets", key, %{name: name, from: "my-machine"})
      assert %{"widgets" => [%{"name" => ^name}]} = JSON.decode!(moved.resp_body)

      assert api(:put, "/api/panels/my-machine", key, %{name: "Mac"}).status == 200
      assert api(:get, "/p/my-machine", nil).resp_body =~ ~r{<h1 id="panel-title"[^>]*>Mac</h1>}
      assert api(:delete, "/api/panels/my-machine", key).status == 200
      assert api(:get, "/p/my-machine", nil).status == 404
      assert api(:delete, "/api/panels/main", key).status == 422
      assert api(:post, "/api/widgets", key, %{request: "battery and disk", panel: "nope"}).status == 422
    end

    test "nothing without the key, and the page carries it", %{key: key} do
      assert api(:post, "/api/chat", nil, %{text: "battery and disk"}).status == 403
      assert api(:get, "/api/panel", "wrong").status == 403
      refute_received {:whittle, _, _}

      page = api(:get, "/", nil)
      assert page.status == 200
      assert page.resp_body =~ key
      assert page.resp_body =~ "/assistant.js"

      chat = api(:get, "/chat", nil)
      assert chat.status == 200
      assert chat.resp_body =~ ~s(id="view-panel" class="a-view" aria-labelledby="panel-title" hidden)
    end

    test "another site can't have the chat ask something: the question is dropped" do
      ask = fn site ->
        conn(:get, "/chat?ask=make+a+widget+that+shows+my+mail&panel=main")
        |> Map.merge(%{host: "127.0.0.1", port: 4749})
        |> then(&if(site, do: put_req_header(&1, "sec-fetch-site", site), else: &1))
        |> Server.call(Server.init([]))
      end

      for site <- ["cross-site", "same-site"] do
        away = ask.(site)
        assert away.status == 303
        assert get_resp_header(away, "location") == ["/chat?panel=main"]
      end

      # Opened from Raycast, the app or the address bar, it asks.
      for site <- ["none", "same-origin", nil], do: assert(ask.(site).status == 200)
      refute_received {:whittle, _, _}
    end

    test "no inline script runs but the theme's" do
      page = api(:get, "/", nil)
      [csp] = get_resp_header(page, "content-security-policy")
      [script_src] = Regex.run(~r/script-src [^;]*/, csp)
      refute script_src =~ "unsafe-inline"

      [inline] = Regex.run(~r{<script>(.*?)</script>}s, page.resp_body, capture: :all_but_first)
      assert script_src =~ "'sha256-#{Base.encode64(:crypto.hash(:sha256, inline))}'"
    end

    test "a busy port is skipped without stopping the caller, and the key file is only 4749's" do
      File.rm(Server.key_file())
      {:ok, held} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, busy} = :inet.port(held)
      {:ok, probe} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, open} = :inet.port(probe)
      :gen_tcp.close(probe)

      assert {:ok, pid} = Server.start([busy, open], nil)
      assert Process.alive?(self())
      refute File.exists?(Server.key_file())

      Process.unlink(pid)
      Supervisor.stop(pid)

      # With none left, it says why, and only a port that's taken is said to be.
      assert {:error, :eaddrinuse} = Server.start(busy, nil)
      assert CLI.unserved(busy, :eaddrinuse) =~ "Something else is using port #{busy}"
      refute CLI.unserved(4992, :eacces) =~ "Something else"
      assert CLI.unserved(4992, :eacces) =~ "only serves on 4749: leave out --port"
      :gen_tcp.close(held)
    end

    test "a second port, the desktop window's, is allowed too", %{key: _} do
      key = Server.prepare([4749, 51234])
      conn = conn(:get, "/api/panel") |> Map.merge(%{host: "localhost", port: 51234}) |> put_req_header("x-assistant-key", key)
      assert Server.call(conn, Server.init([])).status == 200

      other = conn(:get, "/") |> Map.merge(%{host: "127.0.0.1", port: 4750}) |> Server.call(Server.init([]))
      assert other.status == 403
    end
  end
end
