  document.addEventListener("DOMContentLoaded", () => {
    const data = $("kit-data");
    if (!data) return;
    const page = JSON.parse(data.textContent).assistant;
    if (!page) return;
    key = page.key;
    if (page.place) place = page.place;
    chats = page.chats || [];
    // /chat is the last one used, and /chat/new a new one.
    chat = page.chat === "new" ? null : page.chat || chats[0]?.id || null;
    projects = page.projects || [];
    if (!chat) project = within();
    if (Array.isArray(page.starts) && page.starts.length >= 3) starts = page.starts;
    view = $("view-chat").hidden ? "panel" : "chat";
    show(page);
    if (view === "chat") {
      history.replaceState(null, "", chatPath() + (project ? "" : location.search) + location.hash);
      titles();
    }
    follow();
    attaching();
    if (chats.some((c) => c.working)) watch();
    // A Whittle too old for it, or none, says nothing of auto mode.
    if (manages) api("GET", "/api/whittle/settings").then(({ settings }) => { $("auto").hidden = !settings?.auto; }).catch(() => {});
    const loaded = load();

    // Opened on the chat, it pins to the panel last looked at.
    if (view === "chat") {
      let last;
      try { last = localStorage.getItem(LAST); } catch {}
      if (last && last !== panel.id && panels.some((p) => p.id === last))
        api("GET", `/api/panels/${encodeURIComponent(last)}`).then((b) => { show(b); refreshPins(); }).catch(() => {});
    }

    document.querySelector(".a-rail").addEventListener("click", (e) => {
      const a = e.target.closest("a[data-view]");
      if (!a || e.metaKey || e.ctrlKey || e.shiftKey) return;
      e.preventDefault();
      if (a.dataset.chat) openChat(a.dataset.chat === "new" ? null : a.dataset.chat, { within: a.dataset.within ?? null });
      else if (a.dataset.view === "chat") go("chat");
      else open(a.dataset.panel || (a.dataset.tab ? panel.id : panels[0].id));
    });
    $("add-panel").onclick = addPanel;
    if (touch) swipePanels($("view-panel"));
    addEventListener("popstate", () => {
      const p = location.pathname;
      const on = p.startsWith("/chat/") ? decodeURIComponent(p.slice(6)) : null;
      if (p === "/chat") go("chat", { push: false });
      else if (on) openChat(on === "new" ? null : on, { push: false, within: within() });
      else open(p.startsWith("/p/") ? decodeURIComponent(p.slice(3)) : panels[0].id, { push: false });
    });

    // Back in the app after a while (a phone app is paused when it's not in front):
    // every widget asks again, rather than showing what it had before.
    let away = null;
    document.addEventListener("visibilitychange", () => {
      if (document.hidden) { away = Date.now(); return; }
      if (away && Date.now() - away > 30_000 && !editing && view === "panel") {
        answers.clear();
        drawPanel();
      }
      away = null;
    });

    $("edit").onclick = () => {
      edit();
      if (editing && !touch) $("panel-name")?.focus();
    };
    const newWidget = () => compose("make a widget that shows ", { fresh: true });
    const newPanel = () => {
      document.documentElement.classList.remove("no-rail");
      if (!$("add-panel").hidden) addPanel();
    };
    Object.assign(WhittleKit.commands, {
      chat: () => go("chat"),
      "new-chat": () => openChat(null),
      "new-widget": newWidget,
      "new-panel": newPanel,
      edit: () => { if (view !== "panel") go("panel"); $("edit").click(); },
      refresh: () => { if (view === "panel") { answers.clear(); drawPanel(); } },
      next: () => step(1),
      previous: () => step(-1),
    });
    // What the menu bar asked for on a page that isn't this one.
    const wanted = { "#new-widget": newWidget, "#new-panel": newPanel }[location.hash];
    if (wanted) { history.replaceState(null, "", location.pathname); loaded.then(wanted); }
    $("new").onclick = newWidget;
    $("chat-more").onclick = () => {
      const box = $("chat-more").getBoundingClientRect();
      chatMenu(chats.find((c) => c.id === chat), box.left, box.bottom + 4);
    };

    const text = $("text");
    $("say").onsubmit = (e) => {
      e.preventDefault();
      const own = OWN.find((c) => text.value.trim() === `/${c.name}` && (!c.when || c.when()));
      if (own) return takeSlash(own);
      // Only its button stops the answer: Return pressed once too often doesn't.
      if (e.submitter?.classList.contains("a-stop")) return stop();
      send(text.value, files);
    };
    text.oninput = () => {
      grow();
      ready();
      if (slashShut !== null && !text.value.startsWith(slashShut)) slashShut = null;
      else if (slashShut !== null) slashShut = text.value;
      slashAt = 0;
      if (text.value.startsWith("/")) findNamed();
      drawSlash();
    };
    text.onblur = () => { $("slash").hidden = true; text.setAttribute("aria-expanded", "false"); };
    text.onfocus = drawSlash;
    text.onkeydown = (e) => {
      if (slashKey(e)) { e.preventDefault(); e.stopPropagation(); return; }
      if (e.key === "Enter" && (e.ctrlKey || e.metaKey) && !e.isComposing) { e.preventDefault(); return send(text.value, files, true); }
      if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); $("say").requestSubmit(); }
      // As in a terminal: the last one typed, to change it.
      if (e.key === "ArrowUp" && !text.value && !files.length && waiting().length) { e.preventDefault(); takeBack(waiting().at(-1)); }
    };
    document.addEventListener("keydown", (e) => {
      if (e.key !== "Escape" || e.defaultPrevented || e.isComposing || view !== "chat" || !going() || document.querySelector("dialog[open]")) return;
      e.preventDefault();
      stop();
    });
    // In the app, ⌘1 to ⌘9 are the panels. In a browser those are its tabs.
    if (mac && window.isTauri) document.addEventListener("keydown", (e) => {
      if (!e.metaKey || e.shiftKey || e.altKey || e.ctrlKey || !/^[1-9]$/.test(e.key) || !panels[e.key - 1]) return;
      e.preventDefault();
      open(panels[e.key - 1].id);
    });
    document.addEventListener("keydown", (e) => { if ((e.metaKey || e.ctrlKey) && e.key === "k") { e.preventDefault(); go("chat"); } });

    // Raycast and the desktop app can open /chat?ask=… to start with a question.
    const ask = new URLSearchParams(location.search).get("ask");
    // A question starts a chat of its own. A change to a widget carries on in the last one.
    if (ask) {
      const fresh = !/^\s*@/.test(ask) || (chat && isBusy(chat));
      (fresh ? openChat(null, { push: false }) : loaded).then(() => send(ask));
    }
  });
