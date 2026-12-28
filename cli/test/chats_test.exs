defmodule WhittleAssistant.ChatsTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias WhittleAssistant.{Chat, Files, History, Large, Server, Widgets}

  # One dot, a real PNG.
  @png Base.decode64!("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-chats-#{System.unique_integer([:positive])}")
    before = System.get_env("WHITTLE_ASSISTANT_HOME")
    was = for key <- [:large, :exec], do: {key, Application.get_env(:whittle_assistant, key)}
    System.put_env("WHITTLE_ASSISTANT_HOME", home)
    me = self()

    Application.put_env(:whittle_assistant, :large, fn
      :ask, {prompt, opts} ->
        send(me, {:large, prompt, opts})
        opts[:opened] && opts[:opened].("whittle-0a")
        {:ok, "An answer."}

      :sees, nil ->
        {:ok, false}
    end)

    # No small model takes anything here.
    Application.put_env(:whittle_assistant, :exec, fn _, _ -> {~s({"model":null,"why":"No small model does that."}), 0} end)

    on_exit(fn ->
      File.rm_rf(home)
      if before, do: System.put_env("WHITTLE_ASSISTANT_HOME", before), else: System.delete_env("WHITTLE_ASSISTANT_HOME")

      for {key, value} <- was,
          do: if(value, do: Application.put_env(:whittle_assistant, key, value), else: Application.delete_env(:whittle_assistant, key))
    end)

    {:ok, home: home, key: Server.prepare(4749)}
  end

  defp api(method, path, key, body \\ nil), do: call(method, path, key, body && JSON.encode!(body), "application/json")
  defp upload(name, bytes, key), do: call(:post, "/api/files?name=" <> URI.encode_www_form(name), key, bytes, "application/octet-stream")

  defp call(method, path, key, body, type) do
    conn(method, path, body)
    |> Map.merge(%{host: "127.0.0.1", port: 4749})
    |> put_req_header("content-type", type)
    |> then(&if(key, do: put_req_header(&1, "x-assistant-key", key), else: &1))
    |> Server.call(Server.init([]))
  end

  defp json(conn), do: JSON.decode!(conn.resp_body)

  # Whittle, which picks as it's told, and answers as whichever model was picked.
  defp ran(args, picked) do
    if "--why" in args,
      do: {JSON.encode!(picked), 0},
      else: {JSON.encode!(%{status: "done", model: picked.model, answer: "Small."}), 0}
  end

  defp said(turns), do: Enum.map(turns, & &1["reply"])

  describe "the chats" do
    test "each keeps its own turns, numbered across them, the last used first" do
      %{"id" => a} = History.create("the battery\nand the disk")
      %{"id" => b} = History.create(String.duplicate("long ", 40))
      History.add_both("one", %{"text" => "1"}, b)
      History.add_both("two", %{"text" => "2"}, a)

      assert [%{"id" => ^a, "title" => "the battery", "working" => false}, %{"id" => ^b, "title" => long}] = History.list()
      assert String.length(long) <= 60 and String.ends_with?(long, "…")
      assert %{"turns" => [%{"id" => 3, "reply" => "two"}, %{"id" => 4}]} = History.page(chat: a)
      assert %{"turns" => [%{"id" => 1, "reply" => "one"}, %{"id" => 2}]} = History.page(chat: b)
      assert History.page()["turns"] |> Enum.map(& &1["id"]) == [1, 2, 3, 4]
    end

    test "the one chat of before is the first of them", %{home: home} do
      File.mkdir_p!(home)

      turns = [
        %{"id" => 7, "at" => "2026-01-01T00:00:00Z", "who" => "you", "reply" => "is docker up"},
        %{"id" => 8, "at" => "2026-01-01T00:00:01Z", "who" => "whittle", "reply" => %{"text" => "Yes"}}
      ]

      File.write!(Path.join(home, "chat.json"), JSON.encode!(turns))

      assert [%{"id" => "first", "title" => "is docker up"}] = History.list()
      assert History.page(chat: "first")["turns"] == turns
      refute File.exists?(Path.join(home, "chat.json"))
      History.add_both("more", %{"text" => "ok"}, "first")
      assert %{"id" => 10} = List.last(History.page(chat: "first")["turns"])
    end

    test "what was asked on the way to an answer is kept with the question, also before it's answered", %{key: key} do
      %{"id" => id} = History.create("push it")
      whole = String.duplicate("a long change\n", 1000)

      Application.put_env(:whittle_assistant, :large, fn
        :ask, {_, opts} ->
          :once = opts[:approve].(%{"title" => "git", "command" => "git push", "detail" => nil})
          :no = opts[:approve].(%{"title" => "Change a.txt", "command" => nil, "detail" => whole})
          {:ok, "Pushed."}

        :sees, nil ->
          {:ok, false}
      end)

      task = Task.async(fn -> api(:post, "/api/chat", key, %{"text" => "push it", "chat" => id}) end)

      answer = fn choice, title ->
        ask =
          Enum.find_value(1..200, fn _ ->
            Process.sleep(5)
            Enum.find(json(api(:get, "/api/asks", key))["asks"], &(&1["title"] == title))
          end)

        assert %{"chat" => ^id} = ask
        assert %{status: 200} = api(:post, "/api/asks/" <> URI.encode_www_form(ask["id"]), key, %{"choice" => choice})
      end

      answer.("once", "git")
      # The second is waiting by now, so the first was kept: coming back meanwhile shows it.
      Enum.find(1..200, fn _ -> Process.sleep(5) && match?([%{"title" => "Change a.txt"}], json(api(:get, "/api/asks", key))["asks"]) end)
      page = json(api(:get, "/api/chat?chat=" <> id, key))
      assert %{"working" => true, "turns" => [%{"steps" => [%{"command" => "git push", "choice" => "once"}]}]} = page

      answer.("no", "Change a.txt")
      assert %{status: 200} = Task.await(task)

      assert [%{"who" => "you", "steps" => [%{"title" => "git"}, %{"detail" => ^whole, "choice" => "no"}]}, %{"who" => "whittle"} = reply] =
               History.page(chat: id)["turns"]

      refute reply["steps"]
    end

    test "a tool allowed in a chat isn't asked about again there, and is in another", %{key: key} do
      [%{"id" => one}, %{"id" => two}] = for text <- ["test it", "test that"], do: History.create(text)
      ask = %{"title" => "vitro: Evaluate", "command" => nil, "detail" => "{}", "why" => "it may", "tool" => "vitro__evaluate"}

      Application.put_env(:whittle_assistant, :large, fn
        :ask, {_, opts} -> {:ok, inspect(for a <- [ask, ask, %{ask | "tool" => "vitro__close_page"}], do: opts[:approve].(a))}
        :sees, nil -> {:ok, false}
      end)

      waiting = fn chat ->
        Enum.find_value(1..400, fn _ ->
          Process.sleep(5)
          Enum.find(json(api(:get, "/api/asks", key))["asks"], &(&1["chat"] == chat))
        end)
      end

      say = fn ask, choice -> api(:post, "/api/asks/" <> URI.encode_www_form(ask["id"]), key, %{"choice" => choice}) end

      task = Task.async(fn -> api(:post, "/api/chat", key, %{"text" => "test it", "chat" => one}) end)
      assert %{"tool" => "vitro__evaluate"} = first = waiting.(one)
      assert %{status: 200} = say.(first, "chat")
      # The second went ahead, so what's asked next is the other tool.
      other =
        Enum.find_value(1..400, fn _ ->
          Process.sleep(5) && with(%{"tool" => "vitro__close_page"} = a <- waiting.(one), do: a, else: (_ -> nil))
        end)

      assert %{status: 200} = say.(other, "no")
      assert %{status: 200} = Task.await(task)
      assert [%{"steps" => steps}, _] = History.page(chat: one)["turns"]
      assert Enum.map(steps, & &1["choice"]) == ["chat", "auto", "no"]

      task = Task.async(fn -> api(:post, "/api/chat", key, %{"text" => "test that", "chat" => two}) end)
      for _ <- 1..3, do: say.(waiting.(two), "no") && Process.sleep(50)
      assert %{status: 200} = Task.await(task)
      assert [%{"steps" => steps}, _] = History.page(chat: two)["turns"]
      assert Enum.map(steps, & &1["choice"]) == ["no", "no", "no"]
    end

    test "only an MCP tool can be allowed for a whole chat" do
      alias WhittleAssistant.Asks
      task = Task.async(fn -> Asks.wait(%{"title" => "Run", "command" => "rm x", "chat" => "only-tools"}) end)
      ask = Enum.find_value(1..400, fn _ -> Process.sleep(5) && Enum.find(Asks.list(), &(&1["chat"] == "only-tools")) end)
      assert {:error, _} = Asks.answer(ask["id"], "chat")
      assert {:ok, _} = Asks.answer(ask["id"], "no")
      assert Task.await(task) == :no
      refute Asks.allowed?(ask)
    end

    test "what auto mode did is kept with the question, and the page is told to draw it", %{key: key} do
      %{"id" => id} = History.create("tidy up")

      Application.put_env(:whittle_assistant, :large, fn
        :ask, {_, opts} ->
          opts[:ran].(%{"title" => "Run ls", "command" => "ls", "detail" => nil, "why" => nil})
          {:ok, "Done."}

        :sees, nil ->
          {:ok, false}
      end)

      assert %{"ran" => true} = json(api(:post, "/api/chat", key, %{"text" => "tidy up", "chat" => id}))

      assert [%{"steps" => [%{"command" => "ls", "choice" => "auto"}]}, %{"reply" => reply}] = History.page(chat: id)["turns"]
      refute Map.has_key?(reply, "ran")
    end

    test "a picture a tool gave shows while it's working, is kept with the question, and goes with the chat", %{key: key, home: home} do
      %{"id" => id} = History.create("test the page")
      me = self()

      Application.put_env(:whittle_assistant, :large, fn
        :ask, {_, opts} ->
          opts[:pictured].("vitro: screenshot", @png)
          # Not a picture, whatever the tool called it.
          opts[:pictured].("vitro: notes", "words")
          send(me, {:meanwhile, json(api(:get, "/api/asks", key))["pictures"]})
          {:ok, "It looks right."}

        :sees, nil ->
          {:ok, false}
      end)

      assert %{"ran" => true} = json(api(:post, "/api/chat", key, %{"text" => "test the page", "chat" => id}))
      assert_received {:meanwhile, [%{"chat" => ^id, "title" => "vitro: screenshot", "files" => [%{"id" => file}]}]}
      assert [%{"steps" => [%{"choice" => "picture", "files" => [%{"id" => ^file}]}]}, _] = History.page(chat: id)["turns"]
      assert json(api(:get, "/api/asks", key))["pictures"] == []
      assert api(:get, "/api/files/" <> file, key).status == 200
      # It isn't sent with the next thing asked, as an attached file is.
      assert History.recent_files(id) == []

      api(:delete, "/api/chats/" <> id, key)
      assert Path.wildcard(Path.join(home, "files/#{file}*")) == []
    end

    test "a small model's change goes ahead when auto mode says so, exactly as it was shown", %{key: key} do
      me = self()

      Application.put_env(:whittle_assistant, :exec, fn args, _ ->
        send(me, {:whittle, args})

        said =
          cond do
            "--why" in args ->
              %{"model" => "docker", "why" => "x"}

            "--yes" in args ->
              %{"status" => "done", "model" => "docker", "output" => "web"}

            true ->
              %{
                "status" => "ask",
                "auto" => "start it" in args,
                "model" => "docker",
                "command" => "start",
                "target" => "web",
                "shown" => "docker start web"
              }
          end

        {JSON.encode!(said), 0}
      end)

      assert %{"result" => %{"status" => "done"}} = json(api(:post, "/api/chat", key, %{"text" => "start it"}))
      assert_received {:whittle, ["run", "--json", "--model", "docker", "--command=start", "--target=web", "--yes", "--", "start it"]}

      assert %{"result" => %{"status" => "ask"}} = json(api(:post, "/api/chat", key, %{"text" => "remove it"}))
    end

    test "they're renamed and deleted, with their files, and never by a path", %{home: home} do
      %{"id" => id} = History.create("one")
      {:ok, file} = Files.add("a.png", @png)
      History.ask(id, "see", [file])
      assert {:ok, %{"title" => "Work"}} = History.rename(id, " Work ")
      assert {:error, _} = History.rename(id, " ")
      assert {:error, _} = History.rename("nope", "x")

      File.write!(Path.join(home, "secret.json"), "[]")
      assert {:error, _} = History.remove("../secret")
      assert %{"turns" => []} = History.page(chat: "../secret")

      assert {:ok, %{"chats" => []}} = History.remove(id)
      assert Files.get([file["id"]]) == []
      assert File.ls!(Path.join(home, "chats")) == []
      # An answer that comes after it's gone doesn't bring it back.
      History.answer(id, %{"text" => "late"})
      assert History.list() == []
    end

    test "one is answered at a time in a chat, and it can't be deleted meanwhile" do
      %{"id" => id} = History.create("one")
      me = self()

      pid =
        spawn(fn ->
          History.working(id, fn ->
            send(me, :on)
            Process.sleep(:infinity)
          end)
        end)

      assert_receive :on
      assert [%{"working" => true}] = History.list()
      assert %{"working" => true} = History.page(chat: id)
      assert {:error, _} = History.working(id, fn -> :never end)
      assert {:error, _} = History.remove(id)

      # Stopped half way, it isn't waited for.
      ref = Process.monitor(pid)
      Process.exit(pid, :kill)
      assert_receive {:DOWN, ^ref, _, _, _}
      Process.sleep(50)
      refute History.working?(id)
      assert History.working(id, fn -> :now end) == :now
    end

    test "an answer keeps which of Whittle's sessions it was, even when it's too long to keep", %{key: key} do
      %{"id" => id} = json(api(:post, "/api/chats", key, %{text: "why"}))
      assert %{"session" => "whittle-0a"} = json(api(:post, "/api/chat", key, %{text: "why", chat: id}))
      assert_receive {:large, prompt, opts}
      assert "You are Whittle Assistant" <> _ = opts[:system]
      assert opts[:words] == "why" and opts[:skills] == true
      refute prompt =~ "They say: why"
      assert History.sessions() == %{"whittle-0a" => "why"}
      History.answer(id, %{"kind" => "answer", "session" => "whittle-0b", "view" => String.duplicate("x", 100_001)})
      assert [_, %{"session" => "whittle-0a"}, %{"session" => "whittle-0b"}] = said(json(api(:get, "/api/chat?chat=#{id}", key))["turns"])
    end

    test "over the API, asked and answered in one, and Raycast's in one of their own", %{key: key} do
      %{"id" => id} = json(api(:post, "/api/chats", key, %{text: "why is the sky blue"}))
      assert %{"text" => "An answer."} = json(api(:post, "/api/chat", key, %{text: "why is the sky blue", chat: id}))
      assert json(api(:get, "/api/chat?chat=#{id}", key))["turns"] |> length() == 2
      assert api(:post, "/api/chat", key, %{text: "hi", chat: "gone"}).status == 422

      api(:post, "/api/chat", key, %{text: "and why is it red"})
      assert %{"chats" => [%{"title" => "From Raycast", "id" => other}, %{"id" => ^id}]} = json(api(:get, "/api/chats", key))
      assert ["and why is it red", _] = said(json(api(:get, "/api/chat?chat=#{other}", key))["turns"])

      assert %{"title" => "Sky"} = json(api(:put, "/api/chats/#{id}", key, %{title: "Sky"}))
      page = api(:get, "/chat/#{id}", nil)
      assert page.status == 200 and page.resp_body =~ "Sky"
      assert api(:get, "/chat/new", nil).status == 200
      assert %{status: 303} = api(:get, "/chat/gone", nil)
      assert %{"chats" => [_]} = json(api(:delete, "/api/chats/#{id}", key))

      for {method, path} <- [get: "/api/chats", post: "/api/chats", delete: "/api/chats/x"],
          do: assert(api(method, path, nil).status == 403)
    end

    test "a large model's Markdown reaches the page read, as it's answered and after", %{key: key} do
      %{"id" => id} = History.create("compare")
      table = "| Was | Now |\n|---|---|\n| a | b |"

      Application.put_env(:whittle_assistant, :large, fn
        :ask, _ -> {:ok, table}
        :sees, nil -> {:ok, false}
      end)

      reply = json(api(:post, "/api/chat", key, %{"text" => "compare", "chat" => id}))
      assert %{"text" => ^table, "words" => [%{"tag" => "table"}] = words} = reply
      assert [_, %{"reply" => %{"words" => ^words}}] = json(api(:get, "/api/chat?chat=" <> id, key))["turns"]
      # It's kept as it was said.
      assert [_, %{"reply" => kept}] = History.page(chat: id)["turns"]
      refute is_map_key(kept, "words")

      assert %{"words" => ^words} = json(api(:post, "/api/markdown", key, %{"text" => table}))
      assert %{status: 403} = api(:post, "/api/markdown", nil, %{"text" => table})
    end

    test "what's said after the large model answered stays with it, unless it's plainly for a small one", %{key: key} do
      picks = fn picked -> Application.put_env(:whittle_assistant, :exec, fn args, _ -> ran(args, picked) end) end
      %{"id" => id} = History.create("the keyboard")
      say = fn text -> json(api(:post, "/api/chat", key, %{"text" => text, "chat" => id, "history" => History.said(id)})) end

      # The first message, and one after a small model answered, goes by the guess.
      picks.(%{model: "mac", plain: false})
      assert %{"model" => "mac"} = say.("how loud is it now")
      assert %{"model" => "mac"} = say.("and the battery")

      picks.(%{model: nil})
      assert %{"model" => "large"} = say.("the new keyboard isn't on my phone")
      assert_received {:large, _, _}

      picks.(%{model: "mac", plain: false})
      assert %{"model" => "large"} = say.("still seeing the default keyboard")
      assert_received {:large, prompt, _}
      assert prompt =~ "the new keyboard isn't on my phone"

      picks.(%{model: "timezone", plain: true})
      assert %{"model" => "timezone"} = say.("what time is it in tokyo")

      # A Whittle that doesn't say is taken at its word.
      picks.(%{model: nil})
      assert %{"model" => "large"} = say.("back to the keyboard")
      picks.(%{model: "mac"})
      assert %{"model" => "mac"} = say.("still seeing the default keyboard")
    end

    test "the large model goes on in the chat's session, told only what it missed, and a new one has the whole chat", %{key: key} do
      %{"id" => id} = History.create("doors")
      say = fn text -> json(api(:post, "/api/chat", key, %{"text" => text, "chat" => id})) end
      for n <- 1..10, do: History.add_both("question #{n}", %{"kind" => "answer", "model" => "mac", "text" => "reply #{n}"}, id)

      say.("/large first")
      assert_received {:large, prompt, opts}
      assert opts[:resume] == nil and opts[:system] =~ "You are Whittle Assistant"
      refute opts[:system] =~ "question"
      # More than the last few, and what's asked now isn't in it.
      assert prompt =~ "Person: question 1\nYou: reply 1\n" and prompt =~ "You: reply 10"
      refute prompt =~ "first"

      say.("/large second")
      assert_received {:large, prompt, opts}
      assert opts[:resume] == %{session: "whittle-0a", prompt: "", files: []}
      assert prompt =~ "Person: /large first\nYou: An answer."

      History.add_both("battery", %{"kind" => "answer", "model" => "mac", "text" => "80 percent"}, id)
      say.("/large third")
      assert_received {:large, _, opts}
      assert opts[:resume].prompt =~ "since your last answer" and opts[:resume].prompt =~ "Person: battery\nYou: 80 percent"
      refute opts[:resume].prompt =~ "second"
      assert %{"whittle-0a" => "/large first"} = History.sessions()
    end

    test "what doesn't fit of a long chat is said to be missing" do
      long = String.duplicate("a", 5_000)
      %{"id" => id} = History.create("long")
      for n <- 1..10, do: History.add_both("question #{n}", %{"kind" => "answer", "model" => "mac", "text" => "#{n}: " <> long}, id)
      assert {:ok, _} = WhittleAssistant.Chat.say("/large go on", [], nil, thread: History.said(id, :all))
      assert_received {:large, prompt, _}
      assert prompt =~ "more characters, not shown here" and prompt =~ ~r/\(\d+ earlier messages, not shown here\)/
      assert prompt =~ "question 10" and not (prompt =~ "question 1\n")
      assert String.length(prompt) < 25_000
    end

    test "a title from a chat is text on the page, never HTML", %{key: key} do
      api(:post, "/api/chats", key, %{text: "<img src=x onerror=alert(1)></script><b>"})
      page = api(:get, "/kit", nil).resp_body <> api(:get, "/", nil).resp_body
      refute page =~ "<img src=x"
      refute page =~ "</script><b>"
    end
  end

  describe "files" do
    test "what one is goes by its bytes, and what no model takes is turned away" do
      assert {:ok, %{"kind" => "image", "name" => "notes.txt"}} = Files.add("../../notes.txt", @png)
      assert {:ok, %{"kind" => "pdf"}} = Files.add("a.pdf", "%PDF-1.4 ...")
      assert {:ok, %{"kind" => "text", "size" => 5}} = Files.add("a.png", "hello")
      assert {:error, "a.mp4 is sound or video" <> _} = Files.add("a.mp4", <<0, 0, 0, 24, "ftypisom", 0>>)
      assert {:error, _} = Files.add("a.bin", <<1, 0, 2>>)
      assert {:error, "a.txt is empty."} = Files.add("a.txt", "")
      assert {:error, _} = Files.add("big.txt", String.duplicate("a", Files.most() + 1))
    end

    test "they need the key, and only a real id gives one", %{key: key, home: home} do
      assert upload("a.png", @png, nil).status == 403
      refute File.exists?(Path.join(home, "files"))
      assert %{"id" => id, "name" => "my dot.png"} = json(upload("my dot.png", @png, key))

      assert api(:get, "/api/files/#{id}", nil).status == 403
      whole = api(:get, "/api/files/#{id}?size=whole", key)
      assert whole.status == 200 and whole.resp_body == @png
      assert get_resp_header(whole, "content-type") == ["image/png"]
      assert get_resp_header(whole, "x-content-type-options") == ["nosniff"]
      for bad <- ["..%2Fkey", "nope", "%2e%2e%2fkey"], do: assert(api(:get, "/api/files/#{bad}", key).status == 404)

      assert Bitwise.band(File.stat!(Path.join([home, "files", id <> ".png"])).mode, 0o777) == 0o600
      assert api(:delete, "/api/files/#{id}", key).status == 200
      assert api(:get, "/api/files/#{id}", key).status == 404
    end

    test "text has no preview, and isn't served as a page", %{key: key} do
      %{"id" => id} = json(upload("a.html", "<script>alert(1)</script>", key))
      assert api(:get, "/api/files/#{id}", key).status == 404
      assert api(:get, "/api/files/#{id}?size=whole", key).status == 404
    end

    test "go to the large model with what's said, and again with the next question", %{key: key} do
      %{"id" => chat} = json(api(:post, "/api/chats", key, %{text: "x"}))
      %{"id" => dot} = json(upload("dot.png", @png, key))
      %{"id" => note} = json(upload("note.txt", "Buy milk", key))

      reply = json(api(:post, "/api/chat", key, %{text: "what is this?", chat: chat, files: [dot, note]}))
      assert %{"text" => "An answer.", "by" => "Whittle"} = reply
      refute reply["pin"]
      assert_receive {:large, _, opts}
      assert opts[:words] =~ "what is this?"
      data = Base.encode64(@png)

      assert [%{"type" => "image", "data" => ^data}, %{"type" => "resource", "resource" => %{"uri" => "note.txt", "text" => "Buy milk"}}] =
               opts[:files]

      assert [%{"files" => [%{"id" => ^dot, "name" => "dot.png"}, %{"id" => ^note}]}, _] =
               json(api(:get, "/api/chat?chat=#{chat}", key))["turns"]

      api(:post, "/api/chat", key, %{text: "and what should I buy?", chat: chat})
      assert_receive {:large, _, opts}
      assert [_, _] = opts[:files]
    end

    test "with @name, they go to the large model with the change to that widget", %{key: key} do
      %{"id" => dot} = json(upload("dot.png", @png, key))
      %{"id" => chat} = json(api(:post, "/api/chats", key, %{text: "the error"}))
      say = fn text, files -> json(api(:post, "/api/chat", key, %{text: text, chat: chat, files: files})) end
      tree = [%{"type" => "heading", "props" => %{"text" => "PRs"}}]
      data = Base.encode64(@png)

      drawn = %{"request" => "my PRs", "model" => "large", "text" => "", "tree" => tree}
      {:ok, %{"widget" => %{"name" => answer}}} = Chat.keep(drawn, nil)
      {:ok, %{"name" => looks}} = Widgets.make("my pull requests", model: "large", as: "ask", name: "looks")

      # One that shows an answer is asked again, and another has its look written again.
      for name <- [answer, looks] do
        say.("@#{name} we got this error", [dot])
        assert_receive {:large, prompt, opts}
        assert prompt =~ "we got this error" and prompt =~ "they attached dot.png"
        # Asked by name, so Whittle doesn't only read the words in it.
        assert opts[:named] == "/large "
        assert [%{"type" => "image", "data" => ^data}] = opts[:files]
      end

      # Without one, nothing's said of files.
      say.("@#{looks} we got this error again", [])
      assert_receive {:large, prompt, opts}
      refute prompt =~ "attached" or opts[:named]
      assert opts[:files] == []
    end

    test "with nothing said it's asked what they are", %{key: key} do
      %{"id" => dot} = json(upload("dot.png", @png, key))
      %{"id" => chat} = json(api(:post, "/api/chats", key, %{text: "dot.png"}))
      assert api(:post, "/api/chat", key, %{text: "", chat: chat, files: [dot]}).status == 200
      assert_receive {:large, _, opts}
      assert opts[:words] =~ "What's in this picture?"

      assert api(:post, "/api/chat", key, %{text: "hi", chat: chat, files: ["AAAAAAAAAAAAAAAA"]}).status == 422
      assert api(:post, "/api/chat", key, %{text: "hi", chat: chat, files: List.duplicate(dot, 7)}).status == 422
    end

    test "Whittle is sent the words last, on their own, then the files", %{home: home} do
      bin = Path.join(home, "bin")
      File.mkdir_p!(bin)

      File.write!(Path.join(bin, "whittle"), """
      #!/bin/sh
      read -r _ || exit; echo "{\\"id\\":1,\\"result\\":{\\"agentCapabilities\\":{\\"promptCapabilities\\":{\\"image\\":$(cat #{home}/image)}}}}"
      read -r line || exit; printf "%s\\n" "$line" > #{home}/opened; echo '{"id":2,"result":{"sessionId":"s"}}'
      read -r line || exit; printf "%s\\n" "$line" > #{home}/said
      echo '{"method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"ok"}}}}'
      echo '{"id":3,"result":{}}'
      """)

      File.chmod!(Path.join(bin, "whittle"), 0o755)
      path = System.get_env("PATH")
      System.put_env("PATH", bin <> ":" <> path)
      on_exit(fn -> System.put_env("PATH", path) end)
      Application.delete_env(:whittle_assistant, :large)

      {:ok, dot} = Files.add("dot.png", @png)
      {:ok, note} = Files.add("note.txt", "Buy milk")

      # An older Whittle takes no picture by itself, so its large model is asked by name.
      for {takes, files, words} <- [{"true", [dot], "read it"}, {"true", [note], "/large read it"}, {"false", [dot], "/large read it"}] do
        File.write!(Path.join(home, "image"), takes)
        assert {:ok, "ok"} = Large.ask("how to answer", files: Files.blocks(files), words: "read it")

        assert %{"params" => %{"prompt" => [%{"text" => "how to answer\n\nWhat they say now" <> _}, %{"text" => ^words}, %{"type" => _}]}} =
                 JSON.decode!(File.read!(Path.join(home, "said")))
      end

      assert {:ok, "ok"} = Large.ask("how to answer", words: "why?")

      assert %{"params" => %{"prompt" => [%{"text" => "how to answer\n\nWhat they say now" <> _}, %{"text" => "/large why?"}]}} =
               JSON.decode!(File.read!(Path.join(home, "said")))

      # A skill is chosen for what's said in a chat, not for how a widget is made.
      opened = fn -> get_in(JSON.decode!(File.read!(Path.join(home, "opened"))), ["params", "_meta", "whittle", "skills"]) end
      assert opened.() == false
      assert {:ok, "ok"} = Large.ask("how to answer", words: "why?", skills: true)
      assert opened.() == true

      # Whittle reads only so much of what's asked, so a long prompt goes before it, whole.
      long = String.duplicate("components ", 900) <> "the end"
      assert {:ok, "ok"} = Large.ask(long)

      assert %{"params" => %{"prompt" => [%{"text" => ^long}, %{"text" => "/large Do what's asked above."}]}} =
               JSON.decode!(File.read!(Path.join(home, "said")))
    end
  end
end
