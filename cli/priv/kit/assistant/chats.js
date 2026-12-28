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
