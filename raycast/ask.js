const { Action, ActionPanel, Detail, Form, Icon, Toast, environment, showToast, useNavigation } = require("@raycast/api");
const { createElement: h, useEffect, useState } = require("react");
const { Result } = require("./result.js");
const { ask, assistant, fenced, whittle } = require("./shared.js");
const { picture, words } = require("./widget.js");

const LONGEST = 2000;

// A message to the assistant. With a model or a file chosen, it goes straight to Whittle instead.
// `history` is the conversation so far, when this is a reply.
function Ask({ history = [] }) {
  const { push } = useNavigation();
  const [models, setModels] = useState([]);
  const first = history.length === 0;

  useEffect(() => {
    // Without the list, Whittle can still pick for itself.
    if (first) whittle(["list", "--json"]).then((all) => setModels(all.filter((m) => !m.draft && m.kind !== "tool")), () => {});
  }, []);

  function submit({ request, model, files }) {
    const text = request.trim();
    if (!text) return;
    push(h(Reply, { text, history, model, file: files?.[0] }));
  }

  return h(
    Form,
    { actions: h(ActionPanel, null, h(Action.SubmitForm, { title: first ? "Ask" : "Reply", onSubmit: submit })) },
    h(Form.TextArea, { id: "request", title: first ? "Request" : "Reply", placeholder: "Which docker containers are running" }),
    first
      ? h(Form.FilePicker, {
          id: "files",
          title: "About This File",
          allowMultipleSelection: false,
          info: "Whittle looks at the start of it. This goes straight to Whittle, not the assistant.",
        })
      : null,
    first
      ? h(
          Form.Dropdown,
          { id: "model", title: "Model", defaultValue: "", info: "Choosing one goes straight to Whittle, not the assistant." },
          h(Form.Dropdown.Item, { value: "", title: "The Assistant Picks" }),
          models.map((m) => h(Form.Dropdown.Item, { key: m.name, value: m.name, title: m.name })),
        )
      : null,
  );
}

// What the reply says, for the next message's history.
const said = (reply) => String(reply.text || reply.result?.answer || reply.result?.output || reply.result?.why || "").slice(0, LONGEST);

// Straight to Whittle, as the assistant would reply. A widget can't keep a file, so an answer about one isn't added.
const direct = async (request, model, file, signal) => {
  const result = await ask({ request, model, file, signal });
  return { model: result.model, result, view: [{ type: "result" }], pin: file ? undefined : { request, model: model || result.model } };
};

// A widget the message made or changed, with what it shows now. Only a board asks the same each time.
async function withAnswer(reply) {
  if (reply.widget?.block !== "board") return reply;
  return { ...reply, result: await assistant.run(reply.widget.name).catch(() => undefined) };
}

async function openAssistant() {
  try {
    await assistant.open();
  } catch (error) {
    await showToast({ style: Toast.Style.Failure, title: "Couldn't open the assistant", message: error.message });
  }
}

// The reply to one message, drawn as a widget that can be added to the assistant.
function Reply({ text, history = [], model, file }) {
  const [reply, setReply] = useState();
  const [added, setAdded] = useState("");

  useEffect(() => {
    const stop = new AbortController();
    (model || file ? direct(text, model, file, stop.signal) : assistant.chat(text, history, { signal: stop.signal }).then(withAnswer)).then(
      (next) => !stop.signal.aborted && setReply(next),
      (error) => !stop.signal.aborted && setReply({ error: error.message }),
    );
    return () => stop.abort();
  }, [text]);

  async function add() {
    setAdded("adding");
    const toast = await showToast({ style: Toast.Style.Animated, title: "Adding it…" });
    try {
      const made = await assistant.pin(reply.pin);
      setAdded("added");
      Object.assign(toast, { style: Toast.Style.Success, title: "Added to Whittle Assistant", message: made.text });
    } catch (error) {
      setAdded("");
      Object.assign(toast, { style: Toast.Style.Failure, title: "Couldn't add it", message: error.message });
    }
  }

  if (!reply) return h(Detail, { isLoading: true, markdown: "Thinking…" });

  const { result, widget } = reply;
  const failed = reply.error || (!widget && result?.status === "error" && result.why);
  const next = [...history, { role: "you", text }, { role: "whittle", model: reply.model, text: said(reply) }];
  const kept = widget || added === "added";
  const actions = [
    reply.pin && !failed && !added ? h(Action, { key: "add", title: "Add to Whittle Assistant", icon: Icon.PlusCircle, onAction: add }) : null,
    h(Action, { key: "open", title: kept ? "Show in Assistant" : "Open Assistant", icon: Icon.AppWindow, onAction: openAssistant }),
    h(Action.Push, { key: "reply", title: "Reply", icon: Icon.SpeechBubble, target: h(Ask, { history: next }) }),
    h(Action.Push, { key: "again", title: "Ask Something Else", icon: Icon.Pencil, target: h(Ask) }),
  ].filter(Boolean);
  // Opening comes first only when there's nothing to add.
  if (!kept && actions[0].key === "open") actions.push(actions.shift());

  if (failed) return h(Detail, { markdown: `# No answer\n\n${failed}`, actions: h(ActionPanel, null, ...actions) });

  // Which one, or whether to run something that changes something: Whittle asks before there's an answer.
  if (!widget && ["ask", "choose"].includes(result?.status)) return h(Result, { first: result, request: text, file, extra: actions });

  const drawn = picture(widget?.view ?? reply.view, { result, name: widget?.title ?? text, dark: (environment.appearance ?? environment.theme) !== "light" });
  const answer = result?.output ?? result?.answer;
  const plain = !drawn && !widget && answer != null ? fenced(String(answer)) : null;
  const by = reply.model && `*${reply.model === "large" ? "Whittle's large model" : reply.model} answered${plain ? ". Read it: small models get things wrong" : ""}.*`;
  const copy = result ? answer : [reply.text, ...words(reply.view)].filter(Boolean).join("\n\n");
  return h(Detail, {
    markdown: [reply.text, drawn, plain, by].filter(Boolean).join("\n\n") || "Nothing to show.",
    actions: h(
      ActionPanel,
      null,
      ...actions.slice(0, 1),
      // Its rows one by one, with what can be done with each, such as opening a pull request.
      !widget && result?.view?.rows?.length ? h(Action.Push, { key: "rows", title: "Show Rows", icon: Icon.List, target: h(Result, { first: result, request: text, file }) }) : null,
      copy ? h(Action.CopyToClipboard, { key: "copy", title: "Copy Answer", content: String(copy) }) : null,
      ...actions.slice(1),
    ),
  });
}

exports.default = function Command({ arguments: given }) {
  const request = given?.request?.trim();
  return request ? h(Reply, { text: request }) : h(Ask, {});
};
