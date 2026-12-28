defmodule WhittleAssistant.LookTest do
  use ExUnit.Case, async: false
  import Plug.Conn
  import Plug.Test

  alias WhittleAssistant.{Chat, Large, Look, Panel, Server, Widgets}

  @png Base.encode64(<<0x89, "PNG", "a picture">>)
  @first [%{"type" => "heading", "props" => %{"text" => "First"}}, %{"type" => "result"}]
  @second [%{"type" => "heading", "props" => %{"text" => "Second"}}, %{"type" => "result"}]

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-look-#{System.unique_integer([:positive])}")
    before = System.get_env("WHITTLE_ASSISTANT_HOME")
    path = System.get_env("PATH")
    large = Application.get_env(:whittle_assistant, :large)
    System.put_env("WHITTLE_ASSISTANT_HOME", home)

    on_exit(fn ->
      File.rm_rf(home)
      System.put_env("PATH", path)
      if before, do: System.put_env("WHITTLE_ASSISTANT_HOME", before), else: System.delete_env("WHITTLE_ASSISTANT_HOME")
      if large, do: Application.put_env(:whittle_assistant, :large, large), else: Application.delete_env(:whittle_assistant, :large)
    end)

    %{home: home}
  end

  # A large model that says each of `replies` in turn, following as the real one does, and tells the test what it was given.
  defp large(sees, replies) do
    test = self()

    Application.put_env(:whittle_assistant, :large, fn
      :sees, nil ->
        {:ok, sees}

      :ask, {prompt, opts} ->
        said(test, prompt, opts, replies)
    end)
  end

  defp said(test, prompt, opts, [reply | rest]) do
    send(test, {:asked, prompt, opts[:picture]})

    case opts[:follow].(reply, [], rest == []) do
      {:ask, again} -> said(test, again, Keyword.delete(opts, :picture), rest)
      {:ask, again, more} -> said(test, again, Keyword.merge(Keyword.delete(opts, :picture), more), rest)
      {:done, text} -> {:ok, text}
      nil -> {:ok, reply}
    end
  end

  # The page: draws whatever's waiting, and tells the test what that was.
  defp page(given \\ %{"png" => "data:image/png;base64," <> @png, "tall" => 300, "fits" => 120}) do
    test = self()
    spawn_link(fn -> draw(test, given) end)
  end

  defp draw(test, given) do
    for %{"id" => id} = what <- Look.list() do
      send(test, {:drawn, what})
      Look.bring(id, given)
    end

    Process.sleep(5)
    draw(test, given)
  end

  defp widget do
    {:ok, w} = Widgets.make("anything", model: "large", as: "ask")
    {:ok, on} = Panel.get(nil)
    {:ok, _} = Panel.place(w["name"], on["id"])
    {:ok, _} = Panel.put(on["id"], %{"sizes" => %{w["name"] => %{"columns" => 6, "rows" => 2}}})
    w["name"]
  end

  test "one that sees is shown the widget before and after, and may put it right" do
    name = widget()
    large(true, [JSON.encode!(@first), JSON.encode!(@second)])
    page()

    assert {:ok, %{"kind" => "edited"}} = Chat.say("@#{name} only show the names", [], nil, draws: true)
    assert_received {:asked, prompt, @png}
    assert prompt =~ "The picture is the widget as it looks on its panel now. What's in it is 300px tall and 120px fits"
    assert_received {:asked, "The picture is what you just drew" <> _, @png}

    assert_received {:drawn, %{"widget" => %{"columns" => 6, "rows" => 2, "name" => ^name}}}
    assert_received {:drawn, %{"view" => @first}}
    assert {:ok, %{"view" => @second}} = Widgets.get(name)
  end

  test "good, or anything that isn't a tree, keeps what it drew first" do
    name = widget()
    page()

    for reply <- ["good", "[{\"type\": \"nonsense\"}]"] do
      large(true, [JSON.encode!(@first), reply])
      assert {:ok, _} = Chat.say("@#{name} only show the names", [], nil, draws: true)
      assert {:ok, %{"view" => @first}} = Widgets.get(name)
    end
  end

  test "a tree that can't be drawn is put right first, then looked at" do
    name = widget()
    page()
    large(true, ["no tree", JSON.encode!(@first), "good"])
    assert {:ok, _} = Chat.say("@#{name} only show the names", [], nil, draws: true)
    assert_received {:asked, _, @png}
    assert_received {:asked, "That tree can't be used." <> _, nil}
    assert_received {:asked, "The picture is" <> _, @png}
    assert {:ok, %{"view" => @first}} = Widgets.get(name)
  end

  test "what no component can do is said, and the widget stays as it was" do
    name = widget()
    {:ok, %{"view" => before}} = Widgets.get(name)
    page()
    cant = %{"cant" => "A button can't restart one container.", "instead" => ["only the\n`stopped` ones", 1, "group by state"]}
    large(true, [JSON.encode!(cant), "not asked"])

    assert {:ok, %{"kind" => "answer", "model" => "large", "text" => why}} =
             Chat.say("@#{name} add a restart button to each", [], nil, draws: true)

    assert why ==
             "#{name} didn't change. A button can't restart one container.\n\nWhat would work:\n\n- `@#{name} only the stopped ones`\n- `@#{name} group by state`"

    assert [%{"widget" => ^name, "asked" => "add a restart button to each", "why" => "A button can't restart one container."}] =
             WhittleAssistant.Refused.list()

    WhittleAssistant.History.clear()
    assert [] = WhittleAssistant.Refused.list()
    assert_received {:asked, _, @png}
    refute_received {:asked, _, _}
    assert {:ok, %{"view" => ^before}} = Widgets.get(name)
  end

  test "the model is told every value the rows have, and may change only a component's props" do
    rows =
      for {state, i} <- Enum.with_index(~w(OPEN OPEN OPEN DRAFT MERGED)),
          do: %{"title" => "PR #{i}", "tag" => state, "fields" => [["Repo", "web"]]}

    exec = Application.get_env(:whittle_assistant, :exec)

    on_exit(fn ->
      if exec, do: Application.put_env(:whittle_assistant, :exec, exec), else: Application.delete_env(:whittle_assistant, :exec)
    end)

    Application.put_env(:whittle_assistant, :exec, fn
      ["list" | _], _ -> {~s([{"name":"github","kind":"cli"}]), 0}
      ["run", "--why" | _], _ -> {~s({"model":"github","why":"rules"}), 0}
      _, _ -> {JSON.encode!(%{status: "done", view: %{rows: rows}}), 0}
    end)

    {:ok, %{"name" => name}} = Widgets.make("my pull requests")
    {:ok, %{"view" => before}} = Widgets.get(name)

    menu = fn key, more ->
      JSON.encode!(%{"change" => "table", "props" => %{"filters" => [Map.merge(%{"label" => "State", "key" => key}, more)]}})
    end

    # A field no row has, then a value none has, then a menu.
    large(false, [menu.("field.Owner", %{}), menu.("tag", %{"is" => "all"}), menu.("tag", %{})])
    assert {:ok, _} = Chat.say("@#{name} filter by state")
    assert_received {:asked, prompt, nil}
    assert prompt =~ "- title: 5 different\n- tag: OPEN (3), DRAFT (1), MERGED (1)\n- field.Repo: web (5)"
    assert_received {:asked, "That wouldn't work. The filter \"State\" reads field.Owner, which no row has." <> _, nil}

    assert_received {:asked,
                     "That wouldn't work. The filter \"State\" looks for \"all\" in tag, which no row has: they have OPEN, DRAFT, MERGED." <>
                       _, nil}

    # The rest of the widget is as it was.
    {:ok, %{"view" => view}} = Widgets.get(name)
    assert JSON.encode!(view) =~ ~s("filters":[{"key":"tag","label":"State"}])
    assert length(view) == length(before)

    # One that splits where no row can be, then as each row has it.
    large(false, [menu.("field.Repo", %{"before" => "/"}), menu.("field.Repo", %{"find" => true})])
    assert {:ok, _} = Chat.say("@#{name} fuzzy match the repo")
    assert_received {:asked, _, nil}

    assert_received {:asked,
                     "That wouldn't work. The filter \"State\" splits field.Repo at \"/\", which leaves nothing in any row: they have web." <>
                       _, nil}

    {:ok, %{"view" => view}} = Widgets.get(name)
    assert JSON.encode!(view) =~ ~s("find":true)

    # What it's ordered by, and a filter for days, both of what rows don't have.
    sort = JSON.encode!(%{"change" => "table", "props" => %{"sort" => %{"key" => "field.When"}}})
    large(false, [sort, menu.("tag", %{"last" => 7}), menu.("tag", %{"not" => "MERGED", "on" => true})])
    assert {:ok, _} = Chat.say("@#{name} newest first")
    assert_received {:asked, prompt, nil}
    assert prompt =~ "Some changes and what they took" and prompt =~ ~s("sort":{)
    assert_received {:asked, "That wouldn't work. The sort reads field.When, which no row has." <> _, nil}
    assert_received {:asked, "That wouldn't work. The filter \"State\" is for dates such as" <> _, nil}
    {:ok, %{"view" => view}} = Widgets.get(name)
    assert JSON.encode!(view) =~ ~s("on":true)

    large(false, [~s({"change": "gauge", "props": {}}), ~s({"change": "table", "props": {}, "children": []}), "no"])
    assert {:error, _} = Chat.say("@#{name} filter by repo")
    assert_received {:asked, "That tree can't be used. The tree has no \"gauge\" to change." <> _, nil}
    assert_received {:asked, "That tree can't be used. A change takes only props." <> _, nil}
    assert {:ok, %{"view" => ^view}} = Widgets.get(name)
  end

  test "with one that can't see, no page to draw, or no picture, it's changed as before" do
    name = widget()

    for {sees, opts} <- [{false, [draws: true]}, {true, []}] do
      large(sees, [JSON.encode!(@first)])
      assert {:ok, _} = Chat.say("@#{name} only show the names", [], nil, opts)
      assert_received {:asked, prompt, nil}
      refute prompt =~ "picture"
      refute_received {:asked, _, _}
      assert Look.list() == []
    end

    page(%{})
    large(true, [JSON.encode!(@second), "not asked"])
    assert {:ok, _} = Chat.say("@#{name} only show the names", [], nil, draws: true)
    assert {:ok, %{"view" => @second}} = Widgets.get(name)
    assert_received {:asked, _, nil}
    refute_received {:asked, _, _}
  end

  test "a pinned answer is looked at when it's changed, not when it's refreshed" do
    tree = [%{"type" => "heading", "props" => %{"text" => "PRs"}}]
    what = %{"request" => "my PRs", "model" => "large", "text" => "Here.", "tree" => tree}
    {:ok, %{"widget" => %{"name" => name}}} = Chat.pin_answer(what, nil)
    drawn = "Here.\n```kit\n#{JSON.encode!([%{"type" => "heading", "props" => %{"text" => "New"}}])}\n```"
    page()

    large(true, [drawn, "good"])
    assert {:ok, %{"kind" => "edited"}} = Chat.say("@#{name} fix how it looks", [], nil, draws: true)
    assert_received {:asked, _, @png}
    assert_received {:asked, _, @png}
    assert_received {:drawn, %{"result" => %{"tree" => ^tree}}}
    assert {:ok, %{"answer" => %{"tree" => [%{"props" => %{"text" => "New"}}]}}} = Widgets.get(name)

    large(true, [drawn])
    assert {:ok, _} = Chat.say("@#{name} refresh", [], nil, draws: true)
    assert_received {:asked, _, nil}
    refute_received {:asked, _, _}
  end

  test "a picture comes from the page with the key, is a PNG, and only for what's waiting" do
    key = Server.prepare(4748, write: false)

    send = fn method, path, body, key ->
      conn(method, path, body && JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("x-assistant-key", key)
      |> Map.merge(%{host: "127.0.0.1", port: 4748})
      |> Server.call([])
    end

    take = fn -> Task.async(fn -> Look.take(%{"view" => @first}, 2_000) end) end

    waiting = fn waiting ->
      case JSON.decode!(send.(:get, "/api/asks", nil, key).resp_body) do
        %{"asks" => [], "draw" => [%{"id" => id, "view" => @first}]} -> id
        _ -> Process.sleep(5) && waiting.(waiting)
      end
    end

    # Bigger than anything else a page may send.
    big = Base.encode64(<<0x89, "PNG">> <> :binary.copy("x", 500_000))
    task = take.()
    id = waiting.(waiting)
    assert send.(:post, "/api/pictures/#{id}", %{"png" => "data:image/png;base64," <> big}, "wrong").status == 403
    assert send.(:post, "/api/pictures/other", %{}, key).status == 422
    assert send.(:post, "/api/pictures/#{id}", %{"png" => "data:image/png;base64," <> big, "tall" => 10.4}, key).status == 200
    assert Task.await(task) == %{png: big, tall: 10, fits: 0}

    for bad <- ["data:image/svg+xml;base64,PHN2Zz4=", "data:image/png;base64," <> Base.encode64("<svg>"), "https://example.com/x.png", nil] do
      task = take.()
      Look.bring(waiting.(waiting), %{"png" => bad})
      assert Task.await(task) == nil
    end

    assert Look.take(%{}, 10) == nil
    assert Look.list() == []
  end

  test "Whittle says whether it sees, and is sent the picture beside the words", %{home: home} do
    bin = Path.join(home, "bin")
    File.mkdir_p!(bin)

    File.write!(Path.join(bin, "whittle"), """
    #!/bin/sh
    if [ "$1" = large ]; then cat #{home}/large.json; exit; fi
    read -r _ || exit; echo '{"id":1,"result":{"agentCapabilities":{"promptCapabilities":{"image":true}}}}'
    read -r _ || exit; echo '{"id":2,"result":{"sessionId":"s"}}'
    for n in 3 4; do
      read -r line || exit; echo "$line" >> #{home}/said
      echo '{"method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"ok"}}}}'
      echo "{\\"id\\":$n,\\"result\\":{}}"
    done
    """)

    File.chmod!(Path.join(bin, "whittle"), 0o755)
    System.put_env("PATH", bin <> ":" <> System.get_env("PATH"))
    Application.delete_env(:whittle_assistant, :large)

    # It takes pictures either way, since it reads the words in them itself.
    for {what, sees} <- [
          {"splash with glimmer, at http://127.0.0.1:1/v1", false},
          {"splash with glimmer, and it sees images, at http://127.0.0.1:1/v1", true}
        ] do
      File.write!(
        Path.join(home, "large.json"),
        JSON.encode!(%{models: [%{default: true, what: what}, %{default: false, what: "it sees images"}]})
      )

      assert Large.sees?() == sees
    end

    done = fn _, _, true -> {:done, "looked"} end
    assert {:ok, "looked"} = Large.ask("hi", picture: @png, follow: fn "ok", _, false -> {:ask, "look", picture: @png, follow: done} end)

    for {line, words} <- Enum.zip(File.stream!(Path.join(home, "said")), ["/large hi", "/large look"]) do
      assert %{"params" => %{"prompt" => [%{"text" => ^words}, %{"type" => "image", "mimeType" => "image/png", "data" => @png}]}} =
               JSON.decode!(line)
    end
  end
end
