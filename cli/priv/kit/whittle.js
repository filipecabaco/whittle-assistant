// Looking after Whittle: its health, models, settings and what it missed.
// Everything from Whittle goes on the page as text, never HTML. A change is
// shown first (what it does, and the command), and runs only on a yes.
(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);
  const { el } = WhittleKit;
  const { key } = JSON.parse($("kit-data").textContent).whittle;
  // The parts this page has: Whittle's, or the settings.
  const TABS = [...document.querySelectorAll(".w-tabs [data-tab]")].map((b) => b.dataset.tab);
  let tab = TABS[0];
  let turn = 0;
  // What's typed stays while a section is read again.
  const typed = { models: "", memory: "" };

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

  // ---- Small pieces ----

  const node = (tag, cls, ...children) => {
    const n = el(tag, cls);
    n.append(...children.filter((c) => c != null && c !== false));
    return n;
  };
  const text = (tag, cls, value) => el(tag, cls, value);
  const badge = (label, tone) => el("span", `k-badge ${tone || "secondary"}`, label);
  const button = (label, cls, onclick, name) => {
    const b = el("button", `k-button ${cls || ""}`, label);
    b.type = "button";
    b.onclick = onclick;
    if (name) b.setAttribute("aria-label", name);
    return b;
  };
  const command = (line) => el("code", "w-command", line);
  const card = (title, ...children) => node("section", "k-card", title && text("h2", "k-card-title", title), ...children);
  const row = (main, ...side) => node("li", "w-row", main, side.length ? node("div", "w-side", ...side) : null);
  const list = (rows, empty) => (rows.length ? node("ul", "w-list", ...rows) : text("p", "w-muted", empty));
  const bad = (part) => (part && part.error ? node("div", "k-alert warning", text("p", "", part.error)) : null);
  const took = (ms) => (ms == null ? "" : ms < 1000 ? `${ms} ms` : ms < 60000 ? `${(ms / 1000).toFixed(1)} s` : `${Math.round(ms / 60000)} min`);
  const when = (seconds) => new Date(seconds * 1000).toLocaleString([], { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
  const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;

  function note(message, tone) {
    const n = $("w-note");
    n.hidden = !message;
    n.className = `w-note ${tone || ""}`;
    n.textContent = message || "";
  }

  // ---- Agreeing to a change ----

  // Shows what `action` would do, and runs it on a yes.
  async function ask(action, from) {
    if (from) from.disabled = true;
    note("");
    let plan;
    try {
      plan = await api("POST", "/api/whittle/preview", action);
    } catch (error) {
      note(error.message, "bad");
      return;
    } finally {
      if (from) from.disabled = false;
    }
    const dialog = $("w-ask");
    const title = text("h2", "w-dialog-title", plan.title);
    title.id = "w-ask-title";
    const cancel = button(plan.terminal ? "Close" : "Cancel", "outline", () => dialog.close());
    const yes = !plan.terminal && button("Yes", plan.danger ? "destructive" : "", async () => {
      yes.disabled = cancel.disabled = true;
      yes.textContent = "Working…";
      try {
        const done = await api("POST", "/api/whittle/do", { ...action, agree: plan.agree, yes: true });
        dialog.close();
        await show(tab);
        note(done.said || "Done.");
      } catch (error) {
        dialog.close();
        note(error.message, "bad");
      }
    });
    dialog.replaceChildren(title, text("p", "w-says", plan.says), command(plan.command), node("div", "w-buttons", cancel, yes));
    dialog.showModal();
    cancel.focus();
  }

  // ---- Overview ----

  function overview({ check, stats, large, sessions }) {
    const out = [];
    if (check.error) out.push(bad(check));
    else {
      const items = check.sections.flatMap((s) => s.items);
      const todo = items.filter((i) => !i.ok);
      out.push(card(
        todo.length ? `${plural(todo.length, "thing")} to look at` : "Everything is ready",
        list(todo.map((i) => row(node("div", "", text("strong", "", i.name), text("p", "w-muted", i.detail), i.next && command(i.next)))), "Nothing needs doing."),
        node("details", "", text("summary", "", `Every check, Whittle ${check.version}`), ...check.sections.map((s) =>
          node("div", "w-section", text("h3", "w-h3", s.title), list(s.items.map((i) =>
            row(node("div", "", text("strong", "", i.name), text("p", "w-muted", i.detail)), badge(i.ok ? "Ready" : "Not yet", i.ok ? "t-success" : "t-warning"))), "Nothing.")))),
      ));
      out.push(card("Loaded now",
        list(check.loaded.map((m) => row(
          node("div", "", text("strong", "", m.name || `port ${m.port}`), text("p", "w-muted", `Port ${m.port}, stops after ${Math.ceil((m.left ?? m.idle) / 60)} more unused minutes`)))), "No model server is loaded."),
        check.loaded.length ? button("Unload all", "outline", (e) => ask({ do: "stop" }, e.target)) : null));
    }

    if (large.error) out.push(bad(large));
    else out.push(card("Large models", list(large.models.map((m) =>
      row(node("div", "", text("strong", "", m.name), text("p", "w-muted", m.what)), m.default ? badge("Default", "") : null, badge(`effort ${m.level}`, "outline"))), "No large model is added.")));

    if (stats.error) out.push(bad(stats));
    else {
      const stat = (label, value, hint) => node("div", "k-stat", text("p", "k-stat-label", label), text("p", "k-stat-value", value), hint && text("p", "k-stat-hint", hint));
      const sizes = stats.sizes || {};
      out.push(node("div", "w-stats",
        stat("Requests", stats.total, `last ${stats.days} days`),
        stat("Answered small", `${Math.round((sizes.small_share || 0) * 100)}%`, `${sizes.small || 0} small, ${sizes.large || 0} large`),
        stat("Typical time", took(stats.median_ms) || "-", stats.p90_ms ? `9 in 10 within ${took(stats.p90_ms)}` : ""),
        stat("Failed", sizes.failed || 0, stats.recording === false ? "stats are off" : "")));
      const stages = stats.stages || [];
      const all = stages.reduce((n, s) => n + s.ms, 0) || 1;
      if (stages.length) out.push(card("Where time goes", list(stages.map((s) => row(
        node("div", "", text("strong", "", s.stage), text("p", "w-muted", `${plural(s.requests, "request")}, typically ${took(s.median_ms)}`)),
        badge(`${Math.round((s.ms / all) * 100)}%`, "outline"), text("span", "w-muted", took(s.ms)))), "")));
      out.push(sessions.error ? bad(sessions) : card("Sessions, and where each one's time went",
        list(sessions.slice(0, 20).map((s) => session(s.title || "(not kept)", did(s), s.ms, s.request)), "Nothing yet. Each chat, and each run of requests from one terminal, is one.")));
      out.push(card("Latest requests, and how each was routed", list((stats.recent || []).map(request), "Nothing yet.")));
    }
    return out;
  }

  // ---- A session: each request's steps, drawn against its time ----

  const did = (s) => [when(s.last_at), s.client || s.via, s.times > 1 ? `asked ${s.times} times, this is the latest` : plural(s.asked, "request"), s.calls && plural(s.calls, "model call"), s.tools && plural(s.tools, "tool call"),
    s.agents && plural(s.agents, "agent"), s.failed && `${s.failed} failed or missed`].filter(Boolean).join(" · ");

  // One session in a list. Its steps are read when it's opened.
  function session(title, facts, ms, ref, open) {
    const body = node("div", "w-times");
    const d = node("details", "", node("summary", "w-request", text("span", "w-text", title), node("span", "w-side", ms == null ? null : text("span", "w-muted", took(ms)))),
      facts && text("p", "w-muted", facts), body);
    d.ontoggle = async () => {
      if (!d.open || body.dataset.read) return;
      body.dataset.read = "yes";
      body.replaceChildren(text("p", "w-muted", "Reading it…"));
      try {
        const { session: s } = await api("GET", `/api/whittle/session?q=${encodeURIComponent(ref)}`);
        body.replaceChildren(...(s.error ? [unkept(s)] : timelines(s)));
      } catch (error) {
        delete body.dataset.read;
        body.replaceChildren(bad({ error: error.message }));
      }
    };
    d.open = !!open;
    return node("li", "w-row", d);
  }

  const unkept = (s) => (/no session like that/.test(s.error)
    ? text("p", "w-muted", "Whittle has nothing on this one. Its stats may have been off, or it's older than what's kept.")
    : bad(s));

  const count = (n) => (n < 1000 ? String(n) : `${(n / 1000).toFixed(n < 10000 ? 1 : 0)}k`);

  // What each kind of step is drawn as, and called in the key.
  const DRAWN = { tool: "tool", you: "you", agent: "agent", agents: "agent" };
  const KEY = [["wait", "Waiting for a model's first words"], ["model", "A model working"], ["tool", "A tool"], ["you", "Waiting for you"], ["agent", "An agent, start to end"]];

  function timelines(s) {
    const used = new Set();
    const drawn = s.requests.map((r) => timeline(r, used, s.requests.length > 1));
    const tokens = s.tokens_in || s.tokens_out ? `${count(s.tokens_in || 0)} tokens read, ${count(s.tokens_out || 0)} written` : null;
    const key = node("ul", "w-key", ...KEY.filter(([k]) => used.has(k)).map(([k, says]) => node("li", "", el("span", `w-bar w-is-${k}`), document.createTextNode(says))));
    return [tokens && text("p", "w-muted", tokens), used.size ? key : null, ...drawn].filter(Boolean);
  }

  function timeline(r, used, several) {
    const all = Math.max(r.ms || 0, 1);
    const parents = new Map(r.rows.map((x) => [x.n, x]));
    const folded = new Set(r.rows.filter((x) => x.kind === "agent" && r.rows.some((y) => y.parent === x.n)).map((x) => x.n));
    const lanes = r.rows.map((x) => lane(x, r, all, used, folded, () => fold()));
    // A step shows when nothing it's part of is folded.
    const fold = () => lanes.forEach(({ li, x }) => {
      let up = parents.get(x.parent);
      while (up && !folded.has(up.n)) up = parents.get(up.parent);
      li.hidden = !!up;
    });
    fold();
    return node("section", "w-time",
      several && node("p", "w-asked", text("strong", "", r.text || "(not kept)"), text("span", "w-muted", `${r.outcome} · ${took(r.ms)}`)),
      r.rows.length && r.placed ? node("div", "w-lane w-axis", el("span"), node("span", "w-ticks", ...[0, 0.5, 1].map((p) => text("span", "", p ? took(Math.round(all * p)) : "0"))), el("span")) : null,
      r.rows.length ? node("ul", "w-lanes", ...lanes.map((l) => l.li)) : text("p", "w-muted", "No steps were kept for this one."),
      r.rows.length && !r.placed ? text("p", "w-muted", "When each step started wasn't kept then, so they're in order, without a place in time.") : null,
      r.rows.length && r.rest_ms >= 1000 ? text("p", "w-muted", `${took(r.rest_ms)} was in none of these steps.`) : null,
      r.hints.length ? node("ul", "w-hints", ...r.hints.map((h) => text("li", "", h.says))) : null);
  }

  function lane(x, r, all, used, folded, redraw) {
    const kind = DRAWN[x.kind] || "model";
    const facts = [
      x.model && x.model !== x.label && x.model,
      x.effort && x.effort !== "none" && `${x.effort} effort`,
      x.tokens_in != null && `${count(x.tokens_in)} read${x.tokens_cached ? `, ${count(x.tokens_cached)} of it already read` : ""}`,
      x.tokens_out != null && `${count(x.tokens_out)} written`,
      x.calls && plural(x.calls, "model call"),
      x.tools && plural(x.tools, "tool call"),
      x.last && "last to finish",
      x.error || (x.outcome === "failed" && "failed"),
    ].filter(Boolean).join(" · ");

    let name = text("span", "w-name", x.label);
    if (folded.has(x.n)) {
      name = button(x.label, "ghost w-name w-fold", () => {
        if (!folded.delete(x.n)) folded.add(x.n);
        name.setAttribute("aria-expanded", String(!folded.has(x.n)));
        redraw();
      });
      name.setAttribute("aria-expanded", "false");
    }
    const what = node("div", "w-what", name, facts && text("p", `w-muted${x.error || x.outcome === "failed" ? " w-failed" : ""}`, facts));
    what.style.paddingInlineStart = `${x.depth * 14}px`;

    const track = el("span", "w-track");
    track.setAttribute("aria-hidden", "true");
    const says = [];
    if (r.placed && x.start_ms != null) {
      const part = (from, ms, as) => {
        if (ms <= 0) return;
        used.add(as);
        const bar = el("span", `w-bar w-is-${as}`);
        const left = Math.min(Math.max(from / all, 0), 1);
        bar.style.left = `${left * 100}%`;
        bar.style.width = `${Math.min(ms / all, 1 - left) * 100}%`;
        track.append(bar);
      };
      const wait = kind === "model" ? Math.min(x.wait_ms || 0, x.ms) : 0;
      part(x.start_ms, wait, "wait");
      part(x.start_ms + wait, x.ms - wait, kind);
      says.push(`Started at ${took(x.start_ms)}`);
      if (wait) says.push(`first words after ${took(wait)}`);
      track.title = `${x.label}: ${[...says, `took ${took(x.ms)}`].join(", ")}`;
    }
    const li = node("li", "w-lane", what, track, node("span", "w-took", document.createTextNode(took(x.ms)), says.length ? text("span", "a-hidden", `. ${says.join(", ")}.`) : null));
    return { li, x };
  }

  // What a link from the chat asks for: one session (#session=ID), or a chat's (#chat=ID).
  async function linked([what, id]) {
    if (what === "session") {
      const { session: s } = await api("GET", `/api/whittle/session?q=${encodeURIComponent(id)}`);
      if (s.error) return [unkept(s)];
      return [card(s.title || "Where the time went", node("div", "w-panel", text("p", "w-muted", `${did(s)} · ${took(s.ms)}`), ...timelines(s)))];
    }
    const { turns } = await api("GET", `/api/chat?limit=200&chat=${encodeURIComponent(id)}`);
    // A chat goes on in the same session, so each is here once, by what was asked first.
    const seen = new Set();
    const first = (ref) => ref && !seen.has(ref) && seen.add(ref);
    const asked = turns.flatMap((t, i) => (first(t.reply?.session) ? [{ said: turns[i - 1]?.who === "you" && turns[i - 1].reply, at: t.at, ref: t.reply.session }] : [])).reverse();
    return [card("Where the time went in this chat, the latest first",
      list(asked.map((a, i) => session(a.said || "About a file", new Date(a.at).toLocaleString([], { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" }), null, a.ref, i === 0)),
        "Nothing to show. Only the large model's answers are here, from when the assistant started keeping which session each was."))];
  }

  const link = () => /^#(session|chat)=(.+)$/.exec(location.hash)?.slice(1);

  // Steps that are only time spent, said as what was being done.
  const TIMED = {
    decide: () => "Deciding",
    think: () => "Medium model thinking",
    load: (m) => `${m} loading`,
    large_wait: (m) => `${m}, to its first words`,
    large_answer: (m) => `${m} answering`,
    large: (m) => `${m} answering`,
  };

  function request(r) {
    const outcome = badge(r.outcome, r.outcome === "failed" || r.outcome === "missed" ? "t-danger" : "t-muted");
    const head = node("summary", "w-request", node("span", "w-text", document.createTextNode(r.text || "(not kept)")),
      node("span", "w-side", badge(r.model || "no model", "outline"), outcome, text("span", "w-muted", took(r.ms))));
    const facts = [when(r.at), r.client || r.via, r.size && `${r.size} model`, r.source && r.source !== "none" && `chosen by ${r.source}`, r.why].filter(Boolean).join(" · ");
    const steps = (r.steps || []).map((s) => {
      const timed = TIMED[s.kind];
      return row(
        node("div", "", text("strong", "", `${s.n}. ${timed ? timed(s.model) : s.model}`), text("p", "w-muted", [!timed && s.kind, s.size, s.error].filter(Boolean).join(" · "))),
        s.outcome ? badge(s.outcome, "t-muted") : null, s.checked ? badge("checked", "t-success") : null, text("span", "w-muted", took(s.ms)));
    });
    return node("li", "w-row", node("details", "", head, text("p", "w-muted", facts), steps.length ? node("ul", "w-list", ...steps) : null));
  }

  // ---- Models ----

  function models({ models }) {
    if (models.error) return [bad(models)];
    const filter = el("input", "k-input");
    filter.type = "search";
    filter.placeholder = "Find a model";
    filter.value = typed.models;
    filter.setAttribute("aria-label", "Find a model");
    const found = el("div", "w-stack");
    const draw = () => {
      const q = (typed.models = filter.value).trim().toLowerCase();
      const shown = models.filter((m) => !q || `${m.name} ${m.about}`.toLowerCase().includes(q));
      const groups = Map.groupBy(shown, (m) => m.group || (m.draft ? "Being built" : "Other"));
      found.replaceChildren(...[...groups].map(([group, rows]) => card(group, list(rows.map(model), ""))), ...(shown.length ? [] : [text("p", "w-muted", "No model matches.")]));
    };
    filter.oninput = draw;
    draw();

    const shared = el("div", "w-stack");
    const search = el("input", "k-input");
    search.type = "search";
    search.placeholder = "Search the shared models";
    search.setAttribute("aria-label", "Search the shared models");
    const form = node("form", "w-form", search, node("button", "k-button outline", document.createTextNode("Show shared models")));
    form.onsubmit = async (e) => {
      e.preventDefault();
      shared.replaceChildren(text("p", "w-muted", "Reading the shared models…"));
      try {
        const { shared: got } = await api("GET", `/api/whittle/shared?q=${encodeURIComponent(search.value)}`);
        shared.replaceChildren(bad(got) || list(got.filter((m) => !m.added).map((m) => row(
          node("div", "", text("strong", "", m.name), text("p", "w-muted", `${m.about} By ${m.author}.`)),
          m.readable ? button("Add", "outline", (e) => ask({ do: "add", name: m.name }, e.target), `Add ${m.name}`) : badge("needs a newer Whittle", "t-warning"))),
          "Nothing more to add."));
      } catch (error) {
        note(error.message, "bad");
        shared.replaceChildren();
      }
    };
    return [filter, found, card("Add a model", text("p", "w-muted", "Models others shared. You see what one does before it's added."), form, shared)];
  }

  const ACCESS = { none: "", online: "goes online", program: "uses a program's login", account: "uses an account" };

  function model(m) {
    const facts = [
      m.needs && (m.needs === "none" ? "no model" : `${m.needs} model`),
      m.kind, m.score && `${m.score} right`,
      m.adapter && (m.adapter === "none" ? "reader untrained" : `reader ${m.adapter}`),
      ACCESS[m.access] ?? m.access,
    ].filter(Boolean);
    return row(node("div", "", text("strong", "", m.name), text("p", "", m.about || ""), text("p", "w-muted", facts.join(" · "))),
      m.removable === false ? null : button("Remove", "ghost", (e) => ask({ do: "remove", name: m.name }, e.target), `Remove ${m.name}`));
  }

  // ---- Large models ----

  const select = (label, options, current, onpick) => {
    const s = el("select", "k-select");
    s.setAttribute("aria-label", label);
    options.forEach(([name, value]) => {
      const o = el("option", "", name);
      o.value = value;
      o.selected = value === current;
      s.append(o);
    });
    s.onchange = () => { const value = s.value; s.value = current ?? ""; onpick(value, s); };
    return s;
  };

  function large({ large }) {
    if (large.error) return [bad(large)];
    const models = large.models.map((m) => {
      const levels = m.levels ? ["default", ...m.levels] : ["default", ...large.efforts];
      const effort = select(`${m.name}'s effort`, levels.map((l) => [l === "default" ? "its default" : l, l]), m.set ? m.level : "default",
        (value) => ask({ do: "large_effort", name: m.name, value }));
      return row(node("div", "", text("strong", "", m.name), text("p", "w-muted", m.what), text("p", "w-muted", `Thinks first: ${m.level}${m.set ? ", set by you" : ""}`)),
        m.default ? badge("Default", "") : button("Make default", "outline", (e) => ask({ do: "large_default", value: m.name }, e.target)),
        effort);
    });
    return [
      card("Here", list(models, "No large model is added.")),
      card("Add one", text("p", "w-muted", "These are big downloads, so they run in a terminal, where you see how far they are."),
        list(large.recipes.map((r) => row(node("div", "", text("p", "", r.about), command(`whittle large add ${r.name}`)))), "No more to add."),
        text("p", "w-muted", "To remove one: whittle large remove NAME")),
    ];
  }

  // ---- Settings ----

  // The settings the page changes, and the action for each.
  const ACTIONS = { auto: "auto", orchestrator: "orchestrator", serve_specialists: "specialists", stats: "stats", stats_keep: "stats_keep", engine_idle: "engine_idle", large_default: "large_default", large_effort: "large_effort", websearch: "websearch" };

  function settings({ settings }) {
    if (settings.error) return [bad(settings)];
    if (!settings.rows) return [bad({ error: "This needs a newer Whittle. Update it: curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh" })];
    // A control says what's set. Without one, the value and the command that changes it do.
    const rows = settings.rows.map((s) => {
      const fixed = !ACTIONS[s.key] || s.kind === "fixed";
      return row(
        node("div", "", text("strong", "", s.name), (fixed || s.key === "websearch") && text("p", "w-value", s.value), text("p", "w-muted", s.about), fixed && command(s.command)),
        control(s, settings));
    });
    return [card("Appearance", list([appearance()], "")), card("Whittle", list(rows, "No settings."))];
  }

  // How the assistant looks. It's this page's own, so nothing is asked first.
  function appearance() {
    const pick = select("Theme", [["System", "system"], ["Light", "light"], ["Dark", "dark"]], WhittleKit.theme.get(), (value, s) => {
      WhittleKit.theme.set(value);
      s.value = value;
    });
    return row(node("div", "", text("strong", "", "Theme"), text("p", "w-muted", "System follows the Mac's light or dark appearance.")), pick);
  }

  function control(s, settings) {
    const action = ACTIONS[s.key];
    if (!action || s.kind === "fixed") return badge("in a terminal", "outline");
    if (s.kind === "toggle") {
      // It moves once the change is agreed to and made: the section is drawn again then.
      const sw = button("", "k-switch", (e) => ask({ do: action, on: !s.on }, e.currentTarget), s.name);
      sw.className = "k-switch";
      sw.setAttribute("role", "switch");
      sw.setAttribute("aria-checked", String(!!s.on));
      return sw;
    }
    const extra = s.key === "large_effort" ? { name: settings.large.default } : {};
    const send = (value) => ask({ do: action, value, ...extra });
    if (s.key === "websearch") {
      const url = el("input", "k-input");
      url.type = "url";
      url.placeholder = "SearXNG address";
      url.setAttribute("aria-label", "Your SearXNG's address");
      const form = node("form", "w-form", url, node("button", "k-button outline", document.createTextNode("Use it")));
      form.onsubmit = (e) => { e.preventDefault(); if (url.value) send(url.value); };
      return node("div", "w-stack", s.current === "url" ? button("Use Parallel", "outline", () => send("parallel")) : null, form);
    }
    const options = s.options.map((o) => [o.label, o.value]);
    // What's set may be a typed number that isn't one of the choices.
    if (s.current && !options.some(([, v]) => v === s.current)) options.unshift([s.value, s.current]);
    return select(s.name, options, s.current, send);
  }

  // ---- Missed requests and learned rules ----

  function missed({ retro, rules }) {
    const out = [];
    if (retro.error) out.push(bad(retro));
    else out.push(card("Requests no model was right for",
      list(retro.missed.map((group) => {
        const ids = group.map((m) => m.id);
        return row(node("div", "", ...group.slice(0, 5).map((m) => text("p", "", m.count > 1 ? `${m.request} (${m.count} times)` : m.request)),
          group.length > 5 ? text("p", "w-muted", `and ${group.length - 5} more`) : null,
          command(`whittle retro teach NAME ${ids.join(" ")}`)),
          button("Forget", "ghost", (e) => ask({ do: "forget_missed", ids }, e.target)));
      }), "Nothing was missed."),
      text("p", "w-muted", "Teaching a model these, or making one for them, is done in a terminal: whittle retro")));
    if (rules.error) out.push(bad(rules));
    else out.push(card("Learned rules",
      list(rules.rules.map((r) => row(node("div", "", text("strong", "", r.model), text("p", "w-muted", r.said || plural(r.count, "rule"))),
        button("Forget", "ghost", (e) => ask({ do: "remove_rules", name: r.model }, e.target), `Forget ${r.model}'s rules`))), "No learned rules."),
      node("p", "w-muted", document.createTextNode("To have a model on this Mac propose some: "), command("whittle rules learn"))));
    return out;
  }

  // ---- Memory ----

  // Which effort and kind are picked, and how much of the list is drawn.
  const only = { effort: null, kind: null, shown: 50 };

  function memory({ memory }) {
    const search = el("input", "k-input");
    search.type = "search";
    search.placeholder = "Search what agents remember";
    search.setAttribute("aria-label", "Search what agents remember");
    search.value = typed.memory;
    const form = node("form", "w-form", search, node("button", "k-button outline", document.createTextNode("Search")));
    form.onsubmit = (e) => { e.preventDefault(); typed.memory = search.value.trim(); only.shown = 50; show("memory"); };
    if (memory.error) return [form, bad(memory)];

    const all = memory.memories;
    if (!all.length) return [form, text("p", "w-muted", typed.memory ? "Nothing matches." : "Nothing is kept yet. Agents on this Mac save decisions, progress and facts here.")];
    const body = node("div", "w-stack");
    const byId = new Map(all.map((m) => [m.id, m]));
    const first = (t) => String(t).split("\n")[0];
    const count = (values) => {
      const n = new Map();
      values.forEach((v) => n.set(v, (n.get(v) || 0) + 1));
      return [...n].sort((a, b) => b[1] - a[1] || String(a[0]).localeCompare(String(b[0])));
    };

    // Each filter says how many it would show, and pressing it again shows all.
    const chips = (label, key, counted) => {
      const group = node("div", "w-chips", ...counted.map(([value, n]) => {
        const chip = button(`${value} ${n}`, "outline w-chip", () => { only[key] = only[key] === value ? null : value; only.shown = 50; draw(); });
        if (only[key] === value) chip.setAttribute("aria-current", "true");
        return chip;
      }));
      group.setAttribute("role", "group");
      group.setAttribute("aria-label", label);
      return group;
    };

    const one = (m) => {
      const before = byId.get(m.link);
      const item = row(
        node("div", "", text("p", "", m.text),
          text("p", "w-muted", [m.kind, (m.efforts || []).join(", "), m.source, `#${m.id}`].filter(Boolean).join(" · ")),
          before ? text("p", "w-muted w-link", `Follows on from #${before.id}: ${first(before.text)}`) : null),
        button("Forget", "ghost", (e) => ask({ do: "forget_memory", id: m.id }, e.target), `Forget memory ${m.id}`));
      item.id = `memory-${m.id}`;
      return item;
    };

    function draw() {
      const efforts = count(all.flatMap((m) => m.efforts || []));
      if (only.effort && !efforts.some(([e]) => e === only.effort)) only.effort = null;
      const shown = all.filter((m) => (!only.effort || (m.efforts || []).includes(only.effort)) && (!only.kind || m.kind === only.kind));
      const days = new Map();
      shown.slice(0, only.shown).forEach((m) => {
        const day = String(m.updated || "").slice(0, 10);
        days.set(day, [...(days.get(day) || []), m]);
      });
      const more = shown.length > only.shown ? button(`Show more (${shown.length - only.shown})`, "outline", () => { only.shown += 50; draw(); }) : null;
      body.replaceChildren(...[
        efforts.length ? chips("Effort", "effort", efforts) : null,
        chips("Kind", "kind", count(all.map((m) => m.kind))),
        // Search results come best first, so they aren't grouped by day.
        ...(typed.memory
          ? [card("Found", list(shown.slice(0, only.shown).map(one), "Nothing matches both."))]
          : [...days].map(([day, ms]) => card(day, list(ms.map(one), "")))),
        more,
      ].filter(Boolean));
    }

    draw();
    return [form, body];
  }

  // ---- The tabs ----

  // ---- Commands: what the large model may run without asking ----

  function commands({ allowed }) {
    const entry = el("input", "k-input");
    entry.placeholder = "gh pr list";
    entry.setAttribute("aria-label", "A command to allow");
    const form = node("form", "w-form", entry, node("button", "k-button outline", document.createTextNode("Allow")));
    const change = async (method, value) => {
      try { await api(method, "/api/allowed", { entry: value }); } catch (error) { note(error.message); return; }
      show("commands");
    };
    form.onsubmit = (e) => { e.preventDefault(); if (entry.value.trim()) change("POST", entry.value); };
    // Whether it asks at all, above what it needn't ask about.
    const auto = node("div", "");
    api("GET", "/api/whittle/settings").then(({ settings }) => {
      const s = settings?.rows?.find((r) => r.key === "auto");
      if (s) auto.append(card("Auto mode", list([row(node("div", "", text("strong", "", s.on ? "On" : "Off"), text("p", "w-muted", s.about)), control(s, settings))], "")));
    }).catch(() => {});
    return [
      auto,
      text("p", "w-muted", "With auto mode off, the large model asks in the chat before it changes anything or goes online. What's here it does without asking, either way. An entry also allows more words after it (gh pr list --limit 5), unless the command could run a second one or, in auto mode, lose something. A shell, an interpreter or git can do a lot more than it looks: allow the exact command."),
      form,
      card("Allowed", list(allowed.map((a) => row(node("div", "", command(a)), button("Remove", "ghost", () => change("DELETE", a), `Remove ${a}`))), "Nothing yet.")),
    ];
  }

  // ---- Tokens: what commands may use, by name ----

  const said = (t) => [t.programs.length && `given to ${t.programs.join(", ")}`, t.sites.length && `sent to ${t.sites.join(", ")}`, t.servers?.length && `given to the MCP server ${t.servers.join(", ")}`]
    .filter(Boolean).join(", ").replace(/^./, (c) => c.toUpperCase());

  function tokens({ tokens }) {
    if (tokens.error) return [bad(tokens)];
    return [
      text("p", "w-muted", "Save a token once and the large model's commands can use it by name. It stays in your Keychain: no model sees it, and it's hidden in what a command prints and in what's remembered. For anything but what you name, Whittle asks first."),
      card("Tokens", list(tokens.map((t) => row(
        node("div", "", text("strong", "", t.name), text("p", "w-muted", t.locked ? "The Keychain won't give it. Is it locked?" : said(t))),
        t.locked ? null : button("Change…", "outline", () => tokenForm(t), `Change ${t.name}`),
        button("Remove", "ghost", (e) => ask({ do: "remove_token", name: t.name }, e.target), `Remove ${t.name}`))), "Nothing yet. Never paste a token in the chat: a chat is kept."),
        button("Add a token…", "outline", () => tokenForm())),
    ];
  }

  // ---- MCP servers: tools of others for the large model ----

  function servers({ servers, claude }) {
    if (servers.error) return [bad(servers)];
    const act = (what, s, label, tone) => button(label, tone || "outline", (e) => ask({ do: `${what}_server`, name: s.name }, e.target), `${label.replace("…", "")} ${s.name}`);
    const name = el("input", "k-input"), what = el("input", "k-input");
    Object.assign(name, { placeholder: "docs", spellcheck: false, autocomplete: "off" });
    Object.assign(what, { placeholder: "https://example.com/mcp or npx -y some-server", spellcheck: false, autocomplete: "off" });
    name.setAttribute("autocapitalize", "off");
    what.setAttribute("autocapitalize", "off");
    const field = (label, i) => node("label", "p-field", text("span", "w-muted", label), i);
    const form = node("form", "p-form", field("Name", name), field("Its address, or the command that runs it", what), node("div", "w-buttons", node("button", "k-button outline", document.createTextNode("Add…"))));
    form.onsubmit = (e) => { e.preventDefault(); ask({ do: "add_server", name: name.value.trim(), what: what.value.trim() }, form.querySelector("button")); };
    const theirs = claude.error ? null : claude;
    return [
      text("p", "w-muted", "An MCP server gives the large model more tools, such as an issue tracker's or a browser's. New chats here, and every app that uses Whittle, have those you add. A server that's a program runs on this Mac, as you. A tool that doesn't say it only reads asks first, or only when it could lose something in auto mode."),
      card("Yours", list(servers.map((s) => row(
        node("div", "", text("strong", "", s.name), s.in ? text("p", "w-muted", s.in === "signed in" ? "Signed in" : `Gets in ${s.in}`) : null, node("p", "", command(s.shown))),
        act("test", s, "Test", "ghost"),
        !s.url || s.secrets?.length ? null : s.in ? act("logout", s, "Sign out", "ghost") : act("login", s, "Sign in…"),
        act("remove", s, "Remove", "ghost"))), "None yet.")),
      theirs?.length ? card("In Claude Code", text("p", "w-muted", "Those you have there for all your projects. Nothing that may be a key is copied."), list(theirs.map((s) => row(
        node("div", "", text("strong", "", s.name), s.why ? text("p", "w-muted", s.why) : node("p", "", command(s.shown)), s.needs?.length ? text("p", "w-muted", `It has ${s.needs.join(", ")} there. If it needs that, save it in Tokens.`) : null),
        s.why ? null : act("import", s, "Add…"))), "")) : null,
      claude.error ? bad(claude) : null,
      card("Add one", form),
    ].filter(Boolean);
  }

  function tokenForm(had) {
    const dialog = $("w-ask");
    const title = text("h2", "w-dialog-title", had ? `Change ${had.name}` : "Add a token");
    title.id = "w-ask-title";
    const input = (value, placeholder, type = "text") => {
      const i = el("input", "k-input");
      Object.assign(i, { type, value: value || "", placeholder: placeholder || "", spellcheck: false, autocomplete: "off" });
      i.setAttribute("autocapitalize", "off");
      return i;
    };
    const field = (label, i, help) => node("label", "p-field", text("span", "w-muted", label), i, help && text("span", "w-muted", help));
    const name = input("", "GITHUB_TOKEN");
    // Programs look for it in capitals, so it's typed that way.
    name.oninput = () => { const at = name.selectionStart; name.value = name.value.toUpperCase().replace(/[\s-]/g, "_"); name.setSelectionRange(at, at); };
    const value = input("", had ? "Leave empty to keep the one there" : "", "password");
    // So a password manager doesn't offer to keep it, or fill one in.
    value.autocomplete = "new-password";
    const programs = input(had?.programs.join(" "), "gh");
    const sites = input(had?.sites.join(" "), "api.github.com");
    const servers = input(had?.servers?.join(" "), "docs");
    const header = input("", "Authorization");
    const problem = text("p", "w-failed", "");
    problem.setAttribute("role", "alert");
    problem.hidden = true;
    const shut = () => { value.value = ""; dialog.close(); };
    const cancel = button("Cancel", "outline", shut);
    const save = node("button", "k-button", document.createTextNode("Save"));
    const form = node("form", "p-form",
      had ? null : field("Name", name, "The name its program looks for."),
      field(had ? "New token" : "Token", value),
      field("Programs it can be given to", programs, "As you'd type them, with spaces between."),
      field("Sites it can be sent to", sites),
      field("MCP servers that have it", servers, "By name, from MCP servers. One that's a program can do what it likes with it."),
      had ? null : node("details", "", text("summary", "", "The site wants another header"), field("Header", header, "Without one, it's sent as Authorization: Bearer.")),
      problem, node("div", "w-buttons", cancel, save));
    form.onsubmit = async (e) => {
      e.preventDefault();
      problem.hidden = true;
      if (!had && !value.value) { problem.textContent = "Paste the token."; problem.hidden = false; value.focus(); return; }
      save.disabled = cancel.disabled = true;
      try {
        const done = await api("POST", "/api/tokens", { name: had?.name || name.value, value: value.value, programs: programs.value, sites: sites.value, servers: servers.value, header: header.value });
        shut();
        await show("tokens");
        note(done.said || "Saved.");
      } catch (error) {
        problem.textContent = error.message;
        problem.hidden = false;
      } finally {
        save.disabled = cancel.disabled = false;
      }
    };
    dialog.addEventListener("close", () => { value.value = ""; }, { once: true });
    dialog.replaceChildren(title, form);
    dialog.showModal();
    (had ? programs : name).focus();
  }

  const DRAW = { overview, models, large, settings, missed, memory, commands, tokens, servers };

  async function show(to) {
    const mine = ++turn;
    tab = to;
    document.querySelectorAll("[data-tab]").forEach((b) => {
      if (b.closest(".w-tabs")) b.setAttribute("aria-selected", String(b.dataset.tab === tab));
    });
    const at = tab === "overview" && link();
    const body = $("w-body");
    body.setAttribute("aria-labelledby", `tab-${tab}`);
    body.replaceChildren(node("div", "k-skeleton", el("span"), el("span"), el("span")));
    let drawn;
    try {
      const q = tab === "memory" && typed.memory ? `?q=${encodeURIComponent(typed.memory)}` : "";
      drawn = at ? await linked([at[0], decodeURIComponent(at[1])]) : DRAW[tab](await api("GET", tab === "commands" ? "/api/allowed" : `/api/whittle/${tab}${q}`));
    } catch (error) {
      drawn = [bad({ error: error.message })];
    }
    // A slower section asked for earlier doesn't draw over the one now shown.
    if (mine === turn) body.replaceChildren(node("div", "w-stack", ...drawn));
  }

  // Where an answer's or a chat's time went is part of Overview, which /whittle opens on.
  const from = () => (TABS.includes(location.hash.slice(1)) ? location.hash.slice(1) : link() || location.pathname === "/whittle" ? "overview" : TABS[0]);
  document.querySelectorAll(".w-tabs [data-tab]").forEach((b) => (b.onclick = () => { location.hash = b.dataset.tab; }));
  window.addEventListener("hashchange", () => { note(""); show(from()); });
  $("w-refresh").onclick = () => { note(""); show(tab); };
  show(from());
})();
