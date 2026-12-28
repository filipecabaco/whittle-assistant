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
