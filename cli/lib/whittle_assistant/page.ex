defmodule WhittleAssistant.Page do
  @moduledoc """
  The pages: the assistant (the panel and the chat), each widget, and the kit's
  gallery. Each is plain HTML that loads `/kit.css` and `/kit.js`, with what it
  shows as JSON the kit reads. Every page has the System, Light and Dark switch
  at the top.
  """

  alias WhittleAssistant.{History, Kit, Projects}

  # How many chats the sidebar lists before "Show all", as in assistant/state.js.
  @chats 8
  # And under each project (IN_PROJECT in assistant/state.js).
  @in_project 5

  @external_resource Path.expand("../../priv/kit/kit.css", __DIR__)
  @external_resource Path.expand("../../priv/kit/mac.css", __DIR__)
  @external_resource Path.expand("../../priv/kit/kit.js", __DIR__)
  @external_resource Path.expand("../../priv/kit/whittle.js", __DIR__)
  @external_resource Path.expand("../../priv/kit/project.js", __DIR__)
  @external_resource Path.expand("../../priv/kit/jobs.js", __DIR__)
  # One file on the page: the kit, then what a Mac changes.
  @css Enum.map_join(["kit.css", "mac.css"], "\n", &File.read!(Path.expand("../../priv/kit/" <> &1, __DIR__)))
  @js File.read!(Path.expand("../../priv/kit/kit.js", __DIR__))

  # assistant.js, in parts by what they do. They share one scope, so they're joined into the one script the page loads.
  @parts for name <- ~w(state panels tiles menus moving touch changes chats thread sending cards box files start),
             do: Path.expand("../../priv/kit/assistant/#{name}.js", __DIR__)
  for part <- @parts, do: @external_resource(part)

  @assistant_js """
                // Whittle Assistant: the panels of widgets and the chat, drawn with the kit.
                // Like kit.js, everything from Whittle or a model goes on the page as text, never HTML.
                (() => {
                  "use strict";

                """ <> Enum.map_join(@parts, "\n", &File.read!/1) <> "})();\n"

  def css, do: @css
  def js, do: @js
  def assistant_js, do: @assistant_js
  @whittle_js File.read!(Path.expand("../../priv/kit/whittle.js", __DIR__))
  def whittle_js, do: @whittle_js
  @project_js File.read!(Path.expand("../../priv/kit/project.js", __DIR__))
  def project_js, do: @project_js
  @jobs_js File.read!(Path.expand("../../priv/kit/jobs.js", __DIR__))
  def jobs_js, do: @jobs_js

  # Each file's version, from what's in it: the pages ask for /kit.js?v=VERSION,
  # so a browser keeps a file until whittle-assistant ships a new one.
  @versions for {name, body} <- [
                  css: @css,
                  js: @js,
                  assistant_js: @assistant_js,
                  whittle_js: @whittle_js,
                  project_js: @project_js,
                  jobs_js: @jobs_js
                ],
                into: %{},
                do: {name, :sha256 |> :crypto.hash(body) |> Base.url_encode64(padding: false) |> binary_part(0, 16)}

  @doc "The version of `:css`, `:js`, `:assistant_js`, `:whittle_js`, `:project_js` or `:jobs_js`, as the pages ask for it."
  def version(file), do: Map.fetch!(@versions, file)

  # Sets the theme before anything is drawn, so a dark page never flashes light.
  # On a Mac it marks the page "mac", which mac.css styles; an iPad says it's a Mac
  # too, but has a touch screen. In the app (Tauri sets window.isTauri before the page
  # runs) it also marks it "in-app": the window has no title bar, so the page makes room
  # for the window buttons and gives the window somewhere to be dragged from.
  @early_js ~s|try{var t=localStorage.getItem("whittle-assistant-theme");if(t)document.documentElement.setAttribute("data-theme",t)}catch(e){}(function(c){if(window.isTauri)c.add("in-app");if(/^Mac/.test(navigator.platform)&&!navigator.maxTouchPoints){c.add("mac");try{if(localStorage.getItem("whittle-assistant-sidebar")==="hidden")c.add("no-rail")}catch(e){}}try{["projects","chats","panels"].forEach(function(s){if(localStorage.getItem("whittle-assistant-fold-"+s))c.add("fold-"+s)})}catch(e){}})(document.documentElement.classList)|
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
  `open` is the chat it opens, "new" for a new one, or nil for the last used.
  """
  def assistant(board, key, view \\ "panel", open \\ nil) do
    chat = view == "chat"
    this = board["panel"]

    shell("Whittle Assistant", """
    <div class="a-app">
      #{rail(board, if(chat, do: :chat, else: this["id"]), true)}

      <main class="a-main">
        <div class="a-drag" data-tauri-drag-region aria-hidden="true"></div>
        <section id="view-panel" class="a-view" aria-labelledby="panel-title"#{if chat, do: " hidden"}>
          <nav class="a-switch" id="switch" aria-label="Panels"></nav>
          <header class="a-head" data-tauri-drag-region>
            #{show_rail()}
            <div data-tauri-drag-region>
              <h1 id="panel-title" data-tauri-drag-region>#{h(this["name"])}</h1>
              <p class="a-sub" id="panel-sub" data-tauri-drag-region>Widgets that each ask one of Whittle's models on #{h(WhittleAssistant.place())}.</p>
            </div>
            <div class="a-actions">
              <button type="button" class="k-button outline" id="edit" aria-pressed="false">Edit</button>
              <button type="button" class="k-button" id="new" title="New widget">#{icon(:plus, "a-mac-icon")}<span>New widget</span></button>
            </div>
          </header>
          <div id="panel" class="a-grid"></div>
        </section>

        <section id="view-chat" class="a-view a-chat" aria-labelledby="chat-title"#{if !chat, do: " hidden"}>
          <nav class="a-switch" id="chat-switch" aria-label="Chats"></nav>
          <header class="a-head" data-tauri-drag-region>
            #{show_rail()}
            <div data-tauri-drag-region>
              <h1 id="chat-title" data-tauri-drag-region>New chat</h1>
              <a id="project" class="k-badge outline a-project" href="/" title="This chat's project" hidden></a>
              <a id="auto" class="k-badge outline" href="/settings#commands" title="Commands go ahead without asking, but for what could lose something" hidden>Auto mode</a>
            </div>
            <div class="a-actions">
              <button type="button" class="a-tool a-always" id="chat-more" title="Rename or delete this chat" aria-label="Rename or delete this chat" aria-haspopup="menu" hidden>#{icon(:more)}</button>
            </div>
          </header>
          <div id="log" class="a-log" role="log" aria-live="polite"></div>
          <div id="drop" class="a-drop" role="status" hidden>
            #{icon(:clip)}
            <p><b>Drop to attach</b><span>Pictures, PDFs and text files</span></p>
          </div>
          <form id="say" class="a-say">
            <section id="queue" class="a-queue" aria-label="Waiting to be sent" hidden></section>
            <div class="a-attached" id="attached" hidden>
              <ul id="files" class="a-files" aria-label="Attached"></ul>
              <p id="refused" class="a-refused" role="alert" hidden></p>
            </div>
            <div class="a-box">
              <button type="button" class="a-tool a-always a-attach" id="attach" title="Attach files" aria-label="Attach files">#{icon(:clip)}</button>
              <input type="file" id="pick" accept="image/*,application/pdf,text/*,.md,.json,.csv,.log,.yml,.yaml,.toml" multiple hidden>
              <label for="text" class="a-hidden">Ask Whittle, or describe a widget</label>
              <textarea id="text" class="k-textarea" rows="1" placeholder="Ask anything, or make a widget" autocomplete="off" role="combobox" aria-autocomplete="list" aria-expanded="false" aria-controls="slash"></textarea>
              <div id="slash" class="k-menu a-slash" role="listbox" aria-label="Commands and skills" hidden></div>
              <button class="k-button" type="submit">Send</button>
            </div>
            <p class="k-meta a-hint" id="hint"><kbd class="k-kbd">Return</kbd> sends, <kbd class="k-kbd">Shift</kbd> <kbd class="k-kbd">Return</kbd> starts a line, <kbd class="k-kbd">/</kbd> lists commands, <kbd class="k-kbd">@name</kbd> changes a widget. Drop files here.</p>
            <p class="k-meta a-hint" id="hint-now" hidden><kbd class="k-kbd">Return</kbd> sends once this is answered, <kbd class="k-kbd">Ctrl</kbd> <kbd class="k-kbd">Return</kbd> sends now, <kbd class="k-kbd">Esc</kbd> stops the answer.</p>
          </form>
        </section>
      </main>
    </div>
    #{data(%{assistant: Map.merge(board, %{"key" => key, "place" => WhittleAssistant.place(), "starts" => WhittleAssistant.starts(), "chats" => History.list(), "projects" => if(WhittleAssistant.manage?(), do: Projects.list(), else: []), "chat" => open})})}
    <script src="/assistant.js?v=#{@versions.assistant_js}" defer></script>
    """)
  end

  # Settings, then the parts of looking after Whittle.
  @settings [
    settings: "General",
    commands: "Commands",
    tokens: "Tokens",
    servers: "MCP servers",
    overview: "Overview",
    models: "Models",
    large: "Large models",
    memory: "Memory",
    missed: "Missed"
  ]

  @doc """
  Settings: how it looks, Whittle's own, what the large model may run without
  asking, the tokens it may use, the MCP servers it has, and looking after Whittle: its health, models, memory and what it
  missed. In the Mac app's menu bar it opens a window of its own (`window:
  true`), without the rail. `/whittle` is the same page, open on Overview.
  """
  def settings(board, key, opts \\ []) do
    body = if opts[:window], do: "s-window", else: ""
    managing(board, key, @settings, :settings, "Settings", "Nothing changes until you say yes.", "w-tabs s-tabs", body)
  end

  defp managing(board, key, tabs, here, title, sub, tabs_class, body_class) do
    buttons =
      Enum.map_join(tabs, fn {id, name} ->
        ~s(<button type="button" role="tab" id="tab-#{id}" data-tab="#{id}" aria-controls="w-body">#{name}</button>)
      end)

    shell(
      "#{title} · Whittle Assistant",
      """
      <div class="a-app">
        #{rail(board, here)}

        <main class="a-main">
          <div class="a-drag" data-tauri-drag-region aria-hidden="true"></div>
          <section class="a-view w-view" aria-labelledby="w-title">
            <header class="a-head" data-tauri-drag-region>
              #{show_rail()}
              <div data-tauri-drag-region>
                <h1 id="w-title" data-tauri-drag-region>#{title}</h1>
                <p class="a-sub" id="w-sub" data-tauri-drag-region>#{sub}</p>
              </div>
              <div class="a-actions">
                <button type="button" class="k-button outline" id="w-refresh" title="Refresh">#{icon(:refresh, "a-mac-icon")}<span>Refresh</span></button>
              </div>
            </header>
            <div class="k-tabs-list #{tabs_class}" role="tablist" aria-label="#{title}">#{buttons}</div>
            <p id="w-note" class="w-note" role="status" aria-live="polite" hidden></p>
            <div id="w-body" role="tabpanel"></div>
          </section>
        </main>
      </div>
      <dialog id="w-ask" class="w-dialog" aria-labelledby="w-ask-title"></dialog>
      #{data(%{whittle: %{"key" => key}})}
      <script src="/whittle.js?v=#{@versions.whittle_js}" defer></script>
      """,
      body_class
    )
  end

  @doc """
  A project's page: its name and brief, its folders, what's remembered of it,
  its chats and its panels, as `WhittleAssistant.Projects.page/1` gives them.
  With nil, the page that makes one.
  """
  def project(board, key, page) do
    project = page && page["project"]
    title = if project, do: project["name"], else: "New project"

    new =
      if project,
        do:
          ~s(<a class="k-button" href="/chat/new?project=#{URI.encode_www_form(project["id"])}" title="New chat in this project">#{icon(:write, "a-mac-icon")}<span>New chat</span></a>),
        else: ""

    shell("#{title} · Whittle Assistant", """
    <div class="a-app">
      #{rail(board, {:project, project && project["id"]})}
      <main class="a-main">
        <div class="a-drag" data-tauri-drag-region aria-hidden="true"></div>
        <section class="a-view w-view" aria-labelledby="w-title">
          <header class="a-head" data-tauri-drag-region>
            #{show_rail()}
            <div data-tauri-drag-region>
              <h1 id="w-title" data-tauri-drag-region>#{h(title)}</h1>
              <p class="a-sub" data-tauri-drag-region>Each chat here starts with its brief and what's remembered of it.</p>
            </div>
            <div class="a-actions">#{new}</div>
          </header>
          <p id="w-note" class="w-note" role="status" aria-live="polite" hidden></p>
          <div id="w-body"></div>
        </section>
      </main>
    </div>
    <dialog id="w-ask" class="w-dialog" aria-labelledby="w-ask-title"></dialog>
    #{data(%{project: %{"key" => key, "page" => page}})}
    <script src="/project.js?v=#{@versions.project_js}" defer></script>
    """)
  end

  @doc "What's scheduled, how each went, and setting more. `run` is one to open, by its id, or a job's."
  def scheduled(board, key, run) do
    shell("Scheduled · Whittle Assistant", """
    <div class="a-app">
      #{rail(board, :scheduled)}
      <main class="a-main">
        <div class="a-drag" data-tauri-drag-region aria-hidden="true"></div>
        <section class="a-view w-view" aria-labelledby="w-title">
          <header class="a-head" data-tauri-drag-region>
            #{show_rail()}
            <div data-tauri-drag-region>
              <h1 id="w-title" data-tauri-drag-region>Scheduled</h1>
              <p class="a-sub" data-tauri-drag-region>Reminders, and questions asked again and again. A job only looks, and never changes anything.</p>
            </div>
            <div class="a-actions">
              <button type="button" class="k-button" id="j-new" title="New job">#{icon(:plus, "a-mac-icon")}<span>New job</span></button>
            </div>
          </header>
          <p id="w-note" class="w-note" role="status" aria-live="polite" hidden></p>
          <div id="w-body"></div>
        </section>
      </main>
    </div>
    <dialog id="w-ask" class="w-dialog" aria-labelledby="w-ask-title"></dialog>
    #{data(%{jobs: %{"projects" => Enum.map(Projects.list(), &Map.take(&1, ~w(id name folders))), "open" => run}, key: key})}
    <script src="/jobs.js?v=#{@versions.jobs_js}" defer></script>
    """)
  end

  # The rail: the chat, the panels, and at its end, as small icons, what's looked at least.
  # `here` is :chat, :scheduled, :settings, :kit, {:project, its id}, or the id of the panel the page belongs to.
  # On the assistant's own page (`live`) the chat and the panels change without a load, and
  # panels can be added; anywhere else every link loads a page.
  defp rail(board, here, live \\ false) do
    chat = here == :chat
    view = fn name -> if live, do: ~s( data-view="#{name}"), else: "" end

    """
    <nav class="a-rail" aria-label="Assistant" data-tauri-drag-region>
      <div class="a-titlebar" data-tauri-drag-region>
        <a class="a-brand" href="/"#{view.("panel")} aria-label="Whittle Assistant, the first panel"><b>Whittle</b></a>
        <button type="button" class="a-tool a-hide-rail" data-sidebar title="Hide sidebar" aria-label="Hide sidebar">#{icon(:sidebar)}</button>
      </div>
      <div class="a-rail-scroll" data-tauri-drag-region>
        <a class="a-nav a-phone" href="/chat"#{view.("chat")} data-tab="chat"#{current(chat)}>#{icon(:chat)}<span>Chat</span></a>
        <a class="a-nav a-new-chat" href="/chat/new"#{view.("chat")} data-chat="new">#{icon(:write)}<span>New chat</span></a>
        #{scheduled_link(here == :scheduled)}
        #{projects(here, live)}
        #{section("chats", "Chats")}
        <ul class="a-panels a-chats"#{if live, do: ~s( id="chats")} aria-labelledby="chats-label">#{loose() |> Enum.take(@chats) |> Enum.map_join(&chat_link/1)}</ul>
        <a class="a-nav a-phone" href="/"#{view.("panel")} data-tab="panels"#{current(live and not chat)}>#{icon(:panels)}<span>Panels</span></a>
        #{section("panels", "Panels")}
        <ul class="a-panels#{if !live, do: " w-panels"}"#{if live, do: ~s( id="panels")} aria-labelledby="panels-label">#{Enum.map_join(board["panels"], &panel_link(&1, &1["id"] == here))}</ul>
        #{if live, do: ~s(<button type="button" class="a-nav a-add" id="add-panel">#{icon(:plus)}<span>New panel</span></button>)}
      </div>
      <div class="a-rail-end">
        #{Enum.map_join(WhittleAssistant.links(), &link/1)}
        <div class="a-rail-icons">#{settings_link(here == :settings)}#{kit_link(here == :kit)}</div>
        <div class="a-rail-theme" data-kit-theme></div>
      </div>
    </nav>
    """
  end

  # The chats in no project the sidebar shows: a project's are under it.
  defp loose do
    shown = if WhittleAssistant.manage?(), do: Enum.map(Projects.list(), & &1["id"]), else: []
    Enum.reject(History.list(), &(&1["project"] in shown))
  end

  defp projects(here, live) do
    if WhittleAssistant.manage?() do
      chats = Enum.group_by(History.list(), & &1["project"])
      links = Enum.map_join(Projects.list(), &project_link(&1, chats[&1["id"]] || [], here == {:project, &1["id"]}, live))

      """
      #{section("projects", "Projects")}
      <ul class="a-panels a-projects" aria-labelledby="projects-label">#{links}<li><a class="a-nav a-add" href="/projects/new"#{current(here == {:project, nil})}>#{icon(:plus)}<span>New project</span></a></li></ul>
      """
    else
      ""
    end
  end

  # A project, with its latest chats under it. Its name opens its page, the plus starts a chat in it, and the chevron
  # folds its chats (kit.js). On the assistant's own page, assistant.js draws the chats again as they change.
  defp project_link(p, chats, here, live) do
    id = h(p["id"])
    fresh = if live, do: ~s( data-view="chat" data-chat="new" data-within="#{id}"), else: ""

    """
    <li class="a-project-item" data-project="#{id}">
      <div class="a-project-row">
        <a class="a-nav" href="/projects/#{URI.encode(p["id"])}" title="#{h(p["name"])}"#{current(here)}>#{icon(:folder)}<span class="a-name">#{h(p["name"])}</span></a>
        <a class="a-row-tool" href="/chat/new?project=#{URI.encode_www_form(p["id"])}"#{fresh} title="New chat in #{h(p["name"])}" aria-label="New chat in #{h(p["name"])}">#{icon(:plus)}</a>
        <button type="button" class="a-row-tool a-fold" data-fold="#{id}" aria-expanded="true" title="Show or hide its chats" aria-label="Chats in #{h(p["name"])}"#{if chats == [], do: " hidden"}>#{icon(:chevron)}</button>
      </div>
      <ul class="a-in-project" aria-label="Chats in #{h(p["name"])}">#{chats |> Enum.take(@in_project) |> Enum.map_join(&project_chat/1)}</ul>
    </li>
    """
  end

  defp project_chat(c),
    do:
      ~s(<li><a class="a-nav" href="/chat/#{URI.encode(c["id"])}" title="#{h(c["title"])}"><span class="a-name">#{h(c["title"])}</span></a></li>)

  # A section's name in the sidebar. Pressing it folds what's under it (kit.js), and the
  # early script keeps it folded on the next page.
  defp section(id, name) do
    ~s(<button type="button" class="a-rail-label" id="#{id}-label" data-section="#{id}" aria-expanded="true"><span>#{name}</span>#{icon(:chevron)}</button>)
  end

  # Brings the sidebar back, from the toolbar, once it's hidden.
  defp show_rail,
    do:
      ~s(<button type="button" class="a-tool a-show-rail" data-sidebar title="Show sidebar" aria-label="Show sidebar">#{icon(:sidebar)}</button>)

  defp scheduled_link(here) do
    if WhittleAssistant.manage?(),
      do: ~s(<a class="a-nav a-scheduled" href="/scheduled"#{current(here)}>#{icon(:clock)}<span>Scheduled</span></a>),
      else: ""
  end

  defp settings_link(here) do
    if WhittleAssistant.manage?(),
      do: ~s(<a class="a-nav" href="/settings" title="Settings"#{current(here)}>#{icon(:whittle)}<span>Settings</span></a>),
      else: ""
  end

  defp kit_link(here) do
    if WhittleAssistant.components?(),
      do: ~s(<a class="a-nav a-to-window" href="/kit" title="Components"#{current(here)}>#{icon(:kit)}<span>Components</span></a>),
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
          <header class="a-head" data-tauri-drag-region>
            #{show_rail()}
            <a class="a-tool i-crumb" href="#{h(href)}" title="Back to #{h(label)}" aria-label="Back to #{h(label)}">#{icon(:chevron)}</a>
            <div data-tauri-drag-region>
              <h1 id="i-title" data-tauri-drag-region>#{h(heading)}</h1>
              <p class="a-sub" data-tauri-drag-region>#{sub}</p>
            </div>
          </header>
          #{body}
        </section>
      </main>
    </div>
    """)
  end

  # A page the app that holds the assistant adds to the rail, such as the iPhone app's Models.
  defp link(%{href: href, label: label} = l),
    do:
      ~s(<a class="a-nav" href="#{h(href)}"><svg class="a-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">#{l[:icon] || ""}</svg><span>#{h(label)}</span></a>)

  # As assistant.js draws it on its own page, which adds what each chat is doing.
  defp chat_link(c),
    do:
      ~s(<li><a class="a-nav" href="/chat/#{URI.encode(c["id"])}" title="#{h(c["title"])}">#{icon(:chat)}<span class="a-name">#{h(c["title"])}</span></a></li>)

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
    write:
      ~s(<path d="M12 4.5H6.5a2 2 0 0 0-2 2v11a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2V12"/><path d="m9.5 14.5.6-3L17.7 4a1.7 1.7 0 0 1 2.4 2.4l-7.6 7.5z"/>),
    folder: ~s(<path d="M3.5 7.5a2 2 0 0 1 2-2h3.8l2 2.5h7.2a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z"/>),
    clock: ~s(<circle cx="12" cy="12" r="8.2"/><path d="M12 7.5V12l3 2"/>),
    clip: ~s(<path d="m19.5 11.5-7.6 7.6a4.6 4.6 0 0 1-6.5-6.5l7.9-7.9a3.1 3.1 0 0 1 4.4 4.4l-7.9 7.9a1.6 1.6 0 0 1-2.2-2.2l7.2-7.2"/>),
    more: ~s(<path d="M6 12h.01M12 12h.01M18 12h.01" stroke-width="2.6"/>),
    chevron: ~s(<path d="m14.5 5-7 7 7 7"/>),
    sidebar: ~s(<rect x="3.5" y="5" width="17" height="14" rx="3"/><path d="M9.5 5v14"/>),
    refresh: ~s(<path d="M20 12a8 8 0 1 1-2.35-5.65"/><path d="M20 3.5v4.5h-4.5"/>),
    back: ~s(<path d="M19 12H5M11 6l-6 6 6 6"/>),
    whittle:
      ~s(<path d="M4 7h10M18 7h2M4 12h3M11 12h9M4 17h12M20 17h0"/><circle cx="16" cy="7" r="2"/><circle cx="9" cy="12" r="2"/><circle cx="18" cy="17" r="2"/>),
    kit: ~s(<path d="M12 3.5 20.5 8 12 12.5 3.5 8z"/><path d="m3.5 12 8.5 4.5 8.5-4.5"/><path d="m3.5 16 8.5 4.5 8.5-4.5"/>)
  }

  defp icon(name, class \\ ""),
    do:
      ~s(<svg class="#{String.trim("a-icon " <> class)}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">#{@icons[name]}</svg>)

  # A page with no crumb or column of its own: the assistant lays itself out.
  defp shell(title, body, class \\ "") do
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
    <body class="#{String.trim("a-body " <> class)}">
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

  @doc "Every component, drawn from its examples, with a made-up answer for the ones that show one."
  def gallery(board, key) do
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
      for c <- Kit.catalog(), {view, i} <- Enum.with_index(List.wrap(c["example"]) ++ Enum.map(c["examples"], & &1["view"])) do
        more = i > 0 && Enum.at(c["examples"], i - 1)["about"]

        %{
          name: if(i == 0, do: c["name"]),
          about: more || c["about"],
          view: [view],
          result: if(c["name"] in ["result", "updated"], do: sample)
        }
      end

    body =
      items
      |> Enum.with_index()
      |> Enum.map_join(fn {item, i} ->
        ~s(<section class="k-gallery-item">#{item.name && "<h2>#{h(item.name)}</h2>"}<p>#{h(item.about)}</p><div id="ex-#{i}" class="k-root"></div></section>)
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
      #{data(%{gallery: items, key: key})}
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
