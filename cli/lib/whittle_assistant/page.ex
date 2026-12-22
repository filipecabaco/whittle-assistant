defmodule WhittleAssistant.Page do
  @moduledoc """
  The pages: the assistant (the panel and the chat), each widget, and the kit's
  gallery. Each is plain HTML that loads `/kit.css` and `/kit.js`, with what it
  shows as JSON the kit reads. Every page has the System, Light and Dark switch
  at the top.
  """

  alias WhittleAssistant.Kit

  @external_resource Path.expand("../../priv/kit/kit.css", __DIR__)
  @external_resource Path.expand("../../priv/kit/kit.js", __DIR__)
  @external_resource Path.expand("../../priv/kit/assistant.js", __DIR__)
  @external_resource Path.expand("../../priv/kit/whittle.js", __DIR__)
  @css File.read!(Path.expand("../../priv/kit/kit.css", __DIR__))
  @js File.read!(Path.expand("../../priv/kit/kit.js", __DIR__))
  @assistant_js File.read!(Path.expand("../../priv/kit/assistant.js", __DIR__))

  def css, do: @css
  def js, do: @js
  def assistant_js, do: @assistant_js
  @whittle_js File.read!(Path.expand("../../priv/kit/whittle.js", __DIR__))
  def whittle_js, do: @whittle_js

  # Each file's version, from what's in it: the pages ask for /kit.js?v=VERSION,
  # so a browser keeps a file until whittle-assistant ships a new one.
  @versions for {name, body} <- [css: @css, js: @js, assistant_js: @assistant_js, whittle_js: @whittle_js],
                into: %{},
                do: {name, :sha256 |> :crypto.hash(body) |> Base.url_encode64(padding: false) |> binary_part(0, 16)}

  @doc "The version of `:css`, `:js`, `:assistant_js` or `:whittle_js`, as the pages ask for it."
  def version(file), do: Map.fetch!(@versions, file)

  # Sets the theme before anything is drawn, so a dark page never flashes light.
  # In the Mac app (Tauri sets window.isTauri before the page runs) it also marks
  # the page "in-app": the window has no title bar, so the page makes room for
  # the window buttons and gives the window somewhere to be dragged from.
  @early_js ~s|try{var t=localStorage.getItem("whittle-assistant-theme");if(t)document.documentElement.setAttribute("data-theme",t)}catch(e){}if(window.isTauri)document.documentElement.classList.add("in-app")|
  @early "<script>" <> @early_js <> "</script>"

  @doc """
  The one inline script the pages may run, as the Content-Security-Policy names
  it. No other inline script runs, so text that ever got onto a page as HTML
  still couldn't read the key.
  """
  def early_hash, do: unquote("'sha256-" <> Base.encode64(:crypto.hash(:sha256, @early_js)) <> "'")

  @doc """
  The assistant: a rail, and two spaces, the panels of widgets and the chat.
  `board` is the panel it shows, with its widgets and the list of panels, as the
  API gives it. `view` is the space it opens on, "panel" or "chat"; the page
  switches between them without loading again, so the chat keeps its place.
  """
  def assistant(board, key, view \\ "panel") do
    chat = view == "chat"
    this = board["panel"]

    shell("Whittle Assistant", """
    <div class="a-app">
      <nav class="a-rail" aria-label="Assistant" data-tauri-drag-region>
        <a class="a-brand" href="/" data-view="panel" aria-label="Whittle Assistant, the first panel"><b>Whittle</b></a>
        <a class="a-nav" href="/chat" data-view="chat"#{current(chat)}>#{icon(:chat)}<span>Chat</span></a>
        <a class="a-nav a-phone" href="/" data-view="panel" data-tab="panels"#{current(!chat)}>#{icon(:panels)}<span>Panels</span></a>
        <p class="a-rail-label" id="panels-label">Panels</p>
        <ul class="a-panels" id="panels" aria-labelledby="panels-label">#{Enum.map_join(board["panels"], &panel_link(&1, !chat and &1["id"] == this["id"]))}</ul>
        <button type="button" class="a-nav a-add" id="add-panel">#{icon(:plus)}<span>New panel</span></button>
        <div class="a-rail-end">
          #{whittle_link(false)}
          #{Enum.map_join(WhittleAssistant.links(), &link/1)}
          #{kit_link(false)}
          <div class="a-rail-theme" data-kit-theme></div>
        </div>
      </nav>

      <main class="a-main">
        <div class="a-drag" data-tauri-drag-region aria-hidden="true"></div>
        <section id="view-panel" class="a-view" aria-labelledby="panel-title"#{if chat, do: " hidden"}>
          <nav class="a-switch" id="switch" aria-label="Panels"></nav>
          <header class="a-head">
            <div>
              <h1 id="panel-title">#{h(this["name"])}</h1>
              <p class="a-sub" id="panel-sub">Widgets that each ask one of Whittle's models on #{h(WhittleAssistant.place())}.</p>
            </div>
            <div class="a-actions">
              <button type="button" class="k-button outline" id="edit" aria-pressed="false">Edit</button>
              <button type="button" class="k-button" id="new">New widget</button>
            </div>
          </header>
          <div id="panel" class="a-grid"></div>
        </section>

        <section id="view-chat" class="a-view a-chat" aria-labelledby="chat-title"#{if !chat, do: " hidden"}>
          <header class="a-head">
            <div>
              <h1 id="chat-title">Chat</h1>
            </div>
            <div class="a-actions">
              <button type="button" class="k-button ghost" id="clear" hidden>Clear history</button>
            </div>
          </header>
          <div id="log" class="a-log" role="log" aria-live="polite"></div>
          <form id="say" class="a-say">
            <label for="text" class="a-hidden">Ask Whittle, or describe a widget</label>
            <textarea id="text" class="k-textarea" rows="1" placeholder="Ask anything, or make a widget" autocomplete="off"></textarea>
            <button class="k-button" type="submit">Send</button>
            <p class="k-meta a-hint"><kbd class="k-kbd">Return</kbd> sends, <kbd class="k-kbd">Shift</kbd> <kbd class="k-kbd">Return</kbd> starts a new line, <kbd class="k-kbd">@name</kbd> changes a widget.</p>
          </form>
        </section>
      </main>
    </div>
    #{data(%{assistant: Map.merge(board, %{"key" => key, "place" => WhittleAssistant.place(), "starts" => WhittleAssistant.starts()})})}
    <script src="/assistant.js?v=#{@versions.assistant_js}" defer></script>
    """)
  end

  @tabs [
    overview: "Overview",
    models: "Models",
    large: "Large models",
    settings: "Settings",
    missed: "Missed",
    memory: "Memory",
    commands: "Commands"
  ]

  @doc "Looking after Whittle: its health, models, settings and what it missed, beside the same rail."
  def whittle(board, key) do
    tabs =
      Enum.map_join(@tabs, fn {id, name} ->
        ~s(<button type="button" role="tab" id="tab-#{id}" data-tab="#{id}" aria-controls="w-body">#{name}</button>)
      end)

    shell("Whittle · Whittle Assistant", """
    <div class="a-app">
      #{rail(board, :whittle)}

      <main class="a-main">
        <div class="a-drag" data-tauri-drag-region aria-hidden="true"></div>
        <section class="a-view w-view" aria-labelledby="w-title">
          <header class="a-head">
            <div>
              <h1 id="w-title">Whittle</h1>
              <p class="a-sub">What answers on this Mac, how it's doing, and its settings. Nothing changes until you say yes.</p>
            </div>
            <div class="a-actions">
              <button type="button" class="k-button outline" id="w-refresh">Refresh</button>
            </div>
          </header>
          <div class="k-tabs-list w-tabs" role="tablist" aria-label="Whittle">#{tabs}</div>
          <p id="w-note" class="w-note" role="status" aria-live="polite" hidden></p>
          <div id="w-body" role="tabpanel"></div>
        </section>
      </main>
    </div>
    <dialog id="w-ask" class="w-dialog" aria-labelledby="w-ask-title"></dialog>
    #{data(%{whittle: %{"key" => key}})}
    <script src="/whittle.js?v=#{@versions.whittle_js}" defer></script>
    """)
  end

  # The rail of the pages that aren't the assistant's two spaces: every link loads a page.
  # `here` is :whittle, :kit, or the id of the panel the page belongs to.
  defp rail(board, here) do
    """
    <nav class="a-rail" aria-label="Assistant" data-tauri-drag-region>
      <a class="a-brand" href="/" aria-label="Whittle Assistant, the first panel"><b>Whittle</b></a>
      <a class="a-nav" href="/chat">#{icon(:chat)}<span>Chat</span></a>
      <a class="a-nav a-phone" href="/">#{icon(:panels)}<span>Panels</span></a>
      <p class="a-rail-label" id="panels-label">Panels</p>
      <ul class="a-panels w-panels" aria-labelledby="panels-label">#{Enum.map_join(board["panels"], &panel_link(&1, &1["id"] == here))}</ul>
      <div class="a-rail-end">
        #{whittle_link(here == :whittle)}
        #{Enum.map_join(WhittleAssistant.links(), &link/1)}
        #{kit_link(here == :kit)}
        <div class="a-rail-theme" data-kit-theme></div>
      </div>
    </nav>
    """
  end

  defp kit_link(here) do
    if WhittleAssistant.components?(),
      do: ~s(<a class="a-nav" href="/kit"#{current(here)}>#{icon(:kit)}<span>Components</span></a>),
      else: ""
  end

  # A page you step into and back out of: the rail, a way back, and a title.
  defp inner(title, board, here, back, heading, sub, body) do
    {href, label} = back

    shell("#{title} · Whittle", """
    <div class="a-app">
      #{rail(board, here)}
      <main class="a-main">
        <div class="a-drag" data-tauri-drag-region aria-hidden="true"></div>
        <section class="a-view i-view" aria-labelledby="i-title">
          <a class="k-button ghost i-back" href="#{h(href)}">#{icon(:back)}<span>#{h(label)}</span></a>
          <header class="a-head">
            <div>
              <h1 id="i-title">#{h(heading)}</h1>
              <p class="a-sub">#{sub}</p>
            </div>
          </header>
          #{body}
        </section>
      </main>
    </div>
    """)
  end

  defp whittle_link(here) do
    if WhittleAssistant.manage?(),
      do: ~s(<a class="a-nav" href="/whittle"#{current(here)}>#{icon(:whittle)}<span>Whittle</span></a>),
      else: ""
  end

  # A page the app that holds the assistant adds to the rail, such as the iPhone app's Models.
  defp link(%{href: href, label: label} = l),
    do:
      ~s(<a class="a-nav" href="#{h(href)}"><svg class="a-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">#{l[:icon] || ""}</svg><span>#{h(label)}</span></a>)

  defp panel_link(p, here) do
    count = if p["count"] > 0, do: ~s(<span class="a-count">#{p["count"]}</span>), else: ""

    ~s(<li><a class="a-nav" href="/p/#{URI.encode(p["id"])}" data-view="panel" data-panel="#{h(p["id"])}"#{current(here)}><span class="a-dot" aria-hidden="true"></span><span class="a-name">#{h(p["name"])}</span>#{count}</a></li>)
  end

  defp current(true), do: ~s( aria-current="page")
  defp current(false), do: ""

  # Drawn icons, one stroke and size, never glyphs.
  @icons %{
    chat: ~s(<path d="M20.5 12a8 8 0 0 1-11.8 7l-4.2 1.2 1.2-4A8 8 0 1 1 20.5 12z"/>),
    panels:
      ~s(<rect x="4" y="4" width="7" height="7" rx="1.5"/><rect x="13" y="4" width="7" height="7" rx="1.5"/><rect x="4" y="13" width="7" height="7" rx="1.5"/><rect x="13" y="13" width="7" height="7" rx="1.5"/>),
    plus: ~s(<path d="M12 5v14M5 12h14"/>),
    back: ~s(<path d="M19 12H5M11 6l-6 6 6 6"/>),
    whittle:
      ~s(<path d="M4 7h10M18 7h2M4 12h3M11 12h9M4 17h12M20 17h0"/><circle cx="16" cy="7" r="2"/><circle cx="9" cy="12" r="2"/><circle cx="18" cy="17" r="2"/>),
    kit: ~s(<path d="M12 3.5 20.5 8 12 12.5 3.5 8z"/><path d="m3.5 12 8.5 4.5 8.5-4.5"/><path d="m3.5 16 8.5 4.5 8.5-4.5"/>)
  }

  defp icon(name),
    do:
      ~s(<svg class="a-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">#{@icons[name]}</svg>)

  # A page with no crumb or column of its own: the assistant lays itself out.
  defp shell(title, body) do
    """
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="color-scheme" content="light dark">
    <title>#{h(title)}</title>
    #{@early}
    <link rel="stylesheet" href="/kit.css?v=#{@versions.css}">
    <script src="/kit.js?v=#{@versions.js}" defer></script>
    </head>
    <body class="a-body">
    #{body}
    </body>
    </html>
    """
  end

  def missing(why), do: page("Not found", ~s(<div class="k-head"><h1>Not found</h1><p>#{h(why)}</p></div>))

  @doc "One widget on a page of its own, with the way back to the panel it's on."
  def widget(widget, board, panel, key) do
    inner(
      widget["title"],
      board,
      panel["id"],
      {"/p/" <> URI.encode(panel["id"]), panel["name"]},
      widget["title"],
      "Asks <b>#{h(widget["model"])}</b>, on #{h(WhittleAssistant.place())}.",
      """
      <div id="app" class="k-root"></div>
      #{data(%{app: widget, key: key})}
      """
    )
  end

  @doc "Every component, drawn from its example, with a made-up answer for the ones that show one."
  def gallery(board) do
    sample = %{
      "status" => "done",
      "model" => "docker",
      "shown" => "docker ps",
      "output" => "",
      "view" => %{
        "rows" => [
          %{"title" => "web", "subtitle" => "nginx:1.27", "tag" => "Up 3 hours"},
          %{"title" => "db", "subtitle" => "postgres:17", "tag" => "Exited (1)"}
        ]
      }
    }

    items =
      for c <- Kit.catalog(), c["example"] do
        %{name: c["name"], about: c["about"], view: [c["example"]], result: if(c["name"] in ["result", "updated"], do: sample)}
      end

    body =
      items
      |> Enum.with_index()
      |> Enum.map_join(fn {item, i} ->
        ~s(<section class="k-gallery-item"><h2>#{h(item.name)}</h2><p>#{h(item.about)}</p><div id="ex-#{i}" class="k-root"></div></section>)
      end)

    inner(
      "Components",
      board,
      :kit,
      {"/", "Back"},
      "Components",
      "What widgets and the chat's answers are built from. See them as data: <code>whittle-assistant widget components</code>",
      """
      <div class="k-gallery">#{body}</div>
      #{data(%{gallery: items})}
      """
    )
  end

  # Inside <script>, so "<" is written as \\u003c, which JSON reads back as it was.
  defp data(value),
    do: ~s(<script type="application/json" id="kit-data">#{value |> JSON.encode!() |> String.replace("<", "\\u003c")}</script>)

  defp page(title, body) do
    """
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="color-scheme" content="light dark">
    <title>#{h(title)} · Whittle</title>
    #{@early}
    <link rel="stylesheet" href="/kit.css?v=#{@versions.css}">
    <script src="/kit.js?v=#{@versions.js}" defer></script>
    </head>
    <body><main>
    <div class="k-top"><p class="k-crumb"><a href="/">Whittle Assistant</a></p><div data-kit-theme></div></div>
    #{body}
    </main></body>
    </html>
    """
  end

  defp h(nil), do: ""

  defp h(text) do
    text
    |> to_string()
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
  end
end
