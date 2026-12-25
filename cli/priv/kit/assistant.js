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
  const asks = (w) => `${w.model}\n${w.request}\n${JSON.stringify(w.answer || "")}`;
  const LAST = "whittle-assistant-panel";
  const at = (id) => `/p/${encodeURIComponent(id)}`;

  // The chat is kept by the assistant; the page shows the last few, and earlier ones when asked.
  // With a widget's name in `thread`, only what was said about it shows, and what's typed changes it.
  const LAST_TURNS = 10;
  let turns = [];
  let thread = null;
  let oldest = null;

  async function api(method, path, body) {
    let res;
    try {
      res = await fetch(path, {
        method,
        headers: { "content-type": "application/json", "x-assistant-key": key },
        body: body == null ? undefined : JSON.stringify(body),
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
    drawRail();
    document.title = view === "chat" ? "Chat · Whittle Assistant" : `${panel.name} · Whittle Assistant`;
    const path = view === "chat" ? "/chat" : at(panel.id);
    if (push && location.pathname !== path) history.pushState(null, "", path);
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

  // The rail: the chat, then every panel, the one shown marked.
  function drawRail() {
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
    const chat = document.querySelector('.a-rail [data-view="chat"]');
    if (view === "chat") chat.setAttribute("aria-current", "page");
    else chat.removeAttribute("aria-current");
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

  // Opens the chat with something to finish typing.
  function compose(text) {
    go("chat");
    const t = $("text");
    t.value = text;
    grow();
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
    row.append(button("Describe one in the chat", "ghost", () => compose("make a widget that shows ")));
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
        url: `/api/widgets/${encodeURIComponent(w.name)}/run`,
        result: kept.result ?? w.answer,
        refresh: w.block === "answer" ? () => change(w.name).then(() => send("refresh")) : null,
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
      w.block === "board" && { label: "Refresh", act: () => mounted.get(w.name)?.run({ fresh: true }) },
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

    // How often a board asks again.
    if (w.block === "board") {
      const often = [[10, "10 s"], [30, "30 s"], [60, "1 min"], [300, "5 min"], [900, "15 min"], [3600, "1 h"]];
      if (w.every && !often.some(([s]) => s === w.every)) often.push([w.every, `${w.every} s`]);
      const every = choice(`How often ${w.title} runs again`, often.sort((a, b) => a[0] - b[0]).map(([s, t]) => [s, `Every ${t}`]), w.every);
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
      if (w.block === "board") {
        const often = [[60, "1 min"], [300, "5 min"], [900, "15 min"], [3600, "1 h"]];
        if (w.every && !often.some(([t]) => t === w.every)) often.push([w.every, w.every < 60 ? `${w.every} s` : `${Math.round(w.every / 60)} min`]);
        const seg = el("div", "a-seg");
        seg.setAttribute("role", "radiogroup");
        seg.setAttribute("aria-label", "Asks again every");
        often.sort((a, b) => a[0] - b[0]).forEach(([t, label]) => {
          const b = button(label, "ghost", async () => {
            seg.querySelectorAll("button").forEach((x) => x.setAttribute("aria-checked", String(x === b)));
            await setEvery(w, t);
          }, { role: "radio", "aria-checked": String(t === w.every) });
          seg.append(b);
        });
        s.append(el("p", "a-sheet-label", "Asks again every"), seg);
      }
      s.append(
        titleField(w),
        row("Change it in the chat", () => { close(); change(w.name); }),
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
  function sure(title, text, yes) {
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
      row.append(no, button(yes, "a-danger-fill", () => done(true)));
      d.append(row);
      d.addEventListener("cancel", (e) => { e.preventDefault(); done(false); });
      document.body.append(d);
      d.showModal();
      no.focus();
    });
  }

  function notice(text, tone = "danger") {
    $("view-panel").querySelector(".a-notice")?.remove();
    const n = el("div", `k-alert ${tone} a-notice`);
    n.setAttribute("role", tone === "danger" ? "alert" : "status");
    n.append(el("p", null, text));
    $("panel").before(n);
    setTimeout(() => n.remove(), 6000);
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

  function say(who, reply, { keep = true, before = null } = {}) {
    $("log").querySelector(".a-welcome")?.remove();
    const n = el("div", `a-msg a-${who}`);

    if (who === "you") {
      n.append(el("p", "a-bubble", reply));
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
          params: { model: reply.model, input: reply.request },
        });
      }
      const foot = el("div", "a-foot");
      if (reply.model) foot.append(el("span", "k-meta", reply.model === "large" ? "Answered by the large model." : `Answered by ${reply.model}.`));
      if (reply.pin) foot.append(button(`Pin to ${panel.name}`, "outline a-small-button a-pin", (e) => pin(reply.pin, e.currentTarget)));
      if (reply.widget) foot.append(button("See it", "outline a-small-button", () => toPanel(reply.widget.name, reply.panel)));
      if (reply.kind === "confirm") {
        // Removing waits for the person. A chat brought back from before can't agree again.
        const yes = button(reply.yes || "Remove", "a-small-button a-destroy", () => agree(reply, foot));
        const no = button("Keep it", "ghost a-small-button", () => foot.replaceChildren(el("span", "k-meta", "Kept.")));
        yes.disabled = no.disabled = !keep;
        foot.append(yes, no);
      }
      if (foot.childNodes.length) n.append(foot);
    }

    if (keep) n.classList.add("a-arrive");
    $("log").insertBefore(n, before);
    if (!before) toEnd();
    if (keep) $("clear").hidden = false;
    return n;
  }

  function words(text) {
    const n = WhittleKit.components.markdown({ text });
    n.classList.add("a-words");
    return n;
  }

  // What the large model is told was said, from a turn.
  const told = ({ who, reply }) => ({ role: who, text: who === "you" ? reply : reply.text || (reply.result && (reply.result.answer || reply.result.output)) || "" });

  const history_url = (before) =>
    `/api/chat?limit=${LAST_TURNS}${before ? `&before=${before}` : ""}${thread ? `&widget=${encodeURIComponent(thread)}` : ""}`;

  // The last turns of the chat, or of one widget's thread.
  async function load() {
    const name = thread;
    let page;
    try {
      page = await api("GET", history_url());
    } catch (error) {
      notice(error.message);
      page = { turns: [], more: false };
    }
    if (name !== thread) return;
    $("log").replaceChildren();
    turns = page.turns.map(told);
    oldest = page.turns[0]?.id ?? null;
    page.turns.forEach(({ who, reply }) => say(who, reply, { keep: false }));
    $("clear").hidden = !page.turns.length || !!thread;
    if (page.more) earlier();
    if (thread) threadBar();
    else if (!page.turns.length) welcome();
    toEnd();
  }

  function earlier() {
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
      page.turns.forEach(({ who, reply }) => say(who, reply, { keep: false, before: next }));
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
    bar.append(button("Whole chat", "ghost a-small-button", () => leave()));
    n.append(el("p", null, `Changing ${thread}. Say what should be different.`), bar);
    $("log").prepend(n);
  }

  function leave() {
    thread = null;
    $("text").placeholder = "Ask anything, or make a widget";
    load();
  }

  // Opens a widget's own thread, to change it a step at a time.
  function change(name) {
    thread = name;
    go("chat");
    $("text").value = "";
    $("text").placeholder = `Change ${name}`;
    grow();
    const loaded = load();
    $("text").focus();
    return loaded;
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
    $("clear").hidden = true;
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

  let sending = false;

  async function send(text) {
    text = text.trim();
    if (!text || sending) return;
    // In a widget's thread, what's typed is about that widget.
    if (thread && !text.startsWith("@")) text = `@${thread} ${text}`;
    sending = true;
    const submit = $("say").querySelector("button[type=submit]");
    submit.disabled = true;
    say("you", text);
    const waiting = el("div", "a-msg a-whittle");
    waiting.append(el("p", "k-meta", "Whittle is working on it…"), WhittleKit.components.skeleton({ lines: 2 }));
    $("log").append(waiting);
    toEnd();

    let reply;
    const stop = watchAsks(waiting);
    try {
      reply = await api("POST", "/api/chat", { text, history: turns.slice(-6), panel: panel.id });
    } catch (error) {
      reply = { kind: "answer", text: error.message };
    }
    stop();
    waiting.remove();
    turns.push({ role: "you", text }, told({ who: "whittle", reply }));
    turns = turns.slice(-12);
    say("whittle", reply);

    sending = false;
    submit.disabled = false;
    // In a thread, stay and see the widget change; "See it" goes to the panel.
    if (thread && reply.kind === "edited") await reload().catch(() => {});
    else await after(reply);
  }

  // While the large model works, it may ask before running something. Each
  // question shows above the waiting line until it's answered.
  function watchAsks(waiting) {
    const shown = new Map();
    let done = false, timer;
    async function look() {
      let asks = [];
      try { asks = (await api("GET", "/api/asks")).asks; } catch {}
      if (done) return;
      for (const ask of asks) {
        if (shown.has(ask.id)) continue;
        const card = askCard(ask);
        shown.set(ask.id, card);
        waiting.before(card);
        if (following) toEnd();
        else card.scrollIntoView({ block: "nearest" });
      }
      for (const [id, card] of shown) if (!asks.some((a) => a.id === id) && !card.dataset.answered) { card.remove(); shown.delete(id); }
      timer = setTimeout(look, 700);
    }
    look();
    return () => { done = true; clearTimeout(timer); shown.forEach((card) => { if (!card.dataset.answered) card.remove(); }); };
  }

  function askCard(ask) {
    const card = el("div", "k-card k-ask a-permit");
    card.setAttribute("role", "group");
    card.setAttribute("aria-label", "Whittle asks before doing this");
    card.append(el("h3", "k-card-title", ask.command ? "Run this?" : ask.title));
    if (ask.command) card.append(el("pre", "k-code", ask.command));
    else if (ask.detail) card.append(el("pre", "k-code", ask.detail));
    const bar = el("div", "k-stack row wrap k-gap-sm");
    const answer = (choice, said) => async () => {
      bar.querySelectorAll("button").forEach((b) => { b.disabled = true; });
      try {
        await api("POST", `/api/asks/${encodeURIComponent(ask.id)}`, { choice });
      } catch (error) {
        said = error.message;
      }
      card.dataset.answered = "yes";
      bar.replaceWith(el("p", "k-meta", said));
    };
    bar.append(
      button("Allow once", "", answer("once", "Allowed this once.")),
      button(ask.command ? "Always allow this command" : "Always allow", "outline", answer("always", "Allowed, and added to Commands.")),
      button("Don't allow", "ghost", answer("no", "Not allowed.")),
    );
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

  document.addEventListener("DOMContentLoaded", () => {
    const data = $("kit-data");
    if (!data) return;
    const page = JSON.parse(data.textContent).assistant;
    if (!page) return;
    key = page.key;
    if (page.place) place = page.place;
    if (Array.isArray(page.starts) && page.starts.length >= 3) starts = page.starts;
    view = $("view-chat").hidden ? "panel" : "chat";
    show(page);
    follow();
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
      if (a.dataset.view === "chat") go("chat");
      else open(a.dataset.panel || (a.dataset.tab ? panel.id : panels[0].id));
    });
    $("add-panel").onclick = addPanel;
    if (touch) swipePanels($("view-panel"));
    addEventListener("popstate", () => {
      const p = location.pathname;
      if (p === "/chat") go("chat", { push: false });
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
    const newWidget = () => compose("make a widget that shows ");
    const newPanel = () => {
      document.documentElement.classList.remove("no-rail");
      if (!$("add-panel").hidden) addPanel();
    };
    Object.assign(WhittleKit.commands, {
      chat: () => compose(text.value),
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
    // Asks twice: what's cleared doesn't come back.
    $("clear").onclick = async () => {
      const b = $("clear");
      if (b.dataset.sure !== "yes") {
        b.dataset.sure = "yes";
        b.textContent = "Clear for good?";
        setTimeout(() => { delete b.dataset.sure; b.textContent = "Clear history"; }, 4000);
        return;
      }
      delete b.dataset.sure;
      b.textContent = "Clear history";
      try { await api("DELETE", "/api/chat"); } catch (error) { notice(error.message); return; }
      await load();
      $("text").focus();
    };

    const text = $("text");
    $("say").onsubmit = (e) => { e.preventDefault(); const t = text.value; text.value = ""; grow(); send(t); };
    text.oninput = grow;
    text.onkeydown = (e) => { if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); $("say").requestSubmit(); } };
    // In the app, ⌘1 to ⌘9 are the panels. In a browser those are its tabs.
    if (mac && window.isTauri) document.addEventListener("keydown", (e) => {
      if (!e.metaKey || e.shiftKey || e.altKey || e.ctrlKey || !/^[1-9]$/.test(e.key) || !panels[e.key - 1]) return;
      e.preventDefault();
      open(panels[e.key - 1].id);
    });
    document.addEventListener("keydown", (e) => { if ((e.metaKey || e.ctrlKey) && e.key === "k") { e.preventDefault(); compose(text.value); } });

    // Raycast and the desktop app can open /chat?ask=… to start with a question.
    const ask = new URLSearchParams(location.search).get("ask");
    if (ask) { history.replaceState(null, "", "/chat"); go("chat", { push: false }); loaded.then(() => send(ask)); }
  });
})();
