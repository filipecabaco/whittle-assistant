defmodule WhittleAssistant.ManageTest do
  # One fake whittle for every test, so they don't run at once.
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn

  alias WhittleAssistant.{History, Manage, Page, Server}

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-#{System.unique_integer([:positive])}")
    assistant = System.get_env("WHITTLE_ASSISTANT_HOME")
    System.put_env("WHITTLE_ASSISTANT_HOME", home)
    test = self()

    Application.put_env(:whittle_assistant, :exec, fn args, _ ->
      send(test, {:whittle, args})
      reply(args)
    end)

    on_exit(fn ->
      File.rm_rf!(home)
      System.put_env("WHITTLE_ASSISTANT_HOME", assistant || "")
      Application.delete_env(:whittle_assistant, :exec)
    end)

    :ok
  end

  @agree String.duplicate("ab", 32)

  defp reply(["rules", "--json"]), do: {~s({"rules":[]}), 0}
  defp reply(["retro", "--json"]), do: {~s({"missed":[]}), 0}
  # What a Whittle from before these commands says.
  defp reply(["large", "--json"]), do: {"Try: whittle large, whittle large add NAME, default NAME or remove NAME", 1}
  defp reply(["check", "--json"]), do: {"There's no command called check.", 1}
  defp reply(["stats", "--json"]), do: {"1. a step on stderr\n" <> ~s({"total":0}), 0}

  # Before there were sessions, a word after stats was a model's name.
  defp reply(["stats", "sessions", "--json"]), do: {~s({"model":"sessions","total":0}), 0}
  defp reply(["stats", "session", "828", "--json"]), do: {~s({"id":"whittle-0a","requests":[]}), 0}

  defp reply(["stats", "session", "whittle-0" <> id, "--json"]) when id in ["c", "d"],
    do: {JSON.encode!(%{id: "whittle-0" <> id, title: "You are Whittle Assistant, on someone's Mac.", requests: []}), 0}

  defp reply(["stats", "session", "old", "--json"]), do: {"Try: whittle stats [MODEL] [--json] [--days N]", 1}
  defp reply(["stats", "session", _, "--json"]), do: {"There's no session like that. See: whittle stats sessions", 1}

  defp reply(["add", "emoji", "--json"]),
    do: {~s({"name":"emoji","about":"Emoji.","question":"Add emoji?","lab":false,"agree":"#{@agree}"}), 0}

  defp reply(["add", "shop", "--json"]), do: {~s({"name":"shop","about":"Shop.","question":"Add shop?","lab":true,"agree":"#{@agree}"}), 0}

  defp reply(["servers", "add", "docs", "--json", "--" | given]),
    do: {JSON.encode!(%{name: "docs", shown: Enum.join(given, " "), about: "Whittle will run this, as you:", agree: @agree}), 0}

  defp reply(["servers", "import", "--json"]),
    do:
      {JSON.encode!([
         %{
           name: "web",
           shown: "https://example.com/mcp",
           about: "Whittle will connect to:",
           agree: @agree,
           needs: ["Authorization"],
           why: nil
         },
         %{name: "old", needs: [], why: "It's of a kind Whittle doesn't speak to."}
       ]), 0}

  defp reply(["servers", "--json"]), do: {"[]", 0}
  defp reply(_), do: {"Done.\n", 0}

  defp calls(acc \\ []) do
    receive do
      {:whittle, args} -> calls([args | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "the sidebar's sections fold, and stay folded on the next page" do
    {:ok, board} = WhittleAssistant.Panel.board()
    page = Page.assistant(board, "key")

    for id <- ["chats", "panels"] do
      assert page =~ ~s(id="#{id}-label" data-section="#{id}" aria-expanded="true")
      assert page =~ ~s(aria-labelledby="#{id}-label")
      assert Page.css() =~ ".fold-#{id} .a-rail"
    end

    assert page =~ "whittle-assistant-fold-"
    assert Page.js() =~ "whittle-assistant-fold-"
  end

  test "looking after Whittle is in Settings, a tab for each part, from one icon at the sidebar's end" do
    {:ok, board} = WhittleAssistant.Panel.board()
    [_, rail_end] = board |> Page.assistant("key") |> String.split(~s(<div class="a-rail-icons">))
    assert rail_end =~ ~s(href="/settings" title="Settings")
    refute Page.assistant(board, "key") =~ ~s(href="/whittle)

    for page <- [Page.settings(board, "key"), Page.settings(board, "key", window: true)],
        tab <- ~w(settings commands tokens overview models large memory missed),
        do: assert(page =~ ~s(data-tab="#{tab}"), tab)
  end

  describe "tokens" do
    @value "made-up/Value+0123456789"

    setup do
      test = self()

      Application.put_env(:whittle_assistant, :given, fn args, line ->
        send(test, {:given, args, line})
        {"GITHUB_TOKEN is saved in your Keychain, to be given to gh.\n", 0}
      end)

      on_exit(fn -> Application.delete_env(:whittle_assistant, :given) end)
    end

    test "one's saved on Whittle's input, and is in no argument and nothing kept" do
      typed = %{"name" => "GITHUB_TOKEN", "value" => " #{@value}\n", "programs" => "gh, GLAB", "sites" => "https://api.github.com/user"}
      assert {:ok, %{"said" => said}} = Manage.token(typed)
      refute said =~ @value
      assert_received {:given, args, @value}
      assert args == ~w(secret add GITHUB_TOKEN --stdin --program gh --program glab --site api.github.com)
      assert calls() == []
      home = System.get_env("WHITTLE_ASSISTANT_HOME")
      for file <- Path.wildcard(home <> "/**/*"), File.regular?(file), do: refute(File.read!(file) =~ @value)
    end

    test "with no token typed, only what it's for changes" do
      assert {:ok, _} = Manage.token(%{"name" => "GITHUB_TOKEN", "value" => "", "programs" => "gh", "sites" => ""})
      assert {:ok, _} = Manage.token(%{"name" => "DOCS_TOKEN", "value" => "", "servers" => "docs"})
      assert calls() == [~w(secret allow GITHUB_TOKEN --only --yes --program gh), ~w(secret allow DOCS_TOKEN --only --yes --server docs)]
      refute_received {:given, _, _}
    end

    test "nothing typed can be an option, or a second line" do
      good = %{"name" => "GITHUB_TOKEN", "value" => @value, "programs" => "gh", "sites" => ""}

      for bad <- [
            %{"name" => "--yes"},
            %{"name" => "gh"},
            %{"name" => nil},
            %{"programs" => "--stdin"},
            %{"programs" => "", "sites" => ""},
            %{"sites" => "-x"},
            %{"value" => "one\ntwo-more-words"},
            %{"value" => "short"},
            %{"header" => "A: b"}
          ],
          do: assert({:error, _} = Manage.token(Map.merge(good, bad)), inspect(bad))

      refute_received {:given, _, _}
      assert {:error, _} = Manage.plan(%{"do" => "remove_token", "name" => "--all"})

      assert {:ok, %{"danger" => true, "command" => "whittle secret remove GITHUB_TOKEN"}} =
               Manage.plan(%{"do" => "remove_token", "name" => "GITHUB_TOKEN"})

      assert calls() == []
    end
  end

  test "an MCP server is added only as it was shown" do
    assert {:ok, %{"servers" => [], "claude" => [%{"name" => "web"}, _]}} = Manage.read("servers")
    calls()

    add = %{"do" => "add_server", "name" => "docs", "what" => "npx -y 'some server' --yes"}
    assert {:ok, %{"agree" => @agree, "says" => says}} = Manage.plan(add)
    assert says =~ "npx -y some server --yes" and says =~ "people you trust"
    assert {:ok, _} = Manage.act(Map.merge(add, %{"agree" => @agree, "yes" => true}))
    # What's typed comes after --, so none of it is an option.
    assert [_, ["servers", "add", "docs", "--agree", @agree, "--", "npx", "-y", "some server", "--yes"]] = calls()

    assert {:ok, %{"agree" => @agree, "says" => says}} = Manage.plan(%{"do" => "import_server", "name" => "web"})
    assert says =~ "Authorization, which isn't copied"
    assert {:error, "It's of a kind" <> _} = Manage.plan(%{"do" => "import_server", "name" => "old"})
    calls()

    for bad <- [
          %{"do" => "add_server", "name" => "--json", "what" => "x"},
          %{"do" => "add_server", "name" => "docs", "what" => ""},
          %{"do" => "add_server", "name" => "docs", "what" => "npx 'open"},
          %{"do" => "add_server", "name" => "docs", "what" => "x", "agree" => "--yes"},
          %{"do" => "import_server", "name" => "web", "agree" => "--yes"},
          %{"do" => "login_server", "name" => "--all"},
          %{"do" => "remove_server", "name" => nil}
        ],
        do: assert({:error, _} = Manage.act(Map.put(bad, "yes", true)), inspect(bad))

    assert calls() == []
    assert {:ok, %{"command" => "whittle servers login web"}} = Manage.plan(%{"do" => "login_server", "name" => "web"})
  end

  test "a section reads Whittle's commands, and an older Whittle is said for the parts it lacks" do
    assert {:ok, %{"retro" => %{"missed" => []}, "rules" => %{"rules" => []}}} = Manage.read("missed")

    assert {:ok, %{"check" => %{"error" => check}, "large" => %{"error" => large}, "stats" => %{"total" => 0}}} =
             Manage.read("overview")

    assert check =~ "newer Whittle"
    assert large =~ "newer Whittle"
    assert {:error, _} = Manage.read("nope")
  end

  test "a session is read by its id, never an option, and an older Whittle's reply isn't taken for one" do
    assert {:ok, %{"session" => %{"id" => "whittle-0a"}}} = Manage.read("session", "828")
    assert {:ok, %{"session" => %{"error" => "There's no session like that" <> _}}} = Manage.read("session", "whittle-0b")
    assert {:ok, %{"session" => %{"error" => "This needs a newer Whittle" <> _}}} = Manage.read("session", "old")
    assert {:ok, %{"sessions" => %{"error" => "This needs a newer Whittle" <> _}}} = Manage.read("overview")
    calls()

    for bad <- ["", "--days", "-1", "a b", "a\n", "../x", String.duplicate("a", 129)] do
      assert {:error, _} = Manage.read("session", bad)
    end

    assert calls() == []
  end

  test "a chat's session is called what was asked, not the prompt Whittle was sent" do
    History.answer(History.ask(nil, "why is the sky blue"), %{"kind" => "answer", "text" => "Light.", "session" => "whittle-0c"})
    assert {:ok, %{"session" => %{"title" => "why is the sky blue"}}} = Manage.read("session", "whittle-0c")
    assert {:ok, %{"session" => %{"title" => "A question from Whittle Assistant"}}} = Manage.read("session", "whittle-0d")
  end

  test "a search is words, never options" do
    Manage.read("shared", "--yes emoji -x")
    assert calls() == [["search", "--json", "emoji"]]
  end

  test "looking at a change runs nothing, and only a yes does it" do
    params = %{"do" => "orchestrator", "on" => false}
    assert {:ok, %{"command" => "whittle orchestrator off", "title" => _, "says" => _} = plan} = Manage.plan(params)
    refute Map.has_key?(plan, "args")
    assert calls() == []

    for refused <- [params, Map.put(params, "yes", "true")], do: assert({:error, _} = Manage.act(refused))
    assert calls() == []

    assert {:ok, %{"said" => "Done."}} = Manage.act(Map.put(params, "yes", true))
    assert calls() == [["orchestrator", "off"]]
  end

  test "turning auto mode on says what it still asks before, and is marked as a risk" do
    assert {:ok, %{"command" => "whittle auto on", "danger" => true, "says" => says}} = Manage.plan(%{"do" => "auto", "on" => true})
    assert says =~ "deleting"
    assert {:ok, %{"command" => "whittle auto off", "danger" => false}} = Manage.plan(%{"do" => "auto", "on" => false})
  end

  test "web searches go back to Parallel, saying what it gets" do
    assert {:ok, %{"command" => "whittle websearch parallel", "says" => says}} =
             Manage.plan(%{"do" => "websearch", "value" => "parallel"})

    assert says =~ "what agents search for"
  end

  test "only the actions it has, with arguments it has checked" do
    for bad <- [
          %{"do" => "run", "args" => ["clean"]},
          %{"do" => "remove", "name" => "--all"},
          %{"do" => "remove", "name" => "a b"},
          %{"do" => "large_effort", "name" => "qwen", "value" => "--yes"},
          %{"do" => "stats_keep", "value" => "0"},
          %{"do" => "engine_idle", "value" => "5; rm"},
          %{"do" => "websearch", "value" => "file:///etc/passwd"},
          %{"do" => "websearch", "value" => "https://searx.example/?a=$(id)"},
          %{"do" => "forget_missed", "ids" => ["--all"]},
          %{"do" => "forget_memory", "id" => "1"},
          %{"do" => "add", "name" => "emoji", "agree" => "--yes"}
        ] do
      assert {:error, _} = Manage.act(Map.put(bad, "yes", true)), inspect(bad)
    end

    assert calls() == []
  end

  test "adding shows what Whittle says, and adds only that; a lab is for the terminal" do
    assert {:ok, %{"agree" => @agree, "title" => "Add emoji?"}} = Manage.plan(%{"do" => "add", "name" => "emoji"})
    assert {:ok, _} = Manage.act(%{"do" => "add", "name" => "emoji", "agree" => @agree, "yes" => true})
    assert calls() == [["add", "emoji", "--json"], ["add", "emoji", "--agree", @agree]]

    assert {:ok, %{"terminal" => true, "command" => "whittle add shop"}} = Manage.plan(%{"do" => "add", "name" => "shop"})
    assert {:error, why} = Manage.act(%{"do" => "add", "name" => "shop", "yes" => true})
    assert why =~ "terminal"
    assert calls() == [["add", "shop", "--json"], ["add", "shop", "--json"]]
  end

  test "the page and its API are for this Mac, and the API needs the page's key" do
    key = Server.prepare(4749, write: false)

    ask = fn conn, key ->
      conn |> put_req_header("x-assistant-key", key) |> Map.put(:host, "127.0.0.1") |> Map.put(:port, 4749) |> Server.call([])
    end

    preview = fn ->
      conn(:post, "/api/whittle/preview", JSON.encode!(%{"do" => "stop"})) |> put_req_header("content-type", "application/json")
    end

    assert ask.(preview.(), "wrong").status == 403
    assert ask.(preview.(), key).status == 200
    assert ask.(conn(:get, "/whittle"), key).resp_body =~ "whittle.js"
    assert ask.(conn(:get, "/whittle.js"), key).resp_body == Page.whittle_js()

    Application.put_env(:whittle_assistant, :manage, false)
    on_exit(fn -> Application.delete_env(:whittle_assistant, :manage) end)
    assert ask.(conn(:get, "/whittle"), key).status == 404
    assert ask.(preview.(), key).status == 422
  end
end
