  // Picking it up anywhere but on a control, or on text someone may want to copy, lifts a
  // copy that follows the pointer, and leaves its place in the grid, which moves as the
  // others make room. Dropped on a panel in the sidebar, it goes there. Escape puts it back.
  function dragTile(n, w) {
    n.querySelector(".a-widget-title a").draggable = false;
    resizeTile(n, w);
    n.addEventListener("pointerdown", (e) => {
      if (e.button !== 0 || e.ctrlKey || e.target.closest(TEXT)) return;
      const grid = $("panel"), pane = $("view-panel");
      const from = { x: e.clientX, y: e.clientY };
      const tiles = () => [...grid.querySelectorAll(".a-widget")];
      const before = tiles();
      let ghost = null, grab, at = from, over = null, settled = 0, scroller;

      const lift = () => {
        const r = n.getBoundingClientRect();
        grab = { x: from.x - r.left, y: from.y - r.top };
        ghost = n.cloneNode(true);
        ghost.classList.add("a-ghost");
        ghost.setAttribute("aria-hidden", "true");
        Object.assign(ghost.style, { width: `${r.width}px`, height: `${r.height}px`, left: `${r.left}px`, top: `${r.top}px` });
        document.body.append(ghost);
        n.classList.add("a-slot");
        document.body.classList.add("a-moving");
        // Held near the top or the bottom, the panel scrolls under it.
        scroller = setInterval(() => {
          const box = pane.getBoundingClientRect();
          if (at.x < box.left) return;
          if (at.y < box.top + 70) pane.scrollTop -= 10;
          else if (at.y > box.bottom - 50) pane.scrollTop += 10;
        }, 16);
      };

      const move = (m) => {
        at = { x: m.clientX, y: m.clientY };
        if (!ghost) {
          if (Math.hypot(at.x - from.x, at.y - from.y) < 5) return;
          lift();
        }
        ghost.style.transform = `translate(${at.x - from.x}px, ${at.y - from.y}px) scale(1.02)`;
        const hit = document.elementFromPoint(at.x, at.y);
        const row = hit?.closest(".a-rail a[data-panel]");
        const to = row && row.dataset.panel !== panel.id ? row : null;
        if (to !== over) { over?.classList.remove("a-over"); over = to; over?.classList.add("a-over"); }
        ghost.classList.toggle("a-leaving", !!over);
        // While the others are still moving out of the way, where they are says nothing.
        if (over || performance.now() < settled) return;
        const t = hit?.closest("#panel .a-widget");
        const all = tiles();
        let change = null;
        if (t && t !== n) {
          // Past the middle of the one it's over, in the direction it came from.
          const a = n.getBoundingClientRect(), b = t.getBoundingClientRect();
          const beside = a.top < b.bottom - 8 && b.top < a.bottom - 8;
          const past = beside ? at.x > b.left + b.width / 2 : at.y > b.top + b.height / 2;
          const later = all.indexOf(n) < all.indexOf(t);
          if (later && past) change = () => t.after(n);
          else if (!later && !past) change = () => t.before(n);
        } else if (!t && hit && pane.contains(hit)) {
          const last = all.at(-1), b = last.getBoundingClientRect();
          if (last !== n && (at.y > b.bottom || (at.y > b.top && at.x > b.right))) change = () => last.after(n);
        }
        if (change) {
          flip(all.filter((x) => x !== n), change);
          settled = performance.now() + (still() ? 0 : 200);
        }
      };

      const finish = async (cancelled) => {
        removeEventListener("pointermove", move);
        removeEventListener("pointerup", up);
        removeEventListener("pointercancel", cancel);
        removeEventListener("blur", cancel);
        removeEventListener("keydown", key, true);
        if (!ghost) return;
        clearInterval(scroller);
        document.body.classList.remove("a-moving");
        // Letting go over its title isn't a click on it.
        const stop = (c) => { c.preventDefault(); c.stopPropagation(); };
        addEventListener("click", stop, true);
        setTimeout(() => removeEventListener("click", stop, true), 0);
        const target = over;
        over?.classList.remove("a-over");
        const land = async (r, small) => {
          const g = ghost.getBoundingClientRect();
          if (!still()) await ghost.animate(
            [{ transform: ghost.style.transform }, { transform: `translate(${r.left - g.left + (at.x - from.x) + (small ? r.width / 2 - g.width / 2 : 0)}px, ${r.top - g.top + (at.y - from.y) + (small ? r.height / 2 - g.height / 2 : 0)}px) scale(${small ? 0.1 : 1})`, opacity: small ? 0 : 1 }],
            { duration: 200, easing: EASE },
          ).finished.catch(() => {});
          ghost.remove();
          n.classList.remove("a-slot");
        };
        if (target && !cancelled) {
          await land(target.getBoundingClientRect(), true);
          return moveTo(w, target.dataset.panel);
        }
        if (cancelled) flip(tiles().filter((x) => x !== n), () => grid.append(...before));
        await land(n.getBoundingClientRect(), false);
        const order = tiles().map((x) => x.dataset.name);
        if (cancelled || order.join("\n") === before.map((x) => x.dataset.name).join("\n")) return;
        // Hidden ones aren't on the page outside edit mode: they stay last.
        await save({ order: [...order, ...widgets.map((x) => x.name).filter((name) => !order.includes(name))] });
      };
      const up = () => finish(false);
      const cancel = () => finish(true);
      const key = (k) => { if (k.key === "Escape" && ghost) { k.preventDefault(); k.stopPropagation(); finish(true); } };
      addEventListener("pointermove", move);
      addEventListener("pointerup", up);
      addEventListener("pointercancel", cancel);
      addEventListener("blur", cancel);
      addEventListener("keydown", key, true);
    });
  }

  // Its corner, dragged, takes more or fewer of the panel's columns and rows. The menu
  // has the sizes by name, for the keyboard.
  function resizeTile(n, w) {
    const corner = el("div", "a-resize");
    corner.title = "Drag to resize";
    corner.setAttribute("aria-hidden", "true");
    n.append(corner);
    corner.addEventListener("pointerdown", (e) => {
      if (e.button !== 0) return;
      e.preventDefault();
      const grid = $("panel"), box = grid.getBoundingClientRect(), r = n.getBoundingClientRect();
      const style = getComputedStyle(grid), gap = parseFloat(style.columnGap) || 0;
      const most = { c: sizes?.columns || 6, r: sizes?.rows || 3 };
      const column = (box.width + gap) / most.c, high = parseFloat(style.getPropertyValue("--a-row")) + gap;
      const off = { x: r.right - e.clientX, y: r.bottom - e.clientY };
      const clamp = (v, max) => Math.max(1, Math.min(max, Math.round(v)));
      let size = `${w.columns}x${w.rows}`;
      const set = (c, rows) => { n.style.setProperty("--c", c); n.style.setProperty("--cm", c); n.style.setProperty("--r", rows); };
      corner.setPointerCapture(e.pointerId);
      n.classList.add("a-resizing");
      corner.onpointermove = (m) => {
        const c = clamp((m.clientX + off.x - r.left + gap) / column, most.c);
        const rows = clamp((m.clientY + off.y - r.top + gap) / high, most.r);
        if (`${c}x${rows}` === size) return;
        size = `${c}x${rows}`;
        flip([...grid.querySelectorAll(".a-widget")].filter((x) => x !== n), () => set(c, rows));
      };
      const done = (keep) => {
        corner.onpointermove = corner.onpointerup = corner.onpointercancel = null;
        n.classList.remove("a-resizing");
        if (!keep) set(w.columns, w.rows);
        else if (size !== `${w.columns}x${w.rows}`) save({ sizes: { [w.name]: size } });
      };
      corner.onpointerup = () => done(true);
      corner.onpointercancel = () => done(false);
    });
  }
