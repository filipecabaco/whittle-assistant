// Draws the assistant's widgets as a picture, for Raycast, which shows no HTML. It follows the page's kit
// (cli/priv/kit/kit.js), which has every component; here one is drawn as {h, s}: its height, and its SVG.
// Plain attributes only, no CSS, and every word a widget holds is escaped.
const W = 700;
const PAD = 20;
const ROWS = 14;
// Fonts every Mac has, by the names macOS's own SVG drawing knows. The system font isn't one of them there.
const FONT = "Helvetica Neue, Helvetica, Arial, sans-serif";
const MONO = "Menlo, monospace";

// kit.css's colours.
const LIGHT = { card: "#FFFFFF", ink: "#1D1D1F", tile: "#F5F5F7", soft: "#E8E8ED", muted: "#63636A", line: "#D9D9DE", primary: "#0071E3", success: "#1F7A3A", warning: "#9A6700", danger: "#B42318", info: "#0066CC", parts: ["#1F45E0", "#F47230", "#00B894", "#F2A600", "#EE7FAC"] };
const DARK = { card: "#232326", ink: "#F5F5F7", tile: "#2E2E32", soft: "#38383C", muted: "#A1A1A8", line: "#3A3A3E", primary: "#5AA9FF", success: "#7BD88F", warning: "#F2C14E", danger: "#FF8A80", info: "#5AA9FF", parts: ["#338CED", "#E76624", "#00A888", "#D28E05", "#E24D8B"] };
let K = LIGHT;

// ---- Reading a tree's data, as the kit does. ----
const list = (v) => (Array.isArray(v) ? v : []);
const shown = (v) => (v == null ? "" : typeof v === "object" ? JSON.stringify(v) : String(v));
const get = (from, path) =>
  String(path).split(".").reduce((v, part) => (v == null ? undefined : part === "length" && (Array.isArray(v) || typeof v === "string") ? v.length : Object.hasOwn(Object(v), part) ? v[part] : undefined), from);

function bind(value, ctx) {
  if (typeof value === "string") {
    const only = /^\{\{\s*([^{}]+?)\s*\}\}$/.exec(value);
    if (only) return get(ctx, only[1]);
    let found = 0, missing = 0;
    const text = value.replace(/\{\{\s*([^{}]+?)\s*\}\}/g, (_, path) => {
      const v = get(ctx, path);
      found++;
      if (v == null) missing++;
      return shown(v);
    });
    return found && missing === found ? null : text;
  }
  if (Array.isArray(value)) return value.map((v) => bind(v, ctx));
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, bind(v, ctx)]));
  return value;
}

// Whittle's rows, with their fields also as row.field.NAME.
const rowsOf = (v) => list(v).map((r) => (r && Array.isArray(r.fields) && !r.field ? { ...r, field: Object.fromEntries(r.fields) } : r));
const truthy = (v) => (Array.isArray(v) ? v.length > 0 : !!v && v !== "0");

const GOOD = /^(up|running|success|succeeded|passed|pass|completed|ready|active|open|on|connected|latest|bound|healthy|ok)\b/i;
const BAD = /^(fail|failed|error|exited|crash|cancel|dead|unhealthy|evicted|off\b|down|closed)/i;
const WAIT = /^(pending|queued|in.progress|waiting|draft|paused|restarting|created|starting)/i;
const toneOf = (text) => (BAD.test(text) ? "danger" : WAIT.test(text) ? "warning" : GOOD.test(text) ? "success" : "");
const colour = (tone, otherwise = K.ink) => (["muted", "success", "warning", "danger", "info", "primary"].includes(tone) ? K[tone] : otherwise);

function fraction(v) {
  const percent = typeof v === "string" && /(-?\d+(?:\.\d+)?)\s*%/.exec(v);
  const n = percent ? Number(percent[1]) / 100 : Number(v) > 1 ? Number(v) / 100 : Number(v);
  return Math.max(0, Math.min(1, n || 0));
}

const amount = (v, unit) => `${Number(v.toFixed(2)).toLocaleString()}${unit || ""}`;
const SIZES = { B: 0, KB: 1, MB: 2, GB: 3, TB: 4 };
const sizeOf = (text) => SIZES[`${/(?:^|[\d\s])([KMGT]?)i?B\s*$/i.exec(String(text))?.[1].toUpperCase()}B`];

// [label, number] for each number, pair or row, or how many rows there are of each `by`.
function series(p, most = 100) {
  if (p.by) {
    const counts = new Map();
    for (const r of rowsOf(p.data)) counts.set(shown(get(r, p.by)) || "None", (counts.get(shown(get(r, p.by)) || "None") || 0) + 1);
    return [...counts].slice(-most);
  }
  const unit = sizeOf(p.unit || "");
  const number = (v) => {
    if (typeof v === "number") return v;
    const n = parseFloat(String(v).replace(/,/g, "")), size = sizeOf(v);
    return unit == null || size == null ? n : n * 1000 ** (size - unit);
  };
  return rowsOf(p.data)
    .map((d, i) =>
      Array.isArray(d) ? [shown(d[0]), number(d[1])] : d && typeof d === "object" ? [shown(get(d, p.label || "label") ?? d.title), number(get(d, p.value || "value") ?? d.tag)] : [String(i + 1), number(d)],
    )
    .filter(([, v]) => Number.isFinite(v))
    .slice(-most);
}

// ---- Text. SVG doesn't wrap, and can't be measured here, so widths are a close guess on the wide side. ----
const esc = (text) => String(text).replace(/[^\t\n\r\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/gu, "").replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const wide = (c) => (c > "\u2E80" ? 1.05 : "iljtfrI.,:;'|!()[] ".includes(c) ? 0.34 : "mwMW@%".includes(c) ? 0.92 : c >= "A" && c <= "Z" ? 0.7 : c >= "0" && c <= "9" ? 0.64 : 0.57);
const measure = (text, o = {}) => [...text].reduce((sum, c) => sum + (o.mono && c <= "\u2E80" ? 0.62 : wide(c)), 0) * (o.size || 14) * (o.weight > 500 ? 1.05 : 1);

function fit(text, w, o) {
  const line = shown(text).replace(/\s+/g, " ").trim();
  if (measure(line, o) <= w) return line;
  const kept = [...line];
  while (kept.length && measure(`${kept.join("")}…`, o) > w) kept.pop();
  return `${kept.join("").trimEnd()}…`;
}

function wrap(text, w, o = {}, most = 40) {
  const lines = [];
  for (const whole of shown(text).split("\n")) {
    let line = "";
    for (const word of o.mono ? [...whole.replace(/\t/g, "  ")] : whole.split(/(?<=\s)/)) {
      if (line && measure((line + word).trimEnd(), o) > w) {
        lines.push(line.trimEnd());
        line = "";
      }
      line += word;
    }
    lines.push(line.trimEnd());
  }
  const kept = lines.slice(0, most).map((line) => (measure(line, o) > w ? fit(line, w, o) : line));
  if (lines.length > most) kept.push(`And ${lines.length - most} more lines`);
  return kept;
}

const n = (v) => Number(Number(v).toFixed(2));
const put = (x, y, text, o = {}) =>
  `<text x="${n(x)}" y="${n(y)}" font-family="${o.mono ? MONO : FONT}" font-size="${o.size || 14}" font-weight="${o.weight || 400}" fill="${o.fill || K.ink}"${o.anchor ? ` text-anchor="${o.anchor}"` : ""}>${esc(text).replace(/ /g, "\u00a0")}</text>`;
const box = (x, y, w, h, fill, r = 0, stroke) => `<rect x="${n(x)}" y="${n(y)}" width="${n(Math.max(0, w))}" height="${n(h)}" rx="${r}" fill="${fill}"${stroke ? ` stroke="${stroke}"` : ""}/>`;
const at = (x, y, s) => `<g transform="translate(${n(x)} ${n(y)})">${s}</g>`;

// Lines of text, from the top.
function lines(all, o = {}) {
  const step = Math.round((o.size || 14) * 1.45);
  return { h: all.length * step, s: all.map((line, i) => put(o.x || 0, (i + 1) * step - step * 0.28, line, o)).join("") };
}

// Drawn things, one under the other.
function column(parts, gap = 14) {
  let y = 0;
  const s = parts.filter(Boolean).map((part) => {
    const here = at(0, y, part.s);
    y += part.h + gap;
    return here;
  });
  return { h: Math.max(0, y - gap), s: s.join("") };
}

const GAPS = { none: 0, sm: 8, md: 14, lg: 22 };
const titled = (title, part) => column([title && lines([shown(title)], { size: 13, fill: K.muted, weight: 500 }), part], 8);
const nothing = (title) => lines([shown(title) || "Nothing to show"], { fill: K.muted });

// Each row at most ROWS times, and how many were left out.
function some(rows, draw, gap = 0) {
  const parts = rows.slice(0, ROWS).map(draw);
  return column([column(parts, gap), rows.length > ROWS && lines([`And ${rows.length - ROWS} more`], { size: 12, fill: K.muted })], 8);
}

function badge(p, most = 260) {
  const text = fit(p.text, most - 16, { size: 12, weight: 600 });
  const tone = !p.tone || p.tone === "auto" ? toneOf(text) : p.tone;
  const w = measure(text, { size: 12, weight: 600 }) + 16;
  const fill = p.variant === "outline" ? "none" : K.soft;
  return { w, h: 22, s: box(0.5, 0.5, w - 1, 21, fill, 10.5, p.variant === "outline" ? K.line : undefined) + put(w / 2, 15.2, text, { size: 12, weight: 600, anchor: "middle", fill: colour(tone, p.variant === "outline" ? K.muted : K.ink) }) };
}

// Small things side by side, on as many lines as they need.
function flow(parts, w, gap = 8) {
  let x = 0, y = 0, tall = 0;
  const s = parts.map((part) => {
    if (x && x + part.w > w) {
      x = 0;
      y += tall + gap;
      tall = 0;
    }
    const here = at(x, y, part.s);
    x += part.w + gap;
    tall = Math.max(tall, part.h);
    return here;
  });
  return { w: y ? w : x - gap, h: y + tall, s: s.join("") };
}

// The same width each, and as tall as the tallest on its line.
function columns(nodes, ctx, w, count, gap) {
  const each = (w - gap * (count - 1)) / count;
  const rows = [];
  for (let i = 0; i < nodes.length; i += count) {
    const row = nodes.slice(i, i + count);
    const tall = Math.max(...row.map((one) => one(each).h));
    rows.push({ h: tall, s: row.map((one, j) => at(j * (each + gap), 0, one(each, tall).s)).join("") });
  }
  return column(rows, gap);
}

const bar = (w, part, fill, y = 0) => box(0, y, w, 6, K.soft, 3) + (part > 0 ? box(0, y, Math.max(6, w * part), 6, fill, 3) : "");

function plot(p, w, H, plain) {
  const points = series(p);
  if (!points.length) return nothing("Nothing to chart");
  const values = points.map(([, v]) => v);
  const max = Math.max(0, ...values), span = max - Math.min(0, ...values) || 1;
  const y = (v) => 3 + ((max - v) / span) * (H - 6);
  let s;
  if (!p.kind || p.kind === "bar") {
    const step = w / points.length;
    s = values.map((v, i) => box(i * step + 1, Math.min(y(v), y(0)), Math.max(1, Math.min(step - 3, 64)), Math.max(1, Math.abs(y(v) - y(0))), K.primary, 2)).join("");
  } else {
    const dots = values.map((v, i) => [points.length === 1 ? w / 2 : 2 + (i * (w - 4)) / (points.length - 1), y(v)]);
    const line = dots.map(([x, h], i) => `${i ? "L" : "M"}${n(x)} ${n(h)}`).join("");
    s = (p.kind === "area" ? `<path d="${line}L${n(dots.at(-1)[0])} ${n(y(0))}L${n(dots[0][0])} ${n(y(0))}Z" fill="${K.primary}" fill-opacity="0.16"/>` : "") + `<path d="${line}" fill="none" stroke="${K.primary}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>`;
  }
  if (plain) return { h: H, s };
  const [first, last] = [points[0], points.at(-1)];
  const o = { size: 12, fill: K.muted };
  const end = `${last[0]}: ${amount(last[1], p.unit)} · most ${amount(Math.max(...values), p.unit)}`;
  return { h: H + 22, s: s + put(0, H + 17, fit(first[0], w * 0.35, o), o) + put(w, H + 17, fit(end, w * 0.6, o), { ...o, anchor: "end" }) };
}

// ---- Components: (props, width, ctx, inner, height) -> {h, s}, and w too for the small ones. inner() has its children. ----
const C = {
  stack(p, w, ctx, inner) {
    const kids = inner();
    const gap = GAPS[p.gap] ?? 14;
    if (p.direction !== "row") return column(kids.map((kid) => kid(w)), gap);
    const drawn = kids.map((kid) => kid(w));
    return drawn.every((d) => d.w) ? flow(drawn, w, gap) : columns(kids, ctx, w, Math.min(kids.length, 4) || 1, gap);
  },
  grid(p, w, ctx, inner) {
    return columns(inner(), ctx, w, Math.max(1, Math.min(Number(p.columns) || 2, 4)), GAPS[p.gap] ?? 14);
  },
  card: (p, w, _ctx, inner) =>
    column([p.title && lines(wrap(p.title, w, { size: 16, weight: 600 }), { size: 16, weight: 600 }), p.description && lines(wrap(p.description, w, { size: 13 }), { size: 13, fill: K.muted }), under(inner(), w)], 8),
  skeleton: (p, w) => column(Array.from({ length: Math.min(Number(p.lines) || 3, 5) }, (_, i) => ({ h: 12, s: box(0, 0, w * (i % 2 ? 0.7 : 1), 12, K.soft, 4) })), 8),
  separator: (_p, w) => ({ h: 1, s: box(0, 0, w, 1, K.line) }),
  // A picture can't switch, so each tab is under the last.
  tabs: (_p, w, _ctx, inner) => under(inner(), w, 20),
  tab: (p, w, _ctx, inner) => titled(p.label, under(inner(), w)),
  accordion: (p, w, _ctx, inner) => titled(p.title || "Details", under(inner(), w)),
  heading(p, w) {
    const o = { size: { 1: 22, 3: 15 }[p.level] || 18, weight: 600 };
    return lines(wrap(p.text, w, o), o);
  },
  text(p, w) {
    const o = { size: { sm: 13, lg: 17 }[p.size] || 14, weight: { medium: 500, bold: 600 }[p.weight] || 400, mono: p.mono, fill: colour(p.tone) };
    return lines(wrap(p.text, w, o), o);
  },
  badge: (p, w) => badge(p, w),
  avatar: (p, w) => lines([fit(p.name, w)]),
  copy: (p, w, ctx, inner) => titled(p.label, C.code({ text: p.text }, w, ctx, inner)),
  kbd: (p, w) => badge({ text: p.text, tone: "default", variant: "outline" }, w),
  tags(p, w) {
    const items = list(p.items).slice(0, 100);
    return items.length ? flow(items.map((item) => badge({ text: item && typeof item === "object" ? item.title : item, tone: p.tone }, w)), w) : nothing(p.empty);
  },
  alert(p, w) {
    const inner = column([p.title && lines(wrap(p.title, w - 32, { weight: 600 }), { weight: 600, fill: colour(p.tone || "info") }), p.text && lines(wrap(p.text, w - 32))], 2);
    return { h: inner.h + 24, s: box(0, 0, w, inner.h + 24, K.tile, 10) + box(0, 0, 4, inner.h + 24, colour(p.tone || "info"), 2) + at(16, 12, inner.s) };
  },
  code(p, w) {
    const inner = lines(wrap(p.text, w - 24, { size: 12, mono: true }), { size: 12, mono: true });
    return { h: inner.h + 20, s: box(0, 0, w, inner.h + 20, K.tile, 8) + at(12, 10, inner.s) };
  },
  diff(p, w) {
    const all = wrap(p.text, w - 24, { size: 12, mono: true });
    const fill = (line) => (/^(\+\+\+|---|@@)/.test(line) ? K.muted : line.startsWith("+") ? K.success : line.startsWith("-") ? K.danger : K.ink);
    const inner = column(all.map((line) => lines([line], { size: 12, mono: true, fill: fill(line) })), 0);
    return { h: inner.h + 20, s: box(0, 0, w, inner.h + 20, K.tile, 8) + at(12, 10, inner.s) };
  },
  json: (p, w) => C.code({ text: JSON.stringify(p.value, null, 2) }, w),
  tree(p, w) {
    const seen = new Set(), out = [];
    for (const path of list(p.paths).slice(0, 500)) {
      const parts = String(path).split("/").filter(Boolean);
      parts.forEach((part, i) => {
        const here = parts.slice(0, i + 1).join("/");
        if (!seen.has(here)) out.push(`${"  ".repeat(i)}${part}${i < parts.length - 1 ? "/" : ""}`);
        seen.add(here);
      });
    }
    return C.code({ text: out.join("\n") }, w);
  },
  markdown(p, w) {
    const plain = (text) => text.replace(/(\*\*|`)(.+?)\1/g, "$2").replace(/\*([^*\s][^*]*)\*/g, "$1");
    return column(
      shown(p.text).split("\n").filter((line) => line.trim() && !/^\s*```/.test(line)).slice(0, 60).map((line) => {
        const heading = /^#{1,3}\s+(.*)/.exec(line);
        if (heading) return lines(wrap(plain(heading[1]), w, { size: 16, weight: 600 }), { size: 16, weight: 600 });
        const item = /^\s*[-*]\s+(.*)/.exec(line);
        const text = lines(wrap(plain(item ? item[1] : line), w - (item ? 16 : 0)), { x: item ? 16 : 0 });
        return item ? { h: text.h, s: put(3, 14.4, "•", { fill: K.muted }) + text.s } : text;
      }),
      4,
    );
  },
  stat(p, w, _ctx, _node, tall) {
    const value = shown(p.value ?? "–");
    const size = measure(value, { size: 26, weight: 600 }) > w - 28 ? 17 : 26;
    const said = shown(p.change);
    const way = /^\s*[-−]/.test(said) ? "down" : /[1-9]/.test(said) ? "up" : "";
    const inner = column(
      [
        lines([fit(p.label, w - 28, { size: 13 })], { size: 13, fill: K.muted }),
        lines(wrap(value, w - 28, { size, weight: 600 }, 3), { size, weight: 600, fill: colour(p.tone) }),
        /^\d+(\.\d+)?\s*%$/.test(value) && { h: 10, s: bar(w - 28, fraction(value), K.primary, 3) },
        said && lines([fit(`${{ up: "↑ ", down: "↓ " }[way] || ""}${said}`, w - 28, { size: 13 })], { size: 13, weight: 500, fill: way && p.good ? K[p.good === way ? "success" : "danger"] : K.muted }),
        list(p.trend).length > 1 && plot({ kind: "spark", data: p.trend }, w - 28, 34, true),
        shown(p.hint).trim() && lines(wrap(p.hint, w - 28, { size: 12 }, 3), { size: 12, fill: K.muted }),
      ],
      2,
    );
    const h = Math.max(inner.h + 24, tall || 0);
    return { h, s: box(0, 0, w, h, K.tile, 10) + at(14, 12, inner.s) };
  },
  clock(p, w, ctx, node, tall) {
    const zone = p.zone ? { timeZone: shown(p.zone) } : {};
    try {
      const now = new Date();
      return C.stat({ label: p.label || p.zone || "Now", value: now.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", ...zone }), hint: now.toLocaleDateString([], { weekday: "short", day: "numeric", month: "short", ...zone }) }, w, ctx, node, tall);
    } catch {
      return C.stat({ label: p.label || p.zone, hint: `There's no time zone called ${shown(p.zone)}.` }, w, ctx, node, tall);
    }
  },
  countdown(p, w, ctx, node, tall) {
    const said = shown(p.to);
    const to = new Date(/^\d{4}-\d\d-\d\d$/.test(said) ? `${said}T00:00` : said);
    if (isNaN(to)) return C.stat({ label: p.label || "Time left", hint: said ? `${said} isn't a date.` : "No date yet." }, w, ctx, node, tall);
    const left = Math.max(0, Math.floor((to - Date.now()) / 60000));
    const [d, h, m] = [Math.floor(left / 1440), Math.floor(left / 60) % 24, left % 60];
    return C.stat({ label: p.label || "Time left", value: left === 0 ? "Now" : d ? `${d}d ${h}h` : h ? `${h}h ${m}m` : `${m}m`, hint: to.toLocaleDateString([], { dateStyle: "medium" }) }, w, ctx, node, tall);
  },
  progress(p, w) {
    const f = fraction(p.value);
    return { h: 32, s: put(0, 14, fit(p.label, w - 60, { size: 13 }), { size: 13 }) + put(w, 14, `${Math.round(f * 100)}%`, { size: 13, fill: K.muted, anchor: "end" }) + bar(w, f, colour(p.tone, K.primary), 24) };
  },
  gauge(p, w) {
    const f = fraction(p.value), r = Math.min(w / 2 - 8, 60), x = w / 2, y = r + 8;
    const arc = (to) => `M${n(x - r)} ${n(y)}A${n(r)} ${n(r)} 0 0 1 ${n(x - r * Math.cos(Math.PI * to))} ${n(y - r * Math.sin(Math.PI * to))}`;
    const stroke = (d, c) => `<path d="${d}" fill="none" stroke="${c}" stroke-width="10" stroke-linecap="round"/>`;
    return { h: y + 28, s: stroke(arc(1), K.soft) + (f > 0 ? stroke(arc(f), colour(p.tone, K.primary)) : "") + put(x, y - 2, `${Math.round(f * 100)}%`, { size: 22, weight: 600, anchor: "middle" }) + put(x, y + 22, fit(p.label, w, { size: 13 }), { size: 13, fill: K.muted, anchor: "middle" }) };
  },
  table(p, w) {
    const rows = rowsOf(p.rows);
    if (!rows.length) return nothing(p.empty);
    const cols = (list(p.columns).length ? p.columns : Object.keys(rows[0]).filter((k) => typeof rows[0][k] !== "object").map((key) => ({ key, label: key }))).slice(0, 6);
    // Each column as wide as it needs, as far as there's room.
    const o = { size: 13 };
    const need = cols.map((c) => Math.min(320, Math.max(48, measure(shown(c.label ?? c.key), { size: 12, weight: 600 }), ...rows.slice(0, ROWS).map((r) => measure(shown(get(r, c.key)), o) + (c.badge ? 20 : 0))) + 16));
    const total = need.reduce((a, b) => a + b, 0);
    const widths = need.map((v) => (v * w) / total);
    const x = widths.map((_, i) => widths.slice(0, i).reduce((a, b) => a + b, 0));
    const head = { h: 26, s: cols.map((c, i) => put(x[i], 15, fit(c.label ?? c.key, widths[i] - 12, { size: 12, weight: 600 }), { size: 12, weight: 600, fill: K.muted })).join("") + box(0, 25, w, 1, K.line) };
    const row = (r, j) => ({
      h: 32,
      s: (j ? box(0, 0, w, 1, K.soft) : "") + cols.map((c, i) => {
        const v = shown(get(r, c.key));
        return c.badge && v ? at(x[i], 5, badge({ text: v }, widths[i] - 8).s) : put(x[i], 21, fit(v, widths[i] - 12, o), o);
      }).join(""),
    });
    return column([head, some(rows, row)], 0);
  },
  list(p, w) {
    const rows = rowsOf(p.rows);
    if (!rows.length) return nothing(p.empty);
    let group = "";
    return some(rows, (r) => {
      const tag = r.tag && badge({ text: r.tag }, w * 0.45);
      const room = w - (tag ? tag.w + 12 : 0);
      const o = { weight: 500 };
      const title = fit(r.title ?? r, r.subtitle ? room * 0.6 : room, o);
      const after = measure(title, o) + 10;
      const line = { h: 32, s: put(0, 21, title, o) + (r.subtitle ? put(after, 21, fit(r.subtitle, room - after, { size: 13 }), { size: 13, fill: K.muted }) : "") + (tag ? at(w - tag.w, 5, tag.s) : "") + box(0, 31, w, 1, K.soft) };
      const head = (r.group ?? "") !== group && r.group;
      group = r.group ?? "";
      return head ? column([lines([head], { size: 12, weight: 600, fill: K.muted }), line], 2) : line;
    });
  },
  fields: (p, w) =>
    column(list(p.items).filter(Array.isArray).map(([name, value]) => {
      const text = lines(wrap(value, w * 0.68), { x: w * 0.32 });
      return { h: text.h, s: put(0, 14.4, fit(name, w * 0.3), { fill: K.muted }) + text.s };
    }), 6),
  empty: (p, w) => column([lines([shown(p.title) || "Nothing yet"], { weight: 500 }), p.text && lines(wrap(p.text, w), { fill: K.muted })], 2),
  chart(p, w) {
    if (p.kind !== "rank") return titled(p.title, plot(p, w, p.kind === "spark" ? 44 : 130, p.kind === "spark"));
    const points = series(p);
    if (!points.length) return titled(p.title, nothing("Nothing to chart"));
    const most = Math.max(...points.map(([, v]) => Math.abs(v))) || 1;
    return titled(p.title, some(points, ([name, v]) => {
      const o = { size: 13 }, said = amount(v, p.unit), long = w * 0.52;
      return { h: 28, s: put(0, 18, fit(name, w * 0.28, o), o) + at(w * 0.3, 11, bar(long, Math.abs(v) / most, K.primary)) + put(w, 18, said, { ...o, anchor: "end", fill: K.muted }) };
    }));
  },
  parts(p, w) {
    const points = series(p).filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1]);
    if (!points.length) return titled(p.title, nothing());
    const total = points.reduce((sum, [, v]) => sum + v, 0);
    const top = points.slice(0, 5);
    if (points.length > 5) top.push([`Other (${points.length - 5})`, points.slice(5).reduce((sum, [, v]) => sum + v, 0)]);
    let x = 0;
    const pieces = top.map(([, v], i) => {
      const long = (v / total) * w, piece = box(x, 0, long - 2, 14, K.parts[i] || K.muted, 3);
      x += long;
      return piece;
    });
    const o = { size: 13 };
    const names = top.map(([name, v], i) => ({ h: 24, s: box(0, 7, 10, 10, K.parts[i] || K.muted, 3) + put(18, 17, fit(name, w * 0.55, o), o) + put(w - 56, 17, amount(v, p.unit), { ...o, anchor: "end" }) + put(w, 17, `${Math.round((v / total) * 100)}%`, { ...o, anchor: "end", fill: K.muted }) }));
    return titled(p.title, column([{ h: 14, s: pieces.join("") }, column(names, 0)], 8));
  },
  heatmap(p, w) {
    const days = new Map(), DAY = 86400000;
    for (const [name, v] of series(p, 5000)) {
      const day = /^\d{4}-\d\d-\d\d/.exec(name)?.[0];
      if (day && !isNaN(Date.parse(day))) days.set(day, (days.get(day) || 0) + v);
    }
    if (!days.size) return titled(p.title, nothing("No days to show"));
    const sorted = [...days.keys()].sort(), last = Date.parse(sorted.at(-1));
    const monday = (t) => t - ((new Date(t).getUTCDay() + 6) % 7) * DAY;
    const first = Math.max(monday(Date.parse(sorted[0])), monday(last) - 25 * 7 * DAY);
    const within = sorted.filter((d) => Date.parse(d) >= first);
    const most = Math.max(...within.map((d) => days.get(d))) || 1;
    const size = Math.min(16, w / 26 - 4);
    let s = "";
    for (let t = first, i = 0; t <= last; t += DAY, i++) {
      const v = days.get(new Date(t).toISOString().slice(0, 10)) || 0;
      const cell = box(Math.floor(i / 7) * (size + 4), (i % 7) * (size + 4), size, size, v > 0 ? K.primary : K.soft, 3);
      s += v > 0 ? cell.replace("/>", ` fill-opacity="${Math.max(1, Math.ceil((v / most) * 4)) / 4}"/>`) : cell;
    }
    const o = { size: 12, fill: K.muted };
    const sum = within.reduce((all, d) => all + days.get(d), 0);
    return titled(p.title, column([{ h: 7 * (size + 4) - 4, s }, lines([`${within[0]} to ${within.at(-1)} · ${amount(sum, p.unit)} in all · most ${amount(most, p.unit)}`], o)], 8));
  },
  timeline(p, w) {
    const items = rowsOf(p.items);
    if (!items.length) return nothing(p.empty);
    return some(items, (item) => {
      const tag = item?.tag && badge({ text: item.tag }, w * 0.3), left = w * 0.22, room = w - left - (tag ? tag.w + 12 : 0);
      const detail = item?.detail ?? item?.subtitle;
      const text = column([lines(wrap(item?.title ?? item, room, { weight: 500 }, 3), { weight: 500, x: left }), detail && lines(wrap(detail, room, { size: 13 }, 3), { size: 13, fill: K.muted, x: left })], 0);
      return { h: Math.max(24, text.h), s: put(0, 14.4, fit(item?.time ?? item?.date, left - 26, { size: 13 }), { size: 13, fill: K.muted }) + `<circle cx="${n(left - 14)}" cy="10" r="3.5" fill="${K.primary}"/>` + text.s + (tag ? at(w - tag.w, 0, tag.s) : "") };
    }, 10);
  },
  steps(p, w) {
    const tones = { done: K.success, now: K.primary, failed: K.danger };
    return some(list(p.items), (item) => {
      const text = column([lines(wrap(item?.title ?? item, w - 24, { weight: 500 }), { weight: 500, x: 24, fill: tones[item?.state] ? K.ink : K.muted }), item?.detail && lines(wrap(item.detail, w - 24, { size: 13 }), { size: 13, fill: K.muted, x: 24 })], 0);
      return { h: text.h, s: `<circle cx="7" cy="10" r="5" fill="${tones[item?.state] || "none"}" stroke="${tones[item?.state] || K.muted}" stroke-width="1.5"/>${text.s}` };
    }, 8);
  },
  checklist: (p, w) =>
    some(list(p.items), (item) => {
      const text = lines(wrap(item?.text ?? item, w - 26), { x: 26, fill: item?.done === true ? K.muted : K.ink });
      const tick = item?.done === true ? `<path d="M4 10.5L7 13.5L12.5 7" fill="none" stroke="${K.card}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>` : "";
      return { h: text.h, s: box(0.75, 2.75, 15, 15, item?.done === true ? K.primary : "none", 4, item?.done === true ? K.primary : K.muted) + tick + text.s };
    }, 6),
  kanban(p, w) {
    const rows = rowsOf(p.rows);
    if (!rows.length) return nothing(p.empty);
    const groups = new Map();
    for (const r of rows) {
      const state = shown(get(r, p.by || "tag")) || "No state";
      groups.set(state, [...(groups.get(state) || []), r]);
    }
    const lane = ([state, cards]) => (each) => {
      const head = badge({ text: `${state} ${cards.length}`, tone: toneOf(state) || "default" }, each);
      return column([head, some(cards, (r) => {
        const inner = column([lines(wrap(r.title, each - 20, { size: 13, weight: 500 }, 3), { size: 13, weight: 500 }), r.subtitle && lines([fit(r.subtitle, each - 20, { size: 12 })], { size: 12, fill: K.muted })], 0);
        return { h: inner.h + 16, s: box(0, 0, each, inner.h + 16, K.tile, 8) + at(10, 8, inner.s) };
      }, 6)], 8);
    };
    return columns([...groups].map(lane), null, w, Math.min(groups.size, 4), 12);
  },
  // Rows as Whittle gave them: a few readings as numbers, others as a list. Words aren't drawn.
  result(_p, w, ctx) {
    const r = ctx.result;
    if (Array.isArray(r?.tree)) return column([r.text && C.markdown({ text: r.text }, w), under(each(r.tree, ctx), w)]);
    const rows = list(r?.view?.rows);
    if (!rows.length) return null;
    const readings = rows.length <= 8 && rows.every((row) => list(row.fields).length === 2 && row.fields[0][0] === "Name" && row.fields[1][0] === "Value");
    if (!readings) return C.list({ rows }, w);
    const stat = (row) => (each, tall) => {
      const [main, ...rest] = shown(row.fields[1][1]).split(", ");
      return C.stat({ label: row.title, value: main, hint: rest.join(", ") }, each, ctx, null, tall);
    };
    return columns(rows.map(stat), ctx, w, Math.min(rows.length, 4), 14);
  },
};

// A tree's nodes, each as what draws it at a width: (w, height) -> {h, s}, or left out when there's nothing
// to draw, as a button or a field, which a picture has no use for.
function each(nodes, ctx, depth = ctx?.depth || 0) {
  if (depth > 24) return [];
  const inside = { ...ctx, depth: depth + 1 };
  return (Array.isArray(nodes) ? nodes : [nodes]).flatMap((node) => {
    if (node == null) return [];
    if (typeof node !== "object") return bind(String(node), ctx) == null ? [] : [(w) => C.text({ text: bind(String(node), ctx) }, w)];
    if (node.each) return rowsOf(get(ctx, node.each)).flatMap((item, i) => each(node.children, { ...inside, [node.as || "item"]: item, [node.index || "i"]: i }));
    if (node.if) return each(truthy(get(ctx, node.if)) ? node.children : node.else, inside);
    if (!Object.hasOwn(C, node.type)) return [];
    const props = bind(node.props || {}, ctx);
    // Both kept, so a tree inside a tree isn't drawn again for every one around it.
    let kids;
    const inner = () => (kids ??= each(node.children, inside)), done = new Map();
    const draw = (w, tall) => {
      const at = `${w} ${tall}`;
      if (!done.has(at)) done.set(at, C[node.type](props, w, inside, inner, tall));
      return done.get(at);
    };
    return draw(W)?.h > 0 ? [draw] : [];
  });
}

const under = (nodes, w, gap) => column(nodes.map((draw) => draw(w)), gap);

// A widget as Markdown that shows it, or null when there's nothing in it to draw.
// `result` is what its model answered, `name` what someone who can't see it is told.
function picture(view, { result, name = "Widget", dark = false } = {}) {
  K = dark ? DARK : LIGHT;
  const rows = result?.view?.rows && rowsOf(result.view.rows);
  const inner = under(each(view, { result: rows ? { ...result, view: { ...result.view, rows } } : result }), W - PAD * 2);
  if (!inner.h) return null;
  const h = Math.ceil(inner.h + PAD * 2);
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${h}" viewBox="0 0 ${W} ${h}">${box(0.5, 0.5, W - 1, h - 1, K.card, 14, K.line)}${at(PAD, PAD, inner.s)}</svg>`;
  const alt = shown(name).replace(/[^\p{L}\p{N} .,?'-]/gu, " ").slice(0, 120);
  return `![${alt}](data:image/svg+xml;base64,${Buffer.from(svg).toString("base64")}?raycast-width=${W})`;
}

// The words in what a large model drew, for copying, as a picture has none to select.
function words(nodes) {
  return (Array.isArray(nodes) ? nodes : [nodes]).flatMap((node) => {
    if (node == null) return [];
    if (typeof node !== "object") return [String(node)];
    const p = node.props || {};
    const rows = [p.rows, p.items, p.data, p.paths].find(Array.isArray) || [];
    const row = (r) => (r && typeof r === "object" ? Object.values(r).filter((v) => typeof v !== "object").join("\t") : shown(r));
    return [p.title, p.description, p.label && p.value != null ? `${p.label}: ${shown(p.value)}` : p.label, p.text, ...rows.map(row), ...words(node.children)].filter((v) => v != null && v !== "").map(shown);
  });
}

module.exports = { picture, words };
