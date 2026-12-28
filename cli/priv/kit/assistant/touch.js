  // A sheet from the bottom of the screen, the phone's way of offering actions. Resolves when it's gone.
  function sheet(title, fill) {
    const back = el("div", "a-sheet-back");
    const s = el("div", "a-sheet");
    s.setAttribute("role", "dialog");
    s.setAttribute("aria-modal", "true");
    s.setAttribute("aria-label", title);
    s.append(el("div", "a-sheet-handle"), el("h2", "a-sheet-title", title));
    let closed;
    const done = new Promise((r) => { closed = r; });
    const close = async () => {
      if (!s.isConnected) return;
      s.classList.add("a-out");
      back.classList.add("a-out");
      await new Promise((r) => setTimeout(r, still() ? 0 : 180));
      back.remove();
      closed();
    };
    fill(s, close);
    s.append(button("Cancel", "ghost a-sheet-cancel", close));
    back.onclick = (e) => { if (e.target === back) close(); };
    back.append(s);
    document.body.append(back);
    // Swiping it down closes it.
    let y0 = null;
    s.addEventListener("touchstart", (e) => { y0 = e.touches[0].clientY; }, { passive: true });
    s.addEventListener("touchmove", (e) => {
      const dy = e.touches[0].clientY - y0;
      if (dy > 0) s.style.transform = `translateY(${dy}px)`;
    }, { passive: true });
    s.addEventListener("touchend", (e) => {
      const dy = e.changedTouches[0].clientY - y0;
      s.style.transform = "";
      if (dy > 80) close();
    });
    return { close, done };
  }

  // A row in a sheet: a full-width button, red for removing.
  const row = (label, onclick, cls = "") => button(label, `ghost a-sheet-row ${cls}`, onclick);

  // A row that asks once more before it does something that can't be undone.
  function sureRow(label, ask, act) {
    const b = row(label, () => {
      if (b.dataset.sure) return act();
      b.dataset.sure = "1";
      b.textContent = ask;
      b.classList.add("a-sure-row");
    }, "a-danger");
    return b;
  }

  function widgetSheet(w) {
    sheet(w.title, (s, close) => {
      if (repeats(w)) {
        const often = [...(w.feed ? [[0, "Off"]] : []), [60, "1 min"], [300, "5 min"], [900, "15 min"], [3600, "1 h"]];
        if (w.every && !often.some(([t]) => t === w.every)) often.push([w.every, lasting(w.every)]);
        const seg = el("div", "a-seg");
        seg.setAttribute("role", "radiogroup");
        seg.setAttribute("aria-label", "Asks again every");
        often.sort((a, b) => a[0] - b[0]).forEach(([t, label]) => {
          const b = button(label, "ghost", async () => {
            seg.querySelectorAll("button").forEach((x) => x.setAttribute("aria-checked", String(x === b)));
            await setEvery(w, t);
          }, { role: "radio", "aria-checked": String(t === (w.every || 0)) });
          seg.append(b);
        });
        s.append(el("p", "a-sheet-label", "Asks again every"), seg);
      }
      s.append(
        titleField(w),
        row("Change it in the chat", () => { close(); change(w.name); }),
        w.block === "answer" && !w.feed ? row("Refresh on a timer", () => { close(); timed(w.name); }) : "",
        row("Hide it here", () => { close(); toggle(w); }),
        sureRow("Remove", "Tap again to remove it from every panel", async () => { await close(); await remove(w, { asked: true }); }),
      );
    });
  }

  // Holding a panel's name: rename it, bring back what's hidden on it, or remove it.
  function holdChip(b, p) {
    let timer = null;
    b.addEventListener("touchstart", () => { timer = setTimeout(() => { timer = "fired"; panelSheet(p); }, 450); }, { passive: true });
    const stop = () => { if (timer !== "fired") clearTimeout(timer); };
    b.addEventListener("touchmove", stop, { passive: true });
    b.addEventListener("touchend", (e) => { if (timer === "fired") e.preventDefault(); stop(); timer = null; });
    b.addEventListener("contextmenu", (e) => e.preventDefault());
  }

  async function panelSheet(p) {
    if (p.id !== panel.id) await open(p.id);
    sheet(panel.name, (s, close) => {
      const form = el("form", "a-sheet-form");
      const input = el("input", "k-input");
      input.value = panel.name;
      input.maxLength = 40;
      input.setAttribute("aria-label", "The panel's name");
      form.append(input, button("Rename", "outline", null, { type: "submit" }));
      form.onsubmit = async (e) => {
        e.preventDefault();
        const name = input.value.trim();
        if (name && name !== panel.name) await save({ name });
        close();
      };
      s.append(form);
      const off = widgets.filter((x) => x.hidden);
      if (off.length) {
        s.append(el("p", "a-sheet-label", "Hidden here"));
        off.forEach((w) => s.append(row(`Show ${w.title}`, () => { close(); toggle(w); })));
      }
      if (panels.length > 1) s.append(sureRow("Remove this panel", widgets.length ? `Tap again: its widgets move to ${panels.find((x) => x.id !== panel.id).name}` : "Tap again to remove it", async () => { await close(); await removePanel({ asked: true }); }));
    });
  }

  // Swiping across a panel goes to the next or previous one.
  function swipePanels(area) {
    let start = null;
    area.addEventListener("touchstart", (e) => { start = e.touches.length === 1 ? { x: e.touches[0].clientX, y: e.touches[0].clientY, t: Date.now() } : null; }, { passive: true });
    area.addEventListener("touchend", (e) => {
      if (!start || holding || view !== "panel" || editing) return;
      const t = e.changedTouches[0];
      const dx = t.clientX - start.x, dy = t.clientY - start.y;
      start = null;
      if (Math.abs(dx) < 70 || Math.abs(dx) < Math.abs(dy) * 1.8 || panels.length < 2) return;
      const i = panels.findIndex((p) => p.id === panel.id);
      const next = panels[(i + (dx < 0 ? 1 : -1) + panels.length) % panels.length];
      open(next.id);
    });
  }

  // Drags a card by its grip with a mouse-less pointer (HTML drag and drop is mouse-only on phones).
  function touchDrag(e, n, w) {
    e.preventDefault();
    const grip = e.currentTarget;
    try { grip.setPointerCapture(e.pointerId); } catch {}
    const start = e.clientY, startX = e.clientX;
    let over = null;
    n.classList.add("a-dragging", "a-lifted");

    const under = (x, y) => {
      n.style.pointerEvents = "none";
      const hit = document.elementFromPoint(x, y);
      n.style.pointerEvents = "";
      return hit?.closest(".a-widget:not(.a-lifted), .a-chip[data-panel]");
    };
    const mark = (t) => {
      if (over === t) return;
      over?.classList.remove("a-over");
      over = t;
      over?.classList.add("a-over");
    };

    grip.onpointermove = (m) => {
      n.style.transform = `translate(${m.clientX - startX}px, ${m.clientY - start}px)`;
      const t = under(m.clientX, m.clientY);
      mark(t && !(t.dataset.panel === panel.id) ? t : null);
    };
    grip.onpointerup = grip.onpointercancel = async (u) => {
      grip.onpointermove = grip.onpointerup = grip.onpointercancel = null;
      n.style.transform = "";
      n.classList.remove("a-dragging", "a-lifted");
      const t = over;
      mark(null);
      if (!t || u.type === "pointercancel") return;
      if (t.dataset.panel) return moveTo(w, t.dataset.panel);
      const box = t.getBoundingClientRect();
      await move(w.name, t.dataset.name, u.clientY > box.top + box.height / 2);
    };
  }
