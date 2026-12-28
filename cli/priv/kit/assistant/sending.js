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
