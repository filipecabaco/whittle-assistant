// whittle-assistant' kit: draws an app's tree of components, and runs it.
// Everything a tree or Whittle gives is put on the page as text, never as HTML.
(() => {
  "use strict";

  // ---- Theme: system, light or dark, kept in this browser. ----
  const html = document.documentElement;
  const onMac = html.classList.contains("mac");
  const inMacApp = onMac && html.classList.contains("in-app");
  const THEME_KEY = "whittle-assistant-theme";
  const theme = {
    get: () => localStorage.getItem(THEME_KEY) || "system",
    set(choice) {
      if (choice === "system") localStorage.removeItem(THEME_KEY);
      else localStorage.setItem(THEME_KEY, choice);
      theme.apply();
    },
    apply() {
      const choice = theme.get();
      if (choice === "system") document.documentElement.removeAttribute("data-theme");
      else document.documentElement.setAttribute("data-theme", choice);
      // The Mac app's window follows: its sidebar and its own menus are the system's.
      if (inMacApp) window.__TAURI_INTERNALS__?.invoke("plugin:window|set_theme", { value: choice === "system" ? null : choice })?.catch(() => {});
      document.querySelectorAll(".k-theme button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.choice === choice)));
    },
  };

  // ---- Small helpers ----
  const el = (tag, cls, text) => {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text != null) n.textContent = String(text);
    return n;
  };

  // rows[0].title is rows.0.title: models write it both ways.
  function get(ctx, path) {
    let v = ctx;
    for (const part of String(path).replace(/\[(\d+)\]/g, ".$1").split(".")) {
      if (v == null) return undefined;
      v = part === "length" && (Array.isArray(v) || typeof v === "string") ? v.length : v[part];
    }
    return v;
  }

  const ONLY = /^\{\{\s*([^{}]+?)\s*\}\}$/;
  const ANY = /\{\{\s*([^{}]+?)\s*\}\}/g;

  // "{{path}}" alone passes the value through; inside text, it's written in.
  // Text whose every value is missing is missing too, so "{{result.cpu}}%"
  // before the first answer shows as nothing yet, not a lone "%".
  function bind(value, ctx) {
    if (typeof value === "string") {
      const only = ONLY.exec(value);
      if (only) return get(ctx, only[1]);
      let found = 0, missing = 0;
      const text = value.replace(ANY, (_, p) => {
        const v = get(ctx, p);
        found++;
        if (v == null) { missing++; return ""; }
        return typeof v === "object" ? JSON.stringify(v) : String(v);
      });
      return found > 0 && missing === found ? null : text;
    }
    if (Array.isArray(value)) return value.map((v) => bind(v, ctx));
    if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, bind(v, ctx)]));
    return value;
  }

  const truthy = (v) => (Array.isArray(v) ? v.length > 0 : !!v && v !== "0");
  const shown = (v) => (v == null ? "" : typeof v === "object" ? JSON.stringify(v) : String(v));

  // A moment as a program writes it, such as 2026-12-27T00:39:38Z, as someone reads it.
  const MOMENT = /^\d{4}-\d\d-\d\dT\d\d:\d\d(:\d\d(\.\d+)?)?(Z|[+-]\d\d:?\d\d)$/;
  function dated(v) {
    const at = MOMENT.test(v) ? new Date(v) : null;
    if (!at || isNaN(at)) return v;
    const year = at.getFullYear() === new Date().getFullYear() ? {} : { year: "numeric" };
    return at.toLocaleString([], { day: "numeric", month: "short", ...year, hour: "2-digit", minute: "2-digit" });
  }

  // A tag's tone from what it says.
  const GOOD = /^(up|running|success|succeeded|passed|pass|completed|ready|active|open|on|connected|latest|bound|healthy|ok)\b/i;
  const BAD = /^(fail|failed|error|exited|crash|cancel|dead|unhealthy|evicted|off\b|down|closed)/i;
  const WAIT = /^(pending|queued|in.progress|waiting|draft|paused|restarting|created|starting)/i;
  const toneOf = (text) => (BAD.test(text) ? "danger" : WAIT.test(text) ? "warning" : GOOD.test(text) ? "success" : "");

  // A percentage, a fraction or a number, as 0..1, or null for anything else: nothing known isn't 0%.
  function fraction(v) {
    if (typeof v === "string") {
      const pct = /(-?\d+(?:\.\d+)?)\s*%/.exec(v);
      if (pct) return Math.max(0, Math.min(1, Number(pct[1]) / 100));
      v = v.trim() === "" ? NaN : Number(v);
    }
    if (typeof v !== "number" || isNaN(v)) return null;
    return Math.max(0, Math.min(1, v > 1 ? v / 100 : v));
  }
  const percent = (f) => (f == null ? "–" : `${Math.round(f * 100)}%`);

  // Whittle's rows, with their fields also as row.field.NAME.
  function rowsOf(v) {
    if (!Array.isArray(v)) return [];
    return v.map((r) => (r && Array.isArray(r.fields) && !r.field ? { ...r, field: Object.fromEntries(r.fields) } : r));
  }

  // ---- Links. A web address in an answer opens in the browser. Nothing else is a link, and
  // an address can come from anything a model read, so the real one always shows on hover. ----
  const ADDRESS = /\bhttps?:\/\/[^\s<>"'`]+/gi;

  function web(v) {
    if (typeof v !== "string" || !/^https?:\/\/\S+$/i.test(v)) return null;
    try {
      const u = new URL(v);
      // "https://github.com@elsewhere.com" goes elsewhere: that isn't made a link.
      return u.host && !u.username && !u.password ? u : null;
    } catch { return null; }
  }

  // An address short enough for a table: its host and path, cut in the middle.
  function brief(u) {
    const s = (u.host.replace(/^www\./, "") + u.pathname + u.search).replace(/\/$/, "");
    return s.length > 44 ? `${s.slice(0, 24)}…${s.slice(-18)}` : s;
  }

  function link(u, label) {
    // A label that names another site would mislead: the address is shown instead.
    const named = /^\s*(?:https?:\/\/)?((?:[\w-]+\.)+(?:com|org|net|io|dev|app|ai|co|gov|edu|eu|uk|pt))(?:[\/:?#]\S*)?\s*$/i.exec(label)?.[1].toLowerCase();
    const bare = (h) => h.replace(/^www\./, "");
    const a = el("a", "k-link", named && bare(named) !== bare(u.hostname) ? brief(u) : label);
    a.href = u.href;
    a.target = "_blank";
    a.rel = "noopener noreferrer";
    a.title = u.href;
    a.draggable = false;
    return a;
  }

  // An address without what ends the sentence, or closes a bracket opened before it.
  function trimmed(s) {
    const count = (at, c) => at.split(c).length - 1;
    for (;;) {
      const at = s.replace(/[.,;:!?*_]+$/, "");
      const open = { ")": "(", "]": "[", "}": "{" }[at.at(-1)];
      if (!open || count(at, open) >= count(at, at.at(-1))) return at;
      s = at.slice(0, -1);
    }
  }

  // Text in a node, with its addresses as links. `to` makes all of it one link.
  function linked(n, text, to) {
    const s = shown(text);
    const all = to || (trimmed(s) === s && web(s));
    if (all && s) {
      const a = link(all, to ? s : brief(all));
      // A title that leads somewhere is still a title: kit.css gives it an arrow, not a colour.
      if (to) a.classList.add("k-open");
      n.append(a);
      return n;
    }
    let from = 0;
    for (const m of s.matchAll(ADDRESS)) {
      const at = trimmed(m[0]), u = web(at);
      if (!u) continue;
      n.append(s.slice(from, m.index), link(u, at));
      from = m.index + at.length;
    }
    n.append(s.slice(from));
    return n;
  }

  // What the right button offers on a link.
  const linkItems = (a) => [
    { label: "Open Link", act: () => a.click() },
    { label: "Copy Link", act: () => navigator.clipboard?.writeText(a.href).catch(() => {}) },
  ];

  // Where a row leads: its address, or a field that is one by name.
  const leads = (r) => {
    if (!r || typeof r !== "object") return null;
    const from = { ...r.field, ...r };
    for (const k of Object.keys(from)) if (/^(html[_ ]?|web[_ ]?)?(url|link|permalink)$/i.test(k)) { const u = web(from[k]); if (u) return u; }
    return null;
  };

  // ---- Rows someone can search and filter, on the page: nothing is asked again. ----
  const SEARCHED = 8;
  const plain = (v) => shown(v).normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();

  // One letter wrong, missing, extra, or two swapped.
  function near(a, b) {
    let i = 0;
    while (i < a.length && a[i] === b[i]) i++;
    const [x, y] = [a.slice(i), b.slice(i)];
    return x.slice(1) === y.slice(1) || x.slice(1) === y || x === y.slice(1) || (x[0] === y[1] && x[1] === y[0] && x.slice(2) === y.slice(2));
  }

  // "ngx" is nginx and "dokcer" docker: a word's letters in order from its first, or one slip.
  function like(word, typed) {
    if (typed.length < 2 || word[0] !== typed[0]) return false;
    let i = 0;
    for (const c of word) if (c === typed[i]) i++;
    if (i === typed.length) return true;
    return typed.length > 3 && [-1, 0, 1].some((d) => near(word.slice(0, typed.length + d), typed));
  }

  // The rows with every word typed. Only when none has them as typed are close ones shown.
  function search(rows, typed, textOf) {
    const words = plain(typed).split(/\s+/).filter(Boolean);
    if (!words.length) return rows;
    const texts = rows.map((r) => plain(textOf(r)));
    const exact = rows.filter((_, i) => words.every((w) => texts[i].includes(w)));
    if (exact.length) return exact;
    const parts = texts.map((t) => t.split(/[^\p{L}\p{N}]+/u).filter(Boolean));
    return rows.filter((_, i) => words.every((w) => texts[i].includes(w) || parts[i].some((p) => like(p, w))));
  }

  // ---- What a filter goes by ----

  // A switch has one of these; `find`, `many` and `range` are controls of their own, and a filter with none is a menu.
  const DAY = 86400000;
  const RULES = {
    is: (v, x) => plain(v) === plain(x),
    not: (v, x) => plain(v) !== plain(x),
    has: (v, x) => plain(v).includes(plain(x)),
    above: (v, x) => quantity(v) > quantity(x),
    below: (v, x) => quantity(v) < quantity(x),
    last: (v, x) => moment(v) >= midnight(-x) && moment(v) < midnight(1),
    next: (v, x) => moment(v) >= midnight(0) && moment(v) < midnight(Number(x) + 1),
  };
  const rulesOf = (f) => Object.keys(RULES).filter((k) => f[k] != null);
  const kindOf = (f) => (rulesOf(f).length ? "switch" : ["find", "many", "range"].find((k) => f[k] === true) || "menu");

  // The start of a day, so many from today.
  function midnight(days) {
    const d = new Date();
    return new Date(d.getFullYear(), d.getMonth(), d.getDate() + Number(days)).getTime();
  }

  // A date as programs write it, as a number, or NaN. A day alone is that day here, not in Greenwich.
  function moment(v) {
    const s = shown(v).trim();
    if (!/^\d{4}-\d\d-\d\d([T ]\d\d:\d\d|$)/.test(s)) return NaN;
    return Date.parse(s.length === 10 ? `${s}T00:00` : s.replace(" ", "T"));
  }

  // A number with what's often around it, such as $1,200, 42% or 1.5 GB, or NaN for any other text.
  function quantity(v) {
    if (typeof v === "number") return v;
    const m = /^\s*[$€£]?\s*(-?[\d,]*\.?\d+)\s*(%|[KMGT]?i?B)?\s*$/i.exec(shown(v));
    if (!m) return NaN;
    return Number(m[1].replace(/,/g, "")) * (m[2] && m[2] !== "%" ? 1000 ** sizeOf(` ${m[2]}`) : 1);
  }

  // A row's value, or the part `before` or `after` some text. Without that text there's no part.
  function partOf(row, f) {
    const v = shown(get(row, f.key)), at = f.before || f.after;
    if (!at) return v;
    const i = v.indexOf(at);
    return i < 0 ? "" : (f.before ? v.slice(0, i) : v.slice(i + at.length)).trim();
  }

  // What's chosen for a filter, or how it starts. What another kind of filter kept under its name isn't taken for it.
  function pickedOf(f, on) {
    const kind = kindOf(f);
    if (kind === "switch") return typeof on === "boolean" ? on : f.on === true;
    if (kind === "many") return Array.isArray(on) ? on : [];
    if (kind === "range") return on && typeof on === "object" && !Array.isArray(on) ? on : {};
    return typeof on === "string" ? on : "";
  }
  const picks = (f, on) => {
    const v = pickedOf(f, on);
    return Array.isArray(v) ? v.length > 0 : typeof v === "object" ? !!(v.from || v.to) : typeof v === "string" ? !!v.trim() : v;
  };

  function passes(row, f, on) {
    if (!picks(f, on) || f.find) return true;
    const v = partOf(row, f), chose = pickedOf(f, on);
    switch (kindOf(f)) {
      case "switch": return rulesOf(f).every((k) => RULES[k](v, f[k]));
      case "many": return chose.some((x) => plain(x) === plain(v));
      case "range": {
        const as = isNaN(moment(chose.from || chose.to)) ? quantity : moment, n = as(v);
        // The last day of a range is all of it.
        return n >= (chose.from ? as(chose.from) : -Infinity) && (as === moment && chose.to ? n < as(chose.to) + DAY : n <= (chose.to ? as(chose.to) : Infinity));
      }
      default: return plain(v) === plain(chose);
    }
  }

  // Dates by when, numbers by how many, and the rest as text, where item 2 is before item 10. What's empty goes last.
  function sorted(rows, { key, down } = {}) {
    if (!key) return rows;
    const all = rows.map((r) => shown(get(r, key)).trim());
    const as = [moment, quantity].find((read) => all.some(Boolean) && all.every((v) => !v || !isNaN(read(v))));
    const by = as ? (a, b) => as(a) - as(b) : (a, b) => a.localeCompare(b, undefined, { numeric: true, sensitivity: "base" });
    return rows
      .map((r, i) => [r, all[i]])
      .sort(([, a], [, b]) => (!a || !b ? (a ? -1 : b ? 1 : 0) : by(a, b) * (down ? -1 : 1)))
      .map(([r]) => r);
  }

  // What's chosen in a widget is kept in this browser, by its name. A search isn't.
  const CHOSEN_KEY = "whittle-assistant-chosen";
  // Kept beside its filters, which go by their labels: which request it asks, its order, its grouping and its hidden columns.
  const ASKS = "asks:", SORTS = "sorts:", GROUPS = "groups:", HIDES = "hides:";
  const chosen = {
    all() { try { return JSON.parse(localStorage.getItem(CHOSEN_KEY)) || {}; } catch { return {}; } },
    get: (name) => (name && chosen.all()[name]) || {},
    // `false` is kept, for a switch that starts on; null and "" are as it starts.
    set(name, what, value) {
      if (!name) return;
      const all = chosen.all();
      all[name] = { ...all[name], [what]: value };
      if (value == null || value === "") delete all[name][what];
      if (!Object.keys(all[name]).length) delete all[name];
      try { localStorage.setItem(CHOSEN_KEY, JSON.stringify(all)); } catch {}
    },
  };

  // An answer brings its tree each time. One like the last is taken as the last, so its controls are kept too.
  const trees = new WeakMap();
  function sameTree(ctx, tree) {
    if (!ctx?.set) return tree;
    const says = JSON.stringify(tree), last = trees.get(ctx.set);
    if (last?.says === says) return last.tree;
    trees.set(ctx.set, { says, tree });
    return tree;
  }

  // The controls of each part, kept while the page is open, so a widget that
  // refreshes doesn't lose what's being typed.
  const sifts = new WeakMap();
  let lists = 0;

  // A field to type in that says each change, and empties with Escape.
  function finder(label, typed) {
    const i = el("input", "k-input");
    i.type = "search";
    i.placeholder = label;
    i.autocomplete = "off";
    i.spellcheck = false;
    i.setAttribute("aria-label", label);
    i.oninput = () => typed(i.value);
    i.onkeydown = (e) => {
      if (e.key !== "Escape" || !i.value) return;
      e.preventDefault();
      e.stopPropagation();
      typed((i.value = ""));
    };
    return i;
  }

  function pill(label, act) {
    const b = el("button", "k-toggle", label);
    b.type = "button";
    b.onclick = act;
    return b;
  }

  // A box by a button, with controls or a row's details. Escape or a click outside closes it.
  let closePop = null;
  function pop(anchor, label, ...content) {
    const again = closePop?.anchor === anchor;
    closePop?.();
    if (again) return;
    const n = el("div", "k-pop");
    n.setAttribute("role", "dialog");
    n.setAttribute("aria-label", label);
    n.tabIndex = -1;
    n.append(...content);
    const outside = (e) => { if (!n.contains(e.target) && !anchor.contains(e.target)) close(); };
    const key = (e) => {
      if (e.key !== "Escape" || e.defaultPrevented) return;
      e.preventDefault();
      e.stopPropagation();
      close();
      anchor.focus?.({ preventScroll: true });
    };
    function close() {
      closePop = null;
      n.remove();
      anchor.setAttribute("aria-expanded", "false");
      document.removeEventListener("pointerdown", outside, true);
      document.removeEventListener("keydown", key);
    }
    close.anchor = anchor;
    document.body.append(n);
    const at = anchor.getBoundingClientRect(), box = n.getBoundingClientRect();
    n.style.left = `${Math.max(6, Math.min(at.left, html.clientWidth - box.width - 6))}px`;
    n.style.top = `${Math.max(6, at.bottom + 4 + box.height > innerHeight - 6 ? at.top - 4 - box.height : at.bottom + 4)}px`;
    anchor.setAttribute("aria-expanded", "true");
    document.addEventListener("pointerdown", outside, true);
    document.addEventListener("keydown", key);
    closePop = close;
    (n.querySelector("input, select, button") || n).focus({ preventScroll: true });
  }
  function opener(label, open) {
    const b = pill(label, open);
    b.setAttribute("aria-haspopup", "dialog");
    b.setAttribute("aria-expanded", "false");
    return b;
  }

  function tick(label, on, act, count) {
    const n = el("label", "k-tick"), i = el("input");
    i.type = "checkbox";
    i.checked = on;
    i.onchange = () => act(i.checked);
    n.append(i, el("span", null, label));
    if (count != null) n.append(el("span", "k-meta", String(count)));
    return n;
  }

  // The options of a menu, put there again only when they're others.
  function offer(select, options, on) {
    if (options.map(([v]) => v).join("\n") !== [...select.options].map((o) => o.value).join("\n")) {
      select.replaceChildren(...options.map(([v, label]) => { const o = el("option", null, label); o.value = v; return o; }));
    }
    select.value = on;
  }

  // A filter's control: `node` for the bar, `inside` for the Filters box if that's another, and `sync` to show what's chosen.
  const CONTROLS = {
    switch(f, s) {
      const node = pill(shown(f.label), () => {
        const on = !pickedOf(f, s.on[f.label]);
        s.choose(f, on === (f.on === true) ? null : on);
      });
      return { node, sync: () => node.setAttribute("aria-pressed", String(pickedOf(f, s.on[f.label]))) };
    },
    menu(f, s) {
      const node = el("select", "k-select");
      node.setAttribute("aria-label", shown(f.label));
      node.onchange = () => s.choose(f, node.value);
      return {
        node,
        sync() {
          const on = pickedOf(f, s.on[f.label]), values = s.valuesOf(f);
          // What's chosen stays there when no row has it now, so it can be seen and changed.
          if (on && !values.includes(on)) values.push(on);
          offer(node, [["", `${shown(f.label)}: all`], ...values.map((v) => [v, v])], on);
        },
      };
    },
    find(f, s) {
      const node = el("span", "k-find"), i = finder(shown(f.label), (typed) => s.choose(f, typed));
      // What the rows have is offered too, so a value can still be picked.
      const values = el("datalist");
      values.id = `k-values-${++lists}`;
      i.setAttribute("list", values.id);
      node.append(i, values);
      return {
        node,
        sync() {
          const on = pickedOf(f, s.on[f.label]), all = s.valuesOf(f);
          if (i.value !== on) i.value = on;
          if (all.join("\n") !== [...values.children].map((o) => o.value).join("\n")) values.replaceChildren(...all.map((v) => { const o = el("option"); o.value = v; return o; }));
        },
      };
    },
    many(f, s) {
      const inside = el("fieldset", "k-many"), boxes = el("div");
      const node = opener("", () => { sync(); pop(node, shown(f.label), inside); });
      let typed = "";
      const find = finder(`Find in ${shown(f.label)}`, (v) => { typed = v; sync(); });
      inside.append(el("legend", null, shown(f.label)), find, boxes);
      function sync() {
        const on = pickedOf(f, s.on[f.label]);
        node.textContent = `${shown(f.label)}: ${on.length === 0 ? "all" : on.length === 1 ? on[0] : on.length}`;
        node.classList.toggle("on", on.length > 0);
        // How many there'd be of each, with the other filters as they are.
        const counts = new Map(on.map((v) => [v, 0]));
        for (const r of s.passing(f)) { const v = partOf(r, f); if (v) counts.set(v, (counts.get(v) || 0) + 1); }
        const values = [...counts].sort(([a, n], [b, m]) => m - n || a.localeCompare(b));
        find.hidden = values.length <= SEARCHED && !typed;
        const found = search(values, typed, ([v]) => v), focused = document.activeElement?.closest?.(".k-tick")?.dataset.value;
        boxes.replaceChildren(...found.slice(0, 200).map(([v, n]) => {
          const t = tick(v, on.includes(v), (yes) => { const now = yes ? [...on, v] : on.filter((x) => x !== v); s.choose(f, now.length ? now : null); }, n);
          t.dataset.value = v;
          return t;
        }));
        if (found.length > 200) boxes.append(el("p", "k-meta", `And ${found.length - 200} more: type to find one`));
        if (focused != null) [...boxes.children].find((t) => t.dataset.value === focused)?.querySelector("input").focus({ preventScroll: true });
      }
      return { node, inside, sync };
    },
    range(f, s) {
      const node = el("span", "k-range"), from = el("input", "k-input"), to = el("input", "k-input");
      node.setAttribute("role", "group");
      node.setAttribute("aria-label", shown(f.label));
      node.append(el("span", "k-meta", shown(f.label)), from, el("span", "k-meta", "to"), to);
      for (const [i, end] of [[from, "from"], [to, "to"]]) {
        i.type = "text";
        i.setAttribute("aria-label", `${shown(f.label)} ${end}`);
        i.oninput = () => {
          const now = { from: from.value, to: to.value };
          s.choose(f, now.from || now.to ? now : null);
        };
      }
      return {
        node,
        sync() {
          const on = pickedOf(f, s.on[f.label]), values = s.valuesOf(f);
          // Days have the system's own picker. The kind stays while the rows are away.
          if (values.length) for (const i of [from, to]) { const type = values.every((v) => !isNaN(moment(v))) ? "date" : "text"; if (i.type !== type) i.type = type; }
          for (const [i, v] of [[from, on.from || ""], [to, on.to || ""]]) if (i !== document.activeElement && i.value !== v) i.value = v;
        },
      };
    },
  };

  // `rows` drawn by `show(rows, s, more)`, under what narrows, orders and groups them if `p` has it.
  function sift(p, rows, keys, ctx, node, show, columns = []) {
    const filters = list(p.filters).filter((f) => f && f.key);
    const groups = list(p.group).filter((g) => g && g.key);
    const at = node || ctx?.app;
    let s = at && sifts.get(at);
    if (!s) {
      const kept = chosen.get(ctx?.remember);
      s = { typed: "", at: 0, on: { ...kept }, sort: kept[SORTS], group: kept[GROUPS], hides: kept[HIDES], controls: new Map(), bar: el("div", "k-sift") };
      if (at) sifts.set(at, s);
    }
    const keep = (what, value) => chosen.set(ctx?.remember, what, value);
    const body = el("div", "k-sifted");
    const count = s.count || (s.count = el("span", "k-meta k-count"));
    count.setAttribute("role", "status");

    s.valuesOf = (f) => [...new Set(rows.map((r) => partOf(r, f)).filter(Boolean))].slice(0, 200);
    s.passing = (but) => {
      const others = filters.filter((f) => f !== but && f.label !== but?.label);
      return others.filter((f) => f.find).reduce((left, f) => search(left, pickedOf(f, s.on[f.label]), (r) => partOf(r, f)), rows.filter((r) => others.every((f) => passes(r, f, s.on[f.label]))));
    };
    s.choose = (f, value) => {
      if (value == null || value === "") delete s.on[f.label];
      else s.on[f.label] = value;
      keep(f.label, value);
      s.at = 0;
      s.draw();
    };
    s.order = () => s.sort || p.sort || {};
    // Up, then down, then as it started.
    s.sortBy = (key) => {
      const now = s.order();
      s.sort = now.key !== key ? { key, down: false } : !now.down ? { key, down: true } : p.sort?.key === key ? { key, down: false } : null;
      keep(SORTS, s.sort);
      s.at = 0;
      s.draw();
    };
    s.shows = (c) => (Array.isArray(s.hides) ? !s.hides.includes(c.key) : c.hidden !== true);
    const grouped = () => groups.find((g) => (s.group == null ? g.on === true : g.label === s.group));

    s.draw = () => {
      const found = search(s.passing(), s.typed, (r) => keys.map((k) => shown(typeof r === "object" ? get(r, k) : r)).join(" "));
      const some = s.typed.trim() || filters.some((f) => picks(f, s.on[f.label]));
      count.textContent = some && rows.length ? `${found.length} of ${rows.length}` : "";
      s.controls.forEach((c) => c.sync());
      const g = grouped();
      let all = sorted(found, s.order());
      if (g) {
        const each = new Map();
        for (const r of all) { const k = partOf(r, g) || `No ${shown(g.label).toLowerCase()}`; each.has(k) ? each.get(k).push(r) : each.set(k, [r]); }
        all = [...each].flatMap(([k, of]) => of.map((r) => ({ r, k, n: of.length })));
      } else all = all.map((r) => ({ r }));
      const size = Number(p.page) || Infinity, last = Math.max(0, Math.ceil(all.length / size) - 1);
      s.at = size === Infinity ? 0 : Math.min(s.at, last);
      const now = size === Infinity ? all : all.slice(s.at * size, (s.at + 1) * size);
      const typing = document.activeElement, sorting = body.contains(typing) ? typing.dataset?.sort : null;
      body.replaceChildren(!found.length && some && rows.length ? C.empty({ title: "Nothing matches" }) : show(now.map((x) => x.r), s, g && now));
      // A heading that was pressed is drawn again, and keeps the keyboard.
      if (sorting) [...body.querySelectorAll("[data-sort]")].find((b) => b.dataset.sort === sorting)?.focus({ preventScroll: true });
      if (all.length > size) body.append(pager(s, all.length, size, last));
      s.settle?.();
    };

    if (p.search === true && !s.field) {
      s.field = finder("Search", (typed) => { s.typed = typed; s.at = 0; s.draw(); });
      s.bar.append(s.field);
    }
    if (s.field) s.field.hidden = rows.length < SEARCHED && !s.typed;

    if (!s.made) {
      s.made = true;
      for (const f of filters) if (!s.controls.has(f.label)) s.controls.set(f.label, CONTROLS[kindOf(f)](f, s));
      const all = [...s.controls.values()], few = all.length <= BAR + 1;
      s.bar.append(...(few ? all : all.slice(0, BAR)).map((c) => c.node));
      const rest = few ? [] : [...s.controls].slice(BAR);
      const more = rest.length && opener("Filters", () => {
        const box = el("div", "k-pop-stack");
        box.append(...rest.map(([, c]) => c.inside || c.node));
        pop(more, "Filters", box);
      });
      if (more) s.bar.append(more);
      if (groups.length) {
        const m = el("select", "k-select");
        m.setAttribute("aria-label", "Group");
        m.onchange = () => { s.group = m.value; keep(GROUPS, m.value === (groups.find((g) => g.on === true)?.label ?? NONE) ? null : m.value); s.at = 0; s.draw(); };
        s.bar.append(m);
        s.controls.set(GROUPS, { node: m, sync: () => offer(m, [[NONE, "Not grouped"], ...groups.map((g) => [g.label, `By ${shown(g.label).toLowerCase()}`])], grouped()?.label ?? NONE) });
      }
      if (p.pick === true && columns.length > 1) {
        const b = opener("Columns", () => {
          const box = el("div", "k-pop-stack");
          const draw = () => box.replaceChildren(...columns.map((c) => {
            const left = columns.filter(s.shows);
            const t = tick(shown(c.label ?? c.key), s.shows(c), (yes) => {
              s.hides = columns.filter((x) => (x === c ? !yes : !s.shows(x))).map((x) => x.key);
              keep(HIDES, s.hides);
              s.draw();
              box.querySelectorAll("input").forEach((i, n) => { i.checked = s.shows(columns[n]); i.disabled = i.checked && columns.filter(s.shows).length === 1; });
            });
            t.querySelector("input").disabled = left.length === 1 && left[0] === c;
            return t;
          }));
          draw();
          pop(b, "Columns", box);
        });
        s.bar.append(b);
      }
      const reset = pill("Reset", () => {
        for (const f of filters) { delete s.on[f.label]; keep(f.label, null); }
        s.typed = "";
        if (s.field) s.field.value = "";
        s.at = 0;
        s.draw();
        (s.field && !s.field.hidden ? s.field : s.bar.querySelector("button, select, input"))?.focus({ preventScroll: true });
      });
      reset.classList.add("k-reset");
      s.settle = () => {
        const changed = ([label]) => s.on[label] != null;
        const labels = filters.map((f) => [f.label]);
        reset.hidden = !labels.some(changed) && !(labels.length && s.typed.trim());
        if (more) {
          const n = filters.filter((f) => rest.some(([label]) => label === f.label) && picks(f, s.on[f.label])).length;
          more.textContent = n ? `Filters: ${n}` : "Filters";
          more.classList.toggle("on", n > 0);
        }
      };
      s.bar.append(reset, count);
    }

    const tools = [...s.bar.children].some((n) => !n.hidden && n !== count && !n.classList.contains("k-reset"));
    const n = el("div", "k-stack k-gap-sm");
    if (tools) n.append(s.bar);
    n.append(body);
    s.draw();
    return n;
  }
  // The most filters beside each other; one more fits as well as the button that would hold it.
  const BAR = 3;
  const NONE = "";

  function pager(s, all, size, last) {
    const n = el("div", "k-pager");
    const go = (label, to, off) => {
      const b = pill(label, () => {
        s.at = to;
        const pagers = n.closest(".k-sifted");
        s.draw();
        const again = [...pagers.querySelectorAll(".k-pager button")];
        (again.find((x) => x.textContent === label && !x.disabled) || again.find((x) => !x.disabled))?.focus({ preventScroll: true });
      });
      b.disabled = off;
      return b;
    };
    n.append(el("span", "k-meta", `${s.at * size + 1}–${Math.min(all, (s.at + 1) * size)} of ${all}`), go("Previous", s.at - 1, s.at === 0), go("Next", s.at + 1, s.at === last));
    return n;
  }

  // A row's other facts, behind a button at its end.
  function details(r) {
    const b = el("button", "k-more", "⋯");
    const facts = Array.isArray(r?.fields) && r.fields.length ? r.fields : Object.entries(r || {}).filter(([k, v]) => k !== "field" && v != null && typeof v !== "object");
    b.type = "button";
    b.title = "Details";
    b.setAttribute("aria-label", `Details of ${shown(r?.title ?? facts[0]?.[1])}`);
    b.setAttribute("aria-haspopup", "dialog");
    b.setAttribute("aria-expanded", "false");
    b.onclick = () => pop(b, "Details", C.fields({ items: facts.map(([k, v]) => [k, dated(shown(v))]) }));
    return b;
  }

  // ---- Components: (props, kids, ctx) -> Node. kids() draws the children. ----
  const C = {
    stack(p, kids) {
      const n = el("div", `k-stack ${p.direction === "row" ? "row" : ""} k-gap-${p.gap || "md"} ${p.align ? "k-align-" + p.align : ""} ${p.wrap ? "wrap" : ""}`);
      n.append(...kids());
      return n;
    },
    grid(p, kids) {
      const n = el("div", `k-grid k-gap-${p.gap || "md"}`);
      n.style.gridTemplateColumns = `repeat(${Number(p.columns) || 2}, minmax(0, 1fr))`;
      n.append(...kids());
      return n;
    },
    card(p, kids) {
      const n = el("section", "k-card");
      if (p.title) n.append(el("h3", "k-card-title", p.title));
      if (p.description) n.append(el("p", "k-card-desc", p.description));
      n.append(...kids());
      return n;
    },
    separator: () => el("hr", "k-sep"),
    tabs(p, kids, ctx, node, watch) {
      const n = el("div", "k-tabs");
      const list = el("div", "k-tabs-list");
      list.setAttribute("role", "tablist");
      const panels = [];
      const tabs = (node.children || []).filter((c) => c && c.type === "tab");
      tabs.forEach((tab, i) => {
        const b = el("button", null, bind((tab.props || {}).label, ctx) || `Tab ${i + 1}`);
        b.type = "button";
        b.setAttribute("role", "tab");
        const panel = el("div", "k-stack k-gap-md");
        panel.setAttribute("role", "tabpanel");
        panel.append(...draw(tab.children || [], ctx, watch));
        b.onclick = () => select(i);
        list.append(b);
        panels.push([b, panel]);
      });
      const select = (i) => panels.forEach(([b, panel], j) => { b.setAttribute("aria-selected", String(i === j)); panel.hidden = i !== j; });
      n.append(list, ...panels.map(([, panel]) => panel));
      select(0);
      return n;
    },
    tab(p, kids) {
      const n = el("div", "k-stack k-gap-md");
      n.append(...kids());
      return n;
    },
    heading: (p) => el(`h${[1, 2, 3].includes(Number(p.level)) ? p.level : 2}`, `k-h${p.level || 2}`, shown(p.text)),
    text(p) {
      const cls = ["k-text", p.tone && p.tone !== "default" ? `k-tone-${p.tone}` : "", p.size === "sm" ? "k-sm" : p.size === "lg" ? "k-lg" : "", p.mono ? "k-mono" : "", p.weight === "medium" ? "k-medium" : p.weight === "bold" ? "k-bold" : ""];
      return linked(el("p", cls.join(" ")), p.text);
    },
    badge(p) {
      const text = shown(p.text);
      const tone = !p.tone || p.tone === "auto" ? toneOf(text) : p.tone === "default" ? "" : p.tone;
      return el("span", `k-badge ${p.variant || (tone ? "" : "secondary")} ${tone ? "t-" + tone : ""}`, text);
    },
    alert(p) {
      const n = el("div", `k-alert ${p.tone || "info"}`);
      n.setAttribute("role", p.tone === "danger" ? "alert" : "status");
      if (p.title) n.append(el("p", "k-alert-title", p.title));
      if (p.text) n.append(linked(el("p"), p.text));
      return n;
    },
    code: (p) => el("pre", "k-code", shown(p.text)),
    // Text to take somewhere else, and a button that does.
    copy(p) {
      const n = el("div", "k-copy"), text = shown(p.text);
      const b = pill("Copy", async () => {
        const done = await Promise.resolve(navigator.clipboard?.writeText(text).then(() => true)).catch(() => false);
        b.textContent = done ? "Copied" : "Couldn't copy";
        setTimeout(() => (b.textContent = "Copy"), 2000);
      });
      b.setAttribute("aria-label", `Copy ${shown(p.label) || text}`);
      if (p.label) n.append(el("span", "k-label", shown(p.label)));
      n.append(el("code", null, text), b);
      return n;
    },
    // Initials, always the same colour for the same name. No picture is fetched.
    avatar(p) {
      const name = shown(p.name).trim(), n = el("span", "k-avatar-name");
      const words = name.replace(/^@/, "").split(/[\s._-]+/).filter(Boolean);
      const letters = (words.length > 1 ? [words[0], words.at(-1)].map((w) => [...w][0]) : [...(words[0] || "?")].slice(0, 2)).join("").toUpperCase();
      const a = el("span", "k-avatar", letters);
      a.dataset.hue = String([...name].reduce((sum, c) => (sum * 31 + c.codePointAt(0)) % 9973, 0) % 6);
      a.setAttribute("aria-hidden", "true");
      n.append(a, el("span", null, name));
      return n;
    },
    kbd: (p) => el("kbd", "k-kbd", shown(p.text)),
    stat(p) {
      const n = el("div", "k-stat");
      n.append(el("p", "k-stat-label", shown(p.label)), el("p", `k-stat-value ${p.tone && p.tone !== "default" ? "k-tone-" + p.tone : ""}${shown(p.value ?? "").length > 16 ? " words" : ""}`, shown(p.value ?? "–")));
      // A percentage is a part of a whole, so on a Mac a bar under it says how much.
      if (onMac && /^\d+(\.\d+)?\s*%$/.test(shown(p.value))) {
        const bar = el("span", "k-stat-bar");
        const fill = el("span");
        fill.style.width = `${fraction(p.value) * 100}%`;
        bar.append(fill);
        n.append(bar);
      }
      if (p.change != null && shown(p.change) !== "") n.append(changed(p));
      if (Array.isArray(p.trend) && p.trend.length > 1) n.append(chart({ kind: "spark", data: p.trend, plain: true }));
      if (p.hint) n.append(el("p", "k-stat-hint", shown(p.hint)));
      return n;
    },
    progress(p) {
      const f = fraction(p.value), says = percent(f);
      const n = el("div", `k-progress ${p.tone || ""}`);
      const top = el("div", "k-progress-top");
      top.append(el("span", null, shown(p.label)), el("span", null, says));
      const bar = el("div", "k-progress-bar");
      bar.setAttribute("role", "progressbar");
      if (f == null) bar.setAttribute("aria-valuetext", "not known");
      else bar.setAttribute("aria-valuenow", String(Math.round(f * 100)));
      bar.setAttribute("aria-valuemin", "0");
      bar.setAttribute("aria-valuemax", "100");
      if (p.label) bar.setAttribute("aria-label", shown(p.label));
      const fill = el("span");
      fill.style.width = `${f * 100}%`;
      bar.append(fill);
      n.append(top, bar);
      return n;
    },
    table(p, _k, ctx, node) {
      const rows = rowsOf(p.rows);
      if (!rows.length) return C.empty({ title: p.empty || "Nothing to show" });
      let columns = Array.isArray(p.columns) && p.columns.length ? p.columns : Object.keys(rows[0]).filter((k) => typeof rows[0][k] !== "object").map((key) => ({ key, label: key }));
      const title = (c) => /^(title|name)$/i.test(String(c.key).split(".").at(-1));
      // A row that leads somewhere is opened by its title, or else its first words, so a
      // column that only says each row's address again is left out.
      const same = (c) => rows.every((r) => { const v = web(shown(get(r, c.key))); return v && v.href === leads(r)?.href; });
      const without = columns.filter((c) => !same(c));
      if (without.some((c) => !c.badge)) columns = without;
      const names = columns.find(title) || columns.find((c) => !c.badge);
      return sift(p, rows, columns.map((c) => c.key), ctx, node, (rows, s, grouped) => {
        const shows = columns.filter(s.shows), order = s.order();
        const wrap = el("div", "k-table-wrap");
        const t = el("table", "k-table");
        const head = el("tr");
        shows.forEach((c) => {
          const th = el("th"), on = order.key === c.key;
          const b = el("button", "k-sort", c.label ?? c.key);
          b.type = "button";
          b.dataset.sort = c.key;
          b.onclick = () => s.sortBy(c.key);
          if (on) th.setAttribute("aria-sort", order.down ? "descending" : "ascending");
          th.append(b);
          head.append(th);
        });
        if (p.details === true) head.append(el("th"));
        const thead = el("thead");
        thead.append(head);
        const body = el("tbody");
        rows.forEach((r, i) => {
          if (grouped && grouped[i].k !== grouped[i - 1]?.k) {
            const tr = el("tr", "k-table-group"), th = el("th", null, grouped[i].k);
            th.colSpan = shows.length + (p.details === true ? 1 : 0);
            th.scope = "rowgroup";
            th.append(el("span", "k-meta", String(grouped[i].n)));
            tr.append(th);
            body.append(tr);
          }
          const to = leads(r);
          const tr = el("tr");
          shows.forEach((c) => {
            const v = dated(shown(get(r, c.key)));
            const td = el("td");
            if (c.badge && v) td.append(C.badge({ text: v }));
            else if (c.avatar && v) td.append(C.avatar({ name: v }));
            else linked(td, v, c === names && !web(v) ? to : null);
            tr.append(td);
          });
          if (p.details === true) { const td = el("td", "k-table-more"); td.append(details(r)); tr.append(td); }
          body.append(tr);
      });
      t.append(thead, body);
      wrap.append(t);
      return wrap;
      }, columns);
    },
    list(p, _k, ctx, node) {
      const rows = rowsOf(p.rows);
      if (!rows.length) return C.empty({ title: p.empty || "Nothing to show" });
      return sift(p, rows, ["title", "subtitle", "tag", "group"], ctx, node, (rows, _s, grouped) => {
        const n = el("div");
        // As grouped here, or else as the rows came.
        const names = new Map(rows.map((r, i) => [r, grouped ? grouped[i].k : r.group ?? ""]));
        for (const g of new Set(names.values())) {
          if (g) n.append(el("p", "k-group", g));
          const ul = el("ul", "k-list");
          rows.filter((r) => names.get(r) === g).forEach((r) => {
            const li = el("li");
            li.append(linked(el("span", "t"), r.title, leads(r)), linked(el("span", "s"), r.subtitle));
            if (r.tag) li.append(C.badge({ text: r.tag }));
            if (Array.isArray(r.fields) && r.fields.length) li.title = r.fields.map(([k, v]) => `${k}: ${v}`).join("\n");
            if (p.details === true) li.append(details(r));
            ul.append(li);
          });
          n.append(ul);
        }
        return n;
      });
    },
    fields(p) {
      const dl = el("dl", "k-fields");
      (Array.isArray(p.items) ? p.items : []).forEach((pair) => {
        if (Array.isArray(pair)) dl.append(el("dt", null, shown(pair[0])), linked(el("dd"), pair[1]));
      });
      return dl;
    },
    empty(p) {
      const n = el("div", "k-empty");
      n.append(el("p", "k-empty-title", shown(p.title || "Nothing yet")));
      if (p.text) n.append(el("p", null, shown(p.text)));
      return n;
    },
    skeleton(p) {
      const n = el("div", "k-skeleton");
      n.setAttribute("aria-label", "Loading");
      for (let i = 0; i < (Number(p.lines) || 3); i++) n.append(el("span"));
      return n;
    },
    input(p, _k, ctx) {
      const i = el("input", "k-input");
      i.dataset.name = p.name || "input";
      i.autocomplete = "off";
      if (p.placeholder) i.placeholder = shown(p.placeholder);
      if (p.value != null) i.value = shown(p.value);
      i.onkeydown = (e) => { if (e.key === "Enter") { e.preventDefault(); ctx.run?.(); } };
      return labelled(i, p.label);
    },
    textarea(p) {
      const t = el("textarea", "k-textarea");
      t.dataset.name = p.name || "text";
      t.rows = Number(p.rows) || 6;
      if (p.placeholder) t.placeholder = shown(p.placeholder);
      return labelled(t, p.label);
    },
    select(p) {
      const s = el("select", "k-select");
      s.dataset.name = p.name || "input";
      (Array.isArray(p.options) ? p.options : []).forEach((o) => {
        const opt = el("option", null, shown(o.label ?? o.value));
        opt.value = shown(o.value);
        s.append(opt);
      });
      if (p.value != null) s.value = shown(p.value);
      return labelled(s, p.label);
    },
    // Which of a few requests the widget asks. The server takes only those in its tree.
    choice(p, _k, ctx) {
      const options = list(p.options).filter((o) => o && o.request);
      const pick = (request) => ctx.choose?.(request);
      if (options.length > 4) {
        const s = el("select", "k-select");
        for (const o of options) {
          const opt = el("option", null, shown(o.label ?? o.request));
          opt.value = o.request;
          s.append(opt);
        }
        if (ctx.chose) s.value = ctx.chose;
        s.onchange = () => pick(s.value);
        return labelled(s, p.label || "Show");
      }
      const n = el("div", "k-tabs-list k-choice");
      n.setAttribute("role", "group");
      n.setAttribute("aria-label", shown(p.label || "Show"));
      for (const o of options) {
        const b = el("button", null, shown(o.label ?? o.request));
        b.type = "button";
        b.setAttribute("aria-pressed", String(o.request === (ctx.chose ?? options[0].request)));
        b.onclick = () => {
          for (const other of n.children) other.setAttribute("aria-pressed", String(other === b));
          pick(o.request);
        };
        n.append(b);
      }
      return n;
    },
    button(p, _k, ctx) {
      // Running again is an icon; its label is what a screen reader says and the tooltip shows.
      if (p.action === "refresh") {
        const label = shown(p.label || "Run again");
        const b = el("button", "k-button ghost k-icon-button");
        b.type = "button";
        b.title = label;
        b.setAttribute("aria-label", label);
        b.append(refreshIcon());
        b.onclick = () => ctx.refresh?.();
        return b;
      }
      const b = el("button", `k-button ${p.variant && p.variant !== "default" ? p.variant : ""}`, shown(p.label || "Run"));
      b.type = "button";
      b.onclick = () => ctx.run?.();
      return b;
    },
    chart: (p) => chart(p),
    parts(p) {
      const points = series(p).filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1]);
      if (!points.length) return C.empty({ title: "Nothing to show" });
      const total = points.reduce((sum, [, v]) => sum + v, 0);
      const top = points.slice(0, points.length === 6 ? 6 : 5);
      const rest = points.slice(top.length);
      if (rest.length) top.push([`Other (${rest.length})`, rest.reduce((sum, [, v]) => sum + v, 0), true]);
      const fig = el("figure", "k-chart k-parts");
      if (p.title) fig.append(el("figcaption", null, shown(p.title)));
      const bar = el("div", "k-parts-bar");
      bar.setAttribute("aria-hidden", "true");
      const ul = el("ul");
      top.forEach(([name, v, other], i) => {
        const share = `${Math.round((v / total) * 100)}%`;
        const color = other || i > 4 ? "other" : `s${i + 1}`;
        const piece = el("span", color);
        piece.style.flexGrow = String(v / total);
        piece.title = `${name}: ${amount(v, p.unit)} (${share})`;
        bar.append(piece);
        const li = el("li");
        li.append(el("span", `dot ${color}`), el("span", "name", name), el("span", "value", amount(v, p.unit)), el("span", "share", share));
        ul.append(li);
      });
      fig.append(bar, ul);
      return fig;
    },
    heatmap(p) {
      const days = new Map();
      for (const [name, v] of series(p, 5000)) {
        const day = /^\d{4}-\d\d-\d\d/.exec(name)?.[0];
        if (day && !isNaN(Date.parse(day))) days.set(day, (days.get(day) || 0) + v);
      }
      if (!days.size) return C.empty({ title: "No days to show" });
      const DAY = 86400000;
      const sorted = [...days.keys()].sort();
      const last = Date.parse(sorted.at(-1));
      // From a Monday, so each row is a day of the week.
      const monday = (t) => t - ((new Date(t).getUTCDay() + 6) % 7) * DAY;
      const first = Math.max(monday(Date.parse(sorted[0])), monday(last) - 25 * 7 * DAY);
      const within = sorted.filter((d) => Date.parse(d) >= first);
      const most = Math.max(...within.map((d) => days.get(d)));
      const fig = el("figure", "k-chart k-heatmap");
      if (p.title) fig.append(el("figcaption", null, shown(p.title)));
      const grid = el("div", "k-heatmap-days");
      grid.setAttribute("role", "img");
      grid.setAttribute("aria-label", within.map((d) => `${d}: ${amount(days.get(d), p.unit)}`).join(", "));
      for (let t = first; t <= last; t += DAY) {
        const day = new Date(t).toISOString().slice(0, 10);
        const v = days.get(day) || 0;
        const cell = el("span", `l${v > 0 ? Math.max(1, Math.ceil((v / most) * 4)) : 0}`);
        cell.title = `${day}: ${amount(v, p.unit)}`;
        grid.append(cell);
      }
      const ends = el("p", "k-chart-ends");
      const total = within.reduce((sum, d) => sum + days.get(d), 0);
      ends.append(el("span", null, `${within[0]} to ${within.at(-1)}`), el("span", null, `${amount(total, p.unit)} in all · most ${amount(most, p.unit)}`));
      fig.append(grid, ends);
      return fig;
    },
    timeline(p, _k, ctx, node) {
      const all = rowsOf(p.items);
      if (!all.length) return C.empty({ title: p.empty || "Nothing to show" });
      return sift(p, all, ["time", "date", "title", "detail", "subtitle", "tag"], ctx, node, (items) => {
        const n = el("ol", "k-timeline");
        for (const item of items.slice(0, 200)) {
          const li = el("li");
          const what = el("div");
          const top = linked(el("p", "t"), item?.title ?? item, leads(item));
          if (item?.tag) top.append(" ", C.badge({ text: item.tag }));
          if (p.details === true) top.append(" ", details(item));
          what.append(top);
          const detail = item?.detail ?? item?.subtitle;
          if (detail) what.append(linked(el("p", "s"), detail));
          li.append(el("span", "when", dated(shown(item?.time ?? item?.date))), what);
          n.append(li);
        }
        if (items.length > 200) { const all = el("div"); all.append(n, el("p", "k-meta", `And ${items.length - 200} more`)); return all; }
        return n;
      });
    },
    kanban(p, _k, ctx, node) {
      const all = rowsOf(p.rows);
      if (!all.length) return C.empty({ title: p.empty || "Nothing to show" });
      return sift(p, all, ["title", "subtitle", p.by || "tag"], ctx, node, (rows) => {
        const groups = new Map();
        for (const r of rows) {
          const state = shown(get(r, p.by || "tag")) || "No state";
          if (!groups.has(state)) groups.set(state, []);
          groups.get(state).push(r);
        }
        const n = el("div", "k-kanban");
        // It scrolls sideways when it's narrow, so the keyboard has to reach it.
        n.tabIndex = 0;
        n.setAttribute("role", "group");
        n.setAttribute("aria-label", "Columns by state");
        for (const [state, cards] of groups) {
          const column = el("section");
          const head = el("p", "k-kanban-head");
          head.append(C.badge({ text: state }), el("span", null, String(cards.length)));
          const ul = el("ul");
          for (const r of cards.slice(0, 50)) {
            const li = el("li");
            const top = linked(el("p", "t"), r.title, leads(r));
            if (p.details === true) top.append(" ", details(r));
            li.append(top);
            if (r.subtitle) li.append(linked(el("p", "s"), r.subtitle));
            ul.append(li);
          }
          column.append(head, ul);
          if (cards.length > 50) column.append(el("p", "k-meta", `And ${cards.length - 50} more`));
          n.append(column);
        }
        return n;
      });
    },
    tags(p) {
      const items = list(p.items).slice(0, 100);
      if (!items.length) return C.empty({ title: p.empty || "Nothing to show" });
      const n = el("ul", "k-tags");
      for (const item of items) {
        const li = el("li");
        li.append(C.badge({ text: item && typeof item === "object" ? item.title : item, tone: p.tone }));
        n.append(li);
      }
      return n;
    },
    clock(p) {
      const n = C.stat({ label: p.label || p.zone || "Now", value: "", hint: " " });
      const [value, hint] = [n.querySelector(".k-stat-value"), n.querySelector(".k-stat-hint")];
      const zone = p.zone ? { timeZone: shown(p.zone) } : {};
      return ticking(n, () => {
        try {
          const now = new Date();
          value.textContent = now.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", ...zone });
          hint.textContent = now.toLocaleDateString([], { weekday: "short", day: "numeric", month: "short", ...zone });
        } catch {
          value.textContent = "–";
          hint.textContent = `There's no time zone called ${shown(p.zone)}.`;
        }
      });
    },
    countdown(p) {
      const n = C.stat({ label: p.label || "Time left", value: "", hint: " " });
      const [value, hint] = [n.querySelector(".k-stat-value"), n.querySelector(".k-stat-hint")];
      const said = shown(p.to);
      // A day alone starts at midnight here, not in UTC.
      const to = new Date(/^\d{4}-\d\d-\d\d$/.test(said) ? `${said}T00:00` : said);
      return ticking(n, () => {
        if (isNaN(to)) {
          value.textContent = "–";
          hint.textContent = said ? `${said} isn't a date.` : "No date yet.";
          return;
        }
        const left = Math.max(0, Math.floor((to - Date.now()) / 1000));
        const [d, h, m, s] = [Math.floor(left / 86400), Math.floor(left / 3600) % 24, Math.floor(left / 60) % 60, left % 60];
        value.textContent = left === 0 ? "Now" : d ? `${d}d ${h}h` : h ? `${h}h ${m}m` : `${m}m ${s}s`;
        hint.textContent = to.toLocaleString([], { dateStyle: "medium", ...(/T|:/.test(said) ? { timeStyle: "short" } : {}) });
      });
    },
    gauge(p) {
      const f = fraction(p.value), says = percent(f);
      const n = el("div", `k-gauge ${p.tone || ""}`);
      const svg = draws("svg", { viewBox: "0 0 120 68", role: "img", "aria-label": `${shown(p.label)} ${f == null ? "not known" : says}` });
      const arc = "M10 60a50 50 0 0 1 100 0";
      svg.append(draws("path", { d: arc, class: "back" }));
      // Its round end would be a dot at 0.
      if (f) svg.append(draws("path", { d: arc, class: "fill", pathLength: "100", "stroke-dasharray": `${f * 100} 100` }));
      n.append(svg, el("p", "k-gauge-value", says), el("p", "k-stat-label", shown(p.label)));
      return n;
    },
    steps(p) {
      const n = el("ol", "k-steps");
      for (const s of list(p.items)) {
        const state = ["done", "now", "next", "failed"].includes(s.state) ? s.state : "next";
        const li = el("li", state);
        li.append(el("span", "t", shown(s.title ?? s)), el("span", "k-hidden", ` (${state})`));
        if (s.detail) li.append(linked(el("span", "s"), s.detail));
        n.append(li);
      }
      return n;
    },
    checklist(p) {
      const n = el("ul", "k-checklist");
      for (const item of list(p.items)) {
        const label = el("label");
        const box = el("input");
        box.type = "checkbox";
        box.checked = item.done === true;
        label.append(box, el("span", null, shown(item.text ?? item)));
        const li = el("li");
        li.append(label);
        n.append(li);
      }
      return n;
    },
    accordion(p, kids) {
      const n = el("details", "k-accordion");
      n.open = p.open === true;
      const body = el("div", "k-stack k-gap-sm");
      body.append(...kids());
      n.append(el("summary", null, shown(p.title || "Details")), body);
      return n;
    },
    markdown: (p) => markdown(shown(p.text), p.words),
    json(p) {
      const n = el("div", "k-json");
      n.append(jsonNode(p.value, null, 0));
      return n;
    },
    diff(p) {
      const n = el("pre", "k-code k-diff");
      for (const line of shown(p.text).split("\n").slice(0, 500)) {
        const kind = /^(\+\+\+|---|@@)/.test(line) ? "meta" : line.startsWith("+") ? "add" : line.startsWith("-") ? "del" : "";
        n.append(el("span", kind, line || " "));
      }
      return n;
    },
    tree(p) {
      const root = new Map();
      for (const path of list(p.paths).slice(0, 500)) {
        let at = root;
        for (const part of String(path).split("/").filter(Boolean)) {
          if (!at.has(part)) at.set(part, new Map());
          at = at.get(part);
        }
      }
      const branch = (map) => {
        const ul = el("ul", "k-tree");
        for (const [name, kids] of map) {
          const li = el("li", kids.size ? "dir" : "file", kids.size ? `${name}/` : name);
          if (kids.size) li.append(branch(kids));
          ul.append(li);
        }
        return ul;
      };
      return branch(root);
    },
    result: (p, _k, ctx) => result(ctx, p),
    updated: (_p, _k, ctx) => el("span", "k-meta", ctx.updated ? `Updated ${ctx.updated}` : ""),
    theme() {
      const n = el("div", "k-theme");
      n.setAttribute("role", "group");
      n.setAttribute("aria-label", "Theme");
      for (const [choice, label] of [["system", "System"], ["light", "Light"], ["dark", "Dark"]]) {
        const b = el("button", null, label);
        b.type = "button";
        b.dataset.choice = choice;
        b.setAttribute("aria-pressed", String(theme.get() === choice));
        b.onclick = () => theme.set(choice);
        n.append(b);
      }
      return n;
    },
  };

  // A circular arrow, drawn as SVG nodes rather than markup.
  function refreshIcon() {
    const ns = "http://www.w3.org/2000/svg";
    const svg = document.createElementNS(ns, "svg");
    for (const [k, v] of Object.entries({ viewBox: "0 0 24 24", width: "16", height: "16", fill: "none", stroke: "currentColor", "stroke-width": "2", "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true" })) svg.setAttribute(k, v);
    for (const d of ["M21 12a9 9 0 1 1-2.64-6.36", "M21 3v6h-6"]) {
      const path = document.createElementNS(ns, "path");
      path.setAttribute("d", d);
      svg.append(path);
    }
    return svg;
  }

  const list = (v) => (Array.isArray(v) ? v : []);

  function draws(tag, attrs, text) {
    const n = document.createElementNS("http://www.w3.org/2000/svg", tag);
    for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v);
    if (text != null) n.textContent = String(text);
    return n;
  }

  // Redraws every second for as long as it's on the page.
  function ticking(n, tick) {
    tick();
    const timer = setInterval(() => (n.isConnected ? tick() : clearInterval(timer)), 1000);
    return n;
  }

  const amount = (v, unit) => `${Number(v.toFixed(2)).toLocaleString()}${unit || ""}`;

  // How a stat moved: an arrow as well as a colour, and a colour only when one way is good.
  function changed(p) {
    const said = shown(p.change);
    const way = /^\s*[-−]/.test(said) ? "down" : /[1-9]/.test(said) ? "up" : "";
    const tone = way && p.good ? (p.good === way ? "k-tone-success" : "k-tone-danger") : "";
    return el("p", `k-stat-change ${tone}`, `${way === "up" ? "↑ " : way === "down" ? "↓ " : ""}${said}`);
  }

  // Sizes in the chart's own unit, so 900 MB beside 1.2 GB isn't drawn as 750 times more.
  const SIZES = { B: 0, KB: 1, MB: 2, GB: 3, TB: 4 };
  const sizeOf = (text) => SIZES[/(?:^|[\d\s])([KMGT]?)i?B\s*$/i.exec(String(text))?.[1].toUpperCase() + "B"];

  // One series: [label, number] from numbers, pairs or rows, or how many rows
  // there are of each `by`. What has no number is left out.
  function series(p, most = 100) {
    const unit = sizeOf(p.unit || "");
    const number = (v) => {
      if (typeof v === "number") return v;
      const n = parseFloat(String(v).replace(/,/g, "")), size = sizeOf(v);
      return unit == null || size == null ? n : n * 1000 ** (size - unit);
    };
    if (p.by) {
      const counts = new Map();
      for (const r of rowsOf(list(p.data))) {
        const key = shown(get(r, p.by)) || "None";
        counts.set(key, (counts.get(key) || 0) + 1);
      }
      return [...counts].slice(-most);
    }
    return rowsOf(list(p.data))
      .map((d, i) => {
        if (Array.isArray(d)) return [shown(d[0]), number(d[1])];
        if (d && typeof d === "object") return [shown(get(d, p.label || "label") ?? d.title), number(get(d, p.value || "value") ?? d.tag)];
        return [String(i + 1), number(d)];
      })
      .filter(([, v]) => Number.isFinite(v))
      .slice(-most);
  }

  function chart(p) {
    const points = series(p);
    if (!points.length) return C.empty({ title: "Nothing to chart" });
    const kind = p.kind || "bar";
    const say = (v) => amount(v, p.unit);
    const fig = el("figure", `k-chart ${kind}`);
    if (p.title) fig.append(el("figcaption", null, shown(p.title)));
    const values = points.map(([, v]) => v);
    const max = Math.max(0, ...values), min = Math.min(0, ...values);
    const span = max - min || 1;

    // Names down the side, each bar with its number.
    if (kind === "rank") {
      const ul = el("ul");
      for (const [name, v] of points) {
        const bar = el("span", "bar");
        bar.style.width = `${(Math.abs(v) / (Math.max(...values.map(Math.abs)) || 1)) * 100}%`;
        const track = el("span", "track");
        track.append(bar);
        const li = el("li");
        li.append(el("span", "name", name), track, el("span", "value", say(v)));
        ul.append(li);
      }
      fig.append(ul);
      return fig;
    }

    const W = 300, H = kind === "spark" ? 40 : 120;
    const svg = draws("svg", { viewBox: `0 0 ${W} ${H}`, preserveAspectRatio: "none", role: "img", "aria-label": points.map(([n, v]) => `${n}: ${say(v)}`).join(", ") });
    const y = (v) => 3 + ((max - v) / span) * (H - 6);
    const step = W / points.length;
    if (kind === "bar") {
      points.forEach(([name, v], i) => {
        const bar = draws("rect", { x: i * step + 1, width: Math.max(1, step - 2), y: Math.min(y(v), y(0)), height: Math.max(1, Math.abs(y(v) - y(0))), rx: 2, class: "bar" });
        bar.append(draws("title", {}, `${name}: ${say(v)}`));
        svg.append(bar);
      });
    } else {
      const at = points.map(([, v], i) => [points.length === 1 ? W / 2 : (i * W) / (points.length - 1), y(v)]);
      const line = at.map(([x, h], i) => `${i ? "L" : "M"}${x.toFixed(1)} ${h.toFixed(1)}`).join("");
      if (kind === "area") svg.append(draws("path", { d: `${line}L${at.at(-1)[0]} ${y(0)}L${at[0][0]} ${y(0)}Z`, class: "area" }));
      svg.append(draws("path", { d: line, class: "line" }));
      // A wide strip over each point, so its number shows on hover.
      points.forEach(([name, v], i) => {
        const hit = draws("rect", { x: at[i][0] - step / 2, width: step, y: 0, height: H, class: "hit" });
        hit.append(draws("title", {}, `${name}: ${say(v)}`));
        svg.append(hit);
      });
    }
    fig.append(svg);
    if (p.plain) return fig;
    const ends = el("p", "k-chart-ends");
    const [first, last] = [points[0], points.at(-1)];
    ends.append(el("span", null, first[0]), el("span", null, `${last[0]}: ${say(last[1])} · most ${say(Math.max(...values))}`));
    fig.append(ends);
    return fig;
  }

  // Markdown, read by the assistant (markdown.ex) into text and { tag, of }. Each is made here, from these alone; never HTML.
  const MARKS = new Set("p h2 h3 h4 h5 h6 strong em del blockquote code pre hr br ul ol li table thead tbody tr th td".split(" "));
  function marked(parent, of) {
    for (const bit of of) {
      if (typeof bit === "string") { parent.append(document.createTextNode(bit)); continue; }
      const u = bit.tag === "a" && web(bit.href);
      if (u) {
        const words = marked(el("span"), bit.of);
        const a = link(u, words.textContent);
        // The words as they were written, bold or code, unless link() showed the address in their place.
        if (a.textContent === words.textContent) a.replaceChildren(...words.childNodes);
        parent.append(a);
      } else if (!MARKS.has(bit.tag)) marked(parent, bit.of);
      else {
        const n = marked(el(bit.tag, { pre: "k-code", table: "k-table" }[bit.tag]), bit.of);
        if (bit.tag === "ol" && bit.start > 1) n.start = bit.start;
        if (bit.align) n.style.textAlign = bit.align;
        if ("checked" in bit) {
          n.className = "k-md-task";
          const box = el("input");
          Object.assign(box, { type: "checkbox", checked: bit.checked, disabled: true });
          n.prepend(box);
        }
        if (bit.tag === "table") {
          const wrap = el("div", "k-table-wrap");
          wrap.append(n);
          parent.append(wrap);
        } else parent.append(n);
      }
    }
    return parent;
  }

  // What was read before, as a widget draws the same words again each time it's refreshed.
  const readWords = new Map();

  // With `words`, it's been read already. If not, the text is there as it is until it has been.
  function markdown(source, words) {
    const known = words || readWords.get(source);
    if (known) return marked(el("div", "k-md"), known);
    const n = el("div", "k-md");
    n.append(el("p", null, source));
    if (!source.trim()) return n;
    // A page's key is known once it has loaded, which may be after its first widgets are drawn.
    Promise.resolve()
      .then(() => fetch("/api/markdown", {
        method: "POST",
        headers: { "content-type": "application/json", "x-assistant-key": pageKey },
        body: JSON.stringify({ text: source }),
      }))
      .then((r) => (r.ok ? r.json() : null))
      .then((read) => {
        if (!read?.words) return;
        if (readWords.size > 200) readWords.clear();
        readWords.set(source, read.words);
        marked(n, read.words);
        n.firstChild.remove();
      })
      .catch(() => {});
    return n;
  }

  function jsonNode(value, key, depth) {
    const name = key == null ? "" : `${key}: `;
    if (value && typeof value === "object" && depth < 8) {
      const entries = Object.entries(value).slice(0, 200);
      const d = el("details");
      d.open = depth < 2;
      d.append(el("summary", null, `${name}${Array.isArray(value) ? `[${entries.length}]` : `{${entries.length}}`}`));
      entries.forEach(([k, v]) => d.append(jsonNode(v, k, depth + 1)));
      return d;
    }
    return linked(el("div"), `${name}${JSON.stringify(value) ?? ""}`);
  }

  function labelled(control, label) {
    if (!label) {
      control.setAttribute("aria-label", control.placeholder || control.dataset.name);
      return control;
    }
    const wrap = el("label", "k-field-wrap");
    wrap.append(el("span", "k-label", shown(label)), control);
    return wrap;
  }

  // ---- What Whittle said: rows, text, a choice, or a change to agree to. ----
  const settledOf = (r) => ({ command: r.command, target: r.target, repo: r.repo, count: r.count });

  function result(ctx, p = {}) {
    const r = ctx.result;
    if (ctx.busy && !r) return C.skeleton({ lines: 3 });
    if (!r) return p.empty ? C.empty({ title: p.empty }) : el("div");
    const n = el("div", "k-stack k-gap-sm");

    if (r.status === "error") {
      n.append(C.alert({ title: "Nothing ran", text: r.why, tone: "danger" }));
      return n;
    }
    if (r.status === "choose") {
      const card = C.card({ title: "Which one?" }, () => []);
      const bar = el("div", "k-stack row wrap k-gap-sm");
      r.names.forEach((name) => {
        const b = C.button({ label: name, variant: "outline" }, null, {});
        b.onclick = () => ctx.run?.({ settle: { ...settledOf(r), [r.choosing]: name } });
        bar.append(b);
      });
      card.append(bar);
      n.append(card);
      return n;
    }
    if (r.status === "ask") {
      const card = C.card({ title: r.step != null ? `Step ${r.step} would change something. Run it?` : "This would change something. Run it?" }, () => []);
      card.classList.add("k-ask");
      card.append(C.code({ text: r.shown }));
      if (r.step != null) card.append(el("p", "k-meta", "Running it agrees to this step and any later one."));
      const bar = el("div", "k-stack row k-gap-sm");
      const yes = C.button({ label: "Run it", variant: "destructive" }, null, {});
      yes.onclick = () => ctx.run?.({ settle: settledOf(r), yes: true });
      const no = C.button({ label: "Don't", variant: "outline" }, null, {});
      no.onclick = () => ctx.set?.({ result: { status: "done", model: r.model, answer: "Nothing changed." } });
      bar.append(yes, no);
      card.append(bar);
      n.append(card);
      return n;
    }
    // A large model's answer: its words and what it drew.
    if (Array.isArray(r.tree)) {
      if (r.text) n.append(markdown(r.text));
      n.append(...draw(sameTree(ctx, r.tree), ctx, null));
      return n;
    }
    const rows = r.view && Array.isArray(r.view.rows) ? r.view.rows : [];
    n.append(rows.length ? C.list({ rows, search: true }, null, ctx) : linked(el("pre", "k-code"), r.output ?? r.answer ?? ""));
    n.append(el("p", "k-meta", r.shown ? `${r.model} ran: ${r.shown}` : `Answered by ${r.model}. Read it: small models get things wrong.`));
    return n;
  }

  // ---- Drawing a tree. Parts that read what changes are drawn again when it does. ----
  const LIVE_TYPES = new Set(["result", "updated"]);
  const reads = (node) => {
    if (!node || typeof node !== "object") return typeof node === "string" && /\{\{\s*(result|updated|busy)/.test(node);
    if (LIVE_TYPES.has(node.type)) return true;
    if (typeof node.each === "string" && /^(result|updated)/.test(node.each)) return true;
    if (typeof node.if === "string" && /^(result|updated|busy)/.test(node.if)) return true;
    return /\{\{\s*(result|updated|busy)/.test(JSON.stringify(node.props || {}));
  };

  function draw(nodes, ctx, watch) {
    const out = [];
    for (const node of Array.isArray(nodes) ? nodes : [nodes]) out.push(...part(node, ctx, watch));
    return out;
  }

  function part(node, ctx, watch) {
    if (watch && reads(node)) {
      const holder = el("div", "k-live");
      const redraw = () => holder.replaceChildren(...part(node, { ...watch.ctx(), ...scope(ctx, watch.ctx()) }, null));
      watch.parts.push(redraw);
      redraw();
      return [holder];
    }
    if (node == null) return [];
    if (typeof node === "string") return [document.createTextNode(shown(bind(node, ctx)))];
    if (node.each) {
      const items = get(ctx, node.each);
      if (!Array.isArray(items)) return [];
      const as = node.as || "item", index = node.index || "i";
      // Models are shown "row", and use it when they haven't said what to call one, too.
      const also = (item) => (node.as || "row" in ctx ? {} : { row: item });
      return rowsOf(items).flatMap((item, i) => draw(node.children || [], { ...ctx, ...also(item), [as]: item, [index]: i }, watch));
    }
    if (node.if) return draw(truthy(get(ctx, node.if)) ? node.children || [] : node.else || [], ctx, watch);
    const component = C[node.type];
    if (!component) return [el("p", "k-error", `No component called ${node.type}.`)];
    return [component(bind(node.props || {}, ctx), () => draw(node.children || [], ctx, watch), ctx, node, watch)];
  }

  // What an each put in scope stays in scope when its part is drawn again.
  const scope = (ctx, now) => Object.fromEntries(Object.entries(ctx).filter(([k]) => !(k in now)));

  // The first choice of request in a tree, if it has one.
  function choiceIn(nodes) {
    for (const node of [nodes].flat()) {
      if (!node || typeof node !== "object") continue;
      if (node.type === "choice") return list(node.props?.options).map((o) => o?.request).filter(Boolean);
      const found = choiceIn([node.children || [], node.else || []].flat());
      if (found) return found;
    }
    return null;
  }

  // ---- An app: draws its view, and runs it through whittle-assistant. ----
  function mount(root, view, options = {}) {
    const state = { result: options.result ?? null, updated: options.updated ?? null, busy: false };
    const watch = { parts: [], ctx: () => ({ ...base, ...state }) };
    const base = { app: options.app || {}, run, refresh: options.refresh || (() => run({ fresh: true })), set, choose, remember: options.remember };
    const choices = choiceIn(view);
    if (choices) base.chose = [chosen.get(options.remember)[ASKS], base.app.request].find((r) => choices.includes(r)) || choices[0];
    let busy = false, again = false, timer;

    // Another request is asked at once, or as soon as the one under way is back.
    function choose(request) {
      if (request === base.chose) return;
      base.chose = request;
      chosen.set(options.remember, ASKS, request);
      if (busy) again = true;
      else run({ fresh: true, input: request });
    }

    function set(change) {
      Object.assign(state, change);
      // The search field is the same one after, but taking it off the page takes the keyboard from it.
      const typing = document.activeElement?.closest?.(".k-sift") && root.contains(document.activeElement) ? document.activeElement : null;
      const from = typing?.type === "search" ? [typing.selectionStart, typing.selectionEnd] : null;
      watch.parts.forEach((redraw) => redraw());
      if (typing?.isConnected && document.activeElement !== typing) {
        typing.focus({ preventScroll: true });
        if (from) typing.setSelectionRange(...from);
      }
      root.querySelectorAll(".k-button").forEach((b) => (b.disabled = state.busy));
    }

    async function run(extra = {}) {
      if (!options.key || busy) return;
      const body = { ...options.params };
      if (!extra.fresh) root.querySelectorAll("[data-name]").forEach((f) => (body[f.dataset.name] = f.value));
      if (base.chose && base.app.block === "board") body.input = base.chose;
      if (extra.input) body.input = extra.input;
      if (extra.settle) body.settle = extra.settle;
      if (extra.yes) body.yes = true;
      busy = true;
      set({ busy: true });
      let reply;
      try {
        const res = await fetch(options.url || location.pathname + "/run", {
          method: "POST",
          headers: { "content-type": "application/json", "x-assistant-key": options.key },
          body: JSON.stringify(body),
        });
        if (res.status === 403) {
          // whittle-assistant started again with a new key; this page holds the old one.
          clearInterval(timer);
          reply = { status: "error", why: "whittle-assistant started again since this page opened. Reload the page." };
        } else reply = await res.json();
      } catch {
        reply = { status: "error", why: `whittle-assistant isn't running. Start it again: whittle-assistant open` };
      }
      busy = false;
      // What came back is for the request before: the one chosen since is asked now.
      if (again) { again = false; return run({ fresh: true, input: base.chose }); }
      if (reply.view && Array.isArray(reply.view.rows)) reply.view.rows = rowsOf(reply.view.rows);
      set({ busy: false, result: reply, updated: new Date().toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }) });
      options.done?.(reply, state.updated);
    }

    root.replaceChildren(...draw(view, watch.ctx(), watch));
    set({});

    // A board, or an answer with a command of its own, runs now and every so often; not while hidden, busy, or waiting for someone.
    // Hidden is the page in the background, or the board in a view that isn't shown.
    // Drawn again with an answer from `ran` (ms), it runs once that answer is due again.
    if (options.key && (base.app.block === "board" || (base.app.feed && base.app.every))) {
      const every = (Number(base.app.every) || 30) * 1000;
      const waiting = () => state.result && ["ask", "choose"].includes(state.result.status);
      const tick = () => { if (!busy && !waiting() && !document.hidden && !root.closest("[hidden]")) run({ fresh: true }); };
      const due = options.ran ? Math.max(0, options.ran + every - Date.now()) : 0;
      if (due) timer = setTimeout(() => { tick(); timer = setInterval(tick, every); }, due);
      else { run({ fresh: true }); timer = setInterval(tick, every); }
    }
    return { run, set, stop: () => clearInterval(timer), state };
  }

  // ---- On a Mac: the sidebar, menus, and what the app's menu bar does. ----

  function toggleSidebar() {
    const hidden = html.classList.toggle("no-rail");
    try { hidden ? localStorage.setItem("whittle-assistant-sidebar", "hidden") : localStorage.removeItem("whittle-assistant-sidebar"); } catch {}
    // The button pressed is gone now: the keyboard goes to the one in its place.
    const other = document.querySelector(hidden ? ".a-show-rail" : ".a-hide-rail");
    if (document.activeElement?.closest?.("[data-sidebar]") || document.activeElement === document.body) other?.focus({ focusVisible: false });
  }

  // A section of the sidebar, folded or not. What's chosen is kept, as the sidebar itself is.
  function foldSection(id, fold = !html.classList.contains(`fold-${id}`)) {
    html.classList.toggle(`fold-${id}`, fold);
    document.querySelector(`[data-section="${id}"]`)?.setAttribute("aria-expanded", String(!fold));
    try { fold ? localStorage.setItem(`whittle-assistant-fold-${id}`, "1") : localStorage.removeItem(`whittle-assistant-fold-${id}`); } catch {}
  }

  // A project's chats in the sidebar, folded or not, also kept. One that's open, or doing something, still shows.
  function foldProject(item, fold = !item.classList.contains("a-folded")) {
    item.classList.toggle("a-folded", fold);
    item.querySelector("[data-fold]")?.setAttribute("aria-expanded", String(!fold));
    const name = `whittle-assistant-fold-project-${item.dataset.project}`;
    try { fold ? localStorage.setItem(name, "1") : localStorage.removeItem(name); } catch {}
  }

  // A menu at a point. Items are { label, act, checked, disabled }, "-" for a line, or
  // { heading }. The arrows move in it, Return picks, Escape or a click outside closes it.
  let closeMenu = null;
  function menu(items, { x, y, closed }) {
    closeMenu?.();
    const back = document.activeElement;
    const n = el("div", "k-menu");
    n.setAttribute("role", "menu");
    for (const item of items) {
      if (!item) continue;
      if (item === "-") { n.append(el("hr")); continue; }
      if (item.heading) { n.append(el("p", null, item.heading)); continue; }
      const b = el("button", null, item.label);
      b.type = "button";
      b.disabled = !!item.disabled;
      b.setAttribute("role", item.checked == null ? "menuitem" : "menuitemradio");
      if (item.checked != null) b.setAttribute("aria-checked", String(item.checked));
      b.onpointermove = () => b.focus();
      b.onclick = () => { close(); item.act(); };
      n.append(b);
    }
    const rows = () => [...n.querySelectorAll("button:not(:disabled)")];
    const outside = (e) => { if (!n.contains(e.target)) close(false); };
    function close(refocus = true) {
      closeMenu = null;
      n.remove();
      document.removeEventListener("pointerdown", outside, true);
      removeEventListener("blur", close);
      if (refocus) back?.focus?.({ focusVisible: false });
      closed?.();
    }
    n.onkeydown = (e) => {
      const all = rows(), i = all.indexOf(document.activeElement);
      const to = { ArrowDown: i + 1, ArrowUp: i < 0 ? all.length - 1 : i - 1, Home: 0, End: all.length - 1 }[e.key];
      if (to != null) { e.preventDefault(); all[(to + all.length) % all.length]?.focus(); }
      else if (e.key === "Escape" || e.key === "Tab") { e.preventDefault(); e.stopPropagation(); close(); }
    };
    n.oncontextmenu = (e) => e.preventDefault();
    n.tabIndex = -1;
    document.body.append(n);
    const box = n.getBoundingClientRect();
    n.style.left = `${Math.max(6, Math.min(x, innerWidth - box.width - 6))}px`;
    n.style.top = `${Math.max(6, y + box.height > innerHeight - 6 ? Math.min(y, innerHeight - 6) - box.height : y)}px`;
    n.focus({ preventScroll: true });
    document.addEventListener("pointerdown", outside, true);
    addEventListener("blur", close);
    closeMenu = close;
  }

  // What the app's menu bar asks for, by name (main.rs calls WhittleMenu). The
  // assistant's own page replaces the ones it does without loading a page.
  const commands = {
    chat: () => location.assign("/chat"),
    "new-chat": () => location.assign("/chat/new"),
    "new-widget": () => location.assign("/chat/new#new-widget"),
    "new-panel": () => location.assign("/#new-panel"),
    components: () => location.assign("/kit"),
    scheduled: () => location.assign("/scheduled"),
    refresh: () => { const b = document.getElementById("w-refresh"); b ? b.click() : location.reload(); },
    sidebar: toggleSidebar,
  };
  window.WhittleMenu = (name) => commands[name]?.();

  if (onMac) {
    // A window that isn't in front goes quiet, as every Mac window does.
    const front = () => html.classList.toggle("inactive", !document.hasFocus());
    addEventListener("focus", front);
    addEventListener("blur", front);
    document.addEventListener("DOMContentLoaded", front);
    document.addEventListener("click", (e) => { if (e.target.closest("[data-sidebar]")) toggleSidebar(); });
    // In the app there's no page to reload or inspect: the web view's own menu only shows for text.
    if (inMacApp) document.addEventListener("contextmenu", (e) => {
      const a = e.target.closest("a.k-link");
      if (a && !e.defaultPrevented && !String(getSelection())) { e.preventDefault(); return menu(linkItems(a), { x: e.clientX, y: e.clientY }); }
      if (!e.target.closest("input, textarea") && !String(getSelection())) e.preventDefault();
    });
  }
  document.addEventListener("click", (e) => { const s = e.target.closest("[data-section]"); if (s) foldSection(s.dataset.section); });
  document.addEventListener("click", (e) => { const f = e.target.closest("[data-fold]"); if (f) foldProject(f.closest("[data-project]")); });
  // The app's window shows only the assistant's pages, so the server opens links for it.
  let pageKey;
  if (inMacApp) document.addEventListener("click", async (e) => {
    const a = e.target.closest("a.k-link");
    // A page of the assistant's own opens here.
    if (!a || a.origin === location.origin) return;
    e.preventDefault();
    const res = await fetch("/api/open", {
      method: "POST",
      headers: { "content-type": "application/json", "x-assistant-key": pageKey },
      body: JSON.stringify({ url: a.href }),
    }).catch(() => null);
    if (!res?.ok && !a.nextElementSibling?.matches(".k-link-why")) a.after(el("span", "k-meta k-link-why", " Couldn't open it. Reload the page and try again."));
  });
  // Settings is another window, or another tab: its choice of theme shows here too.
  addEventListener("storage", (e) => { if (e.key === THEME_KEY) theme.apply(); });

  window.WhittleKit = { mount, linked, linkItems, theme, el, menu, foldSection, commands, components: C };

  // Pages describe themselves in <script type="application/json" id="kit-data">.
  document.addEventListener("DOMContentLoaded", () => {
    theme.apply();
    document.querySelectorAll(".a-rail [data-project]").forEach((p) => {
      try { if (localStorage.getItem(`whittle-assistant-fold-project-${p.dataset.project}`)) foldProject(p, true); } catch {}
    });
    document.querySelectorAll("[data-section]").forEach((s) => s.setAttribute("aria-expanded", String(!html.classList.contains(`fold-${s.dataset.section}`))));
    document.querySelectorAll("[data-kit-theme]").forEach((slot) => slot.replaceChildren(C.theme()));
    const data = document.getElementById("kit-data");
    if (!data) return;
    const page = JSON.parse(data.textContent);
    pageKey = page.key ?? page.assistant?.key ?? page.whittle?.key;
    if (page.app) mount(document.getElementById("app"), page.app.view, {
      app: page.app,
      key: page.key,
      remember: page.app.name,
      result: page.app.answer,
      refresh: page.app.block === "answer" && !page.app.feed ? () => location.assign(`/chat?ask=${encodeURIComponent(`@${page.app.name} refresh`)}`) : null,
    });
    if (page.gallery) {
      page.gallery.forEach((item, i) => {
        const slot = document.getElementById(`ex-${i}`);
        if (slot) mount(slot, item.view, { app: { name: "gallery", block: "ask" }, result: item.result });
      });
    }
  });
})();
