defmodule WhittleAssistant.ProjectsTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias WhittleAssistant.{Chat, History, Lent, Panel, Projects, Server, Widgets}

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-projects-#{System.unique_integer([:positive])}")
    before = System.get_env("WHITTLE_ASSISTANT_HOME")
    was = for key <- [:large, :exec, :choose], do: {key, Application.get_env(:whittle_assistant, key)}
    System.put_env("WHITTLE_ASSISTANT_HOME", home)
    work = Path.join(home, "work")
    File.mkdir_p!(work)
    me = self()

    Application.put_env(:whittle_assistant, :large, fn :ask, {prompt, opts} ->
      send(me, {:large, prompt, opts})
      {:ok, "An answer."}
    end)

    Application.put_env(:whittle_assistant, :exec, fn args, folder ->
      send(me, {:whittle, args, folder})
      whittle(args)
    end)

    on_exit(fn ->
      File.rm_rf(home)
      if before, do: System.put_env("WHITTLE_ASSISTANT_HOME", before), else: System.delete_env("WHITTLE_ASSISTANT_HOME")

      for {key, value} <- was,
          do: if(value, do: Application.put_env(:whittle_assistant, key, value), else: Application.delete_env(:whittle_assistant, key))
    end)

    {:ok, work: work, key: Server.prepare(4749, write: false)}
  end

  defp whittle(["memory", "--json"]) do
    long = String.duplicate("x", 5_920)

    {JSON.encode!(%{
       memories: [
         %{
           id: 9,
           kind: "decision",
           text: "Oak, not pine",
           efforts: ["kitchen-plans"],
           updated: "2026-12-20T10:00:00Z",
           source: "whittle acp"
         },
         %{id: 8, kind: "fact", text: "Something else's", efforts: ["other"], updated: "2026-12-19T10:00:00Z"},
         %{id: 7, kind: "note", text: long, efforts: ["kitchen-plans"], updated: "2026-12-18T10:00:00Z"},
         %{id: 6, kind: "note", text: "Too old to fit", efforts: ["kitchen-plans"], updated: "2026-12-17T10:00:00Z"}
       ]
     }), 0}
  end

  defp whittle(["memory", "forget", "9"]), do: {"Forgotten.\n", 0}
  defp whittle(["memory", "forget", id]), do: {"There's no memory #{id}.", 1}

  defp whittle(["run" | args]) do
    small? = List.last(args) == "git status"

    cond do
      "--why" in args and small? -> {~s({"model":"git"}), 0}
      "--why" in args -> {~s({"model":null,"why":"No small model does that."}), 0}
      true -> {~s({"status":"done","model":"git","answer":"Clean."}), 0}
    end
  end

  defp whittle(["list", "--json"]), do: {~s([{"name":"git","kind":"command"}]), 0}

  defp api(method, path, key, body \\ nil) do
    conn(method, path, body && JSON.encode!(body))
    |> Map.merge(%{host: "127.0.0.1", port: 4749})
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-assistant-key", key)
    |> Server.call(Server.init([]))
  end

  defp json(conn), do: JSON.decode!(conn.resp_body)

  defp kitchen(change) do
    {:ok, %{"id" => id}} = Projects.add("Kitchen Plans")
    {:ok, project} = Projects.put(id, change)
    project
  end

  test "a project keeps its tag when it's renamed, and takes only folders that are there", %{work: work} do
    assert {:ok, %{"id" => "kitchen-plans", "tag" => "kitchen-plans"}} = Projects.add("  Kitchen   Plans ")
    assert {:ok, %{"id" => "kitchen-plans-2"}} = Projects.add("Kitchen Plans")
    assert {:ok, %{"name" => "Oak", "tag" => "kitchen-plans"}} = Projects.put("kitchen-plans", %{"name" => "Oak"})
    assert {:ok, %{"folders" => [^work]}} = Projects.put("kitchen-plans", %{"folders" => [work, work <> "/"]})
    assert {:error, "There's no folder at /no/such."} = Projects.put("kitchen-plans", %{"folders" => ["/no/such"]})
    assert {:error, "Give a folder's full path" <> _} = Projects.put("kitchen-plans", %{"folders" => ["work"]})
    assert {:error, "The brief is 8001 characters." <> _} = Projects.put("kitchen-plans", %{"brief" => String.duplicate("a", 8_001)})
    assert {:error, "Give the project a name."} = Projects.add(" ")
  end

  test "a chat in a project works in its folder, and is told its brief and what's remembered", %{work: work} do
    kitchen(%{"brief" => "Nothing over 900 wide.", "folders" => [work]})
    assert {:ok, %{"text" => "An answer.", "pin" => pin}} = Chat.say("which wood?", [], nil, project: "kitchen-plans")

    assert_received {:large, prompt, opts}
    assert opts[:folder] == work and opts[:folders] == [] and opts[:effort] == "kitchen-plans"
    assert prompt =~ ~s(part of their project "Kitchen Plans") and prompt =~ "Nothing over 900 wide." and prompt =~ work
    assert prompt =~ "- decision #9, 2026-12-20: Oak, not pine" and prompt =~ "memory_save"
    refute prompt =~ "Something else's"
    # What doesn't fit is left out whole, and it's said.
    assert prompt =~ String.duplicate("x", 5_920)
    refute prompt =~ "Too old to fit"
    assert prompt =~ "(1 older not shown here: find them with memory_search.)"

    # Pinned, it goes on working there, and nothing is to be saved with nobody there.
    assert {:ok, %{"widget" => widget}} = Chat.keep(Map.put(pin, "text", "Oak."), nil)
    assert %{"project" => "kitchen-plans", "folder" => ^work} = widget
    Widgets.ask_again(widget["name"], nil)
    assert_received {:large, again, opts}
    assert opts[:folder] == work and again =~ "Nothing over 900 wide."
    refute again =~ "memory_save"
  end

  test "outside a project nothing of one is told, and what's saved is tagged with nothing" do
    kitchen(%{"brief" => "Nothing over 900 wide."})
    assert {:ok, _} = Chat.say("which wood?")
    assert_received {:large, prompt, opts}
    refute (prompt =~ "Kitchen" or opts[:folder]) || opts[:effort]
    assert prompt =~ "memory_save"
  end

  test "small models run in the project's folder, also once pinned", %{work: work} do
    kitchen(%{"folders" => [work]})
    assert {:ok, %{"model" => "git", "pin" => pin}} = Chat.say("git status", [], nil, project: "kitchen-plans")
    assert_received {:whittle, ["run", "--why" | _], ^work}
    assert_received {:whittle, ["run", "--json", "--model" | _], ^work}

    assert {:ok, %{"widget" => %{"folder" => ^work, "name" => name}}} = Chat.keep(pin, nil)
    {:ok, _} = Projects.remove("kitchen-plans")
    {:ok, widget} = Widgets.get(name)
    flush()
    Widgets.run(widget, %{"input" => "git status"})
    assert_received {:whittle, ["run" | _], ^work}
  end

  test "a folder that's gone is said, and never made again", %{work: work} do
    kitchen(%{"folders" => [work]})
    File.rm_rf!(work)
    assert {:error, "The folder " <> _} = Chat.say("git status", [], nil, project: "kitchen-plans")
    refute File.exists?(work)
    assert {:ok, %{"missing" => [^work]}} = Projects.page("kitchen-plans")
  end

  test "chats and panels move in and out, and stay when it's removed", %{key: key} do
    kitchen(%{})
    %{"id" => chat, "project" => "kitchen-plans"} = json(api(:post, "/api/chats", key, %{"text" => "oak?", "project" => "kitchen-plans"}))
    {:ok, %{"id" => panel}} = Panel.add("Plans")
    assert api(:put, "/api/panels/#{panel}", key, %{"project" => "kitchen-plans"}).status == 200
    assert api(:put, "/api/panels/#{panel}", key, %{"project" => "nope"}).status == 422

    page = json(api(:get, "/api/projects/kitchen-plans", key))
    assert [%{"id" => ^chat}] = page["chats"]
    assert [%{"id" => ^panel}] = page["panels"]
    assert [9, 7, 6] = Enum.map(page["memories"], & &1["id"])

    api(:post, "/api/chat", key, %{"text" => "which wood?", "chat" => chat})
    assert_received {:large, _, opts}
    assert opts[:system] =~ "Kitchen Plans"

    api(:put, "/api/chats/#{chat}", key, %{"project" => nil})
    refute History.get(chat)["project"]
    api(:put, "/api/chats/#{chat}", key, %{"project" => "kitchen-plans"})

    assert api(:delete, "/api/projects/kitchen-plans", key).status == 200
    # Another with the same name starts with nothing of this one's.
    {:ok, %{"id" => "kitchen-plans"}} = Projects.add("Kitchen Plans")
    refute History.get(chat)["project"]
    refute Enum.any?(Panel.list(), & &1["project"])
  end

  test "what a chat saved is shown with it, and can be taken back", %{key: key} do
    Application.put_env(:whittle_assistant, :large, fn :ask, {_, opts} ->
      opts[:kept].(%{"title" => "Remembered", "detail" => "Oak, not pine", "memory" => 9})
      {:ok, "Oak then."}
    end)

    %{"id" => chat} = json(api(:post, "/api/chats", key, %{"text" => "oak"}))
    assert %{"ran" => true} = json(api(:post, "/api/chat", key, %{"text" => "oak it is", "chat" => chat}))
    assert [%{"steps" => [%{"choice" => "kept", "memory" => 9, "detail" => "Oak, not pine"} = step]}, _] = History.page(chat: chat)["turns"]
    refute step["undone"]

    assert api(:delete, "/api/memories/9?chat=#{chat}", key).status == 200
    assert_received {:whittle, ["memory", "forget", "9"], _}
    assert [%{"steps" => [%{"undone" => true}]}, _] = History.page(chat: chat)["turns"]
    assert %{"why" => "There's no memory 3."} = json(api(:delete, "/api/memories/3", key))
    assert api(:delete, "/api/memories/--all", key).status == 422
  end

  # As Whittle calls the tools it's lent, with the headers it was given.
  defp mcp(%{"headers" => [%{"name" => name, "value" => value}], "url" => url}, method, params) do
    conn(:post, URI.parse(url).path, JSON.encode!(%{jsonrpc: "2.0", id: 1, method: method, params: params}))
    |> Map.merge(%{host: "127.0.0.1", port: URI.parse(url).port})
    |> put_req_header("content-type", "application/json")
    |> put_req_header(name, value)
    |> Server.call(Server.init([]))
  end

  defp tool(server, name, args) do
    %{"result" => %{"content" => [%{"text" => text}], "isError" => error?}} =
      json(mcp(server, "tools/call", %{name: name, arguments: args}))

    {error?, text}
  end

  test "the large model changes a project's brief from its chat, which shows it and can take it back", %{key: key} do
    kitchen(%{"brief" => "Pine doors.\n\nNothing over 900 wide."})
    me = self()

    Application.put_env(:whittle_assistant, :large, fn :ask, {_, opts} ->
      server = opts[:lend]
      send(me, {:lent, server})
      assert opts[:system] =~ "change_brief"
      assert %{"result" => %{"serverInfo" => %{"name" => "whittle_project"}}} = json(mcp(server, "initialize", %{}))
      assert %{"result" => %{"tools" => [%{"name" => "read_project"}, %{"name" => "change_brief"}]}} = json(mcp(server, "tools/list", %{}))
      assert {false, "Name: Kitchen Plans\nFolders: none\nThe brief is now:\nPine doors." <> _} = tool(server, "read_project", %{})
      assert {true, "The brief doesn't have that text" <> _} = tool(server, "change_brief", %{old: "Birch", new: "Oak"})
      assert {true, "That looks to have a token" <> _} = tool(server, "change_brief", %{new: "Use ghp_" <> String.duplicate("a1", 18)})
      assert {true, "The brief is 80" <> _} = tool(server, "change_brief", %{new: String.duplicate("a", 8_000)})
      assert {false, "Changed." <> _} = tool(server, "change_brief", %{old: "Pine doors.", new: "Oak doors."})
      assert {false, _} = tool(server, "change_brief", %{new: "Handles in brass."})
      {:ok, "Oak then."}
    end)

    %{"id" => chat} = json(api(:post, "/api/chats", key, %{"text" => "oak", "project" => "kitchen-plans"}))
    assert %{"ran" => true} = json(api(:post, "/api/chat", key, %{"text" => "oak it is", "chat" => chat}))
    assert Projects.get("kitchen-plans")["brief"] == "Oak doors.\n\nNothing over 900 wide.\n\nHandles in brass."

    assert [%{"steps" => [%{"choice" => "brief", "brief" => one}, %{"brief" => %{"new" => "Handles in brass."} = two}]}, _] =
             History.page(chat: chat)["turns"]

    assert %{"old" => "Pine doors.", "new" => "Oak doors."} = one

    # The later one first: an earlier one can't be put back under it.
    undo = &api(:delete, "/api/chats/#{chat}/briefs/#{&1["id"]}", key)
    assert %{"why" => "The brief has changed since" <> _} = json(undo.(one))
    assert undo.(two).status == 200 and undo.(one).status == 200
    assert Projects.get("kitchen-plans")["brief"] == "Pine doors.\n\nNothing over 900 wide."
    assert [%{"steps" => [%{"undone" => true}, %{"undone" => true}]}, _] = History.page(chat: chat)["turns"]
    assert undo.(one).status == 422

    # The token is no good once the answer's done, or for anything else.
    assert_received {:lent, server}
    assert mcp(server, "tools/list", %{}).status == 401
    assert api(:post, "/mcp", key, %{}).status == 401
  end

  test "outside a project, and with nobody there, no tools are lent", %{key: key} do
    kitchen(%{})
    %{"id" => chat} = json(api(:post, "/api/chats", key, %{"text" => "oak"}))
    api(:post, "/api/chat", key, %{"text" => "which wood?", "chat" => chat})
    assert_received {:large, prompt, opts}
    refute opts[:lend] || prompt =~ "change_brief"
    Chat.say("which wood?", [], nil, project: "kitchen-plans")
    assert_received {:large, prompt, opts}
    refute opts[:lend] || prompt =~ "change_brief"
  end

  test "a token is for one chat, while it's answered, and this run's key", %{key: key} do
    %{"headers" => [%{"value" => bearer}]} = Lent.server(key, 4749, "abc", "kitchen-plans")
    assert Lent.check(key, bearer) == :error
    assert {:ok, {"abc", "kitchen-plans"}} = History.working("abc", fn -> Lent.check(key, bearer) end)
    assert :error = History.working("abc", fn -> Lent.check("another key, as long as one is", bearer) end)
    assert Lent.check(key, nil) == :error
  end

  test "a page that was open doesn't write over what a chat changed", %{key: key} do
    kitchen(%{"brief" => "Pine."})
    {:ok, _} = Projects.change_brief("kitchen-plans", "Pine", "Oak")

    assert %{"why" => "A chat has changed the brief" <> _} =
             json(api(:put, "/api/projects/kitchen-plans", key, %{"brief" => "Pine!", "was" => "Pine."}))

    assert api(:put, "/api/projects/kitchen-plans", key, %{"brief" => "Oak!", "was" => "Oak."}).status == 200
  end

  test "the sidebar has a project's chats under it, and only the others in Chats", %{key: key} do
    kitchen(%{})
    api(:post, "/api/chats", key, %{"text" => "Which oak?", "project" => "kitchen-plans"})
    api(:post, "/api/chats", key, %{"text" => "A loose one"})

    for path <- ["/", "/projects/kitchen-plans"] do
      [_, project, chats] = String.split(api(:get, path, key).resp_body, ["data-project=\"kitchen-plans\"", "id=\"chats-label\""])
      assert project =~ ~s(<span class="a-name">Which oak?</span>)
      refute project =~ "A loose one"
      list = chats |> String.split("</ul>") |> hd()
      assert list =~ "A loose one"
      refute list =~ "Which oak?"
    end
  end

  test "the pages: one that makes a project, its own, and the sidebar's list", %{key: key} do
    kitchen(%{"brief" => "</script><b>x"})
    page = api(:get, "/projects/kitchen-plans", key).resp_body
    assert page =~ "<h1 id=\"w-title\" data-tauri-drag-region>Kitchen Plans</h1>"
    assert page =~ ~s(href="/chat/new?project=kitchen-plans")
    refute page =~ "</script><b>"
    assert api(:get, "/projects/new", key).resp_body =~ "New project"
    assert api(:get, "/projects/none", key).status == 404
    assert api(:get, "/", key).resp_body =~ ~s(href="/projects/kitchen-plans")
    assert api(:get, "/project.js", key).status == 200

    Application.put_env(:whittle_assistant, :choose, fn -> {:ok, %{"folder" => "/tmp"}} end)
    assert json(api(:post, "/api/folder", key)) == %{"folder" => "/tmp"}
  end

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end
end
