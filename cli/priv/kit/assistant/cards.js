  // The pictures its tools have given so far, above the waiting line of the chat that's open.
  function placePictures(list) {
    const line = $("log").querySelector(".a-waiting"), id = thread ? here()?.id : chat;
    if (!line) return;
    for (const step of list) {
      if (step.chat !== id || $("log").querySelector(`[data-picture="${CSS.escape(step.files[0].id)}"]`)) continue;
      line.before(pictureCard(step));
      if (following) toEnd();
    }
  }

  // The questions of the chat that's open, above its waiting line.
  function placeAsks() {
    const line = $("log").querySelector(".a-waiting");
    if (!line) return;
    const id = thread ? here()?.id : chat;
    for (const { chat: of, card } of asking.values()) {
      // One that's been answered is kept with the question, which draws it when the chat is opened.
      if (of !== id || card.isConnected || card.dataset.answered) continue;
      line.before(card);
      if (following) toEnd();
      else card.scrollIntoView({ block: "nearest" });
    }
  }

  // A picture of a widget for the large model, which is drawing it blind otherwise: the
  // widget off screen, at the size it has on a panel, copied with the styles it ended up
  // with into an SVG, which a canvas turns into a PNG. Nothing leaves the page but that.
  async function photograph({ widget, view: tree, result }) {
    const pane = $("view-panel").cloneNode(false), grid = el("div", "a-grid");
    pane.removeAttribute("id");
    pane.hidden = false;
    pane.inert = true;
    pane.classList.add("a-stage");
    pane.style.width = `${$("view-panel").parentElement.clientWidth}px`;
    const n = el("section", "k-card a-widget"), head = el("div", "a-widget-head"), body = el("div", "k-root a-widget-body");
    n.style.setProperty("--c", widget.columns);
    n.style.setProperty("--cm", Math.max(widget.columns, 3));
    n.style.setProperty("--r", widget.rows);
    head.append(el("h2", "a-widget-title", widget.title));
    n.append(head, body);
    grid.append(n);
    pane.append(grid);
    $("view-panel").after(pane);
    try {
      // With no key it only draws: it can't run anything.
      WhittleKit.mount(body, tree, { app: { ...widget, block: "picture" }, result });
      const box = n.getBoundingClientRect();
      const sized = { tall: body.scrollHeight, fits: body.clientHeight };
      const page = getComputedStyle(document.documentElement).getPropertyValue("--background") || "#fff";
      return { png: await png(n, box, page), ...sized };
    } finally {
      pane.remove();
    }
  }

  async function png(n, box, background) {
    const rules = [];
    // A mask may not have loaded when the picture is taken, and then what it cuts out shows whole:
    // a link's small arrow as a box. Left out, nothing looks wrong.
    const masked = (style) => (style.maskImage || style.webkitMaskImage || "none") !== "none";
    const copy = (from) => {
      const to = from.cloneNode(false);
      const style = getComputedStyle(from);
      to.removeAttribute("class");
      to.removeAttribute("id");
      to.style.cssText = [...style].map((p) => `${p}:${style.getPropertyValue(p)}`).join(";");
      // Without the rows out of sight, a table kept to its height would stretch the others.
      if (["TABLE", "THEAD", "TBODY"].includes(from.tagName)) to.style.height = to.style.blockSize = "auto";
      if (masked(style)) to.style.visibility = "hidden";
      for (const part of ["::before", "::after"]) {
        const s = getComputedStyle(from, part);
        if (["none", "normal", ""].includes(s.content) || masked(s)) continue;
        to.classList.add(`p${rules.length}`);
        rules.push(`.p${rules.length}${part}{${[...s].map((p) => `${p}:${s.getPropertyValue(p)}`).join(";")}}`);
      }
      for (const child of from.childNodes) {
        if (child.nodeType === 3) to.append(child.cloneNode());
        // What's below the widget's edge is out of sight, so it isn't worth copying.
        else if (child.nodeType === 1 && child.getBoundingClientRect().top < box.bottom) to.append(copy(child));
      }
      return to;
    };
    const drawn = copy(n);
    drawn.style.margin = "0";
    const css = document.createElement("style");
    css.textContent = rules.join("\n");
    const holder = document.createElementNS("http://www.w3.org/1999/xhtml", "div");
    holder.append(css, drawn);
    const w = Math.ceil(box.width), h = Math.ceil(box.height), twice = 2;
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}"><foreignObject width="100%" height="100%">${new XMLSerializer().serializeToString(holder)}</foreignObject></svg>`;
    const image = new Image();
    image.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
    await image.decode();
    const canvas = document.createElement("canvas");
    canvas.width = w * twice;
    canvas.height = h * twice;
    const g = canvas.getContext("2d");
    g.fillStyle = background.trim();
    g.fillRect(0, 0, canvas.width, canvas.height);
    g.drawImage(image, 0, 0, canvas.width, canvas.height);
    return canvas.toDataURL("image/png");
  }

  const SAID = { once: "Allowed this once.", always: "Allowed, and added to Commands.", chat: "Allowed in this chat.", no: "Not allowed." };

  // What was asked, and what was said to it. What auto mode did without asking goes together, folded.
  function stepCards(steps) {
    const cards = [];
    let ran = null;
    for (const step of steps) {
      if (step.choice === "kept") { cards.push(keptCard(step)); ran = null; continue; }
      if (step.choice === "brief") { cards.push(briefCard(step)); ran = null; continue; }
      if (step.choice === "picture") { cards.push(pictureCard(step)); ran = null; continue; }
      if (step.choice !== "auto") {
        const card = askedCard(step);
        card.append(el("p", "k-meta", step.every && step.choice !== "no" ? "Allowed." : SAID[step.choice]));
        cards.push(card);
        ran = null;
        continue;
      }
      if (!ran) {
        ran = el("details", "a-ran");
        ran.append(el("summary", "k-meta"));
        cards.push(ran);
      }
      ran.append(el("p", "a-ran-title", step.command ? (step.secrets ? `Ran with ${step.secrets.join(" and ")}` : "Ran") : step.title), el("pre", "k-code", step.command || step.detail || ""));
      const n = ran.querySelectorAll("pre").length;
      ran.firstChild.textContent = `Auto mode did ${n} ${n === 1 ? "thing" : "things"} without asking`;
    }
    return cards;
  }

  // A picture a tool gave, such as a browser's screenshot, which opens large.
  function pictureCard(step) {
    const card = el("div", "a-shown");
    card.dataset.picture = step.files[0].id;
    card.append(sentFiles(step.files.map((f) => ({ ...f, name: step.title }))), el("p", "k-meta", step.title));
    return card;
  }

  // What the large model changed in the project's brief, which can be put back until it changes again.
  function briefCard(step) {
    const card = el("div", "a-kept-step"), { id, old, new: now } = step.brief;
    const said = el("p", "k-meta", step.undone ? "Taken back. The brief is as it was." : `${step.title}:`);
    card.append(said);
    if (old) card.append(el("p", "a-undone", old));
    if (now) card.append(el("p", step.undone ? "a-undone" : "", now));
    if (step.undone) return card;
    const undo = button("Undo", "ghost a-small-button", async () => {
      undo.disabled = true;
      try {
        await api("DELETE", `/api/chats/${encodeURIComponent(chat || "")}/briefs/${encodeURIComponent(id)}`);
        step.undone = true;
        card.replaceWith(briefCard(step));
      } catch (error) {
        undo.disabled = false;
        said.textContent = error.message;
      }
    });
    undo.setAttribute("aria-label", "Undo: put the brief back as it was");
    card.append(undo);
    return card;
  }

  // What the large model saved for later chats. Something new can be taken back; a change can't, as what it was is gone.
  function keptCard(step) {
    const card = el("div", "a-kept-step");
    const said = el("p", "k-meta", step.undone ? "Taken back. It isn't remembered." : `${step.title}:`);
    card.append(said, el("p", step.undone ? "a-undone" : "", step.detail));
    if (step.undone || step.title !== "Remembered") return card;
    const undo = button("Undo", "ghost a-small-button", async () => {
      undo.disabled = true;
      try {
        await api("DELETE", `/api/memories/${step.memory}?chat=${encodeURIComponent(chat || "")}`);
        step.undone = true;
        card.replaceWith(keptCard(step));
      } catch (error) {
        undo.disabled = false;
        said.textContent = error.message;
      }
    });
    undo.setAttribute("aria-label", `Undo: forget “${step.detail.slice(0, 60)}”`);
    card.append(undo);
    return card;
  }

  // What the person is asked to allow, without the buttons.
  function askedCard(ask) {
    const card = el("div", "k-card k-ask a-permit");
    card.setAttribute("role", "group");
    card.setAttribute("aria-label", "Whittle asks before doing this");
    card.append(el("h3", "k-card-title", ask.command && !ask.every ? "Run this?" : ask.title));
    if (ask.command) card.append(el("pre", "k-code", ask.command));
    else if (ask.detail) card.append(el("pre", "k-code", ask.detail));
    if (ask.command && ask.secrets) card.append(el("p", "k-meta", `With ${ask.secrets.join(" and ")}, from your Keychain.`));
    if (ask.why) card.append(el("p", "k-meta", `${ask.secrets ? "Whittle" : "Auto mode"} asks first: ${ask.why}.`));
    return card;
  }

  function askCard(ask) {
    const card = askedCard(ask);
    const bar = el("div", "k-stack row wrap k-gap-sm");
    const answer = (choice) => async () => {
      let said = ask.every && choice !== "no" ? "Allowed." : SAID[choice];
      bar.querySelectorAll("button").forEach((b) => { b.disabled = true; });
      try {
        await api("POST", `/api/asks/${encodeURIComponent(ask.id)}`, { choice });
      } catch (error) {
        said = error.message;
      }
      card.dataset.answered = "yes";
      bar.replaceWith(el("p", "k-meta", said));
    };
    bar.append(button(ask.every ? "Allow" : "Allow once", "", answer("once")));
    // What could lose something is asked about each time. A widget's command is allowed for that widget.
    if (!ask.why && !ask.every) bar.append(button(ask.secrets ? `Always allow with ${ask.secrets.join(" and ")}` : ask.command ? "Always allow this command" : "Always allow", "outline", answer("always")));
    // One of an MCP server's tools, though, can be allowed until the chat is done with it.
    if (ask.tool && ask.chat) bar.append(button("Allow in this chat", "outline", answer("chat")));
    bar.append(button("Don't allow", "ghost", answer("no")));
    card.append(bar);
    return card;
  }
