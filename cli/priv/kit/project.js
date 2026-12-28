// A project's page: its name and brief, its folders, what's remembered of it, and its
// chats and panels. With no project yet, the form that makes one.
// Everything goes on the page as text, never HTML.
(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);
  const { el } = WhittleKit;
  const given = JSON.parse($("kit-data").textContent).project;
  const key = given.key;
  let page = given.page;
  let shown = 20;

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
    const reply = await res.json().catch(() => ({ why: "The assistant answered in a way this page doesn't know. Reload it." }));
    if (!res.ok || reply?.failed) throw new Error(reply.why || "That didn't work.");
    return reply;
  }

  const node = (tag, cls, ...children) => {
    const n = el(tag, cls);
    n.append(...children.filter((c) => c != null && c !== false));
    return n;
  };
  const button = (label, cls, onclick, name) => {
    const b = el("button", `k-button ${cls || ""}`, label);
    b.type = "button";
    if (onclick) b.onclick = onclick;
    if (name) b.setAttribute("aria-label", name);
    return b;
  };
  const card = (title, ...children) => node("section", "k-card", el("h2", "k-card-title", title), ...children);
  const row = (main, side) => node("li", "w-row", main, side && node("div", "w-side", side));
  const list = (rows, empty) => (rows.length ? node("ul", "w-list", ...rows) : el("p", "w-muted", empty));
  const input = (label, value, placeholder) => {
    const n = el("input", "k-input");
    n.value = value || "";
    n.placeholder = placeholder || "";
    n.setAttribute("aria-label", label);
    return n;
  };

  function note(message, tone) {
    const n = $("w-note");
    n.hidden = !message;
    n.className = `w-note ${tone || ""}`;
    n.textContent = message || "";
  }

  // Does something that may fail, with what was pressed off meanwhile.
  async function act(from, fun) {
    note("");
    if (from) from.disabled = true;
    try { await fun(); } catch (error) { note(error.message, "bad"); } finally { if (from) from.disabled = false; }
  }

  function sure(title, says, yes, then) {
    const dialog = $("w-ask");
    const h = el("h2", "w-dialog-title", title);
    h.id = "w-ask-title";
    const cancel = button("Cancel", "outline", () => dialog.close());
    const go = button(yes, "destructive", () => { dialog.close(); act(null, then); });
    dialog.replaceChildren(h, el("p", "w-says", says), node("div", "w-buttons", cancel, go));
    dialog.showModal();
    cancel.focus();
  }

  const where = () => `/api/projects/${encodeURIComponent(page.project.id)}`;
  async function save(change) { page = await api("PUT", where(), change); draw(); }

  // ---- The parts ----

  function about() {
    const { name, brief } = page.project;
    const title = input("Name", name);
    title.maxLength = 60;
    const text = el("textarea", "k-textarea p-brief");
    text.value = brief;
    text.rows = 8;
    text.placeholder = "What it's for, what's been decided, and how you like things done";
    text.setAttribute("aria-label", "Brief");
    const ok = node("button", "k-button", document.createTextNode("Save"));
    const changed = () => { ok.disabled = title.value.trim() === name && text.value.trim() === brief; };
    title.oninput = text.oninput = changed;
    changed();
    const form = node("form", "p-form",
      node("label", "p-field", el("span", "w-muted", "Name"), title),
      node("label", "p-field", el("span", "w-muted", "Brief"), text),
      node("div", "w-buttons", ok));
    form.onsubmit = (e) => {
      e.preventDefault();
      act(ok, async () => {
        await save({ name: title.value, brief: text.value, was: brief });
        // The sidebar and the title were drawn with the page.
        if (page.project.name !== name) location.reload();
        else note("Saved. New messages in this project's chats start with it.");
      });
    };
    return card("About", form);
  }

  function folders() {
    const all = page.project.folders;
    const path = input("A folder's path", "", "~/Documents/kitchen");
    const add = (folder) => save({ folders: [...all, folder] });
    const choose = button("Choose…", "outline", (e) => act(e.currentTarget, async () => {
      const { folder } = await api("POST", "/api/folder");
      if (folder) await add(folder);
    }));
    const form = node("form", "w-form", path, node("button", "k-button outline", document.createTextNode("Add")), choose);
    form.onsubmit = (e) => { e.preventDefault(); if (path.value.trim()) act(null, () => add(path.value)); };
    return card("Folders",
      list(all.map((f, i) => row(
        node("div", "", el("strong", "", f.replace(/^\/Users\/[^/]+(?=\/|$)/, "~")), page.missing.includes(f) ? el("p", "w-muted", "This folder isn't there any more. Chats can't start until it's changed.") : i === 0 && all.length > 1 ? el("p", "w-muted", "Commands run here.") : null),
        button("Remove", "ghost", (e) => act(e.currentTarget, () => save({ folders: all.filter((x) => x !== f) })), `Remove ${f}`))), "None yet. With one, commands from this project's chats run there."),
      form);
  }

  function remembered() {
    const all = page.memories;
    const more = all.length > shown ? button(`Show ${Math.min(all.length - shown, 20)} more of ${all.length - shown}`, "outline", () => { shown += 20; draw(); }) : null;
    return card("Remembered",
      page.why ? node("div", "k-alert warning", el("p", "", page.why))
        : list(all.slice(0, shown).map((m) => row(
          node("div", "", el("p", "", m.text), el("p", "w-muted", [m.kind, String(m.updated || "").slice(0, 10), m.source].filter(Boolean).join(" · "))),
          button("Forget", "ghost", () => sure("Forget this?", `${m.text}\n\nEvery agent on this Mac shares it, and it can't be brought back.`, "Forget", async () => {
            await api("DELETE", `/api/memories/${m.id}`);
            page = await api("GET", where());
            draw();
          }), `Forget: ${m.text.slice(0, 60)}`))), "Nothing yet. What this project's chats settle is kept here."),
      more,
      el("p", "w-muted", `Every agent on this Mac can read these, and add to them with the effort “${page.project.tag}”.`));
  }

  const links = (all, href, label) => all.map((x) => {
    const a = el("a", "k-link", label(x));
    a.href = href(x);
    return node("li", "w-row", a);
  });

  function removal() {
    const { name } = page.project;
    return node("div", "p-end", button("Remove project…", "ghost", () => sure(`Remove ${name}?`, "Its chats, panels, folders and what's remembered of it all stay.", "Remove", async () => {
      await api("DELETE", where());
      location.href = "/chat";
    })));
  }

  function draw() {
    const path = (x) => encodeURIComponent(x.id);
    $("w-body").replaceChildren(node("div", "w-stack",
      about(),
      folders(),
      remembered(),
      card("Chats", list(links(page.chats, (c) => `/chat/${path(c)}`, (c) => c.title), "None yet. Start one with New chat, or right-click a chat to move it here.")),
      card("Panels", list(links(page.panels, (p) => `/p/${path(p)}`, (p) => p.name), "None yet. Right-click a panel to move it here.")),
      removal()));
  }

  function fresh() {
    const name = input("Name", "", "Kitchen plans");
    name.maxLength = 60;
    const ok = node("button", "k-button", document.createTextNode("Create"));
    const form = node("form", "w-form", name, ok);
    form.onsubmit = (e) => {
      e.preventDefault();
      act(ok, async () => { const made = await api("POST", "/api/projects", { name: name.value }); location.href = `/projects/${encodeURIComponent(made.id)}`; });
    };
    $("w-body").replaceChildren(node("div", "w-stack", card("Name", form)));
    name.focus();
  }

  if (page) draw(); else fresh();
})();
