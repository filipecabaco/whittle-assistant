// Plain JavaScript that Raycast runs as it is, so installing needs no Node or npm.
const { execFile, spawn } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { environment } = require("@raycast/api");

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
function command(args, { input, signal } = {}) {
  const folder = os.homedir();
  return new Promise((resolve, reject) => {
    const child = execFile("whittle-assistant", args, { cwd: folder, env: envIn(folder), signal }, (error, out, why) => {
      if (error?.code === "ENOENT") return reject(new Error("whittle-assistant isn't installed. Run the Whittle Assistant installer again."));
      if (error) return reject(new Error(why.trim() || "whittle-assistant stopped without saying why."));
      try {
        resolve(JSON.parse(out));
      } catch {
        reject(new Error("whittle-assistant answered in a way this extension doesn't know. Run the installer again."));
      }
    });
    child.stdin?.on("error", () => {});
    child.stdin?.end(input ?? "");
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

const assistant = {
  // One message in the chat. `history` is [{role: "you" | "whittle", text, model}]; the command can't take it.
  chat: (text, history = [], { signal } = {}) =>
    either(
      () => api("POST", "/api/chat", { text, history }, { signal }),
      () => command(["chat", "--json", "--", text], { signal }),
    ),

  // One answer from a widget, as the panel would get it. Nothing that changes anything runs.
  run: (widget) =>
    either(
      () => api("POST", `/api/widgets/${encodeURIComponent(widget)}/run`, {}),
      () => command(["widget", "run", widget, "--json"]),
    ),

  // An answer kept as a widget. `what` is the reply's `pin`: what was asked, the model, and what a large one drew.
  pin: (what) =>
    either(
      () => api("POST", "/api/widgets", what),
      () => command(["widget", "pin", "--json"], { input: JSON.stringify(what) }),
    ),

  // The app if it's installed, otherwise the browser.
  open: () => launch(["open"]),
};

// ---- Whittle ----

// Runs whittle without a shell. It can only read files in the folder it starts from.
function whittle(args, { folder = path.join(os.homedir(), ".whittle"), signal } = {}) {
  const env = envIn(folder);

  return new Promise((resolve, reject) => {
    execFile("whittle", args, { cwd: folder, env, signal, timeout: 120_000 }, (error, out, why) => {
      if (error?.code === "ENOENT") return reject(new Error("Whittle isn't installed in ~/.local/bin."));
      if (error) return reject(new Error(why.trim() || "Whittle stopped without saying why."));
      try {
        resolve(JSON.parse(out));
      } catch {
        reject(new Error("This version of Whittle is too old for the extension."));
      }
    });
  });
}

function ask({ request, model, file, signal }) {
  const args = ["run", "--json"];
  if (model) args.push("--model", model);
  if (file) args.push("--file", path.basename(file));
  // After --, so a request that starts with a dash isn't taken as an option.
  return whittle([...args, "--", request], { folder: file && path.dirname(file), signal });
}

// Earlier versions kept answers and which widget went where, for Raycast's own widgets. Those are gone, so their files go too.
for (const file of ["recent.json", "slots.json"]) fs.rmSync(path.join(environment.supportPath, file), { force: true });

// Text in a code block, its fence longer than any run of backticks in it, so it's shown exactly.
const fenced = (text) => {
  const fence = "`".repeat(Math.max(3, ...(text.match(/`+/g) ?? []).map((run) => run.length + 1)));
  return `${fence}\n${text}\n${fence}`;
};

module.exports = { assistant, whittle, ask, fenced };
