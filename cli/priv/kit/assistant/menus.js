  // Everything a widget can do, without going into edit mode.
  function widgetMenu(w, n, x, y, link) {
    const names = Object.entries(sizes?.named || {});
    const others = panels.filter((p) => p.id !== panel.id);
    n.classList.add("a-menu-open");
    WhittleKit.menu([
      ...(link ? [...WhittleKit.linkItems(link), "-"] : []),
      { heading: `Answered by ${w.model === "large" ? "the large model" : w.model}` },
      repeats(w) && { label: "Refresh", act: () => mounted.get(w.name)?.run({ fresh: true }) },
      w.block === "answer" && !w.feed && { label: "Refresh on a Timer…", act: () => timed(w.name) },
      { label: "Open", act: () => location.assign(`/w/${encodeURIComponent(w.name)}`) },
      { label: "Change in Chat…", act: () => change(w.name) },
      "-",
      ...names.map(([name, size]) => ({ label: name[0].toUpperCase() + name.slice(1), checked: size === `${w.columns}x${w.rows}`, act: () => save({ sizes: { [w.name]: size } }) })),
      "-",
      ...others.slice(0, 8).map((p) => ({ label: `Move to ${p.name}`, act: () => moveTo(w, p.id) })),
      others.length > 0 && "-",
      { label: "Hide", act: () => toggle(w) },
      { label: "Remove…", act: () => remove(w) },
    ], { x, y, closed: () => n.classList.remove("a-menu-open") });
  }

  function edit(on = !editing) {
    editing = on;
    setEditing();
    drawPanel();
  }

  // The sidebar's menu for a panel. Its name is changed in edit mode, where its field is.
  async function panelMenu(p, x, y) {
    WhittleKit.menu([
      { label: "Rename…", act: async () => { if (p.id !== panel.id || view !== "panel") await open(p.id); edit(true); $("panel-name")?.select(); } },
      ...moves(p.project, (id) => movePanel(p, id)),
      { label: "Remove…", disabled: panels.length < 2, act: async () => { if (p.id !== panel.id || view !== "panel") await open(p.id); await removePanel(); } },
    ], { x, y });
  }

  // The panel before or after this one, round to the other end.
  function step(by) {
    const i = panels.findIndex((p) => p.id === panel.id);
    open(panels[(i + by + panels.length) % panels.length].id);
  }

  // In edit mode: where it goes, how wide, which panel, and changing or removing it.
  function tools(w) {
    const bar = el("div", "a-tools");
    const i = widgets.indexOf(w);

    // Its size: columns of the panel's 6, and rows.
    const cols = choice(`How many columns ${w.title} takes`, range(sizes?.columns || 6).map((c) => [c, `${c} ${c === 1 ? "column" : "columns"}`]), w.columns);
    const rows = choice(`How many rows ${w.title} takes`, range(sizes?.rows || 3).map((r) => [r, `${r} ${r === 1 ? "row" : "rows"}`]), w.rows);
    cols.onchange = rows.onchange = () => save({ sizes: { [w.name]: `${cols.value}x${rows.value}` } }, w.name);

    const earlier = button("Earlier", "ghost", () => move(w.name, widgets[i - 1].name), { "aria-label": `Move ${w.title} earlier` });
    const later = button("Later", "ghost", () => move(w.name, widgets[i + 1].name, true), { "aria-label": `Move ${w.title} later` });
    earlier.disabled = i === 0;
    later.disabled = i === widgets.length - 1;
    bar.append(titleField(w), earlier, later, cols, rows);

    // How often it runs again.
    if (repeats(w)) {
      const often = [[10, "10 s"], [30, "30 s"], [60, "1 min"], [300, "5 min"], [600, "10 min"], [900, "15 min"], [3600, "1 h"]];
      if (w.every && !often.some(([s]) => s === w.every)) often.push([w.every, lasting(w.every)]);
      const every = choice(`How often ${w.title} runs again`, [...(w.feed ? [[0, "Only when asked"]] : []), ...often.sort((a, b) => a[0] - b[0]).map(([s, t]) => [s, `Every ${t}`])], w.every || 0);
      every.onchange = () => setEvery(w, Number(every.value));
      bar.append(every);
    }

    if (panels.length > 1) {
      const to = el("select", "k-select a-size");
      to.setAttribute("aria-label", `Move ${w.title} to another panel`);
      const stay = el("option", null, `On ${panel.name}`);
      stay.value = "";
      to.append(stay, ...panels.filter((p) => p.id !== panel.id).map((p) => { const o = el("option", null, `Move to ${p.name}`); o.value = p.id; return o; }));
      to.onchange = () => to.value && moveTo(w, to.value);
      bar.append(to);
    }

    bar.append(
      button(w.hidden ? "Show" : "Hide", "ghost", () => toggle(w)),
      button("Change in chat", "ghost", () => change(w.name)),
      button("Remove", "ghost a-danger", () => remove(w)),
    );
    return bar;
  }

  // The widget's title, changed where it is: Return or leaving the field saves it.
  function titleField(w) {
    const input = el("input", "k-input a-title-field");
    input.value = w.title;
    input.maxLength = 80;
    input.setAttribute("aria-label", `Title of ${w.title}`);
    input.onchange = () => retitle(w, input);
    input.onkeydown = (e) => {
      if (e.key === "Enter") { e.preventDefault(); input.blur(); }
      if (e.key === "Escape") { input.value = w.title; input.blur(); }
    };
    return input;
  }

  async function retitle(w, input) {
    const title = input.value.trim();
    if (!title || title === w.title) { input.value = w.title; return; }
    try {
      await api("PUT", `/api/widgets/${encodeURIComponent(w.name)}/title`, { title });
      await reload();
    } catch (error) {
      input.value = w.title;
      notice(error.message);
    }
  }

  function choice(label, options, value) {
    const s = el("select", "k-select a-size");
    s.setAttribute("aria-label", label);
    options.forEach(([v, text]) => { const o = el("option", null, text); o.value = String(v); s.append(o); });
    s.value = String(value);
    return s;
  }

  function range(n) {
    return Array.from({ length: n }, (_, i) => i + 1);
  }

  async function setEvery(w, seconds) {
    try {
      await api("PUT", `/api/widgets/${encodeURIComponent(w.name)}/every`, { every: seconds });
      await reload();
      document.querySelector(`.a-widget[data-name="${CSS.escape(w.name)}"] .a-tools select[aria-label^="How often"]`)?.focus();
    } catch (error) {
      notice(error.message);
    }
  }

  // In edit mode, above the widgets: the panel's name, and removing it.
  function settings() {
    const n = el("div", "a-settings");
    const field = el("div", "a-field");
    const label = el("label", "k-label", "Name");
    const input = el("input", "k-input a-rename");
    input.id = "panel-name";
    label.htmlFor = input.id;
    input.value = panel.name;
    input.maxLength = 40;
    input.onchange = async () => {
      const name = input.value.trim();
      if (!name || name === panel.name) { input.value = panel.name; return; }
      await save({ name });
      document.title = `${panel.name} · Whittle Assistant`;
      refreshPins();
    };
    input.onkeydown = (e) => { if (e.key === "Enter") { e.preventDefault(); input.blur(); } };
    field.append(label, input);
    n.append(field);
    if (panels.length > 1) n.append(button("Remove panel", "ghost a-danger", removePanel));
    return n;
  }

  async function removePanel({ asked = false } = {}) {
    const to = panels.find((p) => p.id !== panel.id);
    const first = panels[0].id === panel.id ? to : panels[0];
    const what = widgets.length ? ` Its ${widgets.length === 1 ? "widget moves" : `${widgets.length} widgets move`} to ${first.name}.` : "";
    if (!asked && !(await sure(`Remove ${panel.name}?`, what.trim(), "Remove"))) return;
    try {
      const reply = await api("DELETE", `/api/panels/${encodeURIComponent(panel.id)}`);
      await open(reply.panels[0].id);
    } catch (error) {
      notice(error.message);
    }
  }

  // ---- By touch: hold a widget to lift it, then drag it or let go for its actions ----

  const still = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
  const EASE = "cubic-bezier(0.16, 1, 0.3, 1)";
  let holding = false;
