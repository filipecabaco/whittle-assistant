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
