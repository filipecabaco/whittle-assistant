// Whittle Assistant: the panels of widgets and the chat, drawn with the kit.
// Like kit.js, everything from Whittle or a model goes on the page as text, never HTML.
(() => {
  "use strict";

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

  // The rail: the chats, then every panel, the one shown marked.
  function drawRail() {
    drawChats();
    $("panels").replaceChildren(...panels.map((p) => {
      const li = el("li");
      const a = el("a", "a-nav");
      a.href = at(p.id);
      a.dataset.view = "panel";
      a.dataset.panel = p.id;
      const dot = el("span", "a-dot");
      dot.setAttribute("aria-hidden", "true");
      a.append(dot, el("span", "a-name", p.name));
      if (p.count) a.append(el("span", "a-count", p.count));
      if (view === "panel" && p.id === panel.id) a.setAttribute("aria-current", "page");
      if (mac) a.oncontextmenu = (e) => { e.preventDefault(); panelMenu(p, e.clientX, e.clientY); };
      li.append(a);
      return li;
    }));
    const tabs = document.querySelector('.a-rail [data-tab="chat"]');
    if (view === "chat") tabs.setAttribute("aria-current", "page");
    else tabs.removeAttribute("aria-current");
    // On a phone the tab bar has one Panels tab, and the panels are chosen at the top of it.
    const tab = document.querySelector('.a-rail [data-tab="panels"]');
    if (tab) { if (view === "panel") tab.setAttribute("aria-current", "page"); else tab.removeAttribute("aria-current"); }
    const sw = $("switch");
    if (sw) {
      const add = button("New panel", "ghost a-chip", () => addPanel(add));
      add.id = "add-panel-here";
      sw.replaceChildren(...panels.map((p) => {
        const b = button(p.name, `outline a-chip`, () => open(p.id));
        b.dataset.panel = p.id;
        if (p.id === panel.id) b.setAttribute("aria-current", "true");
        if (touch) holdChip(b, p);
        return b;
      }), add);
    }
  }

  // A new panel, named in the rail where it will be.
  function addPanel(from) {
    WhittleKit.foldSection("panels", false);
    const add = from instanceof HTMLElement ? from : $("add-panel");
    const form = el("form", "a-add-form");
    const input = el("input", "k-input");
    input.placeholder = "Name, such as Work";
    input.maxLength = 40;
    input.setAttribute("aria-label", "The new panel's name");
    form.append(input);
    add.hidden = true;
    add.after(form);
    input.focus();
    // Taking the form away blurs its field, which would ask for this again.
    const done = () => { input.onblur = null; form.remove(); add.hidden = false; };
    input.onkeydown = (e) => { if (e.key === "Escape") { done(); add.focus(); } };
    input.onblur = () => { if (!input.value.trim() && !input.disabled) done(); };
    form.onsubmit = async (e) => {
      e.preventDefault();
      const name = input.value.trim();
      if (!name) return;
      input.disabled = true;
      try {
        const board = await api("POST", "/api/panels", { name });
        done();
        await open(board.panel.id);
      } catch (error) {
        input.disabled = false;
        input.focus();
        notice(error.message);
      }
    };
  }

  // Opens the chat with something to finish typing: a new one when it starts something (`fresh`).
  function compose(text, { fresh = false } = {}) {
    if (fresh && (chat || thread)) openChat(null);
    else go("chat");
    const t = $("text");
    t.value = text;
    grow();
    drawSlash();
    t.focus();
    t.setSelectionRange(text.length, text.length);
  }

  // ---- A panel ----

  function drawPanel() {
    mounted.forEach((m) => m.stop());
    mounted.clear();
    const visible = widgets.filter((w) => !w.hidden);
    const list = editing ? widgets : visible;

    $("panel-title").textContent = panel.name;
    if (mac) $("panel-sub").textContent = `${visible.length} ${visible.length === 1 ? "widget" : "widgets"}${widgets.length > visible.length ? `, ${widgets.length - visible.length} hidden` : ""}`;
    else $("panel-sub").textContent = widgets.length
      ? `${visible.length} ${visible.length === 1 ? "widget" : "widgets"}${widgets.length > visible.length ? `, ${widgets.length - visible.length} hidden` : ""}, each asking one of Whittle's models on ${place}.`
      : `Widgets that each ask one of Whittle's models on ${place}.`;

    $("panel").replaceChildren(...(editing ? [settings()] : []), ...(list.length ? list.map(card) : [empty()]));
  }

  // What an empty panel offers: a few widgets to make right here, or the chat.
  function empty() {
    const n = el("div", "a-empty");
    n.append(el("h2", "a-empty-title", `Nothing on ${panel.name} yet`), el("p", "a-empty-text", `A widget asks one of Whittle's models on ${place} and shows the answer, again every so often. Start with one of these, or describe your own.`));
    const row = el("div", "a-starts");
    starts.slice(0, 8).forEach((s) => {
      const b = button(s, "outline a-start", () => make(s, b));
      row.append(b);
    });
    row.append(button("Describe one in the chat", "ghost", () => compose("make a widget that shows ", { fresh: true })));
    n.append(row);
    return n;
  }

  async function make(request, b) {
    b.disabled = true;
    b.textContent = `Making ${request}…`;
    try {
      const reply = await api("POST", "/api/widgets", { request, panel: panel.id });
      await reload(reply.widget?.name);
    } catch (error) {
      b.disabled = false;
      b.textContent = request;
      notice(error.message);
    }
  }

  function card(w) {
    const n = el("section", `k-card a-widget${w.hidden ? " a-off" : ""}`);
    // Its columns and rows; narrower screens give it at least half the row.
    n.style.setProperty("--c", w.columns || 3);
    n.style.setProperty("--cm", Math.max(w.columns || 3, 3));
    n.style.setProperty("--r", w.rows || 1);
    n.classList.toggle("a-short", (w.rows || 1) === 1);
    n.dataset.name = w.name;
    n.setAttribute("aria-label", w.title);

    const head = el("div", "a-widget-head");
    const title = el("h2", "a-widget-title");
    const link = el("a", null, w.title);
    link.href = `/w/${encodeURIComponent(w.name)}`;
    link.title = "Open it on a page of its own";
    title.append(link);
    head.append(title, el("span", "k-badge secondary", w.model));
    n.append(head);

    if (editing) n.append(tools(w));

    const body = el("div", "k-root a-widget-body");
    n.append(body);
    if (!w.hidden) {
      const last = answers.get(w.name);
      const kept = last && last.asks === asks(w) ? last : {};
      mounted.set(w.name, WhittleKit.mount(body, w.view, {
        app: w,
        key,
        remember: w.name,
        url: `/api/widgets/${encodeURIComponent(w.name)}/run`,
        result: kept.result ?? w.answer,
        refresh: w.block === "answer" && !w.feed ? () => change(w.name).then(() => send("refresh")) : null,
        updated: kept.updated,
        ran: kept.ran,
        // Only an answer: an error is tried again, and a question waits for the person on the page.
        done: (result, updated) => {
          if (["error", "ask", "choose"].includes(result.status)) answers.delete(w.name);
          else answers.set(w.name, { asks: asks(w), result, updated, ran: Date.now() });
        },
      }));
    }
    else body.append(el("p", "k-meta", "Hidden here. Show it to put it back."));

    if (mac && !touch) dragTile(n, w);
    if (editing && !(mac && !touch)) {
      n.draggable = true;
      n.ondragstart = (e) => { e.dataTransfer.setData("text/plain", w.name); n.classList.add("a-dragging"); };
      n.ondragend = () => n.classList.remove("a-dragging");
      n.ondragover = (e) => { e.preventDefault(); n.classList.add("a-over"); };
      n.ondragleave = () => n.classList.remove("a-over");
      n.ondrop = (e) => { e.preventDefault(); n.classList.remove("a-over"); move(e.dataTransfer.getData("text/plain"), w.name); };
      // By touch, from the grip in its corner: onto another widget to go there, or onto a panel's chip to move to it.
      const grip = button("", "ghost k-icon-button a-grip", null, { "aria-label": `Drag ${w.title}`, title: "Drag to move" });
      grip.innerHTML = '<svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true"><circle cx="9" cy="6" r="1.6"/><circle cx="15" cy="6" r="1.6"/><circle cx="9" cy="12" r="1.6"/><circle cx="15" cy="12" r="1.6"/><circle cx="9" cy="18" r="1.6"/><circle cx="15" cy="18" r="1.6"/></svg>';
      grip.onpointerdown = (e) => touchDrag(e, n, w);
      n.querySelector(".a-widget-head").append(grip);
    } else if (touch) {
      hold(n, w);
    } else if (mac && !editing) {
      const more = button("", "ghost k-icon-button a-more-button", () => {
        const box = more.getBoundingClientRect();
        widgetMenu(w, n, box.left, box.bottom + 4);
      }, { "aria-label": `Actions for ${w.title}`, "aria-haspopup": "menu", title: "Actions" });
      more.innerHTML = '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><circle cx="5" cy="12" r="2.2"/><circle cx="12" cy="12" r="2.2"/><circle cx="19" cy="12" r="2.2"/></svg>';
      n.append(more);
      n.addEventListener("contextmenu", (e) => {
        // Text that's selected, or being typed, keeps the system's menu, with Copy and Look Up.
        if (e.target.closest("input, textarea") || String(getSelection())) return;
        e.preventDefault();
        widgetMenu(w, n, e.clientX, e.clientY, e.target.closest("a.k-link"));
      });
    }
    return n;
  }

  // ---- With a mouse, on a Mac: a tile is picked up and put down, in edit mode or not. ----

  const TEXT = "button, input, select, textarea, summary, .k-table, .k-list, .k-code, .k-md, .k-json, .k-tree, .k-kanban, .k-timeline, .a-resize";

  // Picking it up anywhere but on a control, or on text someone may want to copy, lifts a
  // copy that follows the pointer, and leaves its place in the grid, which moves as the
  // others make room. Dropped on a panel in the sidebar, it goes there. Escape puts it back.
  function dragTile(n, w) {
    n.querySelector(".a-widget-title a").draggable = false;
    resizeTile(n, w);
    n.addEventListener("pointerdown", (e) => {
      if (e.button !== 0 || e.ctrlKey || e.target.closest(TEXT)) return;
      const grid = $("panel"), pane = $("view-panel");
      const from = { x: e.clientX, y: e.clientY };
      const tiles = () => [...grid.querySelectorAll(".a-widget")];
      const before = tiles();
      let ghost = null, grab, at = from, over = null, settled = 0, scroller;

      const lift = () => {
        const r = n.getBoundingClientRect();
        grab = { x: from.x - r.left, y: from.y - r.top };
        ghost = n.cloneNode(true);
        ghost.classList.add("a-ghost");
        ghost.setAttribute("aria-hidden", "true");
        Object.assign(ghost.style, { width: `${r.width}px`, height: `${r.height}px`, left: `${r.left}px`, top: `${r.top}px` });
        document.body.append(ghost);
        n.classList.add("a-slot");
        document.body.classList.add("a-moving");
        // Held near the top or the bottom, the panel scrolls under it.
        scroller = setInterval(() => {
          const box = pane.getBoundingClientRect();
          if (at.x < box.left) return;
          if (at.y < box.top + 70) pane.scrollTop -= 10;
          else if (at.y > box.bottom - 50) pane.scrollTop += 10;
        }, 16);
      };

      const move = (m) => {
        at = { x: m.clientX, y: m.clientY };
        if (!ghost) {
          if (Math.hypot(at.x - from.x, at.y - from.y) < 5) return;
          lift();
        }
        ghost.style.transform = `translate(${at.x - from.x}px, ${at.y - from.y}px) scale(1.02)`;
        const hit = document.elementFromPoint(at.x, at.y);
        const row = hit?.closest(".a-rail a[data-panel]");
        const to = row && row.dataset.panel !== panel.id ? row : null;
        if (to !== over) { over?.classList.remove("a-over"); over = to; over?.classList.add("a-over"); }
        ghost.classList.toggle("a-leaving", !!over);
        // While the others are still moving out of the way, where they are says nothing.
        if (over || performance.now() < settled) return;
        const t = hit?.closest("#panel .a-widget");
        const all = tiles();
        let change = null;
        if (t && t !== n) {
          // Past the middle of the one it's over, in the direction it came from.
          const a = n.getBoundingClientRect(), b = t.getBoundingClientRect();
          const beside = a.top < b.bottom - 8 && b.top < a.bottom - 8;
          const past = beside ? at.x > b.left + b.width / 2 : at.y > b.top + b.height / 2;
          const later = all.indexOf(n) < all.indexOf(t);
          if (later && past) change = () => t.after(n);
          else if (!later && !past) change = () => t.before(n);
        } else if (!t && hit && pane.contains(hit)) {
          const last = all.at(-1), b = last.getBoundingClientRect();
          if (last !== n && (at.y > b.bottom || (at.y > b.top && at.x > b.right))) change = () => last.after(n);
        }
        if (change) {
          flip(all.filter((x) => x !== n), change);
          settled = performance.now() + (still() ? 0 : 200);
        }
      };

      const finish = async (cancelled) => {
        removeEventListener("pointermove", move);
        removeEventListener("pointerup", up);
        removeEventListener("pointercancel", cancel);
        removeEventListener("blur", cancel);
        removeEventListener("keydown", key, true);
        if (!ghost) return;
        clearInterval(scroller);
        document.body.classList.remove("a-moving");
        // Letting go over its title isn't a click on it.
        const stop = (c) => { c.preventDefault(); c.stopPropagation(); };
        addEventListener("click", stop, true);
        setTimeout(() => removeEventListener("click", stop, true), 0);
        const target = over;
        over?.classList.remove("a-over");
        const land = async (r, small) => {
          const g = ghost.getBoundingClientRect();
          if (!still()) await ghost.animate(
            [{ transform: ghost.style.transform }, { transform: `translate(${r.left - g.left + (at.x - from.x) + (small ? r.width / 2 - g.width / 2 : 0)}px, ${r.top - g.top + (at.y - from.y) + (small ? r.height / 2 - g.height / 2 : 0)}px) scale(${small ? 0.1 : 1})`, opacity: small ? 0 : 1 }],
            { duration: 200, easing: EASE },
          ).finished.catch(() => {});
          ghost.remove();
          n.classList.remove("a-slot");
        };
        if (target && !cancelled) {
          await land(target.getBoundingClientRect(), true);
          return moveTo(w, target.dataset.panel);
        }
        if (cancelled) flip(tiles().filter((x) => x !== n), () => grid.append(...before));
        await land(n.getBoundingClientRect(), false);
        const order = tiles().map((x) => x.dataset.name);
        if (cancelled || order.join("\n") === before.map((x) => x.dataset.name).join("\n")) return;
        // Hidden ones aren't on the page outside edit mode: they stay last.
        await save({ order: [...order, ...widgets.map((x) => x.name).filter((name) => !order.includes(name))] });
      };
      const up = () => finish(false);
      const cancel = () => finish(true);
      const key = (k) => { if (k.key === "Escape" && ghost) { k.preventDefault(); k.stopPropagation(); finish(true); } };
      addEventListener("pointermove", move);
      addEventListener("pointerup", up);
      addEventListener("pointercancel", cancel);
      addEventListener("blur", cancel);
      addEventListener("keydown", key, true);
    });
  }

  // Its corner, dragged, takes more or fewer of the panel's columns and rows. The menu
  // has the sizes by name, for the keyboard.
  function resizeTile(n, w) {
    const corner = el("div", "a-resize");
    corner.title = "Drag to resize";
    corner.setAttribute("aria-hidden", "true");
    n.append(corner);
    corner.addEventListener("pointerdown", (e) => {
      if (e.button !== 0) return;
      e.preventDefault();
      const grid = $("panel"), box = grid.getBoundingClientRect(), r = n.getBoundingClientRect();
      const style = getComputedStyle(grid), gap = parseFloat(style.columnGap) || 0;
      const most = { c: sizes?.columns || 6, r: sizes?.rows || 3 };
      const column = (box.width + gap) / most.c, high = parseFloat(style.getPropertyValue("--a-row")) + gap;
      const off = { x: r.right - e.clientX, y: r.bottom - e.clientY };
      const clamp = (v, max) => Math.max(1, Math.min(max, Math.round(v)));
      let size = `${w.columns}x${w.rows}`;
      const set = (c, rows) => { n.style.setProperty("--c", c); n.style.setProperty("--cm", c); n.style.setProperty("--r", rows); };
      corner.setPointerCapture(e.pointerId);
      n.classList.add("a-resizing");
      corner.onpointermove = (m) => {
        const c = clamp((m.clientX + off.x - r.left + gap) / column, most.c);
        const rows = clamp((m.clientY + off.y - r.top + gap) / high, most.r);
        if (`${c}x${rows}` === size) return;
        size = `${c}x${rows}`;
        flip([...grid.querySelectorAll(".a-widget")].filter((x) => x !== n), () => set(c, rows));
      };
      const done = (keep) => {
        corner.onpointermove = corner.onpointerup = corner.onpointercancel = null;
        n.classList.remove("a-resizing");
        if (!keep) set(w.columns, w.rows);
        else if (size !== `${w.columns}x${w.rows}`) save({ sizes: { [w.name]: size } });
      };
      corner.onpointerup = () => done(true);
      corner.onpointercancel = () => done(false);
    });
  }

  // Everything a widget can do, without going into edit mode.
  function widgetMenu(w, n, x, y, link) {
    const names = Object.entries(sizes?.named || {});
    const others = panels.filter((p) => p.id !== panel.id);
    n.classList.add("a-menu-open");
    WhittleKit.menu([
      ...(link ? [...WhittleKit.linkItems(link), "-"] : []),
      { heading: `Answered by ${w.model === "large" ? "the large model" : w.model}` },
      repeats(w) && { label: "Refresh", act: () => mounted.get(w.name)?.run({ fresh: true }) },
      w.block === "answer" && !w.feed && { label: "Refresh on a Timer…", act: () => timed(w.name) },
      { label: "Open", act: () => location.assign(`/w/${encodeURIComponent(w.name)}`) },
      { label: "Change in Chat…", act: () => change(w.name) },
      "-",
      ...names.map(([name, size]) => ({ label: name[0].toUpperCase() + name.slice(1), checked: size === `${w.columns}x${w.rows}`, act: () => save({ sizes: { [w.name]: size } }) })),
      "-",
      ...others.slice(0, 8).map((p) => ({ label: `Move to ${p.name}`, act: () => moveTo(w, p.id) })),
      others.length > 0 && "-",
      { label: "Hide", act: () => toggle(w) },
      { label: "Remove…", act: () => remove(w) },
    ], { x, y, closed: () => n.classList.remove("a-menu-open") });
  }

  function edit(on = !editing) {
    editing = on;
    setEditing();
    drawPanel();
  }

  // The sidebar's menu for a panel. Its name is changed in edit mode, where its field is.
  async function panelMenu(p, x, y) {
    WhittleKit.menu([
      { label: "Rename…", act: async () => { if (p.id !== panel.id || view !== "panel") await open(p.id); edit(true); $("panel-name")?.select(); } },
      ...moves(p.project, (id) => movePanel(p, id)),
      { label: "Remove…", disabled: panels.length < 2, act: async () => { if (p.id !== panel.id || view !== "panel") await open(p.id); await removePanel(); } },
    ], { x, y });
  }

  // The panel before or after this one, round to the other end.
  function step(by) {
    const i = panels.findIndex((p) => p.id === panel.id);
    open(panels[(i + by + panels.length) % panels.length].id);
  }

  // In edit mode: where it goes, how wide, which panel, and changing or removing it.
  function tools(w) {
    const bar = el("div", "a-tools");
    const i = widgets.indexOf(w);

    // Its size: columns of the panel's 6, and rows.
    const cols = choice(`How many columns ${w.title} takes`, range(sizes?.columns || 6).map((c) => [c, `${c} ${c === 1 ? "column" : "columns"}`]), w.columns);
    const rows = choice(`How many rows ${w.title} takes`, range(sizes?.rows || 3).map((r) => [r, `${r} ${r === 1 ? "row" : "rows"}`]), w.rows);
    cols.onchange = rows.onchange = () => save({ sizes: { [w.name]: `${cols.value}x${rows.value}` } }, w.name);

    const earlier = button("Earlier", "ghost", () => move(w.name, widgets[i - 1].name), { "aria-label": `Move ${w.title} earlier` });
    const later = button("Later", "ghost", () => move(w.name, widgets[i + 1].name, true), { "aria-label": `Move ${w.title} later` });
    earlier.disabled = i === 0;
    later.disabled = i === widgets.length - 1;
    bar.append(titleField(w), earlier, later, cols, rows);

    // How often it runs again.
    if (repeats(w)) {
      const often = [[10, "10 s"], [30, "30 s"], [60, "1 min"], [300, "5 min"], [600, "10 min"], [900, "15 min"], [3600, "1 h"]];
      if (w.every && !often.some(([s]) => s === w.every)) often.push([w.every, lasting(w.every)]);
      const every = choice(`How often ${w.title} runs again`, [...(w.feed ? [[0, "Only when asked"]] : []), ...often.sort((a, b) => a[0] - b[0]).map(([s, t]) => [s, `Every ${t}`])], w.every || 0);
      every.onchange = () => setEvery(w, Number(every.value));
      bar.append(every);
    }

    if (panels.length > 1) {
      const to = el("select", "k-select a-size");
      to.setAttribute("aria-label", `Move ${w.title} to another panel`);
      const stay = el("option", null, `On ${panel.name}`);
      stay.value = "";
      to.append(stay, ...panels.filter((p) => p.id !== panel.id).map((p) => { const o = el("option", null, `Move to ${p.name}`); o.value = p.id; return o; }));
      to.onchange = () => to.value && moveTo(w, to.value);
      bar.append(to);
    }

    bar.append(
      button(w.hidden ? "Show" : "Hide", "ghost", () => toggle(w)),
      button("Change in chat", "ghost", () => change(w.name)),
      button("Remove", "ghost a-danger", () => remove(w)),
    );
    return bar;
  }

  // The widget's title, changed where it is: Return or leaving the field saves it.
  function titleField(w) {
    const input = el("input", "k-input a-title-field");
    input.value = w.title;
    input.maxLength = 80;
    input.setAttribute("aria-label", `Title of ${w.title}`);
    input.onchange = () => retitle(w, input);
    input.onkeydown = (e) => {
      if (e.key === "Enter") { e.preventDefault(); input.blur(); }
      if (e.key === "Escape") { input.value = w.title; input.blur(); }
    };
    return input;
  }

  async function retitle(w, input) {
    const title = input.value.trim();
    if (!title || title === w.title) { input.value = w.title; return; }
    try {
      await api("PUT", `/api/widgets/${encodeURIComponent(w.name)}/title`, { title });
      await reload();
    } catch (error) {
      input.value = w.title;
      notice(error.message);
    }
  }

  function choice(label, options, value) {
    const s = el("select", "k-select a-size");
    s.setAttribute("aria-label", label);
    options.forEach(([v, text]) => { const o = el("option", null, text); o.value = String(v); s.append(o); });
    s.value = String(value);
    return s;
  }

  function range(n) {
    return Array.from({ length: n }, (_, i) => i + 1);
  }

  async function setEvery(w, seconds) {
    try {
      await api("PUT", `/api/widgets/${encodeURIComponent(w.name)}/every`, { every: seconds });
      await reload();
      document.querySelector(`.a-widget[data-name="${CSS.escape(w.name)}"] .a-tools select[aria-label^="How often"]`)?.focus();
    } catch (error) {
      notice(error.message);
    }
  }

  // In edit mode, above the widgets: the panel's name, and removing it.
  function settings() {
    const n = el("div", "a-settings");
    const field = el("div", "a-field");
    const label = el("label", "k-label", "Name");
    const input = el("input", "k-input a-rename");
    input.id = "panel-name";
    label.htmlFor = input.id;
    input.value = panel.name;
    input.maxLength = 40;
    input.onchange = async () => {
      const name = input.value.trim();
      if (!name || name === panel.name) { input.value = panel.name; return; }
      await save({ name });
      document.title = `${panel.name} · Whittle Assistant`;
      refreshPins();
    };
    input.onkeydown = (e) => { if (e.key === "Enter") { e.preventDefault(); input.blur(); } };
    field.append(label, input);
    n.append(field);
    if (panels.length > 1) n.append(button("Remove panel", "ghost a-danger", removePanel));
    return n;
  }

  async function removePanel({ asked = false } = {}) {
    const to = panels.find((p) => p.id !== panel.id);
    const first = panels[0].id === panel.id ? to : panels[0];
    const what = widgets.length ? ` Its ${widgets.length === 1 ? "widget moves" : `${widgets.length} widgets move`} to ${first.name}.` : "";
    if (!asked && !(await sure(`Remove ${panel.name}?`, what.trim(), "Remove"))) return;
    try {
      const reply = await api("DELETE", `/api/panels/${encodeURIComponent(panel.id)}`);
      await open(reply.panels[0].id);
    } catch (error) {
      notice(error.message);
    }
  }

  // ---- By touch: hold a widget to lift it, then drag it or let go for its actions ----

  const still = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
  const EASE = "cubic-bezier(0.16, 1, 0.3, 1)";
  let holding = false;

  // Moves what changed place smoothly instead of jumping: where each was, the change, then from there to here.
  function flip(nodes, change) {
    const before = new Map(nodes.map((x) => [x, x.getBoundingClientRect()]));
    change();
    if (still()) return;
    nodes.forEach((x) => {
      const a = before.get(x), b = x.getBoundingClientRect();
      const dx = a.left - b.left, dy = a.top - b.top;
      if (dx || dy) x.animate([{ transform: `translate(${dx}px, ${dy}px)` }, { transform: "none" }], { duration: 260, easing: EASE });
    });
  }

  // Holding a widget a moment lifts it. Moving then drags it: over other widgets they make room,
  // over a panel's name it goes to that panel. Letting go without moving opens its actions.
  function hold(n, w) {
    let timer = null, from = null, lifted = false, drag = null;
    const reset = () => { clearTimeout(timer); timer = null; };
    n.addEventListener("touchstart", (e) => {
      if (e.touches.length !== 1 || e.target.closest("button, a, select, input")) return;
      const t = e.touches[0];
      from = { x: t.clientX, y: t.clientY };
      timer = setTimeout(() => {
        timer = null;
        lifted = holding = true;
        n.classList.add("a-held");
        $("panel").classList.add("a-holding");
      }, 380);
    }, { passive: true });
    n.addEventListener("touchmove", (e) => {
      const t = e.touches[0];
      const moved = Math.hypot(t.clientX - from.x, t.clientY - from.y);
      if (timer && moved > 8) return reset();
      if (!lifted) return;
      e.preventDefault();
      if (!drag && moved > 6) drag = startDrag(n, w, from);
      drag?.move(t.clientX, t.clientY);
    }, { passive: false });
    const end = (e) => {
      reset();
      if (!lifted) return;
      lifted = false;
      $("panel").classList.remove("a-holding");
      n.classList.remove("a-held");
      if (drag) { const d = drag; drag = null; d.drop(e.type === "touchcancel"); }
      else if (e.type !== "touchcancel") widgetSheet(w);
      setTimeout(() => { holding = false; }, 50);
    };
    n.addEventListener("touchend", end);
    n.addEventListener("touchcancel", end);
    n.addEventListener("contextmenu", (e) => e.preventDefault());
  }

  function startDrag(n, w, from) {
    const grid = $("panel");
    const others = () => [...grid.querySelectorAll(".a-widget")].filter((x) => x !== n);
    const first = n.getBoundingClientRect();
    const grab = { x: from.x - first.left, y: from.y - first.top };
    let tx = 0, ty = 0, chip = null;
    n.classList.add("a-dragging");

    const place = (x, y) => {
      const r = n.getBoundingClientRect();
      tx = x - grab.x - (r.left - tx);
      ty = y - grab.y - (r.top - ty);
      n.style.transform = `translate(${tx}px, ${ty}px) scale(1.03)`;
    };
    const under = (x, y) => {
      n.style.visibility = "hidden";
      const hit = document.elementFromPoint(x, y);
      n.style.visibility = "";
      return hit?.closest(".a-widget, .a-chip[data-panel]");
    };

    return {
      move(x, y) {
        const t = under(x, y);
        const to = t?.dataset.panel && t.dataset.panel !== panel.id ? t : null;
        if (chip !== to) { chip?.classList.remove("a-over"); chip = to; chip?.classList.add("a-over"); }
        n.classList.toggle("a-leaving", !!chip);
        if (t && t.classList.contains("a-widget") && t !== n) {
          const box = t.getBoundingClientRect();
          const after = y > box.top + box.height / 2;
          if ((after ? t.nextElementSibling : t.previousElementSibling) !== n)
            flip(others(), () => (after ? t.after(n) : t.before(n)));
        }
        place(x, y);
        // Near the top or bottom, the panel scrolls with the finger.
        if (y < 90) scrollBy(0, -12);
        else if (y > innerHeight - 140) scrollBy(0, 12);
      },
      async drop(cancelled) {
        n.classList.remove("a-dragging", "a-leaving");
        const to = chip;
        chip?.classList.remove("a-over");
        if (to && !cancelled) {
          const c = to.getBoundingClientRect(), r = n.getBoundingClientRect();
          const dx = c.left + c.width / 2 - (r.left + r.width / 2), dy = c.top + c.height / 2 - (r.top + r.height / 2);
          const go = still() ? null : n.animate([{ transform: n.style.transform, opacity: 1 }, { transform: `translate(${tx + dx}px, ${ty + dy}px) scale(.2)`, opacity: 0 }], { duration: 240, easing: "ease-in", fill: "forwards" });
          if (go) await go.finished.catch(() => {});
          return moveTo(w, to.dataset.panel);
        }
        const settle = still() ? null : n.animate([{ transform: n.style.transform }, { transform: "none" }], { duration: 220, easing: EASE });
        n.style.transform = "";
        if (settle) await settle.finished.catch(() => {});
        const order = [...grid.querySelectorAll(".a-widget")].map((x) => x.dataset.name);
        const hidden = widgets.filter((x) => x.hidden).map((x) => x.name);
        if (cancelled || order.join() === widgets.filter((x) => !x.hidden).map((x) => x.name).join()) return;
        await save({ order: [...order, ...hidden] });
      },
    };
  }

  // A sheet from the bottom of the screen, the phone's way of offering actions. Resolves when it's gone.
  function sheet(title, fill) {
    const back = el("div", "a-sheet-back");
    const s = el("div", "a-sheet");
    s.setAttribute("role", "dialog");
    s.setAttribute("aria-modal", "true");
    s.setAttribute("aria-label", title);
    s.append(el("div", "a-sheet-handle"), el("h2", "a-sheet-title", title));
    let closed;
    const done = new Promise((r) => { closed = r; });
    const close = async () => {
      if (!s.isConnected) return;
      s.classList.add("a-out");
      back.classList.add("a-out");
      await new Promise((r) => setTimeout(r, still() ? 0 : 180));
      back.remove();
      closed();
    };
    fill(s, close);
    s.append(button("Cancel", "ghost a-sheet-cancel", close));
    back.onclick = (e) => { if (e.target === back) close(); };
    back.append(s);
    document.body.append(back);
    // Swiping it down closes it.
    let y0 = null;
    s.addEventListener("touchstart", (e) => { y0 = e.touches[0].clientY; }, { passive: true });
    s.addEventListener("touchmove", (e) => {
      const dy = e.touches[0].clientY - y0;
      if (dy > 0) s.style.transform = `translateY(${dy}px)`;
    }, { passive: true });
    s.addEventListener("touchend", (e) => {
      const dy = e.changedTouches[0].clientY - y0;
      s.style.transform = "";
      if (dy > 80) close();
    });
    return { close, done };
  }

  // A row in a sheet: a full-width button, red for removing.
  const row = (label, onclick, cls = "") => button(label, `ghost a-sheet-row ${cls}`, onclick);

  // A row that asks once more before it does something that can't be undone.
  function sureRow(label, ask, act) {
    const b = row(label, () => {
      if (b.dataset.sure) return act();
      b.dataset.sure = "1";
      b.textContent = ask;
      b.classList.add("a-sure-row");
    }, "a-danger");
    return b;
  }

  function widgetSheet(w) {
    sheet(w.title, (s, close) => {
      if (repeats(w)) {
        const often = [...(w.feed ? [[0, "Off"]] : []), [60, "1 min"], [300, "5 min"], [900, "15 min"], [3600, "1 h"]];
        if (w.every && !often.some(([t]) => t === w.every)) often.push([w.every, lasting(w.every)]);
        const seg = el("div", "a-seg");
        seg.setAttribute("role", "radiogroup");
        seg.setAttribute("aria-label", "Asks again every");
        often.sort((a, b) => a[0] - b[0]).forEach(([t, label]) => {
          const b = button(label, "ghost", async () => {
            seg.querySelectorAll("button").forEach((x) => x.setAttribute("aria-checked", String(x === b)));
            await setEvery(w, t);
          }, { role: "radio", "aria-checked": String(t === (w.every || 0)) });
          seg.append(b);
        });
        s.append(el("p", "a-sheet-label", "Asks again every"), seg);
      }
      s.append(
        titleField(w),
        row("Change it in the chat", () => { close(); change(w.name); }),
        w.block === "answer" && !w.feed ? row("Refresh on a timer", () => { close(); timed(w.name); }) : "",
        row("Hide it here", () => { close(); toggle(w); }),
        sureRow("Remove", "Tap again to remove it from every panel", async () => { await close(); await remove(w, { asked: true }); }),
      );
    });
  }

  // Holding a panel's name: rename it, bring back what's hidden on it, or remove it.
  function holdChip(b, p) {
    let timer = null;
    b.addEventListener("touchstart", () => { timer = setTimeout(() => { timer = "fired"; panelSheet(p); }, 450); }, { passive: true });
    const stop = () => { if (timer !== "fired") clearTimeout(timer); };
    b.addEventListener("touchmove", stop, { passive: true });
    b.addEventListener("touchend", (e) => { if (timer === "fired") e.preventDefault(); stop(); timer = null; });
    b.addEventListener("contextmenu", (e) => e.preventDefault());
  }

  async function panelSheet(p) {
    if (p.id !== panel.id) await open(p.id);
    sheet(panel.name, (s, close) => {
      const form = el("form", "a-sheet-form");
      const input = el("input", "k-input");
      input.value = panel.name;
      input.maxLength = 40;
      input.setAttribute("aria-label", "The panel's name");
      form.append(input, button("Rename", "outline", null, { type: "submit" }));
      form.onsubmit = async (e) => {
        e.preventDefault();
        const name = input.value.trim();
        if (name && name !== panel.name) await save({ name });
        close();
      };
      s.append(form);
      const off = widgets.filter((x) => x.hidden);
      if (off.length) {
        s.append(el("p", "a-sheet-label", "Hidden here"));
        off.forEach((w) => s.append(row(`Show ${w.title}`, () => { close(); toggle(w); })));
      }
      if (panels.length > 1) s.append(sureRow("Remove this panel", widgets.length ? `Tap again: its widgets move to ${panels.find((x) => x.id !== panel.id).name}` : "Tap again to remove it", async () => { await close(); await removePanel({ asked: true }); }));
    });
  }

  // Swiping across a panel goes to the next or previous one.
  function swipePanels(area) {
    let start = null;
    area.addEventListener("touchstart", (e) => { start = e.touches.length === 1 ? { x: e.touches[0].clientX, y: e.touches[0].clientY, t: Date.now() } : null; }, { passive: true });
    area.addEventListener("touchend", (e) => {
      if (!start || holding || view !== "panel" || editing) return;
      const t = e.changedTouches[0];
      const dx = t.clientX - start.x, dy = t.clientY - start.y;
      start = null;
      if (Math.abs(dx) < 70 || Math.abs(dx) < Math.abs(dy) * 1.8 || panels.length < 2) return;
      const i = panels.findIndex((p) => p.id === panel.id);
      const next = panels[(i + (dx < 0 ? 1 : -1) + panels.length) % panels.length];
      open(next.id);
    });
  }

  // Drags a card by its grip with a mouse-less pointer (HTML drag and drop is mouse-only on phones).
  function touchDrag(e, n, w) {
    e.preventDefault();
    const grip = e.currentTarget;
    try { grip.setPointerCapture(e.pointerId); } catch {}
    const start = e.clientY, startX = e.clientX;
    let over = null;
    n.classList.add("a-dragging", "a-lifted");

    const under = (x, y) => {
      n.style.pointerEvents = "none";
      const hit = document.elementFromPoint(x, y);
      n.style.pointerEvents = "";
      return hit?.closest(".a-widget:not(.a-lifted), .a-chip[data-panel]");
    };
    const mark = (t) => {
      if (over === t) return;
      over?.classList.remove("a-over");
      over = t;
      over?.classList.add("a-over");
    };

    grip.onpointermove = (m) => {
      n.style.transform = `translate(${m.clientX - startX}px, ${m.clientY - start}px)`;
      const t = under(m.clientX, m.clientY);
      mark(t && !(t.dataset.panel === panel.id) ? t : null);
    };
    grip.onpointerup = grip.onpointercancel = async (u) => {
      grip.onpointermove = grip.onpointerup = grip.onpointercancel = null;
      n.style.transform = "";
      n.classList.remove("a-dragging", "a-lifted");
      const t = over;
      mark(null);
      if (!t || u.type === "pointercancel") return;
      if (t.dataset.panel) return moveTo(w, t.dataset.panel);
      const box = t.getBoundingClientRect();
      await move(w.name, t.dataset.name, u.clientY > box.top + box.height / 2);
    };
  }

  function setEditing() {
    $("edit").setAttribute("aria-pressed", String(editing));
    $("edit").textContent = editing ? "Done" : "Edit";
    document.body.classList.toggle("a-editing", editing);
  }

  async function move(name, before, after = false) {
    if (!name || name === before) return;
    const order = widgets.map((w) => w.name).filter((n) => n !== name);
    const i = order.indexOf(before);
    order.splice(after ? i + 1 : i, 0, name);
    await save({ order }, name);
  }

  async function moveTo(w, id) {
    try {
      await api("POST", `/api/panels/${encodeURIComponent(id)}/widgets`, { name: w.name, from: panel.id });
      await reload();
      const to = panels.find((p) => p.id === id);
      notice(`${w.title} is on ${to ? to.name : id} now.`, "info");
    } catch (error) {
      notice(error.message);
    }
  }

  async function toggle(w) {
    const hidden = widgets.filter((x) => x.hidden).map((x) => x.name).filter((n) => n !== w.name);
    if (!w.hidden) hidden.push(w.name);
    await save({ hidden, order: widgets.map((x) => x.name) }, w.name);
  }

  async function remove(w, { asked = false } = {}) {
    if (!asked && !(await sure(`Remove ${w.title}?`, "It's gone from every panel.", "Remove"))) return;
    try {
      await api("DELETE", `/api/widgets/${encodeURIComponent(w.name)}`);
      await reload();
    } catch (error) {
      notice(error.message);
    }
  }

  async function save(change, focusName) {
    try {
      show(await api("PUT", `/api/panels/${encodeURIComponent(panel.id)}`, change));
      // Keep the keyboard where it was: on the same widget's tools.
      if (focusName) document.querySelector(`.a-widget[data-name="${CSS.escape(focusName)}"] .a-tools .k-button:not(:disabled)`)?.focus();
    } catch (error) {
      notice(error.message);
    }
  }

  async function reload(highlight) {
    show(await api("GET", `/api/panels/${encodeURIComponent(panel.id)}`));
    if (highlight) mark(highlight);
  }

  function mark(name) {
    const n = document.querySelector(`.a-widget[data-name="${CSS.escape(name)}"]`);
    if (!n) return;
    n.classList.add("a-new");
    n.scrollIntoView({ block: "nearest", behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
    setTimeout(() => n.classList.remove("a-new"), 2400);
  }

  // Something to say about the panel, said where the panel is.
  // A question drawn in the page: an app's web view (Tauri on iOS) may show no
  // confirm() at all, and then it answers no. Resolves true for yes.
  // With a `value` it asks for a name, starting from that, and resolves to what was typed, or false.
  function sure(title, text, yes, value) {
    return new Promise((resolve) => {
      const d = el("dialog", "k-card a-sure");
      d.setAttribute("aria-labelledby", "sure-title");
      const h = el("h2", "a-sure-title", title);
      h.id = "sure-title";
      d.append(h);
      if (text) d.append(el("p", "k-meta", text));
      const row = el("div", "a-sure-actions");
      const done = (answer) => { d.close(); d.remove(); resolve(answer); };
      const no = button("Cancel", "ghost", () => done(false));
      const input = value == null ? null : el("input", "k-input a-rename");
      if (input) {
        input.value = value;
        input.maxLength = 60;
        input.setAttribute("aria-labelledby", "sure-title");
        input.onkeydown = (e) => { if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); done(input.value.trim()); } };
        d.append(input);
      }
      row.append(no, button(yes, input ? "" : "a-danger-fill", () => done(input ? input.value.trim() : true)));
      d.append(row);
      d.addEventListener("cancel", (e) => { e.preventDefault(); done(false); });
      document.body.append(d);
      d.showModal();
      if (input) input.select();
      else no.focus();
    });
  }

  function notice(text, tone = "danger") {
    document.querySelector(".a-notice")?.remove();
    const n = el("div", `k-alert ${tone} a-notice`);
    n.setAttribute("role", tone === "danger" ? "alert" : "status");
    n.append(el("p", null, text));
    (view === "chat" ? $("log") : $("panel")).before(n);
    setTimeout(() => n.remove(), 6000);
  }

  // ---- The chats ----

  const chatPath = () => `/chat/${chat ? encodeURIComponent(chat) : project ? `new?project=${encodeURIComponent(project)}` : "new"}`;
  // The project the chat that's open is in, or will be.
  const projectOf = () => projects.find((p) => p.id === (chat ? chats.find((c) => c.id === chat)?.project : project));
  // The project a new chat's address names, if there is one like that.
  const within = () => projects.find((p) => p.id === new URLSearchParams(location.search).get("project"))?.id ?? null;
  const draftName = () => thread ? `@${thread}` : chat || "new";

  function keepDraft() {
    const text = $("text").value;
    if (text.trim() || files.length) drafts.set(draftName(), { text, files });
    else drafts.delete(draftName());
  }

  function takeDraft() {
    const d = drafts.get(draftName()) || { text: "", files: [] };
    $("text").value = d.text;
    $("text").placeholder = thread ? `Change ${thread}` : "Ask anything, or make a widget";
    files = d.files;
    refuse("");
    drawFiles();
    grow();
    drawSlash();
  }

  // Shows a chat, or a new one with no id.
  function openChat(id, { push = true, within = null } = {}) {
    keepDraft();
    thread = null;
    chat = id;
    project = id ? null : within;
    takeDraft();
    go("chat", { push });
    return load();
  }

  // The title over the chat, and the window's.
  function titles() {
    const c = chats.find((x) => x.id === chat);
    const title = thread ? widgets.find((w) => w.name === thread)?.title || thread : c ? c.title : "New chat";
    $("chat-title").textContent = title;
    $("chat-more").hidden = !c || !!thread;
    const of = thread ? null : projectOf();
    $("project").hidden = !of;
    if (of) { $("project").textContent = of.name; $("project").href = `/projects/${encodeURIComponent(of.id)}`; }
    document.title = `${view === "chat" ? title : panel.name} · Whittle Assistant`;
  }

  // What a chat is doing, for the sidebar.
  function doing(id) {
    if ([...asking.values()].some((a) => a.chat === id && !a.card.dataset.answered)) return ["asks", "asks you something"];
    if (isBusy(id)) return ["works", "being answered"];
    if (unread.has(id)) return ["new", "has a new answer"];
    return null;
  }

  // The chats in the sidebar, the last used first: a project's under it, and the rest in Chats.
  // On a phone they're all in a row at the top of the chat.
  function drawChats() {
    const fresh = document.querySelector('.a-rail [data-chat="new"]');
    if (view === "chat" && !chat && !thread) fresh.setAttribute("aria-current", "page");
    else fresh.removeAttribute("aria-current");
    const icon = document.querySelector(".a-rail .a-nav[data-tab='chat'] svg").outerHTML;
    const open = (c) => view === "chat" && c.id === chat && !thread;
    // The first `most` of `all`, and any that's open or doing something.
    const some = (all, most) => all.filter((c, i) => i < most || c.id === chat || doing(c.id));
    const row = (c, inside) => {
      const li = el("li", inside && (open(c) || doing(c.id)) ? "a-keep" : ""), a = el("a", "a-nav");
      a.href = `/chat/${encodeURIComponent(c.id)}`;
      a.dataset.view = "chat";
      a.dataset.chat = c.id;
      a.title = c.title;
      if (!inside) a.innerHTML = icon;
      a.append(el("span", "a-name", c.title));
      const now = doing(c.id);
      if (now) a.append(badge(now));
      if (open(c)) a.setAttribute("aria-current", "page");
      if (mac) a.oncontextmenu = (e) => { e.preventDefault(); chatMenu(c, e.clientX, e.clientY); };
      li.append(a);
      return li;
    };
    const link = (id, label, act, other) => {
      const li = el("li"), b = el("button", "a-nav a-add", label);
      b.type = "button";
      b.id = id;
      // What was pressed may be gone once it's drawn again: the keyboard goes to the other.
      b.onclick = () => { act(); drawChats(); ($(id) || $(other))?.focus({ preventScroll: true }); };
      li.append(b);
      return li;
    };
    // A list with links after it to show more of it, and to put that away.
    const listed = (all, first, extra, set, name, inside) => {
      const shown = some(all, first + extra), more = all.length - shown.length;
      const rows = shown.map((c) => row(c, inside));
      if (more > 0) rows.push(link(`older${name}`, `Show ${Math.min(more, OLDER)} older`, () => set(extra + OLDER), `fewer${name}`));
      if (extra > 0) rows.push(link(`fewer${name}`, "Show fewer", () => set(0), `older${name}`));
      return rows;
    };
    for (const p of projects) {
      const item = document.querySelector(`.a-rail [data-project="${CSS.escape(p.id)}"]`);
      if (!item) continue;
      const its = chats.filter((c) => c.project === p.id);
      item.querySelector(".a-in-project").replaceChildren(...listed(its, IN_PROJECT, olderIn.get(p.id) || 0, (n) => olderIn.set(p.id, n), `-in-${p.id}`, true));
      item.querySelector("[data-fold]").hidden = !its.length;
    }
    const loose = chats.filter((c) => !projects.some((p) => p.id === c.project));
    const rows = listed(loose, CHATS, older, (n) => { older = n; }, "", false);
    if (chats.length >= KEPT) rows.push(el("li", "k-meta a-kept", `The latest ${KEPT} chats are kept.`));
    $("chats").replaceChildren(...rows);
    $("chats-label").hidden = !loose.length;
    const shown = some(chats, CHATS + older);

    const add = button("New chat", "ghost a-chip", () => openChat(null));
    if (!chat && !thread) add.setAttribute("aria-current", "true");
    $("chat-switch").replaceChildren(add, ...shown.map((c) => {
      const b = button("", "outline a-chip", () => openChat(c.id));
      b.append(el("span", "a-name", c.title));
      const now = doing(c.id);
      if (now) b.append(badge(now));
      if (c.id === chat && !thread) b.setAttribute("aria-current", "true");
      return b;
    }));
  }

  function badge([kind, says]) {
    const n = el("span", `a-doing a-${kind}`);
    n.append(el("span", "a-hidden", says));
    n.title = says[0].toUpperCase() + says.slice(1);
    return n;
  }

  function chatMenu(c, x, y) {
    if (!c) return;
    WhittleKit.menu([
      { label: "Rename…", act: () => renameChat(c) },
      ...(manages ? [{ label: "Where the time went", act: () => { location.href = `/settings#chat=${encodeURIComponent(c.id)}`; } }] : []),
      ...moves(c.project, (id) => moveChat(c, id)),
      { label: "Delete…", disabled: isBusy(c.id), act: () => deleteChat(c) },
    ], { x, y });
  }

  // Which project a chat or a panel is in: another, or none. Only where there are projects.
  function moves(now, to) {
    if (!projects.length) return [];
    return ["-", { heading: "Project" },
      ...projects.map((p) => ({ label: p.name, checked: p.id === now, act: () => to(p.id === now ? null : p.id) })), "-"];
  }

  async function moveChat(c, id) {
    try { await api("PUT", `/api/chats/${encodeURIComponent(c.id)}`, { project: id }); } catch (error) { return notice(error.message); }
    await listChats();
    drawChats();
    titles();
  }

  async function movePanel(p, id) {
    try { ({ panels } = await api("PUT", `/api/panels/${encodeURIComponent(p.id)}`, { project: id })); } catch (error) { return notice(error.message); }
    drawRail();
  }

  async function renameChat(c) {
    const title = await sure("Rename this chat", "", "Rename", c.title);
    if (!title || title === c.title) return;
    try { await api("PUT", `/api/chats/${encodeURIComponent(c.id)}`, { title }); } catch (error) { return notice(error.message); }
    await listChats();
    drawChats();
    titles();
  }

  async function deleteChat(c) {
    if (!(await sure(`Delete “${c.title}”?`, "What was said in it, and any files attached to it, are gone for good.", "Delete"))) return;
    try { ({ chats } = await api("DELETE", `/api/chats/${encodeURIComponent(c.id)}`)); } catch (error) { return notice(error.message); }
    drafts.delete(c.id);
    unread.delete(c.id);
    if (c.id !== chat) return drawChats();
    // Its draft goes with it.
    $("text").value = "";
    files = [];
    if (view === "chat") {
      openChat(chats[0]?.id ?? null);
      history.replaceState(null, "", chatPath());
    } else {
      chat = chats[0]?.id ?? null;
      thread = null;
      takeDraft();
      drawChats();
      load();
    }
  }

  // ---- The chat ----

  // The chat stays at its end as answers, questions and the window change size,
  // until someone scrolls up to read, and again once they're back at the end.
  let following = true;

  function toEnd() {
    following = true;
    $("log").scrollTop = $("log").scrollHeight;
  }

  function follow() {
    const log = $("log");
    const sizes = new ResizeObserver(() => { if (following) toEnd(); });
    const watch = () => { for (const n of log.children) sizes.observe(n); if (following) toEnd(); };
    sizes.observe(log);
    new MutationObserver(watch).observe(log, { childList: true });
    let last = 0;
    log.addEventListener("scroll", () => {
      const end = log.scrollHeight - log.clientHeight - log.scrollTop < 24;
      // Only going up stops it: what grew below hasn't been scrolled to yet.
      if (end) following = true;
      else if (log.scrollTop < last) following = false;
      last = log.scrollTop;
    }, { passive: true });
    watch();
  }

  function say(who, reply, { keep = true, before = null, attached = [], steps = [], waits = keep } = {}) {
    $("log").querySelector(".a-welcome")?.remove();
    const n = el("div", `a-msg a-${who}`);

    if (who === "you") {
      if (attached?.length) n.append(sentFiles(attached));
      if (reply) n.append(el("p", "a-bubble", reply));
    } else {
      if (reply.text) n.append(reply.model === "large" ? words(reply.text) : WhittleKit.linked(el("p", "a-words"), reply.text));
      if (Array.isArray(reply.view) && reply.view.length) {
        const body = el("div", "k-root");
        n.append(body);
        WhittleKit.mount(body, reply.view, {
          app: { name: "chat", model: reply.model, block: "ask" },
          key,
          result: reply.result,
          url: "/api/run",
          params: { model: reply.model, input: reply.request, chat },
        });
      }
      const foot = el("div", "a-foot");
      if (reply.by) foot.append(el("span", "k-meta", `Answered by ${reply.by}.`));
      else if (reply.model) foot.append(el("span", "k-meta", reply.model === "large" ? "Answered by the large model." : `Answered by ${reply.model}.`));
      if (reply.pin) foot.append(button(`Pin to ${panel.name}`, "outline a-small-button a-pin", (e) => pin(reply.pin, e.currentTarget)));
      if (reply.session && manages) foot.append(times(`session=${encodeURIComponent(reply.session)}`));
      if (reply.widget) foot.append(button("See it", "outline a-small-button", () => toPanel(reply.widget.name, reply.panel)));
      if (reply.kind === "confirm") {
        // Removing waits for the person. A chat brought back from before can't agree again.
        const yes = button(reply.yes || "Remove", "a-small-button a-destroy", () => agree(reply, foot));
        const no = button("Keep it", "ghost a-small-button", () => { unanswered.delete(chat); foot.replaceChildren(el("span", "k-meta", "Kept.")); });
        yes.disabled = no.disabled = !waits;
        foot.append(yes, no);
      }
      if (foot.childNodes.length) n.append(foot);
    }

    if (keep) n.classList.add("a-arrive");
    $("log").insertBefore(n, before);
    // What was asked on the way to the reply, and what was said to it.
    for (const card of stepCards(steps || [])) $("log").insertBefore(card, before);
    if (!before) toEnd();
    return n;
  }

  // Where Whittle's page shows how long each part of an answer took. Only where that page is.
  const manages = !!document.querySelector('.a-rail a[href="/settings"]');
  function times(what) {
    const a = el("a", "k-button ghost a-small-button", "Where the time went");
    a.href = `/settings#${what}`;
    return a;
  }

  function words(text) {
    const n = WhittleKit.components.markdown({ text });
    n.classList.add("a-words");
    return n;
  }

  // What the large model is told was said, from a turn.
  const told = ({ who, reply, files: attached }) => ({ role: who, text: who === "you" ? [reply, attached?.length && `[Attached: ${attached.map((f) => f.name).join(", ")}]`].filter(Boolean).join("\n") : reply.text || (reply.result && (reply.result.answer || reply.result.output)) || "" });

  const history_url = (before) =>
    `/api/chat?limit=${LAST_TURNS}${before ? `&before=${before}` : ""}${thread ? `&widget=${encodeURIComponent(thread)}` : `&chat=${encodeURIComponent(chat)}`}`;

  // When the chat that's drawn was last added to, as it was drawn.
  let drawnAt = null;

  // The last turns of the chat, or of one widget's thread, and what's being answered in it.
  async function load() {
    const at = ++visit;
    let page = { turns: [], more: false };
    if (thread || chat) {
      try {
        page = await api("GET", history_url());
      } catch (error) {
        notice(error.message);
      }
    }
    if (at !== visit) return;
    $("log").replaceChildren();
    drawnAt = page.at;
    turns = page.turns.map(told);
    oldest = page.turns[0]?.id ?? null;
    page.turns.forEach(({ who, reply, files: attached, steps }, i) =>
      say(who, reply, { keep: false, attached, steps, waits: i === page.turns.length - 1 && !thread && unanswered.has(chat) }));
    if (page.more) earlier();
    if (thread) threadBar();
    else if (!page.turns.length) welcome();
    const asked = here();
    if (asked) {
      // Its reply is kept already, so it's drawn, and only its arrival is still to come.
      if (page.turns.at(-1)?.who === "whittle") asked.drawn = true;
      else wait(asked.waiting);
    } else if (page.working) {
      // Asked before this page was loaded: `watch` draws it once it's done.
      const c = chats.find((x) => x.id === chat);
      if (c) c.working = true;
      wait(waitingLines());
      watch();
    }
    ready();
    toEnd();
  }

  function earlier() {
    const at = visit;
    const b = button("Show earlier", "ghost a-small-button a-earlier", async () => {
      b.disabled = true;
      let page;
      try {
        page = await api("GET", history_url(oldest));
      } catch (error) {
        b.disabled = false;
        notice(error.message);
        return;
      }
      const next = b.nextSibling;
      const height = $("log").scrollHeight;
      if (at !== visit) return;
      page.turns.forEach(({ who, reply, files: attached, steps }) => say(who, reply, { keep: false, before: next, attached, steps }));
      oldest = page.turns[0]?.id ?? oldest;
      if (page.more) b.disabled = false;
      else b.remove();
      // Stay where the reading was.
      $("log").scrollTop += $("log").scrollHeight - height;
    });
    $("log").prepend(b);
  }

  // Above one widget's thread: which it is, and the way back to the whole chat.
  function threadBar() {
    const n = el("div", "a-thread");
    const bar = el("div", "k-stack row k-gap-sm");
    bar.append(button("Back to the chat", "ghost a-small-button", () => leave()));
    n.append(el("p", null, `Changing ${thread}. Say what should be different.`), bar);
    $("log").prepend(n);
  }

  function leave() { openChat(chat); }

  // Opens a widget's own thread, to change it a step at a time.
  function change(name) {
    keepDraft();
    // What's said in it is kept in the chat that's open, or a new one if that's still being answered.
    if (chat && isBusy(chat)) chat = null;
    thread = name;
    takeDraft();
    go("chat");
    const loaded = load();
    $("text").focus();
    return loaded;
  }

  // A large model's answer needs a command to repeat first, which is asked for in the chat: how often is the person's to change.
  async function timed(name) {
    await change(name);
    $("text").value = "refresh every 10 minutes";
    grow();
    ready();
    $("text").focus();
  }

  function welcome() {
    const n = el("div", "a-welcome");
    n.append(
      el("h2", "a-empty-title", "Ask Whittle"),
      el("p", "a-empty-text", `Each message goes to the smallest model on ${place} that takes it. Lists come back as tables and readings as stats, and you can pin any of them to a panel.`),
    );
    const row = el("div", "a-starts");
    n.append(row);
    if (starts.length > 8) {
      // Many ideas: four at a time, a different four each time, and more on a tap.
      let at = Math.floor(Math.random() * starts.length);
      const draw = () => {
        const four = Array.from({ length: 4 }, (_, i) => starts[(at + i) % starts.length]);
        row.replaceChildren(...four.map((s) => button(s, "outline a-start", () => send(s))));
        row.append(button("Other ideas", "ghost a-start a-more", () => { at = (at + 4) % starts.length; draw(); }));
      };
      draw();
    } else {
      (starts.length > 3 ? [...starts.slice(0, 3), `make a widget that shows ${starts[3]}`] : [starts[2], starts[0], `make a widget that shows ${starts[1]}`]).forEach((s) =>
        row.append(button(s, "outline a-start", () => send(s))),
      );
    }
    $("log").replaceChildren(n);
  }

  // The pin buttons say which panel they pin to: the one last looked at.
  function refreshPins() {
    document.querySelectorAll(".a-pin:not(:disabled)").forEach((b) => { b.textContent = `Pin to ${panel.name}`; });
  }

  // Pinning, making or changing a widget ends on its panel, with that widget marked.
  async function toPanel(name, id) {
    await open(id || panel.id, { highlight: name });
  }

  async function pin(what, b) {
    b.disabled = true;
    b.textContent = "Pinning…";
    try {
      const reply = await api("POST", "/api/widgets", { ...what, panel: panel.id });
      b.textContent = "Pinned";
      await toPanel(reply.widget?.name, reply.panel);
    } catch (error) {
      b.disabled = false;
      b.textContent = `Pin to ${panel.name}`;
      say("whittle", { kind: "answer", text: error.message });
    }
  }

  // The person agreed to what the chat asked about: do it, and show where it changed.
  async function agree(reply, foot) {
    foot.querySelectorAll("button").forEach((b) => { b.disabled = true; });
    unanswered.delete(chat);
    let done;
    try {
      done = await api("POST", "/api/do", { action: reply.action, panel: panel.id, yes: true });
    } catch (error) {
      done = { kind: "answer", text: error.message };
    }
    foot.replaceChildren(el("span", "k-meta", "Agreed."));
    say("whittle", done);
    await after(done);
  }

  // After an action: show the panel it changed, or bring the rail up to date.
  async function after(reply) {
    if (reply.kind === "widget") await toPanel(reply.widget.name, reply.panel);
    else if (reply.kind === "done" && reply.panel) await toPanel(reply.highlight, reply.panel);
    else if (reply.kind === "done") await reload().catch(() => {});
  }

  // What this page asked and is waiting for, in the chat or the widget's thread that's open.
  const here = () => thread ? [...busy.values()].find((b) => b.thread === thread) : busy.get(chat);
  const isBusy = (id) => busy.has(id) || !!chats.find((c) => c.id === id)?.working;

  function waitingLines() {
    const n = el("div", "a-msg a-whittle a-waiting");
    n.append(el("p", "k-meta", "Whittle is working on it…"), WhittleKit.components.skeleton({ lines: 2 }));
    return n;
  }

  // Shows the waiting lines at the end of the chat, under what's being asked there.
  function wait(n) {
    $("log").querySelector(".a-waiting")?.remove();
    $("log").append(n);
    placeAsks();
    toEnd();
  }

  // The chat that what's typed goes to: a widget's thread is kept in the one that asked. What's waiting there, and whether it's being answered.
  const spot = () => (thread ? here()?.id : null) ?? chat;
  const waiting = () => chats.find((c) => c.id === spot())?.queue || [];
  const going = () => !!here() || !!(chat && isBusy(chat));
  // The chats an answer has been told to stop in, until it has.
  const stopping = new Set();

  // Sends what's typed, or while an answer's on its way, has it wait. `now` stops the answer, and sends all that's waiting.
  async function send(text, attached = [], now = false) {
    text = text.trim();
    if (making || attached.some((f) => !f.id)) return;
    const during = going(), some = !!text || !!attached.length;
    if (!some && !(now && waiting().length)) return;
    // In a widget's thread, what's typed is about that widget.
    if (thread && text && !text.startsWith("@")) text = `@${thread} ${text}`;
    if (spot() && (during || waiting().length)) return enqueue(spot(), text, attached, now || !during);
    const asked = { thread, waiting: waitingLines(), drawn: false };
    const before = turns.slice(-6);
    if (attached === files) { $("text").value = ""; files = []; drawFiles(); grow(); }
    drafts.delete(draftName());
    say("you", text, { attached });
    wait(asked.waiting);

    let id = chat;
    if (!id) {
      making = true;
      ready();
      const at = visit;
      try {
        const made = await api("POST", "/api/chats", { text: text || attached[0].name, project });
        id = made.id;
        chats = [made, ...chats];
        if (at === visit) {
          chat = id;
          project = null;
          if (view === "chat") history.replaceState(null, "", chatPath());
        }
      } catch (error) {
        asked.waiting.remove();
        if (at === visit) {
          say("whittle", { kind: "answer", text: error.message });
          // Nothing was asked, so it's back where it was typed.
          if (!$("text").value) { $("text").value = text; files = attached; drawFiles(); grow(); }
        }
        return;
      } finally {
        making = false;
        ready();
      }
    }

    asked.id = id;
    busy.set(id, asked);
    ready();
    drawRail();
    titles();
    watch();
    const shown = () => here() === asked;

    let reply;
    try {
      reply = await api("POST", "/api/chat", { text, history: before, panel: panel.id, chat: id, files: attached.map((f) => f.id), draws: true });
    } catch (error) {
      reply = { kind: "answer", text: error.message };
      // The connection went, but it may still be being answered: then `watch` draws it when it's done.
      await listChats();
      if (chats.find((c) => c.id === id)?.working) { busy.delete(id); watch(); return; }
    }

    const on = shown(), seen = on && view === "chat";
    busy.delete(id);
    stopping.delete(id);
    asked.waiting.remove();
    if (reply.kind === "confirm") unanswered.add(id);
    if (on && !asked.drawn && reply.ran) {
      // What auto mode did goes between the question and the answer, and it's all kept by now.
      await load();
    } else if (on && !asked.drawn) {
      turns.push(told({ who: "you", reply: text, files: attached }), told({ who: "whittle", reply }));
      turns = turns.slice(-12);
      say("whittle", reply);
    }
    if (!seen) unread.add(id);
    await listChats();
    ready();
    drawRail();
    titles();
    // What was waiting is being answered already.
    if (chats.find((c) => c.id === id)?.working) {
      if (chat === id) await load();
      watch();
    }

    // In a thread, stay and see the widget change; "See it" goes to the panel. And someone who
    // has gone to another chat or a panel meanwhile stays there.
    if (seen && !asked.thread) await after(reply);
    else if (["widget", "edited", "done"].includes(reply.kind)) await reload().catch(() => {});
  }

  // Adds to what's waiting in a chat. The assistant keeps it and sends it, so it goes even if this page is left.
  async function enqueue(id, text, attached, now) {
    const at = visit, typed = attached === files;
    if (typed) { $("text").value = ""; files = []; drafts.delete(draftName()); drawFiles(); grow(); }
    if (now && isBusy(id)) stopping.add(id);
    try {
      ({ chats } = await api("POST", `/api/chats/${encodeURIComponent(id)}/queue`, { text, files: attached.map((f) => f.id), panel: panel.id, now }));
    } catch (error) {
      stopping.delete(id);
      if (at === visit && typed && !$("text").value) { $("text").value = text; files = attached; drawFiles(); grow(); }
      ready();
      return notice(error.message);
    }
    ready();
    drawChats();
    // Nothing was being answered, so it's being answered now.
    if (!busy.has(id) && spot() === id) await load();
    watch();
  }

  // Stops the answer that's on its way. What's waiting stays where it is.
  async function stop() {
    const id = spot();
    if (!id || !going() || stopping.has(id)) return;
    stopping.add(id);
    ready();
    // It may have just been answered.
    try { await api("POST", `/api/chats/${encodeURIComponent(id)}/stop`); } catch { await listChats(); }
    if (!isBusy(id)) stopping.delete(id);
    ready();
    watch();
  }

  // Takes one out of what's waiting, back to where it was typed.
  async function takeBack(item) {
    const id = spot();
    try { ({ chats } = await api("DELETE", `/api/chats/${encodeURIComponent(id)}/queue/${encodeURIComponent(item.id)}`)); } catch (error) { await listChats(); ready(); return notice(error.message); }
    if (spot() !== id) return;
    const t = $("text");
    t.value = [item.text, t.value].filter((x) => x.trim()).join("\n");
    files = [...item.files, ...files];
    drawFiles();
    grow();
    ready();
    t.focus();
  }

  async function dropWaiting(item) {
    try { ({ chats } = await api("DELETE", `/api/chats/${encodeURIComponent(spot())}/queue/${encodeURIComponent(item.id)}`)); } catch (error) { await listChats(); ready(); return notice(error.message); }
    for (const f of item.files) api("DELETE", `/api/files/${encodeURIComponent(f.id)}`).catch(() => {});
    ready();
    $("text").focus();
  }

  // What's waiting, over the box. Drawn only when it's another, so a button that has the keyboard keeps it.
  let queueDrawn = "";
  function drawQueue() {
    const list = waiting(), on = going(), as = JSON.stringify([spot(), on, list]);
    if (as === queueDrawn) return;
    queueDrawn = as;
    $("queue").hidden = !list.length;
    if (!list.length) return $("queue").replaceChildren();
    const head = el("div", "a-queue-head");
    head.append(
      el("span", "k-meta", !on ? "Not sent yet" : list.length === 1 ? "Goes once this is answered" : "Go together once this is answered"),
      button("Send now", "ghost a-small-button", () => send("", [], true), { title: on ? "Stop the answer and send this (Ctrl Return)" : "Send this" }),
    );
    const rows = el("ul");
    rows.append(...list.map((item) => {
      const li = el("li"), says = item.text || item.files.map((f) => f.name).join(", ");
      const text = el("span", "a-queued", says);
      text.title = says;
      li.append(text);
      if (item.text && item.files.length) li.append(el("span", "k-meta", `${item.files.length} ${item.files.length === 1 ? "file" : "files"}`));
      li.append(
        button("Edit", "ghost a-small-button", () => takeBack(item), { "aria-label": `Edit “${says.slice(0, 60)}”` }),
        button("Remove", "ghost a-small-button", () => dropWaiting(item), { "aria-label": `Remove “${says.slice(0, 60)}”` }),
      );
      return li;
    }));
    $("queue").replaceChildren(head, rows);
  }

  async function listChats() {
    try { ({ chats } = await api("GET", "/api/chats")); } catch {}
  }

  // While the large model works, it may ask before running something. Each question shows in
  // its own chat, above the waiting line, until it's answered, and the sidebar says which chat
  // is asking. This also draws what was asked before the page was loaded, once it's answered.
  const asking = new Map();
  let watching = false;

  async function watch() {
    if (watching) return;
    watching = true;
    const seen = new Set();
    while (busy.size || chats.some((c) => c.working)) {
      let asks = null, draw = [], pictures = [];
      try { ({ asks, draw = [], pictures = [] } = await api("GET", "/api/asks")); } catch {}
      placePictures(pictures);
      for (const d of draw) {
        if (seen.has(d.id)) continue;
        seen.add(d.id);
        photograph(d).catch(() => ({})).then((p) => api("POST", `/api/pictures/${encodeURIComponent(d.id)}`, p)).catch(() => {});
      }
      if (asks) {
        const was = [...asking.keys()].join();
        for (const [id, { card }] of asking) if (!asks.some((a) => a.id === id)) { if (!card.dataset.answered) card.remove(); asking.delete(id); }
        for (const ask of asks) if (!asking.has(ask.id)) asking.set(ask.id, { chat: ask.chat, card: askCard(ask) });
        if ([...asking.keys()].join() !== was) { placeAsks(); drawChats(); }
      }
      const others = chats.filter((c) => c.working && !busy.has(c.id)).map((c) => c.id);
      if (others.length) {
        await listChats();
        const done = others.filter((id) => !chats.find((c) => c.id === id)?.working && !busy.has(id));
        for (const id of others) {
          const now = chats.find((c) => c.id === id);
          // One answer may be done and what was waiting be asked, all since the last look.
          const more = now && id === chat && !busy.has(id) && now.at !== drawnAt;
          if (!done.includes(id) && !more) continue;
          stopping.delete(id);
          // What it asks now can be answered here.
          if (done.includes(id)) unanswered.add(id);
          if (id === chat) await load();
          if (done.includes(id) && (id !== chat || view !== "chat")) unread.add(id);
        }
        if (done.length) { drawChats(); await reload().catch(() => {}); }
        ready();
      }
      await new Promise((r) => setTimeout(r, 700));
    }
    asking.forEach(({ card }) => { if (!card.dataset.answered) card.remove(); });
    asking.clear();
    watching = false;
    ready();
    drawChats();
  }

  // The pictures its tools have given so far, above the waiting line of the chat that's open.
  function placePictures(list) {
    const line = $("log").querySelector(".a-waiting"), id = thread ? here()?.id : chat;
    if (!line) return;
    for (const step of list) {
      if (step.chat !== id || $("log").querySelector(`[data-picture="${CSS.escape(step.files[0].id)}"]`)) continue;
      line.before(pictureCard(step));
      if (following) toEnd();
    }
  }

  // The questions of the chat that's open, above its waiting line.
  function placeAsks() {
    const line = $("log").querySelector(".a-waiting");
    if (!line) return;
    const id = thread ? here()?.id : chat;
    for (const { chat: of, card } of asking.values()) {
      // One that's been answered is kept with the question, which draws it when the chat is opened.
      if (of !== id || card.isConnected || card.dataset.answered) continue;
      line.before(card);
      if (following) toEnd();
      else card.scrollIntoView({ block: "nearest" });
    }
  }

  // A picture of a widget for the large model, which is drawing it blind otherwise: the
  // widget off screen, at the size it has on a panel, copied with the styles it ended up
  // with into an SVG, which a canvas turns into a PNG. Nothing leaves the page but that.
  async function photograph({ widget, view: tree, result }) {
    const pane = $("view-panel").cloneNode(false), grid = el("div", "a-grid");
    pane.removeAttribute("id");
    pane.hidden = false;
    pane.inert = true;
    pane.classList.add("a-stage");
    pane.style.width = `${$("view-panel").parentElement.clientWidth}px`;
    const n = el("section", "k-card a-widget"), head = el("div", "a-widget-head"), body = el("div", "k-root a-widget-body");
    n.style.setProperty("--c", widget.columns);
    n.style.setProperty("--cm", Math.max(widget.columns, 3));
    n.style.setProperty("--r", widget.rows);
    head.append(el("h2", "a-widget-title", widget.title));
    n.append(head, body);
    grid.append(n);
    pane.append(grid);
    $("view-panel").after(pane);
    try {
      // With no key it only draws: it can't run anything.
      WhittleKit.mount(body, tree, { app: { ...widget, block: "picture" }, result });
      const box = n.getBoundingClientRect();
      const sized = { tall: body.scrollHeight, fits: body.clientHeight };
      const page = getComputedStyle(document.documentElement).getPropertyValue("--background") || "#fff";
      return { png: await png(n, box, page), ...sized };
    } finally {
      pane.remove();
    }
  }

  async function png(n, box, background) {
    const rules = [];
    // A mask may not have loaded when the picture is taken, and then what it cuts out shows whole:
    // a link's small arrow as a box. Left out, nothing looks wrong.
    const masked = (style) => (style.maskImage || style.webkitMaskImage || "none") !== "none";
    const copy = (from) => {
      const to = from.cloneNode(false);
      const style = getComputedStyle(from);
      to.removeAttribute("class");
      to.removeAttribute("id");
      to.style.cssText = [...style].map((p) => `${p}:${style.getPropertyValue(p)}`).join(";");
      // Without the rows out of sight, a table kept to its height would stretch the others.
      if (["TABLE", "THEAD", "TBODY"].includes(from.tagName)) to.style.height = to.style.blockSize = "auto";
      if (masked(style)) to.style.visibility = "hidden";
      for (const part of ["::before", "::after"]) {
        const s = getComputedStyle(from, part);
        if (["none", "normal", ""].includes(s.content) || masked(s)) continue;
        to.classList.add(`p${rules.length}`);
        rules.push(`.p${rules.length}${part}{${[...s].map((p) => `${p}:${s.getPropertyValue(p)}`).join(";")}}`);
      }
      for (const child of from.childNodes) {
        if (child.nodeType === 3) to.append(child.cloneNode());
        // What's below the widget's edge is out of sight, so it isn't worth copying.
        else if (child.nodeType === 1 && child.getBoundingClientRect().top < box.bottom) to.append(copy(child));
      }
      return to;
    };
    const drawn = copy(n);
    drawn.style.margin = "0";
    const css = document.createElement("style");
    css.textContent = rules.join("\n");
    const holder = document.createElementNS("http://www.w3.org/1999/xhtml", "div");
    holder.append(css, drawn);
    const w = Math.ceil(box.width), h = Math.ceil(box.height), twice = 2;
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}"><foreignObject width="100%" height="100%">${new XMLSerializer().serializeToString(holder)}</foreignObject></svg>`;
    const image = new Image();
    image.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
    await image.decode();
    const canvas = document.createElement("canvas");
    canvas.width = w * twice;
    canvas.height = h * twice;
    const g = canvas.getContext("2d");
    g.fillStyle = background.trim();
    g.fillRect(0, 0, canvas.width, canvas.height);
    g.drawImage(image, 0, 0, canvas.width, canvas.height);
    return canvas.toDataURL("image/png");
  }

  const SAID = { once: "Allowed this once.", always: "Allowed, and added to Commands.", no: "Not allowed." };

  // What was asked, and what was said to it. What auto mode did without asking goes together, folded.
  function stepCards(steps) {
    const cards = [];
    let ran = null;
    for (const step of steps) {
      if (step.choice === "kept") { cards.push(keptCard(step)); ran = null; continue; }
      if (step.choice === "brief") { cards.push(briefCard(step)); ran = null; continue; }
      if (step.choice === "picture") { cards.push(pictureCard(step)); ran = null; continue; }
      if (step.choice !== "auto") {
        const card = askedCard(step);
        card.append(el("p", "k-meta", step.every && step.choice !== "no" ? "Allowed." : SAID[step.choice]));
        cards.push(card);
        ran = null;
        continue;
      }
      if (!ran) {
        ran = el("details", "a-ran");
        ran.append(el("summary", "k-meta"));
        cards.push(ran);
      }
      ran.append(el("p", "a-ran-title", step.command ? (step.secrets ? `Ran with ${step.secrets.join(" and ")}` : "Ran") : step.title), el("pre", "k-code", step.command || step.detail || ""));
      const n = ran.querySelectorAll("pre").length;
      ran.firstChild.textContent = `Auto mode did ${n} ${n === 1 ? "thing" : "things"} without asking`;
    }
    return cards;
  }

  // A picture a tool gave, such as a browser's screenshot, which opens large.
  function pictureCard(step) {
    const card = el("div", "a-shown");
    card.dataset.picture = step.files[0].id;
    card.append(sentFiles(step.files.map((f) => ({ ...f, name: step.title }))), el("p", "k-meta", step.title));
    return card;
  }

  // What the large model changed in the project's brief, which can be put back until it changes again.
  function briefCard(step) {
    const card = el("div", "a-kept-step"), { id, old, new: now } = step.brief;
    const said = el("p", "k-meta", step.undone ? "Taken back. The brief is as it was." : `${step.title}:`);
    card.append(said);
    if (old) card.append(el("p", "a-undone", old));
    if (now) card.append(el("p", step.undone ? "a-undone" : "", now));
    if (step.undone) return card;
    const undo = button("Undo", "ghost a-small-button", async () => {
      undo.disabled = true;
      try {
        await api("DELETE", `/api/chats/${encodeURIComponent(chat || "")}/briefs/${encodeURIComponent(id)}`);
        step.undone = true;
        card.replaceWith(briefCard(step));
      } catch (error) {
        undo.disabled = false;
        said.textContent = error.message;
      }
    });
    undo.setAttribute("aria-label", "Undo: put the brief back as it was");
    card.append(undo);
    return card;
  }

  // What the large model saved for later chats. Something new can be taken back; a change can't, as what it was is gone.
  function keptCard(step) {
    const card = el("div", "a-kept-step");
    const said = el("p", "k-meta", step.undone ? "Taken back. It isn't remembered." : `${step.title}:`);
    card.append(said, el("p", step.undone ? "a-undone" : "", step.detail));
    if (step.undone || step.title !== "Remembered") return card;
    const undo = button("Undo", "ghost a-small-button", async () => {
      undo.disabled = true;
      try {
        await api("DELETE", `/api/memories/${step.memory}?chat=${encodeURIComponent(chat || "")}`);
        step.undone = true;
        card.replaceWith(keptCard(step));
      } catch (error) {
        undo.disabled = false;
        said.textContent = error.message;
      }
    });
    undo.setAttribute("aria-label", `Undo: forget “${step.detail.slice(0, 60)}”`);
    card.append(undo);
    return card;
  }

  // What the person is asked to allow, without the buttons.
  function askedCard(ask) {
    const card = el("div", "k-card k-ask a-permit");
    card.setAttribute("role", "group");
    card.setAttribute("aria-label", "Whittle asks before doing this");
    card.append(el("h3", "k-card-title", ask.command && !ask.every ? "Run this?" : ask.title));
    if (ask.command) card.append(el("pre", "k-code", ask.command));
    else if (ask.detail) card.append(el("pre", "k-code", ask.detail));
    if (ask.command && ask.secrets) card.append(el("p", "k-meta", `With ${ask.secrets.join(" and ")}, from your Keychain.`));
    if (ask.why) card.append(el("p", "k-meta", `${ask.secrets ? "Whittle" : "Auto mode"} asks first: ${ask.why}.`));
    return card;
  }

  function askCard(ask) {
    const card = askedCard(ask);
    const bar = el("div", "k-stack row wrap k-gap-sm");
    const answer = (choice) => async () => {
      let said = ask.every && choice !== "no" ? "Allowed." : SAID[choice];
      bar.querySelectorAll("button").forEach((b) => { b.disabled = true; });
      try {
        await api("POST", `/api/asks/${encodeURIComponent(ask.id)}`, { choice });
      } catch (error) {
        said = error.message;
      }
      card.dataset.answered = "yes";
      bar.replaceWith(el("p", "k-meta", said));
    };
    bar.append(button(ask.every ? "Allow" : "Allow once", "", answer("once")));
    // What could lose something is asked about each time. A widget's command is allowed for that widget.
    if (!ask.why && !ask.every) bar.append(button(ask.secrets ? `Always allow with ${ask.secrets.join(" and ")}` : ask.command ? "Always allow this command" : "Always allow", "outline", answer("always")));
    bar.append(button("Don't allow", "ghost", answer("no")));
    card.append(bar);
    return card;
  }

  // The box grows with what's typed, up to a few lines.
  function grow() {
    const t = $("text");
    t.style.height = "auto";
    if (!t.value) { t.style.height = ""; t.style.overflowY = "hidden"; return; }
    const border = t.offsetHeight - t.clientHeight;
    t.style.height = `${Math.min(t.scrollHeight + border, 180)}px`;
    t.style.overflowY = t.scrollHeight + border > 180 ? "auto" : "hidden";
  }

  // What the button does: sends, once the files are in, or while an answer's on its way has it wait, or with nothing typed stops the answer.
  function ready() {
    const b = $("say").querySelector("button[type=submit]"), on = going();
    const stops = on && !$("text").value.trim() && !files.length;
    const label = stops ? "Stop" : on ? "Queue" : "Send";
    if (b.textContent !== label) b.textContent = label;
    b.title = stops ? "Stop the answer (Esc)" : on ? "Send once this is answered" : "Send";
    b.classList.toggle("a-stop", stops);
    b.disabled = making || files.some((f) => !f.id) || (stops && stopping.has(spot()));
    $("hint-now").hidden = !on;
    $("hint").hidden = on;
    drawQueue();
    $("say").classList.toggle("a-with-files", files.length > 0);
  }

  // ---- What a / lists: this page's own commands, then the person's skills ----

  const settingsAt = (tab) => () => { location.href = `/settings#${tab}`; };
  const OWN = [
    { name: "new", about: "Start a new chat", act: () => { openChat(null, { within: projectOf()?.id ?? null }); $("text").focus(); } },
    { name: "widget", about: "Describe a widget to make", act: () => compose("make a widget that shows ", { fresh: true }) },
    { name: "attach", about: "Attach a picture, a PDF or a text file", act: () => $("pick").click() },
    { name: "rename", about: "Rename this chat", act: () => renameChat(chats.find((c) => c.id === chat)), when: () => !!chat },
    { name: "delete", about: "Delete this chat, once you agree", act: () => deleteChat(chats.find((c) => c.id === chat)), when: () => !!chat && !isBusy(chat) },
    { name: "project", about: "Open this chat's project", act: () => { location.href = `/projects/${encodeURIComponent(projectOf().id)}`; }, when: () => !!projectOf() },
    { name: "jobs", about: "See what's scheduled, or schedule something", act: () => { location.href = "/scheduled"; }, when: () => manages },
    { name: "model", about: "Pick the large model Whittle uses", act: settingsAt("large"), when: () => manages },
    { name: "models", about: "See and add small models", act: settingsAt("models"), when: () => manages },
    { name: "servers", about: "Add, test or sign in to MCP servers", act: settingsAt("servers"), when: () => manages },
    { name: "tokens", about: "Save tokens that commands can use", act: settingsAt("tokens"), when: () => manages },
    { name: "commands", about: "Change what goes ahead without asking", act: settingsAt("commands"), when: () => manages },
    { name: "memory", about: "Read what's saved in the shared memory", act: settingsAt("memory"), when: () => manages },
    { name: "missed", about: "See the requests no model was right for", act: settingsAt("missed"), when: () => manages },
    { name: "settings", about: "Open Settings", act: settingsAt("settings"), when: () => manages },
  ];
  // By project, as its folders have skills of their own: { list, at }, or { finding }.
  const named = new Map();
  let slashAt = 0, slashShut = null;

  // The names that start with what's typed, then those with a word that does, then with it anywhere.
  function rank(name, typed) {
    name = name.toLowerCase();
    if (!typed) return 1;
    if (name === typed) return 0;
    if (name.startsWith(typed)) return 1;
    if (name.split(/[-_:.]/).some((w) => w.startsWith(typed))) return 2;
    return name.includes(typed) ? 3 : null;
  }

  // What a / being typed could be, or null when none is.
  function slashList() {
    const t = $("text"), typed = /^\/(\S*)$/.exec(t.value)?.[1];
    if (typed == null || slashShut === t.value || making) return null;
    // In a widget's thread what's said is about the widget, so no skill is asked for by name.
    const others = thread ? [] : named.get(projectOf()?.id ?? null)?.list || [];
    return [...OWN.filter((c) => !c.when || c.when()), ...others]
      .map((c) => ({ c, r: rank(c.name, typed.toLowerCase()) }))
      .filter(({ r }) => r != null)
      .sort((a, b) => a.r - b.r)
      .map(({ c }) => c);
  }

  // Finding skills takes a moment, so it's done once a / is typed, and again when that was a while ago.
  async function findNamed() {
    const id = projectOf()?.id ?? null, had = named.get(id);
    if (thread || had?.finding || (had && Date.now() - had.at < 60_000)) return;
    named.set(id, { list: had?.list, finding: true });
    let list = had?.list, why = null;
    try { list = (await api("GET", `/api/commands${id ? `?project=${encodeURIComponent(id)}` : ""}`)).commands; }
    catch (error) { why = error.message; }
    named.set(id, { list, why, at: Date.now() });
    drawSlash();
  }

  function drawSlash() {
    const n = $("slash"), t = $("text"), list = slashList();
    n.hidden = !list || view !== "chat";
    t.setAttribute("aria-expanded", String(!n.hidden));
    if (n.hidden) { slashAt = 0; t.removeAttribute("aria-activedescendant"); return n.replaceChildren(); }
    slashAt = Math.min(slashAt, Math.max(0, list.length - 1));
    const rows = list.map((c, i) => {
      const row = el("div", "a-slash-row");
      row.id = `slash-${i}`;
      row.setAttribute("role", "option");
      row.setAttribute("aria-selected", String(i === slashAt));
      row.append(el("b", null, `/${c.name}`), el("span", null, c.about || ""));
      if (c.kind) row.append(el("i", null, "Skill"));
      row.onpointermove = () => { if (slashAt !== i) markSlash(i, false); };
      // The box keeps the keyboard.
      row.onpointerdown = (e) => e.preventDefault();
      row.onclick = () => takeSlash(c);
      return row;
    });
    const { finding, why } = (!thread && named.get(projectOf()?.id ?? null)) || {};
    const says = finding ? "Looking for your skills…" : why ? `Couldn't list your skills: ${why}` : rows.length ? null : "No command or skill is called that.";
    if (says) { const p = el("p", null, says); p.setAttribute("role", "status"); rows.push(p); }
    const top = n.scrollTop;
    n.replaceChildren(...rows);
    n.scrollTop = top;
    markSlash(slashAt);
  }

  function markSlash(i, scroll = true) {
    slashAt = i;
    const rows = [...$("slash").querySelectorAll('[role="option"]')];
    rows.forEach((r, at) => r.setAttribute("aria-selected", String(at === i)));
    if (rows[i]) $("text").setAttribute("aria-activedescendant", rows[i].id); else $("text").removeAttribute("aria-activedescendant");
    if (scroll) rows[i]?.scrollIntoView({ block: "nearest" });
  }

  function writeSlash(text) {
    const t = $("text");
    t.value = text;
    t.setSelectionRange(text.length, text.length);
    slashAt = 0;
    grow();
    drawSlash();
    t.focus();
  }

  // One of the page's own is done at once. A skill is written out, to say what's wanted of it.
  function takeSlash(c) {
    if (!c.act) return writeSlash(`/${c.name} `);
    writeSlash("");
    c.act();
  }

  // Whether a key was for the list.
  function slashKey(e) {
    const list = $("slash").hidden || e.isComposing || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey ? null : slashList();
    if (!list) return false;
    if (e.key === "Escape") { slashShut = $("text").value; drawSlash(); return true; }
    if (!list.length) return false;
    const last = list.length - 1;
    if (e.key === "ArrowDown") markSlash(slashAt === last ? 0 : slashAt + 1);
    else if (e.key === "ArrowUp") markSlash(slashAt === 0 ? last : slashAt - 1);
    else if (e.key === "Tab") writeSlash(`/${list[slashAt].name}${list[slashAt].act ? "" : " "}`);
    else if (e.key === "Enter") {
      const c = list[slashAt];
      // A skill whose whole name is typed is used as it is, as some need nothing said.
      if (c.kind === "skill" && $("text").value === `/${c.name}`) return false;
      takeSlash(c);
    } else return false;
    return true;
  }

  // ---- Files: dropped on the chat, pasted or picked, and shown small ----

  const MOST_FILES = 6, MOST_BYTES = 25_000_000;
  const KINDS = { image: "Picture", pdf: "PDF", text: "Text" };
  const DRAWN = {
    image: '<rect x="4" y="5" width="16" height="14" rx="2.5"/><circle cx="9" cy="10" r="1.5"/><path d="m5 17 4.5-4 3 2.5L16 12l4 4"/>',
    pdf: '<path d="M7 3.5h6.5L18 8v12.5H7z"/><path d="M13.5 3.5V8H18M9.5 12.5h6M9.5 16h4"/>',
    text: '<path d="M7 3.5h6.5L18 8v12.5H7z"/><path d="M13.5 3.5V8H18M9.5 12.5h6M9.5 16h4"/>',
  };
  const size = (n) => n < 1000 ? `${n} bytes` : n < 1_000_000 ? `${Math.round(n / 1000)} KB` : `${(n / 1_000_000).toFixed(1)} MB`;

  // An <img> can't send the key, so a preview is fetched and shown from memory.
  const pictures = new Map();
  function picture(id, whole = false) {
    const name = `${id}${whole ? "?size=whole" : ""}`;
    if (!pictures.has(name)) {
      const got = fetch(`/api/files/${name}`, { headers: { "x-assistant-key": key } })
        .then((r) => { if (!r.ok) throw new Error("There's no preview of that."); return r.blob(); })
        .then((b) => URL.createObjectURL(b));
      got.catch(() => pictures.delete(name));
      pictures.set(name, got);
    }
    return pictures.get(name);
  }

  // A file's small preview: a drawing of what it is until the picture is in, or if it has none.
  function thumb(f) {
    const n = el("span", "a-thumb");
    n.innerHTML = `<svg class="a-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${DRAWN[f.kind] || DRAWN.text}</svg>`;
    if (f.id && f.kind !== "text") picture(f.id).then(async (url) => {
      const img = new Image();
      img.alt = "";
      img.src = url;
      await img.decode();
      n.replaceChildren(img);
    }).catch(() => {});
    return n;
  }

  function fileChip(f, tag = "li") {
    const n = el(tag, "a-file");
    const about = el("span", "a-file-about");
    about.append(el("span", "a-file-name", f.name), el("span", "a-file-kind", f.id ? `${KINDS[f.kind] || "File"}, ${size(f.size)}` : "Adding…"));
    n.title = f.name;
    n.append(thumb(f), about);
    return n;
  }

  // What's attached to the message being typed.
  function drawFiles() {
    $("files").replaceChildren(...files.map((f) => {
      const n = fileChip(f);
      n.classList.toggle("a-adding", !f.id);
      const x = button("", "a-file-x", () => {
        files = files.filter((o) => o !== f);
        if (f.id) api("DELETE", `/api/files/${encodeURIComponent(f.id)}`).catch(() => {});
        f.gone = true;
        refuse("");
        drawFiles();
        $("text").focus();
      }, { "aria-label": `Remove ${f.name}`, title: "Remove" });
      x.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" aria-hidden="true"><path d="m7 7 10 10M17 7 7 17"/></svg>';
      n.append(x);
      return n;
    }));
    $("files").hidden = !files.length;
    $("attached").hidden = !files.length && $("refused").hidden;
    ready();
  }

  function refuse(why) {
    $("refused").textContent = why;
    $("refused").hidden = !why;
    $("attached").hidden = !files.length && !why;
  }

  function attach(list) {
    refuse("");
    const mine = files, problems = [];
    for (const file of list) {
      if (mine.length >= MOST_FILES) { problems.push(`Attach up to ${MOST_FILES} files at a time.`); break; }
      if (file.size > MOST_BYTES) { problems.push(`${file.name} is over ${MOST_BYTES / 1_000_000} MB.`); continue; }
      const f = { name: file.name || "Pasted picture", size: file.size, kind: file.type.startsWith("image/") ? "image" : file.type === "application/pdf" ? "pdf" : "text" };
      mine.push(f);
      // It's read here first: a folder can be dropped too, and reading it is what fails.
      file.arrayBuffer().catch(() => { throw new Error(`${f.name} couldn't be read. A folder can't be attached.`); })
        .then((bytes) => api("POST", `/api/files?name=${encodeURIComponent(f.name)}`, new Blob([bytes])))
        .then((kept) => {
          Object.assign(f, kept);
          if (f.gone) api("DELETE", `/api/files/${encodeURIComponent(f.id)}`).catch(() => {});
        })
        .catch((error) => {
          const i = mine.indexOf(f);
          if (i >= 0) mine.splice(i, 1);
          if (mine === files) refuse(error.message);
        })
        .finally(() => { if (mine === files) drawFiles(); });
    }
    if (problems.length) refuse(problems.join(" "));
    drawFiles();
  }

  // Above what was typed: pictures as pictures, which open large, and anything else by name.
  function sentFiles(list) {
    const row = el("div", "a-sent");
    for (const f of list) {
      if (f.kind !== "image") { row.append(fileChip(f, "div")); continue; }
      const b = button("", "a-picture", () => large(f), { "aria-label": `Show ${f.name}`, title: f.name });
      b.append(thumb(f));
      row.append(b);
    }
    return row;
  }

  function large(f) {
    const d = el("dialog", "a-large");
    d.setAttribute("aria-label", f.name);
    const img = new Image();
    img.alt = f.name;
    const close = button("Close", "ghost", () => d.close());
    const foot = el("div", "a-large-foot");
    foot.append(el("span", "a-file-name", f.name), close);
    d.append(img, foot);
    d.onclick = (e) => { if (e.target === d || e.target === img) d.close(); };
    d.onclose = () => d.remove();
    document.body.append(d);
    d.showModal();
    picture(f.id, true).then((url) => { img.src = url; }).catch((error) => { img.replaceWith(el("p", "k-meta", error.message)); });
  }

  // Dropping on the chat attaches, and so do pasting and the paperclip. Dropped anywhere else, a
  // file does nothing: the browser would leave the page to open it.
  function attaching() {
    const pane = $("view-chat"), over = $("drop");
    const holds = (e) => [...(e.dataTransfer?.types || [])].includes("Files");
    let timer;
    const show = (on) => { clearTimeout(timer); over.hidden = !on; };
    addEventListener("dragover", (e) => {
      if (!holds(e)) return;
      e.preventDefault();
      const on = pane.contains(e.target);
      e.dataTransfer.dropEffect = on ? "copy" : "none";
      show(on);
      // It keeps coming while something's held over the page, so its end is that it stops.
      if (on) timer = setTimeout(() => show(false), 400);
    });
    addEventListener("drop", (e) => {
      if (!holds(e)) return;
      e.preventDefault();
      show(false);
      if (!pane.contains(e.target)) return;
      attach([...e.dataTransfer.files]);
      $("text").focus();
    });
    $("text").addEventListener("paste", (e) => {
      const list = [...(e.clipboardData?.files || [])];
      // Copied from a document or a spreadsheet, there's a picture of the words too: the words are meant.
      if (!list.length || e.clipboardData.getData("text/plain")) return;
      e.preventDefault();
      attach(list);
    });
    $("attach").onclick = () => $("pick").click();
    $("pick").onchange = () => { attach([...$("pick").files]); $("pick").value = ""; $("text").focus(); };
    // What scrolls under the box ends above it, however tall it gets.
    new ResizeObserver(() => pane.style.setProperty("--say", `${$("say").offsetHeight}px`)).observe($("say"));
  }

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
})();
