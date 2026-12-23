// Plain JavaScript that Raycast runs as it is, so installing needs no Node or npm.
const { execFile, spawn } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { environment } = require("@raycast/api");

const KEEP = 12;
const SLOTS = ["1", "2", "3", "4"];
const BINS = [path.join(os.homedir(), ".local/bin"), path.join(os.homedir(), ".local/share/mise/shims"), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"];
const envIn = (folder) => ({ ...process.env, PATH: BINS.join(":"), PWD: folder, LANG: "en_US.UTF-8" });

// ---- Whittle Assistant ----

// Where the assistant serves, on this Mac only, and the key it writes there while it does.
const ASSISTANT = "http://127.0.0.1:4749";
const KEY = path.join(os.homedir(), ".local/share/whittle-assistant/key");

// The assistant isn't serving, or it's a different run from the key we read. The command does it instead.
class Offline extends Error {}

// Calls the assistant's API. Throws Offline when it isn't there, so the caller can use the command.
// No time limit unless `timeout` says: a large model on this Mac can take many minutes.
async function api(method, route, body, { signal, timeout } = {}) {
  let key;
  try {
    key = fs.readFileSync(KEY, "utf8").trim();
  } catch {
    throw new Offline();
  }

  // A quick look first: a slow answer below is the model thinking, not the assistant being gone.
  try {
    const health = await fetch(`${ASSISTANT}/health`, { signal: AbortSignal.timeout(1000) });
    if ((await health.text()) !== "whittle-assistant") throw new Offline();
  } catch {
    throw new Offline();
  }

  const stops = [signal, timeout && AbortSignal.timeout(timeout)].filter(Boolean);
  const reply = await fetch(`${ASSISTANT}${route}`, {
    method,
    headers: { "x-assistant-key": key, "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: stops.length ? AbortSignal.any(stops) : undefined,
  });

  // A key from an earlier run.
  if (reply.status === 403) throw new Offline();
  const data = await reply.json().catch(() => null);
  // A slow reply has started as 200 before it fails, so it says so itself.
  if (!reply.ok || data?.failed) throw new Error(data?.why || "The assistant stopped without saying why.");
  return data;
}

// Runs whittle-assistant, for when the assistant isn't serving. It may ask a large model, so no time limit.
function command(args, { json = true, signal } = {}) {
  const folder = os.homedir();
  return new Promise((resolve, reject) => {
    execFile("whittle-assistant", args, { cwd: folder, env: envIn(folder), signal }, (error, out, why) => {
      if (error?.code === "ENOENT") return reject(new Error("whittle-assistant isn't installed. Run the Whittle Assistant installer again."));
      if (error) return reject(new Error(why.trim() || "whittle-assistant stopped without saying why."));
      try {
        resolve(json ? JSON.parse(out) : out.trim());
      } catch {
        reject(new Error("whittle-assistant answered in a way this extension doesn't know. Run the installer again."));
      }
    });
  });
}

// The API when the assistant is serving, otherwise the command.
async function either(call, fallback) {
  try {
    return await call();
  } catch (error) {
    if (error instanceof Offline) return fallback();
    throw error;
  }
}

// Starts whittle-assistant on its own. If it serves, it keeps going after Raycast closes, until an hour passes unused.
function launch(args) {
  const folder = os.homedir();
  return new Promise((resolve, reject) => {
    const child = spawn("whittle-assistant", args, { cwd: folder, env: envIn(folder), detached: true, stdio: "ignore" });
    child.on("error", (error) =>
      reject(new Error(error.code === "ENOENT" ? "whittle-assistant isn't installed. Run the Whittle Assistant installer again." : error.message)),
    );
    child.on("spawn", () => {
      child.unref();
      resolve();
    });
  });
}

const name = (widget) => encodeURIComponent(widget);

const assistant = {
  // One message in the chat. `history` is [{role: "you" | "whittle", text}]; the command can't take it.
  chat: (text, history = [], { signal } = {}) =>
    either(
      () => api("POST", "/api/chat", { text, history }, { signal }),
      () => command(["chat", "--json", "--", text], { signal }),
    ),

  // The panel's widgets, in its order, hidden ones last.
  widgets: () =>
    either(
      () => api("GET", "/api/panel", undefined, { timeout: 10_000 }).then((panel) => panel.widgets),
      () => command(["widget", "list", "--json"]),
    ),

  // Makes a widget from a description, and gives it back.
  make: (request) =>
    either(
      () => api("POST", "/api/widgets", { request }).then((reply) => reply.widget),
      () => command(["widget", "make", "--json", "--", request]),
    ),

  // An answer kept as a widget: the same request, to the model that answered it.
  pin: ({ request, model }) =>
    either(
      () => api("POST", "/api/widgets", { request, model }).then((reply) => reply.widget),
      () => command(["widget", "make", "--json", "--model", model, "--", request]),
    ),

  // One answer from a widget, as the panel would get it. Nothing that changes anything runs.
  run: (widget) =>
    either(
      () => api("POST", `/api/widgets/${name(widget)}/run`, {}),
      () => command(["widget", "run", widget, "--json"]),
    ),

  remove: (widget) =>
    either(
      () => api("DELETE", `/api/widgets/${name(widget)}`),
      () => command(["widget", "remove", widget], { json: false }),
    ),

  // The app if it's installed, otherwise the browser.
  open: () => launch(["open"]),
  openWidget: (widget) => launch(["widget", "open", widget]),
};

// ---- Whittle ----

// Runs whittle without a shell. It can only read files in the folder it starts from.
function whittle(args, { folder = path.join(os.homedir(), ".whittle"), signal, json = true, input } = {}) {
  const env = envIn(folder);

  return new Promise((resolve, reject) => {
    const child = execFile("whittle", args, { cwd: folder, env, signal, timeout: 120_000 }, (error, out, why) => {
      if (error?.code === "ENOENT") return reject(new Error("Whittle isn't installed in ~/.local/bin."));
      if (error) return reject(new Error(why.trim() || "Whittle stopped without saying why."));
      try {
        resolve(json ? JSON.parse(out) : out.trim());
      } catch {
        reject(new Error("This version of Whittle is too old for the extension."));
      }
    });
    // Private text goes in this way, as other programs can see a command's arguments.
    child.stdin?.on("error", () => {});
    child.stdin?.end(input ?? "");
  });
}

function ask({ request, model, file, signal }) {
  const args = ["run", "--json"];
  if (model) args.push("--model", model);
  if (file) args.push("--file", path.basename(file));
  // After --, so a request that starts with a dash isn't taken as an option.
  return whittle([...args, "--", request], { folder: file && path.dirname(file), signal });
}

// ---- Kept by the extension, in files only this user can read. Raycast doesn't sync them. ----

const kept = (file) => path.join(environment.supportPath, file);

function read(file, empty) {
  try {
    const saved = JSON.parse(fs.readFileSync(kept(file), "utf8"));
    return typeof saved === typeof empty && Array.isArray(saved) === Array.isArray(empty) ? saved : empty;
  } catch {
    return empty;
  }
}

function write(file, value) {
  fs.mkdirSync(environment.supportPath, { recursive: true });
  const draft = `${kept(file)}.${crypto.randomUUID()}`;
  fs.writeFileSync(draft, JSON.stringify(value), { mode: 0o600 });
  fs.renameSync(draft, kept(file));
}

// The last few answers.
const recent = () => read("recent.json", []);
const save = (items) => write("recent.json", items.slice(0, KEEP));
const remember = ({ request, answer, model }) => save([{ id: crypto.randomUUID(), request, answer, model }, ...recent()]);
const forget = (id) => save(recent().filter((item) => item.id !== id));
const forgetAll = () => fs.rmSync(kept("recent.json"), { force: true });

// Which of the assistant's widgets each Raycast widget shows: {"1": "containers", ...}.
const slots = () => read("slots.json", {});

// With no slot, it empties every Raycast widget that showed `widget`, as when it's gone.
function assign(slot, widget) {
  const now = slots();
  // A widget shows in one Raycast widget at a time.
  for (const n of SLOTS) if (now[n] === widget) delete now[n];
  if (slot && widget) now[slot] = widget;
  else if (slot) delete now[slot];
  write("slots.json", now);
}

const unassign = (widget) => assign(null, widget);

// The value to keep: the old one when nothing in it changed, so React doesn't draw it again.
const same = (now, next) => (JSON.stringify(now) === JSON.stringify(next) ? now : next);

// Text in a code block, its fence longer than any run of backticks in it, so it's shown exactly.
const fenced = (text) => {
  const fence = "`".repeat(Math.max(3, ...(text.match(/`+/g) ?? []).map((run) => run.length + 1)));
  return `${fence}\n${text}\n${fence}`;
};

module.exports = { SLOTS, assistant, whittle, ask, recent, remember, forget, forgetAll, slots, assign, unassign, same, fenced };
