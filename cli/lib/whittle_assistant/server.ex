defmodule WhittleAssistant.Server do
  @moduledoc """
  Serves the assistant at http://127.0.0.1:4749: the panel and the chat at `/`,
  each widget at `/w/NAME`, and the JSON the page, the Raycast extension and
  the desktop app use under `/api`.

  Anyone on this Mac can reach the port, and any web page can send requests to
  it, so: it listens on 127.0.0.1 only, answers only a Host of 127.0.0.1 or
  localhost on a port it listens on (which stops DNS rebinding), turns away a
  request whose Origin is another site, and runs nothing without the key it
  made when it started. Its own pages carry the key. It's also written to `key`
  in the assistant's folder, readable only by this user, for the Raycast
  extension, as `whittle serve` keeps its key in `~/.whittle/serve-key`.

  The desktop app serves its window on a port of its own as well as on 4749
  (see `start/2`), so both are allowed.
  """

  use Plug.Router

  alias WhittleAssistant.{
    Allow,
    Asks,
    Chat,
    Files,
    History,
    Jobs,
    Kit,
    Large,
    Lent,
    Links,
    Look,
    Manage,
    Markdown,
    Page,
    Panel,
    Projects,
    Queue,
    Stop,
    Widgets
  }

  @port 4749
  @header "x-assistant-key"

  def port, do: @port

  plug(:guard)
  plug(:match)
  plug(:parse)
  plug(:dispatch)

  @doc """
  Starts serving on `ports` (one, or a list: the first is the one people use).
  It stops after `idle` minutes with no requests (nil: never). A port that's in
  use is skipped, unless it's the only one, and doesn't stop the caller.

  The key is written to `key_file/0` only when this run has 4749, since that's
  where Raycast sends it: a desktop app that finds `whittle-assistant serve`
  already on 4749 leaves serve's key alone.
  """
  def start(ports \\ @port, idle \\ 60) do
    tried = for port <- List.wrap(ports), do: {port, free(port)}
    free = for {port, :ok} <- tried, do: port
    key = prepare(free, write: false)

    started =
      for port <- free,
          {:ok, pid} <- [Bandit.start_link(plug: __MODULE__, ip: {127, 0, 0, 1}, port: port, startup_log: false)],
          do: {port, pid}

    case started do
      [] ->
        # Why the first couldn't be had: `:eaddrinuse`, or what the sandbox says of one it doesn't allow.
        {:error, Enum.find_value(tried, :eaddrinuse, fn {_, why} -> why != :ok && why end)}

      [{_, pid} | _] ->
        # Linked as the listeners are: it goes when the caller does.
        {:ok, _} = WhittleAssistant.Once.start_link()
        if List.keymember?(started, @port, 0), do: write_key(key)
        if idle, do: spawn_link(fn -> watch(idle * 60_000) end)
        {:ok, pid}
    end
  end

  # `:ok` if the port can be had, or why not. Checked first, because a listener
  # that fails to start takes the process that linked it down with it.
  defp free(port) do
    case :gen_tcp.listen(port, ip: {127, 0, 0, 1}, reuseaddr: true) do
      {:ok, socket} -> :gen_tcp.close(socket)
      {:error, why} -> why
    end
  end

  @doc """
  Makes a new key, for this run only, and notes the ports. Writes the key for
  local clients when the ports include 4749, unless `write: false`. Returns the key.
  """
  def prepare(ports, opts \\ []) do
    ports = List.wrap(ports)
    key = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    :persistent_term.put({__MODULE__, :key}, key)
    :persistent_term.put({__MODULE__, :ports}, ports)
    :persistent_term.put({__MODULE__, :touched}, :atomics.new(1, signed: true))
    if Keyword.get(opts, :write, true) and @port in ports, do: write_key(key)
    touch()
    key
  end

  @doc "Where the key is written while it serves."
  def key_file, do: Path.join(WhittleAssistant.home(), "key")

  defp write_key(key) do
    File.mkdir_p(WhittleAssistant.home())
    draft = key_file() <> ".#{System.unique_integer([:positive])}"

    # Made empty and closed to others before the key goes in, so no one can open it in between.
    with :ok <- File.write(draft, ""),
         :ok <- File.chmod(draft, 0o600),
         :ok <- File.write(draft, key),
         do: File.rename(draft, key_file())
  end

  @doc "Whether the assistant is already serving on the port."
  def serving?(port \\ @port) do
    case :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false], 1_000) do
      {:ok, socket} ->
        :gen_tcp.send(socket, "GET /health HTTP/1.1\r\nHost: 127.0.0.1:#{port}\r\nConnection: close\r\n\r\n")
        reply = receive_all(socket, "")
        :gen_tcp.close(socket)
        reply =~ "whittle-assistant"

      _ ->
        false
    end
  end

  defp receive_all(socket, acc) do
    case :gen_tcp.recv(socket, 0, 1_000) do
      {:ok, data} -> receive_all(socket, acc <> data)
      _ -> acc
    end
  end

  get "/health" do
    send_resp(conn, 200, "whittle-assistant")
  end

  get "/" do
    assistant(conn, nil, "panel")
  end

  # The same page, open on one panel.
  get "/p/:id" do
    assistant(conn, id, "panel")
  end

  # The same page, open on the chat. With ?ask=… the page sends that question as
  # soon as it loads, so a link from another site (or another port here) loses
  # the question: otherwise any page could have the chat ask what it chose.
  get "/chat" do
    if conn.query_params["ask"] && get_req_header(conn, "sec-fetch-site") in [["cross-site"], ["same-site"]] do
      query = URI.encode_query(Map.delete(conn.query_params, "ask"))
      conn |> put_resp_header("location", if(query == "", do: "/chat", else: "/chat?" <> query)) |> send_resp(303, "")
    else
      assistant(conn, conn.query_params["panel"], "chat")
    end
  end

  # The same page, open on one chat, or on a new one (/chat/new).
  get "/chat/:id" do
    if id == "new" or History.get(id),
      do: assistant(conn, nil, "chat", id),
      else: conn |> put_resp_header("location", "/chat") |> send_resp(303, "")
  end

  # A project's page, and the one that makes a project (/projects/new).
  get "/projects/:id" do
    with true <- WhittleAssistant.manage?(),
         {:ok, project} <- if(id == "new", do: {:ok, nil}, else: Projects.page(id)),
         {:ok, board} <- board(nil) do
      html(conn, Page.project(board, key(), project))
    else
      {:error, why} -> html(conn, 404, Page.missing(why))
      _ -> send_resp(conn, 404, "Not here.")
    end
  end

  # What's scheduled, and with a run's id, open on that one, as from its notification.
  get("/scheduled", do: scheduled(conn, nil))
  get("/scheduled/:id", do: scheduled(conn, id))

  # Looking after Whittle: see `WhittleAssistant.Manage`. Not where Whittle isn't a program here.
  get "/whittle" do
    with true <- WhittleAssistant.manage?(),
         {:ok, board} <- board(nil) do
      html(conn, Page.settings(board, key()))
    else
      _ -> send_resp(conn, 404, "Not here.")
    end
  end

  # From the Mac app's menu bar this is a window of its own, which asks with ?window.
  get "/settings" do
    with true <- WhittleAssistant.manage?(),
         {:ok, board} <- board(nil) do
      html(conn, Page.settings(board, key(), window: Map.has_key?(conn.query_params, "window")))
    else
      _ -> send_resp(conn, 404, "Not here.")
    end
  end

  get "/api/whittle/:section" do
    managed(conn, fn -> Manage.read(section, conn.query_params["q"] || "") end)
  end

  # What a change would do, to show before anyone agrees to it.
  post "/api/whittle/preview" do
    managed(conn, fn -> Manage.plan(conn.body_params) end)
  end

  post "/api/whittle/do" do
    managed(conn, fn -> Manage.act(conn.body_params) end)
  end

  # A token typed in Settings, or what one's for. The page never reads one back.
  post "/api/tokens" do
    managed(conn, fn -> Manage.token(conn.body_params) end)
  end

  get("/jobs.js", do: asset(conn, "text/javascript", Page.jobs_js(), Page.version(:jobs_js)))
  get("/project.js", do: asset(conn, "text/javascript", Page.project_js(), Page.version(:project_js)))
  get("/whittle.js", do: asset(conn, "text/javascript", Page.whittle_js(), Page.version(:whittle_js)))

  get "/kit" do
    with {:ok, board} <- board(nil) do
      html(conn, Page.gallery(board, key()))
    else
      {:error, why} -> html(conn, 404, Page.missing(why))
    end
  end

  # The kit is part of the binary; nothing on a page comes from anywhere else.
  get("/kit.css", do: asset(conn, "text/css", Page.css(), Page.version(:css)))
  get("/kit.js", do: asset(conn, "text/javascript", Page.js(), Page.version(:js)))
  get("/assistant.js", do: asset(conn, "text/javascript", Page.assistant_js(), Page.version(:assistant_js)))

  get "/w/:name" do
    case Widgets.get(name) do
      {:ok, widget} ->
        {:ok, panel} = panel_of(widget)
        {:ok, board} = board(panel)
        html(conn, Page.widget(widget, board, board["panel"], key()))

      {:error, why} ->
        html(conn, 404, Page.missing(why))
    end
  end

  # Where micro apps used to be.
  get "/a/:name" do
    conn |> put_resp_header("location", "/w/#{URI.encode_www_form(name)}") |> send_resp(301, "")
  end

  post "/w/:name/run" do
    keyed(conn, fn -> with {:ok, widget} <- Widgets.get(name), do: Widgets.run(widget, conn.body_params) end)
  end

  # ---- The API: the page, Raycast and the desktop app. Every call needs the key. ----

  get "/api/panels" do
    keyed(conn, fn -> {:ok, %{"panels" => Panel.list(), "sizes" => Panel.sizes()}} end)
  end

  post "/api/panels" do
    keyed(conn, fn -> with {:ok, panel} <- Panel.add(conn.body_params["name"]), do: board(panel["id"]) end)
  end

  get "/api/panels/:id" do
    keyed(conn, fn -> board(id) end)
  end

  put "/api/panels/:id" do
    keyed(conn, fn -> with {:ok, _} <- Panel.put(id, conn.body_params), do: board(id) end)
  end

  delete "/api/panels/:id" do
    keyed(conn, fn -> with {:ok, _} <- Panel.remove(id), do: {:ok, %{"panels" => Panel.list()}} end)
  end

  # Moves a widget here: {"name", "from"}, where from is the panel it leaves.
  post "/api/panels/:id/widgets" do
    keyed(conn, fn ->
      with %{"name" => name} when is_binary(name) <- conn.body_params,
           {:ok, _} <- Panel.place(name, id, conn.body_params["from"] || :all) do
        board(id)
      else
        {:error, why} -> {:error, why}
        _ -> {:error, "Say which widget."}
      end
    end)
  end

  # Every widget on every panel, each with its panel, for Raycast: panel by panel, in order.
  get "/api/panel" do
    keyed(conn, fn ->
      {:ok, %{"widgets" => Panel.placed(), "panels" => Panel.list(), "sizes" => Panel.sizes()}}
    end)
  end

  post "/api/chat" do
    keyed(conn, fn ->
      p = conn.body_params
      text = to_string(p["text"])
      files = Files.get(p["files"])

      cond do
        p["chat"] && History.get(p["chat"]) == nil -> {:error, "That chat is gone."}
        length(List.wrap(p["files"])) > length(files) -> {:error, "A file you attached is no longer kept. Attach it again."}
        length(files) > 6 -> {:error, "Attach up to 6 files at a time."}
        p["chat"] -> p["chat"] |> History.working(fn -> chat(p, text, files) end) |> then(&and_next(p["chat"], &1))
        true -> chat(p, text, files)
      end
      |> then(&with({:ok, reply} <- &1, do: {:ok, Markdown.with_words(reply)}))
    end)
  end

  # The skills a message can name after a /, besides the page's own commands: ?project=ID for those in its folders.
  get "/api/commands" do
    keyed(conn, fn ->
      with {:ok, place} <- Projects.place(conn.query_params["project"]),
           {:ok, found} <- Large.commands(place),
           do: {:ok, %{"commands" => found}}
    end)
  end

  # What was typed while a chat was being answered: {"text", "files", "panel"}. It goes once that's done. With
  # {"now": true} the answer is stopped, and all that's waiting goes.
  post "/api/chats/:id/queue" do
    keyed(conn, fn ->
      p = conn.body_params
      text = p["text"] |> to_string() |> String.trim()
      files = Files.get(p["files"])

      with :ok <- if(History.get(id), do: :ok, else: {:error, "That chat is gone."}),
           :ok <-
             if(length(List.wrap(p["files"])) > length(files),
               do: {:error, "A file you attached is no longer kept. Attach it again."},
               else: :ok
             ),
           :ok <- if(length(files) > 6, do: {:error, "Attach up to 6 files at a time."}, else: :ok),
           :ok <- if(byte_size(text) > Chat.most(), do: {:error, "That's too long. Keep it under #{Chat.most()} characters."}, else: :ok),
           :ok <- if(text == "" and files == [], do: :ok, else: Queue.add(id, text, files, p["panel"])) do
        if p["now"] == true, do: History.stop(id, "send")
        go(id)
        {:ok, %{"chats" => History.list()}}
      end
    end)
  end

  delete "/api/chats/:id/queue/:item" do
    keyed(conn, fn -> with :ok <- Queue.drop(id, item), do: {:ok, %{"chats" => History.list()}} end)
  end

  # Stops the answer. What's waiting stays, and goes with the next message.
  post "/api/chats/:id/stop" do
    keyed(conn, fn -> History.stop(id, "keep") end)
  end

  # What's waiting goes once an answer is done, but not after one that was stopped to be left at that, one that
  # failed, or one that asks for a yes or no.
  defp and_next(id, said) do
    if goes_on?(said), do: go(id)
    said
  end

  defp goes_on?({:ok, %{"stopped" => how}}), do: how == "send"
  defp goes_on?({:ok, %{"kind" => "confirm"}}), do: false
  defp goes_on?({:ok, _}), do: true
  defp goes_on?(_), do: false

  # Starts on what's waiting in a chat that isn't being answered, and comes back once it's been asked, so the page can draw it.
  defp go(id) do
    if Queue.waiting?(id) and not History.working?(id) do
      me = self()
      ref = make_ref()
      {_, watched} = spawn_monitor(fn -> drain(id, fn -> send(me, ref) end) end)

      receive do
        ^ref -> :ok
        {:DOWN, ^watched, _, _, _} -> :ok
      after
        5_000 -> :ok
      end

      Process.demonitor(watched, [:flush])
    end

    :ok
  end

  defp drain(id, begun) do
    said =
      History.working(id, fn ->
        case Queue.take(id, Chat.most()) do
          nil -> :empty
          p -> chat(Map.merge(p, %{"chat" => id, "history" => History.said(id), "draws" => true}), p["text"], p["files"], begun)
        end
      end)

    # Something may have been added after it looked, while it still seemed to be working.
    if goes_on?(said) or (said == :empty and Queue.waiting?(id)), do: drain(id, fn -> :ok end)
  end

  # Asks, and keeps both what was asked, at once, and what was answered.
  defp chat(p, text, files, begun \\ fn -> :ok end) do
    recent = if p["chat"], do: Files.get(Enum.map(History.recent_files(p["chat"]), & &1["id"])), else: []
    # All of it, before this is added. Without a chat's id, as from Raycast, there's only what was sent along.
    thread = if p["chat"], do: History.said(p["chat"], :all)
    id = if String.trim(text) == "" and files == [], do: p["chat"], else: History.ask(p["chat"], text, files)
    begun.()

    approve = fn ask ->
      ask = Map.put(ask, "chat", id)

      # Allowed for this chat before, it's shown with what went ahead without asking.
      if Asks.allowed?(ask) do
        History.step(id, ask, :auto)
        :chat
      else
        choice = Asks.wait(ask)
        if id, do: History.step(id, ask, choice)
        choice
      end
    end

    ran = fn did -> if id, do: History.step(id, did, :auto) end
    kept = fn what -> if id, do: History.step(id, what, :kept) end
    pictured = fn title, bytes -> if id, do: History.picture(id, title, bytes) end
    project = p["chat"] && History.get(p["chat"])["project"]

    say = fn ->
      Chat.say(text, p["history"], p["panel"],
        approve: approve,
        ran: ran,
        draws: p["draws"] == true,
        files: files,
        recent: recent,
        thread: thread,
        kept: kept,
        pictured: pictured,
        project: project,
        lend: if(Projects.get(project), do: Lent.server(key(), hd(ports()), id, project))
      )
    end

    said =
      with {:stopped, how} <- Stop.run(say) do
        {:ok, %{"kind" => "answer", "text" => "Stopped.", "stopped" => how}}
      end

    ran? = id != nil and History.ran?(id)

    case said do
      {:ok, reply} -> History.answer(id, reply)
      {:error, why} -> if id, do: History.answer(id, %{"kind" => "answer", "text" => why})
    end

    # The page then draws what was done with it.
    with {:ok, reply} when ran? <- said, do: {:ok, Map.put(reply, "ran", true)}
  end

  # The tools a project's chat has, for Whittle, with the token it was given. Never for a page: they have no token.
  post "/mcp" do
    with {:ok, who} <- Lent.check(key(), conn |> get_req_header("authorization") |> List.first()) do
      case Lent.answer(conn.body_params, who) do
        nil -> send_resp(conn, 202, "")
        reply -> json(conn, 200, reply)
      end
    else
      :error -> send_resp(conn, 401, "Not allowed.")
    end
  end

  # ---- The chats, and what's attached in them ----

  get "/api/chats" do
    keyed(conn, fn -> {:ok, %{"chats" => History.list()}} end)
  end

  # A new one, named after what's asked first: {"text"}, in a project if it says which: {"project"}.
  post "/api/chats" do
    keyed(conn, fn -> {:ok, History.create(conn.body_params["text"], conn.body_params["project"])} end)
  end

  put "/api/chats/:id" do
    keyed(conn, fn ->
      case conn.body_params do
        %{"project" => project} -> History.move(id, project)
        params -> History.rename(id, params["title"])
      end
    end)
  end

  delete "/api/chats/:id" do
    keyed(conn, fn -> History.remove(id) end)
  end

  # ---- Projects, and what's remembered ----

  get "/api/projects/:id" do
    managed(conn, fn -> Projects.page(id) end)
  end

  post "/api/projects" do
    managed(conn, fn -> Projects.add(conn.body_params["name"]) end)
  end

  put "/api/projects/:id" do
    managed(conn, fn -> with {:ok, _} <- Projects.put(id, conn.body_params), do: Projects.page(id) end)
  end

  delete "/api/projects/:id" do
    managed(conn, fn -> Projects.remove(id) end)
  end

  # ---- What's scheduled ----

  get "/api/jobs" do
    managed(conn, &Jobs.page/0)
  end

  # What it would do, as Whittle says it. Nothing is set.
  post "/api/jobs/preview" do
    managed(conn, fn -> Jobs.set(conn.body_params) end)
  end

  # Sets it, or changes one, once the person has seen that and agreed.
  post "/api/jobs" do
    managed(conn, fn -> Jobs.set(conn.body_params, true) end)
  end

  post "/api/jobs/widget" do
    managed(conn, fn -> Jobs.widget(conn.body_params["which"]) end)
  end

  get "/api/jobs/:id" do
    managed(conn, fn -> Jobs.run(id) end)
  end

  post "/api/jobs/:id/:act" do
    managed(conn, fn -> Jobs.act(id, act) end)
  end

  # A folder, chosen in the Mac's own window.
  post "/api/folder" do
    managed(conn, fn -> Projects.choose() end)
  end

  # Takes back something a chat kept, or forgets what's on a project's page. With ?chat=, that chat says so from then on.
  delete "/api/memories/:id" do
    managed(conn, fn ->
      with {:ok, _} <- Projects.forget(id) do
        if chat = conn.query_params["chat"], do: History.undone(chat, String.to_integer(id))
        {:ok, %{}}
      end
    end)
  end

  # Takes back a change a chat made to its project's brief.
  delete "/api/chats/:id/briefs/:change" do
    managed(conn, fn -> History.undo_brief(id, change) end)
  end

  # A file's own bytes, with its name as ?name=. They're read only with the key.
  post "/api/files" do
    with true <- key?(conn), {:ok, bytes, conn} <- whole(conn) do
      keyed(conn, fn -> Files.add(fetch_query_params(conn).query_params["name"], bytes) end)
    else
      false -> keyed(conn, fn -> {:error, "Not allowed."} end)
      {:large, conn} -> json(conn, 422, %{"status" => "error", "why" => "That's over #{div(Files.most(), 1_000_000)} MB."})
      _ -> json(conn, 422, %{"status" => "error", "why" => "The file didn't arrive. Try again."})
    end
  end

  # A preview of one, or with ?size=whole the picture itself. An <img> can't send the key, so the page fetches it.
  get "/api/files/:id" do
    size = if conn.query_params["size"] == "whole", do: :whole, else: :small

    with true <- key?(conn), {:ok, type, bytes} <- Files.show(id, size) do
      conn
      |> put_resp_content_type(type, nil)
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("cache-control", "private, max-age=86400")
      |> send_resp(200, bytes)
    else
      false -> keyed(conn, fn -> {:error, "Not allowed."} end)
      {:error, why} -> json(conn, 404, %{"status" => "error", "why" => why})
    end
  end

  delete "/api/files/:id" do
    keyed(conn, fn -> Files.remove([id]) end)
  end

  defp whole(conn, got \\ [], size \\ 0) do
    case read_body(conn, length: 4_000_000) do
      {:more, _, conn} when size > 25_000_000 -> {:large, conn}
      {:more, data, conn} -> whole(conn, [got, data], size + byte_size(data))
      {:ok, data, conn} -> {:ok, IO.iodata_to_binary([got, data]), conn}
      error -> error
    end
  end

  # What the large model is waiting for a yes or no on, and the answer. And, for a page, the widgets it's to see.
  get "/api/asks" do
    keyed(conn, fn -> {:ok, %{"asks" => Asks.list(), "draw" => Look.list(), "pictures" => History.pictures()}} end)
  end

  post "/api/asks/:id" do
    keyed(conn, fn -> Asks.answer(id, conn.body_params["choice"]) end)
  end

  # A widget as the page drew it: {"png": "data:image/png;base64,…", "tall", "fits"}, or no png if it couldn't.
  post "/api/pictures/:id" do
    keyed(conn, fn -> Look.bring(id, conn.body_params) end)
  end

  # What it may do without asking.
  get "/api/allowed" do
    keyed(conn, fn -> {:ok, %{"allowed" => Allow.list()}} end)
  end

  post "/api/allowed" do
    keyed(conn, fn -> Allow.add(conn.body_params["entry"]) end)
  end

  delete "/api/allowed" do
    keyed(conn, fn -> Allow.remove(conn.body_params["entry"]) end)
  end

  # A chat so far, the latest first asked for: ?chat=ID&limit=10&before=ID&widget=NAME.
  get "/api/chat" do
    keyed(conn, fn ->
      q = fetch_query_params(conn).query_params

      number = fn key ->
        case Integer.parse(q[key] || "") do
          {n, ""} -> n
          _ -> nil
        end
      end

      page = History.page(limit: number.("limit") || 10, before: number.("before"), chat: q["chat"], widget: q["widget"])
      {:ok, Map.update!(page, "turns", fn turns -> Enum.map(turns, &Markdown.with_words/1) end)}
    end)
  end

  # Markdown a page has, such as a widget's, read into what it draws.
  post "/api/markdown" do
    keyed(conn, fn -> {:ok, %{"words" => Markdown.read(to_string(conn.body_params["text"]))}} end)
  end

  delete "/api/chat" do
    keyed(conn, fn ->
      History.clear()
      {:ok, %{}}
    end)
  end

  # An action the chat asked to agree to, such as removing a panel: {"action", "panel", "yes"}.
  post "/api/do" do
    keyed(conn, fn ->
      p = conn.body_params
      WhittleAssistant.Ops.act(p["action"], p["panel"], yes: p["yes"] == true)
    end)
  end

  # Runs a model once, as the chat did, for a reply's questions and changes to agree to.
  post "/api/run" do
    keyed(conn, fn ->
      params = conn.body_params

      case params["model"] do
        model when is_binary(model) and model != "large" ->
          with {:ok, place} <- Projects.place(params["chat"] && (History.get(params["chat"]) || %{})["project"]),
               do: Widgets.run(%{"model" => model, "block" => "ask", "folder" => place[:folder]}, params)

        _ ->
          {:error, "Say which model."}
      end
    end)
  end

  # A link in an answer, clicked in the Mac app, opens in the browser.
  post "/api/open" do
    keyed(conn, fn -> Links.open(conn.body_params["url"]) end)
  end

  get "/api/widgets" do
    keyed(conn, fn -> {:ok, Widgets.list()} end)
  end

  # A widget from a description, as the chat makes one, or an answer pinned: request and model.
  post "/api/widgets" do
    keyed(conn, fn ->
      case conn.body_params do
        %{"request" => _, "model" => model} = what when is_binary(model) -> Chat.keep(what, what["panel"])
        %{"request" => request} -> Chat.say("/widget " <> to_string(request), [], conn.body_params["panel"])
        _ -> {:error, "Say what the widget is for."}
      end
    end)
  end

  post "/api/widgets/:name/run" do
    keyed(conn, fn -> with {:ok, widget} <- Widgets.get(name), do: Widgets.run(widget, conn.body_params) end)
  end

  put "/api/widgets/:name/view" do
    keyed(conn, fn -> Widgets.put_view(name, conn.body_params["view"]) end)
  end

  # How often a board runs again: {"every": SECONDS}.
  put "/api/widgets/:name/title" do
    keyed(conn, fn -> Widgets.put_title(name, conn.body_params["title"]) end)
  end

  put "/api/widgets/:name/every" do
    keyed(conn, fn -> Widgets.put_every(name, conn.body_params["every"]) end)
  end

  delete "/api/widgets/:name" do
    keyed(conn, fn -> Widgets.remove(name) end)
  end

  get "/api/components" do
    keyed(conn, fn -> {:ok, Kit.catalog()} end)
  end

  match _ do
    send_resp(conn, 404, "Not here.")
  end

  # A picture of a widget is bigger than anything else a page sends.
  @parse Plug.Parsers.init(parsers: [:json], json_decoder: JSON, length: 300_000)
  @parse_picture Plug.Parsers.init(parsers: [:json], json_decoder: JSON, length: 3_000_000)
  defp parse(%{path_info: ["api", "pictures", _]} = conn, _), do: Plug.Parsers.call(conn, @parse_picture)
  # A file is read once the key is seen (`whole/3`).
  defp parse(%{method: "POST", path_info: ["api", "files"]} = conn, _), do: conn
  defp parse(conn, _), do: Plug.Parsers.call(conn, @parse)

  # Before anything else: only this Mac's own pages, at this address.
  defp guard(conn, _) do
    touch()
    ports = ports()
    here = Enum.flat_map(ports, &["http://127.0.0.1:#{&1}", "http://localhost:#{&1}"])

    cond do
      conn.host not in ["127.0.0.1", "localhost"] or conn.port not in ports ->
        conn |> send_resp(403, "Not allowed.") |> halt()

      (origin = conn |> get_req_header("origin") |> List.first()) && origin not in here ->
        conn |> send_resp(403, "Not allowed.") |> halt()

      true ->
        conn
        |> put_resp_header("x-frame-options", "DENY")
        |> put_resp_header("referrer-policy", "no-referrer")
        |> put_resp_header(
          "content-security-policy",
          "default-src 'self'; script-src 'self' #{Page.early_hash()}; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'"
        )
    end
  end

  # Runs `fun` only with the key, and sends what it gives as JSON.
  defp keyed(conn, fun) do
    if key?(conn) do
      # A crash is caught there and raised here, so it's a 500, as it would be without a task.
      task =
        Task.async(fn ->
          try do
            fun.()
          catch
            kind, why -> {:crashed, kind, why, __STACKTRACE__}
          end
        end)

      case Task.yield(task, beat()) do
        {:ok, {:ok, value}} -> json(conn, 200, value)
        {:ok, {:error, why}} -> json(conn, 422, %{"status" => "error", "why" => why})
        {:ok, {:crashed, kind, why, stack}} -> :erlang.raise(kind, why, stack)
        nil -> conn |> put_resp_content_type("application/json") |> send_chunked(200) |> slowly(task)
      end
    else
      json(conn, 403, %{"status" => "error", "why" => "This page is from an older whittle-assistant. Reload it."})
    end
  end

  defp key?(conn) do
    given = conn |> get_req_header(@header) |> List.first()
    is_binary(given) and Plug.Crypto.secure_compare(given, key())
  end

  # A large model can take many minutes, and browsers and Node drop a reply that
  # stays silent for about five. So a slow one starts as 200 and sends a space
  # now and then, which JSON allows before a value. An error can't change the
  # status by then, so it says `"failed"`. Each space counts as use, so the
  # assistant doesn't stop as unused meanwhile. If the client goes, the work
  # still finishes, and the chat keeps its answer.
  defp slowly(conn, task) do
    touch()
    conn = part(conn, " ")

    case Task.yield(task, beat()) do
      nil ->
        slowly(conn, task)

      {:ok, {:ok, value}} ->
        last(conn, value)

      {:ok, {:error, why}} ->
        last(conn, failed(why))

      {:ok, {:crashed, kind, why, stack}} ->
        conn |> last(failed("That stopped without saying why.")) |> tap(fn _ -> :erlang.raise(kind, why, stack) end)
    end
  end

  defp failed(why), do: %{"status" => "error", "failed" => true, "why" => why}

  defp last(conn, value), do: part(conn, JSON.encode!(value))

  # A client that has gone changes nothing: the work goes on without it.
  defp part(conn, data) do
    case chunk(conn, data) do
      {:ok, conn} -> conn
      {:error, _} -> conn
    end
  end

  defp beat, do: Application.get_env(:whittle_assistant, :beat, 30_000)

  defp managed(conn, fun), do: keyed(conn, fn -> if WhittleAssistant.manage?(), do: fun.(), else: {:error, "Not here."} end)

  defp key, do: :persistent_term.get({__MODULE__, :key})
  defp ports, do: :persistent_term.get({__MODULE__, :ports}, [@port])

  # A panel as the page draws it: which it is, its widgets, and the others.
  defp board(id), do: Panel.board(id)

  # The panel a widget is on; nil, so the first, if it is on none.
  defp panel_of(widget),
    do: {:ok, Enum.find_value(Panel.placed(), &(&1["name"] == widget["name"] && &1["panel"]))}

  defp scheduled(conn, run) do
    with true <- WhittleAssistant.manage?(),
         {:ok, board} <- board(nil) do
      html(conn, Page.scheduled(board, key(), run))
    else
      _ -> send_resp(conn, 404, "Not here.")
    end
  end

  defp assistant(conn, id, view, chat \\ nil) do
    case board(id) do
      {:ok, board} -> html(conn, Page.assistant(board, key(), view, chat))
      {:error, why} -> html(conn, 404, Page.missing(why))
    end
  end

  # Asked for at its version, as the pages ask, a file is kept: a new version has
  # a new address. Otherwise it's checked each time, and unchanged is a 304.
  defp asset(conn, type, body, version) do
    etag = ~s("#{version}")
    cache = if conn.query_params["v"] == version, do: "public, max-age=31536000, immutable", else: "no-cache"
    conn = conn |> put_resp_content_type(type) |> put_resp_header("cache-control", cache) |> put_resp_header("etag", etag)

    if etag in (conn |> get_req_header("if-none-match") |> Enum.flat_map(&String.split(&1, ~r/\s*,\s*/))),
      do: send_resp(conn, 304, ""),
      else: send_resp(conn, 200, body)
  end

  defp html(conn, status \\ 200, body), do: conn |> put_resp_content_type("text/html") |> send_resp(status, body)
  defp json(conn, status, body), do: conn |> put_resp_content_type("application/json") |> send_resp(status, JSON.encode!(body))

  # When it was last asked anything, for stopping once it's unused.
  defp touch do
    if touched = :persistent_term.get({__MODULE__, :touched}, nil), do: :atomics.put(touched, 1, System.monotonic_time(:millisecond))
  end

  defp watch(idle) do
    Process.sleep(min(idle, 60_000))
    unused = System.monotonic_time(:millisecond) - :atomics.get(:persistent_term.get({__MODULE__, :touched}), 1)
    if unused >= idle, do: System.stop(0), else: watch(idle)
  end
end
