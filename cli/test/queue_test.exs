defmodule WhittleAssistant.QueueTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias WhittleAssistant.{Files, History, Queue, Server, Stop, Terminal}

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-queue-#{System.unique_integer([:positive])}")
    before = System.get_env("WHITTLE_ASSISTANT_HOME")
    was = for key <- [:large, :exec], do: {key, Application.get_env(:whittle_assistant, key)}
    System.put_env("WHITTLE_ASSISTANT_HOME", home)
    me = self()

    # Each answer waits until the test says what it is.
    Application.put_env(:whittle_assistant, :large, fn
      :ask, {prompt, opts} ->
        send(me, {:asked, self(), {prompt, opts[:words]}})

        receive do
          {:say, said} -> said
        end

      :sees, nil ->
        {:ok, false}
    end)

    Application.put_env(:whittle_assistant, :exec, fn _, _ -> {~s({"model":null,"why":"No small model does that."}), 0} end)

    on_exit(fn ->
      File.rm_rf(home)
      if before, do: System.put_env("WHITTLE_ASSISTANT_HOME", before), else: System.delete_env("WHITTLE_ASSISTANT_HOME")

      for {key, value} <- was,
          do: if(value, do: Application.put_env(:whittle_assistant, key, value), else: Application.delete_env(:whittle_assistant, key))
    end)

    {:ok, home: home, key: Server.prepare(4749), chat: History.create("first")["id"]}
  end

  defp api(method, path, key, body \\ nil) do
    conn(method, path, body && JSON.encode!(body))
    |> Map.merge(%{host: "127.0.0.1", port: 4749})
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-assistant-key", key)
    |> Server.call(Server.init([]))
  end

  defp json(conn), do: JSON.decode!(conn.resp_body)
  defp ask(key, chat, text), do: Task.async(fn -> api(:post, "/api/chat", key, %{"text" => text, "chat" => chat}) end)
  defp enqueue(key, chat, body), do: api(:post, "/api/chats/#{chat}/queue", key, body)
  defp queued(chat), do: Enum.find(History.list(), &(&1["id"] == chat))["queue"] || []
  defp said(chat), do: for(t <- History.page(chat: chat)["turns"], do: if(t["who"] == "you", do: t["reply"], else: t["reply"]["text"]))

  defp asked do
    assert_receive {:asked, pid, prompt}, 2_000
    {pid, prompt}
  end

  defp quiet(chat) do
    Enum.find(1..400, fn _ -> !History.working?(chat) || Process.sleep(5) == :never end) || flunk("It's still being answered.")
  end

  test "what's typed meanwhile waits, and goes as one message once it's answered", %{key: key, chat: chat} do
    task = ask(key, chat, "first")
    {pid, _} = asked()

    for text <- ["second", "third"], do: assert(enqueue(key, chat, %{"text" => text}).status == 200)
    assert [%{"text" => "second"}, %{"text" => "third"}] = queued(chat)
    refute_received {:asked, _, _}

    send(pid, {:say, {:ok, "One."}})
    assert %{"text" => "One."} = json(Task.await(task))
    # By the time the first is given, the rest is asked, so the page draws it.
    assert said(chat) == ["first", "One.", "second\n\nthird"]
    assert queued(chat) == []

    {pid, {prompt, words}} = asked()
    # It's told what was said before.
    assert prompt =~ "Person: first\nYou: One." and words == "second\n\nthird"
    send(pid, {:say, {:ok, "Two."}})
    quiet(chat)
    assert said(chat) == ["first", "One.", "second\n\nthird", "Two."]
  end

  test "sent now, the answer is stopped and all of it goes", %{key: key, chat: chat} do
    task = ask(key, chat, "first")
    {pid, _} = asked()
    ref = Process.monitor(pid)
    enqueue(key, chat, %{"text" => "second"})
    assert enqueue(key, chat, %{"text" => "third", "now" => true}).status == 200
    assert_receive {:DOWN, ^ref, _, _, _}

    assert %{"stopped" => "send"} = json(Task.await(task))
    {pid, _} = asked()
    assert said(chat) == ["first", "Stopped.", "second\n\nthird"]
    send(pid, {:say, {:ok, "Two."}})
    quiet(chat)
  end

  test "stopped, what's waiting stays, and goes when it's sent", %{key: key, chat: chat} do
    task = ask(key, chat, "first")
    asked()
    enqueue(key, chat, %{"text" => "second"})
    assert api(:post, "/api/chats/#{chat}/stop", key).status == 200
    assert %{"stopped" => "keep"} = json(Task.await(task))
    refute History.working?(chat)
    assert [%{"text" => "second"}] = queued(chat)
    assert %{"why" => "Nothing's being answered there."} = json(api(:post, "/api/chats/#{chat}/stop", key))

    # With nothing more typed.
    assert %{"chats" => [%{"working" => true}]} = json(enqueue(key, chat, %{"text" => "", "now" => true}))
    {pid, _} = asked()
    send(pid, {:say, {:ok, "Two."}})
    quiet(chat)
    assert said(chat) == ["first", "Stopped.", "second", "Two."]
  end

  test "after an answer that failed, what's waiting stays", %{key: key, chat: chat} do
    task = ask(key, chat, "first")
    {pid, _} = asked()
    enqueue(key, chat, %{"text" => "second"})
    send(pid, {:say, {:error, "The large model isn't running."}})
    Task.await(task)
    refute History.working?(chat)
    assert [%{"text" => "second"}] = queued(chat)
  end

  test "one can be taken out, and its files go with the chat", %{key: key, chat: chat} do
    task = ask(key, chat, "first")
    asked()
    {:ok, file} = Files.add("note.txt", "hello")
    enqueue(key, chat, %{"text" => "second", "files" => [file["id"]]})
    enqueue(key, chat, %{"text" => "third"})
    assert [%{"files" => [%{"name" => "note.txt"}]}, %{"id" => third}] = queued(chat)

    assert %{"chats" => [%{"queue" => [%{"text" => "second"}]}]} = json(api(:delete, "/api/chats/#{chat}/queue/#{third}", key))
    assert %{"why" => "That's been sent already."} = json(api(:delete, "/api/chats/#{chat}/queue/#{third}", key))

    api(:post, "/api/chats/#{chat}/stop", key)
    Task.await(task)
    History.remove(chat)
    assert Files.get([file["id"]]) == []
  end

  test "what can't be sent isn't added", %{key: key, chat: chat} do
    assert %{"why" => "That's too long." <> _} = json(enqueue(key, chat, %{"text" => String.duplicate("a", 2_001)}))
    assert %{"why" => "A file you attached" <> _} = json(enqueue(key, chat, %{"text" => "a", "files" => ["gone"]}))
    assert %{"why" => "That chat is gone."} = json(enqueue(key, "nope", %{"text" => "a"}))
    assert queued(chat) == []
  end

  test "a command, one for a widget, and what's too long together go on their own" do
    item = &%{"text" => &1, "files" => List.duplicate(%{}, &2)}
    [a, b, slash, at] = [item.("a", 0), item.("b", 0), item.("/widget disk", 0), item.("@disk wider", 0)]
    assert Queue.next([a, b, slash, at], 100) == {[a, b], [slash, at]}
    assert Queue.next([slash, a], 100) == {[slash], [a]}
    assert Queue.next([at, slash], 100) == {[at], [slash]}
    assert Queue.next([a, b], 5) == {[a], [b]}
    assert {[_], [_]} = Queue.next([item.("a", 4), item.("b", 3)], 100)
    assert Queue.next([], 100) == {[], []}
  end

  test "a stop that came too late isn't for the next answer", %{chat: chat} do
    Stop.ask(self(), "keep")
    assert History.working(chat, fn -> Stop.run(fn -> :done end) end) == :done
  end

  test "stopping ends the command it was running, and what that started", %{home: home} do
    File.mkdir_p!(home)
    file = Path.join(home, "pids")
    me = self()

    spawn(fn ->
      send(me, {:stopped, Stop.run(fn -> Terminal.run("/bin/sh", ["-c", "sleep 60 & echo $! $$ > #{file}; wait"], home) end)})
    end)
    |> then(fn pid ->
      pids =
        Enum.find_value(1..400, fn _ ->
          with({:ok, "" <> t} when t != "" <- File.read(file), do: String.split(t), else: (_ -> Process.sleep(5) && nil))
        end)

      assert [_, _] = pids
      Stop.ask(pid, "keep")
      assert_receive {:stopped, {:stopped, "keep"}}, 2_000
      alive = fn p -> match?({_, 0}, System.cmd("/bin/kill", ["-0", p], stderr_to_stdout: true)) end
      assert Enum.any?(1..400, fn _ -> not Enum.any?(pids, alive) || Process.sleep(10) == :never end)
    end)
  end
end
