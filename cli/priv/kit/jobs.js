// What's scheduled: each job and when it's next, how each run went and all it said, and
// setting, changing and stopping them. Whittle says what a job would do before it's set.
// Everything goes on the page as text, never HTML.
(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);
  const { el, menu, components } = WhittleKit;
  const given = JSON.parse($("kit-data").textContent);
  const { projects, open } = given.jobs;
  let page = null;
  // The runs that are open, and what each said once it's read.
  const opened = new Set();
  const read = new Map();
  let timer;
  let hurry = 0;

  async function api(method, path, body) {
    let res;
    try {
      res = await fetch(path, {
        method,
        headers: { "content-type": "application/json", "x-assistant-key": given.key },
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

  function note(message, tone) {
    const n = $("w-note");
    n.hidden = !message;
    n.className = `w-note ${tone || ""}`;
    n.textContent = message || "";
  }

  async function act(from, fun) {
    note("");
    if (from) from.disabled = true;
    try { await fun(); } catch (error) { note(error.message, "bad"); } finally { if (from) from.disabled = false; }
  }

  // ---- When, in words ----

  // Whittle says when a job is next in this Mac's own time, without a zone, as Date reads it.
  function day(at) {
    const date = new Date(at);
    const time = date.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
    const days = Math.round((new Date(date).setHours(0, 0, 0, 0) - new Date().setHours(0, 0, 0, 0)) / 86400000);
    if (days === 0) return `today at ${time}`;
    if (days === 1) return `tomorrow at ${time}`;
    if (days === -1) return `yesterday at ${time}`;
    return `${date.toLocaleDateString([], { weekday: "short", day: "numeric", month: "short" })} at ${time}`;
  }
  const took = (ms) => ms == null ? "" : ms < 1000 ? "under 1 s" : ms < 90000 ? `${Math.round(ms / 1000)} s` : `${Math.round(ms / 60000)} min`;
  const STATES = { running: ["Running", "t-muted"], done: ["Done", "t-success"], failed: ["Failed", "t-danger"] };
  const badge = (run) => el("span", `k-badge ${STATES[run.state]?.[1] || "t-muted"}`, STATES[run.state]?.[0] || run.state);
  const KINDS = { remind: "Reminder", look: "Small model" };
  const home = (folder) => folder.replace(/^\/Users\/[^/]+(?=\/|$)/, "~");
  const does = (job) => KINDS[job.kind] || (job.folder ? `Large model, reads ${home(job.folder)}` : "Large model, looks online");
  const project = (id) => projects.find((p) => p.id === id)?.name;

  // The page's own "more" icon, as page.ex draws it.
  function dots() {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    for (const [k, v] of Object.entries({ class: "a-icon", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": "2.6", "stroke-linecap": "round", "aria-hidden": "true" })) svg.setAttribute(k, v);
    const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
    path.setAttribute("d", "M6 12h.01M12 12h.01M18 12h.01");
    svg.append(path);
    return svg;
  }

  // ---- The jobs ----

  function jobRow(job) {
    const last = job.latest;
    const more = el("button", "a-tool a-always");
    more.type = "button";
    more.append(dots());
    more.setAttribute("aria-label", `More for ${job.what}`);
    more.onclick = (e) => {
      const box = e.currentTarget.getBoundingClientRect();
      menu([
        { label: "Change…", act: () => form(job) },
        { label: "Do it now", act: () => act(null, () => now(job)) },
        job.paused
          ? { label: "Set going again", act: () => act(null, () => change(job, "resume")) }
          : { label: "Pause", act: () => act(null, () => change(job, "pause")) },
        { label: "Cancel job…", danger: true, act: () => cancelling(job) },
      ], { x: box.right, y: box.bottom });
    };
    more.setAttribute("aria-haspopup", "menu");
    const when = job.paused ? "Paused" : job.next ? `Next ${day(job.next)}` : "Over";
    const about = [job.when.says, when, does(job), project(job.project)].filter(Boolean).join(" · ");
    const look = last ? button(`${STATES[last.state]?.[0] || "Last"} ${day(last.at)}`, "ghost j-last", () => reveal(last.id), `What it said ${day(last.at)}: ${job.what}`) : el("span", "w-muted", "Hasn't run yet");
    return node("li", "w-row", node("div", "", el("strong", "", job.what), el("p", "w-muted", about)), node("div", "w-side", look, more));
  }

  function jobs() {
    if (!page.jobs.length) {
      return card("Jobs", el("p", "w-muted", "Nothing is scheduled. Try “every weekday at 9” and “how many PRs do I have open”, or ask in the chat: remind me in 20 minutes to stretch."));
    }
    return card("Jobs", node("ul", "w-list", ...page.jobs.map(jobRow)));
  }

  const change = async (job, how) => { const { said } = await api("POST", `/api/jobs/${job.id}/${how}`); await load(); note(said); };

  async function now(job) {
    await api("POST", `/api/jobs/${job.id}/now`);
    note("Started. What it says is in the history below once it's done.");
    // It takes a moment before Whittle says it's running.
    hurry = Date.now() + 15000;
    again();
  }

  // ---- What each said ----

  function told(run) {
    const said = read.get(run.id);
    if (!said) return el("p", "w-muted", run.state === "running" ? "It's still running." : "Reading…");
    if (said.why) return el("p", "w-failed", said.why);
    const refused = said.refused || [];
    return node("div", "j-said",
      components.markdown({ text: said.said || "It said nothing." }),
      refused.length ? node("div", "k-alert warning", el("p", "k-alert-title", refused.length === 1 ? "One thing was refused, as a job only looks" : `${refused.length} things were refused, as a job only looks`),
        ...refused.map((r) => el("p", "", `${r.what}: ${r.why}`))) : null,
      el("p", "w-muted", [said.by && `Answered by ${said.by}`, took(said.ms), said.timed ? null : "Started by hand"].filter(Boolean).join(" · ")));
  }

  async function open1(run) {
    if (run.state === "running" || read.has(run.id)) return;
    try { read.set(run.id, await api("GET", `/api/jobs/${run.id}`)); } catch (error) { read.set(run.id, { why: error.message }); }
    draw();
  }

  function runRow(run) {
    const d = node("details", "",
      node("summary", "w-request", el("span", "w-text", run.what),
        node("span", "w-side", run.refused ? el("span", "w-muted", `${run.refused} refused`) : null, el("span", "w-muted", day(run.at)), badge(run))));
    d.id = `run-${run.id}`;
    if (opened.has(run.id)) { d.open = true; d.append(told(run)); }
    d.ontoggle = () => {
      if (d.open === opened.has(run.id)) return;
      if (d.open) { opened.add(run.id); d.append(told(run)); open1(run); } else { opened.delete(run.id); d.lastChild.remove(); }
    };
    return node("li", "w-row", d);
  }

  function history() {
    if (!page.runs.length) return null;
    return card("History", node("ul", "w-list", ...page.runs.map(runRow)),
      page.more ? el("p", "w-muted", `${page.more} older not shown here. See them all: whittle jobs history`) : null);
  }

  // Opens a run, by its id or its job's, and brings it into view.
  function reveal(id) {
    const run = page.runs.find((r) => r.id === id) || page.runs.find((r) => r.job === id);
    if (!run) return note("That one isn't kept any more.");
    opened.add(run.id);
    draw();
    open1(run);
    const d = $(`run-${run.id}`);
    d.scrollIntoView({ block: "center" });
    d.querySelector("summary").focus({ preventScroll: true });
  }

  // ---- Setting one ----

  function dialog(title, ...children) {
    const h = el("h2", "w-dialog-title", title);
    h.id = "w-ask-title";
    $("w-ask").replaceChildren(h, ...children);
    if (!$("w-ask").open) $("w-ask").showModal();
  }
  const shut = () => $("w-ask").close();

  function cancelling(job) {
    const no = button("Keep it", "outline", shut);
    dialog("Cancel this job?", el("p", "w-says", `${job.what}\n\nIt won't happen again. What it said so far is kept for 30 days.`),
      node("div", "w-buttons", no, button("Cancel job", "destructive", () => { shut(); act(null, () => change(job, "cancel")); })));
    no.focus();
  }

  const field = (label, input, help) => {
    const n = node("label", "p-field", el("span", "w-muted", label), input, help && el("span", "w-muted", help));
    return n;
  };
  const select = (options, value) => {
    const s = el("select", "k-select");
    s.append(...options.map(([id, name]) => { const o = el("option", "", name); o.value = id; return o; }));
    s.value = value;
    return s;
  };

  // `job` is one to change, or what was typed before going back to it.
  function form(job, typed) {
    const what = el("textarea", "k-textarea j-what");
    what.rows = 3;
    what.placeholder = "how many PRs do I have open";
    what.value = typed?.what ?? job?.what ?? "";
    const at = el("input", "k-input");
    at.placeholder = "every weekday at 9";
    at.value = typed?.when ?? job?.when.says ?? "";
    const kind = select([["", "Find out, and tell me"], ["remind", "Remind me"]], typed?.kind ?? "");
    // Where it looks: a folder, or online.
    let folder = typed?.folder ?? job?.folder ?? "";
    const from = select([["", "Online"], ...projects.filter((p) => p.folders.length).map((p) => [`p:${p.id}`, `${p.name}: ${home(p.folders[0])}`]), ["f", folder ? home(folder) : "A folder…"]],
      typed?.from ?? (folder ? "f" : ""));
    let was = from.value;
    from.onchange = async () => {
      if (from.value !== "f") { was = from.value; return; }
      try {
        const got = await api("POST", "/api/folder");
        if (!got.folder) { from.value = was; return; }
        folder = got.folder;
        from.lastChild.textContent = home(folder);
        was = "f";
      } catch (error) { from.value = was; why(error.message); }
    };
    const looks = field("If the large model does it, it can look", from, "It sees one or the other, so nothing of yours can be sent anywhere.");
    const kinds = () => { looks.hidden = kind.value === "remind"; };
    kind.onchange = kinds;
    kinds();
    if (job && job.kind !== "ask") looks.hidden = true;

    const problem = el("p", "w-failed");
    problem.setAttribute("role", "alert");
    problem.hidden = true;
    const why = (text) => { problem.textContent = text; problem.hidden = !text; };
    const next = node("button", "k-button", document.createTextNode("Continue"));
    const f = node("form", "p-form", job ? null : field("Do", kind), field("What", what), field("When", at, "Such as: in 20 minutes, tomorrow at 9, every 2 hours, or every friday at 16:00."), looks, problem,
      node("div", "w-buttons", button("Cancel", "outline", shut), next));
    f.onsubmit = async (e) => {
      e.preventDefault();
      why("");
      next.disabled = true;
      const chosen = from.value;
      const now = { what: what.value, when: at.value, kind: kind.value, from: chosen, folder };
      const send = { what: what.value, when: at.value };
      if (job) {
        send.id = job.id;
        // How Whittle says a date isn't always how it's typed, so only what's changed is sent.
        if (send.when.trim() === job.when.says) delete send.when;
        if (send.what.trim() === job.what) delete send.what;
      } else if (kind.value) send.kind = kind.value;
      if (!looks.hidden) {
        if (chosen.startsWith("p:")) {
          if (job) send.folder = projects.find((p) => p.id === chosen.slice(2)).folders[0]; else send.project = chosen.slice(2);
        } else if (chosen === "f") send.folder = folder; else if (job?.folder) send.folder = "";
      }
      try { agree(job, now, send, (await api("POST", "/api/jobs/preview", send)).does); } catch (error) { why(error.message); next.disabled = false; }
    };
    dialog(job ? "Change this job" : "New job", f);
    (job ? at : what).focus();
  }

  // What Whittle says it would do, to agree to.
  function agree(job, typed, send, does) {
    const yes = button(job ? "Change it" : "Set it", "", () => {
      yes.disabled = true;
      api("POST", "/api/jobs", send).then(
        async () => { shut(); await load(); note(job ? "Changed." : "Set."); },
        (error) => { form(job, typed); const p = $("w-ask").querySelector(".w-failed"); p.textContent = error.message; p.hidden = false; });
    });
    dialog(job ? "Change it to this?" : "Set this?", el("p", "w-says", does), node("div", "w-buttons", button("Back", "outline", () => form(job, typed)), yes));
    yes.focus();
  }

  // ---- Widgets ----

  function widgets() {
    const add = (label, which) => button(label, "outline", (e) => act(e.currentTarget, async () => {
      const made = await api("POST", "/api/jobs/widget", { which });
      location.href = `/p/${encodeURIComponent(made.panel)}`;
    }));
    return card("On a panel", node("div", "w-form", add("Add the list", "list"), add("Add a reminder box", "box")));
  }

  function draw() {
    const kept = document.activeElement?.closest?.("details")?.id;
    $("w-body").replaceChildren(node("div", "w-stack", jobs(), history(), widgets()));
    if (kept) $(kept)?.querySelector("summary").focus({ preventScroll: true });
  }

  // ---- Keeping up: often while one is running, now and then otherwise ----

  async function load() {
    const was = JSON.stringify(page);
    page = await api("GET", "/api/jobs");
    if (JSON.stringify(page) !== was) {
      draw();
      page.runs.filter((r) => opened.has(r.id)).forEach(open1);
    }
    again();
  }

  function again() {
    clearTimeout(timer);
    const busy = page?.runs.some((r) => r.state === "running") || Date.now() < hurry;
    timer = setTimeout(() => { if (document.hidden || $("w-ask").open) again(); else load().catch((error) => { note(error.message, "bad"); again(); }); }, busy ? 2000 : 20000);
  }

  $("j-new").onclick = () => form();
  document.addEventListener("visibilitychange", () => { if (!document.hidden && page) load().catch(() => again()); });
  act(null, async () => {
    await load();
    if (open === "new") form(); else if (open) reveal(open);
  });
})();
