  // Moves what changed place smoothly instead of jumping: where each was, the change, then from there to here.
  function flip(nodes, change) {
    const before = new Map(nodes.map((x) => [x, x.getBoundingClientRect()]));
    change();
    if (still()) return;
    nodes.forEach((x) => {
      const a = before.get(x), b = x.getBoundingClientRect();
      const dx = a.left - b.left, dy = a.top - b.top;
      if (dx || dy) x.animate([{ transform: `translate(${dx}px, ${dy}px)` }, { transform: "none" }], { duration: 260, easing: EASE });
    });
  }

  // Holding a widget a moment lifts it. Moving then drags it: over other widgets they make room,
  // over a panel's name it goes to that panel. Letting go without moving opens its actions.
  function hold(n, w) {
    let timer = null, from = null, lifted = false, drag = null;
    const reset = () => { clearTimeout(timer); timer = null; };
    n.addEventListener("touchstart", (e) => {
      if (e.touches.length !== 1 || e.target.closest("button, a, select, input")) return;
      const t = e.touches[0];
      from = { x: t.clientX, y: t.clientY };
      timer = setTimeout(() => {
        timer = null;
        lifted = holding = true;
        n.classList.add("a-held");
        $("panel").classList.add("a-holding");
      }, 380);
    }, { passive: true });
    n.addEventListener("touchmove", (e) => {
      const t = e.touches[0];
      const moved = Math.hypot(t.clientX - from.x, t.clientY - from.y);
      if (timer && moved > 8) return reset();
      if (!lifted) return;
      e.preventDefault();
      if (!drag && moved > 6) drag = startDrag(n, w, from);
      drag?.move(t.clientX, t.clientY);
    }, { passive: false });
    const end = (e) => {
      reset();
      if (!lifted) return;
      lifted = false;
      $("panel").classList.remove("a-holding");
      n.classList.remove("a-held");
      if (drag) { const d = drag; drag = null; d.drop(e.type === "touchcancel"); }
      else if (e.type !== "touchcancel") widgetSheet(w);
      setTimeout(() => { holding = false; }, 50);
    };
    n.addEventListener("touchend", end);
    n.addEventListener("touchcancel", end);
    n.addEventListener("contextmenu", (e) => e.preventDefault());
  }

  function startDrag(n, w, from) {
    const grid = $("panel");
    const others = () => [...grid.querySelectorAll(".a-widget")].filter((x) => x !== n);
    const first = n.getBoundingClientRect();
    const grab = { x: from.x - first.left, y: from.y - first.top };
    let tx = 0, ty = 0, chip = null;
    n.classList.add("a-dragging");

    const place = (x, y) => {
      const r = n.getBoundingClientRect();
      tx = x - grab.x - (r.left - tx);
      ty = y - grab.y - (r.top - ty);
      n.style.transform = `translate(${tx}px, ${ty}px) scale(1.03)`;
    };
    const under = (x, y) => {
      n.style.visibility = "hidden";
      const hit = document.elementFromPoint(x, y);
      n.style.visibility = "";
      return hit?.closest(".a-widget, .a-chip[data-panel]");
    };

    return {
      move(x, y) {
        const t = under(x, y);
        const to = t?.dataset.panel && t.dataset.panel !== panel.id ? t : null;
        if (chip !== to) { chip?.classList.remove("a-over"); chip = to; chip?.classList.add("a-over"); }
        n.classList.toggle("a-leaving", !!chip);
        if (t && t.classList.contains("a-widget") && t !== n) {
          const box = t.getBoundingClientRect();
          const after = y > box.top + box.height / 2;
          if ((after ? t.nextElementSibling : t.previousElementSibling) !== n)
            flip(others(), () => (after ? t.after(n) : t.before(n)));
        }
        place(x, y);
        // Near the top or bottom, the panel scrolls with the finger.
        if (y < 90) scrollBy(0, -12);
        else if (y > innerHeight - 140) scrollBy(0, 12);
      },
      async drop(cancelled) {
        n.classList.remove("a-dragging", "a-leaving");
        const to = chip;
        chip?.classList.remove("a-over");
        if (to && !cancelled) {
          const c = to.getBoundingClientRect(), r = n.getBoundingClientRect();
          const dx = c.left + c.width / 2 - (r.left + r.width / 2), dy = c.top + c.height / 2 - (r.top + r.height / 2);
          const go = still() ? null : n.animate([{ transform: n.style.transform, opacity: 1 }, { transform: `translate(${tx + dx}px, ${ty + dy}px) scale(.2)`, opacity: 0 }], { duration: 240, easing: "ease-in", fill: "forwards" });
          if (go) await go.finished.catch(() => {});
          return moveTo(w, to.dataset.panel);
        }
        const settle = still() ? null : n.animate([{ transform: n.style.transform }, { transform: "none" }], { duration: 220, easing: EASE });
        n.style.transform = "";
        if (settle) await settle.finished.catch(() => {});
        const order = [...grid.querySelectorAll(".a-widget")].map((x) => x.dataset.name);
        const hidden = widgets.filter((x) => x.hidden).map((x) => x.name);
        if (cancelled || order.join() === widgets.filter((x) => !x.hidden).map((x) => x.name).join()) return;
        await save({ order: [...order, ...hidden] });
      },
    };
  }
