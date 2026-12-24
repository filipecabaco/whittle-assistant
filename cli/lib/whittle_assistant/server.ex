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

  alias WhittleAssistant.{Allow, Asks, Chat, History, Kit, Links, Manage, Page, Panel, Widgets}

  @port 4749
  @header "x-assistant-key"

  def port, do: @port

  plug(:guard)
  plug(:match)
  plug(Plug.Parsers, parsers: [:json], json_decoder: JSON, length: 300_000)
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
    free = Enum.filter(List.wrap(ports), &free?/1)
    key = prepare(free, write: false)

    started =
      for port <- free,
          {:ok, pid} <- [Bandit.start_link(plug: __MODULE__, ip: {127, 0, 0, 1}, port: port, startup_log: false)],
          do: {port, pid}

    case started do
      [] ->
        {:error, :in_use}

      [{_, pid} | _] ->
        # Linked as the listeners are: it goes when the caller does.
        {:ok, _} = WhittleAssistant.Once.start_link()
        if List.keymember?(started, @port, 0), do: write_key(key)
        if idle, do: spawn_link(fn -> watch(idle * 60_000) end)
        {:ok, pid}
    end
  end

  # Whether nothing listens on the port yet. Checked first, because a listener
  # that fails to start takes the process that linked it down with it.
  defp free?(port) do
    case :gen_tcp.listen(port, ip: {127, 0, 0, 1}, reuseaddr: true) do
      {:ok, socket} -> :gen_tcp.close(socket) == :ok
      _ -> false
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

  # Looking after Whittle: see `WhittleAssistant.Manage`. Not where Whittle isn't a program here.
  get "/whittle" do
    with true <- WhittleAssistant.manage?(),
         {:ok, board} <- board(nil) do
      html(conn, Page.whittle(board, key()))
    else
      _ -> send_resp(conn, 404, "Not here.")
    end
  end

  # In the Mac app these are a window of their own, which asks with ?window.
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

  get("/whittle.js", do: asset(conn, "text/javascript", Page.whittle_js(), Page.version(:whittle_js)))

  get "/kit" do
    with {:ok, board} <- board(nil) do
      html(conn, Page.gallery(board))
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
      text = conn.body_params["text"]

      case Chat.say(text, conn.body_params["history"], conn.body_params["panel"], approve: &Asks.wait/1) do
        {:ok, reply} ->
          History.add(text, reply)
          {:ok, reply}

        {:error, why} ->
          History.add(to_string(text), %{"kind" => "answer", "text" => why})
          {:error, why}
      end
    end)
  end

  # What the large model is waiting for a yes or no on, and the answer.
  get "/api/asks" do
    keyed(conn, fn -> {:ok, %{"asks" => Asks.list()}} end)
  end

  post "/api/asks/:id" do
    keyed(conn, fn -> Asks.answer(id, conn.body_params["choice"]) end)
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

  # The chat so far, the latest first asked for: ?limit=10&before=ID&widget=NAME.
  get "/api/chat" do
    keyed(conn, fn ->
      q = fetch_query_params(conn).query_params

      number = fn key ->
        case Integer.parse(q[key] || "") do
          {n, ""} -> n
          _ -> nil
        end
      end

      {:ok, History.page(limit: number.("limit") || 10, before: number.("before"), widget: q["widget"])}
    end)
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
        model when is_binary(model) and model != "large" -> Widgets.run(%{"model" => model, "block" => "ask"}, params)
        _ -> {:error, "Say which model."}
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

  # Before anything else: only this Mac's own pages, at this address.
  defp guard(conn, _) do
    touch()
    ports = :persistent_term.get({__MODULE__, :ports}, [@port])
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
          "default-src 'self'; script-src 'self' #{Page.early_hash()}; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'"
        )
    end
  end

  # Runs `fun` only with the key, and sends what it gives as JSON.
  defp keyed(conn, fun) do
    given = conn |> get_req_header(@header) |> List.first()

    if is_binary(given) and Plug.Crypto.secure_compare(given, key()) do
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

  # A panel as the page draws it: which it is, its widgets, and the others.
  defp board(id), do: Panel.board(id)

  # The panel a widget is on; nil, so the first, if it is on none.
  defp panel_of(widget),
    do: {:ok, Enum.find_value(Panel.placed(), &(&1["name"] == widget["name"] && &1["panel"]))}

  defp assistant(conn, id, view) do
    case board(id) do
      {:ok, board} -> html(conn, Page.assistant(board, key(), view))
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
