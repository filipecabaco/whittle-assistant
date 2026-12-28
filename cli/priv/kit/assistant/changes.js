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
