  const $ = (id) => document.getElementById(id);
  // On a touch screen, focusing a field opens the keyboard over the page: only on a tap.
  const touch = matchMedia("(pointer: coarse)").matches;
  // kit.js runs first: both are deferred, and it comes earlier on the page.
  const { el } = WhittleKit;
  const button = (label, cls, onclick, extra = {}) => {
    const b = el("button", `k-button ${cls || ""}`, label);
    b.type = "button";
    b.onclick = onclick;
    Object.entries(extra).forEach(([k, v]) => b.setAttribute(k, v));
    return b;
  };

  // On a Mac, widgets and panels have menus: the right button, or the button in a widget's corner.
  const mac = document.documentElement.classList.contains("mac");

  let key, sizes;
  // Where the models run, and what to offer on an empty panel or chat. The iPhone app sets its own.
  let place = "this Mac";
  let starts = ["battery and disk", "the time in Tokyo and Lisbon", "which docker containers are running"];
  let panel = { id: "main", name: "Main" };
  let panels = [];
  let widgets = [];
  let editing = false;
  let view = "panel";
  const mounted = new Map();
  // Each board's last answer, so drawing a panel again (editing it, coming back to
  // it) shows that answer and asks again only when it's due, not every board at once.
  const answers = new Map();
  const asks = (w) => `${w.model}\n${w.request}\n${JSON.stringify(w.feed || w.answer || "")}`;
  // What runs again by itself, or can: a board, and an answer with a command of its own.
  const lasting = (s) => (s % 3600 === 0 ? `${s / 3600} h` : s % 60 === 0 ? `${s / 60} min` : `${s} s`);
  const repeats = (w) => w.block === "board" || !!w.feed;
  const LAST = "whittle-assistant-panel";
  const at = (id) => `/p/${encodeURIComponent(id)}`;

  // The chat is kept by the assistant; the page shows the last few, and earlier ones when asked.
  // With a widget's name in `thread`, only what was said about it shows, and what's typed changes it.
  const LAST_TURNS = 10;
  let turns = [];
  let thread = null;
  let oldest = null;

  // There are many chats. `chat` is the one open, or null for a new one, which is made when
  // its first message is sent. Any number can be being answered: `busy` has the ones this page
  // asked in, each with the lines that show while it waits.
  const CHATS = 8;
  const OLDER = 20;
  // Under a project, whose chats take turns with the other projects' (page.ex).
  const IN_PROJECT = 5;
  const olderIn = new Map();
  // As many as are kept (history.ex): the oldest goes when there's another.
  const KEPT = 200;
  let chats = [];
  let chat = null;
  // The projects there are, and the one a new chat will be in.
  let projects = [];
  let project = null;
  let older = 0;
  let making = false;
  const busy = new Map();
  const unread = new Set();
  // Chats whose last reply still waits for a yes or no here.
  const unanswered = new Set();
  // What's typed and attached but not sent, for each chat, so moving between them loses nothing.
  const drafts = new Map();
  let files = [];
  // Goes up each time what the chat shows changes, so a slow answer about another isn't drawn.
  let visit = 0;

  async function api(method, path, body) {
    let res;
    try {
      res = await fetch(path, {
        method,
        headers: { "content-type": body instanceof Blob ? "application/octet-stream" : "application/json", "x-assistant-key": key },
        body: body == null ? undefined : body instanceof Blob ? body : JSON.stringify(body),
      });
    } catch {
      throw new Error("The assistant isn't running. Start it again: whittle-assistant open");
    }
    const reply = await res.json().catch(() => ({ status: "error", why: "The assistant answered in a way this page doesn't know. Reload it." }));
    // A slow reply has started as 200 before it fails, so it says so itself.
    if (!res.ok || reply?.failed) throw new Error(reply.why || "That didn't work.");
    return reply;
  }

  // ---- The spaces: each panel, and the chat ----

  function go(to, { push = true } = {}) {
    view = to;
    $("view-panel").hidden = view !== "panel";
    $("view-chat").hidden = view !== "chat";
    const pane = $(view === "chat" ? "view-chat" : "view-panel");
    if (!mac && !still()) pane.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 160, easing: "ease-out" });
    if (view === "chat" && chat && !thread) unread.delete(chat);
    drawRail();
    titles();
    const path = view === "chat" ? chatPath() : at(panel.id);
    if (push && location.pathname + location.search !== path) history.pushState(null, "", path);
    if (view === "chat") { toEnd(); if (!touch) $("text").focus(); }
  }

  // Shows a panel, fetched again, in place of the one shown.
  async function open(id, { push = true, highlight } = {}) {
    const was = panels.findIndex((p) => p.id === panel.id), now = panels.findIndex((p) => p.id === id);
    const side = !mac && view === "panel" && was !== now && was >= 0 && now >= 0 ? (now > was ? 1 : -1) : 0;
    try {
      take(await api("GET", `/api/panels/${encodeURIComponent(id)}`));
    } catch (error) {
      go("panel", { push });
      notice(error.message);
      return;
    }
    editing = false;
    setEditing();
    go("panel", { push });
    drawPanel();
    if (side && !still()) $("panel").animate([{ transform: `translateX(${side * 28}px)`, opacity: 0 }, { transform: "none", opacity: 1 }], { duration: 260, easing: EASE });
    refreshPins();
    if (highlight) mark(highlight);
  }

  // What the API gives for a panel: which one, its widgets, and every panel.
  function take(board) {
    panel = board.panel;
    widgets = board.widgets;
    panels = board.panels;
    if (board.sizes) sizes = board.sizes;
    try { localStorage.setItem(LAST, panel.id); } catch {}
  }

  // Takes a panel from the API and draws it, with the rail.
  function show(board) { take(board); drawPanel(); drawRail(); }
