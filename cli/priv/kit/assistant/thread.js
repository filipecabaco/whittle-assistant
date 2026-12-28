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
      if (reply.text) n.append(reply.model === "large" ? words(reply.text, reply.words) : WhittleKit.linked(el("p", "a-words"), reply.text));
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

  function words(text, read) {
    const n = WhittleKit.components.markdown({ text, words: read });
    n.classList.add("a-words");
    return n;
  }

  // What the large model is told was said, from a turn.
  const told = ({ who, reply, files: attached }) => ({ role: who, model: who === "you" ? undefined : reply.model, text: who === "you" ? [reply, attached?.length && `[Attached: ${attached.map((f) => f.name).join(", ")}]`].filter(Boolean).join("\n") : reply.text || (reply.result && (reply.result.answer || reply.result.output)) || "" });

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
