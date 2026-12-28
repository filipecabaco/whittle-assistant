  // An <img> can't send the key, so a preview is fetched and shown from memory.
  const pictures = new Map();
  function picture(id, whole = false) {
    const name = `${id}${whole ? "?size=whole" : ""}`;
    if (!pictures.has(name)) {
      const got = fetch(`/api/files/${name}`, { headers: { "x-assistant-key": key } })
        .then((r) => { if (!r.ok) throw new Error("There's no preview of that."); return r.blob(); })
        .then((b) => URL.createObjectURL(b));
      got.catch(() => pictures.delete(name));
      pictures.set(name, got);
    }
    return pictures.get(name);
  }

  // A file's small preview: a drawing of what it is until the picture is in, or if it has none.
  function thumb(f) {
    const n = el("span", "a-thumb");
    n.innerHTML = `<svg class="a-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${DRAWN[f.kind] || DRAWN.text}</svg>`;
    if (f.id && f.kind !== "text") picture(f.id).then(async (url) => {
      const img = new Image();
      img.alt = "";
      img.src = url;
      await img.decode();
      n.replaceChildren(img);
    }).catch(() => {});
    return n;
  }

  function fileChip(f, tag = "li") {
    const n = el(tag, "a-file");
    const about = el("span", "a-file-about");
    about.append(el("span", "a-file-name", f.name), el("span", "a-file-kind", f.id ? `${KINDS[f.kind] || "File"}, ${size(f.size)}` : "Adding…"));
    n.title = f.name;
    n.append(thumb(f), about);
    return n;
  }

  // What's attached to the message being typed.
  function drawFiles() {
    $("files").replaceChildren(...files.map((f) => {
      const n = fileChip(f);
      n.classList.toggle("a-adding", !f.id);
      const x = button("", "a-file-x", () => {
        files = files.filter((o) => o !== f);
        if (f.id) api("DELETE", `/api/files/${encodeURIComponent(f.id)}`).catch(() => {});
        f.gone = true;
        refuse("");
        drawFiles();
        $("text").focus();
      }, { "aria-label": `Remove ${f.name}`, title: "Remove" });
      x.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" aria-hidden="true"><path d="m7 7 10 10M17 7 7 17"/></svg>';
      n.append(x);
      return n;
    }));
    $("files").hidden = !files.length;
    $("attached").hidden = !files.length && $("refused").hidden;
    ready();
  }

  function refuse(why) {
    $("refused").textContent = why;
    $("refused").hidden = !why;
    $("attached").hidden = !files.length && !why;
  }

  function attach(list) {
    refuse("");
    const mine = files, problems = [];
    for (const file of list) {
      if (mine.length >= MOST_FILES) { problems.push(`Attach up to ${MOST_FILES} files at a time.`); break; }
      if (file.size > MOST_BYTES) { problems.push(`${file.name} is over ${MOST_BYTES / 1_000_000} MB.`); continue; }
      const f = { name: file.name || "Pasted picture", size: file.size, kind: file.type.startsWith("image/") ? "image" : file.type === "application/pdf" ? "pdf" : "text" };
      mine.push(f);
      // It's read here first: a folder can be dropped too, and reading it is what fails.
      file.arrayBuffer().catch(() => { throw new Error(`${f.name} couldn't be read. A folder can't be attached.`); })
        .then((bytes) => api("POST", `/api/files?name=${encodeURIComponent(f.name)}`, new Blob([bytes])))
        .then((kept) => {
          Object.assign(f, kept);
          if (f.gone) api("DELETE", `/api/files/${encodeURIComponent(f.id)}`).catch(() => {});
        })
        .catch((error) => {
          const i = mine.indexOf(f);
          if (i >= 0) mine.splice(i, 1);
          if (mine === files) refuse(error.message);
        })
        .finally(() => { if (mine === files) drawFiles(); });
    }
    if (problems.length) refuse(problems.join(" "));
    drawFiles();
  }

  // Above what was typed: pictures as pictures, which open large, and anything else by name.
  function sentFiles(list) {
    const row = el("div", "a-sent");
    for (const f of list) {
      if (f.kind !== "image") { row.append(fileChip(f, "div")); continue; }
      const b = button("", "a-picture", () => large(f), { "aria-label": `Show ${f.name}`, title: f.name });
      b.append(thumb(f));
      row.append(b);
    }
    return row;
  }

  function large(f) {
    const d = el("dialog", "a-large");
    d.setAttribute("aria-label", f.name);
    const img = new Image();
    img.alt = f.name;
    const close = button("Close", "ghost", () => d.close());
    const foot = el("div", "a-large-foot");
    foot.append(el("span", "a-file-name", f.name), close);
    d.append(img, foot);
    d.onclick = (e) => { if (e.target === d || e.target === img) d.close(); };
    d.onclose = () => d.remove();
    document.body.append(d);
    d.showModal();
    picture(f.id, true).then((url) => { img.src = url; }).catch((error) => { img.replaceWith(el("p", "k-meta", error.message)); });
  }

  // Dropping on the chat attaches, and so do pasting and the paperclip. Dropped anywhere else, a
  // file does nothing: the browser would leave the page to open it.
  function attaching() {
    const pane = $("view-chat"), over = $("drop");
    const holds = (e) => [...(e.dataTransfer?.types || [])].includes("Files");
    let timer;
    const show = (on) => { clearTimeout(timer); over.hidden = !on; };
    addEventListener("dragover", (e) => {
      if (!holds(e)) return;
      e.preventDefault();
      const on = pane.contains(e.target);
      e.dataTransfer.dropEffect = on ? "copy" : "none";
      show(on);
      // It keeps coming while something's held over the page, so its end is that it stops.
      if (on) timer = setTimeout(() => show(false), 400);
    });
    addEventListener("drop", (e) => {
      if (!holds(e)) return;
      e.preventDefault();
      show(false);
      if (!pane.contains(e.target)) return;
      attach([...e.dataTransfer.files]);
      $("text").focus();
    });
    $("text").addEventListener("paste", (e) => {
      const list = [...(e.clipboardData?.files || [])];
      // Copied from a document or a spreadsheet, there's a picture of the words too: the words are meant.
      if (!list.length || e.clipboardData.getData("text/plain")) return;
      e.preventDefault();
      attach(list);
    });
    $("attach").onclick = () => $("pick").click();
    $("pick").onchange = () => { attach([...$("pick").files]); $("pick").value = ""; $("text").focus(); };
    // What scrolls under the box ends above it, however tall it gets.
    new ResizeObserver(() => pane.style.setProperty("--say", `${$("say").offsetHeight}px`)).observe($("say"));
  }
